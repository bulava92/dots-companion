import AVFoundation
import Foundation
import Speech

enum AIVoiceInputState: Equatable {
    case idle
    case listening
    case transcribing
    case error(String)
}

@MainActor
final class AIVoiceInputController: ObservableObject {
    static let shared = AIVoiceInputController()

    @Published private(set) var state: AIVoiceInputState = .idle
    @Published private(set) var transcript: String = ""
    @Published private(set) var audioLevel: CGFloat = 0

    private var audioEngine: AVAudioEngine?
    private var hasInputTap: Bool = false
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var cloudRecorderFile: AVAudioFile?
    private var cloudTempURL: URL?
    private var activeProvider: AISTTProvider = .appleSpeech
    private var completionHandler: ((String) -> Void)?
    private var silenceTimer: Timer?
    private var finishTask: Task<Void, Never>?
    private var lastSpeechAt: TimeInterval = 0
    private var startedListeningAt: TimeInterval = 0
    private var heardCloudSpeech: Bool = false
    private var autoSubmitOnSilence: Bool = false
    private var localeOverride: String?

    private init() {}

    var isListening: Bool { state == .listening }

    static func micPermissionGranted() -> Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static func speechPermissionGranted() -> Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    func startListening(autoSubmit: Bool = true, locale: String? = nil, onTranscriptFinal: @escaping (String) -> Void) {
        if state == .listening {
            stopAndFinish()
            return
        }
        guard state != .transcribing else { return }
        VoiceTTSManager.shared.stop()
        transcript = ""
        audioLevel = 0
        completionHandler = onTranscriptFinal
        autoSubmitOnSilence = autoSubmit
        localeOverride = locale
        activeProvider = AIConfigStore.shared.config.sttProvider
        let now = Date().timeIntervalSince1970
        lastSpeechAt = now
        startedListeningAt = now
        heardCloudSpeech = false

        Task { @MainActor in
            let micOK = await Self.requestMicPermission()
            guard micOK else {
                state = .error(LT("Нет доступа к микрофону. Разреши в Системных настройках → Конфиденциальность → Микрофон."))
                return
            }

            if activeProvider == .appleSpeech {
                let speechOK = await Self.requestSpeechPermission()
                guard speechOK else {
                    state = .error(LT("Нет доступа к распознаванию речи Apple Speech. Разреши в Системных настройках → Конфиденциальность."))
                    return
                }
                startAppleSpeech()
            } else {
                startCloudRecording()
            }
        }
    }

