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
let quietCardsKey="quiet-cards-in-chatgpt"
let quietCallsKey="quiet-cards-on-calls"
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
func suppressPetCards(_ enabled:Bool, frontBundle:String?)->Bool {
    enabled && frontBundle==companionChatBundle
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
        var keyCode: UInt32 {
            switch self {
            case .openChat: return UInt32(kVK_ANSI_A)
            case .toggleVisibility: return UInt32(kVK_ANSI_H)
            case .toggleMicMute: return UInt32(kVK_ANSI_M)
            case .quickTimer: return UInt32(kVK_ANSI_T)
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
func makePetDock(face:CGRect,origin:CGPoint,screen:CGRect,neighbors:[CGRect],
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
func petPeekOffset(_ edge:PetEdge,_ tab:CGSize)->CGPoint {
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
extension PetDock {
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
        if flag {DispatchQueue.main.async(execute:finish)}
    }
}
struct EdgeSpritePose {
    let art:CGRect
    let angle:CGFloat
}
final class NativeEdgeCanvas:NSView {
    let sprite=CALayer()
    var generation=UUID()
    init(image:CGImage) {
        super.init(frame:.zero)
        wantsLayer=true
        layer?.masksToBounds=true
        sprite.bounds=CGRect(x:0,y:0,width:120,height:120)
        let imageLayer=CALayer()
        // Match the 1:1 square BotAssets geometry in AppKit coordinates.
        imageLayer.frame=CGRect(x:0,y:0,width:120,height:120)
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
struct PetPeekView:View {
    let side:PetEdge
    let width:CGFloat
    let height:CGFloat
    var skin:BotSkin = .obsidian
    var eyeColor:BotEyeColor = .ice
    var body:some View {
        let offset=petPeekOffset(side,CGSize(width:width,height:height))
        return OriginalNeutralFace(size:28,skin:skin,eyeColor:eyeColor)
            .rotationEffect(.radians(-side.peekAngle))
            .offset(x:offset.x,y:-offset.y)
            .frame(width:width,height:height)
            .clipped()
            .accessibilityLabel("Показать фигурку")
    }
}
final class PetPeekHost:NSHostingView<PetPeekView> {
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

