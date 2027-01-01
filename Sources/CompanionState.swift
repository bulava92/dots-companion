import AppKit
import SwiftUI
import Darwin
import Combine
import ImageIO
import ServiceManagement
import QuartzCore
import CoreAudio
import Carbon.HIToolbox
import SceneKit
import IOKit.ps


enum CompanionBranding {
    static let nameKey = "companion-display-name"
    static let defaultName = "Dots"
    static let dockIconEnabledKey = "show-dock-icon"

    static func name(in defaults: UserDefaults = .standard) -> String {
        let raw = defaults.string(forKey: nameKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? defaultName : raw
    }

    static func setName(_ value: String, in defaults: UserDefaults = .standard) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == defaultName {
            defaults.removeObject(forKey: nameKey)
        } else {
            defaults.set(trimmed, forKey: nameKey)
        }
    }
}

enum Effect: String, Codable, CaseIterable { case card, wink, confetti, show, hide, inspect, typing, painting, thinking, wave, nod, hop, bow, doubleBlink = "double_blink", tilt, eyeSmile = "eye_smile", pirouette, backflip, skillet, comet, doze, heart, music, coffee, working, idle, pomodoro, speak, timer, dnd, magsafe, petSelect = "pet_select", shelfAdd = "shelf_add", petlink, cleanMode = "clean_mode", portrait }

struct PetSelectCommand: Codable, Equatable {
    let id: String?
    let skin: String?
    let eyeColor: String?
    let random: Bool?

    var valid: Bool {
        if id == nil && skin == nil && eyeColor == nil && random == nil { return false }
        if let id, id.count > 64 { return false }
        if let skin, BotSkin(rawValue: skin) == nil { return false }
        if let eyeColor, BotEyeColor(rawValue: eyeColor) == nil { return false }
        return true
    }
}

struct ShelfAddCommand: Codable, Equatable {
    let text: String?
    let url: String?
    let title: String?

    var valid: Bool {
        let hasText = text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        let hasURL = url.map { ($0.hasPrefix("http://") || $0.hasPrefix("https://")) && $0.count <= 1000 } ?? false
        if !hasText && !hasURL { return false }
        if let text, text.count > 1000 { return false }
        if let title, title.count > 120 { return false }
        return true
    }
}

struct PetLinkCommand: Codable, Equatable {
    let action: String
    let text: String?
    let effect: String?
    let title: String?
    let style: String?
    let toPeerId: String?

    var valid: Bool {
        guard ["message", "reaction", "card"].contains(action) else { return false }
        if action == "message" || action == "card" {
            guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty, t.count <= 400 else { return false }
        } else if let t = text, t.count > 240 {
            return false
        }
        if let title, title.count > 80 { return false }
        if let toPeerId, toPeerId.count > 64 { return false }
        return true
    }
}

struct CleanModeCommand: Codable, Equatable {
    let seconds: Int?
    var valid: Bool {
        if let s = seconds { return (10...120).contains(s) }
        return true
    }
}

struct PortraitCommand: Codable, Equatable {
    let action: String
    let id: String?
    let name: String?
    let photoPath: String?
    let emotion: String?

