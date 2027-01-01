import AppKit
import SwiftUI
import Combine

struct QuickTimerParsed: Equatable {
    let seconds: Int
    let label: String?
}

/// Parses quick timer expressions:
/// - "15", "15м", "15m", "15 мин" -> 15 min
/// - "45с", "45s", "45 сек" -> 45 sec
/// - "1ч 20м", "1h20m" -> 80 min
/// - "15м забрать кофе" -> 15 min + label "забрать кофе"
/// - "в 19:30 созвон", "19:30 созвон" -> time until next 19:30 + label "созвон"
func parseQuickTimerInput(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> QuickTimerParsed? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    // 1. Clock time format: optional "в "/"at " + HH:MM + optional label
    if let match = trimmed.range(of: #"^(?:(?:в|at)\s+)?(\d{1,2}):(\d{2})(?:\s+(.*))?$"#, options: [.regularExpression, .caseInsensitive]) {
        let sub = String(trimmed[match])
        let stripped = sub.replacingOccurrences(of: #"^(?:в|at)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        let parts = stripped.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        let hm = parts[0].split(separator: ":")
        if hm.count == 2, let h = Int(hm[0]), let m = Int(hm[1]), (0...23).contains(h), (0...59).contains(m) {
            var comps = calendar.dateComponents([.year, .month, .day], from: now)
            comps.hour = h
            comps.minute = m
            comps.second = 0
            if var target = calendar.date(from: comps) {
                if target <= now {
                    target = calendar.date(byAdding: .day, value: 1, to: target) ?? target.addingTimeInterval(86400)
                }
                let secs = Int(ceil(target.timeIntervalSince(now)))
                guard secs >= 5 && secs <= 86400 else { return nil }
                let lbl = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : nil
                let finalLabel = (lbl?.isEmpty == false) ? lbl : String(format: "%02d:%02d", h, m)
                return QuickTimerParsed(seconds: secs, label: finalLabel)
            }
        }
    }

    // 2. Duration tokens from the start of the string: e.g. "1ч 20м кофе", "15m", "45с", "10"
    let regex = try! NSRegularExpression(
        pattern: #"^(\d+)\s*(ч|час|часа|часов|h|hr|hrs|м|мин|минут|минуты|m|min|mins|с|сек|секунд|секунды|s|sec|secs)?(?:\s+|$)"#,
        options: [.caseInsensitive]
    )
    var cursor = trimmed
    var totalSeconds = 0
    var matchedAny = false

    while !cursor.isEmpty {
        let ns = cursor as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let m = regex.firstMatch(in: cursor, range: range), m.range.location == 0 else { break }
        let numStr = ns.substring(with: m.range(at: 1))
        guard let value = Int(numStr), value > 0 else { break }
        let unit: String
        if m.range(at: 2).location != NSNotFound {
            unit = ns.substring(with: m.range(at: 2)).lowercased()
        } else {
            // Bare number only allowed as the first token -> minutes
            if matchedAny { break }
            unit = "m"
        }
        if unit.hasPrefix("ч") || unit.hasPrefix("h") {
            totalSeconds += value * 3600
        } else if unit.hasPrefix("с") || unit.hasPrefix("s") {
            totalSeconds += value
        } else {
            totalSeconds += value * 60
        }
        matchedAny = true
        cursor = ns.substring(from: m.range.upperBound).trimmingCharacters(in: .whitespaces)
        if m.range(at: 2).location == NSNotFound { break }
    }

    guard matchedAny, totalSeconds >= 5, totalSeconds <= 86400 else { return nil }
    let lbl = cursor.isEmpty ? nil : cursor
    return QuickTimerParsed(seconds: totalSeconds, label: lbl)
}

struct QuickTimerItem: Identifiable, Equatable, Codable {
    let id: UUID
    var totalSeconds: Int
    var remainingSeconds: Int
    var fireAt: Date?
    var label: String?
    var paused: Bool
    var isFinished: Bool
    var finishedAt: Date?
    var colorIndex: Int

    var isActive: Bool { !isFinished }

    var formattedTime: String {
        let s = max(0, remainingSeconds)
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    var progress: Double {
        isFinished ? 1 : (totalSeconds > 0 ? min(1, max(0, Double(remainingSeconds) / Double(totalSeconds))) : 0)
    }
}

@MainActor
final class QuickTimerController: ObservableObject {
    static let maxTimers = 6
    private static let storageKey = "dots.quickTimers.v1"

    @Published var items: [QuickTimerItem] = []
    @Published var hudAboveAvatar = false
    @Published var stackExpanded = false
    var collapsedCapsuleWidth: CGFloat = QuickTimerHUDView.capsuleWidth

    init() { restorePersisted() }

    var orderedItems: [QuickTimerItem] {
        items.sorted { a, b in
            if a.isFinished != b.isFinished { return a.isFinished }
            if a.paused != b.paused { return !a.paused }
            return a.remainingSeconds < b.remainingSeconds
        }
    }

    private var primaryItem: QuickTimerItem? { orderedItems.first }
    var isActive: Bool { items.contains(where: \.isActive) }
    var isFinished: Bool { items.contains(where: \.isFinished) }
    var paused: Bool { primaryItem?.paused ?? false }
    var remainingSeconds: Int { primaryItem?.remainingSeconds ?? 0 }
    var totalSeconds: Int { primaryItem?.totalSeconds ?? 1 }
    var label: String? { primaryItem?.label }
    var activeCount: Int { items.count }
    var isVisibleInHUD: Bool { !items.isEmpty }
    var formattedTime: String { primaryItem?.formattedTime ?? "00:00" }
    var progress: Double { primaryItem?.progress ?? 0 }

    var onFinish: ((String?) -> Void)?
    var onStateChange: (() -> Void)?
    var onDismissAlert: (() -> Void)?

    private var timer: Timer?
    private var nextColorIndex = 0

    @discardableResult
    func start(seconds: Int, label: String?) -> UUID {
        let clamped = max(5, min(86400, seconds))
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        if items.count >= Self.maxTimers {
            items.remove(at: items.firstIndex(where: \.isFinished) ?? 0)
        }
        let id = UUID()
        items.append(QuickTimerItem(
            id: id,
            totalSeconds: clamped,
            remainingSeconds: clamped,
            fireAt: Date().addingTimeInterval(TimeInterval(clamped)),
            label: (trimmed?.isEmpty == false) ? trimmed : nil,
            paused: false,
            isFinished: false,
            finishedAt: nil,
            colorIndex: nextColorIndex
        ))
        nextColorIndex &+= 1
        commitChanges()
        return id
    }

    func togglePause(id: UUID? = nil) {
        let targetID = id ?? primaryItem?.id
        guard let idx = items.firstIndex(where: { $0.id == targetID }), items[idx].isActive else { return }
        items[idx].paused.toggle()
        items[idx].fireAt = items[idx].paused ? nil : Date().addingTimeInterval(TimeInterval(items[idx].remainingSeconds))
        commitChanges()
    }

    func setPaused(_ shouldPause: Bool, matching query: String? = nil, all: Bool = false) -> Int {
        var changed = 0
        for idx in items.indices where items[idx].isActive && (all || matches(items[idx], query: query)) {
            if items[idx].paused != shouldPause {
                items[idx].paused = shouldPause
                items[idx].fireAt = shouldPause ? nil : Date().addingTimeInterval(TimeInterval(items[idx].remainingSeconds))
                changed += 1
            }
            if !all && query == nil { break }
        }
        if changed > 0 { commitChanges() }
        return changed
    }

    func stop(id: UUID) {
        let hadFinished = isFinished
        items.removeAll { $0.id == id }
        if hadFinished && !isFinished { onDismissAlert?() }
        commitChanges()
    }

    func stop() {
        let hadFinished = isFinished
        items.removeAll()
        if hadFinished { onDismissAlert?() }
        commitChanges()
    }

    func stopMatching(query: String?, all: Bool = false) -> Int {
        if all || (query == nil && items.count <= 1) {
            let n = items.count; stop(); return n
        }
        if let q = query, !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let before = items.count
            let hadFinished = isFinished
            items.removeAll { matches($0, query: q) }
            let removed = before - items.count
            if removed > 0 {
                if hadFinished && !isFinished { onDismissAlert?() }
                commitChanges()
            }
            return removed
        }
        guard let last = items.last else { return 0 }
        stop(id: last.id)
        return 1
    }

    private func matches(_ item: QuickTimerItem, query: String?) -> Bool {
        guard let q = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !q.isEmpty else { return true }
        return (item.label ?? "").lowercased().contains(q)
    }

    private func commitChanges() {
        persist()
        ensureTimerRunning()
        onStateChange?()
    }

    private func ensureTimerRunning() {
        let needsTick = items.contains { ($0.isActive && !$0.paused) || $0.isFinished }
        if needsTick && timer == nil {
            let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.tick() }
            }
            t.tolerance = 0.15
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !needsTick {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        let now = Date()
        var newlyFinished: [String?] = []
        for idx in items.indices where items[idx].isActive && !items[idx].paused {
            if items[idx].remainingSeconds > 1 {
                items[idx].remainingSeconds -= 1
            } else {
                items[idx].remainingSeconds = 0
                items[idx].fireAt = nil
                items[idx].isFinished = true
                items[idx].finishedAt = now
                newlyFinished.append(items[idx].label)
            }
        }
        let before = items.count
        items.removeAll { $0.isFinished && ($0.finishedAt.map { now.timeIntervalSince($0) >= 60 } ?? false) }
        if items.count != before && !isFinished { onDismissAlert?() }
        if !newlyFinished.isEmpty || items.count != before { commitChanges() } else { ensureTimerRunning() }
        newlyFinished.forEach { onFinish?($0) }
    }

    private func persist() {
        let now = Date()
        let active = items.filter(\.isActive).map { item -> QuickTimerItem in
            var copy = item
            copy.fireAt = item.paused ? nil : now.addingTimeInterval(TimeInterval(item.remainingSeconds))
            return copy
        }
        if active.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
        } else if let data = try? JSONEncoder().encode(active) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    private func restorePersisted() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let saved = try? JSONDecoder().decode([QuickTimerItem].self, from: data) else { return }
        let now = Date()
        items = saved.prefix(Self.maxTimers).compactMap { s in
            if s.paused {
                return s.remainingSeconds > 0 ? s : nil
            }
            guard let fireAt = s.fireAt else { return nil }
            let rem = Int(ceil(fireAt.timeIntervalSince(now)))
            if rem > 0 {
                var item = s; item.remainingSeconds = rem; item.isFinished = false; return item
            }
            if now.timeIntervalSince(fireAt) <= 300 {
                var item = s; item.remainingSeconds = 0; item.isFinished = true; item.finishedAt = now; return item
            }
            return nil
        }
        nextColorIndex = (items.map(\.colorIndex).max() ?? -1) + 1
        persist()
        ensureTimerRunning()
    }
}

