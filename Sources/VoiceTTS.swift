import AppKit
import AVFoundation
import CoreAudio
import QuartzCore
import SwiftUI

enum VoiceTTSProvider: String, CaseIterable, Identifiable {
    case openai
    case gemini
    case elevenlabs
    case deepseek
    case local

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openai: "OpenAI"
        case .gemini: "Gemini"
        case .elevenlabs: "ElevenLabs"
        case .deepseek: "DeepSeek"
        case .local: "macOS"
        }
    }

    var requiresAPIKey: Bool {
        self != .local
    }

    var supportsInstructions: Bool {
        self == .openai || self == .gemini
    }

    var configPath: String {
        switch self {
        case .openai: "~/.config/openai/config.json"
        case .gemini: "~/.config/gemini/config.json"
        case .elevenlabs: "~/.config/elevenlabs/config.json"
        case .deepseek: "~/.config/deepseek/config.json"
        case .local: ""
        }
    }

    var envKeyName: String {
        switch self {
        case .openai: "OPENAI_API_KEY"
        case .gemini: "GEMINI_API_KEY"
        case .elevenlabs: "ELEVENLABS_API_KEY"
        case .deepseek: "DEEPSEEK_API_KEY"
        case .local: ""
        }
    }

    var aiBrainProvider: AIProviderKind? {
        switch self {
        case .openai: .openai
        case .gemini: .gemini
        case .deepseek: .deepseek
        case .elevenlabs, .local: nil
        }
    }

    var modelPresets: [String] {
        switch self {
        case .openai:
            ["gpt-4o-mini-tts", "tts-1", "tts-1-hd"]
        case .gemini:
            [
                "gemini-3.8-flash-tts",
                "gemini-3.8-flash-lite-tts",
                "gemini-3.1-flash-tts-preview",
                "gemini-2.5-flash-preview-tts",
                "gemini-2.5-pro-preview-tts",
            ]
        case .elevenlabs:
            [
                "eleven_flash_v2_5",
                "eleven_v3",
                "eleven_multilingual_v2",
            ]
        case .deepseek, .local:
            []
        }
    }

    var voicePresets: [(id: String, label: String)] {
        switch self {
        case .openai:
            [
                ("marin", "Marin"),
                ("coral", LT("Coral (чистый)")),
                ("sage", LT("Sage (спокойный)")),
                ("shimmer", LT("Shimmer (мягкий)")),
                ("nova", LT("Nova (яркий)")),
                ("alloy", LT("Alloy (нейтральный)")),
                ("ash", LT("Ash (тёплый)")),
                ("ballad", "Ballad"),
                ("cedar", "Cedar"),
                ("echo", LT("Echo (глубокий)")),
                ("fable", LT("Fable (выразительный)")),
                ("onyx", LT("Onyx (плотный)")),
                ("verse", "Verse"),
            ]
        case .gemini:
            [
                ("Aoede", LT("Aoede (мягкий жен.)")),
                ("Zephyr", LT("Zephyr (светлый жен.)")),
                ("Kore", LT("Kore (уверенный жен.)")),
                ("Leda", LT("Leda (живой жен.)")),
                ("Puck", LT("Puck (бодрый муж.)")),
                ("Fenrir", LT("Fenrir (муж.)")),
                ("Charon", LT("Charon (муж.)")),
                ("Orus", LT("Orus (муж.)")),
                ("Sulafat", LT("Sulafat (тёплый)")),
                ("Vindemiatrix", LT("Vindemiatrix (мягкий)")),
            ]
        case .elevenlabs:
            [
                ("21m00Tcm4TlvDq8ikWAM", LT("Rachel (тёплый жен.)")),
                ("EXAVITQu4vr4xnSDxMaL", LT("Sarah (мягкий жен.)")),
                ("FGY2WhTYpPnrIDTdsKH5", LT("Laura (живой жен.)")),
                ("9BWtsMINqrJLrRacOk9x", LT("Aria (выразительный жен.)")),
                ("Xb7hH8MSUJpSbSDYk0k2", LT("Alice (уверенный жен.)")),
                ("pFZP5JQG7iQjIQuC4Bku", LT("Lily (бархатный жен.)")),
                ("JBFqnCBsd6RMkjVDRZzb", LT("George (глубокий муж.)")),
                ("CwhRBWXzGAHq8TQ4Fs17", LT("Roger (спокойный муж.)")),
            ]
        case .deepseek:
            [
                ("stella", LT("Stella (жен.)")),
                ("tide", LT("Tide (муж.)")),
            ]
        case .local:
            availableLocalVoices()
        }
    }

    static func readConfigDict(at path: String) -> [String: Any]? {
        guard !path.isEmpty else { return nil }
        let expanded = (path as NSString).expandingTildeInPath
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: expanded)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json
    }

    @MainActor
    func resolveAPIKeyWithSource() -> (key: String?, sourceLabel: String?) {
        guard requiresAPIKey else { return (nil, nil) }
        if let json = Self.readConfigDict(at: configPath) {
            for field in ["api_key", "xi_api_key", "apiKey", "key"] {
                if let raw = json[field] as? String {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return (trimmed, configPath) }
                }
            }
        }
        if let env = ProcessInfo.processInfo.environment[envKeyName] {
            let trimmed = env.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return (trimmed, "$\(envKeyName)") }
        }
        if let brainKind = aiBrainProvider,
           let brainKey = AIConfigStore.shared.resolveAPIKey(for: brainKind).key {
            return (brainKey, LT("Нейросети"))
        }
        return (nil, nil)
    }

    @MainActor
    func resolveAPIKey() -> String? {
        resolveAPIKeyWithSource().key
    }
}

