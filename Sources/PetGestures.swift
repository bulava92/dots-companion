import AppKit
import SwiftUI

enum PetGestureAction: String, CaseIterable, Identifiable {
    case none
    case reaction
    case dotsChat
    case miniChat
    case settings
    case shelf
    case quickTimer
    case pomodoro

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return LT("Ничего")
        case .reaction: return LT("Реакция")
        case .dotsChat: return LT("Чат с Dots")
        case .miniChat: return LT("Мини-чат")
        case .settings: return LT("Настройки")
        case .shelf: return LT("Кармашек")
        case .quickTimer: return LT("Быстрый таймер")
        case .pomodoro: return LT("Помодоро")
        }
    }
}

enum PetGesturePrefs {
    private static let singleClickKey = "pet-gesture-single-click"
    private static let doubleClickKey = "pet-gesture-double-click"
    private static let tripleClickKey = "pet-gesture-triple-click"
    private static let longPressKey = "pet-gesture-long-press"
    private static let cardClickOpensChatKey = "pet-card-click-opens-chat"

    private static func action(forKey key: String, defaultValue: PetGestureAction) -> PetGestureAction {
        guard let raw = UserDefaults.standard.string(forKey: key),
              let parsed = PetGestureAction(rawValue: raw) else { return defaultValue }
        return parsed
    }

    static var singleClick: PetGestureAction {
        get { action(forKey: singleClickKey, defaultValue: .reaction) }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: singleClickKey) }
    }

    static var doubleClick: PetGestureAction {
        get { action(forKey: doubleClickKey, defaultValue: .dotsChat) }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: doubleClickKey) }
    }

    static var tripleClick: PetGestureAction {
        get { action(forKey: tripleClickKey, defaultValue: .none) }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: tripleClickKey) }
    }

    static var longPress: PetGestureAction {
        get { action(forKey: longPressKey, defaultValue: .none) }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: longPressKey) }
    }

    static var cardClickOpensChat: Bool {
        get {
            UserDefaults.standard.object(forKey: cardClickOpensChatKey) == nil
                ? true
                : UserDefaults.standard.bool(forKey: cardClickOpensChatKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: cardClickOpensChatKey) }
    }
}

@MainActor
final class PetGestureRuntime {
    static let shared = PetGestureRuntime()
    var pendingClickTask: Task<Void, Never>?
    var longPressTask: Task<Void, Never>?
    var longPressFired = false
}

extension CompanionDelegate {
    func beginPetGesturePress(clickCount: Int) {
        let rt = PetGestureRuntime.shared
        rt.pendingClickTask?.cancel()
        rt.pendingClickTask = nil
        rt.longPressTask?.cancel()
        rt.longPressTask = nil
        rt.longPressFired = false

        guard PetGesturePrefs.longPress != .none, clickCount == 1 else { return }
        rt.longPressTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled, let self, self.interacting, !self.figureDragged else { return }
            if let origin = self.dragOrigin?.pointer {
                let cur = NSEvent.mouseLocation
                if hypot(cur.x - origin.x, cur.y - origin.y) > 4 { return }
            }
            PetGestureRuntime.shared.longPressFired = true
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
            _ = self.figure.playOriginal(.hop)
            self.executePetGesture(PetGesturePrefs.longPress)
        }
    }

    func shouldDeferDragForLongPress(to point: CGPoint, from origin: CGPoint) -> Bool {
        let rt = PetGestureRuntime.shared
        if rt.longPressFired { return true }
        if !figureDragged, rt.longPressTask != nil, hypot(point.x - origin.x, point.y - origin.y) <= 4 {
            return true
        }
        rt.longPressTask?.cancel()
        rt.longPressTask = nil
        return false
    }

    func finishPetGestureRelease(clickCount: Int, dragged: Bool, releasedOnFace: Bool) {
        let rt = PetGestureRuntime.shared
        rt.longPressTask?.cancel()
        rt.longPressTask = nil
        if rt.longPressFired {
            rt.longPressFired = false
            return
        }
        guard !dragged, releasedOnFace, clickCount >= 1 else { return }
        if isTucked {
            moveDock(tucked: false, animated: true)
            return
        }

        let hasTriple = PetGesturePrefs.tripleClick != .none
        if !hasTriple {
            if clickCount >= 2 {
                rt.pendingClickTask?.cancel()
                rt.pendingClickTask = nil
                executePetGesture(PetGesturePrefs.doubleClick)
            } else {
                rt.pendingClickTask?.cancel()
                rt.pendingClickTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 260_000_000)
                    guard !Task.isCancelled, let self, !self.interacting else { return }
                    self.runSingleClickGesture()
                }
            }
        } else {
            if clickCount >= 3 {
                rt.pendingClickTask?.cancel()
                rt.pendingClickTask = nil
                executePetGesture(PetGesturePrefs.tripleClick)
            } else if clickCount == 2 {
                rt.pendingClickTask?.cancel()
                rt.pendingClickTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 280_000_000)
                    guard !Task.isCancelled, let self, !self.interacting else { return }
                    self.executePetGesture(PetGesturePrefs.doubleClick)
                }
            } else {
                rt.pendingClickTask?.cancel()
                rt.pendingClickTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 280_000_000)
                    guard !Task.isCancelled, let self, !self.interacting else { return }
                    self.runSingleClickGesture()
                }
            }
        }
    }

    private func runSingleClickGesture() {
        let clickToMute = UserDefaults.standard.object(forKey: clickToMuteMicKey) == nil
            ? true : UserDefaults.standard.bool(forKey: clickToMuteMicKey)
        if clickToMute && (figure.micMuted || isMicrophoneInUse()) {
            toggleMicMuteAction()
        } else {
            executePetGesture(PetGesturePrefs.singleClick)
        }
    }

    func executePetGesture(_ action: PetGestureAction) {
        switch action {
        case .none:
            return
        case .reaction:
            figure.triggerClickReaction()
        case .dotsChat:
            openChat()
        case .miniChat:
            openPetChatAction()
        case .settings:
            openControlCenter(tab: nil)
        case .shelf:
            openPetShelfAction()
        case .quickTimer:
            toggleQuickTimerInputAction()
        case .pomodoro:
            if figure.pomodoro.isActive {
                figure.pomodoro.togglePause()
            } else {
                togglePomodoroStartStop()
            }
        }
    }
}