final class QuickTimerInputPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

struct QuickTimerInputView: View {
    let accent: Color
    let tail: ResultTail
    let width: CGFloat
    let activeCount: Int
    let onStart: (Int, String?) -> Void
    let onClose: () -> Void

    @State private var text = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    @ObservedObject private var loc = AppLocalization.shared
    private let ink = Color(red: 0.96, green: 0.97, blue: 0.99)
    private let muted = Color(red: 0.68, green: 0.71, blue: 0.78)
    private var presets: [(String, Int)] { [(LT("5м"), 300), (LT("10м"), 600), (LT("15м"), 900), (LT("30м"), 1800)] }

    private func submit() {
        guard let parsed = parseQuickTimerInput(text) else {
            withAnimation(.easeInOut(duration: 0.14)) { invalid = true }
            return
        }
        invalid = false
        onStart(parsed.seconds, parsed.label)
    }

    var body: some View {
        let shape = SpeechBubbleShape(tail: tail)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "timer")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 18, height: 18)
                    .background(accent.opacity(0.16), in: Circle())
                    .shadow(color: accent.opacity(0.55), radius: 4)
                Text(activeCount > 0 ? LT("ДОБАВИТЬ ТАЙМЕР") : LT("БЫСТРЫЙ ТАЙМЕР"))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.3)
                    .foregroundStyle(ink.opacity(0.76))
                if activeCount > 0 {
                    Text("\(activeCount)/\(QuickTimerController.maxTimers)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(accent.opacity(0.16), in: Capsule())
                }
                Spacer(minLength: 4)
                HudCircleButton(systemName: "xmark", tint: muted, size: 20, iconSize: 9, iconWeight: .semibold, action: onClose)
            }

            HStack(spacing: 6) {
                TextField(LT("15м кофе или 19:30 созвон"), text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(ink)
                    .focused($focused)
                    .onSubmit(submit)
                    .onChange(of: text) { _, _ in if invalid { invalid = false } }

                Button(action: submit) {
                    Image(systemName: "return")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(text.isEmpty ? muted.opacity(0.5) : accent)
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .dotsInteractiveHover(tint: accent, cornerRadius: 6, scale: DotsHoverTokens.iconScale)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(invalid ? Color(red: 1.0, green: 0.42, blue: 0.42) : Color.white.opacity(0.14), lineWidth: 0.9)
                    )
            )

            HStack(spacing: 6) {
                ForEach(presets, id: \.0) { title, secs in
                    Button {
                        onStart(secs, nil)
                    } label: {
                        Text(title)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(ink.opacity(0.88))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4.5)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.9))
                            .dotsInteractiveHover(tint: accent, cornerRadius: DotsHoverTokens.cornerRadius, scale: DotsHoverTokens.buttonScale)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
        }
        .padding(14)
        .frame(width: width)
        .padding(tail.pointsDown ? .bottom : .top, resultTailHeight)
        .background(VisorGlass(shape: shape, accent: accent))
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true }
        }
    }
}

