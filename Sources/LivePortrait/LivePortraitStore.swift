import AppKit
import SwiftUI
import Metal
import Combine

// MARK: - Live Portrait Types & Preferences

enum LivePortraitFrameStyle: Int, CaseIterable, Identifiable, Codable {
    case circle = 0
    case card = 1

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .circle: return LT("Круг")
        case .card: return LT("Карта")
        }
    }

    var symbol: String {
        switch self {
        case .circle: return "circle"
        case .card: return "rectangle.roundedtop"
        }
    }
}

enum LivePortraitReaction: Int, CaseIterable, Identifiable {
    case none = 0
    case smile = 1
    case wink = 2
    case talk = 3
    case surprised = 4
    case coySmile = 5
    case shySmile = 6
    case kiss = 7
    case airKiss = 8
    case curious = 9
    case dreamy = 10
    case winkRight = 11
    case sly = 12
    case pout = 13
    case flustered = 14
    case skeptical = 15
    case stifledLaugh = 16
    case eyeRoll = 17
    case thinking = 18
    case laugh = 19
    case sleepy = 20
    case stern = 21
    case angry = 22
    case smirk = 23
    case annoyed = 24
    case plead = 25
    case awe = 26
    case bored = 27
    case nod = 28
    case shakeHead = 29
    case sigh = 30
    case sad = 31
    case sneeze = 32
    case sultry = 33
    case headTilt = 34
    case tease = 35

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .none: return LT("Живая")
        case .smile: return LT("Улыбка")
        case .coySmile: return LT("Кокетка")
        case .shySmile: return LT("Застенчивая")
        case .wink: return LT("Подмиг")
        case .winkRight: return LT("Подмиг правым")
        case .kiss: return LT("Чмок")
        case .airKiss: return LT("Воздушный поцелуй")
        case .curious: return LT("Любопытная")
        case .dreamy: return LT("Мечтательная")
        case .sly: return LT("Хитренькая")
        case .pout: return LT("Надула губки")
        case .flustered: return LT("Смутилась")
        case .skeptical: return LT("Недоверчивая")
        case .stifledLaugh: return LT("Сдерживает смех")
        case .eyeRoll: return LT("Закатила глаза")
        case .thinking: return LT("Задумалась")
        case .laugh: return LT("Смеётся")
        case .sleepy: return LT("Сонная")
        case .stern: return LT("Строгая")
        case .angry: return LT("Злая")
        case .smirk: return LT("Ухмылка")
        case .annoyed: return LT("Раздражена")
        case .plead: return LT("Просит")
        case .awe: return LT("Восхищение")
        case .bored: return LT("Скучает")
        case .nod: return LT("Кивок")
        case .shakeHead: return LT("Не-а")
        case .sigh: return LT("Вздох")
        case .sad: return LT("Сочувствие")
        case .sneeze: return LT("Апчхи!")
        case .sultry: return LT("Томная")
        case .headTilt: return LT("Заинтересована")
        case .tease: return LT("Дразнит")
        case .surprised: return LT("Ого!")
        case .talk: return LT("Говорит")
        }
    }

    static func forIncomingEffect(_ effect: String) -> LivePortraitReaction {
        switch effect {
        case "wink": return .wink
        case "heart": return .airKiss
        case "wave": return .smile
        case "hop": return .laugh
        case "pet": return .shySmile
        case "doze": return .sleepy
        case "coffee": return .dreamy
        case "comet": return .awe
        case "confetti": return .laugh
        default: return .smile
        }
    }

    static func named(_ raw: String) -> LivePortraitReaction? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
        if let num = Int(key), let r = LivePortraitReaction(rawValue: num) { return r }
        switch key {
        case "smile": return .smile
        case "coysmile", "coy": return .coySmile
        case "shysmile", "shy": return .shySmile
        case "wink", "winkl", "winkleft": return .wink
        case "winkright", "winkr": return .winkRight
        case "kiss": return .kiss
        case "airkiss": return .airKiss
        case "curious": return .curious
        case "dreamy": return .dreamy
        case "surprised", "surp": return .surprised
        case "flustered": return .flustered
        case "skeptical": return .skeptical
        case "stifledlaugh": return .stifledLaugh
        case "sly": return .sly
        case "pout": return .pout
        case "eyeroll": return .eyeRoll
        case "thinking": return .thinking
        case "laugh": return .laugh
        case "sleepy": return .sleepy
        case "stern": return .stern
        case "angry": return .angry
        case "smirk": return .smirk
        case "annoyed": return .annoyed
        case "plead": return .plead
        case "awe": return .awe
        case "bored": return .bored
        case "nod", "yes": return .nod
        case "shakehead", "shake", "no": return .shakeHead
        case "sigh": return .sigh
        case "sad", "empathy": return .sad
        case "sneeze", "achoo": return .sneeze
        case "sultry", "seductive", "flirty": return .sultry
        case "headtilt", "tilt", "interested": return .headTilt
        case "tease", "teasing", "cheeky": return .tease
        default: return nil
        }
    }
}

struct LivePortraitEntry: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    let sourcePath: String
    let packFileName: String
    let thumbFileName: String
    let createdAt: TimeInterval
    var packSizeBytes: Int64
    var rimColorHex: String
    var isASTC: Bool
}

