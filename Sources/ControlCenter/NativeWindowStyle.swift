import AppKit
import SwiftUI

extension NSWindow.Level {
    /// Above pinned `.floating` windows, below `.modalPanel` and system menus.
    static let petOverlay = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
}

struct WindowVisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .followsWindowActiveState
    var isEmphasized: Bool = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = isEmphasized
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material { nsView.material = material }
        if nsView.blendingMode != blendingMode { nsView.blendingMode = blendingMode }
        if nsView.state != state { nsView.state = state }
        if nsView.isEmphasized != isEmphasized { nsView.isEmphasized = isEmphasized }
    }
}

struct NativeWindowBackground: View {
    var material: NSVisualEffectView.Material = .underWindowBackground
    var tintOpacity: Double = 0.45
    var accent: Color? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            WindowVisualEffect(material: material)
            Color(nsColor: .windowBackgroundColor)
                .opacity(tintOpacity)
            if let accent {
                RadialGradient(
                    colors: [accent.opacity(colorScheme == .dark ? 0.09 : 0.055), .clear],
                    center: .topTrailing,
                    startRadius: 16,
                    endRadius: 380
                )
                .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
    }
}

/// Coordinates scroll-time performance across all macOS windows:
/// 1) Tracks active scrolling (live trackpad scrolls + wheel events) without SwiftUI invalidation.
/// 2) Deduplicates `NSCursor.set()` and suppresses redundant cursor churn during scrolling
///    (critical on macOS when Accessibility custom cursor size/color is enabled, where every
///    `-[NSCursor set]` re-rasterizes the cursor PDF on CPU for 2-12ms).
@MainActor
final class DotsScrollCoordinator {
    static let shared = DotsScrollCoordinator()

    private(set) var isScrolling: Bool = false
    private var liveScrollDepth: Int = 0
    private var settleWorkItem: DispatchWorkItem?
    private weak var lastCursor: NSCursor?
    private var pointerActive: Bool = false
    private var observersInstalled = false
    private var scrollWheelMonitor: Any?

    private init() {
        installObserversIfNeeded()
    }

    static var scrolling: Bool { shared.isScrolling }

    func installObserversIfNeeded() {
        guard !observersInstalled else { return }
        observersInstalled = true
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                self?.beginLiveScroll(window: (note.object as? NSView)?.window)
            }
        }
        nc.addObserver(forName: NSScrollView.didLiveScrollNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                self?.markScrollActivity(in: (note.object as? NSView)?.window)
            }
        }
        nc.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                self?.endLiveScroll(window: (note.object as? NSView)?.window)
            }
        }
        scrollWheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated {
                self?.markScrollActivity(in: event.window)
            }
            return event
        }
    }

    func beginLiveScroll(window: NSWindow?) {
        liveScrollDepth += 1
        enterScrollingState()
    }

    func markScrollActivity(in window: NSWindow?) {
        enterScrollingState()
        scheduleSettle(window: window)
    }

    func endLiveScroll(window: NSWindow?) {
        liveScrollDepth = max(0, liveScrollDepth - 1)
        scheduleSettle(window: window)
    }

    private func enterScrollingState() {
        settleWorkItem?.cancel()
        settleWorkItem = nil
        if !isScrolling {
            isScrolling = true
            if pointerActive {
                pointerActive = false
                applyCursorIfNeeded(.arrow)
            }
        }
    }

    private func scheduleSettle(window: NSWindow?) {
        settleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self, weak window] in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard self.liveScrollDepth == 0 else { return }
                self.isScrolling = false
                if let win = window, let cv = win.contentView {
                    win.invalidateCursorRects(for: cv)
                }
            }
        }
        settleWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
    }

    static func setPointer(_ active: Bool) {
        shared.setPointerCursor(active)
    }

    func setPointerCursor(_ active: Bool) {
        installObserversIfNeeded()
        if isScrolling {
            if !active && pointerActive {
                pointerActive = false
            }
            return
        }
        if active {
            pointerActive = true
            applyCursorIfNeeded(.pointingHand)
        } else if pointerActive {
            pointerActive = false
            applyCursorIfNeeded(.arrow)
        }
    }

    private func applyCursorIfNeeded(_ cursor: NSCursor) {
        if lastCursor === cursor && NSCursor.current === cursor { return }
        lastCursor = cursor
        cursor.set()
    }
}

/// NSWindow subclass that prevents AppKit cursor tracking updates from firing
/// expensive `-[NSCursor set]` calls on every scroll frame at 120Hz.
class SmoothScrollWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel {
            DotsScrollCoordinator.shared.markScrollActivity(in: self)
        }
        super.sendEvent(event)
    }

    override func cursorUpdate(with event: NSEvent) {
        if DotsScrollCoordinator.scrolling { return }
        super.cursorUpdate(with: event)
    }
}

/// NSSplitView subclass that suppresses `cursorUpdate:` forwarding while scrolling
/// so `_NSTrackingAreaAKManager` doesn't call `-[NSCursor set]` on every vsync.
@MainActor
final class FixedSidebarSplitView: NSSplitView {
    override func cursorUpdate(with event: NSEvent) {
        if DotsScrollCoordinator.scrolling { return }
        super.cursorUpdate(with: event)
    }
}

@MainActor
final class FixedSidebarSplitViewController: NSSplitViewController {
    override func loadView() {
        let customSplit = FixedSidebarSplitView()
        customSplit.isVertical = true
        customSplit.dividerStyle = .thin
        self.splitView = customSplit
        super.loadView()
    }

    override func splitView(
        _ splitView: NSSplitView,
        effectiveRect proposedEffectiveRect: NSRect,
        forDrawnRect drawnRect: NSRect,
        ofDividerAt dividerIndex: Int
    ) -> NSRect {
        .zero
    }
}

@MainActor
func configureNativeTranslucentWindow(
    _ win: NSWindow,
    title: String,
    titleVisibility: NSWindow.TitleVisibility = .hidden,
    titlebarAppearsTransparent: Bool = true,
    minSize: NSSize,
    maxSize: NSSize? = nil,
    pinKey: String? = nil,
    includeMiniaturizable: Bool = true,
    movableByBackground: Bool = false
) {
    var mask: NSWindow.StyleMask = [.titled, .closable, .resizable, .fullSizeContentView]
    if includeMiniaturizable {
        mask.insert(.miniaturizable)
    }
    win.styleMask = mask
    win.title = title
    win.titleVisibility = titleVisibility
    win.titlebarAppearsTransparent = titlebarAppearsTransparent
    win.toolbarStyle = .unified
    win.isMovableByWindowBackground = movableByBackground
    win.isReleasedWhenClosed = false
    win.minSize = minSize
    DotsScrollCoordinator.shared.installObserversIfNeeded()
    if let maxSize {
        win.maxSize = maxSize
    }
    if let pinKey {
        win.level = UserDefaults.standard.bool(forKey: pinKey) ? .floating : .normal
    }
}
