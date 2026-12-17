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
        if let pIdx = CommandLine.arguments.firstIndex(of: "--panel-preview"), pIdx + 1 < CommandLine.arguments.count {
            let dir = URL(fileURLWithPath: CommandLine.arguments[pIdx + 1], isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.appearance = NSAppearance(named: .darkAqua)
            let delegate = CompanionDelegate()
            let model = ControlCenterModel(delegate: delegate, utilities: delegate.systemUtilities)
            let heights: [ControlCenterTab: CGFloat] = [.overview: 900, .appearance: 1250, .pomodoro: 760, .macUtilities: 1350]
            for tab in ControlCenterTab.allCases {
                model.selectedTab = tab
                let size = NSSize(width: 840, height: heights[tab] ?? 1000)
                let host = NSHostingView(rootView: ControlCenterRootView(model: model))
                host.frame = NSRect(origin: .zero, size: size)
                let win = NSWindow(contentRect: host.frame, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
                win.titlebarAppearsTransparent = true
                win.titleVisibility = .hidden
                win.appearance = NSAppearance(named: .darkAqua)
                win.contentView = host
                win.setFrameOrigin(NSPoint(x: -10000, y: -10000))
                win.orderFrontRegardless()
                RunLoop.main.run(until: Date().addingTimeInterval(1.2))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: dir.appendingPathComponent("panel-\(tab.rawValue).png"))
                    }
                }
                win.orderOut(nil)
            }
            print("Panel previews written to \(dir.path)")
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
            for k in ["wink","inspect","typing","painting","thinking","wave","nod","hop","bow","double_blink","tilt","eye_smile","pirouette","backflip"] {
                guard let eff = Effect(rawValue: k), MotionClip.supports(eff) else { fatalError("missing motion " + k) }
                let clip = MotionClip(kind: eff)
                precondition(clip.duration > 0.5 && clip.duration < 3.0)
            }
            precondition(BotAssets.body?.width == 512 && BotAssets.body?.height == 512)
            precondition(BotAssets.neutral?.width == 512 && BotAssets.neutral?.height == 512)
            precondition(OriginalNeutralFace.picture?.width == 512)
            // 300-frame live gaze performance guard + multi-entry cache verification
            let poseA = Bot3DPose(mood: .neutral(blink: 0, lookX: 0, lookY: 0, sly: 0.35), skin: .ceramic, eyeColor: .mint)
            let poseB = Bot3DPose(mood: .neutral(blink: 0, lookX: 0.5, lookY: -0.3, sly: 0.35), skin: .copper, eyeColor: .amber, yaw: 9.0, pitch: -3.3)
            _ = Bot3DSnapshot.render(pose: poseA, side: 192)
            _ = Bot3DSnapshot.render(pose: poseB, side: 192)
            let hitsBefore = Bot3DSnapshot.cacheHitCount
            _ = Bot3DSnapshot.render(pose: poseA, side: 192)
            _ = Bot3DSnapshot.render(pose: poseB, side: 192)
            precondition(Bot3DSnapshot.cacheHitCount >= hitsBefore + 2, "Bot3DSnapshot multi-entry cache failed")
            let benchStart = ProcessInfo.processInfo.systemUptime
            for step in 0..<300 {
                let lx = sin(Double(step) * 0.27)
                let ly = cos(Double(step) * 0.19) * 0.65
                _ = Bot3DSnapshot.render(
                    pose: Bot3DPose(mood: .neutral(blink: 0, lookX: lx, lookY: ly, sly: 0.35), yaw: lx * 18.0, pitch: ly * 11.0),
                    side: 192
                )
            }
            let avgMs = (ProcessInfo.processInfo.systemUptime - benchStart) * 1000.0 / 300.0
            precondition(avgMs < 2.0, "3D gaze render too slow: \(String(format: "%.2f", avgMs)) ms/frame")
            print("Native 60fps LED visor check: 14 motions + 512x512 BotAssets + 300-frame gaze OK (\(String(format: "%.2f", avgMs)) ms/frame)")
            if let gIdx = CommandLine.arguments.firstIndex(of: "--gaze-check"), gIdx + 1 < CommandLine.arguments.count {
                let poses: [(Double, Double)] = [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (0, 0)]
                let strip = HStack(spacing: 8) {
                    ForEach(Array(poses.enumerated()), id: \.offset) { _, p in
                        BotBodyFace(size: 96, mood: .neutral(blink: 0, lookX: p.0, lookY: p.1, sly: 0.35), skin: .ceramic, eyeColor: .ice, yaw: p.0 * 18.0, pitch: p.1 * 11.0)
                            .background(Color.black.opacity(0.85))
                    }
                }.padding(8).background(Color.gray.opacity(0.3))
                let ren = ImageRenderer(content: strip)
                ren.scale = 2
                if let cg = ren.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: CommandLine.arguments[gIdx + 1]))
                }
            }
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
            let leftFace=CGRect(x:-1215,y:130,width:99,height:99)
            let rightFace=CGRect(x:-84,y:130,width:99,height:99)
            let left=makePetDock(face:leftFace,origin:.zero,screen:monitor,neighbors:[])
            let right=makePetDock(face:rightFace,origin:.zero,screen:monitor,neighbors:[])
            precondition(left?.side == .left && right?.side == .right)
            precondition(left!.visiblePeek.width>=22 && left!.visiblePeek.width<=32 && monitor.contains(left!.visiblePeek))
            precondition(right!.visiblePeek.width>=22 && right!.visiblePeek.width<=32 && monitor.contains(right!.visiblePeek))
            precondition(makePetDock(face:rightFace,origin:.zero,screen:monitor,neighbors:[CGRect(x:0,y:10,width:1000,height:850)])==nil)
            precondition(makePetDock(face:CGRect(x:-1205,y:130,width:99,height:99),origin:.zero,screen:monitor,neighbors:[])==nil)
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
                        PetPeekView(side:side,width:side.vertical ? PetDock.peekDepth : PetDock.peekBreadth,height:side.vertical ? PetDock.peekBreadth : PetDock.peekDepth)
                    }
                }.padding(15).background(Color(red:0.10,green:0.09,blue:0.13))
                let renderer=ImageRenderer(content:sample);renderer.scale=2
                guard let cg=renderer.cgImage else {fatalError("tab preview")}
                try! NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:pathname))
            }
            let reserved=CGRect(x:0,y:54,width:1512,height:895)
            for (edge,pointer,face) in [
                (PetEdge.top,CGPoint(x:670,y:946),CGRect(x:638,y:898,width:60,height:60)),
                (.bottom,CGPoint(x:670,y:57),CGRect(x:638,y:45,width:60,height:60))
            ] {
                let dock=makePetDock(face:face,origin:.zero,screen:reserved,neighbors:[],physicalScreen:actual,pointer:pointer)
                precondition(dock?.side == edge && reserved.contains(dock!.tabFrame))
                precondition(dock!.tabFrame.width == PetDock.peekBreadth && dock!.tabFrame.height == PetDock.peekDepth)
            }
            func opaquePixels<V:View>(_ view:V)->Int {
                let renderer=ImageRenderer(content:view)
                guard let cg=renderer.cgImage,let png=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]),
                      let bitmap=NSBitmapImageRep(data:png) else {fatalError("missing miniature")}
                return (0..<bitmap.pixelsHigh).reduce(0) { total,y in
                    total+(0..<bitmap.pixelsWide).filter{(bitmap.colorAt(x:$0,y:y)?.alphaComponent ?? 0)>0.45}.count
                }
            }
            precondition(CompanionDelegate.sizes == [36,66,96,126,156,192])
            for (saved,expected) in [(60.0,36.0),(44,36),(36,36),(78,66),(66,66),(103,96),(96,96),(126,126),(156,156),(192,192),(15,96)] {
                precondition(CompanionDelegate.resolvedSize(saved)==expected)
            }
            // Pomodoro controller, cycle transitions, inbox command, state file, and tucked HUD placement
            let pomDir = FileManager.default.temporaryDirectory.appendingPathComponent("alya-pom-test-\(UUID().uuidString)")
            try! FileManager.default.createDirectory(at: pomDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: pomDir) }
            let pomFile = pomDir.appendingPathComponent("companion-pomodoro.json")
            let pom = PomodoroController(defaults: defaults, stateFileURL: pomFile)
            let validPomCmd = PomodoroCommand(action: "start", workMinutes: 20, breakMinutes: 10, longBreakMinutes: 25, periods: 2, showTimer: true, workSound: "tink", breakSound: "glass")
            precondition(Command(id: uuid, kind: .pomodoro, text: nil, expiresAt: now + 10, pomodoro: validPomCmd).valid)
            let badPomCmd = PomodoroCommand(action: "explode", workMinutes: nil, breakMinutes: nil, longBreakMinutes: nil, periods: nil, showTimer: nil, workSound: nil, breakSound: nil)
            precondition(!Command(id: uuid, kind: .pomodoro, text: nil, expiresAt: now + 10, pomodoro: badPomCmd).valid)
            pom.apply(validPomCmd)
            precondition(pom.phase == .work && pom.currentPeriod == 1 && pom.config.workMinutes == 20 && pom.config.breakMinutes == 10 && pom.config.longBreakMinutes == 25 && pom.config.periods == 2)
            pom.pause()
            precondition(pom.paused)
            pom.resume()
            precondition(!pom.paused)
            pom.advancePhase()
            precondition(pom.phase == .shortBreak && pom.currentPeriod == 1)
            pom.advancePhase()
            precondition(pom.phase == .work && pom.currentPeriod == 2)
            pom.advancePhase()
            precondition(pom.phase == .longBreak && pom.currentPeriod == 2)
            pom.advancePhase()
            precondition(pom.phase == .work && pom.currentPeriod == 1)
            let snapData = try! Data(contentsOf: pomFile)
            let decodedSnap = try! JSONDecoder().decode(PomodoroStateSnapshot.self, from: snapData)
            precondition(decodedSnap.phase == .work && decodedSnap.running && decodedSnap.totalPeriods == 2 && decodedSnap.workSound == "tink" && decodedSnap.breakSound == "glass")
            let hudSize = CGSize(width: 112, height: 32)
            let hudFree = pomodoroHUDFrame(avatar: CGRect(x: 400, y: 400, width: 96, height: 96), peek: nil, isTucked: false, bounds: usable, size: hudSize)
            let hudTucked = pomodoroHUDFrame(avatar: nil, peek: CGRect(x: usable.maxX - 18, y: 420, width: 18, height: 36), isTucked: true, bounds: usable, size: hudSize)
            precondition(usable.contains(hudFree) && usable.contains(hudTucked))
            pom.stop()
            precondition(!pom.isActive)
            let tinyInk=opaquePixels(OriginalNeutralFace(size:36).frame(width:60,height:60))
            let oldTinyInk=opaquePixels(OriginalNeutralFace(size:60).frame(width:90,height:90))
            precondition(120<tinyInk && tinyInk<oldTinyInk*2/3)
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
            let whole=opaquePixels(OriginalNeutralFace(size:PetDock.peekArtSize).frame(width:PetDock.peekBreadth,height:PetDock.peekBreadth).clipped())
            precondition(whole>100)
            let lowerHalf=opaquePixels(PetPeekView(side:.bottom,width:PetDock.peekBreadth,height:PetDock.peekDepth))
            let expectedShift=PetDock.peekDepth/2-PetDock.peekCenterInset
            for side in PetEdge.allCases {
                let half=opaquePixels(PetPeekView(side:side,width:side.vertical ? PetDock.peekDepth : PetDock.peekBreadth,height:side.vertical ? PetDock.peekBreadth : PetDock.peekDepth))
                precondition(half*100/whole >= 18 && half*100/whole <= 82)
                precondition(abs(half-lowerHalf)*100/max(1,lowerHalf) < 20)
                let d=petPeekOffset(side,CGSize(width:side.vertical ? PetDock.peekDepth : PetDock.peekBreadth,height:side.vertical ? PetDock.peekBreadth : PetDock.peekDepth))
                precondition(abs(d.x-expectedShift*sin(side.peekAngle))<0.0001 && abs(d.y+expectedShift*cos(side.peekAngle))<0.0001)
            }
            precondition(left!.tabFrame.midY == left!.openFace.midY+8)
            precondition(right!.tabFrame.midY == right!.openFace.midY+8)
            precondition(bottom!.tabFrame.minY == bottom!.screen.minY)
            precondition(top!.tabFrame.maxY == top!.screen.maxY-1)
            let bottomRender=ImageRenderer(content:PetPeekView(side:.bottom,width:PetDock.peekBreadth,height:PetDock.peekDepth))
            guard let bottomCG=bottomRender.cgImage,
                  let bottomPNG=NSBitmapImageRep(cgImage:bottomCG).representation(using:.png,properties:[:]),
                  let bottomBitmap=NSBitmapImageRep(data:bottomPNG) else {fatalError("bottom preview missing")}
            let midX=Int(PetDock.peekBreadth/2), maxY=Int(PetDock.peekDepth)-1
            precondition(((maxY-10)...maxY).contains { (bottomBitmap.colorAt(x:midX,y:$0)?.alphaComponent ?? 0) > 0.85 })
            precondition(bottomBitmap.colorAt(x:0,y:maxY)!.alphaComponent==0)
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
            // Upgrade 57 checks: circular petting (ignoring left-right shake), working/idle, card history, copy button, DND/calls, inbox file reader
            var pet = PetGestureDetector()
            let petCenter = CGPoint(x: 100, y: 100)
            // Left-right shaking must NOT trigger petting
            for i in 0..<8 {
                let x: CGFloat = (i % 2 == 0) ? 70 : 130
                precondition(!pet.feed(point: CGPoint(x: x, y: 100), center: petCenter, now: 10.0 + Double(i) * 0.08))
            }
            // Smooth circle around center MUST trigger petting
            var petTriggered = false
            for i in 0..<24 {
                let a = Double(i) * (.pi / 8.0)
                let pt = CGPoint(x: petCenter.x + CGFloat(cos(a) * 32), y: petCenter.y + CGFloat(sin(a) * 32))
                if pet.feed(point: pt, center: petCenter, now: 12.0 + Double(i) * 0.05) {
                    petTriggered = true
                    break
                }
            }
            precondition(petTriggered)
            // Cooldown prevents immediate re-trigger
            for i in 0..<20 {
                let a = Double(i) * (.pi / 8.0)
                let pt = CGPoint(x: petCenter.x + CGFloat(cos(a) * 32), y: petCenter.y + CGFloat(sin(a) * 32))
                precondition(!pet.feed(point: pt, center: petCenter, now: 13.5 + Double(i) * 0.05))
            }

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

            // Upgrade 58/65 checks: 6 SignatureMotions, Animations submenu, Hotkeys, BotAssets
            precondition(SignatureMotion.allCases.count == 6)
            precondition(MotionClip.supported.count == 14)
            let animMenu = histDelegate.animationsMenuItem()
            precondition(animMenu.title == "Анимации" && (animMenu.submenu?.items.count ?? 0) >= 13)
            precondition(GlobalHotKeyManager.Action.allCases.count == 8)
            precondition(ControlCenterTab.allCases.contains(.macUtilities))
            precondition(AIProviderKind.allCases.count == 8 && AITaskRole.allCases.count == 4)
            precondition(AIProviderKind.deepseek.builtInModels.contains("deepseek-flash") && AIProviderKind.agyCLI.isCLI)
            var shake = CursorShakeDetector()
            precondition(!shake.feed(point: CGPoint(x: 100, y: 100), at: 1.00))
            precondition(!shake.feed(point: CGPoint(x: 200, y: 102), at: 1.08))
            precondition(!shake.feed(point: CGPoint(x: 100, y: 100), at: 1.16))
            precondition(!shake.feed(point: CGPoint(x: 200, y: 102), at: 1.24))
            precondition(!shake.feed(point: CGPoint(x: 100, y: 100), at: 1.32))
            precondition(shake.feed(point: CGPoint(x: 200, y: 102), at: 1.40))
            precondition(!shake.feed(point: CGPoint(x: 100, y: 100), at: 1.48))
            precondition(parseQuickTimerInput("15") == QuickTimerParsed(seconds: 900, label: nil))
            precondition(parseQuickTimerInput("45с") == QuickTimerParsed(seconds: 45, label: nil))
            precondition(parseQuickTimerInput("1ч 20м забрать кофе") == QuickTimerParsed(seconds: 4800, label: "забрать кофе"))
            precondition(parseQuickTimerInput("в 19:30 созвон")?.label == "созвон")
            precondition(parseQuickTimerInput("привет") == nil)
            let hkProbe = GlobalHotKeyManager { _ in }
            hkProbe.register()
            hkProbe.unregister()
            precondition(!hkProbe.isRegistered)

            // Ambient motion is continuous and bounded, particles fit in the panel.
            let kf = ambientKeyframes(pivot: CGPoint(x: 100, y: 35), anchor: .zero, up: 1)
            for m in [kf.breath.0, kf.breath.1, kf.sway.0, kf.sway.1] {
                let fixed = applyTransform(m, CGPoint(x: 100, y: 35))
                precondition(abs(fixed.x - 100) < 0.001 && abs(fixed.y - 35) < 0.001)
            }
            let swayTop = applyTransform(kf.sway.1, CGPoint(x: 100, y: 138))
            precondition(abs(swayTop.x - 100) < 2.5 && abs(swayTop.x - 100) > 1.0)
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
                save("bot3d-angles", HStack(spacing: 6) {
                    stage(103, BotBodyFace(size: 103, mood: .neutral(blink: 0, lookX: 0, lookY: 0, sly: 0.4), yaw: 0, pitch: 0))
                    stage(103, BotBodyFace(size: 103, mood: .neutral(blink: 0, lookX: 0.4, lookY: 0, sly: 0.4), yaw: 32, pitch: -6))
                    stage(103, BotBodyFace(size: 103, mood: .wink(1), yaw: -28, pitch: 8))
                    stage(103, BotBodyFace(size: 103, mood: .happy(1), yaw: 160, pitch: 0))
                })
                save("bot3d-skins", HStack(spacing: 6) {
                    stage(103, BotBodyFace(size: 103, mood: .neutral(blink: 0, lookX: 0, lookY: 0, sly: 0.4), skin: .obsidian, eyeColor: .ice, visorLabel: "24:59"))
                    stage(103, BotBodyFace(size: 103, mood: .happy(1), skin: .ceramic, eyeColor: .mint, yaw: 18))
                    stage(103, BotBodyFace(size: 103, mood: .wink(1), skin: .copper, eyeColor: .amber, yaw: -18))
                    stage(103, BotBodyFace(size: 103, mood: .neutral(blink: 0, lookX: 0, lookY: 0, sly: 0.3), skin: .smoked, eyeColor: .lavender, yaw: 24))
                })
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

            // Autonomous Lid Awake, MagSafe LED & Schedule Engine checks
            precondition(MagSafeLEDMode.fromSMCByte("0") == .system && MagSafeLEDMode.fromSMCByte("1") == .off && MagSafeLEDMode.fromSMCByte("3") == .green && MagSafeLEDMode.fromSMCByte("4") == .orange && MagSafeLEDMode.fromSMCByte("19") == .blinkOff)
            let midnightWin = ScheduleWindow(weekdays: [1, 2, 3, 4, 5, 6, 7], startMinute: 23 * 60, endMinute: 8 * 60, action: MagSafeLEDMode.off.rawValue)
            precondition(midnightWin.matches(weekday: 1, minuteOfDay: 23 * 60 + 30))
            precondition(midnightWin.matches(weekday: 2, minuteOfDay: 3 * 60))
            precondition(!midnightWin.matches(weekday: 2, minuteOfDay: 12 * 60))
            var lidCfg = LidAwakeSettingsModel()
            lidCfg.requested = true; lidCfg.acOnly = true
            let pausedAC = AutonomousPolicy.evaluateLidAwake(settings: lidCfg, power: LidAwakePowerInfo(batteryPercent: 80, onAC: false), thermal: "nominal", now: Date())
            precondition(pausedAC.state == "paused_power")
            let enabledAC = AutonomousPolicy.evaluateLidAwake(settings: lidCfg, power: LidAwakePowerInfo(batteryPercent: 80, onAC: true), thermal: "nominal", now: Date())
            precondition(enabledAC.state == "enabled")
            let pausedThermal = AutonomousPolicy.evaluateLidAwake(settings: lidCfg, power: LidAwakePowerInfo(batteryPercent: 80, onAC: true), thermal: "serious", now: Date())
            precondition(pausedThermal.state == "paused_thermal")
            var msCfg = MagSafeConfigModel()
            msCfg.manualMode = MagSafeLEDMode.green.rawValue
            msCfg.timerMode = MagSafeLEDMode.orange.rawValue
            msCfg.timerExpiresAt = Date().timeIntervalSince1970 + 300
            precondition(AutonomousPolicy.resolveMagSafeMode(config: msCfg, automationMode: .blinkFast, automationExpiresAt: nil, now: Date()) == .orange)
            msCfg.timerExpiresAt = nil
            precondition(AutonomousPolicy.resolveMagSafeMode(config: msCfg, automationMode: .blinkFast, automationExpiresAt: nil, now: Date()) == .blinkFast)
            precondition(AutonomousPolicy.resolveMagSafeMode(config: msCfg, automationMode: nil, automationExpiresAt: nil, now: Date()) == .green)
            precondition(formatDurationCompact(3660) == "1ч 1м" && formatDurationCompact(900) == "15м" && formatDurationCompact(45) == "45с")
            let quickPom = histDelegate.quickPomodoroMenuItem()
            let quickLid = histDelegate.quickLidAwakeMenuItem()
            let quickMag = histDelegate.quickMagSafeMenuItem()
            precondition((quickPom.submenu?.items.count ?? 0) >= 3 && (quickLid.submenu?.items.count ?? 0) >= 6 && (quickMag.submenu?.items.count ?? 0) >= 5)
            let ccModel = ControlCenterModel(delegate: histDelegate, utilities: histDelegate.systemUtilities)
            precondition(ccModel.selectedTab == .overview)
            precondition(GlobalHotKeyManager.Action.allCases.contains(.toggleMicMute))
            histDelegate.figure.micMuted = true
            precondition(histDelegate.figure.activeVisorLabel == nil && histDelegate.figure.ringAlertActive)
            histDelegate.figure.micMuted = false
            _ = SystemHealthMonitor.detectActiveVPNInterfaces()
            let pomInt = PomodoroIntegrationController(defaults: defaults)
            precondition(pomInt.workLEDMode == MagSafeLEDMode.orange.rawValue && pomInt.breakLEDMode == MagSafeLEDMode.green.rawValue)
            let wav = wrapPCM16AsWAV(Data(repeating: 0, count: 480), sampleRate: 24_000, channels: 1)
            precondition(wav.count == 524 && String(data: wav.prefix(4), encoding: .ascii) == "RIFF" && String(data: wav[8..<12], encoding: .ascii) == "WAVE")
            precondition(parseSampleRate(fromMimeType: "audio/L16;codec=pcm;rate=24000") == 24_000)
            precondition(parseSampleRate(fromMimeType: "audio/L16;rate=16000") == 16_000)
            precondition(VoiceTTSProvider.openai.modelPresets.contains("gpt-4o-mini-tts") && VoiceTTSProvider.gemini.modelPresets.contains("gemini-3.8-flash-tts"))
            precondition(VoiceTTSProvider.allCases.contains(.local) && !VoiceTTSProvider.local.requiresAPIKey && !availableLocalVoices().isEmpty)
            // Verify that a fast pointer reversal is led by the eyes, with a
            // single lift of the brow and no smile away from the portrait.
            for rate: Float in [30, 60] {
                var tracking = LivePortraitTracking()
                var focus = LivePortraitAttention()
                let eyes = LivePortraitEyePoseBox()
                func point(_ x: Float, near: Bool = false, still: Float = 0, active: Bool = true) {
                    let target = SIMD2<Float>(x, 0)
                    tracking.track(target, idle: false, preparing: false, dt: 1 / rate)
                    focus.update(cursor: target, target: target, facing: tracking.facing, distance: near ? 0.6 : 3,
                                 still: still, jitter: .zero, dt: 1 / rate, active: active)
                }
                for _ in 0..<Int(rate) { point(0.68) }
                precondition(focus.brow == 0)
                point(-0.68)
                precondition(focus.lead(for: eyes).x < -0.015 && tracking.facing.x > 0)
                for _ in 0..<Int(rate * 0.13) { point(-0.68) }
                precondition(focus.brow > 0.3 && focus.smile == 0)
                for _ in 0..<Int(rate) { point(0, near: true) }
                precondition(focus.smile > 0.4 && focus.brow < 0.01)
                for i in 0..<Int(rate * 3) { point(0, near: true, still: Float(i) / rate) }
                precondition(focus.smile < 0.01)
                point(0.92, active: false)
                point(-0.9)
                precondition(focus.brow < 0.01)
            }
            for rate: Float in [30, 60, 120] {
                let curve = (0...Int(rate)).map { LivePortraitBlink.closure(at: Float($0) / rate / 0.142) }
                precondition(curve.first == 0 && curve.last == 0 && curve.max()! > 0.8)
                precondition(curve.filter { $0 > 0.95 }.count <= Int(rate * 0.035))
            }
            var timer = LivePortraitBlink()
            let clock = CACurrentMediaTime() + 10
            for delay in [0.0, 0.05, 0.12, 0.28] {
                let amount = timer.update(now: clock + delay, position: .zero, speed: 0,
                                          speaking: false, cue: false, ownsLids: delay < 0.1)
                precondition(amount == 0)
            }
            do {
                let face = LivePortraitFaceFit(aperture: SIMD2(0.35, 0.29), iris: .zero, mouthWidth: 0.9, jawDepth: 1.6)
                let narrow = LivePortraitFaceFit(aperture: SIMD2(0.18, 0.23), iris: SIMD2(0.16, 0.1), mouthWidth: 0.8, jawDepth: 1.5)
                var grid = Array(repeating: Array<LivePortraitFaceFit?>(repeating: narrow, count: LivePortraitLayout.gridCols),
                                 count: LivePortraitLayout.gridRows)
                let row = LivePortraitLayout.centerRow, col = LivePortraitLayout.centerCol
                grid[row][col] = nil
                let rest = LivePortraitControl(smile: 0.16)
                precondition(LivePortraitPoseFit(grid).apply(rest, row: 0, col: 0).lidBias == .zero)
                grid[row][col] = face
                let fit = LivePortraitPoseFit(grid)
                let center = fit.apply(rest, row: row, col: col)
                precondition(center.lidBias == .zero && center.irisBias == .zero && face.expression(rest).smile == rest.smile)
                let edge = fit.apply(rest, row: row * 2, col: col * 2)
                precondition(edge.lidBias.x >= -3.6 && edge.lidBias.x < edge.lidBias.y && edge.irisBias.x < 0)
                let closed = fit.apply(LivePortraitControl(blink: 16.5), row: row * 2, col: col * 2, blink: 16.5)
                precondition(closed.irisBias == .zero && closed.lidBias == (face.lidScale - 1) * 16.5)
                let eyes = LivePortraitEyePoseBox()
                let cap = LivePortraitFaceFit.contourScale(rest: eyes, pose: eyes,
                    neutralMouth: SIMD4(0.5, 0.58, 0.13, 0), mouth: SIMD4(0.5, 0.54, 0.15, 0))
                precondition(cap == .zero)
            }
            for (index, point) in LivePortraitLayout.blinkAnchors.enumerated() {
                let position = SIMD2(Float(point.1), Float(point.0))
                let diagonalUp = point.0 == 0 && point.1 != LivePortraitLayout.centerCol
                precondition(LivePortraitBlink.nearest(to: position) == (diagonalUp ? 0 : index))
            }
            for rate: Float in [30, 60] {
                var preview = LivePortraitExpression()
                for i in 0...Int(rate * 0.30) {
                    preview.update(.pout, elapsed: Float(i) / rate, duration: 1.4, peak: 1, dt: 1 / rate, preview: true)
                }
                precondition(preview.detail.z > 0.95)
            }
            for rate: Float in [30, 60] {
                for mood in [LivePortraitReaction.flustered, .skeptical, .stifledLaugh] {
                    var gesture = LivePortraitExpression()
                    var pressed: Float = 0, closed: Float = 0
                    for i in 0...Int(rate * 0.82) {
                        gesture.update(mood, elapsed: Float(i) / rate, duration: 1.65, peak: 1, dt: 1 / rate, preview: true)
                        pressed = max(pressed, gesture.lipPress)
                        closed = max(closed, gesture.face.z)
                        precondition(gesture.face.z == gesture.face.w && gesture.frames.w == 0)
                    }
                    switch mood {
                    case .flustered: precondition(closed > 0.8 && gesture.face.x > 0.7)
                    case .skeptical: precondition(pressed > 0.6 && gesture.detail.y > 0 && gesture.face.x < 0)
                    default: precondition(pressed > 0.8 && gesture.lipPress < 0.1 && gesture.face.x > 0.8)
                    }
                    for _ in 0..<Int(rate / 2) {
                        gesture.update(.none, elapsed: 0, duration: 0, peak: 0, dt: 1 / rate)
                    }
                    precondition(gesture.face == .zero && gesture.detail == .zero && gesture.glance == .zero && gesture.lipPress == 0)
                }
            }
            // Both front-only expressions must release cleanly on interruption.
            for mood in [LivePortraitReaction.sly, .pout] {
                var gesture = LivePortraitExpression()
                for i in 0...48 {
                    gesture.update(mood, elapsed: Float(i) / 60, duration: 2.2, peak: 1, dt: 1 / 60)
                }
                precondition(gesture.frames.w == 0 && gesture.face.z == 0 && gesture.face.w == 0)
                if mood == .sly {
                    precondition(gesture.detail.x > gesture.face.x && gesture.detail.y < 0 && gesture.detail.w < 0)
                } else {
                    precondition(gesture.face.x < 0 && gesture.detail.z > 0.9)
                }
                for _ in 0..<30 {
                    gesture.update(.none, elapsed: 0, duration: 0, peak: 0, dt: 1 / 60)
                }
                precondition(gesture.face == .zero && gesture.detail == .zero)
            }
            for rate: Float in [30, 60] {
                for mood in LivePortraitReaction.allCases where mood != .none {
                    var expression = LivePortraitExpression()
                    var active = false
                    for i in 0...Int(rate * 2) {
                        expression.update(mood, elapsed: Float(i) / rate, duration: 2, peak: 1,
                                          dt: 1 / rate, preview: true, extended: true)
                        let frame = expression.frames
                        active = active || frame.w == 1
                        precondition(frame.x >= 0 && frame.y >= 0 && max(frame.x, frame.y) < Float(LivePortraitLayout.totalSlices))
                        precondition(expression.face == .zero && expression.detail == .zero)
                    }
                    precondition(active && expression.frames.w == 0)
                    expression.update(.none, elapsed: 0, duration: 0, peak: 0, dt: 1 / rate, extended: true)
                    precondition(expression.frames.w == 0)
                    for i in 0...Int(rate * 0.4) {
                        expression.update(mood, elapsed: Float(i) / rate, duration: 2, peak: 1,
                                          dt: 1 / rate, extended: true)
                    }
                    for _ in 0..<Int(rate * 0.2) {
                        expression.update(.none, elapsed: 0, duration: 0, peak: 0, dt: 1 / rate, extended: true)
                    }
                    precondition(expression.frames.w == 0)
                }
            }
            // Diagonal tracking must preserve horizontal range yet leave
            // clearance at the corners. A full reversal must settle without
            // hitting the opposite boundary or moving after the stop.
            var poses = Array(repeating: Array(repeating: LivePortraitEyePoseBox(), count: 11), count: 7)
            poses[3][10].leftCenter.x += 0.10
            poses[3][10].rightCenter.x += 0.10
            for rate: Float in [30, 60] {
                var neck = LivePortraitTracking(eyes: poses)
                let side = neck.headDirection(SIMD2(1, 0))
                let corner = neck.headDirection(SIMD2(1, -1))
                for sign: Float in [-1, 1] {
                    let vertical = neck.headDirection(SIMD2(0, sign))
                    precondition(vertical == SIMD2(0, sign))
                    var last: Float = 0
                    for step in 0...100 {
                        let t = Float(step) / 100
                        let pitch = neck.headDirection(SIMD2(0, sign * t)).y * sign
                        precondition(pitch >= last && pitch <= 1)
                        last = pitch
                    }
                }
                precondition(side.x == 1 && corner.x == side.x && abs(corner.y + 2.0 / 3.0) < 0.001)
                precondition(neck.headDirection(SIMD2(0.5, 0)).x < -neck.headDirection(SIMD2(-0.5, 0)).x)
                precondition(abs(LivePortraitTracking.cursorAxis(-92, span: 92) + 1) < 0.001)
                precondition(LivePortraitTracking.cursorAxis(0, span: 0) == 0)
                for _ in 0..<Int(rate) { neck.track(SIMD2(-1, 1), idle: false, preparing: false, dt: 1 / rate) }
                let distance = simd_distance(neck.facing, corner)
                var previousSpeed: Float = 0
                for frame in 1...Int(rate) {
                    let previous = neck.facing
                    neck.track(SIMD2(1, -1), idle: false, preparing: false, dt: 1 / rate)
                    let speed = simd_distance(previous, neck.facing) * rate
                    let remaining = simd_distance(neck.facing, corner)
                    precondition(speed < 10.5)
                    // Cover 90% of a full reversal within 1/3 s, then brake monotonically.
                    if frame >= Int(rate) / 3 { precondition(remaining < distance * 0.1) }
                    if simd_distance(previous, corner) < distance * 0.1 {
                        precondition(speed <= previousSpeed + 0.0001)
                    }
                    previousSpeed = speed
                    precondition(neck.facing.x < corner.x + 0.001 && neck.facing.y > corner.y - 0.001)
                }
                precondition(simd_distance(neck.facing, corner) < 0.001 && !neck.moving)
            }
            // Small movements on either side sample the same centre pose.
            let blend = LivePortraitTracking.textureBlend
            precondition(blend(SIMD2(-0.2, 0.1), SIMD2(0.8, 0.1)) == SIMD2(1, 0))
            precondition(blend(SIMD2(0.2, -0.1), SIMD2(0.2, 0.9)) == SIMD2(0, 1))
            precondition(simd_distance(blend(SIMD2(-2.4, 0.2), SIMD2(0.6, 0.2)), SIMD2(0.6, 0.2)) < 1e-5)
            // The seam on a lower incisor descends as the jaw opens.
            // A fixed reflection or a featureless lip is insufficient.
            func movingIncisors(_ motion: Int, seam: Bool) -> LivePortraitTeeth.Reference? {
                let stride = 128 * 96
                var samples = Array(repeating: SIMD2<Float>(0.15, 0.45), count: 9 * stride)
                let heights = (0...8).map { Float($0) * 0.04 }
                for i in 4...8 {
                    let peak = 9 + motion * (i - 4)
                    for y in -2...2 {
                        for x in -11...11 {
                            let value: Float = 0.75 - 0.1 * Float(abs(y)) - (seam && x == 0 ? 0.11 : 0)
                            samples[i * stride + (26 + peak + y) * 128 + 64 + x] = SIMD2(value, 0.15)
                        }
                    }
                }
                return LivePortraitTeeth.lowerArch(samples, stride: stride, heights: heights)?.1
            }
            let incisors = movingIncisors(2, seam: true)
            precondition(incisors?.slices.x == 0 && incisors?.slices.y != 0)
            precondition(abs((incisors?.geometry.x ?? 0) - 0.5) < 0.01)
            precondition(movingIncisors(0, seam: true) == nil && movingIncisors(2, seam: false) == nil)
            // The same sound and punctuation should lead to different reactions
            // on the interjection itself, before the next word is audible.
            let spoken: [Float] = (0..<16000).map { i in
                (4000..<8000).contains(i) ? 0 : 0.2 * sin(0.1 * Float(i))
            }
            func reading(_ line: String) -> [LivePortraitVoicePose] {
                spoken.withUnsafeBufferPointer { LivePortraitVoicePose.analyze($0, rate: 16000, text: line) }
            }
            precondition(reading("Ой, как красиво!")[11].expression.x > 0)
            precondition(reading("Ой, как страшно!")[11].expression.x < 0)
            precondition(reading("Не очень красиво.").allSatisfy { $0.expression.x == 0 })
            precondition(reading("Мне нравится").contains { $0.expression.x > 0 })
            precondition(reading("Мне не нравится").contains { $0.expression.x < 0 })
            let nowTS = Date().timeIntervalSince1970
            precondition(Command(id: UUID(), kind: .speak, text: "Привет", expiresAt: nowTS + 15, instructions: "тепло").valid)
            precondition(Command(id: UUID(), kind: .timer, text: nil, expiresAt: nowTS + 15, timer: TimerCommand(action: "start", seconds: 300, label: "Чай")).valid)
            precondition(Command(id: UUID(), kind: .dnd, text: nil, expiresAt: nowTS + 15, dnd: DNDCommand(action: "on", minutes: 30)).valid)
            precondition(Command(id: UUID(), kind: .magsafe, text: nil, expiresAt: nowTS + 15, magsafe: MagSafeCommand(mode: "green", minutes: 10)).valid)
            precondition(Command(id: UUID(), kind: .petSelect, text: nil, expiresAt: nowTS + 15, pet: PetSelectCommand(id: "cat-1", skin: "obsidian", eyeColor: "mint", random: nil)).valid)
            precondition(Command(id: UUID(), kind: .shelfAdd, text: nil, expiresAt: nowTS + 15, shelf: ShelfAddCommand(text: "Заметка", url: nil, title: nil)).valid)
            precondition(Command(id: UUID(), kind: .petlink, text: nil, expiresAt: nowTS + 15, petlink: PetLinkCommand(action: "reaction", text: nil, effect: "heart", title: nil, style: nil, toPeerId: nil)).valid)
            precondition(Command(id: UUID(), kind: .cleanMode, text: nil, expiresAt: nowTS + 15, cleanMode: CleanModeCommand(seconds: 30)).valid)

            print("Native edge, upgrade 57/58/59, and immediate exit checks OK")
            exit(0)
        }
        let app = NSApplication.shared
        let showDock = UserDefaults.standard.bool(forKey: CompanionBranding.dockIconEnabledKey)
        app.setActivationPolicy(showDock ? .regular : .accessory)
        let delegate = CompanionDelegate()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}


