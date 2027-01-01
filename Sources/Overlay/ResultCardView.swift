import AppKit
import Combine
import SwiftUI

let resultTailHeight:CGFloat=8
struct ResultTail:Equatable {
    var x:CGFloat=34
    var pointsDown=true
}
struct SpeechBubbleShape:Shape {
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
    @Published var canCopy=true
    @Published var speakHovering=false
    @Published var canSpeak=false
    @Published var speakTextValue:String?=nil
    @Published var copied=false
    @Published var pressing=false
    @Published var chatHovering=false
    @Published var chatPressing=false
    @Published var canReply=false
    @Published var canOpenChat=false
    @Published var cardHovering=false
    @Published var replyOpen=false
    var onSendReply:((String) -> Void)?
    var onCloseReply:(() -> Void)?
}
let resultInset:CGFloat=17
let resultButtonHeight:CGFloat=33
let resultButtonWidth:CGFloat=158
struct ResultVibrancy:NSViewRepresentable {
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
    var eyeColor:BotEyeColor = .ice
    var lifetime:Double?=nil
    var postedAt:Date?=nil
    var senderName:String?=nil
    var showReplyButton:Bool=false
    var allowChatAction:Bool=true
    var reactionEffect:String?=nil
    var opensFinder:Bool {targetName != nil}
    var messageLines:(primary:String,secondary:String?) {
        let parts=text.split(separator:"\n",maxSplits:1,omittingEmptySubsequences:false)
        return (parts.first.map(String.init) ?? text,parts.count>1 ? String(parts[1]) : nil)
    }
    var actionTitle:String {opensFinder ? LT("Показать в Finder") : LT("Открыть чат")}
    private let ink=Color(red:0.96,green:0.97,blue:0.99)
    private let muted=Color(red:0.68,green:0.71,blue:0.78)
    private var ledAccent: Color {
        switch style {
        case .note: return eyeColor.swiftUIColor
        case .praise: return Color(red:0.40,green:0.95,blue:0.76)
        case .reminder: return Color(red:0.56,green:0.80,blue:1.0)
        case .important: return Color(red:1.0,green:0.68,blue:0.32)
        case .result: return eyeColor.swiftUIColor
        }
    }
    @ObservedObject var motion=ResultCardMotion()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var resultCard:some View {
        VStack(alignment:.leading,spacing:7) {
            CardHeaderRow(style:.result,accent:ledAccent,postedAt:postedAt,motion:motion)
            VStack(alignment:.leading,spacing:2) {
                Text(verbatim:messageLines.primary)
                    .font(.system(size:13.5,weight:.medium,design:.rounded)).foregroundStyle(ink)
                    .lineSpacing(2).frame(maxWidth:.infinity,alignment:.leading)
                    .fixedSize(horizontal:false,vertical:true)
                if let secondary=messageLines.secondary {
                    Text(verbatim:secondary).font(.system(size:12,design:.rounded)).foregroundStyle(muted)
                        .fixedSize(horizontal:false,vertical:true)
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
            if opensFinder || allowChatAction {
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
                    .foregroundStyle(motion.hovering || motion.pressing ? Color.white : ink)
                    .background {
                        let btnShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                        let accent = eyeColor.swiftUIColor
                        btnShape
                            .fill(Color.white.opacity(motion.pressing ? 0.22 : motion.hovering ? 0.16 : 0.06))
                            .overlay(btnShape.fill(accent.opacity(motion.pressing ? 0.24 : motion.hovering ? 0.16 : 0)))
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                (motion.hovering || motion.pressing ? eyeColor.swiftUIColor : Color.white)
                                    .opacity(motion.pressing ? 0.78 : motion.hovering ? 0.62 : 0.18),
                                lineWidth: motion.hovering || motion.pressing ? 1.0 : 0.8
                            )
                    )
                    .shadow(color: eyeColor.swiftUIColor.opacity(motion.hovering || motion.pressing ? 0.38 : 0), radius: 5)
                    .accessibilityElement(children:.combine)
                    .accessibilityAddTraits(.isButton)
                    Spacer(minLength:0)
                }
                .padding(.top,2)
            }
        }
        .padding(resultInset).frame(width:width)
        .padding(motion.tail.pointsDown ? .bottom : .top,resultTailHeight)
        .background(VisorGlass(shape:SpeechBubbleShape(tail:motion.tail),accent:eyeColor.swiftUIColor))
        .modifier(CardEntrance(tail:motion.tail,width:width))
        .animation(reduceMotion ? nil : .easeOut(duration:0.14),value:motion.cardHovering)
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
            NoteCardView(text:text,width:width,style:style,accent:ledAccent,lifetime:lifetime,postedAt:postedAt,senderName:senderName,showReplyButton:showReplyButton,reactionEffect:reactionEffect,motion:motion)
                .accessibilityIdentifier("companion-card")
        }
    }
}
func bubbleFrame(avatar:CGRect,bounds:CGRect,size:CGSize,gap:CGFloat=9,avoid:[CGRect]=[])->CGRect {
    let inset:CGFloat=7
    let safe=bounds.insetBy(dx:inset,dy:inset)
    let w=min(size.width,safe.width),h=min(size.height,safe.height)
    let avoidAbove=avoid.filter{$0.midY >= avatar.midY}
    let avoidBelow=avoid.filter{$0.midY < avatar.midY}
    let aboveAnchor=avoidAbove.map(\.maxY).max() ?? avatar.maxY
    let belowAnchor=avoidBelow.map(\.minY).min() ?? avatar.minY
    let above=max(avatar.maxY,aboveAnchor)+gap
    let below=min(avatar.minY,belowAnchor)-gap-h
    let aboveFits = above+h <= safe.maxY
    let belowFits = below >= safe.minY
    let y:CGFloat
    if avoidAbove.isEmpty && !avoidBelow.isEmpty && aboveFits {
        y = above
    } else if avoidBelow.isEmpty && !avoidAbove.isEmpty && belowFits {
        y = below
    } else if aboveFits {
        y = above
    } else if belowFits {
        y = below
    } else {
        y = (safe.maxY - aboveAnchor > belowAnchor - safe.minY) ? above : below
    }
    let x=min(max(avatar.midX-w/2,safe.minX),safe.maxX-w)
    return CGRect(x:x,y:min(max(y,safe.minY),safe.maxY-h),width:w,height:h)
}
func speechPlacement(avatar:CGRect,bounds:CGRect,size:CGSize,avoid:[CGRect]=[])->(frame:CGRect,tail:ResultTail) {
    var frame=bubbleFrame(avatar:avatar,bounds:bounds,size:size,gap:4,avoid:avoid)
    let safe=bounds.insetBy(dx:7,dy:7)
    frame.origin.x=min(max(safe.minX,avatar.midX-34),safe.maxX-frame.width)
    let x=min(max(avatar.midX-frame.minX,24),max(24,frame.width-24))
    return (frame,ResultTail(x:x,pointsDown:frame.midY>=avatar.midY))
}
func resultCardBounds(_ bounds:NSRect,flipped:Bool,tail:ResultTail)->NSRect {
    let insetAtMinY=flipped ? !tail.pointsDown : tail.pointsDown
    return NSRect(x:bounds.minX,y:bounds.minY+(insetAtMinY ? resultTailHeight : 0),
                  width:bounds.width,height:max(0,bounds.height-resultTailHeight))
}
func resultFooterRect(_ bounds:NSRect, flipped:Bool,tail:ResultTail) -> NSRect {
    let card=resultCardBounds(bounds,flipped:flipped,tail:tail)
    let width=min(resultButtonWidth,max(0,card.width-2*resultInset))
    return NSRect(x:card.minX+resultInset,
           y:flipped ? card.maxY-resultInset-resultButtonHeight : card.minY+resultInset,
           width:width,height:resultButtonHeight)
}
final class CardHost: NSHostingView<Bubble> {
    var dismiss:(() -> Void)?
    var onCardTap:(() -> Void)?
    var onHoverChanged:((Bool) -> Void)?
    var showResult:(() -> Void)?
    var openMiniChat:(() -> Void)?
    var copyText:(() -> Void)?
    var speakText:(() -> Void)?
    private var resultPressed=false
    private var chatPressed=false
    private var bodyPressed=false
    private var buttonCursor=false
    private var hoverArea:NSTrackingArea?
    private var copiedResetTask:Task<Void,Never>?
    private func headerSlotRect(_ slotFromRight: Int) -> NSRect {
        let inset: CGFloat = rootView.style == .result ? resultInset : 14
        let topInset: CGFloat = rootView.style == .result ? resultInset : 12
        let card = resultCardBounds(bounds, flipped: isFlipped, tail: rootView.motion.tail)
        let x = card.maxX - inset - 22 - CGFloat(slotFromRight) * 26
        let y = isFlipped ? card.minY + topInset : card.maxY - topInset - 22
        return NSRect(x: x, y: y, width: 22, height: 22)
    }
    private var closeRect: NSRect { headerSlotRect(0) }
    private var copyRect: NSRect { headerSlotRect(1) }
    private var speakRect: NSRect { headerSlotRect(copyText != nil ? 2 : 1) }
    private var peerChatRect: NSRect {
        headerSlotRect(1 + (copyText != nil ? 1 : 0) + (speakText != nil ? 1 : 0))
    }
    private var peerReplyRect: NSRect {
        let base = 1 + (copyText != nil ? 1 : 0) + (speakText != nil ? 1 : 0)
        return headerSlotRect(base + (openMiniChat != nil ? 1 : 0))
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        if speakText != nil { addCursorRect(speakRect,cursor:.pointingHand) }
        if copyText != nil { addCursorRect(copyRect,cursor:.pointingHand) }
        if showResult != nil || dismiss != nil { addCursorRect(closeRect,cursor:.pointingHand) }
        if onCardTap != nil && !rootView.motion.replyOpen { addCursorRect(resultCardBounds(bounds,flipped:isFlipped,tail:rootView.motion.tail),cursor:.pointingHand) }
        if openMiniChat != nil && rootView.style != .result { addCursorRect(peerChatRect,cursor:.pointingHand) }
        guard showResult != nil else {return}
        addCursorRect(rootView.style == .result ? resultFooterRect(bounds,flipped:isFlipped,tail:rootView.motion.tail) : peerReplyRect,cursor:.pointingHand)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea {removeTrackingArea(hoverArea);self.hoverArea=nil}
        if showResult != nil || copyText != nil || speakText != nil || dismiss != nil {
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
        let onChat=point.map(targetsChat) ?? false
        let onClose=point.map(targetsClose) ?? false
        let onCopy=point.map(targetsCopy) ?? false
        let onSpeak=point.map(targetsSpeak) ?? false
        let inside=point.map { resultCardBounds(bounds,flipped:isFlipped,tail:rootView.motion.tail).contains($0) } ?? false
        if rootView.motion.cardHovering != inside {
            rootView.motion.cardHovering = inside
            onHoverChanged?(inside)
        }
        if rootView.motion.hovering != onResult {rootView.motion.hovering=onResult}
        if rootView.motion.chatHovering != onChat {rootView.motion.chatHovering=onChat}
        if rootView.motion.closeHovering != onClose {rootView.motion.closeHovering=onClose}
        if rootView.motion.copyHovering != onCopy {rootView.motion.copyHovering=onCopy}
        if rootView.motion.speakHovering != onSpeak {rootView.motion.speakHovering=onSpeak}
        if onResult || onChat || onClose || onCopy || onSpeak || (inside && onCardTap != nil && !rootView.motion.replyOpen) {
            if !buttonCursor { DotsScrollCoordinator.setPointer(true); buttonCursor = true }
        } else {restoreCursor()}
    }
    private func restoreCursor() {
        if buttonCursor {DotsScrollCoordinator.setPointer(false);buttonCursor=false}
    }
    func targetsClose(_ p:NSPoint)->Bool {(showResult != nil || dismiss != nil) && closeRect.contains(p)}
    func targetsCopy(_ p:NSPoint)->Bool {copyText != nil && copyRect.contains(p)}
    func targetsSpeak(_ p:NSPoint)->Bool {speakText != nil && speakRect.contains(p)}
    func targetsChat(_ point:NSPoint) -> Bool {
        openMiniChat != nil && rootView.style != .result && peerChatRect.contains(point)
    }
    func targetsResult(_ point:NSPoint) -> Bool {
        guard showResult != nil else { return false }
        return rootView.style == .result
            ? resultFooterRect(bounds,flipped:isFlipped,tail:rootView.motion.tail).contains(point)
            : peerReplyRect.contains(point)
    }
    override func mouseDown(with event:NSEvent) {
        let pt=convert(event.locationInWindow,from:nil)
        if targetsSpeak(pt) {
            speakText?()
            return
        }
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
        if targetsClose(pt) {
            restoreCursor()
            dismiss?()
            return
        }
        resultPressed=targetsResult(pt)
        chatPressed = !resultPressed && targetsChat(pt)
        rootView.motion.pressing=resultPressed
        rootView.motion.chatPressing=chatPressed
        if !resultPressed && !chatPressed && rootView.motion.replyOpen {
            bodyPressed=false
            super.mouseDown(with:event)
            return
        }
        bodyPressed = !resultPressed && !chatPressed
        if bodyPressed && onCardTap == nil {
            bodyPressed=false
            restoreCursor()
            dismiss?()
        }
    }
    override func mouseUp(with event:NSEvent) {
        let wasBody = bodyPressed
        let wasChat = chatPressed
        let wasResult = resultPressed
        defer {resultPressed=false;chatPressed=false;bodyPressed=false;rootView.motion.pressing=false;rootView.motion.chatPressing=false}
        if !wasResult && !wasChat && !wasBody && rootView.motion.replyOpen {
            super.mouseUp(with:event)
            return
        }
        let pt = convert(event.locationInWindow,from:nil)
        if wasResult && targetsResult(pt) {restoreCursor();showResult?();return}
        if wasChat && targetsChat(pt) {restoreCursor();openMiniChat?();return}
        if wasBody && resultCardBounds(bounds,flipped:isFlipped,tail:rootView.motion.tail).contains(pt) {
            restoreCursor()
            if let onCardTap { onCardTap() } else { dismiss?() }
        }
    }
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
    override func hitTest(_ point:NSPoint) -> NSView? {
        if rootView.motion.replyOpen {
            let local = superview != nil ? convert(point, from: superview) : point
            if !targetsClose(local) && !targetsCopy(local) && !targetsSpeak(local) && !targetsChat(local) && !targetsResult(local) {
                return super.hitTest(point)
            }
        }
        return self
    }
}

