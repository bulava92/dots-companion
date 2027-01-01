import AppKit
import Combine
import SwiftUI

final class AIAskFloatingPanel: SmoothScrollWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class AIQuickAskWindowController: NSObject, NSWindowDelegate {
    static let pinKey = "window-pin-ai-quick-ask"
    private static let savedPosXKey = "ai-quick-ask-pos-x"
    private static let savedPosTopYKey = "ai-quick-ask-pos-top-y"
    private var panel: AIAskFloatingPanel?
    private var hosting: NSHostingController<AIQuickAskView>?
    private var measuredHeight: CGFloat = 0
    private var pendingRefit: DispatchWorkItem?
    private var sizeCancellables = Set<AnyCancellable>()
    private var isProgrammaticMove = false
    private var pasteMonitor: Any?
    private var dragMonitor: Any?
    private var dragAnchorScreen: NSPoint?
    private var dragAnchorOrigin: NSPoint = .zero
    private var didDragWindow = false
    private weak var lastDelegate: CompanionDelegate?
    let vm = AIQuickAskViewModel()

    var isVisible: Bool { panel?.isVisible == true }

    func setPinned(_ pinned: Bool) {
        panel?.level = pinned ? .floating : .normal
    }

    func show(delegate: CompanionDelegate, context: AIQuickContext = .plain, autoStartVoice: Bool = false) {
        lastDelegate = delegate
        delegate.figure.card = nil
        vm.delegate = delegate
        vm.onClose = { [weak self] in self?.close() }
        vm.onCaptureScreenshotBegin = { [weak self] in
            self?.panel?.orderOut(nil)
        }
        vm.onCaptureScreenshotEnd = { [weak self] in
            guard let self, let p = self.panel else { return }
            NSApp.activate(ignoringOtherApps: true)
            p.orderFrontRegardless()
            p.makeKeyAndOrderFront(nil)
            self.scheduleRefit(preserveOrigin: true)
        }
        vm.resetFor(context: context, autoStartVoice: autoStartVoice)
        measuredHeight = 0
        installPasteMonitor()
        installDragMonitor()

        if panel == nil {
            let hc = NSHostingController(rootView: AIQuickAskView(
                vm: vm,
                onHeightChange: { [weak self] height in
                    self?.handleMeasuredHeight(height)
                },
                onTogglePin: { [weak self] pinned in
                    self?.setPinned(pinned)
                }
            ))
            hc.sizingOptions = []
            let p = AIAskFloatingPanel(
                contentRect: NSRect(x: 0, y: 0, width: 624, height: 120),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.isReleasedWhenClosed = false
            p.level = UserDefaults.standard.bool(forKey: Self.pinKey) ? .floating : .normal
            p.hidesOnDeactivate = false
            p.isMovable = true
            p.isMovableByWindowBackground = false
            p.delegate = self
            p.contentViewController = hc
            hosting = hc
            panel = p
            bindAutoResize()
        }

        guard let panel else { return }
        positionPanel(panel, near: delegate.avatarFrame(), preserveOrigin: false)
        // Bring AI chat cleanly to front even when another app is active
        NSApp.activate(ignoringOtherApps: true)
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        scheduleRefit(preserveOrigin: false)
    }

    private func handleMeasuredHeight(_ height: CGFloat) {
        guard height > 60 else { return }
        let rounded = ceil(height)
        guard abs(rounded - measuredHeight) >= 2 else { return }
        measuredHeight = rounded
        guard let panel, panel.isVisible else { return }
        positionPanel(panel, near: lastDelegate?.avatarFrame(), preserveOrigin: true)
    }

    private func bindAutoResize() {
        sizeCancellables.removeAll()
        let schedule: () -> Void = { [weak self] in
            self?.scheduleRefit(preserveOrigin: true)
        }
        vm.$messages
            .throttle(for: .milliseconds(120), scheduler: RunLoop.main, latest: true)
            .sink { _ in schedule() }
            .store(in: &sizeCancellables)
        vm.$attachedImages.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
        vm.$context.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
        vm.$errorText.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
        vm.$isBusy.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
        vm.$orchestratorMode.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
        vm.$showMCPTab.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
        vm.$activeOrchestratorSteps.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
        AIVoiceInputController.shared.$state.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
    }

    private func scheduleRefit(preserveOrigin: Bool) {
        pendingRefit?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            self.positionPanel(panel, near: self.lastDelegate?.avatarFrame(), preserveOrigin: preserveOrigin)
        }
        pendingRefit = work
        DispatchQueue.main.async(execute: work)
    }