    func stopAndFinish() {
        silenceTimer?.invalidate()
        silenceTimer = nil
        guard state == .listening else { return }

        if activeProvider == .appleSpeech {
            teardownAudioEngine()
            recognitionRequest?.endAudio()
            recognitionRequest = nil
            audioLevel = 0
            state = .transcribing
            finishTask?.cancel()
            finishTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, self.state == .transcribing else { return }
                self.finalizeAppleSpeech()
            }
        } else {
            teardownAudioEngine()
            cloudRecorderFile = nil
            let fileURL = cloudTempURL
            cloudTempURL = nil
            audioLevel = 0
            guard let fileURL else {
                state = .idle
                return
            }
            state = .transcribing
            let provider = activeProvider
            let cb = completionHandler
            completionHandler = nil
            Task { @MainActor in
                defer { try? FileManager.default.removeItem(at: fileURL) }
                do {
                    let text = try await transcribeWithCloud(fileURL: fileURL, provider: provider)
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    transcript = trimmed
                    state = .idle
                    if !trimmed.isEmpty {
                        cb?(trimmed)
                    }
                } catch {
                    state = .error(error.localizedDescription)
                }
            }
        }
    }

    private func finalizeAppleSpeech() {
        finishTask?.cancel()
        finishTask = nil
        silenceTimer?.invalidate()
        silenceTimer = nil
        teardownAudioEngine()
        let captured = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        state = .idle
        audioLevel = 0
        let cb = completionHandler
        completionHandler = nil
        if !captured.isEmpty {
            cb?(captured)
        }
    }

    func cancel() {
        guard state != .idle || audioEngine != nil || recognitionTask != nil || recognitionRequest != nil || cloudTempURL != nil || silenceTimer != nil || finishTask != nil else {
            return
        }
        finishTask?.cancel()
        finishTask = nil
        silenceTimer?.invalidate()
        silenceTimer = nil
        teardownAudioEngine()
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        cloudRecorderFile = nil
        if let url = cloudTempURL {
            try? FileManager.default.removeItem(at: url)
            cloudTempURL = nil
        }
        completionHandler = nil
        heardCloudSpeech = false
        audioLevel = 0
        state = .idle
    }

    // MARK: - Permissions

    nonisolated private static func requestMicPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    cont.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    nonisolated private static func requestSpeechPermission() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { status in
                    cont.resume(returning: status == .authorized)
                }
            }
        default:
            return false
        }
    }

    // MARK: - Apple Speech (on-device / native)

    private func startAppleSpeech() {
        let localeId = localeOverride ?? AIConfigStore.shared.config.sttLocale
        let locale = localeId.isEmpty ? Locale.current : Locale(identifier: localeId)
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else {
            state = .error(LT("Apple Speech сейчас недоступен для выбранного языка."))
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if #available(macOS 13.0, *) {
            request.addsPunctuation = true
        }
        recognitionRequest = request

        teardownAudioEngine()
        let engine = AVAudioEngine()
        audioEngine = engine
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            teardownAudioEngine()
            state = .error(LT("Микрофон не найден или аудиовход недоступен."))
            return
        }
        Self.installSpeechTap(on: inputNode, format: format, request: request) { [weak self] level in
            self?.handleAudioLevel(level)
        }
        hasInputTap = true

        do {
            engine.prepare()
            try engine.start()
            state = .listening
        } catch {
            teardownAudioEngine()
            state = .error(error.localizedDescription)
            return
        }

        recognitionTask = Self.startRecognitionTask(recognizer: recognizer, request: request) { [weak self] text, isFinal, errorMessage in
            guard let self else { return }
            if let text {
                self.transcript = text
                self.lastSpeechAt = Date().timeIntervalSince1970
                if isFinal && (self.state == .listening || self.state == .transcribing) {
                    self.finalizeAppleSpeech()
                }
            } else if let errorMessage {
                if self.state == .listening {
                    let existing = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !existing.isEmpty {
                        self.finalizeAppleSpeech()
                    } else {
                        self.cancel()
                        self.state = .error(errorMessage)
                    }
                } else if self.state == .transcribing {
                    self.finalizeAppleSpeech()
                }
            }
        }

        if autoSubmitOnSilence {
            armSilenceWatchdog()
        }
    }

    // MARK: - Cloud STT (OpenAI Whisper / DeepSeek ASR)

    private func startCloudRecording() {
        teardownAudioEngine()
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("dots-ptt-\(UUID().uuidString).wav")
        let engine = AVAudioEngine()
        audioEngine = engine
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            teardownAudioEngine()
            state = .error(LT("Микрофон не найден или аудиовход недоступен."))
            return
        }

        let wavSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: Int(format.channelCount),
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]

        do {
            let file = try AVAudioFile(
                forWriting: tempURL,
                settings: wavSettings,
                commonFormat: format.commonFormat,
                interleaved: format.isInterleaved
            )
            cloudRecorderFile = file
            cloudTempURL = tempURL
            Self.installFileTap(on: inputNode, format: format, file: file) { [weak self] level in
                self?.handleAudioLevel(level)
            }
            hasInputTap = true
            engine.prepare()
            try engine.start()
            state = .listening
            if autoSubmitOnSilence {
                armSilenceWatchdog()
            }
        } catch {
            teardownAudioEngine()
            state = .error(error.localizedDescription)
        }
    }

    private func transcribeWithCloud(fileURL: URL, provider: AISTTProvider) async throws -> String {
        let store = AIConfigStore.shared
        let kind: AIProviderKind = (provider == .deepseek) ? .deepseek : .openai
        guard let apiKey = store.resolveAPIKey(for: kind).key, !apiKey.isEmpty else {
            throw AIBrainError.missingAPIKey(kind)
        }
        let baseURL = store.effectiveBaseURL(for: kind)
        guard let url = URL(string: "\(baseURL)/audio/transcriptions") else {
            throw AIBrainError.invalidURL(baseURL)
        }

        let audioData = try Data(contentsOf: fileURL)
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        let model = (provider == .deepseek) ? "deepseek-asr" : "gpt-4o-mini-transcribe"

        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }

        appendField("model", model)
        let localePrefix = String((localeOverride ?? store.config.sttLocale).prefix(2))
        if !localePrefix.isEmpty {
            appendField("language", localePrefix)
        }

        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\n".utf8))
        body.append(Data("Content-Type: audio/wav\r\n\r\n".utf8))
        body.append(audioData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw AIBrainError.httpError(code, String(data: data, encoding: .utf8) ?? "")
        }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let text = json["text"] as? String {
            return text
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func armSilenceWatchdog() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.state == .listening else { return }
                let now = Date().timeIntervalSince1970
                let hasSpeech = self.activeProvider == .appleSpeech
                    ? !self.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    : self.heardCloudSpeech
                if hasSpeech && (now - self.lastSpeechAt) >= 1.8 {
                    self.stopAndFinish()
                } else if !hasSpeech && (now - self.startedListeningAt) >= 15.0 {
                    self.cancel()
                }
            }
        }
    }

    private func teardownAudioEngine() {
        guard let engine = audioEngine else { return }
        if hasInputTap {
            engine.inputNode.removeTap(onBus: 0)
            hasInputTap = false
        }
        if engine.isRunning {
            engine.stop()
        }
        audioEngine = nil
    }

    private func handleAudioLevel(_ level: CGFloat) {
        guard state == .listening else { return }
        audioLevel = audioLevel * 0.65 + level * 0.35
        if level > 0.08 {
            heardCloudSpeech = true
            lastSpeechAt = Date().timeIntervalSince1970
        }
    }

    nonisolated private static func installSpeechTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        request: SFSpeechAudioBufferRecognitionRequest,
        onLevel: @escaping @MainActor (CGFloat) -> Void
    ) {
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
            let level = computeRMSLevel(buffer)
            Task { @MainActor in
                onLevel(level)
            }
        }
    }

    nonisolated private static func installFileTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        file: AVAudioFile,
        onLevel: @escaping @MainActor (CGFloat) -> Void
    ) {
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            try? file.write(from: buffer)
            let level = computeRMSLevel(buffer)
            Task { @MainActor in
                onLevel(level)
            }
        }
    }

    nonisolated private static func startRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onResult: @escaping @MainActor (_ text: String?, _ isFinal: Bool, _ errorMessage: String?) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            if let result {
                let text = result.bestTranscription.formattedString
                let isFinal = result.isFinal
                Task { @MainActor in
                    onResult(text, isFinal, nil)
                }
            } else if let error {
                let message = error.localizedDescription
                Task { @MainActor in
                    onResult(nil, false, message)
                }
            }
        }
    }

    private nonisolated static func computeRMSLevel(_ buffer: AVAudioPCMBuffer) -> CGFloat {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<count {
            let s = data[i]
            sum += s * s
        }
        let rms = sqrt(sum / Float(count))
        return CGFloat(min(1.0, max(0.0, rms * 10.0)))
    }
}