struct LivePortraitEyePoseBox {
    var leftCenter: SIMD2<Float> = SIMD2(0.42, 0.42)
    var leftRadius: SIMD2<Float> = SIMD2(0.055, 0.026)
    var rightCenter: SIMD2<Float> = SIMD2(0.58, 0.42)
    var rightRadius: SIMD2<Float> = SIMD2(0.055, 0.026)
    var eyeTilt: Float = 0
}

struct LivePortraitPack {
    let id: String
    let name: String
    let frames: MTLTexture         // GPU-private texture2d_array (512x512, speechSlices only: 11x7 grid + visemes + blinks)
    let fgMasks: MTLTexture        // GPU-private texture2d_array (128x128, r8Unorm silhouette alpha for base slices)
    let flows: MTLTexture          // GPU-private texture2d_array (128x128 x 272 slices, rg8Snorm bidirectional flows)
    let hairMask: MTLTexture       // 256x256 r8Unorm hair-strand mask
    let bgPlate: MTLTexture        // 256x256 rgba8Unorm inpainted background plate for layered 3D parallax
    let reactionStream: LivePortraitReactionStream // Reusable 52-slice GPU slot streamed on demand from .lp3
    let poseEyes: [[LivePortraitEyePoseBox]]
    let rimColor: SIMD4<Float>
    let isASTC: Bool
    let lipLine: SIMD4<Float>
    let mouthGrid: LivePortraitMouthGrid
    let sealCorrection: Float
    let lipCalibration: LivePortraitLipCalibration
}

enum LivePortraitModelPack: String, CaseIterable, Identifiable {
    case base
    case speech

    var id: String { rawValue }

    var archiveName: String {
        switch self {
        case .base:   return "liveportrait-coreml-v1.tar.gz"
        case .speech: return "ditto-speech-coreml-v1.tar.gz"
        }
    }

    var requiredItems: [String] {
        switch self {
        case .base:   return ["F.mlmodelc", "M.mlmodelc", "S.mlmodelc", "Wcore.mlmodelc", "Wtail.mlmodelc", "G.mlmodelc"]
        case .speech: return ["HuBERT.mlmodelc", "DittoLMDM.mlmodelc", "ditto_cfg.bin"]
        }
    }

    var approxMB: Int {
        switch self {
        case .base:   return 248
        case .speech: return 393
        }
    }

    var downloadURL: URL {
        let customBase = UserDefaults.standard.string(forKey: "live-portrait-models-base-url")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = (customBase?.isEmpty == false ? customBase! : "https://github.com/bulava92/dots-companion/releases/download/models-v1")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return URL(string: "\(base)/\(archiveName)")!
    }
}

private final class LivePortraitModelDownloader: NSObject, URLSessionDownloadDelegate {
    private var onProgress: ((Double, Int64, Int64) -> Void)?
    private var onFinish: ((Result<URL, Error>) -> Void)?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var destURL: URL?

    func start(
        url: URL,
        destURL: URL,
        onProgress: @escaping (Double, Int64, Int64) -> Void,
        onFinish: @escaping (Result<URL, Error>) -> Void
    ) {
        self.destURL = destURL
        self.onProgress = onProgress
        self.onFinish = onFinish
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 1800
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        self.session = s
        var req = URLRequest(url: url)
        req.setValue("DotsCompanion-ModelDownloader/1.0", forHTTPHeaderField: "User-Agent")
        let t = s.downloadTask(with: req)
        self.task = t
        t.resume()
    }

    func cancel() {
        task?.cancel()
        session?.invalidateAndCancel()
        session = nil
        task = nil
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let ratio = totalBytesExpectedToWrite > 0 ? min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))) : 0
        onProgress?(ratio, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        defer { self.session?.finishTasksAndInvalidate(); self.session = nil }
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = http.statusCode == 404
                ? L("Архив моделей ещё не опубликован в релизе (HTTP 404)", "Model archive is not published in release yet (HTTP 404)")
                : L("Ошибка загрузки моделей (HTTP \(http.statusCode))", "Model download failed (HTTP \(http.statusCode))")
            finishOnce(.failure(NSError(domain: "LivePortraitModels", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])))
            return
        }
        guard let dst = destURL else { return }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
            try fm.moveItem(at: location, to: dst)
            finishOnce(.success(dst))
        } catch {
            finishOnce(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        self.session?.finishTasksAndInvalidate()
        self.session = nil
        finishOnce(.failure(error))
    }

    private func finishOnce(_ result: Result<URL, Error>) {
        guard let cb = onFinish else { return }
        onFinish = nil
        cb(result)
    }
}

// MARK: - Live Portrait Store

@MainActor
final class LivePortraitStore: ObservableObject {
    static let shared = LivePortraitStore()

    static let portraitSizes: [Double] = [66, 96, 126, 156, 192, 228, 264]
    static var portraitSizeNames: [String] {
        [
            LT("Маленький"),
            LT("Обычный"),
            LT("Крупный"),
            LT("Огромный"),
            LT("Гигантский"),
            LT("Макси"),
            LT("Ультра")
        ]
    }