    func toggle(delegate: CompanionDelegate, context: AIQuickContext = .plain, autoStartVoice: Bool = false) {
        if let panel, panel.isVisible && !autoStartVoice && context == .plain {
            close()
        } else {
            show(delegate: delegate, context: context, autoStartVoice: autoStartVoice)
        }
    }

    func close() {
        removePasteMonitor()
        removeDragMonitor()
        pendingRefit?.cancel()
        pendingRefit = nil
        sizeCancellables.removeAll()
        AIVoiceInputController.shared.cancel()
        AIMCPManager.shared.stopAllStdioSessions()
        vm.showMCPTab = false
        if let p = panel {
            saveWindowPosition(p)
            p.delegate = nil
            p.contentViewController = nil
            p.orderOut(nil)
            panel = nil
        }
        hosting = nil
    }

    func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticMove, let p = panel, p.isVisible else { return }
        saveWindowPosition(p)
    }

    private func installPasteMonitor() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, panel.isKeyWindow else { return event }
            let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "v" {
                if self.vm.pasteImageIfPresent() {
                    return nil
                }
            }
            return event
        }
    }

    private func removePasteMonitor() {
        if let m = pasteMonitor {
            NSEvent.removeMonitor(m)
            pasteMonitor = nil
        }
    }

    private func installDragMonitor() {
        guard dragMonitor == nil else { return }
        dragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, let panel = self.panel, event.window === panel else { return event }
            switch event.type {
            case .leftMouseDown:
                // Only allow dragging from the top header bar so text selection in messages works freely.
                let inHeader = event.locationInWindow.y >= panel.frame.height - 52
                guard inHeader else {
                    self.dragAnchorScreen = nil
                    return event
                }
                let hit = panel.contentView?.hitTest(event.locationInWindow)
                if hit is NSTextView || hit is NSTextField {
                    self.dragAnchorScreen = nil
                    return event
                }
                self.dragAnchorScreen = NSEvent.mouseLocation
                self.dragAnchorOrigin = panel.frame.origin
                self.didDragWindow = false
                return event
            case .leftMouseDragged:
                guard let anchor = self.dragAnchorScreen else { return event }
                let cur = NSEvent.mouseLocation
                let dx = cur.x - anchor.x
                let dy = cur.y - anchor.y
                if !self.didDragWindow && hypot(dx, dy) < 4 { return event }
                self.didDragWindow = true
                panel.setFrameOrigin(NSPoint(x: self.dragAnchorOrigin.x + dx, y: self.dragAnchorOrigin.y + dy))
                self.saveWindowPosition(panel)
                return nil
            case .leftMouseUp:
                self.dragAnchorScreen = nil
                if self.didDragWindow {
                    self.didDragWindow = false
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }

    private func removeDragMonitor() {
        if let m = dragMonitor {
            NSEvent.removeMonitor(m)
            dragMonitor = nil
        }
        dragAnchorScreen = nil
        didDragWindow = false
    }

    private func saveWindowPosition(_ p: NSWindow) {
        UserDefaults.standard.set(Double(p.frame.origin.x), forKey: Self.savedPosXKey)
        UserDefaults.standard.set(Double(p.frame.maxY), forKey: Self.savedPosTopYKey)
    }

    private func savedTopLeftPosition() -> NSPoint? {
        let ud = UserDefaults.standard
        guard ud.object(forKey: Self.savedPosXKey) != nil,
              ud.object(forKey: Self.savedPosTopYKey) != nil else { return nil }
        return NSPoint(x: ud.double(forKey: Self.savedPosXKey), y: ud.double(forKey: Self.savedPosTopYKey))
    }

    private func resolvedTargetHeight(for panel: NSWindow) -> CGFloat {
        if measuredHeight > 60 {
            return min(660, max(96, measuredHeight))
        }
        if let hosting {
            let fitted = hosting.sizeThatFits(in: CGSize(width: 624, height: 680)).height
            if fitted > 60 {
                return min(660, max(96, ceil(fitted)))
            }
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        let fitting = panel.contentView?.fittingSize.height ?? 120
        return min(660, max(96, ceil(fitting)))
    }

    private func positionPanel(_ panel: NSWindow, near avatar: CGRect?, preserveOrigin: Bool) {
        let targetHeight = resolvedTargetHeight(for: panel)
        let size = NSSize(width: 624, height: targetHeight)
        let savedTopLeft = preserveOrigin ? nil : savedTopLeftPosition()
        let screen = (preserveOrigin ? panel.screen : nil)
            ?? savedTopLeft.flatMap { pt in
                NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: pt.x + size.width / 2, y: pt.y - 40)) })
            }
            ?? avatar.flatMap { rect in
                NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) })
            }
            ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var origin: NSPoint
        if preserveOrigin {
            if abs(panel.frame.height - size.height) < 1 && abs(panel.frame.width - size.width) < 1 {
                return
            }
            // Keep top-left corner strictly anchored when panel grows/shrinks
            let topY = panel.frame.maxY
            let x = panel.frame.origin.x
            let y = max(visible.minY + 16, min(visible.maxY - size.height - 16, topY - size.height))
            origin = NSPoint(x: x, y: y)
        } else if let saved = savedTopLeft {
            let x = max(visible.minX + 12, min(visible.maxX - size.width - 12, saved.x))
            let y = max(visible.minY + 12, min(visible.maxY - size.height - 12, saved.y - size.height))
            origin = NSPoint(x: x, y: y)
        } else if let avatar {
            var x = avatar.midX - size.width / 2
            var y = avatar.minY - size.height - 14
            if y < visible.minY + 16 {
                y = avatar.maxY + 14
            }
            x = max(visible.minX + 16, min(visible.maxX - size.width - 16, x))
            y = max(visible.minY + 16, min(visible.maxY - size.height - 16, y))
            origin = NSPoint(x: x, y: y)
        } else {
            origin = NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.midY - size.height / 2 + 80
            )
        }
        isProgrammaticMove = true
        panel.setFrame(NSRect(origin: origin, size: size), display: true, animate: false)
        isProgrammaticMove = false
    }
}

