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
    var panel: FloatingFigure?
    var receiver: Task<Void, Never>?
    var blinkLoop: Task<Void, Never>?
    var swayLoop: Task<Void, Never>?
    var mouseTimer: DispatchSourceTimer?
    private var gazeActivity: NSObjectProtocol?
    var bubble: FloatingFigure?
    var pomodoroWindow: FloatingFigure?
    private var pomodoroHost: NSHostingView<PomodoroHUDView>?
    var cardToken: AnyCancellable?
    var workingToken: AnyCancellable?
    struct CardSnapshot: Codable, Equatable {
        let id: UUID
        let text: String
        let style: CardStyle
        let filename: String?
        let at: Date
        init(id: UUID = UUID(), text: String, style: CardStyle, filename: String?, at: Date = Date()) {
            self.id = id; self.text = text; self.style = style; self.filename = filename; self.at = at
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
    private var hoverCandidate: (onFace: Bool, since: TimeInterval)?
    private var lastPointerLocation: CGPoint = .zero
    private var lastPointerMovedAt: TimeInterval = 0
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
    static let sizes = [36.0,66.0,96.0,126.0,156.0]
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
        if ambientAllowed != ambientRunning {
            if ambientAllowed { restartAmbient() } else { stopAmbient() }
        }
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
        let now = ProcessInfo.processInfo.systemUptime
        if hypot(pointer.x - lastPointerLocation.x, pointer.y - lastPointerLocation.y) > 0.5 {
            lastPointerLocation = pointer
            lastPointerMovedAt = now
        }
        let pointerRecentlyMoved = (now - lastPointerMovedAt) < 0.65
        let onFace = edgeMotion == nil && !isTucked && region(at:pointer) == "face"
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
        let busyAnimating = figure.originalMotionBusy || figure.signature != nil || figure.petHearts || figure.musicVisible
        let faceRect = avatarFrame()
        if edgeMotion == nil && !isTucked && !busyAnimating, let face = faceRect {
            let dx = Double(pointer.x - face.midX)
            let dy = Double(face.midY - pointer.y)
            let dist = hypot(dx, dy)
            let radius = 260.0
            let targetX: Double
            let targetY: Double
            if dist <= radius {
                let falloff = dist <= 130 ? 1.0 : max(0, 1.0 - (dist - 130.0) / (radius - 130.0))
                let norm = max(48.0, Double(face.width) * 0.75)
                targetX = max(-1.0, min(1.0, dx / norm)) * falloff
                targetY = max(-1.0, min(1.0, dy / norm)) * falloff
            } else {
                targetX = 0
                targetY = 0
            }
            let cur = figure.gaze.look
            let nextX = Double(cur.x) + (targetX - Double(cur.x)) * 0.35
            let nextY = Double(cur.y) + (targetY - Double(cur.y)) * 0.35
            let finalX = abs(nextX) < 0.008 && targetX == 0 ? 0 : nextX
            let finalY = abs(nextY) < 0.008 && targetY == 0 ? 0 : nextY
            let next = CGPoint(x: finalX, y: finalY)
            if abs(cur.x - next.x) > 0.006 || abs(cur.y - next.y) > 0.006 || (next == .zero && cur != .zero) {
                figure.gaze.look = next
            }
            let gazeSettled = abs(targetX - finalX) < 0.012 && abs(targetY - finalY) < 0.012
            let needFast = (dist <= 280 && (pointerRecentlyMoved || !gazeSettled)) || (dist > 280 && next != .zero)
            setMouseTrackingFast(needFast)
        } else {
            if !busyAnimating && figure.gaze.look != .zero { figure.gaze.look = .zero }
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
            musicReactionEnabledKey:true,
            edgePreference:true
        ])
        figure.skin = BotSkin.selected()
        figure.eyeColor = BotEyeColor.selected()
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
        ws.addObserver(self,selector:#selector(motionPreferenceChanged(_:)),
                       name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(frontApplicationChanged(_:)),
             name:NSWorkspace.didActivateApplicationNotification,object:nil)
        let chosen=UserDefaults.standard.double(forKey:"figure-size")
        figure.size=Self.resolvedSize(chosen)
        let p=FloatingFigure(contentRect:NSRect(x:0,y:0,width:280,height:266),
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
        figure.pomodoro.onPhaseTransition = { [weak self] entered, completedPeriod, totalPeriods in
            guard let self else { return }
            let quiet = self.isDNDCurrentlyActive() || (UserDefaults.standard.bool(forKey: quietCallsKey) && self.isCallActive())
            switch entered {
            case .work:
                if !quiet { playCardChime(self.figure.pomodoro.config.workSound, volume: 0.45) }
                self.figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
                self.figure.act(Command(id: UUID(), kind: .card, text: "Перерыв окончен — период \(self.figure.pomodoro.currentPeriod)/\(totalPeriods), поехали!", expiresAt: Date().timeIntervalSince1970 + 30, style: .reminder))
            case .shortBreak:
                if !quiet { playCardChime(self.figure.pomodoro.config.breakSound, volume: 0.45) }
                self.figure.act(Command(id: UUID(), kind: .confetti, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
                self.figure.act(Command(id: UUID(), kind: .card, text: "Период \(completedPeriod)/\(totalPeriods) готов! Перерыв \(self.figure.pomodoro.config.breakMinutes) мин.", expiresAt: Date().timeIntervalSince1970 + 30, style: .praise))
            case .longBreak:
                if !quiet { playCardChime(self.figure.pomodoro.config.breakSound, volume: 0.50) }
                self.figure.act(Command(id: UUID(), kind: .coffee, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
                self.figure.act(Command(id: UUID(), kind: .card, text: "Все \(totalPeriods) периода сделаны! Большой перерыв \(self.figure.pomodoro.config.longBreakMinutes) мин.", expiresAt: Date().timeIntervalSince1970 + 35, style: .praise))
            case .idle:
                break
            }
        }
        figure.pomodoro.onStateChanged = { [weak self] in
            self?.syncPomodoroHUD()
            self?.updateStatusItemAppearance()
        }
        figure.pomodoro.writeStateFile()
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
                try? await Task.sleep(nanoseconds:UInt64.random(in:3_400_000_000...6_600_000_000))
                guard let self, !Task.isCancelled else { return }
                if self.panel?.isVisible==true && !self.figure.originalMotionBusy && self.figure.signature==nil && !self.figure.wink && !self.figure.musicVisible {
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
                guard self.panel?.isVisible==true, !self.interacting,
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
                let low = isLowBatteryOnMac()
                if self.figure.lowBattery != low { self.figure.lowBattery = low }
                let call = self.isCallActive()
                if self.figure.onCallIndicator != call { self.figure.onCallIndicator = call }
                try? await Task.sleep(nanoseconds: 15_000_000_000)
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
    private var mouseTrackingFast = false
    func startMouseTracking() {
        guard panel?.isVisible==true,mouseTimer==nil else {return}
        scheduleMouseTimer(fast: false)
    }
    private func stopMouseTracking() {
        mouseTimer?.cancel()
        mouseTimer = nil
        mouseTrackingFast = false
        if let act = gazeActivity {
            ProcessInfo.processInfo.endActivity(act)
            gazeActivity = nil
        }
    }
    private func setMouseTrackingFast(_ fast: Bool) {
        guard mouseTrackingFast != fast, panel?.isVisible == true else { return }
        scheduleMouseTimer(fast: fast)
    }
    private func scheduleMouseTimer(fast: Bool) {
        mouseTimer?.cancel()
        mouseTrackingFast = fast
        if fast {
            if gazeActivity == nil {
                gazeActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                    reason: "Smooth 60Hz 3D gaze tracking"
                )
            }
        } else if let act = gazeActivity {
            ProcessInfo.processInfo.endActivity(act)
            gazeActivity = nil
        }
        let timer = DispatchSource.makeTimerSource(flags: fast ? .strict : [], queue: .main)
        let intervalMs = fast ? 33 : 66
        let leewayMs = fast ? 2 : 20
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
        let host=CardHost(rootView:Bubble(text:text,width:width,style:figure.cardStyle,targetName:target?.lastPathComponent,eyeColor:figure.eyeColor))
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
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        b.alphaValue=animate ? 0.03 : 1
        b.orderFrontRegardless()
        if announce {
            recordCard(CardSnapshot(text:text,style:figure.cardStyle,filename:figure.resultFile))
            playCardChime(CardChime.selected())
        }
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration=0.18
                b.animator().alphaValue=1
            }
        }
    }
    func alignBubble(fastMove: Bool = false) {
        alignPomodoroHUD(animated: false, fastMove: fastMove)
        guard let b=bubble,b.isVisible,let a=avatarFrame(),let screen=activeScreen(a) else {return}
        if let host=b.contentView as? CardHost,host.rootView.style == .result {
            let layout=speechPlacement(avatar:a,bounds:screen.visibleFrame,size:b.frame.size)
            if host.rootView.motion.tail != layout.tail {host.rootView.motion.tail=layout.tail}
            b.setFrameOrigin(layout.frame.origin)
        } else {
            b.setFrameOrigin(bubbleFrame(avatar:a,bounds:screen.visibleFrame,size:b.frame.size).origin)
        }
    }
    func syncPomodoroHUD() {
        let shouldShow = figure.pomodoro.isActive && figure.pomodoro.config.showTimer
        guard shouldShow else {
            pomodoroWindow?.orderOut(nil)
            return
        }
        if pomodoroWindow == nil {
            let w = FloatingFigure(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = false
            w.hidesOnDeactivate = false
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let host = NSHostingView(rootView: PomodoroHUDView(
                app: figure,
                pomodoro: figure.pomodoro,
                onTogglePause: { [weak self] in self?.figure.pomodoro.togglePause() },
                onStop: { [weak self] in self?.figure.pomodoro.stop() },
                onLayoutChange: { [weak self] in self?.alignPomodoroHUD() }
            ))
            w.contentView = host
            pomodoroWindow = w
            pomodoroHost = host
        }
        alignPomodoroHUD()
        pomodoroWindow?.orderFrontRegardless()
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
        alignBubble(fastMove: true)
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
        if dragged && !docked {
            figure.triggerLandingBounce()
            alignPomodoroHUD(animated: false)
        }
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
        let view=PetPeekHost(rootView:PetPeekView(side:dock.side,width:rect.width,height:rect.height,skin:figure.skin,eyeColor:figure.eyeColor))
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
        alignPomodoroHUD(animated: animated)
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
            self.alignPomodoroHUD(animated: false)
        }
        let viewport=dock.animationViewport(from:start)
        let currentSkinImage = Bot3DSnapshot.render(
            pose: Bot3DPose(mood: .neutral(blink: 0, lookX: 0, lookY: 0, sly: 0.35), skin: figure.skin, eyeColor: figure.eyeColor),
            side: 256
        ) ?? OriginalNeutralFace.picture
        guard animated,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              !viewport.isEmpty,start != end,let image=currentSkinImage else {settle();return}
        let window=edgeMotionWindow ?? FloatingFigure(contentRect:viewport,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window.isOpaque=false;window.backgroundColor = .clear;window.hasShadow=false
        window.hidesOnDeactivate=false;window.ignoresMouseEvents=true;window.level = .floating
        window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        let canvas=(window.contentView as? NativeEdgeCanvas) ?? NativeEdgeCanvas(image:image)
        canvas.sprite.sublayers?.first?.contents = image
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
        alignPomodoroHUD()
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
        menu.addItem(pomodoroMenuItem())
        menu.addItem(.separator())
        menu.addItem(appearanceMenuItem())
        menu.addItem(dndMenuItem())
        let sizeItem = NSMenuItem(title: "Размер", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu(title: "Размер")
        for (idx,s) in Self.sizes.enumerated() {
            let names=["Крошечная","Маленькая","Обычная","Крупная","Огромная"]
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
        let musicItem=NSMenuItem(title:"Реакция на музыку",action:#selector(toggleMusicReaction),keyEquivalent:"")
        musicItem.target=self
        musicItem.state=(UserDefaults.standard.object(forKey:musicReactionEnabledKey) == nil ? true : UserDefaults.standard.bool(forKey:musicReactionEnabledKey)) ? .on : .off
        menu.addItem(musicItem)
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
    func loadCardHistory(defaults:UserDefaults = .standard) {
        guard let data = defaults.data(forKey: cardHistoryKey),
              let items = try? JSONDecoder().decode([CardSnapshot].self, from: data) else { return }
        cardHistory = Array(items.prefix(maxCardHistoryCount))
    }
    func recordCard(_ snapshot:CardSnapshot, persist:Bool = true, defaults:UserDefaults = .standard) {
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
    func cardHistoryMenuItem()->NSMenuItem {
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
    func dndMenuItem(defaults:UserDefaults = .standard, now:TimeInterval = Date().timeIntervalSince1970)->NSMenuItem {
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
    func lastCardMenuItem()->NSMenuItem {
        let item=NSMenuItem(title:"Последняя карточка",action:#selector(reopenLastCard),keyEquivalent:"")
        item.target=self
        item.isEnabled=lastPresentedCard != nil
        return item
    }
    @objc func validateMenuItem(_ item:NSMenuItem)->Bool {
        if item.action == #selector(reopenLastCard) {return lastPresentedCard != nil}
        return true
    }
    func presentSnapshot(_ card:CardSnapshot) {
        if !figure.active { setVisibility(true) }
        cardRenderRevision+=1
        restoringLastCard=true
        manualCardVisible=true
        figure.restoreCard(text:card.text,style:card.style,filename:card.filename)
        restoringLastCard=false
        renderCard(card.text)
    }
    @objc func reopenLastCard() {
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
    func animationsMenuItem()->NSMenuItem {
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
    @objc private func toggleMusicReaction() {
        let current = UserDefaults.standard.object(forKey: musicReactionEnabledKey) == nil
            ? true : UserDefaults.standard.bool(forKey: musicReactionEnabledKey)
        let next = !current
        UserDefaults.standard.set(next, forKey: musicReactionEnabledKey)
        if !next { figure.setMusicPlaying(false) }
    }
    func appearanceMenuItem(defaults: UserDefaults = .standard) -> NSMenuItem {
        let item = NSMenuItem(title: "Внешность", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Внешность")
        let pickedSkin = BotSkin.selected(in: defaults)
        for skin in BotSkin.allCases {
            let entry = NSMenuItem(title: skin.title, action: #selector(selectSkin(_:)), keyEquivalent: "")
            entry.representedObject = skin.rawValue
            entry.target = self
            entry.state = skin == pickedSkin ? .on : .off
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let pickedColor = BotEyeColor.selected(in: defaults)
        for color in BotEyeColor.allCases {
            let entry = NSMenuItem(title: "Глаза: \(color.title)", action: #selector(selectEyeColor(_:)), keyEquivalent: "")
            entry.representedObject = color.rawValue
            entry.target = self
            entry.state = color == pickedColor ? .on : .off
            menu.addItem(entry)
        }
        item.submenu = menu
        return item
    }
    @objc private func selectSkin(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let skin = BotSkin(rawValue: raw) else { return }
        UserDefaults.standard.set(skin.rawValue, forKey: BotSkin.key)
        figure.skin = skin
    }
    @objc private func selectEyeColor(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let color = BotEyeColor(rawValue: raw) else { return }
        UserDefaults.standard.set(color.rawValue, forKey: BotEyeColor.key)
        figure.eyeColor = color
    }
    func pomodoroMenuItem() -> NSMenuItem {
        let p = figure.pomodoro
        let title: String
        if p.isActive {
            let tag = p.paused ? "пауза" : p.phase.shortLabel
            title = "Помодоро (\(tag) \(p.formattedTime) • \(max(1, p.currentPeriod))/\(p.config.periods))"
        } else {
            title = "Помодоро (\(p.config.workMinutes)/\(p.config.breakMinutes) мин)"
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Помодоро")

        let toggle = NSMenuItem(title: p.isActive ? "Стоп" : "Старт", action: #selector(togglePomodoroStartStop), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        if p.isActive {
            let pauseItem = NSMenuItem(title: p.paused ? "Продолжить" : "Пауза", action: #selector(togglePomodoroPause), keyEquivalent: "")
            pauseItem.target = self
            menu.addItem(pauseItem)

            let skipItem = NSMenuItem(title: "Следующий этап", action: #selector(skipPomodoroPhase), keyEquivalent: "")
            skipItem.target = self
            menu.addItem(skipItem)
        }

        let showItem = NSMenuItem(title: "Показывать таймер", action: #selector(togglePomodoroHUD), keyEquivalent: "")
        showItem.target = self
        showItem.state = p.config.showTimer ? .on : .off
        menu.addItem(showItem)

        menu.addItem(.separator())

        // 1. Work duration
        let workItem = NSMenuItem(title: "Работа: \(p.config.workMinutes) мин", action: nil, keyEquivalent: "")
        let workMenu = NSMenu(title: "Работа")
        for m in PomodoroConfig.workPresets {
            let e = NSMenuItem(title: "\(m) мин", action: #selector(setPomodoroWorkMinutes(_:)), keyEquivalent: "")
            e.tag = m; e.target = self; e.state = p.config.workMinutes == m ? .on : .off
            workMenu.addItem(e)
        }
        workItem.submenu = workMenu
        menu.addItem(workItem)

        // 2. Short break duration
        let breakItem = NSMenuItem(title: "Перерыв: \(p.config.breakMinutes) мин", action: nil, keyEquivalent: "")
        let breakMenu = NSMenu(title: "Перерыв")
        for m in PomodoroConfig.breakPresets {
            let e = NSMenuItem(title: "\(m) мин", action: #selector(setPomodoroBreakMinutes(_:)), keyEquivalent: "")
            e.tag = m; e.target = self; e.state = p.config.breakMinutes == m ? .on : .off
            breakMenu.addItem(e)
        }
        breakItem.submenu = breakMenu
        menu.addItem(breakItem)

        // 3. Periods count
        let periodsItem = NSMenuItem(title: "Периодов работы: \(p.config.periods)", action: nil, keyEquivalent: "")
        let periodsMenu = NSMenu(title: "Периодов работы")
        for n in PomodoroConfig.periodPresets {
            let e = NSMenuItem(title: "\(n)", action: #selector(setPomodoroPeriods(_:)), keyEquivalent: "")
            e.tag = n; e.target = self; e.state = p.config.periods == n ? .on : .off
            periodsMenu.addItem(e)
        }
        periodsItem.submenu = periodsMenu
        menu.addItem(periodsItem)

        // 4. Long break duration
        let longItem = NSMenuItem(title: "Большой перерыв: \(p.config.longBreakMinutes) мин", action: nil, keyEquivalent: "")
        let longMenu = NSMenu(title: "Большой перерыв")
        for m in PomodoroConfig.longBreakPresets {
            let e = NSMenuItem(title: "\(m) мин", action: #selector(setPomodoroLongBreakMinutes(_:)), keyEquivalent: "")
            e.tag = m; e.target = self; e.state = p.config.longBreakMinutes == m ? .on : .off
            longMenu.addItem(e)
        }
        longItem.submenu = longMenu
        menu.addItem(longItem)

        menu.addItem(.separator())

        // 6. Separate sounds for work & break
        let workSoundItem = NSMenuItem(title: "Звук работы: \(p.config.workSound.title)", action: nil, keyEquivalent: "")
        let workSoundMenu = NSMenu(title: "Звук работы")
        for chime in CardChime.allCases {
            let e = NSMenuItem(title: chime.title, action: #selector(setPomodoroWorkSound(_:)), keyEquivalent: "")
            e.representedObject = chime.rawValue; e.target = self; e.state = p.config.workSound == chime ? .on : .off
            workSoundMenu.addItem(e)
        }
        workSoundItem.submenu = workSoundMenu
        menu.addItem(workSoundItem)

        let breakSoundItem = NSMenuItem(title: "Звук перерыва: \(p.config.breakSound.title)", action: nil, keyEquivalent: "")
        let breakSoundMenu = NSMenu(title: "Звук перерыва")
        for chime in CardChime.allCases {
            let e = NSMenuItem(title: chime.title, action: #selector(setPomodoroBreakSound(_:)), keyEquivalent: "")
            e.representedObject = chime.rawValue; e.target = self; e.state = p.config.breakSound == chime ? .on : .off
            breakSoundMenu.addItem(e)
        }
        breakSoundItem.submenu = breakSoundMenu
        menu.addItem(breakSoundItem)

        item.submenu = menu
        return item
    }
    @objc private func togglePomodoroStartStop() {
        if figure.pomodoro.isActive {
            figure.pomodoro.stop()
        } else {
            figure.pomodoro.start()
            let quiet = isDNDCurrentlyActive() || (UserDefaults.standard.bool(forKey: quietCallsKey) && isCallActive())
            if !quiet { playCardChime(figure.pomodoro.config.workSound, volume: 0.38) }
        }
    }
    @objc private func togglePomodoroPause() { figure.pomodoro.togglePause() }
    @objc private func skipPomodoroPhase() { figure.pomodoro.skipPhase() }
    @objc private func togglePomodoroHUD() {
        figure.pomodoro.updateConfig { $0.showTimer.toggle() }
    }
    @objc private func setPomodoroWorkMinutes(_ sender: NSMenuItem) {
        figure.pomodoro.updateConfig { $0.workMinutes = max(1, sender.tag) }
    }
    @objc private func setPomodoroBreakMinutes(_ sender: NSMenuItem) {
        figure.pomodoro.updateConfig { $0.breakMinutes = max(1, sender.tag) }
    }
    @objc private func setPomodoroPeriods(_ sender: NSMenuItem) {
        figure.pomodoro.updateConfig { $0.periods = max(1, sender.tag) }
    }
    @objc private func setPomodoroLongBreakMinutes(_ sender: NSMenuItem) {
        figure.pomodoro.updateConfig { $0.longBreakMinutes = max(1, sender.tag) }
    }
    @objc private func setPomodoroWorkSound(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let chime = CardChime(rawValue: raw) else { return }
        figure.pomodoro.updateConfig { $0.workSound = chime }
        playCardChime(chime, volume: 0.4)
    }
    @objc private func setPomodoroBreakSound(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let chime = CardChime(rawValue: raw) else { return }
        figure.pomodoro.updateConfig { $0.breakSound = chime }
        playCardChime(chime, volume: 0.4)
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
    func cardChimeMenuItem(defaults:UserDefaults = .standard)->NSMenuItem {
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
            stopMouseTracking()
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
