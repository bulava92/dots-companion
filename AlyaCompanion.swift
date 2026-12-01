import AppKit
import SwiftUI
import Darwin
import Combine
import ImageIO
import ServiceManagement
import QuartzCore
import CoreAudio
import Carbon.HIToolbox

enum Effect: String, Codable, CaseIterable { case card, wink, confetti, show, hide, inspect, typing, painting, thinking, wave, nod, hop, bow, doubleBlink = "double_blink", tilt, eyeSmile = "eye_smile", pirouette, backflip, skillet, comet, doze, heart, music, coffee, working, idle }
enum CardStyle: String, Codable {
    case note, praise, reminder, important, result
    var label:String { switch self {case .note:return "АЛЯ";case .praise:return "ЗДОРОВО";case .reminder:return "НАПОМИНАНИЕ";case .important:return "ВАЖНО";case .result:return "ГОТОВО"} }
    var icon:String { switch self {case .note:return "bubble.left";case .praise:return "sparkles";case .reminder:return "clock";case .important:return "exclamationmark.circle";case .result:return "checkmark.circle.fill"} }
    var tint:Color { switch self {case .note:return .purple;case .praise:return .green;case .reminder:return .blue;case .important:return .orange;case .result:return Color(red:0.79,green:0.69,blue:0.98)} }
}
private func validDownloadName(_ name:String) -> Bool {
    !name.isEmpty && name.utf8.count<=240 && !name.hasPrefix(".") &&
    !name.contains("/") && !name.contains("\\") && !name.contains(":") &&
    !name.unicodeScalars.contains{CharacterSet.controlCharacters.contains($0)}
}
private func containedDownload(_ name:String, in directory:URL) -> URL? {
    guard validDownloadName(name) else {return nil}
    let base=directory.resolvingSymlinksInPath().standardizedFileURL
    let file=base.appendingPathComponent(name,isDirectory:false)
    guard file.resolvingSymlinksInPath().standardizedFileURL==file,
          let v=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
          v.isRegularFile==true,v.isSymbolicLink != true else {return nil}
    return file
}
struct Command: Codable {
    let id: UUID
    let kind: Effect
    let text: String?
    let expiresAt: TimeInterval
    let style: CardStyle?
    let filename:String?
    init(id:UUID,kind:Effect,text:String?,expiresAt:TimeInterval,style:CardStyle?=nil,filename:String?=nil) {
        self.id=id;self.kind=kind;self.text=text;self.expiresAt=expiresAt;self.style=style;self.filename=filename
    }
    var valid: Bool {
        let ttl = expiresAt - Date().timeIntervalSince1970
        guard ttl > 0, ttl <= 120 else { return false }
        if kind == .card {
            return (text?.isEmpty == false) && (text?.count ?? 0) <= 240 &&
                   (filename.map {style == .result && validDownloadName($0)} ?? true)
        }
        if kind == .working {
            let textOK = text.map { !$0.isEmpty && $0.count <= 80 } ?? true
            return textOK && style == nil && filename == nil
        }
        return text == nil && style == nil && filename == nil
    }
}
struct Envelope: Codable { let commands: [Command] }
struct InboxStamp: Equatable { let inode: UInt64; let second: Int64; let nanosecond: Int64 }
@MainActor final class Companion: ObservableObject {
    @Published var wink = false
    @Published var card: String?
    var cardStyle:CardStyle = .note
    var resultFile:String?
    @Published var burst = false
    @Published var petHearts = false
    private var petHeartsGeneration = UUID()
    @Published var hoveringFace = false
    @Published var dragTilt = 0.0
    @Published var landingBounce = false
    @Published var dragging = false
    private var landingGeneration = UUID()
    @Published var isWorking = false
    @Published var workingStatus: String?
    private var workingLoop: Task<Void, Never>?
    private var lastClickReaction: Effect?
    @Published var connection = "Локальный режим"
    var generation = [Effect: UUID]()
    @Published var blink = false
    @Published var size = 96.0
    @Published var active = true
    @Published var originalClip:MotionClip?
    private var motionGeneration=UUID()
    private var motionPreparation:Task<MotionFrames?,Never>?
    var originalMotionBusy:Bool { originalClip != nil || motionPreparation != nil }
    func cancelOriginal() {
        motionGeneration=UUID()
        motionPreparation?.cancel()
        motionPreparation=nil
        originalClip=nil
    }
    func playOriginal(_ kind:Effect, onStarted:(()->Void)?=nil)->Bool {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              MotionFrames.supports(kind.rawValue) else {return false}
        motionPreparation?.cancel()
        motionPreparation=nil
        let mark=UUID()
        motionGeneration=mark
        let key=kind.rawValue
        if let frames = MotionFrames.cached(key) {
            guard active else { onStarted?(); return true }
            let clip = MotionClip(frameset: frames)
            originalClip = clip
            onStarted?()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(clip.duration))
                if originalClip?.marker == clip.marker { originalClip = nil }
            }
            return true
        }
        let prepared=Task.detached(priority:.userInitiated) { MotionFrames.loadAndCache(key) }
        motionPreparation=prepared
        Task { @MainActor in
            let frames=await prepared.value
            guard motionGeneration==mark else {return}
            motionPreparation=nil
            guard let frames,active else { onStarted?();return }
            let clip=MotionClip(frameset:frames)
            originalClip=clip
            onStarted?()
            try? await Task.sleep(for:.seconds(clip.duration))
            if originalClip?.marker==clip.marker {originalClip=nil}
        }
        return true
    }
    @Published var signature: SignatureRun?
    func playSignature(_ motion:SignatureMotion) {
        cancelOriginal()
        let run=SignatureRun(motion:motion)
        signature=run
        Task { @MainActor in
            try? await Task.sleep(for:.seconds(motion.duration))
            if signature?.id==run.id {signature=nil}
        }
    }
    /// Static expression shown when motion is reduced (or as a short flash).
    @Published var stillExpression: Expression?
    private var expressionGeneration=UUID()
    func flashExpression(_ e:Expression, seconds:Double=0.6) {
        let mark=UUID()
        expressionGeneration=mark
        stillExpression=e
        Task { @MainActor in
            try? await Task.sleep(for:.seconds(seconds))
            if expressionGeneration==mark {stillExpression=nil}
        }
    }
    var setVisible: ((Bool) -> Void)?
    var revealOnScreen: (() -> Void)?
    var suppressCards: (() -> Bool)?
    private(set) var cardSuppressed=false
    func triggerLandingBounce() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let mark = UUID()
        landingGeneration = mark
        landingBounce = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 140_000_000)
            if landingGeneration == mark { landingBounce = false }
        }
    }
    func triggerClickReaction() {
        guard active, !originalMotionBusy, signature == nil, !burst else { return }
        let pool: [Effect] = [.wink, .wave, .hop, .bow, .eyeSmile, .pirouette, .tilt, .nod, .skillet, .comet, .heart, .music, .coffee]
        let candidates = pool.filter { $0 != lastClickReaction }
        guard let chosen = candidates.randomElement() ?? pool.first else { return }
        lastClickReaction = chosen
        if let motion = SignatureMotion(rawValue: chosen.rawValue) {
            playSignature(motion)
        } else if !playOriginal(chosen) {
            act(Command(id: UUID(), kind: .wink, text: nil, expiresAt: Date().timeIntervalSince1970 + 10))
        }
    }
    func triggerPetReaction() {
        guard active else { return }
        let mark = UUID()
        petHeartsGeneration = mark
        petHearts = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_550_000_000)
            if petHeartsGeneration == mark { petHearts = false }
        }
        if !originalMotionBusy && signature == nil {
            if !playOriginal(.eyeSmile) && !playOriginal(.hop) {
                act(Command(id: UUID(), kind: .wink, text: nil, expiresAt: Date().timeIntervalSince1970 + 10))
            }
        }
    }
    func startWorking(status: String?) {
        let trimmed = status?.trimmingCharacters(in: .whitespacesAndNewlines)
        workingStatus = (trimmed?.isEmpty == false) ? trimmed : nil
        isWorking = true
        workingLoop?.cancel()
        let startedAt = Date()
        workingLoop = Task { [weak self] in
            guard let self else { return }
            if !self.originalMotionBusy && self.signature == nil {
                _ = self.playOriginal(.typing)
            }
            while !Task.isCancelled && self.isWorking {
                try? await Task.sleep(nanoseconds: UInt64.random(in: 7_500_000_000...10_500_000_000))
                guard !Task.isCancelled, self.isWorking else { break }
                if Date().timeIntervalSince(startedAt) >= 1800 {
                    self.stopWorking()
                    break
                }
                guard self.active, !self.originalMotionBusy, self.signature == nil,
                      self.card == nil, !self.burst else { continue }
                let pick = [Effect.typing, .thinking, .inspect].randomElement() ?? .typing
                _ = self.playOriginal(pick)
            }
        }
    }
    func stopWorking() {
        workingLoop?.cancel()
        workingLoop = nil
        isWorking = false
        workingStatus = nil
    }
    func act(_ command: Command, onComplete:(()->Void)?=nil) {
        guard command.valid else { return }
        var deferred=false
        defer { if !deferred {onComplete?()} }
        if command.kind == .card {
            if command.style == .result { stopWorking() }
            cardSuppressed=suppressCards?() == true
            if cardSuppressed { card=nil; return }
        }
        if command.kind == .show || command.kind == .hide {
            if command.kind == .hide {stopWorking(); signature=nil; cancelOriginal()}
            if command.kind == .show,let revealOnScreen {revealOnScreen()}
            else {setVisible?(command.kind == .show)}
            return
        }
        if command.kind == .working {
            if !active { setVisible?(true) }
            startWorking(status: command.text)
            return
        }
        if command.kind == .idle {
            stopWorking()
            return
        }
        if !active || command.kind == .card {setVisible?(true)}
        if let motion=SignatureMotion(rawValue:command.kind.rawValue) {
            playSignature(motion)
            return
        }
        if command.kind != .card { signature=nil }
        switch command.kind {
        case .wink,.inspect,.typing,.painting,.thinking,.wave,.nod,.hop,.bow,.doubleBlink,.tilt,.eyeSmile,.pirouette,.backflip:
            if playOriginal(command.kind,onStarted:onComplete) {deferred=true;return}
        default: break
        }
        switch command.kind {
        case .inspect,.typing,.painting,.thinking,.wave,.nod,.hop,.bow,.doubleBlink,.tilt,.pirouette,.backflip:
            return
        case .eyeSmile: flashExpression(.smile,seconds:1.1); return
        default: break
        }
        let mark = UUID()
        generation[command.kind] = mark
        switch command.kind {
        case .wink: flashExpression(.wink,seconds:0.6)
        case .card: cardStyle = command.style ?? .note; resultFile = command.filename; card = command.text
        case .confetti:
            burst = true
            if !originalMotionBusy { _ = playOriginal(.hop) }
        case .show, .hide, .inspect, .typing, .painting, .thinking, .wave, .nod, .hop, .bow, .doubleBlink, .tilt, .eyeSmile, .pirouette, .backflip, .skillet, .comet, .doze, .heart, .music, .coffee, .working, .idle: break
        }
        Task { @MainActor in
            if command.kind == .card && command.style == .result { return }
            let millis: UInt64 = command.kind == .wink ? 550 : command.kind == .card ? 8000 : 1750
            try? await Task.sleep(nanoseconds: millis * 1_000_000)
            guard generation[command.kind] == mark else { return }
            switch command.kind {
            case .wink: break
            case .card: card = nil
            case .confetti: burst = false
            case .show, .hide, .inspect, .typing, .painting, .thinking, .wave, .nod, .hop, .bow, .doubleBlink, .tilt, .eyeSmile, .pirouette, .backflip, .skillet, .comet, .doze, .heart, .music, .coffee, .working, .idle: break
            }
        }
    }
    func restoreCard(text:String,style:CardStyle,filename:String?) {
        generation[.card]=nil
        cardStyle=style
        resultFile=filename
        card=text
    }
    func preview(_ effect: Effect) {
        act(Command(id: UUID(), kind: effect, text: effect == .card ? "Привет. Это тестовая карточка Аля." : nil, expiresAt: Date().timeIntervalSince1970 + 30))
    }
    private final class InboxWatcher: @unchecked Sendable {
        private let filePath: String
        private let dirPath: String
        private let queue = DispatchQueue(label: "guru.shd.alya.inbox-watcher", qos: .utility)
        private let onChange: @Sendable () -> Void
        private var dirSource: DispatchSourceFileSystemObject?
        private var fileSource: DispatchSourceFileSystemObject?
        private var watchedFileInode: UInt64 = 0
        private var debounceWork: DispatchWorkItem?
        private var retryTimer: DispatchSourceTimer?
        private var stopped = false

        init(filePath: String, onChange: @escaping @Sendable () -> Void) {
            self.filePath = filePath
            self.dirPath = URL(fileURLWithPath: filePath).deletingLastPathComponent().path
            self.onChange = onChange
        }

        func start() {
            queue.async { [weak self] in
                self?.attachWatchers()
                self?.scheduleNotify()
            }
        }

        func stop() {
            queue.async { [weak self] in
                guard let self else { return }
                self.stopped = true
                self.debounceWork?.cancel()
                self.debounceWork = nil
                self.retryTimer?.cancel()
                self.retryTimer = nil
                self.fileSource?.cancel()
                self.fileSource = nil
                self.dirSource?.cancel()
                self.dirSource = nil
            }
        }

        private func scheduleNotify() {
            guard !stopped else { return }
            debounceWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.stopped else { return }
                self.refreshFileWatcher()
                self.onChange()
            }
            debounceWork = work
            queue.asyncAfter(deadline: .now() + .milliseconds(25), execute: work)
        }

        private func attachWatchers() {
            guard !stopped else { return }
            if dirSource == nil {
                let fd = open(dirPath, O_EVTONLY)
                if fd >= 0 {
                    retryTimer?.cancel()
                    retryTimer = nil
                    let src = DispatchSource.makeFileSystemObjectSource(
                        fileDescriptor: fd,
                        eventMask: [.write, .rename, .extend, .delete, .revoke],
                        queue: queue
                    )
                    src.setEventHandler { [weak self] in
                        guard let self, !self.stopped else { return }
                        let flags = src.data
                        if flags.contains(.delete) || flags.contains(.revoke) || flags.contains(.rename) {
                            src.cancel()
                            self.dirSource = nil
                            self.scheduleRetry()
                        }
                        self.scheduleNotify()
                    }
                    src.setCancelHandler { close(fd) }
                    dirSource = src
                    src.resume()
                } else {
                    scheduleRetry()
                }
            }
            refreshFileWatcher()
        }

        private func refreshFileWatcher() {
            guard !stopped else { return }
            var st = stat()
            guard lstat(filePath, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
                fileSource?.cancel()
                fileSource = nil
                watchedFileInode = 0
                return
            }
            let inode = UInt64(st.st_ino)
            if fileSource != nil && watchedFileInode == inode { return }
            fileSource?.cancel()
            fileSource = nil
            watchedFileInode = 0
            let fd = open(filePath, O_EVTONLY)
            guard fd >= 0 else { return }
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .attrib, .revoke],
                queue: queue
            )
            src.setEventHandler { [weak self] in
                guard let self, !self.stopped else { return }
                let flags = src.data
                if flags.contains(.delete) || flags.contains(.rename) || flags.contains(.revoke) {
                    src.cancel()
                    self.fileSource = nil
                    self.watchedFileInode = 0
                }
                self.scheduleNotify()
            }
            src.setCancelHandler { close(fd) }
            fileSource = src
            watchedFileInode = inode
            src.resume()
        }

        private func scheduleRetry() {
            guard !stopped, retryTimer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .seconds(10), repeating: .seconds(10), leeway: .seconds(1))
            timer.setEventHandler { [weak self] in
                self?.attachWatchers()
                self?.scheduleNotify()
            }
            retryTimer = timer
            timer.resume()
        }
    }

    private var inboxWatcher: InboxWatcher?
    private var inboxLastVersion: InboxStamp?
    private var inboxSeen: [String] = []
    private var inboxSeenLoaded = false

    func processInboxFile(at path: String, defaults: UserDefaults = .standard, seenKey: String = "local-displayed-command-ids") {
        if !inboxSeenLoaded {
            inboxSeen = defaults.stringArray(forKey: seenKey) ?? []
            inboxSeenLoaded = true
        }
        var raw = [UInt8](repeating: 0, count: 4097)
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(),
              info.st_nlink == 1, (info.st_mode & 0o777) == 0o600,
              (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= 4096 else { return }
        let version = InboxStamp(inode: UInt64(info.st_ino), second: Int64(info.st_mtimespec.tv_sec), nanosecond: Int64(info.st_mtimespec.tv_nsec))
        let count = version == inboxLastVersion ? 0 : raw.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        guard count > 0, count <= 4096,
              let packet = try? JSONDecoder().decode(Envelope.self, from: Data(raw.prefix(count))),
              packet.commands.count <= 4 else { return }
        inboxLastVersion = version
        connection = "Готова к командам"
        for command in packet.commands where command.valid {
            let id = command.id.uuidString
            if !inboxSeen.contains(id) {
                inboxSeen = Array((inboxSeen + [id]).suffix(256))
                defaults.set(inboxSeen, forKey: seenKey)
                act(command) { [weak self] in
                    guard let self else { return }
                    if let receipt = try? JSONSerialization.data(withJSONObject: [
                        "id": id.lowercased(),
                        "kind": command.kind.rawValue,
                        "original": self.originalClip != nil,
                        "working": self.isWorking,
                        "cardSuppressed": command.kind == .card && self.cardSuppressed,
                        "resultAction": command.style == .result && !self.cardSuppressed ? (command.filename == nil ? "chat" : "downloads") : "none",
                        "signature": self.signature?.motion.rawValue as Any? ?? NSNull(),
                        "at": Date().timeIntervalSince1970
                    ]) {
                        let receiptURL = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("companion-displayed.json")
                        try? receipt.write(to: receiptURL, options: .atomic)
                    }
                }
            }
        }
    }

    func poll() async {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Developer/AlyaGateway/.runtime/companion-inbox.json").path
        let watcher = InboxWatcher(filePath: path) { [weak self] in
            Task { @MainActor [weak self] in
                self?.processInboxFile(at: path)
            }
        }
        inboxWatcher = watcher
        watcher.start()
        await withTaskCancellationHandler {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
            }
        } onCancel: {
            watcher.stop()
        }
    }
}
struct Face: View {
    let wink: Bool
    let blink: Bool
    let size: Double
    static let art = Bundle.main.url(forResource:"avatar",withExtension:"png").flatMap {NSImage(contentsOf:$0)}
    @ViewBuilder func eye(_ left:Bool,_ art:NSImage) -> some View {
        let closed = blink || (left && wink)
        let x = left ? 0.423 : 0.582
        let y = 0.586
        if closed {
            Image(nsImage:art).resizable().scaledToFit().frame(width:size,height:size)
                .offset(x:(0.5-x)*size,y:(0.5-y-0.080)*size)
                .frame(width:size*0.145,height:size*0.105).clipped()
                .position(x:size*x,y:size*y)
            Capsule()
                .fill(Color(red:0.12,green:0.06,blue:0.18))
                .frame(width:size*(left && wink ? 0.102 : 0.068),height:max(1.4,size*0.022))
                .rotationEffect(.degrees(left ? 8 : -8))
                .position(x:size*x,y:size*y+size*0.010)
        }
    }
    var body: some View {
        ZStack {
            if let art=Self.art {
                Image(nsImage:art).resizable().scaledToFit()
                eye(true,art);eye(false,art)
            } else {Circle().fill(.purple.gradient)}
        }.frame(width:size,height:size)
        .animation(.easeInOut(duration:blink ? 0.055 : 0.105),value:blink)
        .animation(.easeInOut(duration:0.125),value:wink)
        .accessibilityLabel(wink ? "Аля подмигивает" : "Аля в наушниках")
    }
}
private struct AtlasMeta: Decodable {let frames:Int;let fps:Int;let verticalOffset:Double?}
struct MotionFrames: @unchecked Sendable {
    // CGImages are immutable; the preparation job owns its pages until publishing this array.
    let images:[CGImage]
    let retina:Bool
    let verticalOffset:Double
    let fps:Int
    static let folder=Bundle.main.resourceURL?.appendingPathComponent("RecordedMotion")
    private static let entries=folder.flatMap {try? Data(contentsOf:$0.appendingPathComponent("manifest.json"))}
        .flatMap {try? JSONDecoder().decode([String:AtlasMeta].self,from:$0)} ?? [:]
    static func supports(_ kind:String)->Bool {entries[kind] != nil}
    private static func decode(_ name:String,width:Int,height:Int)->CGImage? {
        guard let f=folder?.appendingPathComponent(name),
              let source=CGImageSourceCreateWithURL(f as CFURL,nil),
              let img=CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary),
              img.width==width,img.height==height else {return nil}
        return img
    }
    /// Keeps at most two decoded clips, and only for a short while: each Retina clip
    /// is ~40 MB decoded, so an unbounded cache costs hundreds of MB at idle.
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var store: [String: (frames: MotionFrames, used: TimeInterval)] = [:]
        private let capacity = 2
        static let lifetime: TimeInterval = 20
        func get(_ key: String) -> MotionFrames? {
            lock.lock(); defer { lock.unlock() }
            guard let hit = store[key] else { return nil }
            store[key] = (hit.frames, ProcessInfo.processInfo.systemUptime)
            schedulePurge()
            return hit.frames
        }
        func set(_ key: String, value: MotionFrames) {
            lock.lock(); defer { lock.unlock() }
            store[key] = (value, ProcessInfo.processInfo.systemUptime)
            while store.count > capacity, let oldest = store.min(by: { $0.value.used < $1.value.used })?.key {
                store.removeValue(forKey: oldest)
            }
            schedulePurge()
        }
        var count: Int { lock.lock(); defer { lock.unlock() }; return store.count }
        func purge(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
            lock.lock(); defer { lock.unlock() }
            store = store.filter { now - $0.value.used < Self.lifetime }
        }
        private func schedulePurge() {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.lifetime + 0.5) { [weak self] in
                self?.purge()
            }
        }
    }
    private static let frameCache = Cache()
    static func cached(_ kind: String) -> MotionFrames? { frameCache.get(kind) }
    static var cachedClipCount: Int { frameCache.count }
    static func purgeCache(now: TimeInterval) { frameCache.purge(now: now) }
    static func verticalOffset(_ kind: String) -> Double? { entries[kind].map { $0.verticalOffset ?? 11 } }
    /// Decodes one Retina frame and copies it out of the 13 MB atlas page.
    static func standaloneFrame(_ kind: String, index: Int) -> CGImage? {
        guard let entry = entries[kind], (0..<entry.frames).contains(index) else { return nil }
        let tileW = 468, tileH = 396, perPage = 18
        guard let page = decode("\(kind)-hi-\(index / perPage).heic", width: tileW * 9, height: tileH * 2)
                      ?? decode("\(kind)-hi-\(index / perPage).png", width: tileW * 9, height: tileH * 2) else { return nil }
        let n = index % perPage
        guard let crop = page.cropping(to: CGRect(x: n % 9 * tileW, y: n / 9 * tileH, width: tileW, height: tileH)),
              let ctx = CGContext(data: nil, width: tileW, height: tileH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: tileW, height: tileH))
        return ctx.makeImage()
    }
    static func loadAndCache(_ kind: String) -> MotionFrames? {
        if let hit = frameCache.get(kind) { return hit }
        guard let loaded = load(kind) else { return nil }
        frameCache.set(kind, value: loaded)
        return loaded
    }
    static func load(_ kind:String)->MotionFrames? {
        guard let entry=entries[kind], entry.fps==24,(1...54).contains(entry.frames) else {return nil}
        func make(retina:Bool)->MotionFrames? {
            let tileW=retina ? 468 : 208, tileH=retina ? 396 : 176
            let perPage=retina ? 18 : 54
            var frames=[CGImage]()
            frames.reserveCapacity(entry.frames)
            for p in 0..<((entry.frames+perPage-1)/perPage) {
                guard !Task.isCancelled,let page = (retina ? decode("\(kind)-hi-\(p).heic", width:tileW*9, height:tileH*(perPage/9)) : nil)
                        ?? decode(retina ? "\(kind)-hi-\(p).png" : "\(kind).png",
                        width:tileW*9,height:tileH*(perPage/9)) else {return nil}
                for n in 0..<min(perPage,entry.frames-p*perPage) {
                    guard !Task.isCancelled,let frame=page.cropping(to:CGRect(x:n%9*tileW,y:n/9*tileH,width:tileW,height:tileH)) else {return nil}
                    frames.append(frame)
                }
            }
            return .init(images:frames,retina:retina,verticalOffset:entry.verticalOffset ?? 11,fps:entry.fps)
        }
        return make(retina:true) ?? make(retina:false)
    }
}
struct MotionClip {
    let marker=UUID()
    let start=ProcessInfo.processInfo.systemUptime
    let frameset:MotionFrames
    var verticalOffset:Double {frameset.verticalOffset}
    var fps:Int {frameset.fps}
    var duration:Double {Double(frameset.images.count)/Double(fps)}
    func image(elapsed:Double)->CGImage {
        let index=max(0,min(frameset.images.count-1,Int(elapsed*Double(fps))))
        return frameset.images[index]
    }
}
/// Recorded clip frames are rendered ~14.6% smaller than `neutral-hi.png`
/// (character bbox 233 px vs 267 px in the same 468 px tile). Without this
/// correction every clip start/end visibly shrinks and re-grows the figure.
let clipToNeutralScale = 267.0/233.0
func clipFrameAnchor(_ verticalOffset:Double)->UnitPoint {
    // Character centre inside the tile, in the neutral image's frame of reference.
    UnitPoint(x:179.5/468, y:(168.5+(11-verticalOffset)*468/208)/396)
}
struct RecordedFrame: View {
    let image:CGImage
    let size:Double
    let verticalOffset:Double
    var body: some View {
        Image(decorative:image,scale:1).resizable().interpolation(.high)
            .frame(width:size*208/120,height:size*176/120)
            .scaleEffect(clipToNeutralScale,anchor:clipFrameAnchor(verticalOffset))
            .offset(x:size*24/120,y:size*verticalOffset/120)
    }
}
struct OriginalNeutralFace:View {
    let size:Double
    static let picture:CGImage? = {
        for file in ["neutral-hi.heic","neutral-hi.png","neutral.png"] {
            guard let f=MotionFrames.folder?.appendingPathComponent(file),
                  let src=CGImageSourceCreateWithURL(f as CFURL,nil),
                  let image=CGImageSourceCreateImageAtIndex(src,0,nil) else {continue}
            return image
        }
        return nil
    }()
    var body:some View {
        Group {
            if let picture=Self.picture {
                Image(decorative:picture,scale:1).resizable().interpolation(.high)
                    .frame(width:size*208/120,height:size*176/120).offset(x:size*24/120,y:size*11/120)
            } else {Face(wink:false,blink:false,size:size)}
        }.frame(width:size,height:size).accessibilityLabel("Аля в наушниках")
    }
}
/// Single recorded frames used as facial expressions (eyes only differ from neutral).
enum Expression: String, CaseIterable {
    case wink, smile, sleepy
    var source: (atlas: String, frame: Int) {
        switch self {
        case .wink: return ("wink", 15)
        case .smile: return ("eye_smile", 13)
        case .sleepy: return ("double_blink", 12)
        }
    }
}
enum ExpressionFrames {
    struct Frame: @unchecked Sendable { let image: CGImage; let verticalOffset: Double }
    private final class Store: @unchecked Sendable {
        let lock = NSLock()
        var frames: [Expression: Frame] = [:]
    }
    private static let store = Store()
    static func frame(_ e: Expression) -> Frame? {
        store.lock.lock(); defer { store.lock.unlock() }
        return store.frames[e]
    }
    static func preload() {
        for e in Expression.allCases where frame(e) == nil {
            guard let image = MotionFrames.standaloneFrame(e.source.atlas, index: e.source.frame),
                  let offset = MotionFrames.verticalOffset(e.source.atlas) else { continue }
            store.lock.lock(); store.frames[e] = Frame(image: image, verticalOffset: offset); store.lock.unlock()
        }
    }
}
struct ExpressionFace: View {
    let expression: Expression
    let size: Double
    var body: some View {
        Group {
            if let f = ExpressionFrames.frame(expression) {
                RecordedFrame(image: f.image, size: size, verticalOffset: f.verticalOffset)
            } else { OriginalNeutralFace(size: size) }
        }.frame(width: size, height: size).accessibilityLabel("Аля")
    }
}
/// Idle "alive" motion, rendered by Core Animation on the GPU (no per-frame SwiftUI work).
struct AmbientKeyframes {
    let breath: (CATransform3D, CATransform3D)
    let float: (CATransform3D, CATransform3D)
    let sway: (CATransform3D, CATransform3D)
    static let breathLeg = 1.8, floatLeg = 2.35, swayLeg = 3.15
}
func ambientKeyframes(pivot: CGPoint, anchor: CGPoint, up: CGFloat) -> AmbientKeyframes {
    let d = CGPoint(x: pivot.x - anchor.x, y: pivot.y - anchor.y)
    func about(_ m: CATransform3D) -> CATransform3D {
        CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-d.x, -d.y, 0), m),
                            CATransform3DMakeTranslation(d.x, d.y, 0))
    }
    let tilt = 1.1 * Double.pi / 180
    return AmbientKeyframes(
        breath: (about(CATransform3DMakeScale(1.005, 0.988, 1)), about(CATransform3DMakeScale(0.995, 1.012, 1))),
        float: (CATransform3DMakeTranslation(0, -1.3 * up, 0), CATransform3DMakeTranslation(0, 1.3 * up, 0)),
        sway: (about(CATransform3DMakeRotation(-tilt, 0, 0, 1)), about(CATransform3DMakeRotation(tilt, 0, 0, 1))))
}
func applyTransform(_ m: CATransform3D, _ v: CGPoint) -> CGPoint {
    CGPoint(x: v.x * m.m11 + v.y * m.m21 + m.m41, y: v.x * m.m12 + v.y * m.m22 + m.m42)
}
struct OriginalMotionFace:View {
    let clip:MotionClip
    let size:Double
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/60.0)) { _ in
            let elapsed=max(0,ProcessInfo.processInfo.systemUptime-clip.start)
            let fadeIn=clip.frameset.retina ? 0.055 : 0.09
            let fadeOut=clip.frameset.retina ? 0.085 : 0.14
            let blend=min(1,elapsed/fadeIn,max(0,clip.duration-elapsed)/fadeOut)
            let pos=elapsed*Double(clip.fps)
            let tween=pos-floor(pos)
            let next=clip.image(elapsed:(floor(pos)+1.0)/Double(clip.fps))
            let current=clip.image(elapsed:elapsed)
            ZStack {
                if blend<1 {OriginalNeutralFace(size:size)}
                ZStack {
                    RecordedFrame(image:current,size:size,verticalOffset:clip.verticalOffset)
                    if next !== current && tween>0.02 {
                        RecordedFrame(image:next,size:size,verticalOffset:clip.verticalOffset).opacity(tween)
                    }
                }
                .opacity(blend)
            }
        }.frame(width:size,height:size)
        .accessibilityLabel("Оригинальная анимация Али")
    }
}
private func hash01(_ i:Int,_ k:Double)->Double {
    let v=sin(Double(i)*12.9898+k*78.233)*43758.5453
    return v-floor(v)
}
private func smoothstep(_ a:Double,_ b:Double,_ x:Double)->Double {
    let t=min(1,max(0,(x-a)/(b-a)))
    return t*t*(3-2*t)
}
/// Particle sizes scale with the figure but stay inside the transparent panel.
func particleScale(_ size:Double)->Double { min(1.0,max(0.56,size/96)) }
struct Confetti: View {
    let size:Double
    var elapsedOverride:Double?=nil
    static let duration=1.75
    @State private var start=Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let colors:[Color]=[.purple,.mint,.yellow,.pink,.orange,.cyan,Color(red:0.80,green:0.69,blue:0.98)]
    var body: some View {
        if reduceMotion {
            EmptyView()
        } else {
            TimelineView(.animation(minimumInterval:1.0/60.0)) { tick in
                let T=max(0,elapsedOverride ?? tick.date.timeIntervalSince(start))
                Canvas { ctx,box in Self.draw(ctx,box:box,T:T,k:particleScale(size)) }
            }
            .frame(width:240,height:240)
            .accessibilityHidden(true)
            .onAppear {start=Date()}
        }
    }
    static func draw(_ ctx:GraphicsContext,box:CGSize,T:Double,k:Double) {
        let t=T/duration
        guard t<1 else {return}
        let cx=box.width/2, cy=box.height/2
        // Soft pop ring at launch.
        if T<0.32 {
            let q=T/0.32
            var ring=ctx
            ring.opacity=(1-q)*0.55
            let r=(10+34*(1-pow(1-q,3)))*k
            ring.stroke(Path(ellipseIn:CGRect(x:cx-r,y:cy-r,width:r*2,height:r*2)),
                        with:.color(Color(red:0.86,green:0.78,blue:1.0)),lineWidth:max(0.8,2.2*(1-q)))
        }
        let drag=2.3, gravity=78.0*k
        let decay=(1-exp(-drag*T))/drag
        for i in 0..<34 {
            let r1=hash01(i,1), r2=hash01(i,2), r3=hash01(i,3), r4=hash01(i,4)
            let a = -Double.pi/2+(r1-0.5)*Double.pi*1.3
            let speed=(92+78*r2)*k
            let vx=cos(a)*speed, vy=sin(a)*speed-26*k
            let x=cx+vx*decay+sin(T*(4+3*r3)+r4*6)*3*k*T
            let y=cy+vy*decay+0.5*gravity*T*T
            let alpha=min(1,T*14)*(1-smoothstep(0.62,1,t+r4*0.08))
            guard alpha>0.01 else {continue}
            var p=ctx
            p.opacity=alpha
            p.translateBy(x:x,y:y)
            p.rotate(by:.degrees(r3*360+T*(r4>0.5 ? 420 : -360)))
            // Paper flutter: fake 3D tumble by squashing one axis.
            p.scaleBy(x:max(0.18,abs(cos(T*(5+5*r2)+r1*3))),y:1)
            let color=colors[i%colors.count]
            switch i%5 {
            case 0:
                let d=4.6*k
                p.fill(Path(ellipseIn:CGRect(x:-d/2,y:-d/2,width:d,height:d)),with:.color(color))
            case 1:
                let s=5.0*k
                var star=Path()
                star.move(to:CGPoint(x:0,y:-s));star.addLine(to:CGPoint(x:s*0.28,y:-s*0.28))
                star.addLine(to:CGPoint(x:s,y:0));star.addLine(to:CGPoint(x:s*0.28,y:s*0.28))
                star.addLine(to:CGPoint(x:0,y:s));star.addLine(to:CGPoint(x:-s*0.28,y:s*0.28))
                star.addLine(to:CGPoint(x:-s,y:0));star.addLine(to:CGPoint(x:-s*0.28,y:-s*0.28))
                star.closeSubpath()
                p.fill(star,with:.color(.yellow))
            default:
                let w=(i%3==0 ? 3.2 : 4.0)*k, h=(i%3==0 ? 9.0 : 7.0)*k
                p.fill(Path(roundedRect:CGRect(x:-w/2,y:-h/2,width:w,height:h),cornerRadius:1.2*k),with:.color(color))
            }
        }
    }
}
struct PetHearts: View {
    let size:Double
    var elapsedOverride:Double?=nil
    @State private var start=Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let items:[(symbol:String,color:Color,dx:Double,lift:Double,scale:Double,sway:Double,delay:Double)]=[
        ("heart.fill",.pink,-22,40,0.92,5,0.00),
        ("sparkle",.yellow,4,50,0.86,-4,0.07),
        ("heart.fill",Color(red:0.80,green:0.65,blue:1.0),22,36,0.84,6,0.12),
        ("heart.fill",Color(red:1.0,green:0.52,blue:0.78),-9,54,0.74,-5,0.20),
        ("sparkle",.mint,15,44,0.78,4,0.26),
        ("heart.fill",.pink,2,58,0.66,-3,0.33)
    ]
    var body: some View {
        TimelineView(.animation(minimumInterval:1.0/60.0)) { tick in
            let elapsed=max(0,elapsedOverride ?? tick.date.timeIntervalSince(start))
            let k=particleScale(size)
            ZStack {
                ForEach(items.indices,id:\.self) { i in
                    let item=items[i]
                    let p=min(1.0,max(0.0,(elapsed-item.delay)/1.2))
                    let eased=1-pow(1-p,2.4)
                    let wave=reduceMotion ? 0 : sin(p * .pi*2.4)*item.sway*k
                    // Pop in with a slight overshoot, then drift and fade.
                    let pop=p<0.18 ? (p/0.18)*1.18 : 1.18-0.18*smoothstep(0.18,0.4,p)
                    Image(systemName:item.symbol)
                        .font(.system(size:14*item.scale*k,weight:.semibold))
                        .foregroundStyle(item.color)
                        .shadow(color:item.color.opacity(0.45),radius:2.5*k)
                        .scaleEffect(p==0 ? 0.01 : pop*(1-0.25*p))
                        .offset(x:item.dx*k*(0.3+0.7*eased)+wave,y:-item.lift*k*eased)
                        .opacity(p==0 ? 0 : min(1,p*6)*(1-smoothstep(0.55,1,p)))
                }
            }
            .frame(width:200,height:200)
        }
        .accessibilityHidden(true)
        .onAppear {start=Date()}
    }
}
struct WorkingBadge: View {
    let label: String?
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(Color(red: 0.79, green: 0.69, blue: 0.98))
                .frame(width: 6, height: 6)
                .scaleEffect(reduceMotion ? 1 : (pulse ? 1.28 : 0.78))
                .opacity(reduceMotion ? 1 : (pulse ? 1.0 : 0.48))
            Text(verbatim: label ?? "В работе")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color(red: 0.95, green: 0.93, blue: 0.99))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .frame(maxWidth: 148)
        .background(Color(red: 0.11, green: 0.11, blue: 0.15).opacity(0.86), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}
