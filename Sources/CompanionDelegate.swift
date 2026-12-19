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


@MainActor final class CompanionDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let figure = Companion()
    let systemUtilities = SystemUtilitiesStore()
    let pomodoroIntegration = PomodoroIntegrationController()
    let healthMonitor = SystemHealthMonitor()
    var controlCenter: ControlCenterWindowController?
    var petChatWindow: PetChatWindowController?
    var panel: FloatingFigure?
    var receiver: Task<Void, Never>?
    var blinkLoop: Task<Void, Never>?
    var swayLoop: Task<Void, Never>?
    var mouseTimer: DispatchSourceTimer?
    var bubble: FloatingFigure?
    var pomodoroWindow: FloatingFigure?
    private var pomodoroHost: NSHostingView<PomodoroHUDView>?
    var cardToken: AnyCancellable?
    var workingToken: AnyCancellable?
    struct CardSnapshot: Codable, Equatable {
        let id: UUID; let text: String; let style: CardStyle; let filename: String?; let at: Date
        let senderName: String?; let reactionEffect: String?; let fromPeer: Bool?
        init(id: UUID = UUID(), text: String, style: CardStyle, filename: String?, at: Date = Date(), senderName: String? = nil, reactionEffect: String? = nil, fromPeer: Bool? = nil) {
            self.id = id; self.text = text; self.style = style; self.filename = filename; self.at = at; self.senderName = senderName; self.reactionEffect = reactionEffect; self.fromPeer = fromPeer
        }
    }
    var cardHistory: [CardSnapshot] = []
    var lastPresentedCard: CardSnapshot? {
        get { cardHistory.first }
        set {
            if let value = newValue {
                recordCard(value, persist: false)
            } else {
                cardHistory.removeAll()
            }
        }
    }
    var restoringLastCard=false
    var manualCardVisible=false
    var cardRenderRevision=0
    private var chimePlayer:NSSound?
    var statusItem:NSStatusItem?
    var statusMenu:NSMenu?
    var hotKeys:GlobalHotKeyManager?
    var hoverPasteHotKey: HoverPasteHotKey?
    var shelfController: PetShelfWindowController?
    var aiQuickAskController: AIQuickAskWindowController?
    private var dropHoldTimer: Task<Void, Never>?
    private var dndTimer:Timer?
    private var petDetector = PetGestureDetector()
    private var hoverCandidate: (onFace: Bool, since: TimeInterval)?
    private var lastPointerLocation: CGPoint = .zero
    private var lastPointerMovedAt: TimeInterval = 0
    private var lastTrackingTick: TimeInterval = 0
    private var idleEyeTarget: CGPoint = .zero
    private var idleEyeNextAt: TimeInterval = 0
    private var idleEyeGlancing = false
    private var lastDragSample: (point: CGPoint, time: TimeInterval)?
    private var dragTiltDecay: Task<Void, Never>?
    var dragOrigin: (pointer:CGPoint,window:CGPoint)?
    var regions: [String:CGRect] = [:]
    var interacting = false
    var figureClickCount = 0
    var figureDragged = false
    var edgeDock:PetDock?
    var edgePeekWindow:FloatingFigure?
    var edgePeekSide:PetEdge?
    var edgeTuckWorkItem:DispatchWorkItem?
    var isTucked=false
    private var ambientUp:CGFloat?
    private var ambientRunning=false
    var screenLocked=false
    var edgeArmed=false
    var edgeMotion:EdgeSlideCompletion?
    var edgeMotionWindow:FloatingFigure?
    var edgeMotionViewport:CGRect?
    var edgeMotionStart:EdgeSpritePose?
    private let edgePreference="tuck-at-screen-edge"
    var placing = false
    static let sizes = [36.0,66.0,96.0,126.0,156.0,192.0]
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
        let lp = LivePortraitStore.shared.isActiveOnScreen
            || (LivePortraitStore.shared.enabled && LivePortraitStore.shared.activeEntry != nil)
        let sz = CGFloat(lp ? LivePortraitStore.shared.portraitSize : figure.size)
        let trailing: CGFloat = lp ? 20 : 83
        let bottom: CGFloat = lp ? 16 : 35
        if let point=UserDefaults.standard.string(forKey:"figure-origin-v3") {
            var origin=NSPointFromString(point)
            let face=NSPoint(x:origin.x+p.frame.width-trailing-sz/2,y:origin.y+bottom+sz/2)
            if let target=NSScreen.screens.first(where:{$0.visibleFrame.contains(face)}) {
                let b=target.visibleFrame
                let minX=origin.x+p.frame.width-trailing-sz, minY=origin.y+bottom
                origin.x += min(max(minX, b.minX), max(b.minX, b.maxX-sz)) - minX
                origin.y += min(max(minY, b.minY), max(b.minY, b.maxY-sz)) - minY
                p.setFrameOrigin(origin); return
            }
        }
        let r=screen.visibleFrame
        p.setFrameOrigin(NSPoint(x:r.maxX-(p.frame.width-trailing)-16,y:r.minY+12-bottom))
    }
    func region(at screenPoint: CGPoint) -> String? {
        guard let p=panel else { return nil }
        let point=CGPoint(x:screenPoint.x-p.frame.minX,y:p.frame.maxY-screenPoint.y)
        if let face=regions["face"] {
            let rx = max(20, max(figure.size, face.width) * 0.46)
            let ry = max(22, max(figure.size, face.height) * 0.48)
            let nx = (point.x - face.midX) / rx
            let ny = (point.y - face.midY) / ry
            if nx * nx + ny * ny <= 1.0 { return "face" }
        }
        return nil
    }
    func updateRegions(_ r:[String:CGRect]) {
        let old=regions["face"]
        regions=r
        let changed: Bool
        if let old, let cur = r["face"] {
            changed = abs(old.minX - cur.minX) > 2 || abs(old.minY - cur.minY) > 2 || abs(old.width - cur.width) > 2 || abs(old.height - cur.height) > 2
        } else {
            changed = old != r["face"]
        }
        if changed {
            restartAmbient()
            alignBubble()
        }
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
            anim.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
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
    func ambientFaceOffset()->(dx:CGFloat,dy:CGFloat,angle:CGFloat) {
        guard ambientRunning,let g=ambientGeometry(),let pres=g.layer.presentation() else {return (0,0,0)}
        let v=CGPoint(x:g.center.x-g.anchor.x,y:g.center.y-g.anchor.y)
        let m=pres.transform
        let w=applyTransform(m,v)
        return (w.x-v.x,(w.y-v.y)*g.up,CGFloat(atan2(m.m12,m.m11))*g.up)
    }
    func windowDidChangeOcclusionState(_ notification:Notification) {
        guard notification.object as? NSWindow === panel else {return}
        if ambientAllowed != ambientRunning {
            if ambientAllowed { restartAmbient() } else { stopAmbient() }
        }
    }
    @objc private func ensureOverlayOnScreen(_ note:Notification? = nil) {
        guard figure.active, !screenLocked, let p = panel else { return }
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]; p.level = .petOverlay
        if !p.isVisible || !p.isOnActiveSpace { p.orderFrontRegardless() }
    }
    @objc private func screenLockChanged(_ note:Notification) {
        screenLocked = note.name.rawValue == "com.apple.screenIsLocked" || note.name == NSWorkspace.screensDidSleepNotification
        restartAmbient()
        if screenLocked { stopMouseTracking() } else {
            ensureOverlayOnScreen()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.ensureOverlayOnScreen() }
            if panel?.isVisible == true { startMouseTracking(); updateTracking() }
        }
    }
    @objc private func motionPreferenceChanged(_ note:Notification) { restartAmbient() }
    func updateTracking() {
        if RunLoop.current.currentMode == .eventTracking || DotsScrollCoordinator.scrolling || PetFlingPhysics.shared.isFlinging { refreshPanelHitTestingNow(); return }
        guard let p=panel,p.isVisible,!interacting,!screenLocked else {
            hoverPasteHotKey?.setArmed(false)
            return
        }
        let pointer=NSEvent.mouseLocation
        (bubble?.contentView as? CardHost)?.trackPointer(pointer)
        trackEdge(pointer)
        let now = ProcessInfo.processInfo.systemUptime
        let dt = lastTrackingTick > 0 ? min(0.04, max(0.005, now - lastTrackingTick)) : 0.02
        lastTrackingTick = now
        if hypot(pointer.x - lastPointerLocation.x, pointer.y - lastPointerLocation.y) > 0.5 {
            lastPointerLocation = pointer
            lastPointerMovedAt = now
        }
        let pointerRecentlyMoved = (now - lastPointerMovedAt) < 0.60
        let portraitTucked = isTucked && LivePortraitStore.shared.isActiveOnScreen
        let onFace = !isEdgeSliding && (!isTucked || (portraitTucked && (edgeDock?.screen.contains(pointer) ?? false))) && region(at:pointer) == "face"
        if figure.hoveringFace != onFace {
            if let cand = hoverCandidate, cand.onFace == onFace {
                if now - cand.since >= 0.09 {
                    figure.hoveringFace = onFace
                    hoverCandidate = nil
                }
            } else {
                hoverCandidate = (onFace, now)
            }
        } else {
            hoverCandidate = nil
        }
        let gazeFrozen = isEdgeSliding || (isTucked && !portraitTucked) || figure.musicVisible
        let isAnimating = figure.originalMotionBusy || figure.signature != nil || figure.petHearts || figure.stillExpression != nil
        let faceRect = avatarFrame()
        if !gazeFrozen, let face = faceRect {
            let dx = Double(pointer.x - face.midX)
            let dy = Double(face.midY - pointer.y)
            let dist = hypot(dx, dy)
            // Scale gaze radius with mascot size: 260 pt on Tiny (36 pt) -> 560 pt on Huge (156 pt)
            let radius = 170.0 + figure.size * 2.5
            let inner = radius * 0.5
            let fastRadius = radius + 20.0
            let petRadius = max(Double(face.width) * 0.9, 68.0)
            let headTargetX: Double
            let headTargetY: Double
            let eyeTargetX: Double
            let eyeTargetY: Double
            let gazeOn = SmartBehaviorPrefs.gazeTracking
            let gazeEverywhere = SmartBehaviorPrefs.gazeFollowEverywhere
            let pointerStillFor = now - lastPointerMovedAt
            let pointerDrivingGaze = gazeOn && (gazeEverywhere || dist <= radius) && (pointerStillFor < 1.8 || pointerRecentlyMoved)
            if pointerDrivingGaze {
                idleEyeTarget = .zero
                idleEyeGlancing = false
                idleEyeNextAt = now + Double.random(in: 8.0...15.0)
                let rawX: Double
                let rawY: Double
                if gazeEverywhere {
                    // Real 3D spherical projection onto a virtual screen at depth D so far corners
                    // keep true angular tracking without saturating into (+/-1, +/-1).
                    let depth = max(220.0, Double(face.width) * 2.6)
                    let denom = hypot(dist, depth)
                    rawX = dx / denom
                    rawY = dy / denom
                } else {
                    let u = max(0.0, min(1.0, (dist - inner) / (radius - inner)))
                    let falloff = 1.0 - u * u * (3.0 - 2.0 * u)
                    let depth = max(65.0, Double(face.width) * 0.85)
                    let denom = hypot(dist, depth)
                    rawX = (dx / denom) * falloff
                    rawY = (dy / denom) * falloff
                }
                headTargetX = rawX
                headTargetY = rawY
                // Eyes lead gently ahead of head rotation for lively glance feel
                eyeTargetX = max(-1.0, min(1.0, rawX * 1.12))
                eyeTargetY = max(-1.0, min(1.0, rawY * 1.12))
            } else {
                // Idle eye saccades when pointer isn't actively driving gaze
                if !isAnimating && !figure.lowBattery {
                    if idleEyeNextAt == 0 {
                        idleEyeNextAt = now + Double.random(in: 6.0...12.0)
                    } else if now >= idleEyeNextAt {
                        if idleEyeGlancing && Double.random(in: 0...1) < 0.78 {
                            idleEyeTarget = .zero
                            idleEyeGlancing = false
                            idleEyeNextAt = now + Double.random(in: 10.0...18.0)
                        } else {
                            let spots: [CGPoint] = [
                                CGPoint(x: -0.62, y: 0.05),
                                CGPoint(x: 0.62, y: 0.05),
                                CGPoint(x: -0.46, y: -0.40),
                                CGPoint(x: 0.46, y: -0.40),
                                CGPoint(x: -0.42, y: 0.34),
                                CGPoint(x: 0.42, y: 0.34),
                                CGPoint(x: 0.10, y: -0.46)
                            ]
                            idleEyeTarget = spots.randomElement() ?? .zero
                            idleEyeGlancing = true
                            idleEyeNextAt = now + Double.random(in: 2.2...4.0)
                        }
                    }
                } else {
                    idleEyeTarget = .zero
                    idleEyeGlancing = false
                }
                eyeTargetX = Double(idleEyeTarget.x)
                eyeTargetY = Double(idleEyeTarget.y)
                headTargetX = eyeTargetX * 0.24
                headTargetY = eyeTargetY * 0.24
            }
            let headAlpha = 1.0 - exp(-dt * 11.5)
            let eyeAlpha = 1.0 - exp(-dt * 24.0)
            let curHead = figure.gaze.look
            let curEye = figure.gaze.eyeLook
            let nextHX = Double(curHead.x) + (headTargetX - Double(curHead.x)) * headAlpha
            let nextHY = Double(curHead.y) + (headTargetY - Double(curHead.y)) * headAlpha
            let finalHX = abs(headTargetX - nextHX) < 0.003 ? headTargetX : nextHX
            let finalHY = abs(headTargetY - nextHY) < 0.003 ? headTargetY : nextHY
            let nextEX = Double(curEye.x) + (eyeTargetX - Double(curEye.x)) * eyeAlpha
            let nextEY = Double(curEye.y) + (eyeTargetY - Double(curEye.y)) * eyeAlpha
            let finalEX = abs(eyeTargetX - nextEX) < 0.003 ? eyeTargetX : nextEX
            let finalEY = abs(eyeTargetY - nextEY) < 0.003 ? eyeTargetY : nextEY
            let nextHead = CGPoint(x: finalHX, y: finalHY)
            let nextEye = CGPoint(x: finalEX, y: finalEY)
            let snapped = (finalHX == headTargetX && Double(curHead.x) != headTargetX) ||
                (finalHY == headTargetY && Double(curHead.y) != headTargetY) ||
                (finalEX == eyeTargetX && Double(curEye.x) != eyeTargetX) ||
                (finalEY == eyeTargetY && Double(curEye.y) != eyeTargetY)
            if abs(Double(curHead.x) - finalHX) > 0.002 || abs(Double(curHead.y) - finalHY) > 0.002 ||
                abs(Double(curEye.x) - finalEX) > 0.002 || abs(Double(curEye.y) - finalEY) > 0.002 || snapped {
                figure.gaze.set(head: nextHead, eye: nextEye)
            }
            let appliedHead = figure.gaze.look
            let appliedEye = figure.gaze.eyeLook
            let gazeSettled = abs(headTargetX - Double(appliedHead.x)) < 0.004 &&
                abs(headTargetY - Double(appliedHead.y)) < 0.004 &&
                abs(eyeTargetX - Double(appliedEye.x)) < 0.004 &&
                abs(eyeTargetY - Double(appliedEye.y)) < 0.004
            let nearHUD = [pomodoroWindow, QuickTimerManager.shared.hudWindow].compactMap { $0 }
                .contains { $0.isVisible && (!$0.ignoresMouseEvents || $0.frame.contains(pointer)) }
            let nearPanel = hoverCandidate != nil || (pointerRecentlyMoved && (!p.ignoresMouseEvents || p.frame.contains(pointer) || nearHUD))
            let needFast: Bool
            if isAnimating {
                needFast = nearPanel
            } else if gazeOn && gazeEverywhere {
                needFast = pointerRecentlyMoved || !gazeSettled || nearPanel
            } else if gazeOn {
                needFast = (dist <= fastRadius && pointerRecentlyMoved) || !gazeSettled || nearPanel
            } else {
                needFast = !gazeSettled || (dist <= petRadius && pointerRecentlyMoved) || nearPanel
            }
            setMouseTrackingFast(needFast)
        } else {
            if !figure.musicVisible && (figure.gaze.look != .zero || figure.gaze.eyeLook != .zero) {
                figure.gaze.set(head: .zero, eye: .zero)
            }
            setMouseTrackingFast(false)
        }
        let petCenter: CGPoint?
        let petPoint: CGPoint?
        if edgeMotion == nil && !isTucked, let face = faceRect {
            let center = CGPoint(x: face.midX, y: face.midY)
            let near = hypot(pointer.x - center.x, pointer.y - center.y) <= max(face.width * 0.9, 68)
            petCenter = near ? center : nil
            petPoint = near ? pointer : nil
        } else {
            petCenter = nil
            petPoint = nil
        }
        if petDetector.feed(point: petPoint, center: petCenter, now: now) {
            figure.triggerPetReaction()
            if !isDNDCurrentlyActive() && !(UserDefaults.standard.bool(forKey:quietCallsKey) && isCallActive()) {
                playCardChime(.purr, volume: 0.22)
            }
        }
        let fsHidden = SmartBehaviorRuntime.shared.hiddenForFullscreenVideo
        let shouldArmPaste = !fsHidden && figure.hoveringFace && !interacting && !figure.dragging && !isTucked && !screenLocked && figure.active
        hoverPasteHotKey?.setArmed(shouldArmPaste)
        let ignore = fsHidden || (!onFace && !figure.dropTargeted)
        if p.ignoresMouseEvents != ignore {p.ignoresMouseEvents=ignore}
        for hud in [pomodoroWindow, QuickTimerManager.shared.hudWindow].compactMap({ $0 }) where hud.isVisible {
            let baseRect = (hud === QuickTimerManager.shared.hudWindow)
                ? QuickTimerManager.shared.interactiveRect(for: hud)
                : visualHUDRect(for: hud)
            let hit = baseRect.insetBy(dx: -4, dy: -4).contains(pointer)
            if hud.ignoresMouseEvents == hit { hud.ignoresMouseEvents = !hit }
        }
    }
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let updItem = appMenu.addItem(withTitle: LT("Проверить обновления…"), action: #selector(checkForUpdatesAction), keyEquivalent: "")
        updItem.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: LT("Закрыть окно"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: LT("Выйти"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: LT("Правка"))
        editMenu.addItem(withTitle: LT("Отменить"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: LT("Повторить"), action: Selector(("redo:")), keyEquivalent: "Z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: LT("Вырезать"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: LT("Копировать"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: LT("Вставить"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: LT("Выбрать всё"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        setupMainMenu()
        UserDefaults.standard.register(defaults:[
            "figure-size":96.0,
            quietCardsKey:true,
            quietCallsKey:true,
            clickToMuteMicKey:true,
            statusItemEnabledKey:true,
            globalHotKeysEnabledKey:true,
            musicReactionEnabledKey:true,
            edgePreference:true
        ])
        figure.skin = BotSkin.selected()
        figure.eyeColor = BotEyeColor.selected()
        _ = CustomPetStore.shared
        NotificationCenter.default.addObserver(forName: .customPetDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.figure.objectWillChange.send()
                self.updateStatusItemAppearance()
            }
        }
        loadCardHistory()
        figure.suppressCards={ [weak self] in self?.shouldSuppressIncomingCards() ?? false }
        let lockCenter=DistributedNotificationCenter.default()
        lockCenter.addObserver(self,selector:#selector(screenLockChanged(_:)),name:.init("com.apple.screenIsLocked"),object:nil)
        lockCenter.addObserver(self,selector:#selector(screenLockChanged(_:)),name:.init("com.apple.screenIsUnlocked"),object:nil)
        lockCenter.addObserver(self,selector:#selector(musicStateChanged(_:)),name:.init("com.apple.Music.playerInfo"),object:nil)
        lockCenter.addObserver(self,selector:#selector(musicStateChanged(_:)),name:.init("com.spotify.client.PlaybackStateChanged"),object:nil)
        let ws=NSWorkspace.shared.notificationCenter
        ws.addObserver(self,selector:#selector(screenLockChanged(_:)),name:NSWorkspace.screensDidSleepNotification,object:nil)
        ws.addObserver(self,selector:#selector(screenLockChanged(_:)),name:NSWorkspace.screensDidWakeNotification,object:nil)
        ws.addObserver(self,selector:#selector(ensureOverlayOnScreen(_:)),name:NSWorkspace.activeSpaceDidChangeNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(ensureOverlayOnScreen(_:)),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        ws.addObserver(self,selector:#selector(motionPreferenceChanged(_:)),
                       name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(frontApplicationChanged(_:)),
             name:NSWorkspace.didActivateApplicationNotification,object:nil)
        let chosen=UserDefaults.standard.double(forKey:"figure-size")
        figure.size=Self.resolvedSize(chosen)
        let p=FloatingFigure(contentRect:NSRect(x:0,y:0,width:330,height:310),
                             styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.isOpaque=false; p.backgroundColor = .clear; p.hasShadow=false
        p.ignoresMouseEvents=true; p.hidesOnDeactivate=false; p.level = .petOverlay
        p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        let host=DragHost(rootView:OverlayView(app:figure,regions:{[weak self] r in self?.updateRegions(r)}))
        host.left={ [weak self] e in self?.leftClick(e) }
        host.drag={ [weak self] in self?.dragFigure() }
        host.up={ [weak self] in self?.endDrag() }
        host.right={ [weak self] e in self?.rightClick(e) }
        host.onDropHoverChanged={ [weak self] active in self?.handleDropHoverChanged(active) }
        host.onDropPasteboard={ [weak self] pb in self?.handleDropPasteboard(pb) ?? false }
        hoverPasteHotKey = HoverPasteHotKey { [weak self] in self?.handleHoverPaste() }
        p.contentView=host
        panel=p; p.delegate=self
        place()
        LivePortraitStore.shared.onPortraitSizeChanged = { [weak self] oldSize, newSize in
            self?.anchorPortraitSizeChange(from: oldSize, to: newSize)
        }
        figure.active = !UserDefaults.standard.bool(forKey:"figure-hidden")
        if figure.active {p.orderFrontRegardless()}
        figure.setVisible={ [weak self] in self?.setVisibility($0) }
        figure.onExtendedCommand={ [weak self] cmd in self?.handleExtendedCommand(cmd) }
        figure.revealOnScreen={ [weak self] in self?.revealPet() }
        QuickTimerManager.shared.bind(to: self)
        figure.pomodoro.onPhaseTransition = { [weak self] entered, completedPeriod, totalPeriods in
            guard let self else { return }
            if entered != .idle {
                if !self.figure.active { self.revealPet() }
                if self.isTucked { self.moveDock(tucked: false, animated: true) }
            }
            let quiet = self.isDNDCurrentlyActive() || (UserDefaults.standard.bool(forKey: quietCallsKey) && self.isCallActive())
            switch entered {
            case .work:
                if !quiet { playCardChime(self.figure.pomodoro.config.workSound, volume: 0.45) }
                self.figure.triggerTimerAlert(label: "WORK", duration: 8.0)
                self.figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
                self.figure.act(Command(id: UUID(), kind: .card, text: L("Перерыв окончен — период \(self.figure.pomodoro.currentPeriod)/\(totalPeriods), поехали!", "Break is over — session \(self.figure.pomodoro.currentPeriod)/\(totalPeriods), let's go!"), expiresAt: Date().timeIntervalSince1970 + 30, style: .important))
            case .shortBreak:
                if !quiet { playCardChime(self.figure.pomodoro.config.breakSound, volume: 0.45) }
                self.figure.triggerTimerAlert(label: "BREAK", duration: 8.0)
                self.figure.act(Command(id: UUID(), kind: .confetti, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
                self.figure.act(Command(id: UUID(), kind: .card, text: L("Период \(completedPeriod)/\(totalPeriods) готов! Перерыв \(self.figure.pomodoro.config.breakMinutes) мин.", "Session \(completedPeriod)/\(totalPeriods) done! Take a \(self.figure.pomodoro.config.breakMinutes) min break."), expiresAt: Date().timeIntervalSince1970 + 30, style: .praise))
            case .longBreak:
                if !quiet { playCardChime(self.figure.pomodoro.config.breakSound, volume: 0.50) }
                self.figure.triggerTimerAlert(label: "BREAK", duration: 10.0)
                self.figure.act(Command(id: UUID(), kind: .coffee, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
                self.figure.act(Command(id: UUID(), kind: .card, text: L("Все \(totalPeriods) периода сделаны! Большой перерыв \(self.figure.pomodoro.config.longBreakMinutes) мин.", "All \(totalPeriods) sessions done! Long break: \(self.figure.pomodoro.config.longBreakMinutes) min."), expiresAt: Date().timeIntervalSince1970 + 35, style: .praise))
            case .idle:
                break
            }
        }
        figure.pomodoro.onStateChanged = { [weak self] in
            guard let self else { return }
            self.syncPomodoroHUD()
            self.updateStatusItemAppearance()
            self.pomodoroIntegration.sync(pomodoro: self.figure.pomodoro, delegate: self, utilities: self.systemUtilities)
        }
        figure.pomodoro.writeStateFile()
        healthMonitor.onAlert = { [weak self] text, style in
            guard let self else { return }
            if !self.figure.active { self.revealPet() }
            self.figure.act(Command(id: UUID(), kind: .card, text: text, expiresAt: Date().timeIntervalSince1970 + 15, style: style, filename: nil))
        }
        healthMonitor.start()
        syncDotsIntegration()
        setupPetLink()
        workingToken=figure.$isWorking.dropFirst().removeDuplicates().sink { [weak self] working in
            Task { @MainActor [weak self] in
                self?.updateStatusItemAppearance()
                self?.systemUtilities.syncAlyaWorkingState(working)
            }
        }
        syncStatusItem()
        syncHotKeys()
        CursorShakeSummonManager.shared.bind(to: self)
        ScreenshotClipboardWatcher.shared.syncMonitoring()
        scheduleDNDTimer()
        AppUpdater.shared.startBackgroundChecks()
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
                try? await Task.sleep(nanoseconds:UInt64.random(in:4_200_000_000...8_000_000_000))
                guard let self, !Task.isCancelled else { return }
                if self.panel?.isVisible==true && !self.screenLocked && !self.isTucked && !self.figure.originalMotionBusy && self.figure.signature==nil && !self.figure.wink && !self.figure.musicVisible {
                    self.figure.blink=true
                    try? await Task.sleep(nanoseconds:110_000_000)
                    self.figure.blink=false
                }
            }
        }
        swayLoop=Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds:UInt64.random(in:20_000_000_000...36_000_000_000))
                guard let self,!Task.isCancelled else {return}
                guard self.panel?.isVisible==true, !self.screenLocked, !self.isTucked, !self.interacting,
                      !self.figure.isWorking, !self.figure.musicPlaying, !self.figure.musicVisible,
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
        startStatusMonitor()
        DispatchQueue.main.async { [weak self] in self?.restartAmbient() }
    }
    private var statusMonitor: Task<Void, Never>?
    private func startStatusMonitor() {
        statusMonitor?.cancel()
        statusMonitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let previousMute = self.figure.micMuted
                let (inUse, muted) = await SystemMicController.readStatus()
                guard !Task.isCancelled else { return }
                let call = self.foregroundCall || inUse
                if self.figure.onCallIndicator != call { self.figure.onCallIndicator = call }
                if self.figure.micMuted == previousMute, previousMute != muted {
                    self.figure.micMuted = muted
                    self.updateStatusItemAppearance()
                }
                self.evaluateSmartBehaviors(callActive: call)
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }
    @objc private func musicStateChanged(_ note: Notification) {
        let enabled = UserDefaults.standard.object(forKey: musicReactionEnabledKey) == nil
            ? true : UserDefaults.standard.bool(forKey: musicReactionEnabledKey)
        guard enabled else { figure.setMusicPlaying(false); return }
        let state = (note.userInfo?["Player State"] as? String)?.lowercased() ?? ""
        figure.setMusicPlaying(state == "playing")
    }
    var mouseTrackingFast = false
    func startMouseTracking() {
        guard panel?.isVisible==true,mouseTimer==nil else {return}
        scheduleMouseTimer(fast: false); installInstantHitMonitors()
    }
    private func stopMouseTracking() {
        mouseTimer?.cancel(); mouseTimer = nil; removeInstantHitMonitors()
        mouseTrackingFast = false; lastTrackingTick = 0
    }
    func setMouseTrackingFast(_ fast: Bool) {
        guard mouseTrackingFast != fast, panel?.isVisible == true else { return }
        scheduleMouseTimer(fast: fast)
    }
    private func scheduleMouseTimer(fast: Bool) {
        mouseTimer?.cancel()
        mouseTrackingFast = fast
        let timer = DispatchSource.makeTimerSource(queue: .main)
        let intervalMs = fast ? 20 : 420
        let leewayMs = fast ? 3 : 110
        timer.schedule(deadline: .now() + .milliseconds(intervalMs), repeating: .milliseconds(intervalMs), leeway: .milliseconds(leewayMs))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.updateTracking() }
        }
        mouseTimer = timer
        timer.resume()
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
        let lp = LivePortraitStore.shared.isActiveOnScreen
        let sz = lp ? LivePortraitStore.shared.portraitSize : figure.size
        let trailing: CGFloat = lp ? 20 : 83
        let bottom: CGFloat = lp ? 16 : 35
        let v=regions["face"] ?? CGRect(x:p.frame.width-trailing-sz,y:p.frame.height-bottom-sz,width:sz,height:sz)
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
        let host=CardHost(rootView:Bubble(text:text,width:width,style:figure.cardStyle,targetName:target?.lastPathComponent,eyeColor:figure.effectiveEyeColor,
                                          lifetime:announce && figure.cardStyle != .result ? (figure.cardFromPeer ? 10 : 8) : nil,
                                          postedAt:announce ? Date() : lastPresentedCard?.at,
                                          senderName:figure.cardSenderName,
                                          showReplyButton:figure.cardFromPeer,
                                          allowChatAction:CompanionModulePrefs.dotsEnabled,
                                          reactionEffect:figure.cardReactionEffect))
        host.dismiss={ [weak self] in
            guard let self else { return }
            if VoiceTTSManager.shared.activeText == text { VoiceTTSManager.shared.stop() }
            self.figure.dismissCurrentCard()
            if self.figure.card == nil { self.bubble?.orderOut(nil) }
        }
        host.onHoverChanged = { [weak self, weak host] hovering in
            self?.figure.setCardHovered(hovering || (host?.rootView.motion.replyOpen == true))
        }
        let tapTarget = figure.cardTapTarget
        host.onCardTap = { [weak self] in
            guard let self else { return }
            if VoiceTTSManager.shared.activeText == text { VoiceTTSManager.shared.stop() }
            self.figure.dismissCurrentCard()
            if self.figure.card == nil { self.bubble?.orderOut(nil) }
            guard PetGesturePrefs.cardClickOpensChat else { return }
            switch tapTarget {
            case .miniChat: self.openPetChatAction()
            case .dots: if CompanionModulePrefs.dotsEnabled { self.openChat() }
            case .shelf: self.openPetShelfWindow()
            case .none: break
            }
        }
        let isReactionCard = ReactionCardTheme.forEffect(figure.cardReactionEffect, fallbackText: text) != nil
        host.rootView.motion.canCopy = !isReactionCard
        if !isReactionCard {
            host.copyText={
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text,forType:.string)
            }
        }
        if VoiceTTSPrefs.enabled && !isReactionCard {
            host.rootView.motion.canSpeak = true
            host.rootView.motion.speakTextValue = text
            host.speakText = {
                let tts = VoiceTTSManager.shared
                if (tts.isSpeaking || tts.isLoading) && tts.activeText == text {
                    tts.stop()
                } else {
                    tts.speak(text, automatic: false)
                }
            }
        }
        if figure.cardStyle == .result {
            let filename=figure.resultFile
            if filename != nil || CompanionModulePrefs.dotsEnabled {
                host.showResult={ [weak self] in
                    guard let self else {return}
                    if let filename,
                       let downloads=FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask).first,
                       let result=containedDownload(filename,in:downloads) {
                        NSWorkspace.shared.activateFileViewerSelecting([result])
                    } else {self.openChat()}
                    self.figure.dismissCurrentCard()
                    if self.figure.card == nil { self.bubble?.orderOut(nil) }
                }
            }
        } else if figure.cardFromPeer {
            configurePeerCardActions(host: host, width: width)
        }
        host.layoutSubtreeIfNeeded()
        let size=CGSize(width:width,height:max(73,ceil(host.fittingSize.height)))
        let b=bubble ?? FloatingFigure(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        b.allowsKeyFocus = false; b.onResignKey = nil; b.onEscape = nil
        b.isOpaque=false;b.backgroundColor = .clear;b.hasShadow=true;b.hidesOnDeactivate=false
        b.level = .petOverlay;b.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        if let prevHost = b.contentView as? CardHost {
            prevHost.onHoverChanged = nil
            prevHost.trackPointer(nil)
        }
        b.contentView=host
        b.acceptsMouseMovedEvents=true
        let layout=speechPlacement(avatar:avatar,bounds:screen.visibleFrame,size:size,avoid:visibleHUDRects())
        host.rootView.motion.tail=layout.tail
        b.setFrame(layout.frame,display:true)
        bubble=b
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        b.alphaValue=animate ? 0.03 : 1
        b.orderFrontRegardless()
        if announce {
            recordCard(CardSnapshot(text:text,style:figure.cardStyle,filename:figure.resultFile,senderName:figure.cardSenderName,reactionEffect:figure.cardReactionEffect,fromPeer:figure.cardFromPeer))
            let pickedChime = CardChime.selected()
            if figure.cardFromPeer {
                let peerChime: CardChime = (pickedChime == .silent) ? .glass : pickedChime
                playCardChime(peerChime, volume: 0.85)
            } else {
                playCardChime(pickedChime)
            }
            let speakOverride = figure.cardSpeakOverride
            if speakOverride != false {
                VoiceTTSManager.shared.speak(text, automatic: true, requireAutoSpeak: speakOverride != true)
            }
        }
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration=0.18
                b.animator().alphaValue=1
            }
        }
    }
    func visibleHUDRects() -> [CGRect] {
        [pomodoroWindow, QuickTimerManager.shared.hudWindow]
            .compactMap { $0 }
            .filter { $0.isVisible }
            .map { visualHUDRect(for: $0) }
    }
    func alignBubble(fastMove: Bool = false) {
        alignPomodoroHUD(animated: false, fastMove: fastMove)
        alignQuickTimerHUD(fastMove: fastMove)
        guard let b=bubble,b.isVisible,let a=avatarFrame(),let screen=activeScreen(a) else {return}
        let layout=speechPlacement(avatar:a,bounds:screen.visibleFrame,size:b.frame.size,avoid:visibleHUDRects())
        if let host=b.contentView as? CardHost,host.rootView.motion.tail != layout.tail {host.rootView.motion.tail=layout.tail}
        b.setFrameOrigin(layout.frame.origin)
    }
    func syncPomodoroHUD() {
        let shouldShow = figure.pomodoro.isActive && figure.pomodoro.config.showTimer
        guard shouldShow else {
            pomodoroWindow?.orderOut(nil)
            if bubble?.isVisible == true { alignBubble() }
            return
        }
        if pomodoroWindow == nil {
            let w = FloatingFigure(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.hidesOnDeactivate = false
            w.level = .petOverlay
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let host = NSHostingView(rootView: PomodoroHUDView(
                app: figure,
                pomodoro: figure.pomodoro,
                onTogglePause: { [weak self] in
                    self?.figure.clearTimerAlert()
                    self?.figure.pomodoro.clearPhaseAlert()
                    self?.figure.pomodoro.togglePause()
                },
                onStop: { [weak self] in
                    self?.figure.clearTimerAlert()
                    self?.figure.pomodoro.stop()
                },
                onLayoutChange: { [weak self] in self?.alignPomodoroHUD() }
            ))
            w.contentView = host
            pomodoroWindow = w
            pomodoroHost = host
        }
        alignPomodoroHUD()
        if let p = panel, p.isVisible, !isTucked {
            pomodoroWindow?.order(.below, relativeTo: p.windowNumber)
        } else {
            pomodoroWindow?.orderFrontRegardless()
        }
        if bubble?.isVisible == true { alignBubble() }
    }
    func alignPomodoroHUD(animated: Bool = false, fastMove: Bool = false) {
        guard let w = pomodoroWindow, let host = pomodoroHost else { return }
        guard figure.pomodoro.isActive && figure.pomodoro.config.showTimer else { return }
        let size: CGSize
        if fastMove && w.frame.width >= 48 && w.frame.height >= 22 {
            size = w.frame.size
        } else {
            host.layoutSubtreeIfNeeded()
            let fitting = host.fittingSize
            size = CGSize(width: max(48, ceil(fitting.width)), height: max(22, ceil(fitting.height)))
        }
        let avatar = panel?.isVisible == true ? avatarFrame() : nil
        let peek = edgeDock?.tabFrame
        let ref = (isTucked ? peek : avatar) ?? avatar ?? peek ?? CGRect(x: 0, y: 0, width: 96, height: 96)
        guard let screen = activeScreen(ref) else { return }
        let frame = pomodoroHUDFrame(avatar: avatar, peek: peek, isTucked: isTucked, bounds: screen.visibleFrame, size: size)
        if fastMove {
            w.setFrameOrigin(frame.origin)
        } else if animated && w.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                w.animator().setFrame(frame, display: true)
            }
        } else if w.frame.size == frame.size {
            w.setFrameOrigin(frame.origin)
        } else {
            w.setFrame(frame, display: true)
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        revealPet(); openControlCenter(tab: nil); return true
    }
    func leftClick(_ event:NSEvent) {
        guard let p=panel, region(at:p.convertPoint(toScreen:event.locationInWindow))=="face" else {return}
        PetFlingPhysics.shared.cancel(); PetFlingPhysics.shared.resetSamples()
        interacting=true
        figureClickCount=event.clickCount
        figureDragged=false
        let nowPoint = NSEvent.mouseLocation
        dragOrigin=(nowPoint,p.frame.origin)
        lastDragSample=(nowPoint, ProcessInfo.processInfo.systemUptime)
        beginPetGesturePress(clickCount: event.clickCount)
    }
    func dragFigure() {
        guard let p=panel,let from=dragOrigin else {return}
        let to=NSEvent.mouseLocation
        if shouldDeferDragForLongPress(to: to, from: from.pointer) { return }
        if !figureDragged {undock(restore:false); figure.dragging=true}
        figureDragged=true
        let now=ProcessInfo.processInfo.systemUptime
        if let prev = lastDragSample {
            let dt = max(0.008, now - prev.time)
            PetFlingPhysics.shared.updateDragTilt(delegate: self, vx: Double((to.x - prev.point.x) / dt))
        }
        // Mouse-dragged events stop when the pointer rests; settle the swing back to upright.
        dragTiltDecay?.cancel()
        dragTiltDecay = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard !Task.isCancelled, let self, !PetFlingPhysics.shared.isFlinging else { return }
            PetFlingPhysics.shared.resetDragTilt(delegate: self)
        }
        lastDragSample = (to, now)
        PetFlingPhysics.shared.recordSample(to, at: now)
        p.setFrameOrigin(NSPoint(x:from.window.x+to.x-from.pointer.x,y:from.window.y+to.y-from.pointer.y))
        alignBubble(fastMove: true)
    }
    func endDrag() {
        guard let p=panel,dragOrigin != nil else {return}
        if figureDragged {dragFigure()}
        dragOrigin=nil
        lastDragSample=nil
        dragTiltDecay?.cancel()
        dragTiltDecay=nil
        figure.dragging=false
        let releasedOnFace = region(at:NSEvent.mouseLocation)=="face"
        let clickCount = figureClickCount
        let dragged=figureDragged
        figureClickCount=0
        figureDragged=false
        var docked = false
        let flung = dragged && PetFlingPhysics.shared.tryStartFling(delegate: self)
        if !flung { PetFlingPhysics.shared.resetDragTilt(delegate: self) }
        if dragged && !flung,UserDefaults.standard.bool(forKey:edgePreference),
           let face=avatarFrame(),
           let display=NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)}) ?? activeScreen(face),
           let dock=makePetDock(face:face,origin:p.frame.origin,screen:display.visibleFrame,
                    neighbors:NSScreen.screens.filter{$0 !== display}.map(\.frame),
                    physicalScreen:display.frame,pointer:NSEvent.mouseLocation,
                    isPortrait:LivePortraitStore.shared.isActiveOnScreen) {
            edgeDock=dock;edgeArmed=false;docked=true
            if figure.card != nil {moveDock(tucked:false,animated:true)}
            else {moveDock(tucked:true,animated:true)}
        }
        if dragged && !docked && !flung {
            figure.triggerLandingBounce()
            alignPomodoroHUD(animated: false)
        }
        if !flung { UserDefaults.standard.set(NSStringFromPoint(edgeDock?.openOrigin ?? p.frame.origin),forKey:"figure-origin-v3") }
        interacting=false
        updateTracking()
        finishPetGestureRelease(clickCount: clickCount, dragged: dragged, releasedOnFace: releasedOnFace)
    }
    func revealPet() {
        undock(restore:true)
        if let p=panel,let face=avatarFrame(),let display=activeScreen(face) {
            let b=display.visibleFrame.insetBy(dx:8,dy:8)
            let x=min(max(face.minX,b.minX),b.maxX-face.width)
            let y=min(max(face.minY,b.minY),b.maxY-face.height)
            p.setFrameOrigin(CGPoint(x:p.frame.minX+x-face.minX,y:p.frame.minY+y-face.minY))
        }
        setVisibility(true)
    }
    // Edge dock animation and hover tracking live in EdgeAndSystem.swift.
    @objc func toggleEdgeDock() {
        let defaults=UserDefaults.standard
        let enabled = !defaults.bool(forKey:edgePreference)
        defaults.set(enabled,forKey:edgePreference)
        if !enabled {undock(restore:true);alignBubble()}
        updateTracking()
    }
    func syncDotsIntegration() {
        if CompanionModulePrefs.dotsEnabled {
            if receiver == nil {
                figure.connection = LT("Локальный режим")
                receiver = Task { await figure.poll() }
            }
        } else {
            receiver?.cancel()
            receiver = nil
            figure.stopInboxWatchers()
            figure.stopWorking()
            figure.connection = LT("Автономный режим")
        }
        updateStatusItemAppearance()
    }

    func setupPetLink() {
        let link = PetLinkManager.shared
        link.profileProvider = { [weak self] in
            let name = CompanionBranding.name()
            let skin = self?.figure.skin.rawValue ?? BotSkin.selected().rawValue
            let eye = self?.figure.eyeColor.rawValue ?? BotEyeColor.selected().rawValue
            return (name, skin, eye)
        }
        link.onIncomingReaction = { [weak self] fromPeerId, fromName, isDirect, effectRaw, caption in
            guard let self else { return }
            let chatOpen = self.petChatWindow?.isOpenOnScreen == true && !PetLinkManager.shared.lastIncomingIsBackgroundRoom
            if !chatOpen {
                if !self.figure.active { self.revealPet() }
                if self.isTucked { self.moveDock(tucked: false, animated: true) }
            }
            let quiet = self.shouldSuppressIncomingCards() || chatOpen
            if effectRaw == "pet" {
                self.figure.triggerPetReaction()
                if !quiet { self.playCardChime(.purr, volume: 0.38) }
            } else if let eff = Effect(rawValue: effectRaw) {
                self.figure.act(Command(id: UUID(), kind: eff, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
                if !quiet {
                    let sound = CardChime.selected() == .silent ? .tink : CardChime.selected()
                    self.playCardChime(sound, volume: 0.36)
                }
            } else {
                self.figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
                if !quiet { self.playCardChime(.tink, volume: 0.36) }
            }
            if LivePortraitStore.shared.isActiveOnScreen {
                LivePortraitStore.shared.triggerReaction(.forIncomingEffect(effectRaw))
            }
            if !quiet {
                let title = PetLinkManager.reactions.first(where: { $0.effect == effectRaw })?.title ?? effectRaw
                let body = (caption?.isEmpty == false) ? caption! : title
                self.figure.presentPeerCard(sender: fromName, peerId: fromPeerId, isDirect: isDirect, text: body, style: .praise, speak: false, reactionEffect: effectRaw)
            }
        }
        link.onIncomingCard = { [weak self] fromPeerId, fromName, isDirect, title, text, style, speak in
            let chatOpen = self?.petChatWindow?.isOpenOnScreen == true && !PetLinkManager.shared.lastIncomingIsBackgroundRoom
            guard let self, !self.shouldSuppressIncomingCards(), !chatOpen else { return }
            if !self.figure.active { self.revealPet() }
            if self.isTucked { self.moveDock(tucked: false, animated: true) }
            let motion: Effect = (style == .important) ? .confetti : .hop
            self.figure.act(Command(id: UUID(), kind: motion, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
            let fullText = title.map { "\($0)\n\(text)" } ?? text
            self.figure.presentPeerCard(sender: fromName, peerId: fromPeerId, isDirect: isDirect, text: fullText, style: style, speak: speak)
        }
        link.onIncomingChat = { [weak self] fromPeerId, fromName, isDirect, text in
            let chatOpen = self?.petChatWindow?.isOpenOnScreen == true && !PetLinkManager.shared.lastIncomingIsBackgroundRoom
            guard let self, !self.shouldSuppressIncomingCards(), !chatOpen else { return }
            if !self.figure.active { self.revealPet() }
            if self.isTucked { self.moveDock(tucked: false, animated: true) }
            self.figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
            self.figure.presentPeerCard(sender: fromName, peerId: fromPeerId, isDirect: isDirect, text: CustomPetShare.displayPreview(for: text), style: .praise, speak: false)
        }
        link.onIncomingImage = { [weak self] fromPeerId, fromName, _, caption, isDirect in
            let chatOpen = self?.petChatWindow?.isOpenOnScreen == true && !PetLinkManager.shared.lastIncomingIsBackgroundRoom
            guard let self, !self.shouldSuppressIncomingCards(), !chatOpen else { return }
            if !self.figure.active { self.revealPet() }
            if self.isTucked { self.moveDock(tucked: false, animated: true) }
            self.figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
            let body = (caption?.isEmpty == false) ? caption! : LT("Картинка (сохранена в Загрузки)")
            self.figure.presentPeerCard(sender: fromName, peerId: fromPeerId, isDirect: isDirect, text: body, style: .praise, speak: false)
        }
        link.onIncomingFile = { [weak self] fromPeerId, fromName, fileName, _, fileSize, isDirect in
            let chatOpen = self?.petChatWindow?.isOpenOnScreen == true && !PetLinkManager.shared.lastIncomingIsBackgroundRoom
            guard let self, !self.shouldSuppressIncomingCards(), !chatOpen else { return }
            if !self.figure.active { self.revealPet() }
            if self.isTucked { self.moveDock(tucked: false, animated: true) }
            self.figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
            let sz = PetLinkManager.formatByteCount(fileSize)
            self.figure.presentPeerCard(sender: fromName, peerId: fromPeerId, isDirect: isDirect, text: L("\(fileName) (\(sz))\nСохранён в Загрузки", "\(fileName) (\(sz))\nSaved to Downloads"), style: .praise, speak: false)
        }
        link.onPeerTyping = { [weak self] _, active in
            guard let self, active, self.figure.active, !self.figure.isWorking, !self.figure.originalMotionBusy, self.figure.signature == nil else { return }
            self.figure.act(Command(id: UUID(), kind: .typing, text: nil, expiresAt: Date().timeIntervalSince1970 + 4))
        }
        link.onOutgoingTransferProgress = { [weak self] progress in self?.figure.transferRingProgress = progress }
        link.connectIfConfigured()
    }

    func openChat() {
        guard CompanionModulePrefs.dotsEnabled else { return }
        let workspace = NSWorkspace.shared
        guard let url = companionChatURL() else { return }
        if CompanionModulePrefs.chatOpenMode == .app,
           let appURL = workspace.urlForApplication(withBundleIdentifier:companionChatBundle),
           Bundle(url:appURL)?.bundleIdentifier == companionChatBundle {
            workspace.open([url], withApplicationAt:appURL, configuration:NSWorkspace.OpenConfiguration())
            return
        }
        workspace.open(url)
    }
    func openPetShelfWindow() {
        if shelfController == nil {
            shelfController = PetShelfWindowController()
            shelfController?.onAnalyzeWithAI = { [weak self] item in
                self?.openAIForShelfItem(item)
            }
        }
        shelfController?.show()
    }

    @objc func openPetShelfAction() {
        openPetShelfWindow()
    }

    func handleHoverPaste() {
        guard let payload = PetPastePayload.extract(from: .general) else {
            figure.act(Command(id: UUID(), kind: .tilt, text: nil, expiresAt: Date().timeIntervalSince1970 + 10))
            return
        }
        let link = PetLinkManager.shared
        let canPushToPeer = link.enabled && link.canSendNow && !link.otherPeers.isEmpty
        let targetDesc = link.selectedTargetPeer.map { L("для \($0.name)", "to \($0.name)") } ?? L("в комнату", "to the room")
        figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
        if !isDNDCurrentlyActive() { playCardChime(.tink, volume: 0.34) }

        switch payload {
        case .image(let img, let title, let sourceURL):
            if canPushToPeer {
                if let sourceURL {
                    sendFileToPetLinkWithCard(sourceURL, targetDesc: targetDesc)
                } else {
                    _ = link.sendImage(image: img, caption: nil)
                    figure.act(Command(id: UUID(), kind: .card, text: L("Отправила картинку \(targetDesc)", "Sent image \(targetDesc)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .miniChat)
                }
            } else {
                ingestImageWithOCR(img, title: title)
            }
        case .url(let url):
            if canPushToPeer {
                link.sendChat(text: url.absoluteString)
                figure.act(Command(id: UUID(), kind: .card, text: L("Отправила ссылку \(targetDesc): \(url.host ?? url.absoluteString)", "Sent link \(targetDesc): \(url.host ?? url.absoluteString)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .miniChat)
            } else {
                PetShelfStore.shared.addURL(url)
                figure.act(Command(id: UUID(), kind: .card, text: L("Сохранила ссылку в кармашек: \(url.host ?? url.absoluteString)", "Saved link to Pocket: \(url.host ?? url.absoluteString)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .note), cardTarget: .shelf)
            }
        case .text(let text):
            let preview = String(text.prefix(80))
            if canPushToPeer {
                if text.count > PetLinkManager.longPasteFileThreshold {
                    sendLongTextAsFileToPetLinkWithCard(text, targetDesc: targetDesc)
                } else {
                    link.sendChat(text: text)
                    figure.act(Command(id: UUID(), kind: .card, text: L("Отправила \(targetDesc): «\(preview)»", "Sent \(targetDesc): \"\(preview)\""), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .miniChat)
                }
            } else {
                PetShelfStore.shared.addText(text)
                figure.act(Command(id: UUID(), kind: .card, text: L("Сохранила в кармашек: «\(preview)»", "Saved to Pocket: \"\(preview)\""), expiresAt: Date().timeIntervalSince1970 + 20, style: .note), cardTarget: .shelf)
            }
        case .file(let url):
            if canPushToPeer { sendFileToPetLinkWithCard(url, targetDesc: targetDesc) }
            else {
                PetShelfStore.shared.addFile(url)
                figure.act(Command(id: UUID(), kind: .card, text: L("Положила в кармашек: \(url.lastPathComponent)", "Saved to Pocket: \(url.lastPathComponent)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .note), cardTarget: .shelf)
            }
        case .files(let urls):
            if canPushToPeer { sendMultipleFilesToPetLink(urls, targetDesc: targetDesc) } else { saveMultipleFilesToShelf(urls) }
        }
    }

    func handleDropHoverChanged(_ active: Bool) {
        if active {
            guard !figure.dropTargeted else { return }
            figure.dropTargeted = true
            figure.dropSendMode = false
            figure.dropBadgeText = LT("В кармашек")
            dropHoldTimer?.cancel()
            let link = PetLinkManager.shared
            if link.enabled && link.canSendNow && !link.otherPeers.isEmpty {
                dropHoldTimer = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(850))
                    guard !Task.isCancelled, let self, self.figure.dropTargeted else { return }
                    let target = PetLinkManager.shared.selectedTargetPeer.map { "→ \($0.name)" } ?? LT("Отправить")
                    self.figure.dropSendMode = true
                    self.figure.dropBadgeText = target
                    if !self.isDNDCurrentlyActive() {
                        self.playCardChime(.tink, volume: 0.25)
                    }
                }
            }
        } else {
            dropHoldTimer?.cancel()
            dropHoldTimer = nil
            figure.dropTargeted = false
            figure.dropSendMode = false
            figure.dropBadgeText = ""
        }
    }

    func handleDropPasteboard(_ pb: NSPasteboard) -> Bool {
        let shouldSend = figure.dropSendMode
        dropHoldTimer?.cancel()
        dropHoldTimer = nil
        figure.dropTargeted = false
        figure.dropSendMode = false
        figure.dropBadgeText = ""

        guard let payload = PetPastePayload.extract(from: pb) else { return false }
        let link = PetLinkManager.shared
        let canPush = shouldSend && link.enabled && link.canSendNow && !link.otherPeers.isEmpty
        let targetDesc = link.selectedTargetPeer.map { L("для \($0.name)", "to \($0.name)") } ?? L("в комнату", "to the room")
        figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
        if !isDNDCurrentlyActive() { playCardChime(canPush ? .glass : .pop, volume: 0.36) }

        let optionHeld = NSEvent.modifierFlags.contains(.option)

        switch payload {
        case .image(let img, let title, let sourceURL):
            if canPush {
                if let sourceURL {
                    sendFileToPetLinkWithCard(sourceURL, targetDesc: targetDesc)
                } else {
                    _ = link.sendImage(image: img, caption: nil)
                    figure.act(Command(id: UUID(), kind: .card, text: L("Отправила картинку \(targetDesc)", "Sent image \(targetDesc)"), expiresAt: Date().timeIntervalSince1970 + 22, style: .praise), cardTarget: .miniChat)
                }
            } else {
                maybeTriggerSmartDrop(ingestImageWithOCR(img, title: title), optionHeld: optionHeld)
            }
        case .url(let url):
            if canPush {
                link.sendChat(text: url.absoluteString)
                figure.act(Command(id: UUID(), kind: .card, text: L("Отправила ссылку \(targetDesc): \(url.host ?? url.absoluteString)", "Sent link \(targetDesc): \(url.host ?? url.absoluteString)"), expiresAt: Date().timeIntervalSince1970 + 22, style: .praise), cardTarget: .miniChat)
            } else {
                let item = PetShelfStore.shared.addURL(url)
                figure.act(Command(id: UUID(), kind: .card, text: L("Поймала ссылку в кармашек: \(url.host ?? url.absoluteString)", "Caught link in Pocket: \(url.host ?? url.absoluteString)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .shelf)
                maybeTriggerSmartDrop(item, optionHeld: optionHeld)
            }
        case .file(let url):
            if canPush { sendFileToPetLinkWithCard(url, targetDesc: targetDesc) }
            else {
                let item = PetShelfStore.shared.addFile(url)
                var isDir: ObjCBool = false
                let isFolder = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
                let label = isFolder ? L("папку", "folder") : L("файл", "file")
                figure.act(Command(id: UUID(), kind: .card, text: L("Поймала \(label) в кармашек: \(url.lastPathComponent)", "Caught \(label) in Pocket: \(url.lastPathComponent)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .shelf)
                if !isFolder { maybeTriggerSmartDrop(item, optionHeld: optionHeld) }
            }
        case .files(let urls):
            if canPush { sendMultipleFilesToPetLink(urls, targetDesc: targetDesc) } else { saveMultipleFilesToShelf(urls) }
        case .text(let text):
            let preview = String(text.prefix(90))
            if canPush {
                if text.count > PetLinkManager.longPasteFileThreshold {
                    sendLongTextAsFileToPetLinkWithCard(text, targetDesc: targetDesc)
                } else {
                    link.sendChat(text: text)
                    figure.act(Command(id: UUID(), kind: .card, text: L("Отправила \(targetDesc): «\(preview)»", "Sent \(targetDesc): \"\(preview)\""), expiresAt: Date().timeIntervalSince1970 + 22, style: .praise), cardTarget: .miniChat)
                }
            } else {
                let item = PetShelfStore.shared.addText(text)
                figure.act(Command(id: UUID(), kind: .card, text: L("Сохранила в кармашек: «\(preview)»", "Saved to Pocket: \"\(preview)\""), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .shelf)
                maybeTriggerSmartDrop(item, optionHeld: optionHeld)
            }
        }
        return true
    }

    private func sendFileToPetLinkWithCard(_ url: URL, targetDesc: String) {
        PetLinkManager.shared.sendFile(url: url) { [weak self] result in self?.presentFileSendResultCard(result, targetDesc: targetDesc) }
    }
    private func sendLongTextAsFileToPetLinkWithCard(_ text: String, targetDesc: String) {
        PetLinkManager.shared.sendTextAsFile(text) { [weak self] result in self?.presentFileSendResultCard(result, targetDesc: targetDesc) }
    }

    private func presentFileSendResultCard(_ result: Result<String, Error>, targetDesc: String) {
        switch result {
        case .success(let sentName):
            figure.act(Command(
                id: UUID(),
                kind: .card,
                text: L("Отправила \(targetDesc): \(sentName)", "Sent \(targetDesc): \(sentName)"),
                expiresAt: Date().timeIntervalSince1970 + 22,
                style: .praise
            ), cardTarget: .miniChat)
        case .failure(let err):
            figure.act(Command(
                id: UUID(),
                kind: .card,
                text: L("Сохранила в кармашек, но отправить не вышло: \(err.localizedDescription)", "Saved to Pocket, but failed to send: \(err.localizedDescription)"),
                expiresAt: Date().timeIntervalSince1970 + 26,
                style: .important
            ), cardTarget: .miniChat)
        }
    }

    @discardableResult
    private func ingestImageWithOCR(_ img: NSImage, title: String) -> PetShelfItem {
        return PetShelfStore.shared.addImage(img, title: title, runOCR: true) { [weak self] recognized, _ in
            guard let self else { return }
            if let recognized, !recognized.isEmpty {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(recognized, forType: .string)
                let preview = String(recognized.replacingOccurrences(of: "\n", with: " ").prefix(130))
                self.figure.act(Command(
                    id: UUID(),
                    kind: .card,
                    text: L("OCR скопирован в буфер:\n\(preview)", "OCR copied to clipboard:\n\(preview)"),
                    expiresAt: Date().timeIntervalSince1970 + 28,
                    style: .praise
                ), cardTarget: .shelf)
            } else {
                self.figure.act(Command(
                    id: UUID(),
                    kind: .card,
                    text: L("Поймала картинку «\(title)» в кармашек", "Caught image \"\(title)\" in Pocket"),
                    expiresAt: Date().timeIntervalSince1970 + 20,
                    style: .note
                ), cardTarget: .shelf)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeys?.unregister()
        hotKeys = nil
        CursorShakeSummonManager.shared.stop()
        ScreenshotClipboardWatcher.shared.stop()
        hoverPasteHotKey?.disarm()
        hoverPasteHotKey = nil
        healthMonitor.stop()
        CleanModeManager.shared.stop()
        PetLinkManager.shared.disconnect(keepEnabled: true)
    }
    func handleExtendedCommand(_ command: Command) {
        switch command.kind {
        case .speak:
            if let text = command.text {
                VoiceTTSManager.shared.speak(text, automatic: true, requireAutoSpeak: false, instructionsOverride: command.instructions)
            }
        case .timer:
            guard let t = command.timer else { return }
            let qt = QuickTimerManager.shared.controller
            switch t.action {
            case "start":
                if let s = t.seconds { qt.start(seconds: s, label: t.label) }
            case "stop":
                qt.stop()
            case "pause":
                if qt.isActive && !qt.paused { qt.togglePause() }
            case "resume":
                if qt.isActive && qt.paused { qt.togglePause() }
            default:
                break
            }
            QuickTimerManager.shared.syncHUD(for: self)
        case .dnd:
            guard let d = command.dnd else { return }
            if d.action == "off" {
                applyDND(until: 0)
            } else if d.action == "on" {
                if let m = d.minutes {
                    applyDND(until: Date().timeIntervalSince1970 + Double(m * 60))
                } else {
                    applyDND(until: -1)
                }
            }
        case .magsafe:
            guard systemUtilities.magSafeModuleEnabled else { return }
            guard let m = command.magsafe, let mode = MagSafeLEDMode(rawValue: m.mode) else { return }
            if let minutes = m.minutes {
                systemUtilities.magSafeSetTemporary(seconds: minutes * 60, mode: mode)
            } else {
                systemUtilities.magSafeSetMode(mode)
            }
        default:
            handleModernMCPCommand(command)
        }
    }

    func applyDND(until:Double) {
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
    @objc func toggleQuietCalls() {
        let defaults = UserDefaults.standard
        let current = defaults.object(forKey: quietCallsKey) == nil ? true : defaults.bool(forKey: quietCallsKey)
        defaults.set(!current, forKey: quietCallsKey)
        if shouldSuppressIncomingCards() { figure.card = nil; bubble?.orderOut(nil) }
    }
    func cardChimeMenuItem(defaults:UserDefaults = .standard)->NSMenuItem {
        let item=NSMenuItem(title:LT("Звук карточки"),action:nil,keyEquivalent:"")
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
    func playCardChime(_ choice:CardChime, volume:Float = 0.45) {
        chimePlayer?.stop()
        chimePlayer=nil
        guard let url=choice.url, let sound=NSSound(contentsOf:url,byReference:true) else {return}
        sound.volume=volume
        chimePlayer=sound
        sound.play()
    }
    @objc func changeSize(_ sender:NSMenuItem) {
        applySizeIndex(sender.tag)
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
            stopMouseTracking()
        }
        UserDefaults.standard.set(!visible,forKey:"figure-hidden")
        updateStatusItemAppearance()
    }
    func isDNDCurrentlyActive()->Bool {
        isDNDActive(until: UserDefaults.standard.double(forKey: dndUntilKey))
    }
    private var foregroundCall: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(callBundleIdentifiers.contains) ?? false
    }
    func isCallActive()->Bool { foregroundCall || isMicrophoneInUse() }
    func shouldSuppressIncomingCards()->Bool {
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
        guard figure.card != nil || bubble?.isVisible == true else { return }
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
            alert.messageText = LT("Не удалось изменить автозапуск")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
    @objc func hideLocal() {setVisibility(false)}
    @objc func quit() {NSApplication.shared.terminate(nil)}
}
