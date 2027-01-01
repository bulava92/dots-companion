import AppKit
import SwiftUI

enum DotsHoverTokens {
    static let duration: Double = 0.14
    static let cornerRadius: CGFloat = 8
    static let smallCornerRadius: CGFloat = 7
    static let buttonScale: CGFloat = 1.02
    static let iconScale: CGFloat = 1.02
    static let tileScale: CGFloat = 1.0
}

struct DotsInteractiveHoverModifier: ViewModifier {
    var tint: Color = .accentColor
    var cornerRadius: CGFloat = DotsHoverTokens.cornerRadius
    var scale: CGFloat = DotsHoverTokens.tileScale
    var isCapsule: Bool = false
    var isCircle: Bool = false

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .overlay(
                Group {
                    if isCircle {
                        Circle()
                            .fill(hovered ? tint.opacity(0.14) : Color.clear)
                            .overlay(
                                Circle().strokeBorder(hovered ? tint.opacity(0.60) : Color.clear, lineWidth: 1)
                            )
                    } else if isCapsule {
                        Capsule()
                            .fill(hovered ? tint.opacity(0.12) : Color.clear)
                            .overlay(
                                Capsule().strokeBorder(hovered ? tint.opacity(0.50) : Color.clear, lineWidth: 1)
                            )
                    } else {
                        shape
                            .fill(hovered ? tint.opacity(0.15) : Color.clear)
                            .overlay(
                                shape.strokeBorder(hovered ? tint.opacity(0.55) : Color.clear, lineWidth: 1)
                            )
                    }
                }
                .allowsHitTesting(false)
            )
            .scaleEffect(hovered && !reduceMotion && scale != 1.0 ? scale : 1.0)
            .onHover { inside in
                if inside && DotsScrollCoordinator.scrolling { return }
                if scale != 1.0 && !reduceMotion {
                    withAnimation(.easeOut(duration: DotsHoverTokens.duration)) {
                        hovered = inside
                    }
                } else {
                    hovered = inside
                }
                DotsScrollCoordinator.setPointer(inside)
            }
            .onDisappear {
                if hovered {
                    hovered = false
                    DotsScrollCoordinator.setPointer(false)
                }
            }
    }
}

struct DotsPointerHoverModifier: ViewModifier {
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .opacity(hovered ? 0.90 : 1.0)
            .onHover { inside in
                if inside && DotsScrollCoordinator.scrolling { return }
                hovered = inside
                DotsScrollCoordinator.setPointer(inside)
            }
            .onDisappear {
                if hovered {
                    hovered = false
                    DotsScrollCoordinator.setPointer(false)
                }
            }
    }
}

extension View {
    func dotsInteractiveHover(
        tint: Color = .accentColor,
        cornerRadius: CGFloat = DotsHoverTokens.cornerRadius,
        scale: CGFloat = DotsHoverTokens.tileScale,
        isCapsule: Bool = false,
        isCircle: Bool = false
    ) -> some View {
        modifier(DotsInteractiveHoverModifier(tint: tint, cornerRadius: cornerRadius, scale: scale, isCapsule: isCapsule, isCircle: isCircle))
    }

    func dotsPointerHover() -> some View {
        modifier(DotsPointerHoverModifier())
    }
}

/// Unified dropdown picker replacing native macOS Picker chrome with the same rounded-8 surface & hover as PillButton.
struct DotsDropdownPicker<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let titleFor: (Option) -> String
    var width: CGFloat? = nil
    var minWidth: CGFloat? = nil
    var tint: Color? = nil

    @State private var hovered = false
    @Environment(\.controlAccent) private var controlAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var effectiveTint: Color { tint ?? controlAccent }

    var body: some View {
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Button {
                    selection = option
                } label: {
                    if selection == option {
                        Label(titleFor(option), systemImage: "checkmark")
                    } else {
                        Text(titleFor(option))
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(titleFor(selection))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(hovered ? effectiveTint : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 2)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(hovered ? effectiveTint : .secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .frame(minWidth: minWidth, idealWidth: width, maxWidth: width ?? .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                    .fill(hovered ? effectiveTint.opacity(0.14) : Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                    .strokeBorder(hovered ? effectiveTint.opacity(0.55) : Color.primary.opacity(0.10), lineWidth: 1)
            )
            .scaleEffect(hovered && !reduceMotion ? DotsHoverTokens.buttonScale : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: width == nil && minWidth == nil, vertical: true)
        .onHover { inside in
            if inside && DotsScrollCoordinator.scrolling { return }
            hovered = inside
            DotsScrollCoordinator.setPointer(inside)
        }
        .onDisappear { if hovered { hovered = false; DotsScrollCoordinator.setPointer(false) } }
    }
}

/// Unified dropdown menu button for action lists (e.g. model presets).
struct DotsDropdownMenu<MenuContent: View>: View {
    let title: String
    var symbol: String? = nil
    var tint: Color? = nil
    @ViewBuilder let content: () -> MenuContent

    @State private var hovered = false
    @Environment(\.controlAccent) private var controlAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var effectiveTint: Color { tint ?? controlAccent }

    var body: some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(effectiveTint)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(hovered ? effectiveTint : .primary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(hovered ? effectiveTint : .secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                    .fill(hovered ? effectiveTint.opacity(0.14) : Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                    .strokeBorder(hovered ? effectiveTint.opacity(0.55) : Color.primary.opacity(0.10), lineWidth: 1)
            )
            .scaleEffect(hovered && !reduceMotion ? DotsHoverTokens.buttonScale : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { inside in
            if inside && DotsScrollCoordinator.scrolling { return }
            hovered = inside
            DotsScrollCoordinator.setPointer(inside)
        }
        .onDisappear { if hovered { hovered = false; DotsScrollCoordinator.setPointer(false) } }
    }
}

/// Unified square icon button matching PillButton geometry and hover behavior.
struct DotsIconButton: View {
    let symbol: String
    var tint: Color? = nil
    var active: Bool = false
    var size: CGFloat = 26
    var iconSize: CGFloat = 12
    var styleDark: Bool = false
    var helpText: String = ""
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.controlAccent) private var controlAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var effectiveTint: Color { tint ?? controlAccent }
    private var radius: CGFloat { size <= 22 ? DotsHoverTokens.smallCornerRadius : DotsHoverTokens.cornerRadius }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(
                    active || hovered
                        ? effectiveTint
                        : (styleDark ? Color.white.opacity(0.68) : Color.secondary)
                )
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(
                            active
                                ? effectiveTint.opacity(hovered ? 0.28 : 0.20)
                                : (hovered
                                    ? effectiveTint.opacity(0.14)
                                    : (styleDark ? Color.white.opacity(0.07) : Color.primary.opacity(0.055)))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(
                            active
                                ? effectiveTint.opacity(hovered ? 0.85 : 0.65)
                                : (hovered
                                    ? effectiveTint.opacity(0.55)
                                    : (styleDark ? Color.white.opacity(0.11) : Color.primary.opacity(0.10))),
                            lineWidth: 1
                        )
                )
                .scaleEffect(hovered && !reduceMotion ? DotsHoverTokens.iconScale : 1.0)
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(helpText)
        .onHover { inside in
            if inside && DotsScrollCoordinator.scrolling { return }
            hovered = inside
            DotsScrollCoordinator.setPointer(inside)
        }
        .onDisappear { if hovered { hovered = false; DotsScrollCoordinator.setPointer(false) } }
    }
}