struct PetGestureDetector {
    private var lastX: CGFloat?
    private var lastDirection = 0
    private var accumulatedTravel: CGFloat = 0
    private var flipTimestamps: [TimeInterval] = []
    private var lastTriggerAt: TimeInterval = -.infinity
    mutating func reset() {
        lastX = nil
        lastDirection = 0
        accumulatedTravel = 0
    }
    mutating func feed(point: CGPoint?, now: TimeInterval) -> Bool {
        guard let point else { reset(); return false }
        guard let prevX = lastX else { lastX = point.x; return false }
        lastX = point.x
        if now - lastTriggerAt < 4.0 { return false }
        let dx = point.x - prevX
        if abs(dx) < 1.5 { return false }
        let dir = dx > 0 ? 1 : -1
        if lastDirection == 0 {
            lastDirection = dir
            accumulatedTravel = abs(dx)
            return false
        }
        if dir == lastDirection {
            accumulatedTravel += abs(dx)
            return false
        }
        if accumulatedTravel >= 12 {
            flipTimestamps.append(now)
            flipTimestamps.removeAll { now - $0 > 1.35 }
        }
        lastDirection = dir
        accumulatedTravel = abs(dx)
        if flipTimestamps.count >= 3 {
            flipTimestamps.removeAll()
            lastTriggerAt = now
            return true
        }
        return false
    }
}
private struct Regions: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { _, b in b } }
}
extension View {
    fileprivate func region(_ name: String) -> some View {
        background(GeometryReader { g in Color.clear.preference(key: Regions.self, value: [name:g.frame(in:.named("overlay"))]) })
    }
}
struct OverlayView: View {
    @ObservedObject var app: Companion
    let regions: ([String: CGRect]) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let still = reduceMotion || app.dragging
        let hovered = !still && app.hoveringFace
        let hoverScale = hovered ? 1.02 : 1.0
        let hoverLift = hovered ? -3.0 : 0.0
        let popScale = (!reduceMotion && app.burst) ? 1.03 : 1.0
        let bounceX = (!reduceMotion && app.landingBounce) ? 1.06 : 1.0
        let bounceY = (!reduceMotion && app.landingBounce) ? 0.93 : 1.0
        VStack(alignment: .trailing, spacing: 8) {
            ZStack(alignment:.bottomTrailing) {
                Group {
                    if let run=app.signature { SignatureFace(run:run,size:app.size).id(run.id) }
                    else if let clip=app.originalClip { OriginalMotionFace(clip:clip,size:app.size).id(clip.marker) }
                    else if let e=app.stillExpression { ExpressionFace(expression:e,size:app.size) }
                    else { OriginalNeutralFace(size:app.size) }
                }
                .scaleEffect(x: hoverScale * popScale * bounceX, y: hoverScale * popScale * bounceY, anchor: .bottom)
                .rotationEffect(.degrees(reduceMotion ? 0 : app.dragTilt), anchor: .top)
                .offset(y: hoverLift)
                .animation(.spring(response: 0.30, dampingFraction: 0.72), value: hovered)
                .animation(.interactiveSpring(response: 0.20, dampingFraction: 0.62), value: app.dragTilt)
                .animation(.spring(response: 0.32, dampingFraction: 0.46), value: app.landingBounce)
                .animation(.spring(response: 0.36, dampingFraction: 0.55), value: app.burst)
                .region("face")
                .overlay {
                    ZStack {
                        if app.burst { Confetti(size: app.size).offset(y: -app.size * 0.12) }
                        if app.petHearts { PetHearts(size: app.size).offset(y: -app.size * 0.22) }
                    }
                    .allowsHitTesting(false)
                }
                if app.isWorking {
                    WorkingBadge(label: app.workingStatus)
                        .offset(x: 4, y: 18)
                        .transition(.opacity.combined(with: .scale(scale: 0.85, anchor: .top)))
                }
            }.frame(width:150,height:138,alignment:.bottomTrailing)
            .animation(.easeOut(duration: 0.22), value: app.isWorking)
        }.padding(.trailing,83).padding(.bottom,35)
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottomTrailing)
        .coordinateSpace(name:"overlay")
        .onPreferenceChange(Regions.self,perform:regions)
    }
}
final class DragHost: NSHostingView<OverlayView> {
    var left: ((NSEvent) -> Void)?
    var drag: (() -> Void)?
    var up: (() -> Void)?
    var right: ((NSEvent) -> Void)?
    override func mouseDown(with event: NSEvent) { left?(event) }
    override func mouseDragged(with event:NSEvent) {drag?()}
    override func mouseUp(with event:NSEvent) {up?()}
    override func rightMouseDown(with event: NSEvent) { right?(event) }
    override func hitTest(_ point: NSPoint) -> NSView? { self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
final class FloatingFigure: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?)->NSRect {frameRect}
}
private let resultTailHeight:CGFloat=8
struct ResultTail:Equatable {
    var x:CGFloat=34
    var pointsDown=true
}
private struct SpeechBubbleShape:Shape {
    let tail:ResultTail
    func path(in rect:CGRect)->Path {
        let w=rect.width,h=rect.height-resultTailHeight
        guard w>44,h>32 else {return Path(roundedRect:rect,cornerRadius:12)}
        let r:CGFloat=16, x=min(max(tail.x,24),w-24)
        func pt(_ xx:CGFloat,_ yy:CGFloat)->CGPoint {
            CGPoint(x:rect.minX+xx,y:rect.minY+(tail.pointsDown ? yy : rect.height-yy))
        }
        return Path { p in
            p.move(to:pt(r,0));p.addLine(to:pt(w-r,0))
            p.addQuadCurve(to:pt(w,r),control:pt(w,0));p.addLine(to:pt(w,h-r))
            p.addQuadCurve(to:pt(w-r,h),control:pt(w,h));p.addLine(to:pt(x+9,h))
            p.addCurve(to:pt(x+2,h+resultTailHeight-1),control1:pt(x+5,h),control2:pt(x+4,h+resultTailHeight-1))
            p.addQuadCurve(to:pt(x-2,h+resultTailHeight-1),control:pt(x,h+resultTailHeight+1))
            p.addCurve(to:pt(x-8,h),control1:pt(x-4,h+resultTailHeight-1),control2:pt(x-4,h))
            p.addLine(to:pt(r,h));p.addQuadCurve(to:pt(0,h-r),control:pt(0,h))
            p.addLine(to:pt(0,r));p.addQuadCurve(to:pt(r,0),control:pt(0,0))
            p.closeSubpath()
        }
    }
}
final class ResultCardMotion:ObservableObject {
    @Published var tail=ResultTail()
    @Published var hovering=false
    @Published var closeHovering=false
    @Published var copyHovering=false
    @Published var copied=false
    @Published var pressing=false
}
private let resultInset:CGFloat=17
private let resultButtonHeight:CGFloat=33
private let resultButtonWidth:CGFloat=158
private struct ResultVibrancy:NSViewRepresentable {
    func makeNSView(context:Context)->NSVisualEffectView {
        let v=NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance=NSAppearance(named:.darkAqua)
        return v
    }
    func updateNSView(_ view:NSVisualEffectView,context:Context) {}
}
struct Bubble: View {
    let text: String
    let width: CGFloat
    let style:CardStyle
    var targetName:String?=nil
    var opensFinder:Bool {targetName != nil}
    var messageLines:(primary:String,secondary:String?) {
        let parts=text.split(separator:"\n",maxSplits:1,omittingEmptySubsequences:false)
        return (parts.first.map(String.init) ?? text,parts.count>1 ? String(parts[1]) : nil)
    }
    var actionTitle:String {opensFinder ? "Показать в Finder" : "Открыть чат"}
    private let ink=Color(red:0.96,green:0.94,blue:0.99)
    private let muted=Color(red:0.71,green:0.68,blue:0.77)
    private let accent=Color(red:0.80,green:0.71,blue:0.99)
    @ObservedObject var motion=ResultCardMotion()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var resultCard:some View {
        VStack(alignment:.leading,spacing:7) {
            VStack(alignment:.leading,spacing:1) {
                Text(verbatim:messageLines.primary)
                    .font(.system(size:14,weight:.regular)).foregroundStyle(ink)
                    .lineSpacing(1).frame(maxWidth:.infinity,alignment:.leading)
                    .fixedSize(horizontal:false,vertical:true)
                if let secondary=messageLines.secondary {
                    Text(verbatim:secondary).font(.system(size:12)).foregroundStyle(muted)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
            .padding(.trailing,49)
            .overlay(alignment:.topTrailing) {
                HStack(spacing:4) {
                    Image(systemName:motion.copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size:9,weight:.semibold))
                        .foregroundStyle(motion.copied ? Color.mint : (motion.copyHovering ? ink : muted))
                        .frame(width:22,height:22)
                        .background(Color.white.opacity(motion.copyHovering ? 0.17 : 0.075),in:Circle())
                        .accessibilityLabel("Копировать")
                    Image(systemName:"xmark").font(.system(size:9,weight:.semibold))
                        .foregroundStyle(motion.closeHovering ? ink : muted)
                        .frame(width:22,height:22)
                        .background(Color.white.opacity(motion.closeHovering ? 0.17 : 0.075),in:Circle())
                        .accessibilityLabel("Закрыть")
                }
            }
            if let targetName {
                HStack(spacing:7) {
                    Image(systemName:targetName.lowercased().hasSuffix(".zip") ? "doc.zipper" : "doc").font(.system(size:12))
                        .foregroundStyle(muted)
                        .accessibilityHidden(true)
                    Text(verbatim:targetName).font(.system(size:11.5))
                        .foregroundStyle(muted).lineLimit(1).truncationMode(.middle)
                        .help(targetName)
                    Spacer(minLength:0)
                }
                .padding(.top,1)
            }
            HStack(spacing:0) {
                HStack(spacing:7) {
                    if opensFinder {
                        Image(nsImage:NSWorkspace.shared.icon(forFile:"/System/Library/CoreServices/Finder.app"))
                            .resizable().scaledToFit().frame(width:15,height:15)
                            .saturation(0).opacity(0.88).accessibilityHidden(true)
                    } else {
                        Image(systemName:"bubble.left").font(.system(size:11)).accessibilityHidden(true)
                    }
                    Text(actionTitle).font(.system(size:11.5,weight:.medium)).lineLimit(1).layoutPriority(2)
                    Spacer(minLength:1)
                }
                .padding(.horizontal,10)
                .frame(width:min(resultButtonWidth,max(0,width-2*resultInset)),height:resultButtonHeight)
                .foregroundStyle(ink)
                .background(RoundedRectangle(cornerRadius:8).fill(
                    Color.white.opacity(motion.pressing ? 0.13 : motion.hovering ? 0.12 : 0.05)))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(
                    Color.white.opacity(motion.hovering ? 0.31 : 0.18),lineWidth:0.8))
                .accessibilityElement(children:.combine)
                .accessibilityAddTraits(.isButton)
                Spacer(minLength:0)
            }
            .padding(.top,2)
        }
        .padding(resultInset).frame(width:width)
        .padding(motion.tail.pointsDown ? .bottom : .top,resultTailHeight)
        .background {
            ZStack {
                if ProcessInfo.processInfo.environment["ALYA_RESULT_TEST_PNG"] == nil {
                    ResultVibrancy()
                } else {
                    Color(red:0.095,green:0.104,blue:0.127)
                }
                LinearGradient(colors:[Color(red:0.19,green:0.20,blue:0.23).opacity(0.49),
                                       Color(red:0.091,green:0.10,blue:0.126).opacity(0.47)],
                               startPoint:.topLeading,endPoint:.bottomTrailing)
            }.clipShape(SpeechBubbleShape(tail:motion.tail))
        }
        .overlay(SpeechBubbleShape(tail:motion.tail).stroke(Color.white.opacity(0.22),lineWidth:0.8)
            .allowsHitTesting(false))
        .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:motion.hovering)
        .animation(reduceMotion ? nil : .easeOut(duration:0.10),value:motion.pressing)
        .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:motion.closeHovering)
        .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:motion.copyHovering)
        .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:motion.copied)
    }
    @ViewBuilder var body: some View {
        if style == .result {
            resultCard.accessibilityIdentifier("companion-card")
        } else {
            VStack(alignment:.leading,spacing:7) {
                HStack(spacing:6) {
                    Image(systemName:style.icon).font(.system(size:11,weight:.semibold)).foregroundStyle(style.tint)
                    Text(style.label).font(.system(size:10,weight:.bold,design:.rounded)).tracking(1.35).foregroundStyle(style.tint)
                    Spacer()
                    Image(systemName:motion.copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size:10,weight:.semibold))
                        .foregroundStyle(motion.copied ? Color.green : (motion.copyHovering ? .primary : .secondary))
                        .frame(width:18,height:18)
                        .accessibilityLabel("Копировать")
                    Image(systemName:"xmark").font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary)
                        .frame(width:18,height:18)
                }
                Text(verbatim:text).font(.system(size:14,weight:.medium,design:.rounded))
                    .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            }
            .padding(13).frame(width:width)
            .background(.thickMaterial,in:RoundedRectangle(cornerRadius:17))
            .overlay(RoundedRectangle(cornerRadius:17).strokeBorder(style.tint.opacity(0.42),lineWidth:1))
            .accessibilityIdentifier("companion-card")
        }
    }
}
func bubbleFrame(avatar:CGRect,bounds:CGRect,size:CGSize,gap:CGFloat=9)->CGRect {
    let inset:CGFloat=7
    let safe=bounds.insetBy(dx:inset,dy:inset)
    let w=min(size.width,safe.width),h=min(size.height,safe.height)
    let above=avatar.maxY+gap,below=avatar.minY-gap-h
    let y=above+h<=safe.maxY ? above : below>=safe.minY ? below :
        (safe.maxY-avatar.maxY>avatar.minY-safe.minY ? above : below)
    let x=min(max(avatar.midX-w/2,safe.minX),safe.maxX-w)
    return CGRect(x:x,y:min(max(y,safe.minY),safe.maxY-h),width:w,height:h)
}
private func speechPlacement(avatar:CGRect,bounds:CGRect,size:CGSize)->(frame:CGRect,tail:ResultTail) {
    var frame=bubbleFrame(avatar:avatar,bounds:bounds,size:size,gap:4)
    let safe=bounds.insetBy(dx:7,dy:7)
    frame.origin.x=min(max(safe.minX,avatar.midX-34),safe.maxX-frame.width)
    let x=min(max(avatar.midX-frame.minX,24),max(24,frame.width-24))
    return (frame,ResultTail(x:x,pointsDown:frame.midY>=avatar.midY))
}
private func resultCardBounds(_ bounds:NSRect,flipped:Bool,tail:ResultTail)->NSRect {
    let insetAtMinY=flipped ? !tail.pointsDown : tail.pointsDown
    return NSRect(x:bounds.minX,y:bounds.minY+(insetAtMinY ? resultTailHeight : 0),
                  width:bounds.width,height:max(0,bounds.height-resultTailHeight))
}
private func resultFooterRect(_ bounds:NSRect, flipped:Bool,tail:ResultTail) -> NSRect {
    let card=resultCardBounds(bounds,flipped:flipped,tail:tail)
    let width=min(resultButtonWidth,max(0,card.width-2*resultInset))
    return NSRect(x:card.minX+resultInset,
           y:flipped ? card.maxY-resultInset-resultButtonHeight : card.minY+resultInset,
           width:width,height:resultButtonHeight)
}
final class CardHost: NSHostingView<Bubble> {
    var dismiss:(() -> Void)?
    var showResult:(() -> Void)?
    var copyText:(() -> Void)?
    private var resultPressed=false
    private var buttonCursor=false
    private var hoverArea:NSTrackingArea?
    private var copiedResetTask:Task<Void,Never>?
    private var closeRect:NSRect {
        let card=resultCardBounds(bounds,flipped:isFlipped,tail:rootView.motion.tail)
        return NSRect(x:card.maxX-resultInset-22,
                      y:isFlipped ? card.minY+resultInset : card.maxY-resultInset-22,width:22,height:22)
    }
    private var copyRect:NSRect {
        if rootView.style == .result {
            let card=resultCardBounds(bounds,flipped:isFlipped,tail:rootView.motion.tail)
            return NSRect(x:card.maxX-resultInset-48,
                          y:isFlipped ? card.minY+resultInset : card.maxY-resultInset-22,width:22,height:22)
        }
        return NSRect(x:bounds.maxX-13-42,
                      y:isFlipped ? bounds.minY+11 : bounds.maxY-11-20,width:20,height:20)
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        if copyText != nil { addCursorRect(copyRect,cursor:.pointingHand) }
        guard showResult != nil else {return}
        addCursorRect(resultFooterRect(bounds,flipped:isFlipped,tail:rootView.motion.tail),cursor:.pointingHand)
        addCursorRect(closeRect,cursor:.pointingHand)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea {removeTrackingArea(hoverArea);self.hoverArea=nil}
        if showResult != nil || copyText != nil {
            let area=NSTrackingArea(rect:.zero,options:[.activeAlways,.inVisibleRect,.mouseMoved,.mouseEnteredAndExited],owner:self)
            addTrackingArea(area);hoverArea=area
        }
        window?.invalidateCursorRects(for:self)
    }
    override func mouseEntered(with event:NSEvent) { trackPointer(NSEvent.mouseLocation) }
    override func mouseMoved(with event:NSEvent) { trackPointer(NSEvent.mouseLocation) }
    override func mouseExited(with event:NSEvent) { trackPointer(nil) }
    func trackPointer(_ screenPoint:CGPoint?) {
        let point:CGPoint?
        if let screenPoint,let window,window.isVisible,window.frame.contains(screenPoint) {
            point=convert(window.convertPoint(fromScreen:screenPoint),from:nil)
        } else {point=nil}
        let onResult=point.map(targetsResult) ?? false
        let onClose=point.map(targetsClose) ?? false
        let onCopy=point.map(targetsCopy) ?? false
        if rootView.motion.hovering != onResult {rootView.motion.hovering=onResult}
        if rootView.motion.closeHovering != onClose {rootView.motion.closeHovering=onClose}
        if rootView.motion.copyHovering != onCopy {rootView.motion.copyHovering=onCopy}
        if onResult || onClose || onCopy {
            // Nonactivating panels do not reliably receive AppKit cursor updates.
            NSCursor.pointingHand.set()
            buttonCursor=true
        } else {restoreCursor()}
    }
    private func restoreCursor() {
        if buttonCursor {NSCursor.arrow.set();buttonCursor=false}
    }
    func targetsClose(_ p:NSPoint)->Bool {showResult != nil && closeRect.contains(p)}
    func targetsCopy(_ p:NSPoint)->Bool {copyText != nil && copyRect.contains(p)}
    func targetsResult(_ point:NSPoint) -> Bool {
        showResult != nil && resultFooterRect(bounds,flipped:isFlipped,tail:rootView.motion.tail).contains(point)
    }
    override func mouseDown(with event:NSEvent) {
        let pt=convert(event.locationInWindow,from:nil)
        if targetsCopy(pt) {
            copyText?()
            rootView.motion.copied=true
            copiedResetTask?.cancel()
            copiedResetTask=Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds:1_100_000_000)
                self?.rootView.motion.copied=false
            }
            return
        }
        resultPressed=targetsResult(pt)
        rootView.motion.pressing=resultPressed
        if !resultPressed {restoreCursor();dismiss?()}
    }
    override func mouseUp(with event:NSEvent) {
        defer {resultPressed=false;rootView.motion.pressing=false}
        if resultPressed && targetsResult(convert(event.locationInWindow,from:nil)) {restoreCursor();showResult?()}
    }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
    override func hitTest(_ point:NSPoint) -> NSView? {self}
}