struct PetGesturesCardView: View {
    @State private var singleClick = PetGesturePrefs.singleClick
    @State private var doubleClick = PetGesturePrefs.doubleClick
    @State private var tripleClick = PetGesturePrefs.tripleClick
    @State private var longPress = PetGesturePrefs.longPress
    @State private var cardClickOpensChat = PetGesturePrefs.cardClickOpensChat

    var body: some View {
        SectionCard(
            title: LT("Действия по клику"),
            subtitle: LT("Назначь действия на клики, удержание и нажатие по карточке")
        ) {
            VStack(alignment: .leading, spacing: 10) {
                gestureRow(title: LT("1 клик"), selection: Binding(
                    get: { singleClick },
                    set: { singleClick = $0; PetGesturePrefs.singleClick = $0 }
                ))
                gestureRow(title: LT("2 клика"), selection: Binding(
                    get: { doubleClick },
                    set: { doubleClick = $0; PetGesturePrefs.doubleClick = $0 }
                ))
                gestureRow(title: LT("3 клика"), selection: Binding(
                    get: { tripleClick },
                    set: { tripleClick = $0; PetGesturePrefs.tripleClick = $0 }
                ))
                gestureRow(title: LT("Удерживание"), selection: Binding(
                    get: { longPress },
                    set: { longPress = $0; PetGesturePrefs.longPress = $0 }
                ))

                Divider().opacity(0.35)

                SwitchRow(
                    title: LT("Клик по карточке открывает чат"),
                    subtitle: LT("Открывает чат с Dots или Мини-чат, в зависимости от карточки"),
                    isOn: Binding(
                        get: { cardClickOpensChat },
                        set: { cardClickOpensChat = $0; PetGesturePrefs.cardClickOpensChat = $0 }
                    )
                )
            }
            .font(.system(size: 12.5))
        }
    }

    private func gestureRow(title: String, selection: Binding<PetGestureAction>) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            DotsDropdownPicker(
                options: PetGestureAction.allCases,
                selection: selection,
                titleFor: { $0.title },
                width: 175
            )
        }
    }
}

@MainActor
private final class PetInstantHitMonitorStore {
    static let shared = PetInstantHitMonitorStore()
    var globalMonitor: Any?
    var localMonitor: Any?

    func remove() {
        if let m = globalMonitor { NSEvent.removeMonitor(m); globalMonitor = nil }
        if let m = localMonitor { NSEvent.removeMonitor(m); localMonitor = nil }
    }
}

extension CompanionDelegate {
    /// Updates `panel.ignoresMouseEvents` immediately from pointer position so the
    /// very first click onto the mascot grabs it cleanly (never waiting for the 420ms idle timer).
    func refreshPanelHitTestingNow(wakeFast: Bool = false) {
        guard let p = panel, p.isVisible, !interacting, !screenLocked else { return }
        let pointer = NSEvent.mouseLocation
        let fsHidden = SmartBehaviorRuntime.shared.hiddenForFullscreenVideo
        let onFace = edgeMotion == nil && !isTucked && region(at: pointer) == "face"
        let ignore = fsHidden || (!onFace && !figure.dropTargeted)
        if p.ignoresMouseEvents != ignore {
            p.ignoresMouseEvents = ignore
        }
        if wakeFast && (onFace || p.frame.insetBy(dx: -24, dy: -24).contains(pointer)) {
            setMouseTrackingFast(true)
        }
    }

    func installInstantHitMonitors() {
        let store = PetInstantHitMonitorStore.shared
        guard store.globalMonitor == nil && store.localMonitor == nil else { return }
        let handleMove: @MainActor () -> Void = { [weak self] in
            guard let self, let p = self.panel, p.isVisible, !self.interacting, !self.screenLocked else { return }
            let pointer = NSEvent.mouseLocation
            let near = p.frame.insetBy(dx: -24, dy: -24).contains(pointer)
            if near || !p.ignoresMouseEvents {
                self.refreshPanelHitTestingNow(wakeFast: near)
            }
        }
        store.globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { _ in
            Task { @MainActor in handleMove() }
        }
        store.localMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in
            MainActor.assumeIsolated { handleMove() }
            return event
        }
    }

    func removeInstantHitMonitors() {
        PetInstantHitMonitorStore.shared.remove()
    }
}
