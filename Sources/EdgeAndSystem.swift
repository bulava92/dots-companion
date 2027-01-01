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


let companionChatBundle = "com.openai.codex"
let dotsIntegrationEnabledKey = "dots-integration-enabled"
let companionChatOpenModeKey = "companion-chat-open-mode"
let lidAwakeModuleEnabledKey = "module-lid-awake-enabled"
let magSafeModuleEnabledKey = "module-magsafe-enabled"
let macGatewayModuleEnabledKey = "module-mac-gateway-enabled"
let aiBrainModuleEnabledKey = "module-ai-brain-enabled"
let quietCardsKey="quiet-cards-in-chatgpt"
let quietCallsKey="quiet-cards-on-calls"
let clickToMuteMicKey="click-to-mute-mic-on-call"
let dndUntilKey="dnd-until-epoch"
let statusItemEnabledKey="show-menu-bar-icon"
let globalHotKeysEnabledKey="global-hotkeys-enabled"
let musicReactionEnabledKey="music-reaction-enabled"
let companionChatURLKey="companion-chat-url"
let defaultCompanionChatURL="https://chatgpt.com/"
let cardHistoryKey="card-history-v1"
let maxCardHistoryCount=10
let callBundleIdentifiers:Set<String> = [
    "us.zoom.xos",
    "com.apple.FaceTime",
    "com.microsoft.teams2",
    "com.microsoft.teams",
    "com.cisco.webexmeetingsapp"
]
func isDNDActive(until:Double, now:TimeInterval = Date().timeIntervalSince1970)->Bool {
    until < 0 || until > now
}
func isLowBatteryOnMac() -> Bool {
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return false }
    for ps in list {
        guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
              let state = desc[kIOPSPowerSourceStateKey] as? String,
              state == kIOPSBatteryPowerValue,
              let cur = desc[kIOPSCurrentCapacityKey] as? Int,
              let maxCap = desc[kIOPSMaxCapacityKey] as? Int, maxCap > 0 else { continue }
        if (cur * 100 / maxCap) <= 15 { return true }
    }
    return false
}
func isMicrophoneInUse()->Bool {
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
func shouldSuppressCards(quietChatGPT:Bool, quietCalls:Bool, dndUntil:Double, frontBundle:String?, callActive:Bool, now:TimeInterval = Date().timeIntervalSince1970)->Bool {
    if isDNDActive(until:dndUntil, now:now) { return true }
    if suppressPetCards(quietChatGPT, frontBundle:frontBundle) { return true }
    if quietCalls && callActive { return true }
    return false
}
enum CardChime:String,CaseIterable {
    case silent, pop, tink, glass, purr, ping, hero, submarine, bottle, blow, morse, frog, funk, basso
    static let key = "card-chime"
    static func selected(in defaults:UserDefaults = .standard)->Self {
        defaults.string(forKey:key).flatMap(Self.init(rawValue:)) ?? .silent
    }
    var title:String {
        switch self {
        case .silent: return LT("Без звука")
        case .pop: return LT("Щелчок")
        case .tink: return LT("Колокольчик")
        case .glass: return LT("Стекло")
        case .purr: return LT("Мурчание")
        case .ping: return LT("Сигнал")
        case .hero: return LT("Триумф")
        case .submarine: return LT("Глубина")
        case .bottle: return LT("Бутылочка")
        case .blow: return LT("Ветерок")
        case .morse: return LT("Морзе")
        case .frog: return LT("Квак")
        case .funk: return LT("Фанк")
        case .basso: return LT("Бас")
        }
    }
    var url:URL? {
        guard self != .silent else {return nil}
        return URL(fileURLWithPath:"/System/Library/Sounds",isDirectory:true)
            .appendingPathComponent(rawValue.capitalized).appendingPathExtension("aiff")
    }
}
func suppressPetCards(_ enabled:Bool, frontBundle:String?)->Bool {
    enabled && frontBundle==companionChatBundle
}
enum CompanionChatOpenMode: String, CaseIterable, Identifiable {
    case app
    case browser

    var id: String { rawValue }
    var title: String {
        switch self {
        case .app: return LT("Приложение")
        case .browser: return LT("Сайт (браузер)")
        }
    }
}

enum CompanionModulePrefs {
    static func bool(forKey key: String, defaultValue: Bool = true, in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) == nil ? defaultValue : defaults.bool(forKey: key)
    }

    static var dotsEnabled: Bool {
        get { bool(forKey: dotsIntegrationEnabledKey, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: dotsIntegrationEnabledKey) }
    }

    static var chatOpenMode: CompanionChatOpenMode {
        get {
            UserDefaults.standard.string(forKey: companionChatOpenModeKey)
                .flatMap(CompanionChatOpenMode.init(rawValue:)) ?? .app
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: companionChatOpenModeKey) }
    }

    static var lidAwakeEnabled: Bool {
        get { bool(forKey: lidAwakeModuleEnabledKey, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: lidAwakeModuleEnabledKey) }
    }

    static var magSafeEnabled: Bool {
        get { bool(forKey: magSafeModuleEnabledKey, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: magSafeModuleEnabledKey) }
    }

    static var macGatewayEnabled: Bool {
        get { bool(forKey: macGatewayModuleEnabledKey, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: macGatewayModuleEnabledKey) }
    }

    static var aiBrainEnabled: Bool {
        get { bool(forKey: aiBrainModuleEnabledKey, defaultValue: true) }
        set { UserDefaults.standard.set(newValue, forKey: aiBrainModuleEnabledKey) }
    }
}