private let companionChatBundle = "com.openai.codex"
private let quietCardsKey="quiet-cards-in-chatgpt"
private let quietCallsKey="quiet-cards-on-calls"
private let dndUntilKey="dnd-until-epoch"
private let statusItemEnabledKey="show-menu-bar-icon"
private let globalHotKeysEnabledKey="global-hotkeys-enabled"
private let companionChatURLKey="companion-chat-url"
private let defaultCompanionChatURL="https://chatgpt.com/"
private let cardHistoryKey="card-history-v1"
private let maxCardHistoryCount=10
private let callBundleIdentifiers:Set<String> = [
    "us.zoom.xos",
    "com.apple.FaceTime",
    "com.microsoft.teams2",
    "com.microsoft.teams",
    "com.cisco.webexmeetingsapp"
]
private func isDNDActive(until:Double, now:TimeInterval = Date().timeIntervalSince1970)->Bool {
    until < 0 || until > now
}
private func isMicrophoneInUse()->Bool {
    var deviceID = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID) == noErr,
          deviceID != kAudioObjectUnknown else { return false }
    var running: UInt32 = 0
    var runSize = UInt32(MemoryLayout<UInt32>.size)
    var runAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    guard AudioObjectGetPropertyData(deviceID, &runAddress, 0, nil, &runSize, &running) == noErr else { return false }
    return running != 0
}
private func shouldSuppressCards(quietChatGPT:Bool, quietCalls:Bool, dndUntil:Double, frontBundle:String?, callActive:Bool, now:TimeInterval = Date().timeIntervalSince1970)->Bool {
    if isDNDActive(until:dndUntil, now:now) { return true }
    if suppressPetCards(quietChatGPT, frontBundle:frontBundle) { return true }
    if quietCalls && callActive { return true }
    return false
}
private enum CardChime:String,CaseIterable {
    case silent, pop, tink, glass, purr, ping
    static let key = "card-chime"
    static func selected(in defaults:UserDefaults = .standard)->Self {
        defaults.string(forKey:key).flatMap(Self.init(rawValue:)) ?? .silent
    }
    var title:String {
        switch self {
        case .silent: return "Без звука"
        case .pop: return "Щелчок"
        case .tink: return "Колокольчик"
        case .glass: return "Стекло"
        case .purr: return "Мурчание"
        case .ping: return "Сигнал"
        }
    }
    var url:URL? {
        guard self != .silent else {return nil}
        return URL(fileURLWithPath:"/System/Library/Sounds",isDirectory:true)
            .appendingPathComponent(rawValue.capitalized).appendingPathExtension("aiff")
    }
}
private func suppressPetCards(_ enabled:Bool, frontBundle:String?)->Bool {
    enabled && frontBundle==companionChatBundle
}
private func companionChatURL(defaults: UserDefaults = .standard) -> URL? {
    if let raw = defaults.string(forKey: companionChatURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
       !raw.isEmpty,
       let url = URL(string: raw),
       let scheme = url.scheme?.lowercased(),
       scheme == "https" || scheme == "http" {
        return url
    }
    return URL(string: defaultCompanionChatURL)
}
private func opensChat(clickCount: Int, dragged: Bool, releasedOnFace: Bool, docked: Bool = false) -> Bool {
    !dragged && releasedOnFace && (docked ? clickCount == 1 : clickCount == 2)
}

@MainActor private final class GlobalHotKeyManager {
    enum Action: UInt32, CaseIterable {
        case openChat = 1
        case toggleVisibility = 2
        var keyCode: UInt32 {
            switch self {
            case .openChat: return UInt32(kVK_ANSI_A)
            case .toggleVisibility: return UInt32(kVK_ANSI_H)
            }
        }
        var modifiers: UInt32 { UInt32(controlKey | optionKey) }
    }
    private let signature: OSType = 0x414C5941 // 'ALYA'
    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [EventHotKeyRef] = []
    private let onAction: @MainActor (Action) -> Void
    private(set) var isRegistered = false

    init(onAction: @escaping @MainActor (Action) -> Void) {
        self.onAction = onAction
    }

    func register() {
        unregister()
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr, let action = Action(rawValue: hotKeyID.id) else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in manager.onAction(action) }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &handlerRef
        )
        guard status == noErr else { return }
        for action in Action.allCases {
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: signature, id: action.rawValue)
            if RegisterEventHotKey(action.keyCode, action.modifiers, hkID, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                hotKeyRefs.append(ref)
            }
        }
        isRegistered = !hotKeyRefs.isEmpty
    }

    func unregister() {
        for ref in hotKeyRefs { UnregisterEventHotKey(ref) }
        hotKeyRefs.removeAll()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        isRegistered = false
    }
}