    private enum Keys {
        static let enabled = "live-portrait-enabled"
        static let activeId = "live-portrait-active-id"
        static let frameStyle = "live-portrait-frame-style"
        static let size = "live-portrait-size"
        static let idleEmotions = "live-portrait-idle-emotions"
        static let hairPhysics = "live-portrait-hair-physics"
        static let motionSensor = "live-portrait-motion-sensor"
        static let bakedLips = "live-portrait-baked-lips"
        static let lipSync = "live-portrait-lip-sync"
        static let themeFromPortrait = "live-portrait-theme-accent"
        static let hdrEnabled = "live-portrait-hdr-enabled"
        static let hdrHighlights = "live-portrait-hdr-highlights"
        static let hdrFrameGlow = "live-portrait-hdr-frame-glow"
    }

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Keys.enabled)
            if enabled {
                ensureActivePackLoaded()
            } else {
                unloadActivePack()
            }
        }
    }

    @Published var activePortraitId: String? {
        didSet {
            guard oldValue != activePortraitId else { return }
            invalidatePackRequest()
            LivePortraitSpeechEngine.shared.stopSpeech(fadeOut: false)
            UserDefaults.standard.set(activePortraitId, forKey: Keys.activeId)
            if enabled {
                ensureActivePackLoaded()
            }
        }
    }

    @Published var frameStyle: LivePortraitFrameStyle {
        didSet { UserDefaults.standard.set(frameStyle.rawValue, forKey: Keys.frameStyle) }
    }

    var onPortraitSizeChanged: ((Double, Double) -> Void)?

    @Published var portraitSize: Double {
        didSet {
            UserDefaults.standard.set(portraitSize, forKey: Keys.size)
            if abs(oldValue - portraitSize) > 0.01 {
                onPortraitSizeChanged?(oldValue, portraitSize)
            }
        }
    }

    @Published var idleEmotionsEnabled: Bool {
        didSet { UserDefaults.standard.set(idleEmotionsEnabled, forKey: Keys.idleEmotions) }
    }

    @Published var hairPhysicsEnabled: Bool {
        didSet { UserDefaults.standard.set(hairPhysicsEnabled, forKey: Keys.hairPhysics) }
    }

    @Published var motionSensorEnabled: Bool {
        didSet { UserDefaults.standard.set(motionSensorEnabled, forKey: Keys.motionSensor) }
    }

    @Published var bakedLips: Bool {
        didSet {
            UserDefaults.standard.set(bakedLips, forKey: Keys.bakedLips)
            if bakedLips { LivePortraitSpeechEngine.shared.unloadRuntimeNow() }
            else { prewarmSpeechIfNeeded() }
        }
    }

    @Published var lipSyncEnabled: Bool {
        didSet {
            UserDefaults.standard.set(lipSyncEnabled, forKey: Keys.lipSync)
            if lipSyncEnabled { prewarmSpeechIfNeeded() }
            else { LivePortraitSpeechEngine.shared.unloadRuntimeNow() }
        }
    }

    @Published var themeFromPortrait: Bool {
        didSet { UserDefaults.standard.set(themeFromPortrait, forKey: Keys.themeFromPortrait) }
    }

    @Published var hdrEnabled: Bool {
        didSet { UserDefaults.standard.set(hdrEnabled, forKey: Keys.hdrEnabled) }
    }

    @Published var hdrHighlights: Double {
        didSet { UserDefaults.standard.set(hdrHighlights, forKey: Keys.hdrHighlights) }
    }

    @Published var hdrFrameGlow: Double {
        didSet { UserDefaults.standard.set(hdrFrameGlow, forKey: Keys.hdrFrameGlow) }
    }

    @Published private(set) var entries: [LivePortraitEntry] = []
    @Published private(set) var loadedPack: LivePortraitPack? = nil
    @Published private(set) var isBaking = false
    @Published private(set) var isLoadingPack = false
    @Published private(set) var bakeProgress: Double = 0
    @Published private(set) var bakeStatusText: String = ""
    @Published var lastError: String? = nil
    @Published private(set) var modelsAvailable = false
    @Published private(set) var modelsSizeBytes: Int64 = 0
    @Published private(set) var speechModelsAvailable = false
    @Published private(set) var speechModelsSizeBytes: Int64 = 0
    @Published private(set) var installingPack: LivePortraitModelPack? = nil
    @Published private(set) var modelInstallProgress: Double = 0
    @Published private(set) var modelInstallStatus: String = ""
    @Published private(set) var isExtractingModelPack = false
    @Published private(set) var reactionRequest: (id: UUID, reaction: LivePortraitReaction)? = nil

    private let bgQueue = DispatchQueue(label: "guru.shd.dots.liveportrait", qos: .userInitiated)
    private let bakeQueue = DispatchQueue(label: "guru.shd.dots.liveportrait.bake", qos: .utility)
    private var sharedDevice: MTLDevice?
    private var sharedQueue: MTLCommandQueue?
    private var activeDownloader: LivePortraitModelDownloader?

    var isActiveOnScreen: Bool {
        enabled && loadedPack != nil
    }

    var expectsPortraitOnScreen: Bool {
        enabled && activeEntry != nil && (loadedPack != nil || isLoadingPack)
    }

    var activeEntry: LivePortraitEntry? {
        guard let id = activePortraitId else { return entries.first }
        return entries.first(where: { $0.id == id }) ?? entries.first
    }

    var effectiveAccentColor: Color? {
        guard enabled, themeFromPortrait, let entry = activeEntry else { return nil }
        return Color(hexString: entry.rimColorHex)
    }

    var cacheDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        let dir = appSupport.appendingPathComponent("DotsCompanion/live-portraits", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var legacyCacheDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("DotsCompanion/live-portraits", isDirectory: true)
    }

    nonisolated static var defaultModelDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("DotsCompanion/models", isDirectory: true)
    }

    var modelDirectory: URL { Self.defaultModelDirectory }

    var totalCacheBytes: Int64 {
        entries.reduce(0) { $0 + $1.packSizeBytes }
    }

    private var metadataURL: URL {
        cacheDirectory.appendingPathComponent("portraits.json")
    }

    private init() {
        let d = UserDefaults.standard
        self.enabled = d.bool(forKey: Keys.enabled)
        self.activePortraitId = d.string(forKey: Keys.activeId)
        self.frameStyle = LivePortraitFrameStyle(rawValue: d.integer(forKey: Keys.frameStyle)) ?? .circle
        let savedSize = d.double(forKey: Keys.size)
        if savedSize > 0 {
            self.portraitSize = Self.portraitSizes.min(by: { abs($0 - savedSize) < abs($1 - savedSize) }) ?? 156.0
        } else {
            self.portraitSize = 156.0
        }
        self.idleEmotionsEnabled = d.object(forKey: Keys.idleEmotions) == nil ? true : d.bool(forKey: Keys.idleEmotions)
        self.hairPhysicsEnabled = d.object(forKey: Keys.hairPhysics) == nil ? true : d.bool(forKey: Keys.hairPhysics)
        self.motionSensorEnabled = d.object(forKey: Keys.motionSensor) == nil ? true : d.bool(forKey: Keys.motionSensor)
        self.bakedLips = d.object(forKey: Keys.bakedLips) == nil || d.bool(forKey: Keys.bakedLips)
        self.lipSyncEnabled = d.object(forKey: Keys.lipSync) == nil ? false : d.bool(forKey: Keys.lipSync)
        self.themeFromPortrait = d.object(forKey: Keys.themeFromPortrait) == nil ? true : d.bool(forKey: Keys.themeFromPortrait)
        self.hdrEnabled = d.bool(forKey: Keys.hdrEnabled)
        self.hdrHighlights = d.object(forKey: Keys.hdrHighlights) == nil ? 0.75 : min(2.0, max(0.0, d.double(forKey: Keys.hdrHighlights)))
        self.hdrFrameGlow = d.object(forKey: Keys.hdrFrameGlow) == nil ? 0.85 : min(2.0, max(0.0, d.double(forKey: Keys.hdrFrameGlow)))

        migrateLegacyCacheIfNeeded()
        loadMetadata()
        refreshModelsStatus()
        if enabled {
            ensureActivePackLoaded()
        }
    }

    func refreshModelsStatus() {
        let req = ["F.mlmodelc", "M.mlmodelc", "S.mlmodelc", "Wcore.mlmodelc", "Wtail.mlmodelc", "G.mlmodelc"]
        let fm = FileManager.default
        let dir = modelDirectory
        let allExist = req.allSatisfy { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
        modelsAvailable = allExist
        if allExist {
            var total: Int64 = 0
            for name in req {
                let sub = dir.appendingPathComponent(name)
                if let enumerator = fm.enumerator(at: sub, includingPropertiesForKeys: [.fileSizeKey]) {
                    for case let url as URL in enumerator {
                        if let sz = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                            total += Int64(sz)
                        }
                    }
                }
            }
            modelsSizeBytes = total
        } else {
            modelsSizeBytes = 0
        }
        speechModelsAvailable = LivePortraitSpeechEngine.shared.isAvailable
        speechModelsSizeBytes = speechModelsAvailable ? LivePortraitSpeechEngine.shared.speechModelsSizeBytes : 0
    }

    var usesPortraitAudio: Bool {
        enabled && lipSyncEnabled && isActiveOnScreen
    }

    var canUseDittoSpeech: Bool {
        guard !bakedLips, usesPortraitAudio, speechModelsAvailable,
              let entry = activeEntry, loadedPack?.id == entry.id else { return false }
        return cachedSourcePath(for: entry) != nil
    }

    func prepareDittoSpeech(samples16k: [Float], onReady: @escaping @MainActor (Bool) -> Void) {
        guard canUseDittoSpeech,
              let entry = activeEntry,
              let srcPath = cachedSourcePath(for: entry),
              let dev = loadedPack?.frames.device else {
            onReady(false)
            return
        }
        LivePortraitSpeechEngine.shared.prepareSpeech(
            samples16k: samples16k,
            portraitId: entry.id,
            sourcePhotoPath: srcPath,
            device: dev,
            onReady: onReady
        )
    }

    func prewarmSpeechIfNeeded(device: MTLDevice? = nil) {
        guard enabled, lipSyncEnabled else { return }
        VoiceTTSManager.shared.prewarmPortraitVoice()
        guard !bakedLips, speechModelsAvailable,
              let entry = activeEntry, let srcPath = cachedSourcePath(for: entry),
              let dev = device ?? loadedPack?.frames.device else { return }
        LivePortraitSpeechEngine.shared.prewarmIfNeeded(
            device: dev,
            portraitId: entry.id,
            sourcePhotoPath: srcPath
        )
    }

    // MARK: - On-Demand Model Install / Uninstall

    func installModelPack(_ pack: LivePortraitModelPack) {
        guard installingPack == nil, !isBaking else { return }
        lastError = nil
        installingPack = pack
        modelInstallProgress = 0
        isExtractingModelPack = false
        modelInstallStatus = L("Подключение…", "Connecting…")

        let fm = FileManager.default
        let tmpArchive = fm.temporaryDirectory.appendingPathComponent("dots-\(pack.rawValue)-\(UUID().uuidString).tar.gz")
        let targetDir = modelDirectory
        let dl = LivePortraitModelDownloader()
        activeDownloader = dl

        dl.start(
            url: pack.downloadURL,
            destURL: tmpArchive,
            onProgress: { [weak self] ratio, written, expected in
                DispatchQueue.main.async {
                    guard let self, self.installingPack == pack else { return }
                    self.modelInstallProgress = ratio
                    let wMB = Int(written / (1024 * 1024))
                    let eMB = expected > 0 ? Int(expected / (1024 * 1024)) : pack.approxMB
                    self.modelInstallStatus = L("Скачивание: \(wMB) / \(eMB) MB", "Downloading: \(wMB) / \(eMB) MB")
                }
            },
            onFinish: { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, self.installingPack == pack else {
                        try? FileManager.default.removeItem(at: tmpArchive)
                        return
                    }
                    self.activeDownloader = nil
                    switch result {
                    case .failure(let error):
                        try? FileManager.default.removeItem(at: tmpArchive)
                        let nsErr = error as NSError
                        if !(nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled) {
                            self.lastError = error.localizedDescription
                        }
                        self.installingPack = nil
                        self.modelInstallProgress = 0
                        self.modelInstallStatus = ""
                        self.isExtractingModelPack = false
                    case .success(let archiveURL):
                        self.isExtractingModelPack = true
                        self.modelInstallProgress = 1.0
                        self.modelInstallStatus = L("Распаковка моделей…", "Extracting models…")
                        self.extractDownloadedPack(pack, archiveURL: archiveURL, targetDir: targetDir)
                    }
                }
            }
        )
    }

    func cancelModelInstall() {
        activeDownloader?.cancel()
        activeDownloader = nil
        installingPack = nil
        modelInstallProgress = 0
        modelInstallStatus = ""
        isExtractingModelPack = false
    }

    func uninstallModelPack(_ pack: LivePortraitModelPack) {
        guard installingPack == nil, !isBaking else { return }
        lastError = nil
        LivePortraitSpeechEngine.shared.unloadRuntimeNow()
        let dir = modelDirectory
        let items = pack.requiredItems
        bgQueue.async { [weak self] in
            let fm = FileManager.default
            for name in items {
                let url = dir.appendingPathComponent(name)
                if fm.fileExists(atPath: url.path) {
                    try? fm.removeItem(at: url)
                }
            }
            DispatchQueue.main.async {
                self?.refreshModelsStatus()
            }
        }
    }

    private func extractDownloadedPack(_ pack: LivePortraitModelPack, archiveURL: URL, targetDir: URL) {
        bgQueue.async { [weak self] in
            let fm = FileManager.default
            let stageDir = fm.temporaryDirectory.appendingPathComponent("dots-extract-\(UUID().uuidString)", isDirectory: true)
            defer {
                try? fm.removeItem(at: archiveURL)
                try? fm.removeItem(at: stageDir)
            }
            do {
                try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                proc.arguments = ["-xzf", archiveURL.path, "-C", stageDir.path]
                let errPipe = Pipe()
                proc.standardError = errPipe
                try proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else {
                    let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    throw NSError(domain: "LivePortraitModels", code: Int(proc.terminationStatus), userInfo: [
                        NSLocalizedDescriptionKey: L("Не удалось распаковать архив моделей: \(msg)", "Failed to extract model archive: \(msg)")
                    ])
                }

                // Locate required items either at stage root or one directory deep
                var srcRoot = stageDir
                if !pack.requiredItems.allSatisfy({ fm.fileExists(atPath: srcRoot.appendingPathComponent($0).path) }),
                   let subdirs = try? fm.contentsOfDirectory(at: stageDir, includingPropertiesForKeys: [.isDirectoryKey]) {
                    if let matched = subdirs.first(where: { dir in
                        pack.requiredItems.allSatisfy { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
                    }) {
                        srcRoot = matched
                    }
                }
                let missing = pack.requiredItems.filter { !fm.fileExists(atPath: srcRoot.appendingPathComponent($0).path) }
                guard missing.isEmpty else {
                    throw NSError(domain: "LivePortraitModels", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: L("В архиве не хватает файлов: \(missing.joined(separator: ", "))", "Archive is missing files: \(missing.joined(separator: ", "))")
                    ])
                }

                try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
                for name in pack.requiredItems {
                    let src = srcRoot.appendingPathComponent(name)
                    let dst = targetDir.appendingPathComponent(name)
                    if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                    try fm.moveItem(at: src, to: dst)
                }

                DispatchQueue.main.async {
                    guard let self else { return }
                    self.installingPack = nil
                    self.modelInstallProgress = 0
                    self.modelInstallStatus = ""
                    self.isExtractingModelPack = false
                    self.refreshModelsStatus()
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.installingPack = nil
                    self.modelInstallProgress = 0
                    self.modelInstallStatus = ""
                    self.isExtractingModelPack = false
                    self.lastError = error.localizedDescription
                }
            }
        }
    }

    private var portraitColors: [String: LivePortraitColors] = [:]
    private var thumbnails: [String: NSImage] = [:]

    func colors(for id: String) -> LivePortraitColors {
        if let existing = portraitColors[id] { return existing }
        let colors = LivePortraitColors(id: id)
        portraitColors[id] = colors
        return colors
    }

    func thumbnailImage(for entry: LivePortraitEntry) -> NSImage? {
        if let image = thumbnails[entry.id] { return image }
        let url = cacheDirectory.appendingPathComponent(entry.thumbFileName)
        let image = NSImage(contentsOf: url)
        thumbnails[entry.id] = image
        return image
    }

    func triggerReaction(_ reaction: LivePortraitReaction) {
        guard reaction != .none else { return }
        reactionRequest = (UUID(), reaction)
    }

    func selectPortrait(id: String, activate: Bool = true) {
        guard entries.contains(where: { $0.id == id }) else { return }
        if activePortraitId != id { activePortraitId = id }
        else if enabled { ensureActivePackLoaded() }
        if activate && !enabled { enabled = true }
    }

    func cachedSourcePath(for entry: LivePortraitEntry) -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: entry.sourcePath) { return entry.sourcePath }
        let backup = cacheDirectory.appendingPathComponent("\(entry.id)-src.jpg").path
        return fm.fileExists(atPath: backup) ? backup : nil
    }

    private func saveCachedSourceCopy(from photoPath: String, id: String) {
        let dst = cacheDirectory.appendingPathComponent("\(id)-src.jpg")
        guard !FileManager.default.fileExists(atPath: dst.path),
              let img = NSImage(contentsOfFile: photoPath),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        if let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.90]) {
            try? jpg.write(to: dst, options: .atomic)
        }
    }

    func deletePortrait(id: String) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        let entry = entries.remove(at: idx)
        colors(for: id).removePreferences()
        portraitColors[id] = nil
        thumbnails[id] = nil
        let fm = FileManager.default
        let pack = cacheDirectory.appendingPathComponent(entry.packFileName)
        try? fm.removeItem(at: LivePortraitMouthDetail.url(for: pack))
        try? fm.removeItem(at: LivePortraitArches.url(for: pack))
        try? fm.removeItem(at: pack)
        try? fm.removeItem(at: cacheDirectory.appendingPathComponent(entry.thumbFileName))
        try? fm.removeItem(at: cacheDirectory.appendingPathComponent("\(entry.id)-src.jpg"))
        saveMetadata()
        if activePortraitId == id {
            activePortraitId = entries.first?.id
            if entries.isEmpty {
                enabled = false
                unloadActivePack()
            } else if enabled {
                ensureActivePackLoaded()
            }
        }
    }

    func clearUnusedCache() {
        let keepId = activeEntry?.id
        let toDelete = entries.filter { $0.id != keepId }
        for e in toDelete {
            deletePortrait(id: e.id)
        }
    }

    func rebakePortrait(id: String) {
        guard !isBaking, let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        let entry = entries[idx]
        guard let resolvedSource = cachedSourcePath(for: entry) else {
            lastError = LT("Исходное фото не найдено на диске")
            return
        }
        saveCachedSourceCopy(from: resolvedSource, id: id)
        refreshModelsStatus()
        guard modelsAvailable else {
            lastError = LT("Локальные модели LivePortrait не найдены")
            return
        }
        guard let dev = ensureMetalDevice(), let queue = sharedQueue else {
            lastError = LT("Metal GPU недоступен на этом Mac")
            return
        }

        isBaking = true
        lastError = nil
        bakeProgress = 0.02
        bakeStatusText = LT("Загрузка моделей...")

        let packURL = cacheDirectory.appendingPathComponent(entry.packFileName)
        let thumbURL = cacheDirectory.appendingPathComponent(entry.thumbFileName)
        let modelsDir = modelDirectory
        let sourcePath = resolvedSource
        let name = entry.name

        bakeQueue.async { [weak self] in
            guard let self else { return }
            var lastReportedProgress = -1.0
            var lastReportedStatus = ""
            do {
                let result: (pack: LivePortraitPack, packBytes: Int64, rimHex: String) = try autoreleasepool {
                    let baker = try LivePortraitBaker(device: dev, commandQueue: queue, modelDir: modelsDir)
                    return try baker.bakeAndSave(
                        photoPath: sourcePath,
                        id: id,
                        name: name,
                        packURL: packURL,
                        thumbURL: thumbURL
                    ) { progress, status in
                        guard progress >= 0.99 || status != lastReportedStatus || abs(progress - lastReportedProgress) >= 0.015 else { return }
                        lastReportedProgress = progress
                        lastReportedStatus = status
                        DispatchQueue.main.async {
                            self.bakeProgress = progress
                            self.bakeStatusText = status
                        }
                    }
                }
                DispatchQueue.main.async {
                    if let curIdx = self.entries.firstIndex(where: { $0.id == id }) {
                        self.thumbnails[id] = nil
                        self.entries[curIdx].packSizeBytes = result.packBytes
                        self.entries[curIdx].rimColorHex = result.rimHex
                        self.entries[curIdx].isASTC = result.pack.isASTC
                        self.saveMetadata()
                    }
                    let oldPack = self.loadedPack
                    self.invalidatePackRequest()
                    LivePortraitSpeechEngine.shared.unloadRuntimeNow()
                    self.loadedPack = result.pack
                    self.activePortraitId = id
                    self.isBaking = false
                    self.bakeProgress = 1.0
                    self.bakeStatusText = ""
                    self.enabled = true
                    if oldPack != nil {
                        DispatchQueue.global(qos: .utility).async { _ = oldPack }
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.isBaking = false
                    self.bakeProgress = 0
                    self.bakeStatusText = ""
                    self.lastError = error.localizedDescription
                }
            }
        }
    }

    func bakeNewPortrait(from photoURL: URL, customName: String? = nil, activateOnComplete: Bool = true) {
        guard !isBaking else { return }
        refreshModelsStatus()
        guard modelsAvailable else {
            lastError = LT("Локальные модели LivePortrait не найдены")
            return
        }
        guard let dev = ensureMetalDevice(), let queue = sharedQueue else {
            lastError = LT("Metal GPU недоступен на этом Mac")
            return
        }

        isBaking = true
        lastError = nil
        bakeProgress = 0.02
        bakeStatusText = LT("Загрузка моделей...")

        let rawTitle = (customName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? photoURL.deletingPathExtension().lastPathComponent
        let id = "lp-\(Int(Date().timeIntervalSince1970))-\(String(UUID().uuidString.prefix(6)).lowercased())"
        let packName = "\(id).dotsportrait"
        let thumbName = "\(id).png"
        let packURL = cacheDirectory.appendingPathComponent(packName)
        let thumbURL = cacheDirectory.appendingPathComponent(thumbName)
        let modelsDir = modelDirectory
        let sourcePath = photoURL.path
        saveCachedSourceCopy(from: sourcePath, id: id)

        bakeQueue.async { [weak self] in
            guard let self else { return }
            var lastReportedProgress = -1.0
            var lastReportedStatus = ""
            do {
                let result: (pack: LivePortraitPack, packBytes: Int64, rimHex: String) = try autoreleasepool {
                    let baker = try LivePortraitBaker(device: dev, commandQueue: queue, modelDir: modelsDir)
                    return try baker.bakeAndSave(
                        photoPath: sourcePath,
                        id: id,
                        name: rawTitle,
                        packURL: packURL,
                        thumbURL: thumbURL
                    ) { progress, status in
                        guard progress >= 0.99 || status != lastReportedStatus || abs(progress - lastReportedProgress) >= 0.015 else { return }
                        lastReportedProgress = progress
                        lastReportedStatus = status
                        DispatchQueue.main.async {
                            self.bakeProgress = progress
                            self.bakeStatusText = status
                        }
                    }
                }

                let entry = LivePortraitEntry(
                    id: id,
                    name: rawTitle,
                    sourcePath: sourcePath,
                    packFileName: packName,
                    thumbFileName: thumbName,
                    createdAt: Date().timeIntervalSince1970,
                    packSizeBytes: result.packBytes,
                    rimColorHex: result.rimHex,
                    isASTC: result.pack.isASTC
                )

                DispatchQueue.main.async {
                    self.entries.insert(entry, at: 0)
                    self.saveMetadata()
                    let oldPack = self.loadedPack
                    self.invalidatePackRequest()
                    LivePortraitSpeechEngine.shared.unloadRuntimeNow()
                    self.loadedPack = result.pack
                    self.activePortraitId = entry.id
                    self.isBaking = false
                    self.bakeProgress = 1.0
                    self.bakeStatusText = ""
                    if activateOnComplete {
                        self.enabled = true
                    }
                    // Release old GPU array asynchronously off main thread
                    if oldPack != nil {
                        DispatchQueue.global(qos: .utility).async { _ = oldPack }
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: packURL)
                try? FileManager.default.removeItem(at: thumbURL)
                DispatchQueue.main.async {
                    self.isBaking = false
                    self.bakeProgress = 0
                    self.bakeStatusText = ""
                    self.lastError = error.localizedDescription
                }
            }
        }
    }

    private var packRequest: UUID?

    private func invalidatePackRequest() {
        packRequest = nil
        isLoadingPack = false
    }

    func ensureActivePackLoaded() {
        guard let entry = activeEntry else {
            unloadActivePack()
            return
        }
        if loadedPack?.id == entry.id || packRequest != nil { return }
        guard let dev = ensureMetalDevice(), let queue = sharedQueue else { return }

        let packURL = cacheDirectory.appendingPathComponent(entry.packFileName)
        guard FileManager.default.fileExists(atPath: packURL.path) else {
            lastError = LT("Файл кэша портрета не найден — пересоздай из фото")
            return
        }

        let request = UUID()
        packRequest = request
        isLoadingPack = true
        lastError = nil
        let targetId = entry.id
        let targetName = entry.name
        let thumbURL = cacheDirectory.appendingPathComponent(entry.thumbFileName)
        // Load speech in parallel with the portrait textures, before the
        // overlay is attached or the first utterance is requested.
        prewarmSpeechIfNeeded(device: dev)

        bgQueue.async { [weak self] in
            guard let self else { return }
            let loaded = LivePortraitPackIO.loadPack(
                device: dev,
                queue: queue,
                url: packURL, thumbURL: thumbURL,
                id: targetId,
                name: targetName
            )
            DispatchQueue.main.async {
                guard self.packRequest == request else { return }
                self.invalidatePackRequest()
                guard let loaded else {
                    if self.cachedSourcePath(for: entry) != nil, self.modelsAvailable, !self.isBaking {
                        self.rebakePortrait(id: targetId)
                    } else {
                        self.lastError = LT("Не удалось загрузить портрет из кэша")
                    }
                    return
                }
                if self.activeEntry?.id == targetId && self.enabled {
                    let old = self.loadedPack
                    self.loadedPack = loaded
                    if old != nil {
                        DispatchQueue.global(qos: .utility).async { _ = old }
                    }
                } else {
                    DispatchQueue.global(qos: .utility).async { _ = loaded }
                }
            }
        }
    }

    func unloadActivePack() {
        invalidatePackRequest()
        LivePortraitSpeechEngine.shared.unloadRuntimeNow()
        let old = loadedPack
        loadedPack = nil
        if old != nil {
            DispatchQueue.global(qos: .utility).async { _ = old }
        }
    }

    private func ensureMetalDevice() -> MTLDevice? {
        if let d = sharedDevice { return d }
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { return nil }
        sharedDevice = d
        sharedQueue = q
        return d
    }

    private func migrateLegacyCacheIfNeeded() {
        let fm = FileManager.default
        guard let legacyDir = legacyCacheDirectory,
              fm.fileExists(atPath: legacyDir.path),
              let items = try? fm.contentsOfDirectory(at: legacyDir, includingPropertiesForKeys: nil),
              !items.isEmpty else {
            return
        }
        let targetDir = cacheDirectory
        let legacyMetaURL = legacyDir.appendingPathComponent("portraits.json")
        let targetMetaURL = targetDir.appendingPathComponent("portraits.json")

        for item in items where item.lastPathComponent != "portraits.json" {
            let dst = targetDir.appendingPathComponent(item.lastPathComponent)
            guard !fm.fileExists(atPath: dst.path) else { continue }
            do {
                try fm.moveItem(at: item, to: dst)
            } catch {
                try? fm.copyItem(at: item, to: dst)
                if fm.fileExists(atPath: dst.path) {
                    try? fm.removeItem(at: item)
                }
            }
        }

        if fm.fileExists(atPath: legacyMetaURL.path) {
            if !fm.fileExists(atPath: targetMetaURL.path) {
                try? fm.moveItem(at: legacyMetaURL, to: targetMetaURL)
            } else if let legacyData = try? Data(contentsOf: legacyMetaURL),
                      let legacyEntries = try? JSONDecoder().decode([LivePortraitEntry].self, from: legacyData),
                      let targetData = try? Data(contentsOf: targetMetaURL),
                      var targetEntries = try? JSONDecoder().decode([LivePortraitEntry].self, from: targetData) {
                let existingIds = Set(targetEntries.map(\.id))
                let extra = legacyEntries.filter { !existingIds.contains($0.id) }
                if !extra.isEmpty {
                    targetEntries.append(contentsOf: extra)
                    if let merged = try? JSONEncoder().encode(targetEntries) {
                        try? merged.write(to: targetMetaURL, options: .atomic)
                    }
                }
                try? fm.removeItem(at: legacyMetaURL)
            }
        }

        if let remaining = try? fm.contentsOfDirectory(atPath: legacyDir.path), remaining.isEmpty {
            try? fm.removeItem(at: legacyDir)
            let legacyParent = legacyDir.deletingLastPathComponent()
            if let parentRemaining = try? fm.contentsOfDirectory(atPath: legacyParent.path), parentRemaining.isEmpty {
                try? fm.removeItem(at: legacyParent)
            }
        }
    }

    private func loadMetadata() {
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([LivePortraitEntry].self, from: data) else {
            entries = []
            return
        }
        let fm = FileManager.default
        entries = decoded.filter { fm.fileExists(atPath: cacheDirectory.appendingPathComponent($0.packFileName).path) }
        if entries.count != decoded.count { saveMetadata() }
    }

    private func saveMetadata() {
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: metadataURL, options: .atomic)
        }
    }
}