private struct QuickTimerMarqueeLabel: View {
    let text: String
    let color: Color
    let active: Bool
    var maxWidth: CGFloat? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrollOffset: CGFloat = 0
    @State private var startTask: DispatchWorkItem?

    private var measuredWidth: CGFloat {
        let baseDesc = NSFont.systemFont(ofSize: 8, weight: .bold).fontDescriptor
        let font = baseDesc.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 8) }
            ?? NSFont.systemFont(ofSize: 8, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .kern: 0.75
        ]
        return ceil((text as NSString).size(withAttributes: attrs).width) + 2
    }

    var body: some View {
        let constrainedWidth = maxWidth.map { min(measuredWidth, $0) }
        GeometryReader { geo in
            let available = max(1, geo.size.width)
            let overflow = max(0, measuredWidth - available)
            let shouldScroll = active && overflow > 2 && !reduceMotion

            ZStack(alignment: .leading) {
                if shouldScroll {
                    Text(text)
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .tracking(0.75)
                        .foregroundStyle(color)
                        .fixedSize(horizontal: true, vertical: false)
                        .offset(x: scrollOffset)
                        .frame(width: available, alignment: .leading)
                        .clipped()
                        .mask(
                            HStack(spacing: 0) {
                                LinearGradient(
                                    colors: [scrollOffset < -1 ? .clear : .black, .black],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: 6)
                                Color.black
                                LinearGradient(
                                    colors: [.black, scrollOffset > -(overflow - 1) ? .clear : .black],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: 8)
                            }
                        )
                } else {
                    Text(text)
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .tracking(0.75)
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: available, alignment: .leading)
                }
            }
            .onChange(of: shouldScroll) { _, scrolling in
                startTask?.cancel()
                startTask = nil
                if scrolling {
                    scrollOffset = 0
                    let dist = overflow + 6
                    let duration = max(1.4, min(6.0, Double(dist) / 28.0))
                    let work = DispatchWorkItem {
                        withAnimation(.easeInOut(duration: duration).repeatForever(autoreverses: true)) {
                            scrollOffset = -dist
                        }
                    }
                    startTask = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
                } else {
                    withAnimation(.easeOut(duration: 0.18)) {
                        scrollOffset = 0
                    }
                }
            }
            .onDisappear {
                startTask?.cancel()
                startTask = nil
                scrollOffset = 0
            }
        }
        .frame(width: constrainedWidth, height: 11, alignment: .leading)
    }
}