// MARK: - CompanionDelegate AI Brain Actions

extension CompanionDelegate {
    func openAIQuickAsk(context: AIQuickContext = .plain, autoStartVoice: Bool = false) {
        if aiQuickAskController == nil {
            aiQuickAskController = AIQuickAskWindowController()
        }
        aiQuickAskController?.show(delegate: self, context: context, autoStartVoice: autoStartVoice)
    }

    func toggleAIQuickAsk() {
        if aiQuickAskController == nil {
            aiQuickAskController = AIQuickAskWindowController()
        }
        aiQuickAskController?.toggle(delegate: self)
    }

    func startAIVoiceInput() {
        openAIQuickAsk(context: .plain, autoStartVoice: true)
    }

    func openAIForShelfItem(_ item: PetShelfItem) {
        openAIQuickAsk(context: .shelfItem(item), autoStartVoice: false)
    }

    func maybeTriggerSmartDrop(_ item: PetShelfItem, optionHeld: Bool) {
        guard CompanionModulePrefs.aiBrainEnabled,
              optionHeld || AIConfigStore.shared.config.smartDropAutoAnalyze else { return }
        openAIForShelfItem(item)
    }

    func openAIForClipboard() {
        let captured = captureSelectionOrClipboard()
        guard let captured else {
            figure.act(Command(
                id: UUID(),
                kind: .card,
                text: LT("Нет выделенного текста и буфер обмена пуст."),
                expiresAt: Date().timeIntervalSince1970 + 12,
                style: .note
            ))
            return
        }
        openAIQuickAsk(context: .clipboard(text: captured.text, sourceLabel: captured.sourceLabel), autoStartVoice: false)
    }

    private func captureSelectionOrClipboard() -> (text: String, sourceLabel: String)? {
        if AXIsProcessTrusted() {
            let sysWide = AXUIElementCreateSystemWide()
            var focusedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(sysWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
               let focused = focusedRef {
                var selectedRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSelectedTextAttribute as CFString, &selectedRef) == .success,
                   let selected = selectedRef as? String {
                    let trimmed = selected.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        return (trimmed, LT("Выделенный текст"))
                    }
                }
            }
        }
        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !clip.isEmpty {
            return (clip, LT("Буфер обмена"))
        }
        return nil
    }

    @objc func openAIQuickAskAction() { openAIQuickAsk() }
    @objc func startAIVoiceInputAction() { startAIVoiceInput() }
    @objc func openAIForClipboardAction() { openAIForClipboard() }
}
