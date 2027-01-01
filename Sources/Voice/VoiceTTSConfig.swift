import AVFoundation
import Foundation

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

    private static func trimmedString(forKey key: String, default fallback: String) -> String {
        let val = UserDefaults.standard.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return val.isEmpty ? fallback : val
    }

    private static func setTrimmed(_ value: String, forKey key: String) {
        UserDefaults.standard.set(value.trimmingCharacters(in: .whitespacesAndNewlines), forKey: key)
    }

    static var openaiModel: String {
        get { trimmedString(forKey: openaiModelKey, default: defaultOpenAIModel) }
        set { setTrimmed(newValue, forKey: openaiModelKey) }
    }

    static var openaiVoice: String {
        get { trimmedString(forKey: openaiVoiceKey, default: defaultOpenAIVoice) }
        set { setTrimmed(newValue, forKey: openaiVoiceKey) }
    }

    static var geminiModel: String {
        get { trimmedString(forKey: geminiModelKey, default: defaultGeminiModel) }
        set { setTrimmed(newValue, forKey: geminiModelKey) }
    }

    static var geminiVoice: String {
        get { trimmedString(forKey: geminiVoiceKey, default: defaultGeminiVoice) }
        set { setTrimmed(newValue, forKey: geminiVoiceKey) }
    }

    static var elevenLabsModel: String {
        get { trimmedString(forKey: elevenLabsModelKey, default: elevenLabsConfigString("default_model_id") ?? defaultElevenLabsModel) }
        set { setTrimmed(newValue, forKey: elevenLabsModelKey) }
    }

    static var elevenLabsVoice: String {
        get { trimmedString(forKey: elevenLabsVoiceKey, default: elevenLabsConfigString("default_voice_id") ?? defaultElevenLabsVoice) }
        set { setTrimmed(newValue, forKey: elevenLabsVoiceKey) }
    }

    static var deepSeekVoice: String {
        get { trimmedString(forKey: deepSeekVoiceKey, default: defaultDeepSeekVoice) }
        set { setTrimmed(newValue, forKey: deepSeekVoiceKey) }
    }

    static var localVoice: String {
        get { trimmedString(forKey: localVoiceKey, default: defaultLocalVoiceIdentifier()) }
        set { setTrimmed(newValue, forKey: localVoiceKey) }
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

