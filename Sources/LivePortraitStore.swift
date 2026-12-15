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
        case .surprised: return LT("Ого!")
        case .talk: return LT("Говорит")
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
    let frames: MTLTexture         // GPU-private texture2d_array (512x512 x 297 slices, opaque ASTC 4x4 or RGBA8)
    let fgMasks: MTLTexture        // GPU-private texture2d_array (128x128 x 297 slices, r8Unorm silhouette alpha)
    let flows: MTLTexture          // GPU-private texture2d_array (128x128 x 272 slices, rg8Snorm bidirectional flows)
    let hairMask: MTLTexture       // 256x256 r8Unorm hair-strand mask
    let poseEyes: [[LivePortraitEyePoseBox]]
    let rimColor: SIMD4<Float>
    let isASTC: Bool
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
        static let lipSync = "live-portrait-lip-sync"
        static let themeFromPortrait = "live-portrait-theme-accent"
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
            UserDefaults.standard.set(activePortraitId, forKey: Keys.activeId)
            if enabled {
                ensureActivePackLoaded()
            }
        }
    }

    @Published var frameStyle: LivePortraitFrameStyle {
        didSet { UserDefaults.standard.set(frameStyle.rawValue, forKey: Keys.frameStyle) }
    }

    @Published var portraitSize: Double {
        didSet { UserDefaults.standard.set(portraitSize, forKey: Keys.size) }
    }

    @Published var idleEmotionsEnabled: Bool {
        didSet { UserDefaults.standard.set(idleEmotionsEnabled, forKey: Keys.idleEmotions) }
    }

    @Published var hairPhysicsEnabled: Bool {
        didSet { UserDefaults.standard.set(hairPhysicsEnabled, forKey: Keys.hairPhysics) }
    }

    @Published var lipSyncEnabled: Bool {
        didSet { UserDefaults.standard.set(lipSyncEnabled, forKey: Keys.lipSync) }
    }

    @Published var themeFromPortrait: Bool {
        didSet { UserDefaults.standard.set(themeFromPortrait, forKey: Keys.themeFromPortrait) }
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
    @Published private(set) var reactionRequest: (id: UUID, reaction: LivePortraitReaction)? = nil

    private let bgQueue = DispatchQueue(label: "guru.shd.dots.liveportrait", qos: .userInitiated)
    private var sharedDevice: MTLDevice?
    private var sharedQueue: MTLCommandQueue?

    var isActiveOnScreen: Bool {
        enabled && loadedPack != nil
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
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("DotsCompanion/live-portraits", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var modelDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/dots-liveportrait", isDirectory: true)
    }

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
        self.lipSyncEnabled = d.object(forKey: Keys.lipSync) == nil ? false : d.bool(forKey: Keys.lipSync)
        self.themeFromPortrait = d.object(forKey: Keys.themeFromPortrait) == nil ? true : d.bool(forKey: Keys.themeFromPortrait)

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
            if let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
                for case let url as URL in enumerator {
                    if let sz = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        total += Int64(sz)
                    }
                }
            }
            modelsSizeBytes = total
        } else {
            modelsSizeBytes = 0
        }
    }

    func thumbnailImage(for entry: LivePortraitEntry) -> NSImage? {
        let url = cacheDirectory.appendingPathComponent(entry.thumbFileName)
        return NSImage(contentsOf: url)
    }

    func triggerReaction(_ reaction: LivePortraitReaction) {
        guard reaction != .none else { return }
        reactionRequest = (UUID(), reaction)
    }

    func selectPortrait(id: String, activate: Bool = true) {
        guard entries.contains(where: { $0.id == id }) else { return }
        activePortraitId = id
        if activate && !enabled {
            enabled = true
        } else if enabled {
            ensureActivePackLoaded()
        }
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
        let fm = FileManager.default
        try? fm.removeItem(at: cacheDirectory.appendingPathComponent(entry.packFileName))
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
            lastError = LT("Локальные модели LivePortrait не найдены в ~/.cache/dots-liveportrait")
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

        bgQueue.async { [weak self] in
            guard let self else { return }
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
                        DispatchQueue.main.async {
                            self.bakeProgress = progress
                            self.bakeStatusText = status
                        }
                    }
                }
                DispatchQueue.main.async {
                    if let curIdx = self.entries.firstIndex(where: { $0.id == id }) {
                        self.entries[curIdx].packSizeBytes = result.packBytes
                        self.entries[curIdx].rimColorHex = result.rimHex
                        self.entries[curIdx].isASTC = result.pack.isASTC
                        self.saveMetadata()
                    }
                    let oldPack = self.loadedPack
                    self.activePortraitId = id
                    self.loadedPack = result.pack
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
            lastError = LT("Локальные модели LivePortrait не найдены в ~/.cache/dots-liveportrait")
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

        bgQueue.async { [weak self] in
            guard let self else { return }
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
                    self.activePortraitId = entry.id
                    self.loadedPack = result.pack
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

    func ensureActivePackLoaded() {
        guard let entry = activeEntry else {
            unloadActivePack()
            return
        }
        if loadedPack?.id == entry.id { return }
        guard let dev = ensureMetalDevice(), let queue = sharedQueue else { return }

        let packURL = cacheDirectory.appendingPathComponent(entry.packFileName)
        guard FileManager.default.fileExists(atPath: packURL.path) else {
            lastError = LT("Файл кэша портрета не найден — пересоздай из фото")
            return
        }

        isLoadingPack = true
        lastError = nil
        let targetId = entry.id
        let targetName = entry.name

        bgQueue.async { [weak self] in
            guard let self else { return }
            let loaded = LivePortraitPackIO.loadPack(
                device: dev,
                queue: queue,
                url: packURL,
                id: targetId,
                name: targetName
            )
            DispatchQueue.main.async {
                self.isLoadingPack = false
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