private struct QuickTimerCapsuleRow: View {
    let item: QuickTimerItem
    let baseAccent: Color
    let showControls: Bool
    let collapsedExtraCount: Int
    let stackedAbove: Bool
    let uniformExpandedWidth: CGFloat?
    let onTogglePause: () -> Void
    let onStop: () -> Void

    @ObservedObject private var loc = AppLocalization.shared
    @State private var rowHovered = false
    @State private var alertPulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let ink = Color(red: 0.96, green: 0.97, blue: 0.99)
    private let alertRed = Color(red: 1.0, green: 0.42, blue: 0.36)

    private var timerPaletteAccent: Color {
        let palette: [Color] = [
            baseAccent,
            Color(red: 0.34, green: 0.84, blue: 0.98),
            Color(red: 0.98, green: 0.72, blue: 0.34),
            Color(red: 0.72, green: 0.56, blue: 1.0),
            Color(red: 0.34, green: 0.90, blue: 0.66),
            Color(red: 1.0, green: 0.52, blue: 0.68)
        ]
        return palette[abs(item.colorIndex) % palette.count]
    }

    private var accent: Color {
        if item.isFinished { return alertRed }
        return item.paused ? Color(red: 0.58, green: 0.63, blue: 0.72) : timerPaletteAccent
    }

    private var subtitle: String {
        if item.isFinished {
            if let raw = item.label, !raw.isEmpty {
                return "\(raw.uppercased()) · \(LT("ГОТОВО"))"
            }
            return LT("ВРЕМЯ ВЫШЛО")
        }
        if item.paused {
            if let raw = item.label, !raw.isEmpty {
                return "\(raw.uppercased()) · \(LT("ПАУЗА"))"
            }
            return LT("ПАУЗА")
        }
        return (item.label?.isEmpty == false ? item.label! : LT("ТАЙМЕР")).uppercased()
    }

    private var shouldPulseRing: Bool {
        item.isFinished || (item.isActive && !item.paused && item.remainingSeconds <= 60)
    }

