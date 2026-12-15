import AppKit
import SwiftUI

enum HDRWarningContext {
    case global3D
    case unreadBadge
    case visorEyes
    case customPart

    var shortWarningText: String {
        switch self {
        case .unreadBadge:
            return LT("Статичная HDR-метка на OLED повышает риск выгорания пикселей. Для Mini-LED и IPS безопасно — чуть выше расход батареи и яркость в темноте.")
        case .global3D, .visorEyes, .customPart:
            return LT("На OLED-экранах длительный статичный HDR может ускорять выгорание пикселей. Для Mini-LED и IPS безопасно — чуть выше расход батареи и яркость в темноте.")
        }
    }
}

@MainActor
private final class HDRHoverCardController {
    static let shared = HDRHoverCardController()

    private var panel: NSPanel?
    private weak var attachedParent: NSWindow?
    private var activeToken: UUID?
    private var pendingShowWork: DispatchWorkItem?
    private var scrollObserver: NSObjectProtocol?
    private var resignObserver: NSObjectProtocol?

    private init() {
        let nc = NotificationCenter.default
        scrollObserver = nc.addObserver(
            forName: NSScrollView.willStartLiveScrollNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideAll() }
        }
        resignObserver = nc.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideAll() }
        }
    }

    func scheduleShow(token: UUID, anchorView: NSView, context: HDRWarningContext) {
        pendingShowWork?.cancel()
        activeToken = token
        let work = DispatchWorkItem { [weak self, weak anchorView] in
            MainActor.assumeIsolated {
                guard let self, self.activeToken == token,
                      let view = anchorView,
                      let parentWin = view.window,
                      parentWin.isVisible,
                      !DotsScrollCoordinator.scrolling else { return }
                let winRect = view.convert(view.bounds, to: nil)
                let screenRect = parentWin.convertToScreen(winRect)
                self.showNow(token: token, parentWindow: parentWin, anchorRect: screenRect, context: context)
            }
        }
        pendingShowWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    private func showNow(token: UUID, parentWindow: NSWindow, anchorRect: CGRect, context: HDRWarningContext) {
        guard activeToken == token else { return }

        let cardWidth: CGFloat = 264
        let host = NSHostingView(rootView: HDRWarningTooltipCard(context: context, width: cardWidth))
        host.frame = CGRect(x: 0, y: 0, width: cardWidth, height: 10)
        host.layoutSubtreeIfNeeded()
        let fitted = host.fittingSize
        let size = CGSize(width: cardWidth, height: max(48, ceil(fitted.height)))
        host.frame = CGRect(origin: .zero, size: size)

        let p: NSPanel
        if let existing = panel {
            p = existing
        } else {
            let np = NSPanel(
                contentRect: CGRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            np.isOpaque = false
            np.backgroundColor = .clear
            np.hasShadow = true
            np.ignoresMouseEvents = true
            np.hidesOnDeactivate = true
            np.animationBehavior = .none
            panel = np
            p = np
        }

        if let prevParent = attachedParent, prevParent !== parentWindow {
            prevParent.removeChildWindow(p)
            attachedParent = nil
        }

        let center = CGPoint(x: anchorRect.midX, y: anchorRect.midY)
        let screen = parentWindow.screen ?? NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
        let vf = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 10
        let gap: CGFloat = 7

        var x = anchorRect.midX - size.width * 0.5
        x = min(max(vf.minX + margin, x), vf.maxX - size.width - margin)

        var y = anchorRect.maxY + gap
        if y + size.height > vf.maxY - margin {
            y = anchorRect.minY - size.height - gap
        }
        y = min(max(vf.minY + margin, y), vf.maxY - size.height - margin)

        p.contentView = host
        p.setFrame(CGRect(x: round(x), y: round(y), width: size.width, height: size.height), display: true)
        if attachedParent !== parentWindow {
            parentWindow.addChildWindow(p, ordered: .above)
            attachedParent = parentWindow
        }
        p.orderFront(nil)
    }

    func hide(token: UUID) {
        guard activeToken == token else { return }
        hideAll()
    }

    func hideAll() {
        pendingShowWork?.cancel()
        pendingShowWork = nil
        activeToken = nil
        if let p = panel {
            attachedParent?.removeChildWindow(p)
            attachedParent = nil
            p.orderOut(nil)
        }
    }
}

private struct HDRBadgeAnchorView: NSViewRepresentable {
    let onView: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView(frame: .zero)
        DispatchQueue.main.async { onView(v) }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onView(nsView) }
    }
}

private struct HDRWarningTooltipCard: View {
    let context: HDRWarningContext
    let width: CGFloat
    @ObservedObject private var loc = AppLocalization.shared

    var body: some View {
        Text(context.shortWarningText)
            .font(.system(size: 11.5))
            .lineSpacing(2)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 11)
            .padding(.vertical, 8.5)
            .frame(width: width, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.regularMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
            )
    }
}

struct HDRWarningConfirm {
    @MainActor
    static func confirmEnable(
        context: HDRWarningContext,
        onConfirm: @escaping () -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        HDRHoverCardController.shared.hideAll()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = LT("Включить HDR-свечение?")
        alert.informativeText = context.shortWarningText
        alert.addButton(withTitle: LT("ОК"))
        alert.addButton(withTitle: LT("Отмена"))
        let parentWindow = NSApp.keyWindow ?? NSApp.mainWindow
        if let parentWindow {
            alert.beginSheetModal(for: parentWindow) { response in
                MainActor.assumeIsolated {
                    if response == .alertFirstButtonReturn {
                        onConfirm()
                    } else {
                        onCancel?()
                    }
                }
            }
        } else {
            if alert.runModal() == .alertFirstButtonReturn {
                onConfirm()
            } else {
                onCancel?()
            }
        }
    }
}

struct HDRWarningBadge: View {
    let context: HDRWarningContext
    var compact: Bool = false

    @State private var hovered = false
    @State private var token = UUID()
    @State private var anchorView: NSView?

    var body: some View {
        let iconSize: CGFloat = compact ? 12 : 13
        let amber = Color(red: 0.94, green: 0.65, blue: 0.16)

        Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: iconSize, weight: .medium))
            .foregroundStyle(amber.opacity(hovered ? 1.0 : 0.78))
            .frame(width: compact ? 16 : 18, height: compact ? 16 : 18)
            .scaleEffect(hovered ? 1.08 : 1.0)
            .animation(.easeOut(duration: 0.12), value: hovered)
            .background(HDRBadgeAnchorView { view in anchorView = view })
            .contentShape(Rectangle())
            .onHover { inside in
                if inside && DotsScrollCoordinator.scrolling { return }
                hovered = inside
                DotsScrollCoordinator.setPointer(inside)
                if inside, let view = anchorView {
                    HDRHoverCardController.shared.scheduleShow(token: token, anchorView: view, context: context)
                } else {
                    HDRHoverCardController.shared.hide(token: token)
                }
            }
            .onDisappear {
                if hovered {
                    hovered = false
                    DotsScrollCoordinator.setPointer(false)
                }
                HDRHoverCardController.shared.hide(token: token)
            }
            .accessibilityLabel(context.shortWarningText)
    }
}
