import AppKit
import AVFoundation
import CoreAudio
import QuartzCore
import SwiftUI

@MainActor
final class VoiceTTSManager: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    static let shared = VoiceTTSManager()

    @Published var isLoading = false
    @Published var isSpeaking = false
    @Published var lastError: String?
    @Published var activeText: String?
    @Published var elevenLabsVoices: [(id: String, label: String)] = []
    @Published var isLoadingElevenVoices = false

    // Real-time audio lip-sync telemetry (read at 120Hz by LivePortraitMTKView without triggering SwiftUI redraws)
    var liveMouthLevel: Float = 0
    var liveVisemeKind: Int = 0
    func playbackTime(presentLead: Double = 0) -> Double {
        guard let current = currentPlayer?.currentTime else { return 0 }
        return max(0, current - outputLatencySec + presentLead)
    }

    private var currentTask: Task<Void, Never>?
    private var currentPlayer: AVAudioPlayer?
    private var fadingPlayer: AVAudioPlayer?
    private var fadeStopTask: Task<Void, Never>?
    private var outputLatencySec: Double = 0
    private var meterTimer: Timer?
    private var localMouthDecayAt: TimeInterval = 0
    private var lipTimeline: [LivePortraitVoicePose] = []
    var hasLipTimeline: Bool { !lipTimeline.isEmpty }
    private(set) var currentSpeechReaction: LivePortraitReaction = .none
    private(set) var speechReactionToken = UUID()
    private let localSynthesizer = AVSpeechSynthesizer()
    private let portraitVoice = LivePortraitLocalSpeech()
    private struct CachedTTS: Sendable {
        let audio: Data
        let timings: [LivePortraitCharTiming]?
    }

    private struct PreparedChunk: @unchecked Sendable {
        let player: AVAudioPlayer
        let samples16k: [Float]
        let timeline: [LivePortraitVoicePose]
        let text: String
    }

    private struct StreamConfig: Sendable {
        let provider: VoiceTTSProvider
        let model: String
        let voice: String
        let instructions: String
        let apiKey: String
        let volume: Float
    }

    private var cache: [String: CachedTTS] = [:]
    private var cacheOrder: [String] = []
    private let maxCacheEntries = 24
    private let maxInputChars = 600
    private var streamChunks: [String] = []
    private var streamIndex: Int = 0
    private var streamConfig: StreamConfig?
    private var prefetchTask: Task<Result<PreparedChunk, Error>, Never>?
    private var prefetchedChunk: Result<PreparedChunk, Error>?
    private var streamGeneration: UInt64 = 0

    private override init() {
        super.init()
        localSynthesizer.delegate = self
        refreshOutputLatency()
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main) { [weak self] _, _ in
            Task { @MainActor in self?.refreshOutputLatency() }
        }
    }

    private func refreshOutputLatency() {
        outputLatencySec = Self.queryDefaultOutputLatency()
    }

    private static func queryDefaultOutputLatency() -> Double {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID) == noErr,
              deviceID != kAudioObjectUnknown else { return 0 }

        func readUInt32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32 {
            var value: UInt32 = 0
            var s = UInt32(MemoryLayout<UInt32>.size)
            var a = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectHasProperty(object, &a),
                  AudioObjectGetPropertyData(object, &a, 0, nil, &s, &value) == noErr else { return 0 }
            return value
        }

        var sampleRate: Float64 = 0
        var srSize = UInt32(MemoryLayout<Float64>.size)
        var srAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &srAddr, 0, nil, &srSize, &sampleRate) == noErr,
              sampleRate > 0 else { return 0 }

        let outScope = kAudioDevicePropertyScopeOutput
        let deviceLatency = readUInt32(deviceID, kAudioDevicePropertyLatency, outScope)
        let safetyOffset = readUInt32(deviceID, kAudioDevicePropertySafetyOffset, outScope)
        let bufferFrames = readUInt32(deviceID, kAudioDevicePropertyBufferFrameSize, outScope)

        var streamLatency: UInt32 = 0
        var streamsAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: outScope,
            mElement: kAudioObjectPropertyElementMain
        )
        var streamsSize: UInt32 = 0
        if AudioObjectGetPropertyDataSize(deviceID, &streamsAddr, 0, nil, &streamsSize) == noErr, streamsSize > 0 {
            let count = Int(streamsSize) / MemoryLayout<AudioStreamID>.size
            var streams = [AudioStreamID](repeating: 0, count: count)
            if AudioObjectGetPropertyData(deviceID, &streamsAddr, 0, nil, &streamsSize, &streams) == noErr,
               let first = streams.first {
                streamLatency = readUInt32(first, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal)
            }
        }

        let totalFrames = Double(deviceLatency) + Double(safetyOffset) + Double(streamLatency) + Double(bufferFrames)
        return min(1.0, max(0, totalFrames / sampleRate))
    }

    private func fadeOutPlayer(_ player: AVAudioPlayer) {
        fadeStopTask?.cancel()
        fadeStopTask = nil
        fadingPlayer?.stop()
        guard player.isPlaying, player.volume > 0.001 else {
            fadingPlayer = nil
            player.stop()
            return
        }
        let fadeSec: TimeInterval = 0.06
        fadingPlayer = player
        player.setVolume(0, fadeDuration: fadeSec)
        fadeStopTask = Task { @MainActor [weak self, weak player] in
            try? await Task.sleep(nanoseconds: 75_000_000)
            guard !Task.isCancelled else { return }
            player?.stop()
            if self?.fadingPlayer === player {
                self?.fadingPlayer = nil
                self?.fadeStopTask = nil
            }
        }
    }

    func prewarmPortraitVoice() { portraitVoice.prewarm() }

    func stop() {
        streamGeneration &+= 1
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchedChunk = nil
        streamChunks = []
        streamIndex = 0
        streamConfig = nil
        currentTask?.cancel()
        currentTask = nil
        stopMetering()
        if let player = currentPlayer {
            player.delegate = nil
            currentPlayer = nil
            fadeOutPlayer(player)
        }
        portraitVoice.stop()
        if localSynthesizer.isSpeaking {
            localSynthesizer.stopSpeaking(at: .immediate)
        }
        liveMouthLevel = 0
        LivePortraitSpeechEngine.shared.stopSpeech()
        isLoading = false
        isSpeaking = false
        activeText = nil
    }

    func speak(_ rawText: String, automatic: Bool = false, requireAutoSpeak: Bool = true, instructionsOverride: String? = nil) {
        let cleaned = rawText
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        currentSpeechReaction = LivePortraitVoicePose.speechReaction(for: cleaned)
        speechReactionToken = UUID()

        if automatic {
            guard VoiceTTSPrefs.enabled else { return }
            if requireAutoSpeak && !VoiceTTSPrefs.autoSpeak { return }
            if VoiceTTSPrefs.muteOnCalls {
                let dnd = isDNDActive(until: UserDefaults.standard.double(forKey: dndUntilKey))
                let frontCall = NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map { callBundleIdentifiers.contains($0) } ?? false
                if dnd || frontCall || isMicrophoneInUse() { return }
            }
        }

        let text = Self.truncateForSpeech(cleaned, limit: maxInputChars)
        let provider = VoiceTTSPrefs.provider
        let model = VoiceTTSPrefs.activeModel(for: provider)
        let voice = VoiceTTSPrefs.activeVoice(for: provider)
        let overrideClean = instructionsOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let instructions = overrideClean.isEmpty ? VoiceTTSPrefs.instructions.trimmingCharacters(in: .whitespacesAndNewlines) : overrideClean
        let volume = Float(VoiceTTSPrefs.volume)

        if provider == .local {
            stop()
            lastError = nil
            activeText = rawText
            let rate = Float(VoiceTTSPrefs.localRate)
            func utterance() -> AVSpeechUtterance {
                let result = AVSpeechUtterance(string: text)
                result.voice = AVSpeechSynthesisVoice(identifier: voice) ?? AVSpeechSynthesisVoice(language: "ru-RU")
                result.rate = rate
                return result
            }
            if LivePortraitStore.shared.usesPortraitAudio {
                isLoading = true
                portraitVoice.render(utterance()) { [weak self] audio in
                    guard let self else { return }
                    if let audio {
                        self.playAudioData(audio, text: text, volume: volume)
                    } else {
                        self.isLoading = false
                        self.speakDirectly(utterance(), volume: volume)
                    }
                }
            } else {
                speakDirectly(utterance(), volume: volume)
            }
            return
        }

        guard let apiKey = provider.resolveAPIKey() else {
            stop()
            lastError = L("Не найден API-ключ в \(provider.configPath)", "API key not found in \(provider.configPath)")
            return
        }

        stop()
        lastError = nil
        activeText = rawText
        let chunks = Self.splitForStreaming(text)
        let config = StreamConfig(provider: provider, model: model, voice: voice, instructions: instructions, apiKey: apiKey, volume: volume)
        streamChunks = chunks
        streamIndex = 0
        streamConfig = config
        streamGeneration &+= 1
        let gen = streamGeneration

        let firstText = chunks[0]
        let firstKey = Self.cacheKey(text: firstText, provider: provider, model: model, voice: voice, instructions: instructions)
        if chunks.count == 1, let cached = cache[firstKey] {
            playAudioData(cached.audio, text: firstText, volume: volume, timings: cached.timings)
            return
        }

        isLoading = true
        currentTask = Task { [weak self] in
            guard let self else { return }
            do {
                let cached = try await self.fetchChunk(
                    text: firstText, provider: provider, model: model, voice: voice,
                    instructions: instructions, apiKey: apiKey, cacheKey: firstKey,
                    nextText: chunks.count > 1 ? chunks[1] : nil
                )
                guard !Task.isCancelled, self.streamGeneration == gen else { return }
                let (player, samples16k) = try await Self.preparePlayerAndPCM(cached.audio, volume: volume)
                guard !Task.isCancelled, self.streamGeneration == gen else { return }
                async let portrait: Void = self.preparePortrait(samples16k)
                let timeline = await Self.buildLipTimeline(samples16k: samples16k, text: firstText, timings: cached.timings)
                await portrait
                guard !Task.isCancelled, self.streamGeneration == gen else { return }
                let prepared = PreparedChunk(player: player, samples16k: samples16k, timeline: timeline, text: firstText)
                let started = await self.startPrepared(prepared, gen: gen, preparePortraitFirst: false)
                guard started, self.streamGeneration == gen else {
                    if !Task.isCancelled, self.streamGeneration == gen {
                        self.lastError = LT("Не удалось воспроизвести аудио")
                        self.finishStream()
                    }
                    return
                }
                if self.streamChunks.count > 1 { self.schedulePrefetch(for: 1, gen: gen) }
            } catch is CancellationError {
                guard !Task.isCancelled, self.streamGeneration == gen else { return }
                self.isLoading = false
            } catch {
                guard !Task.isCancelled, self.streamGeneration == gen else { return }
                self.lastError = error.localizedDescription
                self.finishStream()
            }
        }
    }

    private static func cacheKey(text: String, provider: VoiceTTSProvider, model: String, voice: String, instructions: String) -> String {
        "\(provider.rawValue)|\(model)|\(voice)|\(instructions)|\(text)"
    }

    private func fetchChunk(
        text: String, provider: VoiceTTSProvider, model: String, voice: String,
        instructions: String, apiKey: String, cacheKey: String,
        previousText: String? = nil, nextText: String? = nil
    ) async throws -> CachedTTS {
        if let cached = cache[cacheKey] { return cached }
        let result: CachedTTS
        switch provider {
        case .openai:
            result = CachedTTS(audio: try await Self.fetchOpenAITTS(apiKey: apiKey, model: model, voice: voice, instructions: instructions, text: text), timings: nil)
        case .gemini:
            result = CachedTTS(audio: try await Self.fetchGeminiTTS(apiKey: apiKey, model: model, voice: voice, instructions: instructions, text: text), timings: nil)
        case .elevenlabs:
            let (data, timings) = try await Self.fetchElevenLabsTTS(
                apiKey: apiKey, model: model, voiceId: voice, text: text,
                previousText: previousText, nextText: nextText
            )
            result = CachedTTS(audio: data, timings: timings)
        case .deepseek:
            result = CachedTTS(audio: try await Self.fetchDeepSeekTTS(apiKey: apiKey, voiceId: voice, text: text), timings: nil)
        case .local:
            throw CancellationError()
        }
        try Task.checkCancellation()
        storeCache(key: cacheKey, value: result)
        return result
    }

    private func schedulePrefetch(for index: Int, gen: UInt64) {
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchedChunk = nil
        guard streamGeneration == gen, index < streamChunks.count, let config = streamConfig else { return }
        let chunkText = streamChunks[index]
        let prevText = index > 0 ? streamChunks[index - 1] : nil
        let nextText = index + 1 < streamChunks.count ? streamChunks[index + 1] : nil
        let key = Self.cacheKey(text: chunkText, provider: config.provider, model: config.model, voice: config.voice, instructions: config.instructions)
        prefetchTask = Task { [weak self] in
            guard let self else { return .failure(CancellationError()) }
            do {
                let cached = try await self.fetchChunk(
                    text: chunkText, provider: config.provider, model: config.model, voice: config.voice,
                    instructions: config.instructions, apiKey: config.apiKey, cacheKey: key,
                    previousText: prevText, nextText: nextText
                )
                guard !Task.isCancelled, self.streamGeneration == gen else { return .failure(CancellationError()) }
                let prepared = try await Self.prepareChunk(cached, text: chunkText, volume: config.volume)
                guard !Task.isCancelled, self.streamGeneration == gen else { return .failure(CancellationError()) }
                let result: Result<PreparedChunk, Error> = .success(prepared)
                self.prefetchedChunk = result
                return result
            } catch {
                let result: Result<PreparedChunk, Error> = .failure(error)
                if !Task.isCancelled, self.streamGeneration == gen {
                    self.prefetchedChunk = result
                }
                return result
            }
        }
    }

    private func startPrepared(_ prepared: PreparedChunk, gen: UInt64, preparePortraitFirst: Bool) async -> Bool {
        if preparePortraitFirst {
            await preparePortrait(prepared.samples16k)
        }
        guard !Task.isCancelled, streamGeneration == gen else { return false }
        prepared.player.isMeteringEnabled = prepared.timeline.isEmpty
        prepared.player.prepareToPlay()
        prepared.player.delegate = self
        let started = await Self.startAudio(prepared)
        guard !Task.isCancelled, streamGeneration == gen else {
            if started {
                prepared.player.delegate = nil
                prepared.player.stop()
            }
            return false
        }
        isLoading = false
        guard started else {
            prepared.player.delegate = nil
            LivePortraitSpeechEngine.shared.stopSpeech()
            return false
        }
        stopMetering()
        currentPlayer = prepared.player
        lipTimeline = prepared.timeline
        liveVisemeKind = 0
        isSpeaking = true
        if prepared.timeline.isEmpty { startAudioMetering() }
        return true
    }

    private func finishStream() {
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchedChunk = nil
        streamChunks = []
        streamIndex = 0
        streamConfig = nil
        stopMetering()
        LivePortraitSpeechEngine.shared.stopSpeech()
        currentPlayer = nil
        isLoading = false
        isSpeaking = false
        activeText = nil
    }

    private func storeCache(key: String, value: CachedTTS) {
        if cache[key] == nil {
            cacheOrder.append(key)
        }
        cache[key] = value
        while cacheOrder.count > maxCacheEntries {
            let oldest = cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    private func speakDirectly(_ utterance: AVSpeechUtterance, volume: Float) {
        utterance.volume = volume
        isSpeaking = true
        startLocalSpeechMetering()
        localSynthesizer.speak(utterance)
    }

    private static func truncateForSpeech(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let window = text.prefix(limit)
        if let end = window.lastIndex(where: { ".!?…".contains($0) }),
           window.distance(from: window.startIndex, to: end) > limit / 3 {
            return String(window[...end]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let space = window.lastIndex(of: " "),
           window.distance(from: window.startIndex, to: space) > limit / 2 {
            return String(window[..<space])
        }
        return String(window)
    }

    nonisolated static func splitForStreaming(_ text: String) -> [String] {
        guard text.count > 90 else { return [text] }
        let chars = Array(text)
        let closers: Set<Character> = ["»", "\"", "'", "”", "’", ")"]
        var rawChunks: [String] = []
        var start = 0
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if ".!?…".contains(c) {
                var end = i + 1
                while end < chars.count, closers.contains(chars[end]) { end += 1 }
                let atBoundary = end == chars.count || chars[end].isWhitespace
                let isDecimal = c == "." && i > 0 && chars[i - 1].isNumber && i + 1 < chars.count && chars[i + 1].isNumber
                if atBoundary && !isDecimal {
                    let piece = String(chars[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !piece.isEmpty { rawChunks.append(piece) }
                    while end < chars.count, chars[end].isWhitespace { end += 1 }
                    start = end
                    i = end
                    continue
                }
            }
            i += 1
        }
        if start < chars.count {
            let tail = String(chars[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty { rawChunks.append(tail) }
        }
        if rawChunks.isEmpty { return [text] }

        // Split an overly long opening sentence on a clause break so first audio starts sooner.
        if rawChunks[0].count > 120 {
            let first = Array(rawChunks[0])
            let maxPos = min(100, first.count - 25)
            var bestCut: (index: Int, distance: Int)?
            if maxPos >= 50 {
                for pos in 50...maxPos {
                    let isClause = (first[pos] == "," || first[pos] == ";") && pos + 1 < first.count && first[pos + 1] == " "
                    let isDash = first[pos] == "—" && pos > 0 && first[pos - 1] == " " && pos + 1 < first.count && first[pos + 1] == " "
                    guard isClause || isDash else { continue }
                    let cut = pos + 1
                    let dist = abs(cut - 80)
                    if bestCut == nil || dist < bestCut!.distance {
                        bestCut = (cut, dist)
                    }
                }
            }
            if let cut = bestCut?.index {
                let head = String(first[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
                let rest = String(first[cut...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if head.count >= 25 && rest.count >= 25 {
                    rawChunks[0] = head
                    rawChunks.insert(rest, at: 1)
                }
            }
        }

        var merged: [String] = []
        for piece in rawChunks {
            if piece.count < 25, !merged.isEmpty {
                merged[merged.count - 1] += " " + piece
            } else {
                merged.append(piece)
            }
        }
        if merged.count > 1, merged[0].count < 25 {
            merged[1] = merged[0] + " " + merged[1]
            merged.removeFirst()
        }
        return merged.isEmpty ? [text] : merged
    }

    private func playAudioData(_ data: Data, text: String, volume: Float, timings: [LivePortraitCharTiming]? = nil) {
        isLoading = true
        let gen = streamGeneration
        currentTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                // Decode once in memory so Ditto and the lip timeline share the same 16 kHz PCM
                // without writing temporary files or blocking drawing.
                let (player, samples16k) = try await Self.preparePlayerAndPCM(data, volume: volume)
                guard !Task.isCancelled, self.streamGeneration == gen else { return }
                async let portrait: Void = self.preparePortrait(samples16k)
                let timeline = await Self.buildLipTimeline(samples16k: samples16k, text: text, timings: timings)
                await portrait
                guard !Task.isCancelled, self.streamGeneration == gen else { return }
                let prepared = PreparedChunk(player: player, samples16k: samples16k, timeline: timeline, text: text)
                let started = await self.startPrepared(prepared, gen: gen, preparePortraitFirst: false)
                guard started else {
                    if !Task.isCancelled, self.streamGeneration == gen {
                        self.lastError = LT("Не удалось воспроизвести аудио")
                        self.finishStream()
                    }
                    return
                }
            } catch {
                guard !Task.isCancelled, self.streamGeneration == gen else { return }
                self.lastError = LT("Не удалось декодировать аудио от API")
                self.finishStream()
            }
        }
    }

    private func preparePortrait(_ samples16k: [Float]) async {
        guard !Task.isCancelled, samples16k.count >= 1600, LivePortraitStore.shared.canUseDittoSpeech else { return }
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            var resumed = false
            func resumeOnce() {
                guard !resumed else { return }
                resumed = true
                ready.resume()
            }
            let timeout = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 750_000_000)
                guard !Task.isCancelled, !resumed else { return }
                LivePortraitSpeechEngine.shared.stopSpeech(fadeOut: false)
                resumeOnce()
            }
            LivePortraitStore.shared.prepareDittoSpeech(samples16k: samples16k) { _ in
                timeout.cancel()
                resumeOnce()
            }
        }
    }

    // Opening the output device on first play can block for several display frames.
    // Run `play()` off the main actor and report the result back.
    nonisolated private static func startAudio(_ prepared: PreparedChunk) async -> Bool {
        guard !Task.isCancelled else { return false }
        return prepared.player.play()
    }

    nonisolated private static func prepareChunk(_ cached: CachedTTS, text: String, volume: Float) async throws -> PreparedChunk {
        let (player, samples16k) = try await preparePlayerAndPCM(cached.audio, volume: volume)
        let timeline = await buildLipTimeline(samples16k: samples16k, text: text, timings: cached.timings)
        try Task.checkCancellation()
        return PreparedChunk(player: player, samples16k: samples16k, timeline: timeline, text: text)
    }

    nonisolated private static func preparePlayerAndPCM(_ data: Data, volume: Float) async throws
        -> sending (AVAudioPlayer, [Float]) {
        let (_, avHint) = LivePortraitAudioDecoder.fileTypeHint(for: data)
        let player: AVAudioPlayer
        if let avHint, let hinted = try? AVAudioPlayer(data: data, fileTypeHint: avHint) {
            player = hinted
        } else if let direct = try? AVAudioPlayer(data: data) {
            player = direct
        } else {
            player = try AVAudioPlayer(data: data, fileTypeHint: AVFileType.mp3.rawValue)
        }
        player.volume = volume
        let samples16k = LivePortraitAudioDecoder.decodeMono16k(data) ?? []
        try Task.checkCancellation()
        return (player, samples16k)
    }

    nonisolated private static func buildLipTimeline(
        samples16k: [Float],
        text: String,
        timings: [LivePortraitCharTiming]? = nil
    ) async -> [LivePortraitVoicePose] {
        guard !samples16k.isEmpty else { return [] }
        return samples16k.withUnsafeBufferPointer {
            LivePortraitVoicePose.analyze($0, rate: LivePortraitAudioDecoder.sampleRate, text: text, charTimings: timings)
        }
    }

    func mouthPose(at time: Double) -> LivePortraitVoicePose {
        guard !lipTimeline.isEmpty else {
            return LivePortraitVoicePose(open: liveMouthLevel, shape: liveVisemeKind == 1 ? -1 : (liveVisemeKind == 2 ? 1 : 0))
        }
        return LivePortraitVoicePose.sample(lipTimeline, at: time)
    }

    private func startAudioMetering() {
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.lipTimeline.isEmpty, let player = self.currentPlayer, player.isPlaying else { return }
                player.updateMeters()
                let avgDb = player.averagePower(forChannel: 0)
                let lin = pow(10.0, avgDb / 20.0)
                self.liveMouthLevel = lin < 0.015 ? 0 : min(1.0, pow(lin * 2.4, 1.25))
                self.liveVisemeKind = 0
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func startLocalSpeechMetering() {
        stopMetering()
        localMouthDecayAt = 0
        let startedAt = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isSpeaking else {
                    self?.liveMouthLevel = 0
                    return
                }
                let now = CACurrentMediaTime()
                if self.localMouthDecayAt > 0 {
                    if now < self.localMouthDecayAt {
                        let rem = Float((self.localMouthDecayAt - now) / 0.24)
                        let pulse = 0.45 + 0.55 * abs(sin(Float(now) * 18.0))
                        self.liveMouthLevel = min(1.0, max(0.0, rem * pulse))
                    } else {
                        self.liveMouthLevel *= 0.80
                    }
                } else if now - startedAt > 0.12 {
                    // Fallback syllable cadence if macOS Enhanced/Siri voice omits willSpeakRange callbacks
                    let t = Float(now - startedAt)
                    let syl = max(0.0, sin(t * 14.0) * 0.55 + 0.45) * (0.62 + 0.38 * sin(t * 5.7))
                    self.liveMouthLevel = min(1.0, syl)
                    self.liveVisemeKind = Int(t * 3.2) % 3
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func stopMetering() {
        meterTimer?.invalidate()
        meterTimer = nil
        lipTimeline.removeAll(keepingCapacity: false)
        liveMouthLevel = 0
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.currentPlayer === player else { return }
            self.currentPlayer = nil
            self.stopMetering()
            let gen = self.streamGeneration
            if self.streamIndex + 1 < self.streamChunks.count {
                if LivePortraitStore.shared.canUseDittoSpeech {
                    LivePortraitSpeechEngine.shared.stopSpeech(fadeOut: true)
                }
                self.streamIndex += 1
                let ready = self.prefetchedChunk
                self.prefetchedChunk = nil
                let pending = self.prefetchTask
                self.prefetchTask = nil
                self.currentTask?.cancel()
                self.currentTask = Task { [weak self] in
                    guard let self else { return }
                    let nextResult: Result<PreparedChunk, Error>?
                    if let ready {
                        nextResult = ready
                    } else {
                        self.isLoading = true
                        nextResult = await pending?.value
                    }
                    guard !Task.isCancelled, self.streamGeneration == gen else { return }
                    let next: PreparedChunk
                    switch nextResult {
                    case .success(let chunk):
                        next = chunk
                    case .failure(let error):
                        if !(error is CancellationError) {
                            self.lastError = error.localizedDescription
                        }
                        self.finishStream()
                        return
                    case nil:
                        self.finishStream()
                        return
                    }
                    self.currentSpeechReaction = LivePortraitVoicePose.speechReaction(for: next.text)
                    self.speechReactionToken = UUID()
                    let started = await self.startPrepared(next, gen: gen, preparePortraitFirst: true)
                    guard !Task.isCancelled, self.streamGeneration == gen else { return }
                    guard started else {
                        self.lastError = LT("Не удалось воспроизвести аудио")
                        self.finishStream()
                        return
                    }
                    if self.streamIndex + 1 < self.streamChunks.count {
                        self.schedulePrefetch(for: self.streamIndex + 1, gen: gen)
                    }
                }
                return
            }
            self.finishStream()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        let full = utterance.speechString as NSString
        let word = (characterRange.location + characterRange.length <= full.length)
            ? full.substring(with: characterRange).lowercased()
            : ""
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.localMouthDecayAt = CACurrentMediaTime() + 0.24
            self.liveMouthLevel = 0.85
            if word.contains(where: { "оуёou".contains($0) }) { self.liveVisemeKind = 1 }
            else if word.contains(where: { "иеэейiy".contains($0) }) { self.liveVisemeKind = 2 }
            else { self.liveVisemeKind = 0 }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, !self.localSynthesizer.isSpeaking, !self.isLoading, self.currentPlayer == nil else { return }
            self.stopMetering()
            self.isSpeaking = false
            self.activeText = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, !self.localSynthesizer.isSpeaking, !self.isLoading, self.currentPlayer == nil else { return }
            self.stopMetering()
            self.isSpeaking = false
            self.activeText = nil
        }
    }

    private static func postTTSJSON(
        url: URL,
        body: [String: Any],
        headers: [String: String],
        timeout: TimeInterval = 30,
        provider: String
    ) async throws -> Data {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw NSError(domain: "VoiceTTS", code: status, userInfo: [
                NSLocalizedDescriptionKey: parseAPIError(data: data, status: status, provider: provider),
            ])
        }
        return data
    }

    private static func fetchOpenAITTS(
        apiKey: String,
        model: String,
        voice: String,
        instructions: String,
        text: String
    ) async throws -> Data {
        guard let url = URL(string: "https://api.openai.com/v1/audio/speech") else {
            throw NSError(domain: "VoiceTTS", code: -1, userInfo: [NSLocalizedDescriptionKey: LT("Некорректный URL OpenAI")])
        }
        var body: [String: Any] = [
            "model": model,
            "voice": voice,
            "input": text,
            "response_format": "mp3",
        ]
        if !instructions.isEmpty && !model.hasPrefix("tts-1") {
            body["instructions"] = instructions
        }
        return try await postTTSJSON(
            url: url,
            body: body,
            headers: ["Authorization": "Bearer \(apiKey)"],
            timeout: 25,
            provider: "OpenAI"
        )
    }

    private static func fetchGeminiTTS(
        apiKey: String,
        model: String,
        voice: String,
        instructions: String,
        text: String
    ) async throws -> Data {
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent") else {
            throw NSError(domain: "VoiceTTS", code: -1, userInfo: [NSLocalizedDescriptionKey: LT("Некорректный URL Gemini")])
        }
        let prompt = instructions.isEmpty ? text : "Speak with this style (\(instructions)):\n\(text)"
        let body: [String: Any] = [
            "contents": [
                ["parts": [["text": prompt]]],
            ],
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": [
                    "voiceConfig": [
                        "prebuiltVoiceConfig": [
                            "voiceName": voice,
                        ],
                    ],
                ],
            ],
        ]
        let data = try await postTTSJSON(
            url: url,
            body: body,
            headers: ["x-goog-api-key": apiKey],
            provider: "Gemini"
        )

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let inline = parts.compactMap({ $0["inlineData"] as? [String: Any] }).first,
              let b64 = inline["data"] as? String,
              let rawAudio = Data(base64Encoded: b64) else {
            throw NSError(domain: "VoiceTTS", code: -2, userInfo: [
                NSLocalizedDescriptionKey: LT("Gemini не вернул аудиоданные"),
            ])
        }

        let mime = (inline["mimeType"] as? String)?.lowercased() ?? ""
        if mime.contains("pcm") || mime.contains("l16") {
            let rate = parseSampleRate(fromMimeType: mime)
            return wrapPCM16AsWAV(rawAudio, sampleRate: rate, channels: 1)
        }
        return rawAudio
    }

    func refreshElevenLabsVoices() {
        guard !isLoadingElevenVoices,
              let apiKey = VoiceTTSProvider.elevenlabs.resolveAPIKey() else { return }
        isLoadingElevenVoices = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isLoadingElevenVoices = false }
            guard let url = URL(string: "https://api.elevenlabs.io/v1/voices") else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 15
            req.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status),
                      let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let list = json["voices"] as? [[String: Any]] else {
                    self.lastError = Self.parseAPIError(data: data, status: status, provider: "ElevenLabs")
                    return
                }
                var parsed: [(id: String, label: String)] = []
                var seen = Set<String>()
                for item in list {
                    guard let id = item["voice_id"] as? String, !id.isEmpty,
                          let name = item["name"] as? String, !name.isEmpty,
                          seen.insert(id).inserted else { continue }
                    let category = (item["category"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let suffix = (category.isEmpty || category == "premade") ? "" : " (\(category))"
                    parsed.append((id, "\(name)\(suffix)"))
                }
                if !parsed.isEmpty {
                    self.elevenLabsVoices = parsed
                    self.lastError = nil
                }
            } catch {
                self.lastError = error.localizedDescription
            }
        }
    }

    private static func fetchElevenLabsTTS(
        apiKey: String,
        model: String,
        voiceId: String,
        text: String,
        previousText: String? = nil,
        nextText: String? = nil
    ) async throws -> (Data, [LivePortraitCharTiming]?) {
        let safeVoice = voiceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeVoice.isEmpty,
              let encoded = safeVoice.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.elevenlabs.io/v1/text-to-speech/\(encoded)/with-timestamps") else {
            throw NSError(domain: "VoiceTTS", code: -1, userInfo: [NSLocalizedDescriptionKey: LT("Некорректный Voice ID ElevenLabs")])
        }
        var body: [String: Any] = [
            "text": text,
            "model_id": model.isEmpty ? VoiceTTSPrefs.defaultElevenLabsModel : model,
            "voice_settings": [
                "stability": 0.5,
                "similarity_boost": 0.75,
            ],
        ]
        if let previousText, !previousText.isEmpty {
            body["previous_text"] = previousText
        }
        if let nextText, !nextText.isEmpty {
            body["next_text"] = nextText
        }
        let data = try await postTTSJSON(
            url: url,
            body: body,
            headers: ["xi-api-key": apiKey, "Accept": "application/json"],
            provider: "ElevenLabs"
        )
        struct ELAlignment: Decodable {
            let characters: [String]
            let character_start_times_seconds: [Double]
            let character_end_times_seconds: [Double]
        }
        struct ELTimestampResponse: Decodable {
            let audio_base64: String
            let alignment: ELAlignment?
            let normalized_alignment: ELAlignment?
        }
        let decoded = try JSONDecoder().decode(ELTimestampResponse.self, from: data)
        guard let audio = Data(base64Encoded: decoded.audio_base64) else {
            throw NSError(domain: "VoiceTTS", code: -2, userInfo: [
                NSLocalizedDescriptionKey: LT("ElevenLabs не вернул аудиоданные"),
            ])
        }
        if let align = decoded.normalized_alignment ?? decoded.alignment,
           align.characters.count == align.character_start_times_seconds.count,
           align.characters.count == align.character_end_times_seconds.count {
            var timings: [LivePortraitCharTiming] = []
            timings.reserveCapacity(align.characters.count)
            for i in align.characters.indices {
                guard let ch = align.characters[i].first else { continue }
                timings.append(LivePortraitCharTiming(
                    character: ch,
                    startSec: align.character_start_times_seconds[i],
                    endSec: align.character_end_times_seconds[i]
                ))
            }
            return (audio, timings.isEmpty ? nil : timings)
        }
        return (audio, nil)
    }

    private static func fetchDeepSeekTTS(
        apiKey: String,
        voiceId: String,
        text: String
    ) async throws -> Data {
        guard let url = URL(string: "https://api.deepseek.com/v1/tools/tts") else {
            throw NSError(domain: "VoiceTTS", code: -1, userInfo: [NSLocalizedDescriptionKey: LT("Некорректный URL DeepSeek")])
        }
        let body: [String: Any] = [
            "text": text,
            "voice_id": voiceId.isEmpty ? VoiceTTSPrefs.defaultDeepSeekVoice : voiceId,
            "format": "wav",
            "filter_markdown": true,
        ]
        return try await postTTSJSON(
            url: url,
            body: body,
            headers: ["Authorization": "Bearer \(apiKey)"],
            provider: "DeepSeek"
        )
    }

    private static func parseAPIError(data: Data, status: Int, provider: String) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let msg = ((json["error"] as? [String: Any])?["message"] as? String)
                ?? ((json["detail"] as? [String: Any])?["message"] as? String)
                ?? (json["detail"] as? String)
            if let msg, !msg.isEmpty {
                let short = msg.count > 140 ? String(msg.prefix(140)) + "…" : msg
                return "\(provider) HTTP \(status): \(short)"
            }
        }
        return "\(provider) HTTP \(status)"
    }
}