private enum PetEdge:CaseIterable {
    case left,right,bottom,top
    var vertical:Bool {self == .left || self == .right}
    // AppKit / Core Animation use a bottom-left origin.
    var peekAngle:CGFloat {
        switch self {
        case .bottom:return 0
        case .left:return -.pi/2
        case .right:return .pi/2
        case .top:return .pi
        }
    }
    func gap(from rect:CGRect,inside bounds:CGRect)->CGFloat {
        switch self {
        case .left:return rect.minX-bounds.minX
        case .right:return bounds.maxX-rect.maxX
        case .bottom:return rect.minY-bounds.minY
        case .top:return bounds.maxY-rect.maxY
        }
    }
}
private struct PetDock {
    let side:PetEdge
    let screen:CGRect
    let openOrigin:CGPoint
    let tuckedOrigin:CGPoint
    let openFace:CGRect
    let visiblePeek:CGRect
    var tabFrame:CGRect {
        let w:CGFloat=side.vertical ? 22 : 36
        let h:CGFloat=side.vertical ? 36 : 22
        let x=min(max(openFace.midX-w/2,screen.minX+2),screen.maxX-w-2)
        let y=min(max(openFace.midY-h/2+8,screen.minY+2),screen.maxY-h-2)
        switch side {
        case .left:return CGRect(x:screen.minX+1,y:y,width:w,height:h)
        case .right:return CGRect(x:screen.maxX-w-1,y:y,width:w,height:h)
        case .bottom:return CGRect(x:x,y:screen.minY,width:w,height:h)
        case .top:return CGRect(x:x,y:screen.maxY-h-1,width:w,height:h)
        }
    }
}
private func makePetDock(face:CGRect,origin:CGPoint,screen:CGRect,neighbors:[CGRect],
                         physicalScreen:CGRect?=nil,pointer:CGPoint?=nil)->PetDock? {
    let physical=physicalScreen ?? screen
    guard face.width>35,face.height>35,screen.width>face.width+20,screen.height>face.height+20 else {return nil}
    let center=CGPoint(x:face.midX,y:face.midY)
    let expanded=physical.insetBy(dx:-1,dy:-1)
    guard expanded.contains(center) || (pointer.map{expanded.contains($0)} ?? false) else {return nil}
    let nearPointer=pointer.flatMap { p -> PetEdge? in
        let pos=CGRect(origin:p,size:.zero)
        // Menu bar and Dock can intercept mouse movement before the physical edge.
        let distance: (PetEdge)->CGFloat = { side in
            min(abs(side.gap(from:pos,inside:physical)),abs(side.gap(from:pos,inside:screen)))
        }
        return PetEdge.allCases.filter{distance($0)<=24}
            .min{distance($0)<distance($1)}
    }
    let candidates=PetEdge.allCases.filter{$0.gap(from:face,inside:screen)<=20}
    guard let side=nearPointer ?? candidates.min(by:{$0.gap(from:face,inside:screen)<$1.gap(from:face,inside:screen)}) else {return nil}
    let outer:CGRect
    switch side {
    case .left:outer=CGRect(x:physical.minX-235,y:face.minY-24,width:235,height:face.height+48)
    case .right:outer=CGRect(x:physical.maxX,y:face.minY-24,width:235,height:face.height+48)
    case .bottom:outer=CGRect(x:face.minX-24,y:physical.minY-235,width:face.width+48,height:235)
    case .top:outer=CGRect(x:face.minX-24,y:physical.maxY,width:face.width+48,height:235)
    }
    guard !neighbors.contains(where:{$0.intersects(outer)}) else {return nil}
    let x=min(max(face.minX,screen.minX+6),screen.maxX-6-face.width)
    let y=min(max(face.minY,screen.minY+6),screen.maxY-6-face.height)
    let visible=min(32,max(22,(side.vertical ? face.width : face.height)*0.32))
    let openFace:CGRect,tuckedFace:CGRect
    switch side {
    case .left:
        openFace=CGRect(origin:CGPoint(x:screen.minX+6,y:y),size:face.size)
        tuckedFace=CGRect(origin:CGPoint(x:screen.minX+visible-face.width,y:y),size:face.size)
    case .right:
        openFace=CGRect(origin:CGPoint(x:screen.maxX-6-face.width,y:y),size:face.size)
        tuckedFace=CGRect(origin:CGPoint(x:screen.maxX-visible,y:y),size:face.size)
    case .bottom:
        openFace=CGRect(origin:CGPoint(x:x,y:screen.minY+6),size:face.size)
        tuckedFace=CGRect(origin:CGPoint(x:x,y:screen.minY+visible-face.height),size:face.size)
    case .top:
        openFace=CGRect(origin:CGPoint(x:x,y:screen.maxY-6-face.height),size:face.size)
        tuckedFace=CGRect(origin:CGPoint(x:x,y:screen.maxY-visible),size:face.size)
    }
    let peek=tuckedFace.intersection(screen)
    guard !peek.isNull else {return nil}
    let o=CGPoint(x:origin.x+openFace.minX-face.minX,y:origin.y+openFace.minY-face.minY)
    let t=CGPoint(x:origin.x+tuckedFace.minX-face.minX,y:origin.y+tuckedFace.minY-face.minY)
    return PetDock(side:side,screen:screen,openOrigin:o,tuckedOrigin:t,openFace:openFace,visiblePeek:peek)
}
private func petPeekOffset(_ edge:PetEdge,_ tab:CGSize)->CGPoint {
    // Rotate the exact bottom crop, including its 4 pt peek adjustment.
    let depth=edge.vertical ? tab.width : tab.height
    let d=4-depth/2
    switch edge {
    case .bottom:return CGPoint(x:0,y:d)
    case .left:return CGPoint(x:d,y:0)
    case .right:return CGPoint(x:-d,y:0)
    case .top:return CGPoint(x:0,y:-d)
    }
}
private extension PetDock {
    var peekArt:CGRect {
        let tab=tabFrame, offset=petPeekOffset(side,tab.size)
        return CGRect(x:tab.midX+offset.x-14,y:tab.midY+offset.y-14,width:28,height:28)
    }
    func animationViewport(from start:CGRect)->CGRect {
        let tab=tabFrame
        var bounds=screen
        switch side {
        case .left:bounds.origin.x=tab.minX;bounds.size.width=screen.maxX-tab.minX
        case .right:bounds.size.width=tab.maxX-screen.minX
        case .bottom:bounds.origin.y=tab.minY;bounds.size.height=screen.maxY-tab.minY
        case .top:bounds.size.height=tab.maxY-screen.minY
        }
        return start.union(openFace).union(tab).insetBy(dx:-8,dy:-8).integral.intersection(bounds)
    }
}
private func shouldTuckPet(dock:PetDock,peek:CGRect,pointer:CGPoint,hasCard:Bool)->Bool {
    let hover=peek.union(dock.openFace).insetBy(dx:-5,dy:-6).intersection(dock.screen)
    return !hasCard && !hover.contains(pointer)
}
private func edgeSpritePosition(_ art:CGRect,in viewport:CGRect)->CGPoint {
    CGPoint(x:art.midX-viewport.minX,y:art.midY-viewport.minY)
}
private func edgeSpriteScreenRect(position:CGPoint,scale:CGFloat,viewport:CGRect)->CGRect {
    let size=scale*120
    return CGRect(x:viewport.minX+position.x-size/2,y:viewport.minY+position.y-size/2,width:size,height:size)
}
private final class EdgeSlideCompletion:NSObject,CAAnimationDelegate {
    let finish:()->Void
    init(_ finish:@escaping ()->Void) {self.finish=finish}
    func animationDidStop(_ anim:CAAnimation,finished flag:Bool) {
        if flag {DispatchQueue.main.async(execute:finish)}
    }
}
private struct EdgeSpritePose {
    let art:CGRect
    let angle:CGFloat
}
private final class NativeEdgeCanvas:NSView {
    let sprite=CALayer()
    var generation=UUID()
    init(image:CGImage) {
        super.init(frame:.zero)
        wantsLayer=true
        layer?.masksToBounds=true
        sprite.bounds=CGRect(x:0,y:0,width:120,height:120)
        let imageLayer=CALayer()
        // Use the same atlas geometry as the static face, in AppKit coordinates.
        imageLayer.frame=CGRect(x:-20,y:-39,width:208,height:176)
        imageLayer.contents=image
        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .linear
        imageLayer.minificationFilter = .trilinear
        sprite.addSublayer(imageLayer)
        layer?.addSublayer(sprite)
    }
    required init?(coder:NSCoder) {nil}
    func animate(from:CGRect,to:CGRect,viewport:CGRect,duration:CFTimeInterval,tucked:Bool,
                 angleFrom:CGFloat=0,angleTo:CGFloat=0,completion:EdgeSlideCompletion?=nil) {
        sprite.removeAllAnimations()
        let start=edgeSpritePosition(from,in:viewport), end=edgeSpritePosition(to,in:viewport)
        let scaleFrom=from.width/120,scaleTo=to.width/120
        CATransaction.begin();CATransaction.setDisableActions(true)
        sprite.position=end
        sprite.transform=CATransform3DScale(CATransform3DMakeRotation(angleTo,0,0,1),scaleTo,scaleTo,1)
        CATransaction.commit()
        let move=CABasicAnimation(keyPath:"position");move.fromValue=NSValue(point:start);move.toValue=NSValue(point:end)
        let scale=CABasicAnimation(keyPath:"transform.scale");scale.fromValue=scaleFrom;scale.toValue=scaleTo
        let turn=CABasicAnimation(keyPath:"transform.rotation.z")
        let delta=angleTo-angleFrom
        let step = abs(abs(delta)-CGFloat.pi)<0.0001 ? delta : atan2(sin(delta),cos(delta))
        turn.fromValue=angleFrom;turn.toValue=angleFrom+step
        let group=CAAnimationGroup()
        move.duration=duration;scale.duration=duration;turn.duration=duration
        group.animations=[move,scale,turn];group.duration=duration;group.delegate=completion
        group.timingFunction=tucked ? CAMediaTimingFunction(controlPoints:0.45,0,0.70,0.70)
                                    : CAMediaTimingFunction(controlPoints:0.15,0.65,0.35,1)
        sprite.add(group,forKey:"edge-slide")
    }
    func currentPose(viewport:CGRect)->EdgeSpritePose? {
        guard let shown=sprite.presentation() else {return nil}
        let t=shown.transform
        let scale=hypot(t.m11,t.m12)
        guard scale>0.001 else {return nil}
        return EdgeSpritePose(art:edgeSpriteScreenRect(position:shown.position,scale:scale,viewport:viewport),
                              angle:atan2(t.m12,t.m11))
    }
}
private struct PetPeekView:View {
    let side:PetEdge
    let width:CGFloat
    let height:CGFloat
    var body:some View {
        let offset=petPeekOffset(side,CGSize(width:width,height:height))
        return OriginalNeutralFace(size:28)
            .rotationEffect(.radians(-side.peekAngle))
            .offset(x:offset.x,y:-offset.y)
            .frame(width:width,height:height)
            .clipped()
            .accessibilityLabel("Показать фигурку")
    }
}
private final class PetPeekHost:NSHostingView<PetPeekView> {
    var reveal:(()->Void)?
    var showContextMenu:((NSEvent,NSView)->Void)?
    override func mouseDown(with event:NSEvent) {
        if event.modifierFlags.contains(.control) {showContextMenu?(event,self)}
        else {reveal?()}
    }
    override func rightMouseDown(with event:NSEvent) {showContextMenu?(event,self)}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func hitTest(_ point:NSPoint)->NSView? {self}
}