    var valid: Bool {
        guard ["create", "select", "emotion", "enable", "disable"].contains(action) else { return false }
        if action == "create" {
            guard let p = photoPath?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty, p.count <= 512 else { return false }
        }
        if action == "select" {
            let hasId = !(id?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let hasName = !(name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            guard hasId || hasName else { return false }
        }
        if action == "emotion" {
            guard let e = emotion, LivePortraitReaction.named(e) != nil else { return false }
        }
        return true
    }
}

struct TimerCommand: Codable, Equatable {
    let action: String
    let seconds: Int?
    let label: String?

    static let validActions: Set<String> = ["start", "stop", "pause", "resume"]

    var valid: Bool {
        guard Self.validActions.contains(action) else { return false }
        if action == "start" {
            guard let s = seconds, (5...43200).contains(s) else { return false }
            if let l = label, l.count > 60 { return false }
            return true
        }
        return seconds == nil && label == nil
    }
}

struct DNDCommand: Codable, Equatable {
    let action: String
    let minutes: Int?

    var valid: Bool {
        if action == "off" { return minutes == nil }
        if action == "on" {
            if let m = minutes { return (1...1440).contains(m) }
            return true
        }
        return false
    }
}

struct MagSafeCommand: Codable, Equatable {
    let mode: String
    let minutes: Int?

    var valid: Bool {
        guard MagSafeLEDMode(rawValue: mode) != nil else { return false }
        if let m = minutes { return (1...1440).contains(m) }
        return true
    }
}
enum CardStyle: String, Codable {
    case note, praise, reminder, important, result
    var label:String { switch self {case .note:return CompanionBranding.name();case .praise:return LT("Здорово");case .reminder:return LT("Напоминание");case .important:return LT("Важно");case .result:return LT("Готово")} }
    var icon:String { switch self {case .note:return "bubble.left";case .praise:return "sparkles";case .reminder:return "clock";case .important:return "exclamationmark.circle";case .result:return "checkmark.circle.fill"} }
    var tint:Color { switch self {case .note:return .purple;case .praise:return .green;case .reminder:return .blue;case .important:return .orange;case .result:return Color(red:0.79,green:0.69,blue:0.98)} }
}
func validDownloadName(_ name:String) -> Bool {
    !name.isEmpty && name.utf8.count<=240 && !name.hasPrefix(".") &&
    !name.contains("/") && !name.contains("\\") && !name.contains(":") &&
    !name.unicodeScalars.contains{CharacterSet.controlCharacters.contains($0)}
}
func containedDownload(_ name:String, in directory:URL) -> URL? {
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
    let pomodoro: PomodoroCommand?
    let instructions: String?
    let timer: TimerCommand?
    let dnd: DNDCommand?
    let magsafe: MagSafeCommand?
    let speak: Bool?
    let pet: PetSelectCommand?
    let shelf: ShelfAddCommand?
    let petlink: PetLinkCommand?
    let cleanMode: CleanModeCommand?
    let portrait: PortraitCommand?
    init(id:UUID,kind:Effect,text:String?,expiresAt:TimeInterval,style:CardStyle?=nil,filename:String?=nil,pomodoro:PomodoroCommand?=nil,instructions:String?=nil,timer:TimerCommand?=nil,dnd:DNDCommand?=nil,magsafe:MagSafeCommand?=nil,speak:Bool?=nil,pet:PetSelectCommand?=nil,shelf:ShelfAddCommand?=nil,petlink:PetLinkCommand?=nil,cleanMode:CleanModeCommand?=nil,portrait:PortraitCommand?=nil) {
        self.id=id;self.kind=kind;self.text=text;self.expiresAt=expiresAt;self.style=style;self.filename=filename;self.pomodoro=pomodoro;self.instructions=instructions;self.timer=timer;self.dnd=dnd;self.magsafe=magsafe;self.speak=speak;self.pet=pet;self.shelf=shelf;self.petlink=petlink;self.cleanMode=cleanMode;self.portrait=portrait
    }
    var valid: Bool {
        let ttl = expiresAt - Date().timeIntervalSince1970
        guard ttl > 0, ttl <= 120 else { return false }
        let noModern = pet == nil && shelf == nil && petlink == nil && cleanMode == nil && portrait == nil
        let noExt = instructions == nil && timer == nil && dnd == nil && magsafe == nil && noModern
        if kind == .card {
            return (text?.isEmpty == false) && (text?.count ?? 0) <= 240 &&
                   (filename.map {style == .result && validDownloadName($0)} ?? true) &&
                   pomodoro == nil && noExt
        }
        if kind == .working {
            let textOK = text.map { !$0.isEmpty && $0.count <= 80 } ?? true
            return textOK && style == nil && filename == nil && pomodoro == nil && noExt && speak == nil
        }
        if kind == .pomodoro {
            return (pomodoro?.valid == true) && text == nil && style == nil && filename == nil && noExt && speak == nil
        }
        if kind == .speak {
            let textOK = (text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) && (text?.count ?? 0) <= 400
            let instrOK = instructions.map { $0.count <= 240 } ?? true
            return textOK && instrOK && style == nil && filename == nil && pomodoro == nil && timer == nil && dnd == nil && magsafe == nil && noModern && speak == nil
        }
        if kind == .timer {
            return (timer?.valid == true) && text == nil && style == nil && filename == nil && pomodoro == nil && instructions == nil && dnd == nil && magsafe == nil && noModern && speak == nil
        }
        if kind == .dnd {
            return (dnd?.valid == true) && text == nil && style == nil && filename == nil && pomodoro == nil && instructions == nil && timer == nil && magsafe == nil && noModern && speak == nil
        }
        if kind == .magsafe {
            return (magsafe?.valid == true) && text == nil && style == nil && filename == nil && pomodoro == nil && instructions == nil && timer == nil && dnd == nil && noModern && speak == nil
        }
        if kind == .petSelect {
            return (pet?.valid == true) && text == nil && style == nil && filename == nil && pomodoro == nil && instructions == nil && timer == nil && dnd == nil && magsafe == nil && shelf == nil && petlink == nil && cleanMode == nil && speak == nil
        }
        if kind == .shelfAdd {
            return (shelf?.valid == true) && text == nil && style == nil && filename == nil && pomodoro == nil && instructions == nil && timer == nil && dnd == nil && magsafe == nil && pet == nil && petlink == nil && cleanMode == nil && speak == nil
        }
        if kind == .petlink {
            return (petlink?.valid == true) && text == nil && style == nil && filename == nil && pomodoro == nil && instructions == nil && timer == nil && dnd == nil && magsafe == nil && pet == nil && shelf == nil && cleanMode == nil && speak == nil
        }
        if kind == .cleanMode {
            return (cleanMode?.valid ?? true) && text == nil && style == nil && filename == nil && pomodoro == nil && instructions == nil && timer == nil && dnd == nil && magsafe == nil && pet == nil && shelf == nil && petlink == nil && portrait == nil && speak == nil
        }
        if kind == .portrait {
            return (portrait?.valid == true) && text == nil && style == nil && filename == nil && pomodoro == nil && instructions == nil && timer == nil && dnd == nil && magsafe == nil && pet == nil && shelf == nil && petlink == nil && cleanMode == nil && speak == nil
        }
        return text == nil && style == nil && filename == nil && pomodoro == nil && noExt && speak == nil
    }
}
struct Envelope: Codable { let commands: [Command] }
struct InboxStamp: Equatable { let inode: UInt64; let second: Int64; let nanosecond: Int64 }

enum CompanionRuntime {
    static let defaultDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/dots-companion")
    static let gatewayDir: URL = defaultDir.appendingPathComponent("gateway")
    static let legacyGatewayDir: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Developer/AlyaGateway/.runtime")

    static var customDir: URL? {
        guard let raw = ProcessInfo.processInfo.environment["DOTS_COMPANION_RUNTIME_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
    }

    static var primaryDir: URL {
        if let customDir { return customDir }
        return defaultDir
    }

    static var inboxPaths: [String] {
        var dirs: [URL] = []
        if let customDir { dirs.append(customDir) }
        dirs.append(defaultDir)
        dirs.append(gatewayDir)
        dirs.append(legacyGatewayDir)
        var seen = Set<String>()
        var result: [String] = []
        for dir in dirs {
            let path = dir.appendingPathComponent("companion-inbox.json").path
            if seen.insert(path).inserted { result.append(path) }
        }
        return result
    }

    static func ensureDefaultDir() {
        let dir = customDir ?? defaultDir
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    }
}
@MainActor final class GazeState: ObservableObject {
    static let zero = GazeState()
    @Published var look: CGPoint = .zero
    var eyeLook: CGPoint = .zero

    func set(head: CGPoint, eye: CGPoint) {
        eyeLook = eye
        look = head
    }
}
enum CardTapTarget { case none, dots, miniChat, shelf }

struct QueuedCard {
    let text: String
    let style: CardStyle
    let filename: String?
    let speak: Bool?
    let senderName: String?
    let senderPeerId: String?
    let senderIsDirect: Bool
    let fromPeer: Bool
    let tapTarget: CardTapTarget
    let duration: TimeInterval?
    var reactionEffect: String? = nil
}

@MainActor final class Companion: ObservableObject {
    @Published var wink = false
    @Published var card: String?
    var cardStyle:CardStyle = .note
    var resultFile:String?
    var cardSpeakOverride: Bool?
    var cardSenderName: String?
    var cardSenderPeerId: String?
    var cardSenderIsDirect: Bool = false
    var cardFromPeer: Bool = false
    var cardTapTarget: CardTapTarget = .none
    var cardReactionEffect: String? = nil
    private var cardQueue: [QueuedCard] = []
    private var cardHovered: Bool = false
    private var cardRemaining: TimeInterval? = nil
    private var cardTimerStartedAt: TimeInterval? = nil
    private var cardTimerTask: Task<Void, Never>? = nil
    @Published var burst = false
    @Published var petHearts = false
    private var petHeartsGeneration = UUID()
    @Published var hoveringFace = false
    @Published var dropTargeted = false
    @Published var dropSendMode = false
    @Published var dropBadgeText = ""
    @Published var transferRingProgress: Double? = nil
    let gaze = GazeState()
    @Published var dragTilt = 0.0
    @Published var landingBounce = false
    @Published var impactScaleX = 1.0
    @Published var impactScaleY = 1.0
    @Published var dragging = false
    private var landingGeneration = UUID()
    private var impactGeneration = UUID()
    @Published var isWorking = false
    @Published var workingStatus: String?
    @Published var skin: BotSkin = BotSkin.selected()
    @Published var eyeColor: BotEyeColor = BotEyeColor.selected()
    @Published var hdrGlow: Bool = BotHDRMode.isEnabled()
    @Published var hdrUnreadBadge: Bool = BotHDRMode.isUnreadBadgeEnabled()
    @Published var hdrIntensity: Double = BotHDRMode.intensity()
    @Published var nightVisorActive = false
    var effectiveEyeColor: BotEyeColor { nightVisorActive ? .amber : eyeColor }
    let pomodoro = PomodoroController(
        stateFileURL: CompanionRuntime.primaryDir.appendingPathComponent("companion-pomodoro.json")
    )
    @Published var lowBattery = false
    @Published var onCallIndicator = false
    @Published var micMuted = false
    @Published var dictating = false
    @Published var musicPlaying = false
    @Published var musicVisible = false
    var musicEntryLook: CGPoint = .zero
    var musicStartedAt: TimeInterval = 0
    var musicStoppedAt: TimeInterval? = nil
    var musicStopStartMix: Double = 1.0
    private var musicFadeTask: Task<Void, Never>?
    private var workingLoop: Task<Void, Never>?
    private var lastClickReaction: Effect?
    @Published var connection = LT("Локальный режим")
    var generation = [Effect: UUID]()
    @Published var blink = false
    @Published var size = 96.0
    @Published var active = true
    @Published var originalClip:MotionClip?
    var originalMotionBusy:Bool { originalClip != nil }
    func cancelOriginal() {
        originalClip=nil
    }
    func playOriginal(_ kind:Effect, onStarted:(()->Void)?=nil)->Bool {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              MotionClip.supports(kind) else {return false}
        guard active else { onStarted?(); return true }
        let clip = MotionClip(kind: kind)
        originalClip = clip
        onStarted?()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(clip.duration))
            if originalClip?.marker == clip.marker { originalClip = nil }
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
    var onExtendedCommand: ((Command) -> Void)?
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
    func triggerWallImpact(horizontal: Bool, intensity: Double) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let k = min(1.0, max(0.25, intensity))
        let mark = UUID()
        impactGeneration = mark
        if horizontal {
            impactScaleX = 1.0 - 0.24 * k
            impactScaleY = 1.0 + 0.18 * k
        } else {
            impactScaleX = 1.0 + 0.20 * k
            impactScaleY = 1.0 - 0.24 * k
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 115_000_000)
            if impactGeneration == mark {
                impactScaleX = 1.0
                impactScaleY = 1.0
            }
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
    @Published var timerAlertLabel: String? = nil
    private var timerAlertTask: Task<Void, Never>?
    var timerAlertActive: Bool { timerAlertLabel != nil }
    func triggerTimerAlert(label: String, duration: TimeInterval = 8.0) {
        timerAlertTask?.cancel()
        timerAlertLabel = label
        timerAlertTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            self.timerAlertLabel = nil
            self.timerAlertTask = nil
        }
    }
    func clearTimerAlert() {
        timerAlertTask?.cancel()
        timerAlertTask = nil
        timerAlertLabel = nil
    }
    var activeVisorLabel: String? {
        if let timerAlertLabel { return timerAlertLabel }
        if lowBattery { return "LOW" }
        return nil
    }
    var ringAlertActive: Bool { timerAlertActive || lowBattery || micMuted }
    func setMusicPlaying(_ playing: Bool) {
        musicFadeTask?.cancel()
        musicFadeTask = nil
        if playing {
            let now = Date().timeIntervalSinceReferenceDate
            if !musicPlaying { musicPlaying = true }
            musicStoppedAt = nil
            if !musicVisible {
                musicEntryLook = gaze.look
                musicStartedAt = now
                musicVisible = true
            }
            gaze.set(head: .zero, eye: .zero)
        } else {
            if musicPlaying { musicPlaying = false }
            guard musicVisible else { return }
            let now = Date().timeIntervalSinceReferenceDate
            if musicStoppedAt == nil {
                musicStopStartMix = smoothstep(0, 0.65, now - musicStartedAt)
                musicStoppedAt = now
            }
            musicFadeTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 720_000_000)
                guard !Task.isCancelled, let self, !self.musicPlaying else { return }
                self.musicVisible = false
                self.musicStoppedAt = nil
            }
        }
    }
    func act(_ command: Command, cardTarget: CardTapTarget = .none, onComplete:(()->Void)?=nil) {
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
        if command.kind == .pomodoro {
            if let cfg = command.pomodoro { pomodoro.apply(cfg) }
            return
        }
        if command.kind == .speak || command.kind == .timer || command.kind == .dnd || command.kind == .magsafe || command.kind == .petSelect || command.kind == .shelfAdd || command.kind == .petlink || command.kind == .cleanMode || command.kind == .portrait {
            onExtendedCommand?(command)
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
        case .card:
            let item = QueuedCard(
                text: command.text ?? "",
                style: command.style ?? .note,
                filename: command.filename,
                speak: command.speak,
                senderName: nil,
                senderPeerId: nil,
                senderIsDirect: false,
                fromPeer: false,
                tapTarget: cardTarget,
                duration: command.style == .result ? nil : 8
            )
            enqueueOrShowCard(item)
            return
        case .confetti:
            burst = true
            if !originalMotionBusy { _ = playOriginal(.hop) }
        case .show, .hide, .inspect, .typing, .painting, .thinking, .wave, .nod, .hop, .bow, .doubleBlink, .tilt, .eyeSmile, .pirouette, .backflip, .skillet, .comet, .doze, .heart, .music, .coffee, .working, .idle, .pomodoro, .speak, .timer, .dnd, .magsafe, .petSelect, .shelfAdd, .petlink, .cleanMode, .portrait: break
        }
        Task { @MainActor in
            let millis: UInt64 = command.kind == .wink ? 550 : 1750
            try? await Task.sleep(nanoseconds: millis * 1_000_000)
            guard generation[command.kind] == mark else { return }
            switch command.kind {
            case .wink: break
            case .card: break
            case .confetti: burst = false
            case .show, .hide, .inspect, .typing, .painting, .thinking, .wave, .nod, .hop, .bow, .doubleBlink, .tilt, .eyeSmile, .pirouette, .backflip, .skillet, .comet, .doze, .heart, .music, .coffee, .working, .idle, .pomodoro, .speak, .timer, .dnd, .magsafe, .petSelect, .shelfAdd, .petlink, .cleanMode, .portrait: break
            }
        }
    }
    private func enqueueOrShowCard(_ item: QueuedCard) {
        if card != nil && cardHovered {
            if cardQueue.count >= 20 { cardQueue.removeFirst() }
            cardQueue.append(item)
            return
        }
        applyCard(item)
    }
    private func applyCard(_ item: QueuedCard) {
        cardTimerTask?.cancel()
        cardTimerTask = nil
        cardRemaining = item.duration
        cardTimerStartedAt = nil
        cardStyle = item.style
        resultFile = item.filename
        cardSpeakOverride = item.speak
        cardSenderName = item.senderName
        cardSenderPeerId = item.senderPeerId
        cardSenderIsDirect = item.senderIsDirect
        cardFromPeer = item.fromPeer
        cardTapTarget = item.tapTarget
        cardReactionEffect = item.reactionEffect
        card = item.text
        if let dur = item.duration, !cardHovered {
            scheduleCardTimer(dur)
        }
    }
    private func scheduleCardTimer(_ seconds: TimeInterval) {
        cardTimerTask?.cancel()
        cardRemaining = seconds
        cardTimerStartedAt = Date().timeIntervalSinceReferenceDate
        let mark = UUID()
        generation[.card] = mark
        let ns = UInt64(max(0.1, seconds) * 1_000_000_000)
        cardTimerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: ns)
            guard !Task.isCancelled, let self, self.generation[.card] == mark, !self.cardHovered else { return }
            self.dismissCurrentCard()
        }
    }
    func setCardHovered(_ hovered: Bool) {
        guard cardHovered != hovered else { return }
        cardHovered = hovered
        if hovered {
            if let started = cardTimerStartedAt, let rem = cardRemaining {
                let elapsed = Date().timeIntervalSinceReferenceDate - started
                cardRemaining = max(1.5, rem - elapsed)
            }
            cardTimerTask?.cancel()
            cardTimerTask = nil
            cardTimerStartedAt = nil
        } else if card != nil, let rem = cardRemaining {
            scheduleCardTimer(rem)
        }
    }
    func dismissCurrentCard() {
        cardTimerTask?.cancel()
        cardTimerTask = nil
        cardTimerStartedAt = nil
        cardRemaining = nil
        cardHovered = false
        if !cardQueue.isEmpty {
            let next = cardQueue.removeFirst()
            applyCard(next)
        } else {
            card = nil
        }
    }
    func presentPeerCard(sender: String, peerId: String? = nil, isDirect: Bool = false, text: String, style: CardStyle, speak: Bool?, reactionEffect: String? = nil) {
        if !active { setVisible?(true) }
        enqueueOrShowCard(QueuedCard(
            text: text,
            style: style,
            filename: nil,
            speak: speak,
            senderName: sender,
            senderPeerId: peerId,
            senderIsDirect: isDirect,
            fromPeer: true,
            tapTarget: .miniChat,
            duration: 10,
            reactionEffect: reactionEffect
        ))
    }
    func restoreCard(text:String,style:CardStyle,filename:String?,senderName:String?=nil,reactionEffect:String?=nil,fromPeer:Bool?=nil) {
        cardTimerTask?.cancel()
        cardTimerTask = nil
        cardRemaining = nil
        cardTimerStartedAt = nil
        generation[.card]=nil
        cardStyle=style
        resultFile=filename
        cardSpeakOverride=nil
        cardSenderName=senderName
        cardSenderPeerId=nil
        cardSenderIsDirect=false
        let isPeer = fromPeer ?? CardVisualPreset.isPeerContent(text: text, reactionEffect: reactionEffect, senderName: senderName)
        cardFromPeer=isPeer
        cardTapTarget = isPeer ? .miniChat : .none
        cardReactionEffect = reactionEffect
        card=text
    }
    func preview(_ effect: Effect) {
        act(Command(id: UUID(), kind: effect, text: effect == .card ? L("Привет. Это тестовая карточка \(CompanionBranding.name()).", "Hi! This is a test card from \(CompanionBranding.name()).") : nil, expiresAt: Date().timeIntervalSince1970 + 30))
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

    private var inboxWatchers: [InboxWatcher] = []
    private var inboxLastVersions: [String: InboxStamp] = [:]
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
        let count = version == inboxLastVersions[path] ? 0 : raw.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
        guard count > 0, count <= 4096,
              let packet = try? JSONDecoder().decode(Envelope.self, from: Data(raw.prefix(count))),
              packet.commands.count <= 4 else { return }
        inboxLastVersions[path] = version
        connection = LT("Готова к командам")
        for command in packet.commands where command.valid {
            let id = command.id.uuidString
            if !inboxSeen.contains(id) {
                inboxSeen = Array((inboxSeen + [id]).suffix(256))
                defaults.set(inboxSeen, forKey: seenKey)
                act(command, cardTarget: .dots) { [weak self] in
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

    func stopInboxWatchers() {
        for watcher in inboxWatchers { watcher.stop() }
        inboxWatchers.removeAll()
        inboxLastVersions.removeAll()
    }

    func poll() async {
        CompanionRuntime.ensureDefaultDir()
        stopInboxWatchers()
        let watchers = CompanionRuntime.inboxPaths.map { path in
            InboxWatcher(filePath: path) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.processInboxFile(at: path)
                }
            }
        }
        inboxWatchers = watchers
        for watcher in watchers { watcher.start() }
        await withTaskCancellationHandler {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_600_000_000_000)
            }
        } onCancel: {
            for watcher in watchers { watcher.stop() }
        }
    }
}