    private var ring: some View {
        let fraction = item.progress
        return ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: 2.4)
            Circle()
                .trim(from: 0, to: max(0.001, fraction))
                .stroke(accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: accent.opacity(item.paused ? 0 : 0.85), radius: item.isFinished ? 4 : 2.5)
                .animation(reduceMotion ? nil : .linear(duration: 0.9), value: fraction)
            Image(systemName: item.isFinished ? "bell.badge.fill" : (item.paused ? "pause.fill" : "timer"))
                .font(.system(size: item.isFinished ? 8.5 : 7.5, weight: .bold))
                .foregroundStyle(accent)
        }
        .frame(width: 22, height: 22)
        .overlay {
            if shouldPulseRing && !reduceMotion { PomodoroPulseRing(color: accent) }
        }
    }

    var body: some View {
        let capsule = Capsule(style: .continuous)
        let pulsing = item.isFinished && !reduceMotion
        let controlsVisible = showControls || item.isFinished
        let showExtraBadge = collapsedExtraCount > 0 && !controlsVisible
        let hasRightSlot = controlsVisible || showExtraBadge
        let compactMode = uniformExpandedWidth == nil
        let rightSlotEstimate: CGFloat = controlsVisible ? (item.isFinished ? 30 : 56) : (showExtraBadge ? 34 : 0)
        let compactMaxTextW = max(44, QuickTimerHUDView.capsuleWidth - 6 - 22 - 8 - (hasRightSlot ? (8 + rightSlotEstimate + 7) : 13))

        HStack(spacing: 8) {
            ring
            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.formattedTime)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(item.isFinished ? alertRed : (item.paused ? ink.opacity(0.6) : ink))
                    .fixedSize(horizontal: true, vertical: false)
                if controlsVisible {
                    QuickTimerMarqueeLabel(
                        text: subtitle,
                        color: accent.opacity(item.isFinished ? 1.0 : 0.9),
                        active: rowHovered || item.isFinished,
                        maxWidth: compactMode ? compactMaxTextW : nil
                    )
                } else {
                    Text(subtitle)
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .tracking(0.75)
                        .foregroundStyle(accent.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: compactMode ? nil : .infinity, alignment: .leading)

            if hasRightSlot {
                ZStack(alignment: .trailing) {
                    if showExtraBadge {
                        Text("+\(collapsedExtraCount)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(ink.opacity(0.90))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.11))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7)
                                    )
                            )
                            .allowsHitTesting(false)
                    }

                    if controlsVisible {
                        HStack(spacing: 4) {
                            if !item.isFinished {
                                HudCircleButton(
                                    systemName: item.paused ? "play.fill" : "pause.fill",
                                    tint: accent,
                                    action: onTogglePause
                                )
                                .help(item.paused ? LT("Продолжить") : LT("Пауза"))
                            }
                            HudCircleButton(
                                systemName: item.isFinished ? "checkmark" : "stop.fill",
                                tint: item.isFinished ? alertRed : Color(red: 1.0, green: 0.48, blue: 0.48),
                                iconSize: item.isFinished ? 9 : 8,
                                action: onStop
                            )
                            .help(item.isFinished ? LT("Закрыть") : LT("Остановить"))
                        }
                        .opacity(item.isFinished || rowHovered ? 1.0 : 0.82)
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, hasRightSlot ? 7 : 13)
        .padding(.vertical, 5)
        .frame(
            width: uniformExpandedWidth,
            height: 38,
            alignment: .leading
        )
        .background {
            ZStack {
                capsule.fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.115, green: 0.125, blue: 0.155).opacity(0.95),
                            Color(red: 0.035, green: 0.04, blue: 0.055).opacity(0.98)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                RadialGradient(
                    colors: [accent.opacity(item.isFinished ? (alertPulse ? 0.34 : 0.14) : (item.paused ? 0.04 : 0.17)), .clear],
                    center: .topLeading,
                    startRadius: 2,
                    endRadius: 110
                )
                LinearGradient(
                    colors: [Color.white.opacity(0.13), Color.white.opacity(0.02), .clear],
                    startPoint: .top,
                    endPoint: UnitPoint(x: 0.5, y: 0.48)
                )
            }
        }
        .clipShape(capsule)
        .overlay(
            capsule.stroke(
                item.isFinished
                    ? LinearGradient(
                        colors: [alertRed.opacity(alertPulse ? 0.95 : 0.35), Color.white.opacity(alertPulse ? 0.65 : 0.20)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    : LinearGradient(
                        colors: [Color.white.opacity(rowHovered ? 0.38 : 0.26), accent.opacity(rowHovered ? 0.44 : 0.28), Color.white.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                lineWidth: item.isFinished ? 1.5 : 0.85
            )
            .allowsHitTesting(false)
        )
        .shadow(color: item.isFinished ? alertRed.opacity(alertPulse ? 0.62 : 0.15) : .black.opacity(0.42),
                radius: item.isFinished ? (alertPulse ? 9 : 4) : 5,
                y: item.isFinished ? 0 : 2)
        .scaleEffect(pulsing && alertPulse ? 1.03 : 1.0)
        .contentShape(capsule)
        .onTapGesture {
            if item.isFinished { onStop() }
        }
        .onHover { inside in
            rowHovered = inside
        }
        .onAppear {
            if item.isFinished && !reduceMotion {
                withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
                    alertPulse = true
                }
            }
        }
        .onChange(of: item.isFinished) { _, finished in
            if finished && !reduceMotion {
                withTransaction(Transaction(animation: nil)) { alertPulse = false }
                withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
                    alertPulse = true
                }
            } else {
                withTransaction(Transaction(animation: nil)) { alertPulse = false }
            }
        }
        .onDisappear {
            withTransaction(Transaction(animation: nil)) { alertPulse = false }
        }
    }
}

private struct QuickTimerFrontWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

struct QuickTimerHUDView: View {
    static let capsuleWidth: CGFloat = 192
    static let capsuleHeight: CGFloat = 38
    static let expandedStep: CGFloat = 43

    @ObservedObject var app: Companion
    @ObservedObject var timer: QuickTimerController
    let onLayoutChange: () -> Void
    @State private var collapseWorkItem: DispatchWorkItem?
    @State private var collapsedFrontWidth: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isExpanded: Bool {
        timer.stackExpanded || timer.isFinished
    }

    private func collapsedOffset(for idx: Int, above: Bool) -> CGFloat {
        let dir: CGFloat = above ? -1 : 1
        switch idx {
        case 0: return 0
        case 1: return dir * 7.5
        case 2: return dir * 13.5
        default: return dir * 16
        }
    }

    private func collapsedScale(for idx: Int) -> CGFloat {
        switch idx {
        case 0: return 1.0
        case 1: return 0.925
        case 2: return 0.855
        default: return 0.80
        }
    }

    private func collapsedOpacity(for idx: Int) -> Double {
        switch idx {
        case 0: return 1.0
        case 1: return 0.72
        case 2: return 0.38
        default: return 0.0
        }
    }

    var body: some View {
        let baseAccent = app.effectiveEyeColor.swiftUIColor
        let sorted = timer.orderedItems
        let count = max(1, sorted.count)
        let stackHeight = Self.capsuleHeight + CGFloat(max(0, count - 1)) * Self.expandedStep
        let above = timer.hudAboveAvatar
        let expanded = isExpanded
        let extraCount = sorted.count > 1 ? (sorted.count - 1) : 0
        let hoverHeight: CGFloat = expanded ? stackHeight : (Self.capsuleHeight + (extraCount > 0 ? 14 : 0))
        let hoverWidth: CGFloat = expanded ? Self.capsuleWidth : (collapsedFrontWidth ?? Self.capsuleWidth)

        ZStack(alignment: above ? .bottom : .top) {
            Color.clear
                .frame(width: Self.capsuleWidth, height: stackHeight)
                .allowsHitTesting(false)

            ZStack(alignment: above ? .bottom : .top) {
                Color.clear
                    .frame(width: hoverWidth, height: hoverHeight)
                    .contentShape(Rectangle())

                ForEach(Array(sorted.enumerated()), id: \.element.id) { idx, item in
                    let yOff: CGFloat = expanded
                        ? (above ? -CGFloat(idx) * Self.expandedStep : CGFloat(idx) * Self.expandedStep)
                        : collapsedOffset(for: idx, above: above)
                    let scale: CGFloat = expanded ? 1.0 : collapsedScale(for: idx)
                    let opacity: Double = expanded ? 1.0 : collapsedOpacity(for: idx)
                    let rowWidth: CGFloat? = expanded
                        ? (sorted.count > 1 ? Self.capsuleWidth : nil)
                        : (idx == 0 ? nil : (collapsedFrontWidth ?? Self.capsuleWidth))

                    QuickTimerCapsuleRow(
                        item: item,
                        baseAccent: baseAccent,
                        showControls: expanded,
                        collapsedExtraCount: idx == 0 ? extraCount : 0,
                        stackedAbove: above,
                        uniformExpandedWidth: rowWidth,
                        onTogglePause: { timer.togglePause(id: item.id) },
                        onStop: { timer.stop(id: item.id) }
                    )
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: QuickTimerFrontWidthKey.self,
                                value: (idx == 0 && !expanded) ? geo.size.width : 0
                            )
                        }
                    )
                    .scaleEffect(scale)
                    .opacity(opacity)
                    .offset(y: yOff)
                    .zIndex(Double(sorted.count - idx))
                    .allowsHitTesting(expanded || idx == 0)
                }
            }
            .frame(width: Self.capsuleWidth, height: hoverHeight, alignment: above ? .bottom : .top)
            .onPreferenceChange(QuickTimerFrontWidthKey.self) { w in
                guard w > 10 else { return }
                let clamped = min(Self.capsuleWidth, ceil(w))
                timer.collapsedCapsuleWidth = clamped
                if abs((collapsedFrontWidth ?? 0) - clamped) > 0.5 {
                    collapsedFrontWidth = clamped
                }
            }
            .onHover { inside in
                collapseWorkItem?.cancel()
                collapseWorkItem = nil
                if inside {
                    if !timer.stackExpanded {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24, extraBounce: 0)) {
                            timer.stackExpanded = true
                        }
                    }
                } else {
                    let work = DispatchWorkItem {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22, extraBounce: 0)) {
                            timer.stackExpanded = false
                        }
                    }
                    collapseWorkItem = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: work)
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.24, extraBounce: 0), value: expanded)
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.80), value: sorted.map(\.id))
        .padding(.horizontal, hudShadowPadX)
        .padding(.top, hudShadowPadTop)
        .padding(.bottom, hudShadowPadBottom)
        .onChange(of: timer.items.count) { _, _ in
            onLayoutChange()
        }
    }
}