@MainActor final class CompanionDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let figure = Companion()
    var panel: FloatingFigure?
    var receiver: Task<Void, Never>?
    var blinkLoop: Task<Void, Never>?
    var swayLoop: Task<Void, Never>?
    var mouseTimer: Timer?
    var bubble: FloatingFigure?
    var cardToken: AnyCancellable?
    var workingToken: AnyCancellable?
    fileprivate struct CardSnapshot: Codable, Equatable {
        let id: UUID
        let text: String
        let style: CardStyle
        let filename: String?
        let at: Date
        init(id: UUID = UUID(), text: String, style: CardStyle, filename: String?, at: Date = Date()) {
            self.id = id; self.text = text; self.style = style; self.filename = filename; self.at = at
        }
    }
    fileprivate var cardHistory: [CardSnapshot] = []
    fileprivate var lastPresentedCard: CardSnapshot? {
        get { cardHistory.first }
        set {
            if let value = newValue {
                recordCard(value, persist: false)
            } else {
                cardHistory.removeAll()
            }
        }
    }
    private var restoringLastCard=false
    private var manualCardVisible=false
    private var cardRenderRevision=0
    private var chimePlayer:NSSound?
    private var statusItem:NSStatusItem?
    private var statusMenu:NSMenu?
    private var hotKeys:GlobalHotKeyManager?
    private var dndTimer:Timer?
    private var pendingSingleClick:Task<Void,Never>?
    private var petDetector = PetGestureDetector()
    private var lastDragSample: (point: CGPoint, time: TimeInterval)?
    private var dragTiltDecay: Task<Void, Never>?
    var dragOrigin: (pointer:CGPoint,window:CGPoint)?
    var regions: [String:CGRect] = [:]
    var interacting = false
    var figureClickCount = 0
    var figureDragged = false
    private var edgeDock:PetDock?
    private var edgePeekWindow:FloatingFigure?
    private var isTucked=false
    private var ambientUp:CGFloat?
    private var ambientRunning=false
    private var screenLocked=false
    private var edgeArmed=false
    private var edgeMotion:EdgeSlideCompletion?
    private var edgeMotionWindow:FloatingFigure?
    private var edgeMotionViewport:CGRect?
    private var edgeMotionStart:EdgeSpritePose?
    private let edgePreference="tuck-at-screen-edge"
    var placing = false
    static let sizes = [36.0,66.0,96.0,126.0]
    static func resolvedSize(_ saved:Double)->Double {
        switch saved {
        case 60, 44: return sizes[0]
        case 78: return sizes[1]
        case 103: return sizes[2]
        default: return sizes.contains(saved) ? saved : sizes[2]
        }
    }
    func place() {
        guard let p=panel, let screen=NSScreen.main ?? NSScreen.screens.first else { return }
        placing=true; defer { placing=false }
        if UserDefaults.standard.object(forKey:"figure-origin-v3")==nil {
            if let prior=UserDefaults.standard.string(forKey:"figure-origin-v2") {
                let origin=NSPointFromString(prior)
                UserDefaults.standard.set(NSStringFromPoint(NSPoint(x:origin.x,y:origin.y-23)),forKey:"figure-origin-v3")
            } else if let prior=UserDefaults.standard.string(forKey:"figure-origin") {
                let origin=NSPointFromString(prior)
                UserDefaults.standard.set(NSStringFromPoint(NSPoint(x:origin.x+131,y:origin.y-23)),forKey:"figure-origin-v3")
            }
        }
        if let point=UserDefaults.standard.string(forKey:"figure-origin-v3") {
            let saved=NSPointFromString(point)
            let face=NSPoint(x:saved.x+p.frame.width-83-figure.size/2,y:saved.y+35+figure.size/2)
            if NSScreen.screens.contains(where:{$0.visibleFrame.contains(face)}) { p.setFrameOrigin(saved); return }
        }
        let r=screen.visibleFrame
        p.setFrameOrigin(NSPoint(x:r.maxX-176,y:r.minY-3))
    }
    func region(at screenPoint: CGPoint) -> String? {
        guard let p=panel else { return nil }
        let point=CGPoint(x:screenPoint.x-p.frame.minX,y:p.frame.maxY-screenPoint.y)
        if let face=regions["face"] {
            let centered=CGPoint(x:point.x-face.midX,y:point.y-face.midY)
            let distance=(centered.x*centered.x+centered.y*centered.y).squareRoot()
            if face.contains(point) && distance <= figure.size*0.57 { return "face" }
        }
        return nil
    }
    func updateRegions(_ r:[String:CGRect]) {
        let old=regions["face"]
        regions=r
        if old != r["face"] {restartAmbient()}
    }
    private func ambientLayer()->CALayer? {
        guard let host=panel?.contentView else {return nil}
        host.wantsLayer=true
        return host.layer
    }
    /// +1 when the host layer's local y axis points up on screen, -1 when flipped.
    private func ambientUpSign(_ layer:CALayer)->CGFloat {
        if let ambientUp {return ambientUp}
        guard let sup=layer.superlayer else {return 1}
        CATransaction.begin();CATransaction.setDisableActions(true)
        let saved=layer.transform
        layer.transform=CATransform3DIdentity
        let a=layer.convert(CGPoint.zero,to:sup), b=layer.convert(CGPoint(x:0,y:10),to:sup)
        layer.transform=saved
        CATransaction.commit()
        var dy=b.y-a.y
        if sup.contentsAreFlipped() {dy = -dy}
        let up:CGFloat = dy>=0 ? 1 : -1
        ambientUp=up
        return up
    }
    private func ambientGeometry()->(layer:CALayer,pivot:CGPoint,anchor:CGPoint,up:CGFloat,center:CGPoint)? {
        guard let host=panel?.contentView,let layer=ambientLayer(),let face=regions["face"] else {return nil}
        let up=ambientUpSign(layer)
        let h=host.bounds.height
        let pivot=CGPoint(x:face.midX,y:up>0 ? h-face.maxY : face.maxY)
        let center=CGPoint(x:face.midX,y:up>0 ? h-face.midY : face.midY)
        let anchor=CGPoint(x:layer.bounds.minX+layer.anchorPoint.x*layer.bounds.width,
                           y:layer.bounds.minY+layer.anchorPoint.y*layer.bounds.height)
        return (layer,pivot,anchor,up,center)
    }
    private var ambientAllowed:Bool {
        guard let p=panel else {return false}
        return figure.active && p.isVisible && !isTucked && edgeMotion==nil && !screenLocked &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && p.occlusionState.contains(.visible)
    }
    /// Breathing, floating and sway run as additive Core Animation loops: rendered by the
    /// window server on the GPU, so the idle figure costs no per-frame CPU.
    func restartAmbient() {
        stopAmbient()
        guard ambientAllowed,let g=ambientGeometry() else {return}
        let kf=ambientKeyframes(pivot:g.pivot,anchor:g.anchor,up:g.up)
        let specs:[(String,(CATransform3D,CATransform3D),Double)]=[
            ("ambient.breath",kf.breath,AmbientKeyframes.breathLeg),
            ("ambient.float",kf.float,AmbientKeyframes.floatLeg),
            ("ambient.sway",kf.sway,AmbientKeyframes.swayLeg)]
        let now=g.layer.convertTime(CACurrentMediaTime(),from:nil)
        for (key,pair,leg) in specs {
            let anim=CABasicAnimation(keyPath:"transform")
            anim.fromValue=NSValue(caTransform3D:pair.0)
            anim.toValue=NSValue(caTransform3D:pair.1)
            anim.duration=leg
            anim.autoreverses=true
            anim.repeatCount = .infinity
            anim.isAdditive=true
            anim.isRemovedOnCompletion=false
            anim.timingFunction=CAMediaTimingFunction(name:.easeInEaseOut)
            anim.beginTime=now
            anim.timeOffset=leg/2   // begin at the neutral midpoint, so (re)starting never jumps
            g.layer.add(anim,forKey:key)
        }
        ambientRunning=true
        if ProcessInfo.processInfo.environment["ALYA_AMBIENT_DEBUG"] != nil {
            FileHandle.standardError.write(Data("ambient on: up \(g.up) anchor \(g.anchor) pivot \(g.pivot) center \(g.center) bounds \(g.layer.bounds) flipped \(g.layer.isGeometryFlipped)\n".utf8))
        }
    }
    func stopAmbient() {
        if let layer=panel?.contentView?.layer {
            for k in ["ambient.breath","ambient.float","ambient.sway"] {layer.removeAnimation(forKey:k)}
        }
        ambientRunning=false
    }
    /// Where the ambient motion currently displaces the face (screen points, y up) and its tilt.
    private func ambientFaceOffset()->(dx:CGFloat,dy:CGFloat,angle:CGFloat) {
        guard ambientRunning,let g=ambientGeometry(),let pres=g.layer.presentation() else {return (0,0,0)}
        let v=CGPoint(x:g.center.x-g.anchor.x,y:g.center.y-g.anchor.y)
        let m=pres.transform
        let w=applyTransform(m,v)
        return (w.x-v.x,(w.y-v.y)*g.up,CGFloat(atan2(m.m12,m.m11))*g.up)
    }
    func windowDidChangeOcclusionState(_ notification:Notification) {
        guard notification.object as? NSWindow === panel else {return}
        restartAmbient()
    }
    @objc private func screenLockChanged(_ note:Notification) {
        screenLocked = note.name.rawValue == "com.apple.screenIsLocked" || note.name == NSWorkspace.screensDidSleepNotification
        restartAmbient()
    }
    @objc private func motionPreferenceChanged(_ note:Notification) { restartAmbient() }
    func updateTracking() {
        guard let p=panel,p.isVisible,!interacting else {return}
        let pointer=NSEvent.mouseLocation
        (bubble?.contentView as? CardHost)?.trackPointer(pointer)
        trackEdge(pointer)
        let onFace = edgeMotion == nil && !isTucked && region(at:pointer) == "face"
        if figure.hoveringFace != onFace { figure.hoveringFace = onFace }
        if petDetector.feed(point: onFace ? pointer : nil, now: ProcessInfo.processInfo.systemUptime) {
            figure.triggerPetReaction()
            if !isDNDCurrentlyActive() && !(UserDefaults.standard.bool(forKey:quietCallsKey) && isCallActive()) {
                playCardChime(.purr, volume: 0.22)
            }
        }
        let ignore = !onFace
        if p.ignoresMouseEvents != ignore {p.ignoresMouseEvents=ignore}
    }
    func applicationDidFinishLaunching(_ note: Notification) {
        UserDefaults.standard.register(defaults:[
            "figure-size":96.0,
            quietCardsKey:true,
            quietCallsKey:true,
            statusItemEnabledKey:true,
            globalHotKeysEnabledKey:true,
            edgePreference:true
        ])
        loadCardHistory()
        figure.suppressCards={ [weak self] in self?.shouldSuppressIncomingCards() ?? false }
        let lockCenter=DistributedNotificationCenter.default()
        lockCenter.addObserver(self,selector:#selector(screenLockChanged(_:)),name:.init("com.apple.screenIsLocked"),object:nil)
        lockCenter.addObserver(self,selector:#selector(screenLockChanged(_:)),name:.init("com.apple.screenIsUnlocked"),object:nil)
        let ws=NSWorkspace.shared.notificationCenter
        ws.addObserver(self,selector:#selector(screenLockChanged(_:)),name:NSWorkspace.screensDidSleepNotification,object:nil)
        ws.addObserver(self,selector:#selector(screenLockChanged(_:)),name:NSWorkspace.screensDidWakeNotification,object:nil)
        ws.addObserver(self,selector:#selector(motionPreferenceChanged(_:)),
                       name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(frontApplicationChanged(_:)),
             name:NSWorkspace.didActivateApplicationNotification,object:nil)
        let chosen=UserDefaults.standard.double(forKey:"figure-size")
        figure.size=Self.resolvedSize(chosen)
        let p=FloatingFigure(contentRect:NSRect(x:0,y:0,width:235,height:226),
                             styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.isOpaque=false; p.backgroundColor = .clear; p.hasShadow=false
        p.ignoresMouseEvents=true; p.hidesOnDeactivate=false; p.level = .floating
        p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        let host=DragHost(rootView:OverlayView(app:figure,regions:{[weak self] r in self?.updateRegions(r)}))
        host.left={ [weak self] e in self?.leftClick(e) }
        host.drag={ [weak self] in self?.dragFigure() }
        host.up={ [weak self] in self?.endDrag() }
        host.right={ [weak self] e in self?.rightClick(e) }
        p.contentView=host
        panel=p; p.delegate=self
        place()
        figure.active = !UserDefaults.standard.bool(forKey:"figure-hidden")
        if figure.active {p.orderFrontRegardless()}
        figure.setVisible={ [weak self] in self?.setVisibility($0) }
        figure.revealOnScreen={ [weak self] in self?.revealPet() }
        receiver=Task {await figure.poll()}
        workingToken=figure.$isWorking.sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.updateStatusItemAppearance() }
        }
        syncStatusItem()
        syncHotKeys()
        scheduleDNDTimer()
        cardToken=figure.$card.sink { [weak self] text in
            guard let self, !self.restoringLastCard else {return}
            self.manualCardVisible=false
            self.cardRenderRevision+=1
            let revision=self.cardRenderRevision
            Task { @MainActor [weak self] in
                guard let self, revision==self.cardRenderRevision else {return}
                self.renderCard(text,announce:true)
            }
        }
        blinkLoop=Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:UInt64.random(in:3_100_000_000...6_400_000_000))
                guard let self, !Task.isCancelled else { return }
                if self.panel?.isVisible==true && OriginalNeutralFace.picture==nil && !self.figure.wink {
                    self.figure.blink=true
                    try? await Task.sleep(nanoseconds:100_000_000)
                    self.figure.blink=false
                }
            }
        }
        swayLoop=Task { [weak self] in
            Task.detached(priority: .background) { ExpressionFrames.preload() }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:UInt64.random(in:20_000_000_000...36_000_000_000))
                guard let self,!Task.isCancelled else {return}
                guard self.panel?.isVisible==true, !self.interacting,
                      !self.figure.isWorking,
                      self.figure.stillExpression==nil,self.figure.card==nil,
                      !self.figure.wink,!self.figure.burst else {continue}
                if self.figure.signature==nil && !self.figure.originalMotionBusy &&
                   !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    let roll = Int.random(in: 0..<10)
                    if roll == 0 {
                        self.figure.playSignature(.doze)
                    } else if let idle=[Effect.doubleBlink,.tilt,.eyeSmile,.nod,.doubleBlink].randomElement() {
                        _ = self.figure.playOriginal(idle)
                    }
                }
            }
        }
        startMouseTracking()
        DispatchQueue.main.async { [weak self] in self?.restartAmbient() }
    }
    func startMouseTracking() {
        guard panel?.isVisible==true,mouseTimer==nil else {return}
        let timer=Timer(timeInterval:1.0/22.0,repeats:true){ [weak self] _ in
            MainActor.assumeIsolated { self?.updateTracking() }
        }
        timer.tolerance=0.015
        mouseTimer=timer;RunLoop.main.add(timer,forMode:.common)
    }
    func applicationDidChangeScreenParameters(_ note: Notification) {
        defer { DispatchQueue.main.async { [weak self] in self?.restartAmbient() } }
        undock(restore:false);place();renderCard(figure.card)
    }
    func windowDidMove(_ notification: Notification) {
        guard let p=panel, notification.object as? NSWindow === p else {return}
        if interacting && !placing {alignBubble()}
    }
    func avatarFrame()->CGRect? {
        guard let p=panel else {return nil}
        let v=regions["face"] ?? CGRect(x:p.frame.width-83-figure.size,y:p.frame.height-35-figure.size,width:figure.size,height:figure.size)
        return CGRect(x:p.frame.minX+v.minX,y:p.frame.maxY-v.maxY,width:v.width,height:v.height)
    }
    func activeScreen(_ frame:CGRect)->NSScreen? {
        let center=NSPoint(x:frame.midX,y:frame.midY)
        return NSScreen.screens.first(where:{$0.frame.contains(center)}) ?? panel?.screen ?? NSScreen.main
    }
    func renderCard(_ text:String?, announce:Bool=false) {
        let canShow=manualCardVisible || !shouldSuppressIncomingCards()
        if text != nil && canShow && isTucked { moveDock(tucked:false,animated:false) }
        guard canShow, let text, panel?.isVisible==true, let avatar=avatarFrame(), let screen=activeScreen(avatar) else {
            bubble?.orderOut(nil)
            return
        }
        let width=min(CGFloat(figure.cardStyle == .result ? 270 : 254),screen.visibleFrame.width-14)
        let downloads=FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first
        let target=figure.resultFile.flatMap { name in downloads.flatMap {containedDownload(name,in:$0)} }
        let host=CardHost(rootView:Bubble(text:text,width:width,style:figure.cardStyle,targetName:target?.lastPathComponent))
        host.dismiss={ [weak self] in self?.figure.card=nil;self?.bubble?.orderOut(nil) }
        host.copyText={
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text,forType:.string)
        }
        if figure.cardStyle == .result {
            let filename=figure.resultFile
            host.showResult={ [weak self] in
                guard let self else {return}
                if let filename,
                   let downloads=FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first,
                   let result=containedDownload(filename,in:downloads) {
                    NSWorkspace.shared.activateFileViewerSelecting([result])
                } else {self.openChat()}
                self.figure.card=nil; self.bubble?.orderOut(nil)
            }
        }
        host.layoutSubtreeIfNeeded()
        let size=CGSize(width:width,height:max(73,ceil(host.fittingSize.height)))
        let b=bubble ?? FloatingFigure(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        b.isOpaque=false;b.backgroundColor = .clear;b.hasShadow=true;b.hidesOnDeactivate=false
        b.level = .floating;b.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        (b.contentView as? CardHost)?.trackPointer(nil)
        b.contentView=host
        b.acceptsMouseMovedEvents=true
        if figure.cardStyle == .result {
            let layout=speechPlacement(avatar:avatar,bounds:screen.visibleFrame,size:size)
            host.rootView.motion.tail=layout.tail
            b.setFrame(layout.frame,display:true)
        } else {
            b.setFrame(bubbleFrame(avatar:avatar,bounds:screen.visibleFrame,size:size),display:true)
        }
        bubble=b
        let animate=figure.cardStyle == .result && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        b.alphaValue=animate ? 0.03 : 1
        b.orderFrontRegardless()
        if announce {
            recordCard(CardSnapshot(text:text,style:figure.cardStyle,filename:figure.resultFile))
            playCardChime(CardChime.selected())
        }
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration=0.20
                b.animator().alphaValue=1
            }
        }
    }
    func alignBubble() {
        guard let b=bubble,b.isVisible,let a=avatarFrame(),let screen=activeScreen(a) else {return}
        if let host=b.contentView as? CardHost,host.rootView.style == .result {
            let layout=speechPlacement(avatar:a,bounds:screen.visibleFrame,size:b.frame.size)
            if host.rootView.motion.tail != layout.tail {host.rootView.motion.tail=layout.tail}
            b.setFrameOrigin(layout.frame.origin)
        } else {
            b.setFrameOrigin(bubbleFrame(avatar:a,bounds:screen.visibleFrame,size:b.frame.size).origin)
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        revealPet();return false
    }
    func leftClick(_ event:NSEvent) {
        guard let p=panel, region(at:p.convertPoint(toScreen:event.locationInWindow))=="face" else {return}
        pendingSingleClick?.cancel()
        pendingSingleClick=nil
        interacting=true
        figureClickCount=event.clickCount
        figureDragged=false
        let nowPoint = NSEvent.mouseLocation
        dragOrigin=(nowPoint,p.frame.origin)
        lastDragSample=(nowPoint, ProcessInfo.processInfo.systemUptime)
    }
    func dragFigure() {
        guard let p=panel,let from=dragOrigin else {return}
        if !figureDragged {undock(restore:false); figure.dragging=true}
        figureDragged=true
        let to=NSEvent.mouseLocation
        let now=ProcessInfo.processInfo.systemUptime
        if let prev = lastDragSample {
            let dt = max(0.008, now - prev.time)
            let vx = (to.x - prev.point.x) / dt
            let targetTilt = max(-10.0, min(10.0, Double(vx) * 0.012))
            figure.dragTilt = figure.dragTilt * 0.6 + targetTilt * 0.4
        }
        // Mouse-dragged events stop when the pointer rests; settle the swing back to upright.
        dragTiltDecay?.cancel()
        dragTiltDecay = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard !Task.isCancelled, let self else { return }
            self.figure.dragTilt = 0
        }
        lastDragSample = (to, now)
        p.setFrameOrigin(NSPoint(x:from.window.x+to.x-from.pointer.x,y:from.window.y+to.y-from.pointer.y))
        alignBubble()
    }
    func endDrag() {
        guard let p=panel,dragOrigin != nil else {return}
        if figureDragged {dragFigure()}
        dragOrigin=nil
        lastDragSample=nil
        dragTiltDecay?.cancel()
        dragTiltDecay=nil
        figure.dragTilt=0
        figure.dragging=false
        let releasedOnFace = region(at:NSEvent.mouseLocation)=="face"
        let open = opensChat(clickCount:figureClickCount, dragged:figureDragged,
                             releasedOnFace:releasedOnFace, docked:edgeDock != nil)
        let singleTap = !figureDragged && figureClickCount == 1 && releasedOnFace
        let dragged=figureDragged
        figureClickCount=0
        figureDragged=false
        var docked = false
        if dragged,UserDefaults.standard.bool(forKey:edgePreference),
           let face=avatarFrame(),
           let display=NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)}) ?? activeScreen(face),
           let dock=makePetDock(face:face,origin:p.frame.origin,screen:display.visibleFrame,
                    neighbors:NSScreen.screens.filter{$0 !== display}.map(\.frame),
                    physicalScreen:display.frame,pointer:NSEvent.mouseLocation) {
            edgeDock=dock;edgeArmed=false;docked=true
            if figure.card != nil {moveDock(tucked:false,animated:true)}
            else {moveDock(tucked:true,animated:true)}
        }
        if dragged && !docked { figure.triggerLandingBounce() }
        UserDefaults.standard.set(NSStringFromPoint(edgeDock?.openOrigin ?? p.frame.origin),forKey:"figure-origin-v3")
        interacting=false
        updateTracking()
        if open {
            pendingSingleClick?.cancel()
            pendingSingleClick=nil
            openChat()
        } else if singleTap {
            pendingSingleClick?.cancel()
            let delay = UInt64(min(0.24, max(0.15, NSEvent.doubleClickInterval * 0.5)) * 1_000_000_000)
            pendingSingleClick = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled, let self, !self.interacting else { return }
                self.figure.triggerClickReaction()
            }
        }
    }
    private func revealPet() {
        undock(restore:true)
        if let p=panel,let face=avatarFrame(),let display=activeScreen(face) {
            let b=display.visibleFrame.insetBy(dx:8,dy:8)
            let x=min(max(face.minX,b.minX),b.maxX-face.width)
            let y=min(max(face.minY,b.minY),b.maxY-face.height)
            p.setFrameOrigin(CGPoint(x:p.frame.minX+x-face.minX,y:p.frame.minY+y-face.minY))
        }
        setVisibility(true)
    }
    private func styleEdgePeek(_ dock:PetDock,alpha:CGFloat) {
        let rect=dock.tabFrame
        let peek=edgePeekWindow ?? FloatingFigure(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        peek.isOpaque=false;peek.backgroundColor = .clear;peek.hasShadow=false;peek.hidesOnDeactivate=false
        peek.ignoresMouseEvents=false;peek.level = .floating
        peek.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        let view=PetPeekHost(rootView:PetPeekView(side:dock.side,width:rect.width,height:rect.height))
        view.reveal={ [weak self] in
            self?.moveDock(tucked:false,animated:true)
            self?.updateTracking()
            self?.openChat()
        }
        view.showContextMenu={ [weak self] event,host in self?.showPetMenu(event,at:host) }
        peek.contentView=view
        peek.setFrame(rect,display:true);peek.alphaValue=alpha;edgePeekWindow=peek;peek.orderFrontRegardless()
    }
    private func clearEdgeMotion() {
        edgeMotion=nil
        edgeMotionWindow?.orderOut(nil)
        (edgeMotionWindow?.contentView as? NativeEdgeCanvas)?.sprite.removeAllAnimations()
        edgeMotionViewport=nil;edgeMotionStart=nil
    }
    private func moveDock(tucked:Bool,animated:Bool) {
        guard let p=panel,let dock=edgeDock else {return}
        let interrupted=edgeMotionViewport.flatMap { viewport in
            (edgeMotionWindow?.contentView as? NativeEdgeCanvas)?.currentPose(viewport:viewport)
        }
        let live=isTucked ? (dx:CGFloat(0),dy:CGFloat(0),angle:CGFloat(0)) : ambientFaceOffset()
        let resting=isTucked ? dock.peekArt : (avatarFrame() ?? dock.openFace)
        // Start the edge slide from the pose the GPU ambient motion is showing right now.
        let pose=interrupted ?? edgeMotionStart ?? EdgeSpritePose(art:resting.offsetBy(dx:live.dx,dy:live.dy),
                                                                   angle:isTucked ? dock.side.peekAngle : live.angle)
        stopAmbient()
        let start=pose.art,end=tucked ? dock.peekArt : dock.openFace
        let angleEnd:CGFloat=tucked ? dock.side.peekAngle : 0
        clearEdgeMotion()
        isTucked=tucked
        let settle={ [weak self,weak p] in
            guard let self,let p else {return}
            p.setFrameOrigin(dock.openOrigin)
            if tucked {
                self.styleEdgePeek(dock,alpha:1)
                p.alphaValue=0
                p.ignoresMouseEvents=true
            } else {
                self.edgePeekWindow?.orderOut(nil)
                p.alphaValue=1
                DispatchQueue.main.async { [weak self] in self?.restartAmbient() }
            }
        }
        let viewport=dock.animationViewport(from:start)
        guard animated,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              !viewport.isEmpty,start != end,let image=OriginalNeutralFace.picture else {settle();return}
        let window=edgeMotionWindow ?? FloatingFigure(contentRect:viewport,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window.isOpaque=false;window.backgroundColor = .clear;window.hasShadow=false
        window.hidesOnDeactivate=false;window.ignoresMouseEvents=true;window.level = .floating
        window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        let canvas=(window.contentView as? NativeEdgeCanvas) ?? NativeEdgeCanvas(image:image)
        if window.contentView !== canvas {window.contentView=canvas}
        window.setFrame(viewport,display:true)
        edgeMotionWindow=window;edgeMotionViewport=viewport;edgeMotionStart=pose
        let duration:TimeInterval=tucked ? 0.17 : 0.15
        let generation=UUID()
        canvas.generation=generation
        let completion=EdgeSlideCompletion { [weak self,weak window,weak canvas] in
            guard let self,let canvas,canvas.generation==generation,self.edgeMotion != nil else {return}
            settle()
            window?.orderOut(nil)
            self.edgeMotion=nil;self.edgeMotionViewport=nil;self.edgeMotionStart=nil
            self.updateTracking()
        }
        edgeMotion=completion
        canvas.animate(from:start,to:end,viewport:viewport,duration:duration,tucked:tucked,angleFrom:pose.angle,angleTo:angleEnd,completion:completion)
        window.orderFrontRegardless()
        edgePeekWindow?.orderOut(nil);p.alphaValue=0;p.ignoresMouseEvents=true
    }
    private func undock(restore:Bool) {
        clearEdgeMotion()
        edgePeekWindow?.orderOut(nil)
        panel?.alphaValue=1
        if restore,let p=panel,let dock=edgeDock {p.setFrameOrigin(dock.openOrigin)}
        let wasTucked=isTucked
        edgeDock=nil;isTucked=false;edgeArmed=false
        if wasTucked {restartAmbient()}
    }
    private func trackEdge(_ pointer:CGPoint) {
        guard let dock=edgeDock else {return}
        let peek=dock.tabFrame.insetBy(dx:-3,dy:-3).intersection(dock.screen)
        if isTucked {
            guard edgeMotion==nil else {return}
            if !peek.contains(pointer) {edgeArmed=true}
            else if edgeArmed {moveDock(tucked:false,animated:true)}
            return
        }
        guard shouldTuckPet(dock:dock,peek:peek,pointer:pointer,hasCard:figure.card != nil) else {return}
        edgeArmed=true;moveDock(tucked:true,animated:true)
    }
    @objc func toggleEdgeDock() {
        let defaults=UserDefaults.standard
        let enabled = !defaults.bool(forKey:edgePreference)
        defaults.set(enabled,forKey:edgePreference)
        if !enabled {undock(restore:true);alignBubble()}
        updateTracking()
    }
    func openChat() {
        let workspace = NSWorkspace.shared
        guard let url = companionChatURL(),
              let appURL = workspace.urlForApplication(withBundleIdentifier:companionChatBundle),
              Bundle(url:appURL)?.bundleIdentifier == companionChatBundle else { return }
        workspace.open([url], withApplicationAt:appURL, configuration:NSWorkspace.OpenConfiguration())
    }
    func rightClick(_ event:NSEvent) {
        guard let p=panel,let view=p.contentView, region(at:p.convertPoint(toScreen:event.locationInWindow))=="face" else {return}
        showPetMenu(event,at:view)
    }
    private func showPetMenu(_ event:NSEvent,at view:NSView) {
        let menu=NSMenu()
        populatePetMenu(menu, fromMenuBar: false)
        interacting=true
        NSMenu.popUpContextMenu(menu,with:event,for:view)
        interacting=false
        updateTracking()
    }
    func syncStatusItem() {
        let enabled = UserDefaults.standard.object(forKey: statusItemEnabledKey) == nil
            ? true : UserDefaults.standard.bool(forKey: statusItemEnabledKey)
        if !enabled {
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
                statusMenu = nil
            }
            return
        }
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
            statusMenu = menu
        }
        updateStatusItemAppearance()
    }
    func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }
        let dnd = isDNDCurrentlyActive()
        let symbolName: String
        let tooltip: String
        if dnd {
            symbolName = "moon.zzz.fill"
            tooltip = "Аля · Не беспокоить"
        } else if figure.isWorking {
            symbolName = "ellipsis.circle"
            tooltip = figure.workingStatus.map { "Аля · \($0)" } ?? "Аля · В работе"
        } else if !figure.active {
            symbolName = "sparkles"
            tooltip = "Аля (спрятана)"
        } else {
            symbolName = "sparkles"
            tooltip = "Аля"
        }
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip) {
            img.isTemplate = true
            button.image = img
        }
        button.alphaValue = figure.active ? 1.0 : 0.45
        button.toolTip = tooltip
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        menu.removeAllItems()
        populatePetMenu(menu, fromMenuBar: true)
    }
    private func populatePetMenu(_ menu: NSMenu, fromMenuBar: Bool) {
        if fromMenuBar {
            let toggleVis = NSMenuItem(
                title: figure.active ? "Спрятать Алю" : "Показать Алю",
                action: #selector(toggleVisibilityFromBar),
                keyEquivalent: ""
            )
            toggleVis.target = self
            menu.addItem(toggleVis)
            let chat = NSMenuItem(title: "Открыть чат", action: #selector(openChatAction), keyEquivalent: "")
            chat.target = self
            menu.addItem(chat)
            menu.addItem(.separator())
        }
        if figure.isWorking {
            let stopWork = NSMenuItem(title: "Сбросить статус «В работе»", action: #selector(resetWorkingStatus), keyEquivalent: "")
            stopWork.target = self
            menu.addItem(stopWork)
            menu.addItem(.separator())
        }
        menu.addItem(lastCardMenuItem())
        menu.addItem(cardHistoryMenuItem())
        menu.addItem(animationsMenuItem())
        menu.addItem(.separator())
        menu.addItem(dndMenuItem())
        let sizeItem = NSMenuItem(title: "Размер", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu(title: "Размер")
        for (idx,s) in Self.sizes.enumerated() {
            let names=["Крошечная","Маленькая","Обычная","Крупная"]
            let item=NSMenuItem(title:names[idx],action:#selector(changeSize(_:)),keyEquivalent:"")
            item.target=self; item.tag=idx; item.state=s==figure.size ? .on : .off
            sizeMenu.addItem(item)
        }
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)
        menu.addItem(cardChimeMenuItem())
        let edge=NSMenuItem(title:"Прятки у края",action:#selector(toggleEdgeDock),keyEquivalent:"")
        edge.target=self;edge.state=UserDefaults.standard.bool(forKey:edgePreference) ? .on : .off
        menu.addItem(edge)
        let barIcon=NSMenuItem(title:"Иконка в строке меню",action:#selector(toggleStatusItem),keyEquivalent:"")
        barIcon.target=self
        barIcon.state=(UserDefaults.standard.object(forKey:statusItemEnabledKey) == nil ? true : UserDefaults.standard.bool(forKey:statusItemEnabledKey)) ? .on : .off
        menu.addItem(barIcon)
        let hkItem=NSMenuItem(title:"Хоткеи (⌃⌥A чат / ⌃⌥H скрыть)",action:#selector(toggleGlobalHotKeys),keyEquivalent:"")
        hkItem.target=self
        hkItem.state=(UserDefaults.standard.object(forKey:globalHotKeysEnabledKey) == nil ? true : UserDefaults.standard.bool(forKey:globalHotKeysEnabledKey)) ? .on : .off
        menu.addItem(hkItem)
        let autoStart = NSMenuItem(title:"Запускать при входе",action:#selector(toggleLoginItem),keyEquivalent:"")
        autoStart.target = self
        autoStart.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(autoStart)
        menu.addItem(.separator())
        if !fromMenuBar {
            let hide=NSMenuItem(title:"Спрятать",action:#selector(hideLocal),keyEquivalent:"");hide.target=self;menu.addItem(hide)
        }
        let close=NSMenuItem(title:"Выйти",action:#selector(quit),keyEquivalent:"");close.target=self;menu.addItem(close)
    }
    fileprivate func loadCardHistory(defaults:UserDefaults = .standard) {
        guard let data = defaults.data(forKey: cardHistoryKey),
              let items = try? JSONDecoder().decode([CardSnapshot].self, from: data) else { return }
        cardHistory = Array(items.prefix(maxCardHistoryCount))
    }
    fileprivate func recordCard(_ snapshot:CardSnapshot, persist:Bool = true, defaults:UserDefaults = .standard) {
        if let first = cardHistory.first,
           first.text == snapshot.text && first.style == snapshot.style && first.filename == snapshot.filename {
            cardHistory[0] = snapshot
        } else {
            cardHistory.insert(snapshot, at: 0)
            if cardHistory.count > maxCardHistoryCount {
                cardHistory = Array(cardHistory.prefix(maxCardHistoryCount))
            }
        }
        if persist, let data = try? JSONEncoder().encode(cardHistory) {
            defaults.set(data, forKey: cardHistoryKey)
        }
    }
    fileprivate func cardHistoryMenuItem()->NSMenuItem {
        let title = cardHistory.isEmpty ? "История карточек" : "История карточек (\(cardHistory.count))"
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: item.title)
        if cardHistory.isEmpty {
            let empty = NSMenuItem(title: "Пока пусто", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            for (idx, entry) in cardHistory.enumerated() {
                let firstLine = entry.text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? entry.text
                let clipped = firstLine.count > 36 ? String(firstLine.prefix(35)) + "…" : firstLine
                let row = NSMenuItem(title: "\(formatter.string(from: entry.at)) · \(clipped)", action: #selector(reopenHistoryCard(_:)), keyEquivalent: "")
                row.target = self
                row.tag = idx
                menu.addItem(row)
            }
            menu.addItem(.separator())
            let clear = NSMenuItem(title: "Очистить историю", action: #selector(clearCardHistory), keyEquivalent: "")
            clear.target = self
            menu.addItem(clear)
        }
        item.submenu = menu
        return item
    }
    fileprivate func dndMenuItem(defaults:UserDefaults = .standard, now:TimeInterval = Date().timeIntervalSince1970)->NSMenuItem {
        let until = defaults.double(forKey: dndUntilKey)
        let active = isDNDActive(until: until, now: now)
        let title: String
        if until < 0 {
            title = "Не беспокоить (вкл)"
        } else if active {
            let mins = max(1, Int(ceil((until - now) / 60)))
            title = "Не беспокоить (ещё \(mins) мин)"
        } else {
            title = "Не беспокоить"
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        let off = NSMenuItem(title: "Выключено", action: #selector(setDNDOff), keyEquivalent: "")
        off.target = self; off.state = !active ? .on : .off
        menu.addItem(off)
        let m30 = NSMenuItem(title: "На 30 минут", action: #selector(setDND30Minutes), keyEquivalent: "")
        m30.target = self; m30.state = (active && until > 0 && (until - now) <= 1860) ? .on : .off
        menu.addItem(m30)
        let h1 = NSMenuItem(title: "На 1 час", action: #selector(setDND1Hour), keyEquivalent: "")
        h1.target = self; h1.state = (active && until > 0 && (until - now) > 1860) ? .on : .off
        menu.addItem(h1)
        let forever = NSMenuItem(title: "До отмены", action: #selector(setDNDForever), keyEquivalent: "")
        forever.target = self; forever.state = until < 0 ? .on : .off
        menu.addItem(forever)
        menu.addItem(.separator())
        let quietCalls = NSMenuItem(title: "Тихо на созвонах", action: #selector(toggleQuietCalls), keyEquivalent: "")
        quietCalls.target = self
        quietCalls.state = (defaults.object(forKey: quietCallsKey) == nil ? true : defaults.bool(forKey: quietCallsKey)) ? .on : .off
        menu.addItem(quietCalls)
        let quietChat = NSMenuItem(title: "Тихо в ChatGPT", action: #selector(toggleQuietCards), keyEquivalent: "")
        quietChat.target = self
        quietChat.state = defaults.bool(forKey: quietCardsKey) ? .on : .off
        menu.addItem(quietChat)
        item.submenu = menu
        return item
    }
    fileprivate func lastCardMenuItem()->NSMenuItem {
        let item=NSMenuItem(title:"Последняя карточка",action:#selector(reopenLastCard),keyEquivalent:"")
        item.target=self
        item.isEnabled=lastPresentedCard != nil
        return item
    }
    @objc func validateMenuItem(_ item:NSMenuItem)->Bool {
        if item.action == #selector(reopenLastCard) {return lastPresentedCard != nil}
        return true
    }
    fileprivate func presentSnapshot(_ card:CardSnapshot) {
        if !figure.active { setVisibility(true) }
        cardRenderRevision+=1
        restoringLastCard=true
        manualCardVisible=true
        figure.restoreCard(text:card.text,style:card.style,filename:card.filename)
        restoringLastCard=false
        renderCard(card.text)
    }
    @objc fileprivate func reopenLastCard() {
        guard let card=lastPresentedCard else {return}
        presentSnapshot(card)
    }
    @objc private func reopenHistoryCard(_ sender:NSMenuItem) {
        guard cardHistory.indices.contains(sender.tag) else { return }
        presentSnapshot(cardHistory[sender.tag])
    }
    @objc private func clearCardHistory() {
        cardHistory.removeAll()
        UserDefaults.standard.removeObject(forKey: cardHistoryKey)
    }
    fileprivate func animationsMenuItem()->NSMenuItem {
        let item = NSMenuItem(title: "Анимации", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Анимации")
        let presets: [(String, Effect)] = [
            ("Подмигнуть", .wink),
            ("Помахать", .wave),
            ("Подпрыгнуть", .hop),
            ("Пируэт", .pirouette),
            ("Сальто", .backflip),
            ("Конфетти", .confetti)
        ]
        for (title, effect) in presets {
            let entry = NSMenuItem(title: title, action: #selector(playAnimationFromMenu(_:)), keyEquivalent: "")
            entry.representedObject = effect.rawValue
            entry.target = self
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        for motion in SignatureMotion.allCases {
            let entry = NSMenuItem(title: motion.title, action: #selector(playAnimationFromMenu(_:)), keyEquivalent: "")
            entry.representedObject = motion.rawValue
            entry.target = self
            menu.addItem(entry)
        }
        item.submenu = menu
        return item
    }
    @objc private func playAnimationFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let effect = Effect(rawValue: raw) else { return }
        if !figure.active { revealPet() }
        figure.act(Command(id: UUID(), kind: effect, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
    }
    @objc private func toggleVisibilityFromBar() {
        if figure.active { setVisibility(false) }
        else { revealPet() }
    }
    @objc private func openChatAction() { openChat() }
    @objc private func resetWorkingStatus() { figure.stopWorking() }
    @objc private func toggleStatusItem() {
        let current = UserDefaults.standard.object(forKey: statusItemEnabledKey) == nil
            ? true : UserDefaults.standard.bool(forKey: statusItemEnabledKey)
        UserDefaults.standard.set(!current, forKey: statusItemEnabledKey)
        syncStatusItem()
    }
    func syncHotKeys() {
        let enabled = UserDefaults.standard.object(forKey: globalHotKeysEnabledKey) == nil
            ? true : UserDefaults.standard.bool(forKey: globalHotKeysEnabledKey)
        if !enabled {
            hotKeys?.unregister()
            hotKeys = nil
            return
        }
        if hotKeys == nil {
            hotKeys = GlobalHotKeyManager { [weak self] action in
                guard let self else { return }
                switch action {
                case .openChat:
                    self.openChat()
                case .toggleVisibility:
                    self.toggleVisibilityFromBar()
                }
            }
        }
        if hotKeys?.isRegistered != true {
            hotKeys?.register()
        }
    }
    @objc private func toggleGlobalHotKeys() {
        let current = UserDefaults.standard.object(forKey: globalHotKeysEnabledKey) == nil
            ? true : UserDefaults.standard.bool(forKey: globalHotKeysEnabledKey)
        UserDefaults.standard.set(!current, forKey: globalHotKeysEnabledKey)
        syncHotKeys()
    }
    func applicationWillTerminate(_ notification: Notification) {
        hotKeys?.unregister()
        hotKeys = nil
    }
    @objc private func setDNDOff() { applyDND(until: 0) }
    @objc private func setDND30Minutes() { applyDND(until: Date().timeIntervalSince1970 + 1800) }
    @objc private func setDND1Hour() { applyDND(until: Date().timeIntervalSince1970 + 3600) }
    @objc private func setDNDForever() { applyDND(until: -1) }
    private func applyDND(until:Double) {
        UserDefaults.standard.set(until, forKey: dndUntilKey)
        if isDNDActive(until: until) {
            figure.card = nil
            bubble?.orderOut(nil)
        }
        scheduleDNDTimer()
        updateStatusItemAppearance()
    }
    private func scheduleDNDTimer() {
        dndTimer?.invalidate()
        dndTimer = nil
        let until = UserDefaults.standard.double(forKey: dndUntilKey)
        let remaining = until - Date().timeIntervalSince1970
        guard until > 0, remaining > 0 else {
            if until > 0 { UserDefaults.standard.set(0.0, forKey: dndUntilKey) }
            updateStatusItemAppearance()
            return
        }
        let timer = Timer(timeInterval: remaining + 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                UserDefaults.standard.set(0.0, forKey: dndUntilKey)
                self?.updateStatusItemAppearance()
            }
        }
        dndTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    @objc private func toggleQuietCalls() {
        let defaults = UserDefaults.standard
        let current = defaults.object(forKey: quietCallsKey) == nil ? true : defaults.bool(forKey: quietCallsKey)
        defaults.set(!current, forKey: quietCallsKey)
        if shouldSuppressIncomingCards() { figure.card = nil; bubble?.orderOut(nil) }
    }
    fileprivate func cardChimeMenuItem(defaults:UserDefaults = .standard)->NSMenuItem {
        let item=NSMenuItem(title:"Звук карточки",action:nil,keyEquivalent:"")
        let menu=NSMenu(title:item.title)
        let picked=CardChime.selected(in:defaults)
        for choice in CardChime.allCases {
            let entry=NSMenuItem(title:choice.title,action:#selector(selectCardChime(_:)),keyEquivalent:"")
            entry.representedObject=choice.rawValue
            entry.target=self
            entry.state=(choice==picked ? .on : .off)
            menu.addItem(entry)
            if choice == .silent {menu.addItem(.separator())}
        }
        item.submenu=menu
        return item
    }
    @objc private func selectCardChime(_ sender:NSMenuItem) {
        guard let raw=sender.representedObject as? String, let choice=CardChime(rawValue:raw) else {return}
        UserDefaults.standard.set(choice.rawValue,forKey:CardChime.key)
        playCardChime(choice)
    }
    private func playCardChime(_ choice:CardChime, volume:Float = 0.45) {
        chimePlayer?.stop()
        chimePlayer=nil
        guard let url=choice.url, let sound=NSSound(contentsOf:url,byReference:true) else {return}
        sound.volume=volume
        chimePlayer=sound
        sound.play()
    }
    @objc func changeSize(_ sender:NSMenuItem) {
        guard Self.sizes.indices.contains(sender.tag) else {return}
        undock(restore:true)
        figure.size=Self.sizes[sender.tag];UserDefaults.standard.set(figure.size,forKey:"figure-size");alignBubble()
    }
    func setVisibility(_ visible:Bool) {
        figure.active=visible
        if visible {
            panel?.orderFrontRegardless();startMouseTracking();updateTracking()
            DispatchQueue.main.async { [weak self] in self?.restartAmbient() }
        }
        else {
            stopAmbient()
            figure.stopWorking()
            figure.card=nil;figure.cancelOriginal();figure.signature=nil;figure.stillExpression=nil
            bubble?.orderOut(nil);undock(restore:true);panel?.orderOut(nil)
            mouseTimer?.invalidate();mouseTimer=nil
        }
        UserDefaults.standard.set(!visible,forKey:"figure-hidden")
        updateStatusItemAppearance()
    }
    private func isDNDCurrentlyActive()->Bool {
        isDNDActive(until: UserDefaults.standard.double(forKey: dndUntilKey))
    }
    private func isCallActive()->Bool {
        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           callBundleIdentifiers.contains(front) { return true }
        return isMicrophoneInUse()
    }
    private func shouldSuppressIncomingCards()->Bool {
        let defaults = UserDefaults.standard
        let quietCalls = defaults.object(forKey: quietCallsKey) == nil ? true : defaults.bool(forKey: quietCallsKey)
        return shouldSuppressCards(
            quietChatGPT: defaults.bool(forKey: quietCardsKey),
            quietCalls: quietCalls,
            dndUntil: defaults.double(forKey: dndUntilKey),
            frontBundle: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            callActive: quietCalls ? isCallActive() : false
        )
    }
    private func chatGPTHasFocus()->Bool {
        suppressPetCards(UserDefaults.standard.bool(forKey:quietCardsKey),
                        frontBundle:NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }
    @objc func frontApplicationChanged(_ note:Notification) {
        if shouldSuppressIncomingCards() {figure.card=nil;bubble?.orderOut(nil)}
    }
    @objc func toggleQuietCards() {
        let defaults=UserDefaults.standard
        defaults.set(!defaults.bool(forKey:quietCardsKey),forKey:quietCardsKey)
        if shouldSuppressIncomingCards() {figure.card=nil;bubble?.orderOut(nil)}
    }
    @objc func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister(); return }
            if service.status != .requiresApproval { try service.register() }
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
                return
            }
            let alert = NSAlert()
            alert.messageText = "Не удалось изменить автозапуск"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
    @objc func hideLocal() {setVisibility(false)}
    @objc func quit() {NSApplication.shared.terminate(nil)}
}
@main struct AlyaApp {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--login-item-status") {
            switch SMAppService.mainApp.status {
            case .enabled: print("enabled")
            case .notRegistered: print("not_registered")
            case .requiresApproval: print("requires_approval")
            case .notFound: print("not_found")
            @unknown default: print("unknown")
            }
            return
        }
        if CommandLine.arguments.contains("--self-test") {
            let testDomain="guru.shd.alya.companion.self-test."+UUID().uuidString
            let defaults=UserDefaults(suiteName:testDomain)!
            defer {defaults.removePersistentDomain(forName:testDomain)}
            let delegate=CompanionDelegate()
            let emptyRecent=delegate.lastCardMenuItem()
            precondition(emptyRecent.title=="Последняя карточка" && !delegate.validateMenuItem(emptyRecent))
            delegate.reopenLastCard()
            precondition(delegate.figure.card==nil)
            delegate.lastPresentedCard = .init(text:"Файл готов",style:.result,filename:"Fixture.png")
            let readyRecent=delegate.lastCardMenuItem()
            precondition(delegate.validateMenuItem(readyRecent) && readyRecent.target === delegate)
            precondition(NSApplication.shared.sendAction(readyRecent.action!,to:readyRecent.target,from:readyRecent))
            precondition(delegate.figure.card=="Файл готов" && delegate.figure.cardStyle == .result)
            precondition(delegate.figure.resultFile=="Fixture.png")
            delegate.figure.card=nil
            delegate.reopenLastCard()
            precondition(delegate.figure.card=="Файл готов" && delegate.figure.resultFile=="Fixture.png")
            precondition(CardChime.selected(in:defaults) == .silent)
            for choice in CardChime.allCases {
                defaults.set(choice.rawValue,forKey:CardChime.key)
                let item=delegate.cardChimeMenuItem(defaults:defaults)
                precondition(item.title=="Звук карточки")
                let entries=item.submenu!.items.filter {!$0.isSeparatorItem}
                precondition(entries.map(\.title)==CardChime.allCases.map(\.title))
                precondition(entries.filter {$0.state == .on}.map(\.title)==[choice.title])
                precondition(entries.allSatisfy {$0.target === delegate && $0.action != nil})
                if choice != .silent {
                    let sound=NSSound(contentsOf:choice.url!,byReference:true)
                    precondition(sound != nil && sound!.duration>0)
                }
            }
            defaults.set("invalid",forKey:CardChime.key)
            precondition(CardChime.selected(in:defaults) == .silent)
            let now = Date().timeIntervalSince1970
            let uuid = UUID()
            precondition(Command(id: uuid, kind: .wink, text: nil, expiresAt: now + 10).valid)
            precondition(Command(id: uuid, kind: .confetti, text: nil, expiresAt: now + 10).valid)
            precondition(Command(id: uuid, kind: .card, text: "Проверка", expiresAt: now + 10).valid)
            precondition(!Command(id: uuid, kind: .card, text: String(repeating: "x", count: 241), expiresAt: now + 10).valid)
            precondition(!Command(id: uuid, kind: .wink, text: "illegal", expiresAt: now + 10).valid)
            precondition(!Command(id: uuid, kind: .confetti, text: nil, expiresAt: now - 1).valid)
            precondition(!Command(id: uuid, kind: .confetti, text: nil, expiresAt: now + 121).valid)
            let unknown = "{\"id\":\"" + uuid.uuidString + "\",\"kind\":\"shell\",\"expiresAt\":0}"
            precondition((try? JSONDecoder().decode(Command.self, from: Data(unknown.utf8))) == nil)
            let display=CGRect(x:-900,y:20,width:900,height:700)
            for point in [CGPoint(x:-899,y:715),CGPoint(x:-2,y:715),CGPoint(x:-899,y:22),CGPoint(x:-1,y:22)] {
                let rect=bubbleFrame(avatar:CGRect(origin:point,size:CGSize(width:60,height:60)),bounds:display,size:CGSize(width:254,height:143))
                precondition(display.contains(rect))
            }
            precondition(InboxStamp(inode:1,second:2,nanosecond:3) != InboxStamp(inode:1,second:2,nanosecond:4))
            precondition(Command(id:uuid,kind:.card,text:"Текст",expiresAt:now+8,style:.important).valid)
            precondition(!Command(id:uuid,kind:.wink,text:nil,expiresAt:now+8,style:.important).valid)
            precondition(Command(id:uuid,kind:.painting,text:nil,expiresAt:now+8).valid)
            var inspected=0
            var slowestPrepare=0.0
            var slowestLookup=0.0
            for k in ["wink","inspect","typing","painting","thinking","wave","nod","hop","bow","double_blink","tilt","eye_smile","pirouette","backflip"] {
                let beforeLoad=ProcessInfo.processInfo.systemUptime
                guard let frames=MotionFrames.load(k),frames.retina else {fatalError("missing Retina frames "+k)}
                slowestPrepare=max(slowestPrepare,ProcessInfo.processInfo.systemUptime-beforeLoad)
                let clip=MotionClip(frameset:frames)
                for (i, expected) in frames.images.enumerated() {
                    let beforeFrame=ProcessInfo.processInfo.systemUptime
                    let got=clip.image(elapsed:(Double(i)+0.5)/Double(clip.fps))
                    slowestLookup=max(slowestLookup,ProcessInfo.processInfo.systemUptime-beforeFrame)
                    precondition(got===expected && got.width==468 && got.height==396)
                    inspected+=1
                }
                precondition(clip.image(elapsed:-1)===frames.images.first!)
                precondition(clip.image(elapsed:clip.duration+1)===frames.images.last!)
            }
            precondition(inspected==744)
            print("Motion check: \(inspected) Retina frames; slowest off-thread preparation \(Int(slowestPrepare*1000)) ms; slowest playback frame lookup \(Int(slowestLookup*1_000_000)) us")
            precondition(OriginalNeutralFace.picture?.width==468)
            if let a=CommandLine.arguments.firstIndex(of:"--retina-preview"), a+1<CommandLine.arguments.count {
                let scale=NSScreen.main?.backingScaleFactor ?? 2
                let preview=ImageRenderer(content:OriginalNeutralFace(size:126).frame(width:196,height:196))
                preview.scale=scale
                guard let image=preview.cgImage,let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else {fatalError("Retina preview missing")}
                try! png.write(to:URL(fileURLWithPath:CommandLine.arguments[a+1]))
                print("Maximum mode 126 pt; backing scale \(scale); preview \(image.width)x\(image.height)")
            }
            for motion in SignatureMotion.allCases {
                precondition(Effect(rawValue:motion.rawValue) != nil)
                let a=SignatureFrame(motion,elapsed:0), b=SignatureFrame(motion,elapsed:motion.duration/2), c=SignatureFrame(motion,elapsed:motion.duration)
                precondition(a.amount==0 && b.amount>0 && c.amount==0)
                precondition(b.angle.isFinite && b.rise.isFinite && b.scale>0)
                precondition(SignatureFrame(motion,elapsed:motion.duration+1).amount==0)
                let view=SignatureFace(run:SignatureRun(motion:motion),size:85,elapsedOverride:motion.duration * (motion == .skillet ? 0.43 : 0.55)).frame(width:210,height:170)
                let rendered=ImageRenderer(content:view)
                rendered.scale=2
                guard let image=rendered.cgImage else { fatalError("preview failed") }
                if let i=CommandLine.arguments.firstIndex(of:"--preview-directory"),i+1<CommandLine.arguments.count {
                    let dest=URL(fileURLWithPath:CommandLine.arguments[i+1]).appendingPathComponent(motion.rawValue+".png")
                    try! NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!.write(to:dest)
                }
            }
            let defaultLink = companionChatURL(defaults: defaults).flatMap { URLComponents(url:$0, resolvingAgainstBaseURL:false) }
            precondition(defaultLink?.scheme=="https" && defaultLink?.host=="chatgpt.com")
            defaults.set("https://chatgpt.com/dots?id=sample-test-id", forKey: companionChatURLKey)
            let customLink = companionChatURL(defaults: defaults).flatMap { URLComponents(url:$0, resolvingAgainstBaseURL:false) }
            precondition(customLink?.scheme=="https" && customLink?.host=="chatgpt.com" && customLink?.path=="/dots" &&
                         customLink?.queryItems?.first?.name=="id" && customLink?.queryItems?.first?.value=="sample-test-id")
            defaults.set("javascript:alert(1)", forKey: companionChatURLKey)
            precondition(companionChatURL(defaults: defaults)?.absoluteString == defaultCompanionChatURL)
            precondition(opensChat(clickCount:2,dragged:false,releasedOnFace:true))
            precondition(!opensChat(clickCount:1,dragged:false,releasedOnFace:true))
            precondition(opensChat(clickCount:1,dragged:false,releasedOnFace:true,docked:true))
            precondition(!opensChat(clickCount:1,dragged:true,releasedOnFace:true,docked:true))
            precondition(!opensChat(clickCount:2,dragged:true,releasedOnFace:true))
            precondition(!opensChat(clickCount:2,dragged:false,releasedOnFace:false))
            precondition(validDownloadName("Аля — 66 фото на правку.zip"))
            precondition(!validDownloadName("../archive.zip") && !validDownloadName("/tmp/a") &&
                         !validDownloadName("..") && !validDownloadName("x\\y"))
            precondition(Command(id:uuid,kind:.card,text:"Готово",expiresAt:now+10,style:.result,filename:"test.zip").valid)
            precondition(!Command(id:uuid,kind:.card,text:"Готово",expiresAt:now+10,style:.note,filename:"test.zip").valid)
            precondition(!Command(id:uuid,kind:.card,text:"Готово",expiresAt:now+10,style:.result,filename:"../../test.zip").valid)
            precondition(Command(id:uuid,kind:.card,text:"Готово",expiresAt:now+10,style:.result).valid)
            _ = NSApplication.shared
            let samples=["Собрала 66 фото в архив.\nЗамечания внутри.","Сверка закончена. Итог уже в чате."]
            for sample in samples {
                let opensFinder=sample==samples.first
                let name=opensFinder ? "Аля — 66 фото на правку.zip" : nil
                let bubble=Bubble(text:sample,width:270,style:.result,targetName:name)
                precondition(bubble.actionTitle == (opensFinder ? "Показать в Finder" : "Открыть чат"))
                let host=CardHost(rootView:bubble)
                host.frame=NSRect(x:0,y:0,width:270,height:154)
                let footer=resultFooterRect(host.bounds,flipped:host.isFlipped,tail:bubble.motion.tail)
                let center=NSPoint(x:footer.midX,y:footer.midY)
                precondition(host.bounds.contains(footer) && footer.height==resultButtonHeight)
                precondition(!host.targetsResult(center))
                host.showResult={}
                precondition(host.targetsResult(center))
                let outer=resultCardBounds(host.bounds,flipped:host.isFlipped,tail:bubble.motion.tail)
                let x=outer.maxX-resultInset-11
                let y=host.isFlipped ? outer.minY+resultInset+11 : outer.maxY-resultInset-11
                precondition(host.targetsClose(NSPoint(x:x,y:y)))
                precondition(!host.targetsClose(center))
                precondition(host.targetsResult(NSPoint(x:footer.minX+1,y:footer.midY)))
                precondition(!host.targetsResult(NSPoint(x:host.bounds.maxX-20,y:footer.midY)))
                precondition(!host.targetsResult(NSPoint(x:footer.midX,y:footer.maxY+1)))
                let fileLineY=host.isFlipped ? footer.minY-9 : footer.maxY+9
                precondition(!host.targetsResult(NSPoint(x:footer.midX,y:fileLineY)))
                precondition(!host.targetsResult(NSPoint(x:2,y:2)))
                precondition(bubble.messageLines.primary==(opensFinder ? "Собрала 66 фото в архив." : sample))
                precondition(bubble.messageLines.secondary==(opensFinder ? "Замечания внутри." : nil))
                let testMonitor=CGRect(x:-500,y:0,width:1000,height:750)
                for y in [20.0,660.0] {
                    for x in [-465.0,0.0,440.0] {
                        let face=CGRect(x:x,y:y,width:42,height:42)
                        let layout=speechPlacement(avatar:face,bounds:testMonitor,size:host.bounds.size)
                        precondition(testMonitor.contains(layout.frame) && layout.tail.pointsDown==(y<200))
                        precondition((24...246).contains(layout.tail.x))
                        precondition(abs(layout.frame.minX+layout.tail.x-face.midX)<=24)
                        let body=resultCardBounds(host.bounds,flipped:host.isFlipped,tail:layout.tail)
                        precondition(body.contains(resultFooterRect(host.bounds,flipped:host.isFlipped,tail:layout.tail)))
                    }
                }
                if let pathname=ProcessInfo.processInfo.environment["ALYA_RESULT_TEST_PNG"] {
                    let renderer=ImageRenderer(content:bubble)
                    renderer.scale=2
                    guard let cg=renderer.cgImage else {fatalError("card preview failed")}
                    let data=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])!
                    try! data.write(to:URL(fileURLWithPath:opensFinder ? pathname : pathname+"-chat.png"))
                }
            }
            precondition(suppressPetCards(true,frontBundle:companionChatBundle))
            precondition(!suppressPetCards(false,frontBundle:companionChatBundle))
            precondition(!suppressPetCards(true,frontBundle:"com.apple.finder"))
            precondition(!suppressPetCards(true,frontBundle:nil))
            let model=Companion()
            var woke=false
            model.setVisible={_ in woke=true}
            model.suppressCards={true}
            model.act(Command(id:uuid,kind:.card,text:"Тихий тест",expiresAt:now+10,style:.result))
            precondition(model.cardSuppressed && model.card==nil && !woke)
            model.suppressCards={false}
            model.act(Command(id:uuid,kind:.card,text:"Видимый тест",expiresAt:now+10,style:.result))
            precondition(!model.cardSuppressed && model.card=="Видимый тест" && woke)
            let monitor=CGRect(x:-1200,y:20,width:1200,height:800)
            let leftFace=CGRect(x:-1197,y:130,width:99,height:99)
            let rightFace=CGRect(x:-103,y:130,width:99,height:99)
            let left=makePetDock(face:leftFace,origin:.zero,screen:monitor,neighbors:[])
            let right=makePetDock(face:rightFace,origin:.zero,screen:monitor,neighbors:[])
            precondition(left?.side == .left && right?.side == .right)
            precondition(left!.visiblePeek.width>=22 && left!.visiblePeek.width<=32 && monitor.contains(left!.visiblePeek))
            precondition(right!.visiblePeek.width>=22 && right!.visiblePeek.width<=32 && monitor.contains(right!.visiblePeek))
            precondition(makePetDock(face:rightFace,origin:.zero,screen:monitor,neighbors:[CGRect(x:0,y:10,width:1000,height:850)])==nil)
            precondition(makePetDock(face:leftFace.offsetBy(dx:160,dy:0),origin:.zero,screen:monitor,neighbors:[])==nil)
            precondition(left!.openOrigin.x>left!.tuckedOrigin.x && right!.openOrigin.x<right!.tuckedOrigin.x)
            var rescues=0
            model.revealOnScreen={rescues+=1}
            model.act(Command(id:uuid,kind:.show,text:nil,expiresAt:now+10))
            precondition(rescues==1)
            let actual=CGRect(x:0,y:0,width:1512,height:982)
            let usable=CGRect(x:0,y:0,width:1467,height:949)
            let atDock=makePetDock(face:CGRect(x:1442,y:51,width:60,height:60),origin:CGPoint(x:1348,y:16),
                                   screen:usable,neighbors:[],physicalScreen:actual,pointer:CGPoint(x:1508,y:80))
            precondition(atDock?.side == .right && usable.contains(atDock!.visiblePeek))
            precondition(makePetDock(face:CGRect(x:1442,y:51,width:60,height:60),origin:.zero,screen:usable,
                                     neighbors:[CGRect(x:1512,y:0,width:1100,height:982)],physicalScreen:actual,
                                     pointer:CGPoint(x:1508,y:80))==nil)
            let high=CGRect(x:650,y:930,width:60,height:60)
            let low=CGRect(x:650,y:-18,width:60,height:60)
            let top=makePetDock(face:high,origin:.zero,screen:usable,neighbors:[],
                                physicalScreen:actual,pointer:CGPoint(x:675,y:978))
            let bottom=makePetDock(face:low,origin:.zero,screen:usable,neighbors:[],
                                   physicalScreen:actual,pointer:CGPoint(x:675,y:3))
            precondition(top?.side == .top && bottom?.side == .bottom)
            precondition(top!.tuckedOrigin.y>top!.openOrigin.y && bottom!.tuckedOrigin.y<bottom!.openOrigin.y)
            precondition(PetEdge.allCases.count==4 && [left!,right!,top!,bottom!].allSatisfy{$0.screen.contains($0.tabFrame)})
            precondition(makePetDock(face:high,origin:.zero,screen:usable,
                         neighbors:[CGRect(x:300,y:982,width:1000,height:720)],
                         physicalScreen:actual,pointer:CGPoint(x:675,y:978))==nil)
            if let pathname=ProcessInfo.processInfo.environment["ALYA_PEEK_TEST_PNG"] {
                let sample=HStack(spacing:18) {
                    ForEach(PetEdge.allCases.indices,id:\.self) { i in
                        let side=PetEdge.allCases[i]
                        PetPeekView(side:side,width:side.vertical ? 22 : 36,height:side.vertical ? 36 : 22)
                    }
                }.padding(15).background(Color(red:0.10,green:0.09,blue:0.13))
                let renderer=ImageRenderer(content:sample);renderer.scale=2
                guard let cg=renderer.cgImage else {fatalError("tab preview")}
                try! NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:pathname))
            }
            let reserved=CGRect(x:0,y:54,width:1512,height:895)
            for (edge,pointer,face) in [
                (PetEdge.top,CGPoint(x:670,y:946),CGRect(x:638,y:860,width:60,height:60)),
                (.bottom,CGPoint(x:670,y:57),CGRect(x:638,y:83,width:60,height:60))
            ] {
                let dock=makePetDock(face:face,origin:.zero,screen:reserved,neighbors:[],physicalScreen:actual,pointer:pointer)
                precondition(dock?.side == edge && reserved.contains(dock!.tabFrame))
                precondition(dock!.tabFrame.width == 36 && dock!.tabFrame.height == 22)
            }
            func opaquePixels<V:View>(_ view:V)->Int {
                let renderer=ImageRenderer(content:view)
                guard let cg=renderer.cgImage,let png=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]),
                      let bitmap=NSBitmapImageRep(data:png) else {fatalError("missing miniature")}
                return (0..<bitmap.pixelsHigh).reduce(0) { total,y in
                    total+(0..<bitmap.pixelsWide).filter{(bitmap.colorAt(x:$0,y:y)?.alphaComponent ?? 0)>0.45}.count
                }
            }
            precondition(CompanionDelegate.sizes == [36,66,96,126])
            for (saved,expected) in [(60.0,36.0),(44,36),(36,36),(78,66),(66,66),(103,96),(96,96),(126,126),(15,96)] {
                precondition(CompanionDelegate.resolvedSize(saved)==expected)
            }
            let tinyInk=opaquePixels(OriginalNeutralFace(size:36).frame(width:60,height:60))
            let oldTinyInk=opaquePixels(OriginalNeutralFace(size:60).frame(width:90,height:90))
            precondition(150<tinyInk && tinyInk<oldTinyInk/2)
            for (side,site) in [
                (PetEdge.left,CGPoint(x:0,y:450)),(.right,CGPoint(x:1467,y:450)),
                (.bottom,CGPoint(x:720,y:0)),(.top,CGPoint(x:720,y:949))
            ] {
                let position=CGRect(x:site.x-18,y:site.y-18,width:36,height:36)
                let test=makePetDock(face:position,origin:.zero,screen:usable,neighbors:[],physicalScreen:actual,pointer:site)
                precondition(test?.side==side && test?.openFace.width==36 && usable.contains(test!.tabFrame))
                let card=speechPlacement(avatar:test!.openFace,bounds:usable,size:CGSize(width:270,height:142))
                precondition(usable.contains(card.frame))
            }
            let whole=opaquePixels(OriginalNeutralFace(size:28).frame(width:36,height:36).clipped())
            precondition(whole>100)
            let lowerHalf=opaquePixels(PetPeekView(side:.bottom,width:36,height:22))
            for side in PetEdge.allCases {
                let half=opaquePixels(PetPeekView(side:side,width:side.vertical ? 22 : 36,height:side.vertical ? 36 : 22))
                precondition(half*100/whole >= 28 && half*100/whole <= 72)
                precondition(abs(half-lowerHalf)*100/lowerHalf < 8)
                let d=petPeekOffset(side,CGSize(width:side.vertical ? 22:36,height:side.vertical ? 36:22))
                precondition(abs(d.x-7*sin(side.peekAngle))<0.0001 && abs(d.y+7*cos(side.peekAngle))<0.0001)
            }
            precondition(left!.tabFrame.midY == left!.openFace.midY+8)
            precondition(right!.tabFrame.midY == right!.openFace.midY+8)
            precondition(bottom!.tabFrame.minY == bottom!.screen.minY)
            precondition(top!.tabFrame.maxY == top!.screen.maxY-1)
            let bottomRender=ImageRenderer(content:PetPeekView(side:.bottom,width:36,height:22))
            guard let bottomCG=bottomRender.cgImage,
                  let bottomPNG=NSBitmapImageRep(cgImage:bottomCG).representation(using:.png,properties:[:]),
                  let bottomBitmap=NSBitmapImageRep(data:bottomPNG) else {fatalError("bottom preview missing")}
            precondition(bottomBitmap.colorAt(x:18,y:21)!.alphaComponent>0.85)
            precondition(bottomBitmap.colorAt(x:0,y:21)!.alphaComponent==0)
            for dock in [left!,right!,top!,bottom!] {
                let start=dock.openFace,end=dock.peekArt,viewport=dock.animationViewport(from:start)
                precondition(dock.screen.contains(viewport) && viewport.contains(dock.tabFrame))
                for rect in [start,end] {
                    let position=edgeSpritePosition(rect,in:viewport)
                    let roundTrip=edgeSpriteScreenRect(position:position,scale:rect.width/120,viewport:viewport)
                    precondition(abs(roundTrip.minX-rect.minX)<0.001)
                    precondition(abs(roundTrip.minY-rect.minY)<0.001)
                    precondition(abs(roundTrip.width-rect.width)<0.001)
                }
                if let asset=OriginalNeutralFace.picture {
                    let canvas=NativeEdgeCanvas(image:asset)
                    canvas.animate(from:start,to:end,viewport:viewport,duration:0.17,tucked:true,angleTo:dock.side.peekAngle)
                    precondition(canvas.layer?.masksToBounds==true && canvas.sprite.sublayers?.count==1)
                    let group=canvas.sprite.animation(forKey:"edge-slide") as? CAAnimationGroup
                    precondition(group?.animations?.count == 3 && group?.animations?.allSatisfy{$0.duration==0.17}==true)
                    let t=canvas.sprite.transform
                    precondition(abs(atan2(t.m12,t.m11)-dock.side.peekAngle)<0.001)
                    precondition(canvas.sprite.position==edgeSpritePosition(end,in:viewport))
                    canvas.animate(from:end,to:start,viewport:viewport,duration:0.15,tucked:false,angleFrom:dock.side.peekAngle)
                    precondition(abs(canvas.sprite.transform.m12)<0.0001 && canvas.sprite.transform.m11>0)
                }
                let clipped=end.intersection(viewport)
                precondition(!clipped.isEmpty && clipped.width*clipped.height < end.width*end.height)
            }
            for dock in [left!,right!,top!,bottom!] {
                let inside=CGPoint(x:dock.openFace.midX,y:dock.openFace.midY)
                let outside=CGPoint(x:dock.screen.midX,y:dock.screen.midY)
                let mini=CGPoint(x:dock.tabFrame.midX,y:dock.tabFrame.midY)
                precondition(!shouldTuckPet(dock:dock,peek:dock.tabFrame,pointer:inside,hasCard:false))
                precondition(!shouldTuckPet(dock:dock,peek:dock.tabFrame,pointer:mini,hasCard:false))
                precondition(shouldTuckPet(dock:dock,peek:dock.tabFrame,pointer:outside,hasCard:false))
                precondition(!shouldTuckPet(dock:dock,peek:dock.tabFrame,pointer:outside,hasCard:true))
            }
            // Upgrade 57 checks: petting, working/idle, card history, copy button, DND/calls, inbox file reader
            var pet = PetGestureDetector()
            precondition(!pet.feed(point: CGPoint(x: 100, y: 100), now: 10.0))
            precondition(!pet.feed(point: CGPoint(x: 120, y: 100), now: 10.1))
            precondition(!pet.feed(point: CGPoint(x: 100, y: 100), now: 10.2))
            precondition(!pet.feed(point: CGPoint(x: 122, y: 100), now: 10.3))
            precondition(pet.feed(point: CGPoint(x: 100, y: 100), now: 10.4))
            // Cooldown prevents immediate re-trigger
            precondition(!pet.feed(point: CGPoint(x: 125, y: 100), now: 10.5))
            precondition(!pet.feed(point: CGPoint(x: 100, y: 100), now: 10.6))
            precondition(!pet.feed(point: CGPoint(x: 125, y: 100), now: 10.7))

            precondition(Command(id: uuid, kind: .working, text: "Собираю проект", expiresAt: now + 10).valid)
            precondition(Command(id: uuid, kind: .working, text: nil, expiresAt: now + 10).valid)
            precondition(!Command(id: uuid, kind: .working, text: String(repeating: "a", count: 81), expiresAt: now + 10).valid)
            precondition(Command(id: uuid, kind: .idle, text: nil, expiresAt: now + 10).valid)
            precondition(!Command(id: uuid, kind: .idle, text: "nope", expiresAt: now + 10).valid)
            model.act(Command(id: uuid, kind: .working, text: "Рендерю", expiresAt: now + 10))
            precondition(model.isWorking && model.workingStatus == "Рендерю")
            model.act(Command(id: uuid, kind: .idle, text: nil, expiresAt: now + 10))
            precondition(!model.isWorking && model.workingStatus == nil)
            model.act(Command(id: uuid, kind: .working, text: "Тесты", expiresAt: now + 10))
            precondition(model.isWorking)
            model.act(Command(id: uuid, kind: .card, text: "Готово!", expiresAt: now + 10, style: .result))
            precondition(!model.isWorking)

            precondition(!isDNDActive(until: 0, now: 1000))
            precondition(!isDNDActive(until: 999, now: 1000))
            precondition(isDNDActive(until: 1001, now: 1000))
            precondition(isDNDActive(until: -1, now: 1000))
            precondition(shouldSuppressCards(quietChatGPT: false, quietCalls: false, dndUntil: -1, frontBundle: "com.apple.finder", callActive: false, now: 1000))
            precondition(shouldSuppressCards(quietChatGPT: false, quietCalls: true, dndUntil: 0, frontBundle: "com.apple.finder", callActive: true, now: 1000))
            precondition(!shouldSuppressCards(quietChatGPT: false, quietCalls: false, dndUntil: 0, frontBundle: "com.apple.finder", callActive: true, now: 1000))

            let histDelegate = CompanionDelegate()
            for i in 1...12 {
                histDelegate.recordCard(.init(text: "Карточка \(i)", style: .note, filename: nil), persist: true, defaults: defaults)
            }
            precondition(histDelegate.cardHistory.count == maxCardHistoryCount)
            precondition(histDelegate.cardHistory.first?.text == "Карточка 12")
            let histDelegate2 = CompanionDelegate()
            histDelegate2.loadCardHistory(defaults: defaults)
            precondition(histDelegate2.cardHistory.count == maxCardHistoryCount && histDelegate2.cardHistory.first?.text == "Карточка 12")
            let dndItem = histDelegate.dndMenuItem(defaults: defaults, now: 1000)
            precondition(dndItem.title == "Не беспокоить" && (dndItem.submenu?.items.count ?? 0) >= 6)

            let copyBubble = Bubble(text: "Текст для копирования", width: 270, style: .result, targetName: nil)
            let copyHost = CardHost(rootView: copyBubble)
            copyHost.frame = NSRect(x: 0, y: 0, width: 270, height: 140)
            copyHost.showResult = {}
            copyHost.copyText = {}
            let copyOuter = resultCardBounds(copyHost.bounds, flipped: copyHost.isFlipped, tail: copyBubble.motion.tail)
            let copyX = copyOuter.maxX - resultInset - 37
            let copyY = copyHost.isFlipped ? copyOuter.minY + resultInset + 11 : copyOuter.maxY - resultInset - 11
            precondition(copyHost.targetsCopy(NSPoint(x: copyX, y: copyY)))
            precondition(!copyHost.targetsClose(NSPoint(x: copyX, y: copyY)))

            let tmpInbox = FileManager.default.temporaryDirectory.appendingPathComponent("alya-selftest-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: tmpInbox) }
            let inboxCmd = Command(id: UUID(), kind: .working, text: "Инбокс тест", expiresAt: Date().timeIntervalSince1970 + 30)
            let inboxData = try! JSONEncoder().encode(Envelope(commands: [inboxCmd]))
            try! inboxData.write(to: tmpInbox, options: .atomic)
            try! FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpInbox.path)
            let inboxModel = Companion()
            inboxModel.processInboxFile(at: tmpInbox.path, defaults: defaults, seenKey: "selftest-seen")
            precondition(inboxModel.isWorking && inboxModel.workingStatus == "Инбокс тест")
            inboxModel.stopWorking()

            // Upgrade 58 checks: Retina LRU cache, 6 SignatureMotions, Animations submenu
            precondition(SignatureMotion.allCases.count == 6)
            precondition(MotionFrames.loadAndCache("wink") != nil && MotionFrames.cached("wink") != nil)
            let animMenu = histDelegate.animationsMenuItem()
            precondition(animMenu.title == "Анимации" && (animMenu.submenu?.items.count ?? 0) >= 13)
            precondition(GlobalHotKeyManager.Action.allCases.count == 2)
            let hkProbe = GlobalHotKeyManager { _ in }
            hkProbe.register()
            hkProbe.unregister()
            precondition(!hkProbe.isRegistered)

            // Upgrade 59: ambient motion is continuous and bounded, particles fit in the panel.
            let kf = ambientKeyframes(pivot: CGPoint(x: 100, y: 35), anchor: .zero, up: 1)
            for m in [kf.breath.0, kf.breath.1, kf.sway.0, kf.sway.1] {
                let fixed = applyTransform(m, CGPoint(x: 100, y: 35))
                precondition(abs(fixed.x - 100) < 0.001 && abs(fixed.y - 35) < 0.001)
            }
            let swayTop = applyTransform(kf.sway.1, CGPoint(x: 100, y: 138))
            precondition(abs(swayTop.x - 100) < 2.5 && abs(swayTop.x - 100) > 1.0)
            do {
                let probe = FloatingFigure(contentRect: NSRect(x: -6000, y: -6000, width: 235, height: 226),
                                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                let probeModel = Companion()
                let probeHost = DragHost(rootView: OverlayView(app: probeModel, regions: { _ in }))
                probe.contentView = probeHost
                probeHost.wantsLayer = true
                probe.orderFrontRegardless()
                probeHost.layoutSubtreeIfNeeded()
                if let layer = probeHost.layer, let sup = layer.superlayer {
                    let a = layer.convert(CGPoint.zero, to: sup), b = layer.convert(CGPoint(x: 0, y: 10), to: sup)
                    print("Ambient layer: anchor \(layer.anchorPoint) flipped \(layer.isGeometryFlipped) superFlipped \(sup.contentsAreFlipped()) dy \(b.y - a.y) bounds \(layer.bounds)")
                } else { print("Ambient layer: no layer/superlayer") }
                probe.orderOut(nil)
            }
            func alphaBox(_ v: some View) -> CGRect {
                let r = ImageRenderer(content: v.frame(width: 240, height: 240)); r.scale = 1
                guard let cg = r.cgImage, let rep = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]),
                      let bm = NSBitmapImageRep(data: rep) else { fatalError("bbox render") }
                var minX = bm.pixelsWide, minY = bm.pixelsHigh, maxX = 0, maxY = 0
                for y in 0..<bm.pixelsHigh { for x in 0..<bm.pixelsWide where (bm.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
                return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
            let neutralBox = alphaBox(OriginalNeutralFace(size: 120))
            for k in ["wink", "eye_smile", "hop", "tilt"] {
                guard let f0 = MotionFrames.standaloneFrame(k, index: 0), let vo = MotionFrames.verticalOffset(k) else { fatalError(k) }
                let b = alphaBox(RecordedFrame(image: f0, size: 120, verticalOffset: vo).frame(width: 120, height: 120))
                let drift = max(abs(b.minX - neutralBox.minX), abs(b.maxX - neutralBox.maxX), abs(b.minY - neutralBox.minY), abs(b.maxY - neutralBox.maxY))
                print("Clip/neutral alignment \(k): \(Int(drift)) pt")
                precondition(drift <= 2.5)
            }
            ExpressionFrames.preload()
            precondition(Expression.allCases.allSatisfy { ExpressionFrames.frame($0)?.image.width == 468 })
            MotionFrames.purgeCache(now: ProcessInfo.processInfo.systemUptime + 60)
            precondition(MotionFrames.cachedClipCount == 0)
            for k in ["wink", "hop", "bow"] { _ = MotionFrames.loadAndCache(k) }
            precondition(MotionFrames.cachedClipCount <= 2)
            MotionFrames.purgeCache(now: ProcessInfo.processInfo.systemUptime + 60)
            precondition(particleScale(36) == 0.56 && particleScale(96) == 1.0 && particleScale(126) == 1.0)
            if let dir = ProcessInfo.processInfo.environment["ALYA_ANIM_PREVIEW_DIR"] {
                func stage<V: View>(_ size: Double, _ v: V) -> some View {
                    ZStack(alignment: .bottomTrailing) {
                        Color(red: 0.13, green: 0.13, blue: 0.17)
                        v.frame(width: size, height: size).padding(.trailing, 83).padding(.bottom, 35)
                    }
                    .frame(width: 235, height: 226).clipped()
                    .overlay(Rectangle().stroke(Color.white.opacity(0.35), lineWidth: 1))
                }
                func save<V: View>(_ name: String, _ v: V) {
                    let r = ImageRenderer(content: v); r.scale = 1.5
                    guard let cg = r.cgImage else { fatalError("preview \(name)") }
                    try! NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!
                        .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
                }
                for motion in SignatureMotion.allCases {
                    save("sig-" + motion.rawValue, HStack(spacing: 6) {
                        ForEach([0.18, 0.38, 0.58, 0.78], id: \.self) { q in
                            stage(103, SignatureFace(run: SignatureRun(motion: motion), size: 103, elapsedOverride: motion.duration * q))
                        }
                    })
                }
                for sz in [44.0, 103.0, 126.0] {
                    save("confetti-\(Int(sz))", HStack(spacing: 6) {
                        ForEach([0.12, 0.45, 0.9, 1.4], id: \.self) { e in
                            stage(sz, OriginalNeutralFace(size: sz).overlay { Confetti(size: sz, elapsedOverride: e).offset(y: -sz * 0.12) })
                        }
                    })
                    save("hearts-\(Int(sz))", HStack(spacing: 6) {
                        ForEach([0.15, 0.45, 0.8, 1.2], id: \.self) { e in
                            stage(sz, OriginalNeutralFace(size: sz).overlay { PetHearts(size: sz, elapsedOverride: e).offset(y: -sz * 0.22) })
                        }
                    })
                }
            }

            print("Native edge, upgrade 57/58/59, and immediate exit checks OK")
            exit(0)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = CompanionDelegate()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}


enum SignatureMotion:String,CaseIterable {
    case skillet, comet, doze, heart, music, coffee
    var duration:Double {
        switch self {
        case .skillet: 2.5
        case .comet: 2.35
        case .doze: 3.1
        case .heart: 2.2
        case .music: 2.6
        case .coffee: 2.7
        }
    }
    var title:String {
        switch self {
        case .skillet: "Блин в полёте"
        case .comet: "Карманная комета"
        case .doze: "Клюнула носом"
        case .heart: "Воздушный поцелуй"
        case .music: "В наушниках"
        case .coffee: "Кофе-брейк"
        }
    }
    /// Which recorded expression the face wears, and when (normalized time).
    var expression:(face:Expression,from:Double,to:Double) {
        switch self {
        case .skillet: return (.smile,0.66,0.94)
        case .comet: return (.smile,0.68,0.94)
        case .doze: return (.sleepy,0.14,0.73)
        case .heart: return (.wink,0.06,0.52)
        case .music: return (.smile,0.10,0.88)
        case .coffee: return (.smile,0.44,0.70)
        }
    }
    func expressionWeight(_ t:Double)->Double {
        let e=expression, fade=0.09/duration
        let rise=min(1,max(0,(t-e.from)/fade)), fall=min(1,max(0,(e.to-t)/fade))
        let w=min(rise,fall)
        return w*w*(3-2*w)
    }
    var staticIcon:String {
        switch self {
        case .skillet: "frying.pan.fill"
        case .comet: "sparkles"
        case .doze: "moon.zzz.fill"
        case .heart: "heart.fill"
        case .music: "music.note"
        case .coffee: "cup.and.saucer.fill"
        }
    }
}
struct SignatureRun {
    let id=UUID()
    let start=Date()
    let motion:SignatureMotion
}
struct SignatureFrame {
    let t:Double, amount:Double, angle:Double, rise:Double, scale:Double
    init(_ motion:SignatureMotion,elapsed:Double) {
        t=min(1,max(0,elapsed/motion.duration))
        let fade=min(1,t*8,(1-t)*7)
        amount=fade
        switch motion {
        case .skillet:
            angle = -8 * sin(2 * .pi * t) * fade
            rise = 0.055 * sin(2 * .pi * t) * fade
            scale = 1 + fade * 0.025
        case .comet:
            angle = 10 * sin(2 * .pi * t) * fade
            rise = -0.065 * sin(.pi * t)
            scale = 1 + fade * 0.032
        case .doze:
            angle = (19 * sin(.pi * t) - 9 * exp(-pow((t-0.76)/0.07,2))) * fade
            rise = 0.12 * sin(.pi * t) * fade
            scale = 1 - fade * 0.075
        case .heart:
            angle = (-11 * sin(.pi * t) + 4 * sin(3 * .pi * t)) * fade
            rise = -0.055 * sin(.pi * t) * fade
            scale = 1 + 0.045 * sin(.pi * t) * fade
        case .music:
            let beat = sin(6 * .pi * t)
            angle = 9.5 * sin(3 * .pi * t) * fade
            rise = -0.05 * abs(beat) * fade
            scale = 1 + 0.032 * abs(beat) * fade
        case .coffee:
            angle = 5.5 * sin(2 * .pi * t) * fade
            rise = 0.03 * sin(2 * .pi * t) * fade
            scale = 1 + 0.018 * sin(.pi * t) * fade
        }
    }
}
struct SignatureFace:View {
    let run:SignatureRun
    let size:Double
    var elapsedOverride:Double?=nil
    @Environment(\.accessibilityReduceMotion) var reduced
    var body:some View {
        Group {
            if reduced {
                ZStack {
                    OriginalNeutralFace(size:size)
                    Image(systemName:run.motion.staticIcon).font(.system(size:max(10,size*0.20),weight:.semibold))
                        .foregroundStyle(.yellow).offset(x:size*0.55,y:-size*0.38)
                }
            } else {
                TimelineView(.animation(minimumInterval:1.0/60.0)) { tick in
                    let f=SignatureFrame(run.motion,elapsed:elapsedOverride ?? tick.date.timeIntervalSince(run.start))
                    let canvasW=max(96,size*2.1), canvasH=max(96,size*2.3)
                    let w=run.motion.expressionWeight(f.t)
                    // Face bottom expressed in the larger prop canvas, so props share the head pivot.
                    let pivot=UnitPoint(x:0.5,y:0.5+size/2/canvasH)
                    ZStack {
                        Canvas { ctx,extent in drawProps(ctx,extent,f,behind:true) }
                            .frame(width:canvasW,height:canvasH).allowsHitTesting(false)
                            .rotationEffect(.degrees(f.angle),anchor:pivot)
                            .scaleEffect(x:1+(1-f.scale)*0.4,y:f.scale,anchor:pivot)
                            .offset(y:size*f.rise)
                        ZStack {
                            OriginalNeutralFace(size:size)
                            if w>0.001 { ExpressionFace(expression:run.motion.expression.face,size:size).opacity(w) }
                        }
                            .rotationEffect(.degrees(f.angle),anchor:.bottom)
                            .scaleEffect(x:1+(1-f.scale)*0.4,y:f.scale,anchor:.bottom)
                            .offset(y:size*f.rise)
                        Canvas { ctx,extent in drawProps(ctx,extent,f,behind:false) }
                            .frame(width:canvasW,height:canvasH).allowsHitTesting(false)
                            .rotationEffect(.degrees(f.angle),anchor:pivot)
                            .scaleEffect(x:1+(1-f.scale)*0.4,y:f.scale,anchor:pivot)
                            .offset(y:size*f.rise)
                    }
                }
            }
        }.frame(width:size,height:size).accessibilityLabel(run.motion.title)
    }
    private func drawProps(_ ctx:GraphicsContext,_ extent:CGSize,_ f:SignatureFrame,behind:Bool) {
        let cx=extent.width/2, cy=extent.height/2
        func point(_ x:Double,_ y:Double)->CGPoint {CGPoint(x:cx+size*x,y:cy+size*y)}
        func glyph(_ name:String,_ color:Color,_ scale:Double,_ pos:CGPoint,_ opacity:Double,rotate:Double=0) {
            let o=min(1,max(0,opacity))
            guard o>0.01 else {return}
            var layer=ctx
            layer.opacity=o
            var symbol=layer.resolve(Image(systemName:name))
            symbol.shading = .color(color)
            let side=max(3,size*scale)
            layer.translateBy(x:pos.x,y:pos.y)
            if rotate != 0 {layer.rotate(by:.degrees(rotate))}
            layer.addFilter(.shadow(color:color.opacity(0.35),radius:side*0.12))
            layer.draw(symbol,in:CGRect(x:-side/2,y:-side/2,width:side,height:side))
        }
        let outline=Color(red:0.36,green:0.24,blue:0.52)
        switch run.motion {
        case .comet:
            // Orbit in 3D: the upper arc passes behind the head, the lower arc in front.
            for i in (0..<16).reversed() {
                let q=f.t-Double(i)*0.014
                guard q>0 else {continue}
                let a=(q*1.05+0.065)*2 * Double.pi
                let isBehind=sin(a)<0
                guard isBehind==behind else {continue}
                let pos=point(0.62*cos(a),0.15*sin(a)-0.34)
                let depth=isBehind ? 0.72 : 1.0
                let strength=f.amount*(1-Double(i)/17)*depth
                if i==0 {glyph("sparkle",.yellow,0.21*(isBehind ? 0.82 : 1),pos,strength,rotate:q*540)}
                else {
                    let r=max(0.65,size*(0.008+0.022*strength))
                    var trail=ctx;trail.opacity=strength
                    trail.fill(Path(ellipseIn:CGRect(x:pos.x-r,y:pos.y-r,width:r*2,height:r*2)),with:.color(i%2==0 ? .purple : .mint))
                }
            }
        default:
            guard !behind else {return}
        }
        switch run.motion {
        case .comet: break
        case .skillet:
            let q=min(1,max(0,(f.t-0.17)/0.51))
            let lift=sin(q * .pi)
            let pan=point(0.50,0.30)
            var layer=ctx
            layer.opacity=f.amount
            layer.translateBy(x:pan.x,y:pan.y)
            layer.rotate(by:.degrees(-10+22*lift))
            layer.fill(Path(roundedRect:CGRect(x:-0.03*size,y:-0.01*size,width:0.32*size,height:0.065*size),cornerRadius:0.027*size),with:.color(.purple))
            layer.fill(Path(ellipseIn:CGRect(x:-0.21*size,y:-0.075*size,width:0.40*size,height:0.17*size)),with:.color(Color(red:0.23,green:0.16,blue:0.32)))
            layer.stroke(Path(ellipseIn:CGRect(x:-0.21*size,y:-0.075*size,width:0.40*size,height:0.17*size)),with:.color(.purple.opacity(0.9)),lineWidth:max(1,0.021*size))
            let cake=point(0.50-0.22*lift,0.27-0.80*lift)
            let h=max(0.032,0.12*abs(cos(2 * .pi * q)))*size
            var cakeLayer=ctx
            cakeLayer.opacity=f.amount
            cakeLayer.translateBy(x:cake.x,y:cake.y)
            cakeLayer.rotate(by:.degrees(24*lift))
            cakeLayer.fill(Path(ellipseIn:CGRect(x:-0.115*size,y:-h/2,width:0.23*size,height:h)),with:.color(.orange))
            cakeLayer.stroke(Path(ellipseIn:CGRect(x:-0.115*size,y:-h/2,width:0.23*size,height:h)),with:.color(.yellow),lineWidth:max(1,0.018*size))
            glyph("sparkle",.yellow,0.115,point(0.72,-0.27),max(0,1-abs(f.t-0.73)*6)*f.amount)
        case .doze:
            for i in 0..<3 {
                let q=min(1,max(0,(f.t-Double(i)*0.12-0.13)/0.53))
                glyph("z.circle.fill",i%2==0 ? .purple : .indigo,0.12+q*0.09,
                      point(0.34+0.24*q+sin(q * .pi*2)*0.03,-0.22-0.40*q),sin(.pi*q)*f.amount,rotate:-12+q*20)
            }
            glyph("sparkle",.yellow,0.16,point(-0.46,-0.28),max(0,1-abs(f.t-0.77)*9)*f.amount)
        case .heart:
            // Kiss leaves the lips, then hearts float up-right with a gentle sway.
            for i in 0..<4 {
                let q=min(1,max(0,(f.t-Double(i)*0.11-0.10)/0.60))
                guard q>0 else {continue}
                let eased=1-pow(1-q,2)
                let arcX=0.10+0.50*eased+sin(q * .pi*2.2)*0.05
                let arcY=0.08-0.62*eased
                let col:Color = i%2==0 ? .pink : Color(red:0.82,green:0.65,blue:1.0)
                let pop=q<0.15 ? q/0.15*1.15 : 1.15-0.15*min(1,(q-0.15)/0.25)
                glyph("heart.fill",col,(0.12+0.06*Double(i%2))*pop,point(arcX,arcY),
                      min(1,q*6)*(1-max(0,(q-0.6)/0.4))*f.amount,rotate:sin(q * .pi*3)*14)
            }
            glyph("sparkle",.yellow,0.14,point(0.58,-0.40),max(0,1-abs(f.t-0.58)*5)*f.amount)
        case .music:
            let notes=["music.note","music.quarternote.3","music.note","music.quarternote.3"]
            let cols:[Color]=[.mint,.purple,.cyan,.pink]
            for i in 0..<4 {
                let q=min(1,max(0,(f.t-Double(i)*0.13-0.05)/0.55))
                guard q>0 else {continue}
                let side:Double = i%2==0 ? 1 : -1
                let nx=side*(0.40+0.18*q)+sin(q * .pi*3)*0.05
                let ny = -0.12-0.48*q
                // Notes bob to the same beat as the head.
                let beat=abs(sin(6 * .pi*f.t))
                glyph(notes[i],cols[i],(0.15+0.03*beat)*(q<0.15 ? q/0.15 : 1),point(nx,ny),
                      min(1,q*6)*(1-max(0,(q-0.65)/0.35))*f.amount,rotate:side*(10+8*sin(q * .pi*4)))
            }
        case .coffee:
            let mug=point(0.52,0.33)
            var cup=ctx
            cup.opacity=f.amount
            cup.translateBy(x:mug.x,y:mug.y)
            let sip=exp(-pow((f.t-0.55)/0.12,2))
            cup.rotate(by:.degrees(-4+5*sin(2 * .pi*f.t)-14*sip))
            let lw=max(1.1,0.022*size)
            let handle=Path(ellipseIn:CGRect(x:0.09*size,y:-0.06*size,width:0.12*size,height:0.13*size))
            cup.stroke(handle,with:.color(outline),lineWidth:lw*2.2)
            cup.stroke(handle,with:.color(Color(red:0.95,green:0.91,blue:0.99)),lineWidth:lw*1.1)
            let body=Path(roundedRect:CGRect(x:-0.13*size,y:-0.10*size,width:0.26*size,height:0.22*size),cornerRadius:0.05*size)
            cup.fill(body,with:.linearGradient(Gradient(colors:[Color(red:0.98,green:0.95,blue:1.0),Color(red:0.84,green:0.78,blue:0.95)]),
                                               startPoint:CGPoint(x:-0.13*size,y:0),endPoint:CGPoint(x:0.13*size,y:0)))
            cup.stroke(body,with:.color(outline),lineWidth:lw)
            cup.fill(Path(ellipseIn:CGRect(x:-0.11*size,y:-0.115*size,width:0.22*size,height:0.055*size)),
                     with:.color(Color(red:0.40,green:0.25,blue:0.16)))
            cup.fill(Path(roundedRect:CGRect(x:-0.07*size,y:0.0,width:0.14*size,height:0.035*size),cornerRadius:0.015*size),
                     with:.color(.pink.opacity(0.75)))
            // Curling steam ribbons.
            for s in 0..<3 {
                let sq=(f.t*1.3+Double(s)*0.33).truncatingRemainder(dividingBy:1.0)
                let baseX=(-0.05+Double(s)*0.05)*size
                var steam=Path()
                let steps=10
                for n in 0...steps {
                    let u=Double(n)/Double(steps)
                    let yy=(-0.13-u*0.22-sq*0.10)*size
                    let xx=baseX+sin(u * .pi*2+sq*6+Double(s))*0.025*size
                    if n==0 {steam.move(to:CGPoint(x:xx,y:yy))} else {steam.addLine(to:CGPoint(x:xx,y:yy))}
                }
                var layer=cup
                layer.opacity=f.amount*sin(.pi*sq)*0.6
                layer.stroke(steam,with:.color(.white),style:StrokeStyle(lineWidth:max(1,0.018*size),lineCap:.round,lineJoin:.round))
            }
        }
    }
}