private var cachedLocalVoicesList: [(id: String, label: String)]?

func availableLocalVoices() -> [(id: String, label: String)] {
    if let cached = cachedLocalVoicesList { return cached }
    let voices = AVSpeechSynthesisVoice.speechVoices()
    let qualityRank: (AVSpeechSynthesisVoiceQuality) -> Int = { q in
        switch q {
        case .premium: 3
        case .enhanced: 2
        default: 1
        }
    }
    let qualitySuffix: (AVSpeechSynthesisVoiceQuality) -> String = { q in
        switch q {
        case .premium: " · Premium"
        case .enhanced: " · Enhanced"
        default: ""
        }
    }
    let filtered = voices.filter { v in
        let lang = v.language.lowercased()
        return lang.hasPrefix("ru") || lang.hasPrefix("en-us") || lang.hasPrefix("en-gb")
    }
    let sorted = filtered.sorted { a, b in
        let aRu = a.language.lowercased().hasPrefix("ru")
        let bRu = b.language.lowercased().hasPrefix("ru")
        if aRu != bRu { return aRu }
        let qa = qualityRank(a.quality)
        let qb = qualityRank(b.quality)
        if qa != qb { return qa > qb }
        return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
    var seen = Set<String>()
    var result: [(id: String, label: String)] = []
    for v in sorted where seen.insert(v.identifier).inserted {
        let langTag = v.language.lowercased().hasPrefix("ru") ? "RU" : "EN"
        result.append((v.identifier, "\(v.name) (\(langTag)\(qualitySuffix(v.quality)))"))
    }
    if result.isEmpty, let fallback = AVSpeechSynthesisVoice(language: "ru-RU") ?? AVSpeechSynthesisVoice(language: "en-US") {
        result.append((fallback.identifier, fallback.name))
    }
    cachedLocalVoicesList = result
    return result
}

func defaultLocalVoiceIdentifier() -> String {
    availableLocalVoices().first?.id ?? AVSpeechSynthesisVoice(language: "ru-RU")?.identifier ?? ""
}

enum VoiceTTSPrefs {
    private static let enabledKey = "companion-tts-enabled"
    private static let autoSpeakKey = "companion-tts-auto-speak"
    private static let providerKey = "companion-tts-provider"
    private static let openaiModelKey = "companion-tts-openai-model"
    private static let openaiVoiceKey = "companion-tts-openai-voice"
    private static let geminiModelKey = "companion-tts-gemini-model"
    private static let geminiVoiceKey = "companion-tts-gemini-voice"
    private static let elevenLabsModelKey = "companion-tts-elevenlabs-model"
    private static let elevenLabsVoiceKey = "companion-tts-elevenlabs-voice"
    private static let deepSeekVoiceKey = "companion-tts-deepseek-voice"
    private static let localVoiceKey = "companion-tts-local-voice"
    private static let localRateKey = "companion-tts-local-rate"
    private static let instructionsKey = "companion-tts-instructions"
    private static let muteOnCallsKey = "companion-tts-mute-on-calls"
    private static let volumeKey = "companion-tts-volume"

    static let defaultOpenAIModel = "gpt-4o-mini-tts"
    static let defaultOpenAIVoice = "marin"
    static let defaultGeminiModel = "gemini-3.8-flash-tts"
    static let defaultGeminiVoice = "Aoede"
    static let defaultElevenLabsModel = "eleven_flash_v2_5"
    static let defaultElevenLabsVoice = "21m00Tcm4TlvDq8ikWAM"
    static let defaultDeepSeekVoice = "stella"

    private static func elevenLabsConfigString(_ key: String) -> String? {
        guard let dict = VoiceTTSProvider.readConfigDict(at: VoiceTTSProvider.elevenlabs.configPath),
              let raw = dict[key] as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var autoSpeak: Bool {
        get {
            guard UserDefaults.standard.object(forKey: autoSpeakKey) != nil else { return true }
            return UserDefaults.standard.bool(forKey: autoSpeakKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: autoSpeakKey) }
    }

    static var provider: VoiceTTSProvider {
        get {
            guard let raw = UserDefaults.standard.string(forKey: providerKey),
                  let p = VoiceTTSProvider(rawValue: raw) else { return .openai }
            return p
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: providerKey) }
    }

    static var openaiModel: String {
        get {
            let val = UserDefaults.standard.string(forKey: openaiModelKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return val.isEmpty ? defaultOpenAIModel : val
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: openaiModelKey) }
    }

    static var openaiVoice: String {
        get {
            let val = UserDefaults.standard.string(forKey: openaiVoiceKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return val.isEmpty ? defaultOpenAIVoice : val
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: openaiVoiceKey) }
    }

    static var geminiModel: String {
        get {
            let val = UserDefaults.standard.string(forKey: geminiModelKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return val.isEmpty ? defaultGeminiModel : val
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: geminiModelKey) }
    }

    static var geminiVoice: String {
        get {
            let val = UserDefaults.standard.string(forKey: geminiVoiceKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return val.isEmpty ? defaultGeminiVoice : val
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: geminiVoiceKey) }
    }

    static var elevenLabsModel: String {
        get {
            let val = UserDefaults.standard.string(forKey: elevenLabsModelKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !val.isEmpty { return val }
            return elevenLabsConfigString("default_model_id") ?? defaultElevenLabsModel
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: elevenLabsModelKey) }
    }

    static var elevenLabsVoice: String {
        get {
            let val = UserDefaults.standard.string(forKey: elevenLabsVoiceKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !val.isEmpty { return val }
            return elevenLabsConfigString("default_voice_id") ?? defaultElevenLabsVoice
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: elevenLabsVoiceKey) }
    }

    static var deepSeekVoice: String {
        get {
            let val = UserDefaults.standard.string(forKey: deepSeekVoiceKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return val.isEmpty ? defaultDeepSeekVoice : val
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: deepSeekVoiceKey) }
    }

    static var localVoice: String {
        get {
            let val = UserDefaults.standard.string(forKey: localVoiceKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return val.isEmpty ? defaultLocalVoiceIdentifier() : val
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: localVoiceKey) }
    }

    static var localRate: Double {
        get {
            guard UserDefaults.standard.object(forKey: localRateKey) != nil else { return 0.50 }
            return min(0.65, max(0.35, UserDefaults.standard.double(forKey: localRateKey)))
        }
        set { UserDefaults.standard.set(min(0.65, max(0.35, newValue)), forKey: localRateKey) }
    }

    static var instructions: String {
        get { UserDefaults.standard.string(forKey: instructionsKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: instructionsKey) }
    }

    static var muteOnCalls: Bool {
        get {
            guard UserDefaults.standard.object(forKey: muteOnCallsKey) != nil else { return true }
            return UserDefaults.standard.bool(forKey: muteOnCallsKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: muteOnCallsKey) }
    }

    static var volume: Double {
        get {
            guard UserDefaults.standard.object(forKey: volumeKey) != nil else { return 0.85 }
            return min(1.0, max(0.1, UserDefaults.standard.double(forKey: volumeKey)))
        }
        set { UserDefaults.standard.set(min(1.0, max(0.1, newValue)), forKey: volumeKey) }
    }

    static func activeModel(for provider: VoiceTTSProvider) -> String {
        switch provider {
        case .openai: openaiModel
        case .gemini: geminiModel
        case .elevenlabs: elevenLabsModel
        case .deepseek: "deepseek-tts"
        case .local: "macOS"
        }
    }

    static func activeVoice(for provider: VoiceTTSProvider) -> String {
        switch provider {
        case .openai: openaiVoice
        case .gemini: geminiVoice
        case .elevenlabs: elevenLabsVoice
        case .deepseek: deepSeekVoice
        case .local: localVoice
        }
    }
}

/// Wraps raw signed 16-bit little-endian PCM (e.g. Gemini TTS `audio/L16;rate=24000`) into a RIFF/WAVE buffer for NSSound.
func wrapPCM16AsWAV(_ pcm: Data, sampleRate: UInt32 = 24_000, channels: UInt16 = 1) -> Data {
    let bitsPerSample: UInt16 = 16
    let byteRate: UInt32 = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
    let blockAlign: UInt16 = channels * (bitsPerSample / 8)
    let dataSize = UInt32(min(pcm.count, Int(UInt32.max - 36)))
    let riffSize = UInt32(36) &+ dataSize

    var header = Data(capacity: 44 + pcm.count)
    header.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
    var leRiff = riffSize.littleEndian
    header.append(Data(bytes: &leRiff, count: 4))
    header.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
    header.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
    var fmtSize = UInt32(16).littleEndian
    header.append(Data(bytes: &fmtSize, count: 4))
    var audioFormat = UInt16(1).littleEndian // PCM
    header.append(Data(bytes: &audioFormat, count: 2))
    var leChannels = channels.littleEndian
    header.append(Data(bytes: &leChannels, count: 2))
    var leRate = sampleRate.littleEndian
    header.append(Data(bytes: &leRate, count: 4))
    var leByteRate = byteRate.littleEndian
    header.append(Data(bytes: &leByteRate, count: 4))
    var leBlockAlign = blockAlign.littleEndian
    header.append(Data(bytes: &leBlockAlign, count: 2))
    var leBits = bitsPerSample.littleEndian
    header.append(Data(bytes: &leBits, count: 2))
    header.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
    var leDataSize = dataSize.littleEndian
    header.append(Data(bytes: &leDataSize, count: 4))
    header.append(pcm)
    return header
}

func parseSampleRate(fromMimeType mime: String?) -> UInt32 {
    guard let mime else { return 24_000 }
    for part in mime.split(separator: ";") {
        let kv = part.trimmingCharacters(in: .whitespaces).lowercased()
        if kv.hasPrefix("rate="), let r = UInt32(kv.dropFirst(5)), r >= 8000, r <= 96000 {
            return r
        }
    }
    return 24_000
}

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
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw NSError(domain: "VoiceTTS", code: status, userInfo: [
                NSLocalizedDescriptionKey: parseAPIError(data: data, status: status, provider: "OpenAI"),
            ])
        }
        return data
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
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw NSError(domain: "VoiceTTS", code: status, userInfo: [
                NSLocalizedDescriptionKey: parseAPIError(data: data, status: status, provider: "Gemini"),
            ])
        }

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
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw NSError(domain: "VoiceTTS", code: status, userInfo: [
                NSLocalizedDescriptionKey: parseAPIError(data: data, status: status, provider: "ElevenLabs"),
            ])
        }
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
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw NSError(domain: "VoiceTTS", code: status, userInfo: [
                NSLocalizedDescriptionKey: parseAPIError(data: data, status: status, provider: "DeepSeek"),
            ])
        }
        return data
    }

    private static func parseAPIError(data: Data, status: Int, provider: String) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = json["error"] as? [String: Any],
               let msg = err["message"] as? String, !msg.isEmpty {
                let short = msg.count > 140 ? String(msg.prefix(140)) + "…" : msg
                return "\(provider) HTTP \(status): \(short)"
            }
            if let detail = json["detail"] as? [String: Any],
               let msg = detail["message"] as? String, !msg.isEmpty {
                let short = msg.count > 140 ? String(msg.prefix(140)) + "…" : msg
                return "\(provider) HTTP \(status): \(short)"
            }
            if let detailStr = json["detail"] as? String, !detailStr.isEmpty {
                let short = detailStr.count > 140 ? String(detailStr.prefix(140)) + "…" : detailStr
                return "\(provider) HTTP \(status): \(short)"
            }
        }
        return "\(provider) HTTP \(status)"
    }
}