func companionChatURL(defaults: UserDefaults = .standard) -> URL? {
    if let raw = defaults.string(forKey: companionChatURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
       !raw.isEmpty,
       let url = URL(string: raw),
       let scheme = url.scheme?.lowercased(),
       scheme == "https" || scheme == "http" {
        return url
    }
    return URL(string: defaultCompanionChatURL)
}
func opensChat(clickCount: Int, dragged: Bool, releasedOnFace: Bool, docked: Bool = false) -> Bool {
    !dragged && releasedOnFace && (docked ? clickCount == 1 : clickCount == 2)
}

@MainActor final class GlobalHotKeyManager {
    enum Action: UInt32, CaseIterable {
        case openChat = 1
        case toggleVisibility = 2
        case toggleMicMute = 3
        case quickTimer = 4
        case aiQuickAsk = 5
        case aiExplainSelection = 6
        case aiVoiceInput = 7
        case pinClipboard = 8
        case dictate = 9
        var defaultKeyCode: UInt32? {
            switch self {
            case .openChat: return UInt32(kVK_ANSI_A)
            case .toggleVisibility: return UInt32(kVK_ANSI_H)
            case .toggleMicMute: return UInt32(kVK_ANSI_M)
            case .quickTimer: return UInt32(kVK_ANSI_T)
            case .aiQuickAsk: return UInt32(kVK_Space)
            case .aiExplainSelection: return UInt32(kVK_ANSI_E)
            case .aiVoiceInput: return UInt32(kVK_ANSI_V)
            case .pinClipboard: return nil
            case .dictate: return UInt32(kVK_ANSI_D)
            }
        }
        var defaultModifiers: UInt32 { UInt32(controlKey | optionKey) }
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
        let store = HotKeyStore.shared
        var seenCombos: Set<HotKeyCombo> = []
        for action in Action.allCases {
            guard let combo = store.combo(for: action), seenCombos.insert(combo).inserted else { continue }
            var ref: EventHotKeyRef?
            let hkID = EventHotKeyID(signature: signature, id: action.rawValue)
            if RegisterEventHotKey(combo.keyCode, combo.modifiers, hkID, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref {
                hotKeyRefs.append(ref)
            }
        }
        isRegistered = true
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

enum PetEdge:CaseIterable {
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
struct PetDock {
    static let peekDepth:CGFloat = 30
    static let peekBreadth:CGFloat = 50
    static let peekArtSize:CGFloat = 40
    static let peekCenterInset:CGFloat = 6
    let side:PetEdge
    let screen:CGRect
    let openOrigin:CGPoint
    let tuckedOrigin:CGPoint
    let openFace:CGRect
    let visiblePeek:CGRect
    var tabFrame:CGRect {
        let w:CGFloat=side.vertical ? Self.peekDepth : Self.peekBreadth
        let h:CGFloat=side.vertical ? Self.peekBreadth : Self.peekDepth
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
func makePetDock(face:CGRect,origin:CGPoint,screen:CGRect,neighbors:[CGRect],
                         physicalScreen:CGRect?=nil,pointer:CGPoint?=nil,forceSide:PetEdge?=nil,isPortrait:Bool=false)->PetDock? {
    let physical=physicalScreen ?? screen
    guard face.width>35,face.height>35,screen.width>face.width+20,screen.height>face.height+20 else {return nil}
    let center=CGPoint(x:face.midX,y:face.midY)
    let expanded=physical.insetBy(dx:-1,dy:-1)
    guard expanded.contains(center) || (pointer.map{expanded.contains($0)} ?? false) else {return nil}
    let side:PetEdge
    if let forced = forceSide {
        side = forced
    } else {
        // Dock only when more than 10% of the companion is dragged past a screen edge.
        let candidates=PetEdge.allCases.filter{
            let span = $0.vertical ? face.width : face.height
            return $0.gap(from:face,inside:screen) < -span * 0.10
        }
        guard let touched=candidates.min(by:{$0.gap(from:face,inside:screen)<$1.gap(from:face,inside:screen)}) else {return nil}
        side = touched
    }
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
    let span = side.vertical ? face.width : face.height
    let visible: CGFloat
    if isPortrait {
        let pad = span * 0.105
        visible = pad + min(34, max(22, (span - 2 * pad) * 0.44))
    } else {
        visible = min(32, max(22, span * 0.32))
    }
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
func petPeekOffset(_ edge:PetEdge,_ tab:CGSize)->CGPoint {
    // Rotate the exact bottom crop, including its peek center inset adjustment.
    let depth=edge.vertical ? tab.width : tab.height
    let d=PetDock.peekCenterInset-depth/2
    switch edge {
    case .bottom:return CGPoint(x:0,y:d)
    case .left:return CGPoint(x:d,y:0)
    case .right:return CGPoint(x:-d,y:0)
    case .top:return CGPoint(x:0,y:-d)
    }
}
extension PetDock {
    var peekArt:CGRect {
        let tab=tabFrame, offset=petPeekOffset(side,tab.size), sz=Self.peekArtSize
        return CGRect(x:tab.midX+offset.x-sz/2,y:tab.midY+offset.y-sz/2,width:sz,height:sz)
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
func shouldTuckPet(dock:PetDock,peek:CGRect,pointer:CGPoint,hasCard:Bool)->Bool {
    let hover=peek.union(dock.openFace).insetBy(dx:-5,dy:-6).intersection(dock.screen)
    return !hasCard && !hover.contains(pointer)
}
func edgeSpritePosition(_ art:CGRect,in viewport:CGRect)->CGPoint {
    CGPoint(x:art.midX-viewport.minX,y:art.midY-viewport.minY)
}
func edgeSpriteScreenRect(position:CGPoint,scale:CGFloat,viewport:CGRect)->CGRect {
    let size=scale*120
    return CGRect(x:viewport.minX+position.x-size/2,y:viewport.minY+position.y-size/2,width:size,height:size)
}
final class EdgeSlideCompletion:NSObject,CAAnimationDelegate {
    let finish:()->Void
    init(_ finish:@escaping ()->Void) {self.finish=finish}
    func animationDidStop(_ anim:CAAnimation,finished flag:Bool) {
        DispatchQueue.main.async(execute:finish)
    }
}
struct EdgeSpritePose {
    let art:CGRect
    let angle:CGFloat
}
final class NativeEdgeCanvas:NSView {
    let sprite=CALayer()
    private let imageLayer=CALayer()
    var generation=UUID()
    init(image:CGImage, overscan:CGFloat = Bot3DScene.viewportOverscan) {
        super.init(frame:.zero)
        wantsLayer=true
        layer?.masksToBounds=true
        sprite.bounds=CGRect(x:0,y:0,width:120,height:120)
        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .linear
        imageLayer.minificationFilter = .trilinear
        setImage(image, overscan: overscan)
        sprite.addSublayer(imageLayer)
        layer?.addSublayer(sprite)
    }
    func setImage(_ image:CGImage, overscan:CGFloat) {
        let side = 120.0 * overscan
        let off = (120.0 - side) * 0.5
        CATransaction.begin();CATransaction.setDisableActions(true)
        imageLayer.frame=CGRect(x:off,y:off,width:side,height:side)
        imageLayer.contents=image
        CATransaction.commit()
    }
    required init?(coder:NSCoder) {nil}
    func prepare(at rect:CGRect,viewport:CGRect,angle:CGFloat) {
        sprite.removeAllAnimations()
        let pos=edgeSpritePosition(rect,in:viewport)
        let scale=rect.width/120
        CATransaction.begin();CATransaction.setDisableActions(true)
        sprite.position=pos
        sprite.transform=CATransform3DScale(CATransform3DMakeRotation(angle,0,0,1),scale,scale,1)
        CATransaction.commit()
    }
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
struct PetPeekView:View {
    let side:PetEdge
    let width:CGFloat
    let height:CGFloat
    var skin:BotSkin = .obsidian
    var eyeColor:BotEyeColor = .ice
    var nightDim:Bool = false
    var body:some View {
        let offset=petPeekOffset(side,CGSize(width:width,height:height))
        return OriginalNeutralFace(size:PetDock.peekArtSize,skin:skin,eyeColor:eyeColor,nightDim:nightDim)
            .rotationEffect(.radians(-side.peekAngle))
            .offset(x:offset.x,y:-offset.y)
            .frame(width:width,height:height)
            .clipped()
            .accessibilityLabel(LT("Показать фигурку"))
    }
}
@MainActor
private final class EdgeSlideRuntime {
    static let shared = EdgeSlideRuntime()
    var timer: Timer?
    var active: Bool = false

    func stop() {
        timer?.invalidate()
        timer = nil
        active = false
    }
}

struct LivePetPeekView:View {
    @ObservedObject var app:Companion
    let side:PetEdge
    let width:CGFloat
    let height:CGFloat
    var body:some View {
        PetPeekView(
            side:side,
            width:width,
            height:height,
            skin:app.skin,
            eyeColor:app.effectiveEyeColor,
            nightDim:app.nightVisorActive
        )
    }
}
final class PetPeekHost:NSHostingView<LivePetPeekView> {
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

extension CompanionDelegate {
    func cancelPendingEdgeTuck() {
        edgeTuckWorkItem?.cancel()
        edgeTuckWorkItem = nil
    }

    func styleEdgePeek(_ dock:PetDock,alpha:CGFloat) {
        let rect=dock.tabFrame
        let peek=edgePeekWindow ?? FloatingFigure(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        let fsHidden = SmartBehaviorRuntime.shared.hiddenForFullscreenVideo
        peek.isOpaque=false;peek.backgroundColor = .clear;peek.hasShadow=false;peek.hidesOnDeactivate=false
        peek.ignoresMouseEvents=fsHidden;peek.level = .petOverlay
        peek.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        let reuseExisting = (peek.contentView is PetPeekHost) && edgePeekSide == dock.side && peek.frame.size == rect.size
        if !reuseExisting {
            let view=PetPeekHost(rootView:LivePetPeekView(app:figure,side:dock.side,width:rect.width,height:rect.height))
            view.reveal={ [weak self] in
                self?.moveDock(tucked:false,animated:true)
                self?.updateTracking()
            }
            view.showContextMenu={ [weak self] event,host in self?.showPetMenu(event,at:host) }
            peek.contentView=view
            edgePeekSide=dock.side
        }
        peek.setFrame(rect,display:true)
        peek.contentView?.layoutSubtreeIfNeeded()
        peek.displayIfNeeded()
        peek.alphaValue=fsHidden ? 0 : alpha
        edgePeekWindow=peek
        peek.orderFrontRegardless()
    }

    var isEdgeSliding: Bool { edgeMotion != nil || EdgeSlideRuntime.shared.active }

    func updatePortraitEdgeMask(panel p: NSPanel, dock: PetDock?) {
        guard let host = p.contentView else { return }
        host.wantsLayer = true
        guard let dock, let layer = host.layer else {
            host.layer?.mask = nil
            return
        }
        let winRect = p.convertFromScreen(dock.screen)
        let localRect = host.convert(winRect, from: nil)
        let mask = layer.mask ?? CALayer()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        mask.backgroundColor = NSColor.black.cgColor
        mask.frame = localRect
        layer.mask = mask
        CATransaction.commit()
    }

    func clearEdgeMotion() {
        cancelPendingEdgeTuck()
        EdgeSlideRuntime.shared.stop()
        edgeMotion=nil
        if let canvas = edgeMotionWindow?.contentView as? NativeEdgeCanvas {
            canvas.generation = UUID()
            canvas.sprite.removeAllAnimations()
        }
        edgeMotionWindow?.orderOut(nil)
        edgeMotionViewport=nil;edgeMotionStart=nil
    }

    func moveDock(tucked:Bool,animated:Bool) {
        guard let p=panel,let dock=edgeDock else {return}
        cancelPendingEdgeTuck()
        if LivePortraitStore.shared.expectsPortraitOnScreen {
            stopAmbient()
            clearEdgeMotion()
            edgePeekWindow?.orderOut(nil)
            edgePeekWindow?.ignoresMouseEvents = true
            isTucked = tucked
            let fsHidden = SmartBehaviorRuntime.shared.hiddenForFullscreenVideo
            p.alphaValue = fsHidden ? 0 : 1
            p.ignoresMouseEvents = fsHidden
            let fromOrigin = p.frame.origin
            let toOrigin = tucked ? dock.tuckedOrigin : dock.openOrigin
            let finishPortraitSlide: @MainActor () -> Void = { [weak self, weak p] in
                guard let self, let p else { return }
                EdgeSlideRuntime.shared.stop()
                self.placing = true
                p.setFrameOrigin(toOrigin)
                self.placing = false
                self.updatePortraitEdgeMask(panel: p, dock: tucked ? dock : nil)
                let hiddenNow = SmartBehaviorRuntime.shared.hiddenForFullscreenVideo
                p.alphaValue = hiddenNow ? 0 : 1
                p.ignoresMouseEvents = hiddenNow
                self.alignPomodoroHUD(animated: false)
                self.alignQuickTimerHUD(fastMove: false)
                self.updateTracking()
                if !tucked { DispatchQueue.main.async { [weak self] in self?.restartAmbient() } }
            }
            guard animated, !fsHidden, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                  hypot(toOrigin.x - fromOrigin.x, toOrigin.y - fromOrigin.y) > 0.5 else {
                finishPortraitSlide()
                return
            }
            let duration: CFTimeInterval = tucked ? 0.22 : 0.20
            let startedAt = CACurrentMediaTime()
            EdgeSlideRuntime.shared.active = true
            updatePortraitEdgeMask(panel: p, dock: dock)
            let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self, weak p] _ in
                Task { @MainActor [weak self, weak p] in
                    guard let self, let p, EdgeSlideRuntime.shared.active else { return }
                    let raw = min(1.0, max(0.0, (CACurrentMediaTime() - startedAt) / duration))
                    let eased: CGFloat = tucked
                        ? CGFloat(raw * raw * (3.0 - 2.0 * raw))
                        : CGFloat(1.0 - pow(1.0 - raw, 3.0))
                    let cur = CGPoint(
                        x: fromOrigin.x + (toOrigin.x - fromOrigin.x) * eased,
                        y: fromOrigin.y + (toOrigin.y - fromOrigin.y) * eased
                    )
                    self.placing = true
                    p.setFrameOrigin(cur)
                    self.placing = false
                    self.updatePortraitEdgeMask(panel: p, dock: dock)
                    self.alignPomodoroHUD(animated: false)
                    self.alignQuickTimerHUD(fastMove: true)
                    if raw >= 1.0 { finishPortraitSlide() }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            EdgeSlideRuntime.shared.timer = timer
            return
        }
        let interrupted=edgeMotionViewport.flatMap { viewport in
            (edgeMotionWindow?.contentView as? NativeEdgeCanvas)?.currentPose(viewport:viewport)
        }
        let live=isTucked ? (dx:CGFloat(0),dy:CGFloat(0),angle:CGFloat(0)) : ambientFaceOffset()
        let resting=isTucked ? dock.peekArt : (avatarFrame() ?? dock.openFace)
        let pose=interrupted ?? edgeMotionStart ?? EdgeSpritePose(art:resting.offsetBy(dx:live.dx,dy:live.dy),
                                                                   angle:isTucked ? dock.side.peekAngle : live.angle)
        stopAmbient()
        let start=pose.art,end=tucked ? dock.peekArt : dock.openFace
        let angleEnd:CGFloat=tucked ? dock.side.peekAngle : 0
        clearEdgeMotion()
        isTucked=tucked
        alignPomodoroHUD(animated: animated)
        let settle={ [weak self,weak p] in
            guard let self,let p else {return}
            let fsHidden = SmartBehaviorRuntime.shared.hiddenForFullscreenVideo
            p.setFrameOrigin(dock.openOrigin)
            if tucked {
                self.styleEdgePeek(dock,alpha:1)
                p.alphaValue=0
                p.ignoresMouseEvents=true
            } else {
                self.edgePeekWindow?.orderOut(nil)
                self.edgePeekWindow?.ignoresMouseEvents=true
                p.alphaValue=fsHidden ? 0 : 1
                p.ignoresMouseEvents=fsHidden
                p.displayIfNeeded()
                self.updateTracking()
                DispatchQueue.main.async { [weak self] in self?.restartAmbient() }
            }
            self.alignPomodoroHUD(animated: false)
            self.alignQuickTimerHUD(fastMove: false)
        }
        let viewport=dock.animationViewport(from:start)
        let currentSkinImage = Bot3DSnapshot.render(
            pose: Bot3DPose(mood: .neutral(blink: 0, lookX: 0, lookY: 0, sly: 0.35), skin: figure.skin, eyeColor: figure.effectiveEyeColor, nightDim: figure.nightVisorActive),
            side: 384
        ) ?? OriginalNeutralFace.picture
        guard animated,!SmartBehaviorRuntime.shared.hiddenForFullscreenVideo,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              !viewport.isEmpty,start != end,let image=currentSkinImage else {settle();return}
        let window=edgeMotionWindow ?? FloatingFigure(contentRect:viewport,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window.isOpaque=false;window.backgroundColor = .clear;window.hasShadow=false
        window.hidesOnDeactivate=false;window.ignoresMouseEvents=true;window.level = .petOverlay
        window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        let canvas=(window.contentView as? NativeEdgeCanvas) ?? NativeEdgeCanvas(image:image, overscan:Bot3DScene.viewportOverscan)
        canvas.setImage(image, overscan: Bot3DScene.viewportOverscan)
        if window.contentView !== canvas {window.contentView=canvas}
        window.setFrame(viewport,display:false)
        canvas.prepare(at:start,viewport:viewport,angle:pose.angle)
        window.orderFrontRegardless()
        CATransaction.flush()
        edgeMotionWindow=window;edgeMotionViewport=viewport;edgeMotionStart=pose
        let duration:TimeInterval=tucked ? 0.20 : 0.18
        let generation=UUID()
        canvas.generation=generation
        let finishAnimation: @MainActor () -> Void = { [weak self,weak window,weak canvas] in
            guard let self,let canvas,canvas.generation==generation,self.edgeMotion != nil else {return}
            self.edgeMotion=nil;self.edgeMotionViewport=nil;self.edgeMotionStart=nil
            settle()
            CATransaction.flush()
            DispatchQueue.main.async { [weak window,weak canvas] in
                guard let canvas,canvas.generation==generation else {return}
                window?.orderOut(nil)
            }
            self.updateTracking()
        }
        let completion=EdgeSlideCompletion(finishAnimation)
        edgeMotion=completion
        edgePeekWindow?.orderOut(nil);p.alphaValue=0;p.ignoresMouseEvents=true
        canvas.animate(from:start,to:end,viewport:viewport,duration:duration,tucked:tucked,angleFrom:pose.angle,angleTo:angleEnd,completion:completion)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.08) { finishAnimation() }
    }

    func undock(restore:Bool) {
        clearEdgeMotion()
        edgePeekWindow?.orderOut(nil)
        edgePeekWindow?.ignoresMouseEvents=true
        let fsHidden = SmartBehaviorRuntime.shared.hiddenForFullscreenVideo
        if let p=panel {
            updatePortraitEdgeMask(panel: p, dock: nil)
            p.alphaValue=fsHidden ? 0 : 1
            p.ignoresMouseEvents=fsHidden
            if restore,let dock=edgeDock {p.setFrameOrigin(dock.openOrigin)}
        }
        let wasTucked=isTucked
        edgeDock=nil;isTucked=false;edgeArmed=false
        if wasTucked {restartAmbient()}
        alignPomodoroHUD()
        alignQuickTimerHUD()
        updateTracking()
    }

    func trackEdge(_ pointer:CGPoint) {
        guard let dock=edgeDock else { cancelPendingEdgeTuck(); return }
        guard !isEdgeSliding else { return }
        let rawPeek = LivePortraitStore.shared.isActiveOnScreen ? dock.visiblePeek : dock.tabFrame
        let peek=rawPeek.insetBy(dx:-5,dy:-5).intersection(dock.screen)
        if isTucked {
            cancelPendingEdgeTuck()
            if !peek.contains(pointer) { edgeArmed = true }
            else if edgeArmed { moveDock(tucked:false,animated:true) }
            return
        }
        if shouldTuckPet(dock:dock,peek:peek,pointer:pointer,hasCard:figure.card != nil) {
            if edgeTuckWorkItem == nil {
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.edgeTuckWorkItem = nil
                    guard !self.interacting, !self.isEdgeSliding, !self.isTucked,
                          let currentDock = self.edgeDock else { return }
                    let currentRaw = LivePortraitStore.shared.isActiveOnScreen ? currentDock.visiblePeek : currentDock.tabFrame
                    let currentPeek = currentRaw.insetBy(dx:-5,dy:-5).intersection(currentDock.screen)
                    if shouldTuckPet(dock:currentDock,peek:currentPeek,pointer:NSEvent.mouseLocation,hasCard:self.figure.card != nil) {
                        self.edgeArmed = true
                        self.moveDock(tucked:true,animated:true)
                    }
                }
                edgeTuckWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
            }
        } else {
            cancelPendingEdgeTuck()
        }
    }
}

