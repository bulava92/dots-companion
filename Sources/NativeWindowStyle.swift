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

@MainActor
final class FixedSidebarSplitViewController: NSSplitViewController {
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
    includeMiniaturizable: Bool = true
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
    win.isMovableByWindowBackground = true
    win.isReleasedWhenClosed = false
    win.minSize = minSize
    if let maxSize {
        win.maxSize = maxSize
    }
    if let pinKey {
        win.level = UserDefaults.standard.bool(forKey: pinKey) ? .floating : .normal
    }
}