@MainActor
final class QuickTimerManager {
    static let shared = QuickTimerManager()
    let controller = QuickTimerController()

    private weak var boundDelegate: CompanionDelegate?
    private var inputPanel: QuickTimerInputPanel?
    var hudWindow: FloatingFigure?
    private var hudHost: NSHostingView<QuickTimerHUDView>?
    private var resignObserver: NSObjectProtocol?
    private var visibilityObservers: [NSObjectProtocol] = []

    func bind(to delegate: CompanionDelegate) {
        boundDelegate = delegate
        if visibilityObservers.isEmpty {
            let ws = NSWorkspace.shared.notificationCenter
            let nc = NotificationCenter.default
            let restore: @Sendable (Notification) -> Void = { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let d = self.boundDelegate else { return }
                    self.ensureHUDVisible(for: d)
                }
            }
            visibilityObservers = [
                ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: restore),
                ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main, using: restore),
                nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: restore)
            ]
        }
        controller.onStateChange = { [weak self, weak delegate] in
            guard let self, let delegate else { return }
            self.syncHUD(for: delegate)
        }
        controller.onDismissAlert = { [weak delegate] in
            delegate?.figure.clearTimerAlert()
        }
        controller.onFinish = { [weak self, weak delegate] finishedLabel in
            guard let self, let delegate else { return }
            if !delegate.figure.active { delegate.revealPet() }
            if delegate.isTucked { delegate.moveDock(tucked: false, animated: true) }
            let quiet = delegate.shouldSuppressIncomingCards()
            if !quiet { delegate.playCardChime(CardChime.selected(), volume: 0.50) }
            delegate.figure.triggerTimerAlert(label: "TIME!", duration: 10.0)
            delegate.figure.act(Command(
                id: UUID(),
                kind: .confetti,
                text: nil,
                expiresAt: Date().timeIntervalSince1970 + 15
            ))
            let msg = (finishedLabel?.isEmpty == false)
                ? L("Время вышло: \(finishedLabel!)", "Time's up: \(finishedLabel!)")
                : LT("Быстрый таймер завершён!")
            self.syncHUD(for: delegate)
            delegate.figure.act(Command(
                id: UUID(),
                kind: .card,
                text: msg,
                expiresAt: Date().timeIntervalSince1970 + 30,
                style: .important
            ))
        }
        if controller.isVisibleInHUD {
            syncHUD(for: delegate)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self, weak delegate] in
                guard let self, let delegate, self.controller.isVisibleInHUD else { return }
                self.syncHUD(for: delegate)
            }
        }
    }

    func toggleInput(for delegate: CompanionDelegate) {
        if let p = inputPanel, p.isVisible {
            closeInput()
            return
        }
        bind(to: delegate)
        if delegate.isTucked { delegate.moveDock(tucked: false, animated: false) }
        guard let avatar = delegate.avatarFrame(),
              let screen = delegate.activeScreen(avatar) else { return }
        let width: CGFloat = min(264, screen.visibleFrame.width - 14)
        let placeholderLayout = speechPlacement(avatar: avatar, bounds: screen.visibleFrame, size: CGSize(width: width, height: 132), avoid: delegate.visibleHUDRects())
        let view = QuickTimerInputView(
            accent: delegate.figure.effectiveEyeColor.swiftUIColor,
            tail: placeholderLayout.tail,
            width: width,
            activeCount: controller.activeCount,
            onStart: { [weak self, weak delegate] secs, lbl in
                self?.closeInput()
                guard let delegate else { return }
                self?.controller.start(seconds: secs, label: lbl)
                self?.syncHUD(for: delegate)
            },
            onClose: { [weak self] in self?.closeInput() }
        )
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        let size = CGSize(width: width, height: max(116, ceil(host.fittingSize.height)))
        let layout = speechPlacement(avatar: avatar, bounds: screen.visibleFrame, size: size, avoid: delegate.visibleHUDRects())

        let p = inputPanel ?? QuickTimerInputPanel(
            contentRect: layout.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.level = .petOverlay
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.onEscape = { [weak self] in self?.closeInput() }
        p.contentView = host
        p.setFrame(layout.frame, display: true)
        inputPanel = p

        if let obs = resignObserver { NotificationCenter.default.removeObserver(obs) }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: p,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.closeInput() }
        }

        p.hidesOnDeactivate = false
        NSRunningApplication.current.activate(options: [])
        p.makeKeyAndOrderFront(nil)
    }

    func closeInput() {
        if let obs = resignObserver {
            NotificationCenter.default.removeObserver(obs)
            resignObserver = nil
        }
        inputPanel?.orderOut(nil)
    }

    func syncHUD(for delegate: CompanionDelegate) {
        if boundDelegate !== delegate { bind(to: delegate) }
        guard controller.isVisibleInHUD else {
            hudWindow?.orderOut(nil)
            if delegate.bubble?.isVisible == true { delegate.alignBubble() }
            return
        }
        if hudWindow == nil {
            let w = FloatingFigure(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.hidesOnDeactivate = false
            w.level = .petOverlay
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            let host = NSHostingView(rootView: QuickTimerHUDView(
                app: delegate.figure,
                timer: controller,
                onLayoutChange: { [weak self, weak delegate] in
                    DispatchQueue.main.async {
                        guard let self, let delegate, self.controller.isVisibleInHUD else { return }
                        self.alignHUD(for: delegate, fastMove: false)
                    }
                }
            ))
            w.contentView = host
            hudWindow = w
            hudHost = host
        }
        alignHUD(for: delegate, fastMove: false)
        orderHUDOnScreen(for: delegate)
        DispatchQueue.main.async { [weak self, weak delegate] in
            guard let self, let delegate, self.controller.isVisibleInHUD else { return }
            self.alignHUD(for: delegate, fastMove: false)
            self.orderHUDOnScreen(for: delegate)
            if delegate.bubble?.isVisible == true { delegate.alignBubble() }
        }
    }

    func ensureHUDVisible(for delegate: CompanionDelegate) {
        guard controller.isVisibleInHUD else { return }
        if hudWindow == nil {
            syncHUD(for: delegate)
            return
        }
        alignHUD(for: delegate, fastMove: false)
        orderHUDOnScreen(for: delegate)
    }

    private func orderHUDOnScreen(for delegate: CompanionDelegate) {
        guard let w = hudWindow, controller.isVisibleInHUD else { return }
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        w.level = .petOverlay
        w.alphaValue = SmartBehaviorRuntime.shared.hiddenForFullscreenVideo ? 0 : 1
        w.orderFrontRegardless()
        if let p = delegate.panel, p.isVisible, p.isOnActiveSpace, !delegate.isTucked {
            w.order(.below, relativeTo: p.windowNumber)
        }
    }

    func interactiveRect(for hud: NSWindow) -> CGRect {
        let full = visualHUDRect(for: hud)
        if controller.stackExpanded || controller.isFinished {
            return full
        }
        let w = min(full.width, max(48, controller.collapsedCapsuleWidth))
        let x = full.midX - w / 2
        let extraH: CGFloat = controller.items.count > 1 ? 14 : 0
        let h = min(full.height, QuickTimerHUDView.capsuleHeight + extraH)
        let y = controller.hudAboveAvatar ? full.minY : (full.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    func alignHUD(for delegate: CompanionDelegate, fastMove: Bool) {
        guard let w = hudWindow, let host = hudHost, controller.isVisibleInHUD else { return }
        let size: CGSize
        if fastMove && w.frame.width >= 48 && w.frame.height >= 22 {
            size = w.frame.size
        } else {
            host.layoutSubtreeIfNeeded()
            let fit = host.fittingSize
            size = CGSize(width: max(48, ceil(fit.width)), height: max(22, ceil(fit.height)))
        }
        let avatar = delegate.panel?.isVisible == true ? delegate.avatarFrame() : nil
        let peek = delegate.edgeDock?.tabFrame
        let portraitDocked = delegate.isTucked && LivePortraitStore.shared.expectsPortraitOnScreen
        let effectiveTucked = delegate.isTucked && !portraitDocked
        let ref = (effectiveTucked ? peek : avatar) ?? avatar ?? peek ?? CGRect(x: 0, y: 0, width: 96, height: 96)
        guard let screen = delegate.activeScreen(ref) else { return }
        var frame = pomodoroHUDFrame(avatar: avatar, peek: peek, isTucked: effectiveTucked, bounds: screen.visibleFrame, size: size)
        let above = frame.midY >= ref.midY
        if controller.hudAboveAvatar != above {
            controller.hudAboveAvatar = above
        }
        // If Pomodoro HUD is also visible, stack cleanly below (or above) it
        if delegate.figure.pomodoro.isActive && delegate.figure.pomodoro.config.showTimer,
           let pomFrame = delegate.pomodoroWindow?.frame, delegate.pomodoroWindow?.isVisible == true {
            let below = pomFrame.minY - frame.height + hudShadowPadTop + hudShadowPadBottom - 4
            if below >= screen.visibleFrame.minY + 2 {
                frame.origin.y = below.rounded()
            } else {
                frame.origin.y = min(screen.visibleFrame.maxY - frame.height - 2, pomFrame.maxY - hudShadowPadTop - hudShadowPadBottom + 4).rounded()
            }
        }
        if fastMove || w.frame.size == frame.size {
            w.setFrameOrigin(frame.origin)
        } else {
            w.setFrame(frame, display: true)
        }
    }
}

extension CompanionDelegate {
    @objc func toggleQuickTimerInputAction() {
        QuickTimerManager.shared.toggleInput(for: self)
    }

    func alignQuickTimerHUD(fastMove: Bool = false) {
        QuickTimerManager.shared.alignHUD(for: self, fastMove: fastMove)
    }
}