@MainActor
extension CompanionDelegate {
    func handleModernMCPCommand(_ command: Command) {
        switch command.kind {
        case .petSelect:
            guard let p = command.pet else { return }
            if p.random == true {
                let spec = CustomPetSpec.random()
                CustomPetStore.shared.save(spec, activate: true)
            } else if let id = p.id {
                CustomPetStore.shared.reload()
                CustomPetStore.shared.select(id: id.isEmpty ? nil : id)
            }
            if let s = p.skin, let skin = BotSkin(rawValue: s) {
                UserDefaults.standard.set(skin.rawValue, forKey: BotSkin.key)
                figure.skin = skin
            }
            if let e = p.eyeColor, let ec = BotEyeColor(rawValue: e) {
                UserDefaults.standard.set(ec.rawValue, forKey: BotEyeColor.key)
                figure.eyeColor = ec
            }
        case .shelfAdd:
            guard let s = command.shelf else { return }
            if let u = s.url, let url = URL(string: u) {
                _ = PetShelfStore.shared.addURL(url)
            } else if let txt = s.text {
                _ = PetShelfStore.shared.addText(txt)
            }
        case .petlink:
            guard let pl = command.petlink else { return }
            switch pl.action {
            case "message":
                if let txt = pl.text {
                    PetLinkManager.shared.sendChat(text: txt, toPeerId: pl.toPeerId)
                }
            case "reaction":
                PetLinkManager.shared.sendReaction(effect: pl.effect ?? "heart", caption: pl.text, toPeerId: pl.toPeerId)
            case "card":
                if let txt = pl.text {
                    let st = pl.style.flatMap(CardStyle.init(rawValue:)) ?? .note
                    PetLinkManager.shared.sendCard(title: pl.title, text: txt, style: st, speak: false, toPeerId: pl.toPeerId)
                }
            default:
                break
            }
        case .cleanMode:
            CleanModeManager.shared.start(seconds: command.cleanMode?.seconds ?? 30)
        case .portrait:
            guard let pr = command.portrait else { return }
            let store = LivePortraitStore.shared
            switch pr.action {
            case "create":
                if let path = pr.photoPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                   FileManager.default.fileExists(atPath: path) {
                    store.bakeNewPortrait(from: URL(fileURLWithPath: path), customName: pr.name, activateOnComplete: true)
                }
            case "select":
                if let id = pr.id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
                    store.selectPortrait(id: id, activate: true)
                } else if let name = pr.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                          let match = store.entries.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                    store.selectPortrait(id: match.id, activate: true)
                }
            case "emotion":
                if let id = pr.id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
                    store.selectPortrait(id: id, activate: true)
                } else if let name = pr.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                          let match = store.entries.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                    store.selectPortrait(id: match.id, activate: true)
                }
                if let em = pr.emotion, let rx = LivePortraitReaction.named(em) {
                    store.triggerReaction(rx)
                }
            case "enable":
                store.enabled = true
            case "disable":
                store.enabled = false
            default:
                break
            }
        default:
            break
        }
    }
}
