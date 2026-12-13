import AppKit
import SwiftUI
import Combine
import ServiceManagement

enum ControlCenterTab: String, CaseIterable, Identifiable {
    case overview
    case appearance
    case behavior
    case voice
    case aiBrain
    case pomodoro
    case petLink
    case lidAwake
    case magSafe
    case gateway

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return LT("Обзор")
        case .appearance: return LT("Внешность")
        case .behavior: return LT("Поведение")
        case .voice: return LT("Звук и голос")
        case .aiBrain: return LT("Нейросети")
        case .pomodoro: return LT("Помодоро")
        case .petLink: return LT("Питомцы")
        case .lidAwake: return "Lid Awake"
        case .magSafe: return "MagSafe LED"
        case .gateway: return LT("Шлюз Mac")
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "sparkles"
        case .appearance: return "paintbrush.pointed"
        case .behavior: return "slider.horizontal.3"
        case .voice: return "waveform"
        case .aiBrain: return "brain.head.profile"
        case .pomodoro: return "timer"
        case .petLink: return "bubble.left.and.bubble.right"
        case .lidAwake: return "laptopcomputer"
        case .magSafe: return "bolt.circle"
        case .gateway: return "antenna.radiowaves.left.and.right"
        }
    }
}

@MainActor
final class ControlCenterModel: ObservableObject {
    unowned let delegate: CompanionDelegate
    let companion: Companion
    let pomodoro: PomodoroController
    let utilities: SystemUtilitiesStore
    let pomodoroIntegration: PomodoroIntegrationController
    let healthMonitor: SystemHealthMonitor
    let petLink: PetLinkManager = .shared
    let gateway: MacGatewayStore = .shared

    @Published var selectedTab: ControlCenterTab = .overview
    @Published var companionName: String = CompanionBranding.defaultName
    @Published var dotsEnabled: Bool = true
    @Published var chatOpenMode: CompanionChatOpenMode = .app
    @Published var lidAwakeModuleEnabled: Bool = true
    @Published var magSafeModuleEnabled: Bool = true
    @Published var macGatewayModuleEnabled: Bool = true
    @Published var aiBrainModuleEnabled: Bool = true
    @Published var skin: BotSkin = .obsidian
    @Published var eyeColor: BotEyeColor = .ice
    @Published var hdrGlow: Bool = false
    @Published var hdrUnreadBadge: Bool = false
    @Published var hdrIntensity: Double = BotHDRMode.intensity()
    @Published var sizeIndex: Int = 2
    @Published var cardChime: CardChime = .tink
    @Published var edgeDock: Bool = false
    @Published var statusItemEnabled: Bool = true
    @Published var dockIconEnabled: Bool = false
    @Published var hotKeysEnabled: Bool = true
    @Published var cursorShakeSummon: Bool = true
    @Published var screenshotToClipboard: Bool = false
    @Published var screenshotDeleteOriginal: Bool = false
    @Published var musicReaction: Bool = true
    @Published var loginItemEnabled: Bool = false
    @Published var dndUntil: Double = 0
    @Published var quietCalls: Bool = true
    @Published var clickToMuteMic: Bool = true
    @Published var quietChatGPT: Bool = false
    @Published var cardHistory: [CompanionDelegate.CardSnapshot] = []

    private var cancellables: Set<AnyCancellable> = []

    static var sizeNames: [String] { [LT("Крошечная"), LT("Маленькая"), LT("Обычная"), LT("Крупная"), LT("Огромная"), LT("Гигантская")] }
    static var basicAnimations: [(String, String, Effect)] {
        [
            (LT("Подмигнуть"), "eye", .wink),
            (LT("Помахать"), "hand.wave", .wave),
            (LT("Подпрыгнуть"), "arrow.up.circle", .hop),
            (LT("Пируэт"), "arrow.triangle.2.circlepath", .pirouette),
            (LT("Сальто"), "figure.gymnastics", .backflip),
            (LT("Конфетти"), "party.popper", .confetti)
        ]
    }

    init(delegate: CompanionDelegate, utilities: SystemUtilitiesStore) {
        self.delegate = delegate
        self.companion = delegate.figure
        self.pomodoro = delegate.figure.pomodoro
        self.utilities = utilities
        self.pomodoroIntegration = delegate.pomodoroIntegration
        self.healthMonitor = delegate.healthMonitor
        syncFromDelegate()
    }

    func setObserving(_ active: Bool) {
        if active {
            guard cancellables.isEmpty else { return }
            // Subscribe only to low-frequency status fields on Companion (avoid 50Hz gaze/blink redraws)
            Publishers.MergeMany([
                companion.$active.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
                companion.$isWorking.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
                companion.$nightVisorActive.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
                companion.$micMuted.removeDuplicates().map { _ in () }.eraseToAnyPublisher(),
                companion.$onCallIndicator.removeDuplicates().map { _ in () }.eraseToAnyPublisher()
            ])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
            pomodoro.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &cancellables)
            utilities.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &cancellables)
            pomodoroIntegration.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &cancellables)
            healthMonitor.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &cancellables)
            petLink.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &cancellables)
            gateway.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.objectWillChange.send() }
                .store(in: &cancellables)
            DispatchQueue.main.async { [weak self] in
                self?.gateway.refresh()
            }
        } else {
            cancellables.removeAll()
        }
    }

    var visibleTabs: [ControlCenterTab] {
        ControlCenterTab.allCases.filter { tab in
            switch tab {
            case .lidAwake: return lidAwakeModuleEnabled
            case .magSafe: return magSafeModuleEnabled
            case .gateway: return macGatewayModuleEnabled
            case .aiBrain: return aiBrainModuleEnabled
            default: return true
            }
        }
    }

    func syncFromDelegate() {
        let d = UserDefaults.standard
        companionName = CompanionBranding.name(in: d)
        dotsEnabled = CompanionModulePrefs.dotsEnabled
        chatOpenMode = CompanionModulePrefs.chatOpenMode
        lidAwakeModuleEnabled = utilities.lidAwakeModuleEnabled
        magSafeModuleEnabled = utilities.magSafeModuleEnabled
        macGatewayModuleEnabled = CompanionModulePrefs.macGatewayEnabled
        aiBrainModuleEnabled = CompanionModulePrefs.aiBrainEnabled
        if !visibleTabs.contains(selectedTab) {
            selectedTab = .overview
        }
        skin = BotSkin.selected(in: d)
        eyeColor = BotEyeColor.selected(in: d)
        hdrGlow = BotHDRMode.isEnabled(in: d)
        hdrUnreadBadge = BotHDRMode.isUnreadBadgeEnabled(in: d)
        hdrIntensity = BotHDRMode.intensity(in: d)
        sizeIndex = CompanionDelegate.sizes.firstIndex(of: companion.size) ?? 2
        cardChime = CardChime.selected(in: d)
        edgeDock = d.bool(forKey: "tuck-at-screen-edge")
        statusItemEnabled = d.object(forKey: statusItemEnabledKey) == nil ? true : d.bool(forKey: statusItemEnabledKey)
        dockIconEnabled = d.bool(forKey: CompanionBranding.dockIconEnabledKey)
        hotKeysEnabled = d.object(forKey: globalHotKeysEnabledKey) == nil ? true : d.bool(forKey: globalHotKeysEnabledKey)
        cursorShakeSummon = CursorShakePrefs.enabled
        screenshotToClipboard = ScreenshotClipboardPrefs.enabled
        screenshotDeleteOriginal = ScreenshotClipboardPrefs.deleteOriginal
        musicReaction = d.object(forKey: musicReactionEnabledKey) == nil ? true : d.bool(forKey: musicReactionEnabledKey)
        loginItemEnabled = SMAppService.mainApp.status == .enabled
        dndUntil = d.double(forKey: dndUntilKey)
        quietCalls = d.object(forKey: quietCallsKey) == nil ? true : d.bool(forKey: quietCallsKey)
        clickToMuteMic = d.object(forKey: clickToMuteMicKey) == nil ? true : d.bool(forKey: clickToMuteMicKey)
        quietChatGPT = d.bool(forKey: quietCardsKey)
        cardHistory = delegate.cardHistory
    }

    var isDNDNow: Bool { isDNDActive(until: dndUntil) }

    var dndRemaining: Double {
        guard dndUntil > 0 else { return 0 }
        return max(0, dndUntil - Date().timeIntervalSince1970)
    }

    var dndSummary: String {
        if dndUntil < 0 { return LT("До отмены") }
        let rem = dndUntil - Date().timeIntervalSince1970
        if rem > 0 { return L("Ещё \(formatDurationCompact(Int(ceil(rem))))", "\(formatDurationCompact(Int(ceil(rem)))) left") }
        return LT("Выключено")
    }

    func setCompanionName(_ raw: String) {
        CompanionBranding.setName(raw)
        companionName = CompanionBranding.name()
        delegate.updateStatusItemAppearance()
        petLink.refreshProfileOnServer()
    }
    func setDotsEnabled(_ enabled: Bool) {
        guard enabled != dotsEnabled else { return }
        CompanionModulePrefs.dotsEnabled = enabled
        dotsEnabled = enabled
        delegate.syncDotsIntegration()
    }
    func setChatOpenMode(_ mode: CompanionChatOpenMode) {
        CompanionModulePrefs.chatOpenMode = mode
        chatOpenMode = mode
    }
    func setLidAwakeModule(_ enabled: Bool) {
        guard enabled != lidAwakeModuleEnabled else { return }
        utilities.lidAwakeModuleEnabled = enabled
        lidAwakeModuleEnabled = enabled
        if !enabled && selectedTab == .lidAwake { selectedTab = .overview }
    }
    func setMagSafeModule(_ enabled: Bool) {
        guard enabled != magSafeModuleEnabled else { return }
        utilities.magSafeModuleEnabled = enabled
        magSafeModuleEnabled = enabled
        if !enabled && selectedTab == .magSafe { selectedTab = .overview }
    }
    func setMacGatewayModule(_ enabled: Bool) {
        guard enabled != macGatewayModuleEnabled else { return }
        CompanionModulePrefs.macGatewayEnabled = enabled
        macGatewayModuleEnabled = enabled
        if !enabled && selectedTab == .gateway { selectedTab = .overview }
    }
    func setAIBrainModule(_ enabled: Bool) {
        guard enabled != aiBrainModuleEnabled else { return }
        CompanionModulePrefs.aiBrainEnabled = enabled
        aiBrainModuleEnabled = enabled
        if !enabled && selectedTab == .aiBrain { selectedTab = .overview }
    }
    func setPetLinkEnabled(_ enabled: Bool) {
        petLink.enabled = enabled
    }
    func setDockIcon(_ enabled: Bool) {
        guard enabled != dockIconEnabled else { return }
        UserDefaults.standard.set(enabled, forKey: CompanionBranding.dockIconEnabledKey)
        dockIconEnabled = enabled
        NSApp.setActivationPolicy(enabled ? .regular : .accessory)
        if enabled {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
    func pickSkin(_ next: BotSkin) { CustomPetStore.shared.select(id: nil); delegate.applySkin(next); syncFromDelegate(); petLink.refreshProfileOnServer() }
    func pickEyeColor(_ next: BotEyeColor) { delegate.applyEyeColor(next); syncFromDelegate(); petLink.refreshProfileOnServer() }
    func setHDRGlow(_ enabled: Bool) { guard enabled != hdrGlow else { return }; delegate.applyHDRGlow(enabled); syncFromDelegate() }
    func setHDRUnreadBadge(_ enabled: Bool) { guard enabled != hdrUnreadBadge else { return }; delegate.applyHDRUnreadBadge(enabled); syncFromDelegate() }
    func setHDRIntensity(_ value: Double) {
        let clamped = min(2.0, max(0.5, value))
        guard abs(clamped - hdrIntensity) > 0.001 else { return }
        hdrIntensity = clamped
        delegate.applyHDRIntensity(clamped)
    }
    func pickSize(index: Int) { delegate.applySizeIndex(index); syncFromDelegate() }
    func pickCardChime(_ next: CardChime) { delegate.applyCardChime(next); syncFromDelegate() }
    func setEdgeDock(_ enabled: Bool) { guard enabled != edgeDock else { return }; delegate.toggleEdgeDock(); syncFromDelegate() }
    func setStatusItem(_ enabled: Bool) { guard enabled != statusItemEnabled else { return }; delegate.toggleStatusItemFromUI(); syncFromDelegate() }
    func setHotKeys(_ enabled: Bool) { guard enabled != hotKeysEnabled else { return }; delegate.toggleGlobalHotKeysFromUI(); syncFromDelegate() }
    func setCursorShakeSummon(_ enabled: Bool) { CursorShakePrefs.enabled = enabled; cursorShakeSummon = enabled; CursorShakeSummonManager.shared.syncMonitoring() }
    func setScreenshotToClipboard(_ enabled: Bool) { ScreenshotClipboardPrefs.enabled = enabled; screenshotToClipboard = enabled; ScreenshotClipboardWatcher.shared.syncMonitoring() }
    func setScreenshotDeleteOriginal(_ enabled: Bool) { ScreenshotClipboardPrefs.deleteOriginal = enabled; screenshotDeleteOriginal = enabled }
    func setMusicReaction(_ enabled: Bool) { guard enabled != musicReaction else { return }; delegate.toggleMusicReactionFromUI(); syncFromDelegate() }
    func setLoginItem(_ enabled: Bool) { guard enabled != loginItemEnabled else { return }; delegate.toggleLoginItem(); syncFromDelegate() }
    func setDND(until: Double) { delegate.applyDNDFromUI(until: until); syncFromDelegate() }
    func setQuietCalls(_ enabled: Bool) { guard enabled != quietCalls else { return }; delegate.toggleQuietCallsFromUI(); syncFromDelegate() }
    func setClickToMuteMic(_ enabled: Bool) {
        guard enabled != clickToMuteMic else { return }
        UserDefaults.standard.set(enabled, forKey: clickToMuteMicKey)
        clickToMuteMic = enabled
    }
    func setQuietChatGPT(_ enabled: Bool) { guard enabled != quietChatGPT else { return }; delegate.toggleQuietCards(); syncFromDelegate() }
    func playEffect(_ effect: Effect) { delegate.playEffectFromUI(effect) }
    func toggleVisibility() { delegate.toggleVisibilityFromUI(); syncFromDelegate() }
    func openChat() { delegate.openChat() }
    func stopWorking() { companion.stopWorking() }
    func reopenCard(_ card: CompanionDelegate.CardSnapshot) { delegate.presentSnapshot(card) }
    func clearHistory() { delegate.clearCardHistoryFromUI(); syncFromDelegate() }
    func togglePomodoro() { delegate.togglePomodoroStartStopFromUI() }
    func toggleMicMute() { delegate.toggleMicMuteAction() }
    func previewSound(_ chime: CardChime) { delegate.previewChime(chime) }
}

// MARK: - Window Controller

@MainActor
final class ControlCenterWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private var window: NSWindow?
    private var savedFrame: NSRect?
    private var splitController: FixedSidebarSplitViewController?
    private var titleCancellable: AnyCancellable?
    private let model: ControlCenterModel

    private static let trackingSeparatorID = NSToolbarItem.Identifier("cc.trackingSeparator")
    private static let actionsItemID = NSToolbarItem.Identifier("cc.actions")

    init(delegate: CompanionDelegate, utilities: SystemUtilitiesStore) {
        self.model = ControlCenterModel(delegate: delegate, utilities: utilities)
        super.init()
    }

    static let pinKey = "window-pin-control-center"

    func setPinned(_ pinned: Bool) {
        window?.level = pinned ? .floating : .normal
    }

    func show(tab: ControlCenterTab? = nil) {
        model.setObserving(true)
        if let tab { model.selectedTab = tab }
        model.syncFromDelegate()

        if window == nil {
            let splitVC = FixedSidebarSplitViewController()
            splitVC.splitView.isVertical = true
            splitVC.splitView.dividerStyle = .thin

            let sidebarHost = NSHostingController(rootView: ControlCenterSidebarView(model: model))
            let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarHost)
            sidebarItem.minimumThickness = 240
            sidebarItem.maximumThickness = 240
            sidebarItem.preferredThicknessFraction = NSSplitViewItem.unspecifiedDimension
            sidebarItem.canCollapse = false
            sidebarItem.allowsFullHeightLayout = true
            sidebarItem.titlebarSeparatorStyle = .none

            let detailHost = NSHostingController(rootView: ControlCenterDetailView(model: model))
            let detailItem = NSSplitViewItem(viewController: detailHost)
            detailItem.minimumThickness = 540
            detailItem.allowsFullHeightLayout = true
            detailItem.titlebarSeparatorStyle = .automatic

            splitVC.addSplitViewItem(sidebarItem)
            splitVC.addSplitViewItem(detailItem)
            self.splitController = splitVC

            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 860, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            configureNativeTranslucentWindow(
                win,
                title: model.selectedTab.title,
                titleVisibility: .visible,
                titlebarAppearsTransparent: false,
                minSize: NSSize(width: 760, height: 540),
                maxSize: NSSize(width: 1140, height: 860),
                pinKey: Self.pinKey
            )
            win.contentViewController = splitVC

            let toolbar = NSToolbar(identifier: "DotsCompanionControlCenterToolbar")
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            toolbar.autosavesConfiguration = false
            win.toolbar = toolbar
            win.toolbarStyle = .unified

            if let f = savedFrame { win.setFrame(f, display: false) } else { win.center() }
            win.delegate = self
            window = win

            let observedModel = self.model
            titleCancellable = observedModel.$selectedTab
                .merge(with: AppLocalization.shared.$language.map { _ in observedModel.selectedTab })
                .receive(on: RunLoop.main)
                .sink { [weak self] currentTab in
                    self?.window?.title = currentTab.title
                }
        } else {
            window?.title = model.selectedTab.title
        }

        model.utilities.startPolling(interval: 5.0)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self] in
            self?.window?.makeFirstResponder(nil)
        }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.trackingSeparatorID, .flexibleSpace, Self.actionsItemID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.trackingSeparatorID, .flexibleSpace, Self.actionsItemID]
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        if itemIdentifier == Self.trackingSeparatorID, let splitView = splitController?.splitView {
            return NSTrackingSeparatorToolbarItem(
                identifier: itemIdentifier,
                splitView: splitView,
                dividerIndex: 0
            )
        }
        if itemIdentifier == Self.actionsItemID {
            let item = NSToolbarItem(itemIdentifier: itemIdentifier)
            let hosting = NSHostingView(
                rootView: ControlCenterToolbarView(model: model, onTogglePin: { [weak self] pinned in
                    self?.setPinned(pinned)
                })
            )
            hosting.translatesAutoresizingMaskIntoConstraints = false
            item.view = hosting
            item.isBordered = false
            return item
        }
        return nil
    }

    private func teardownWindow() {
        titleCancellable?.cancel()
        titleCancellable = nil
        if let w = window {
            savedFrame = w.frame
            w.delegate = nil
            w.toolbar = nil
            w.contentViewController = nil
            w.orderOut(nil)
            window = nil
        }
        splitController = nil
        model.setObserving(false)
        model.utilities.stopPolling()
    }

    func hide() { teardownWindow() }

    func windowWillClose(_ notification: Notification) { teardownWindow() }

    var isVisible: Bool { window?.isVisible == true }
}

// MARK: - Native Sidebar, Detail & Toolbar Views

struct ControlCenterRootView: View {
    @ObservedObject var model: ControlCenterModel
    var body: some View {
        HStack(spacing: 0) {
            ControlCenterSidebarView(model: model)
            Divider()
            ControlCenterDetailView(model: model)
        }
    }
}

struct ControlCenterToolbarView: View {
    @ObservedObject var model: ControlCenterModel
    var onTogglePin: (Bool) -> Void = { _ in }
    @ObservedObject private var loc = AppLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    private var uiAccent: Color {
        model.eyeColor.uiAccent(for: colorScheme)
    }

    var body: some View {
        HStack(spacing: 8) {
            DotsIconButton(
                symbol: model.companion.active ? "eye.slash" : "eye",
                tint: uiAccent,
                active: model.companion.active,
                size: 26,
                iconSize: 12,
                helpText: model.companion.active ? LT("Спрятать питомца") : LT("Показать питомца")
            ) {
                model.toggleVisibility()
            }

            UpdateTopBarBadge(accent: uiAccent)

            WindowPinButton(
                storageKey: ControlCenterWindowController.pinKey,
                accent: uiAccent,
                styleDark: false,
                size: 26,
                onToggle: onTogglePin
            )
        }
        .padding(.horizontal, 4)
        .id(loc.language)
        .environment(\.controlAccent, uiAccent)
        .tint(uiAccent)
    }
}

struct ControlCenterSidebarView: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var loc = AppLocalization.shared
    @ObservedObject private var aiConfig = AIConfigStore.shared
    @Environment(\.colorScheme) private var colorScheme

    private var uiAccent: Color {
        model.eyeColor.uiAccent(for: colorScheme)
    }

    private struct SidebarSection: Identifiable {
        let id: String
        let title: String
        let tabs: [ControlCenterTab]
    }

    private var sidebarSections: [SidebarSection] {
        var sections: [SidebarSection] = [
            SidebarSection(id: "pet", title: LT("Питомец"), tabs: [.overview, .appearance, .behavior]),
            SidebarSection(id: "tools", title: LT("Инструменты"), tabs: model.visibleTabs.filter { $0 == .aiBrain || $0 == .voice || $0 == .pomodoro || $0 == .petLink })
        ]
        let macTabs = model.visibleTabs.filter { $0 == .lidAwake || $0 == .magSafe || $0 == .gateway }
        if !macTabs.isEmpty {
            sections.append(SidebarSection(id: "mac", title: LT("Система Mac"), tabs: macTabs))
        }
        return sections
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    BotBodyFace(
                        size: 36,
                        mood: .neutral(blink: 0, lookX: 0.12, lookY: 0, sly: 0.25),
                        skin: model.skin,
                        eyeColor: model.eyeColor,
                        yaw: 12,
                        pitch: -4,
                        hdrEnabled: model.hdrGlow,
                        hdrIntensity: model.hdrIntensity
                    )
                    .frame(width: 36, height: 36)
                    .background(
                        Circle()
                            .fill(model.eyeColor.swiftUIColor.opacity(0.18))
                            .blur(radius: 8)
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.companionName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Circle()
                                .fill(model.companion.isWorking ? Color.orange : (model.companion.active ? Color.green : Color.secondary))
                                .frame(width: 6, height: 6)
                            Text(model.companion.isWorking ? LT("В работе") : (model.companion.active ? LT("На экране") : LT("Скрыт")))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.top, 6)

                ForEach(sidebarSections) { section in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(section.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 2)

                        ForEach(section.tabs) { tab in
                            let selected = model.selectedTab == tab
                            Button {
                                model.selectedTab = tab
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: tab.symbol)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(selected ? uiAccent : .secondary)
                                        .frame(width: 20)

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(tab.title)
                                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if let subtitle = badgeSubtitle(for: tab), !subtitle.isEmpty {
                                            Text(subtitle)
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                    if let dot = badgeColor(for: tab) {
                                        Circle()
                                            .fill(dot)
                                            .frame(width: 6, height: 6)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6.5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(selected ? uiAccent.opacity(0.16) : Color.clear)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(selected ? uiAccent.opacity(0.45) : Color.clear, lineWidth: 1)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .dotsInteractiveHover(tint: uiAccent, cornerRadius: 9, scale: DotsHoverTokens.tileScale)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .frame(minWidth: 240, maxWidth: 240, maxHeight: .infinity)
        .id(loc.language)
        .environment(\.controlAccent, uiAccent)
        .tint(uiAccent)
        .onChange(of: model.selectedTab) { _, tab in
            DispatchQueue.main.async {
                NSApp.keyWindow?.makeFirstResponder(nil)
                if (tab == .lidAwake && model.lidAwakeModuleEnabled)
                    || (tab == .magSafe && model.magSafeModuleEnabled)
                {
                    model.utilities.refreshAll()
                }
            }
        }
    }

    private func badgeColor(for tab: ControlCenterTab) -> Color? {
        switch tab {
        case .overview:
            if model.companion.isWorking { return .orange }
            return model.companion.active ? .green : .secondary
        case .appearance:
            return model.eyeColor.swiftUIColor
        case .behavior:
            return model.companion.nightVisorActive ? BotEyeColor.amber.swiftUIColor : nil
        case .voice:
            if model.isDNDNow { return .orange }
            return VoiceTTSPrefs.enabled ? .green : nil
        case .aiBrain:
            return AIConfigStore.shared.anyProviderReady ? .green : .orange
        case .pomodoro:
            return model.pomodoro.isActive ? model.pomodoro.phase.accentColor : nil
        case .petLink:
            if model.petLink.unreadCount > 0 { return .orange }
            return model.petLink.enabled ? model.petLink.status.color : nil
        case .lidAwake:
            guard model.utilities.lidAwake.installed else { return nil }
            return model.utilities.lidAwake.isEnabled ? .green : .secondary
        case .magSafe:
            guard model.utilities.magSafe.installed else { return nil }
            return model.utilities.magSafe.currentMode.tintColor
        case .gateway:
            return model.gateway.badgeColor
        }
    }

    private func badgeSubtitle(for tab: ControlCenterTab) -> String? {
        switch tab {
        case .overview:
            return model.companion.isWorking ? LT("В работе") : (model.companion.active ? LT("На экране") : LT("Скрыта"))
        case .appearance:
            return model.skin.title
        case .behavior:
            return model.companion.nightVisorActive ? LT("Ночной визор") : nil
        case .voice:
            if model.isDNDNow { return LT("Тихо") }
            return VoiceTTSPrefs.enabled ? VoiceTTSPrefs.provider.title : LT("Выкл")
        case .aiBrain:
            let route = AIConfigStore.shared.config.defaultRoute
            return AIConfigStore.shared.isProviderReady(route.provider) ? route.provider.shortName : LT("Настроить")
        case .pomodoro:
            return model.pomodoro.isActive ? model.pomodoro.formattedTime : "\(model.pomodoro.config.workMinutes)/\(model.pomodoro.config.breakMinutes) \(LT("мин"))"
        case .petLink:
            if !model.petLink.enabled { return LT("Выкл") }
            if model.petLink.unreadCount > 0 { return L("Новых: \(model.petLink.unreadCount)", "New: \(model.petLink.unreadCount)") }
            return model.petLink.isConnected ? L("Онлайн (\(model.petLink.peers.count))", "Online (\(model.petLink.peers.count))") : model.petLink.status.label
        case .lidAwake:
            return model.utilities.lidAwake.installed ? model.utilities.lidAwake.shortStatusLabel : nil
        case .magSafe:
            return model.utilities.magSafe.installed ? model.utilities.magSafe.currentMode.shortTitle : nil
        case .gateway:
            return model.gateway.shortStatusLabel
        }
    }
}

struct ControlCenterDetailView: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var loc = AppLocalization.shared
    @Environment(\.colorScheme) private var colorScheme

    private var uiAccent: Color {
        model.eyeColor.uiAccent(for: colorScheme)
    }

    var body: some View {
        VStack(spacing: 0) {
            UpdateBannerView(accent: uiAccent)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch model.selectedTab {
                    case .overview:
                        OverviewTabView(model: model)
                    case .appearance:
                        AppearanceTabView(model: model)
                    case .behavior:
                        BehaviorTabView(model: model)
                    case .voice:
                        VoiceAndSoundTabView(model: model)
                    case .aiBrain:
                        AIBrainSection(model: model)
                    case .pomodoro:
                        PomodoroTabView(model: model)
                    case .petLink:
                        PetLinkTabView(model: model)
                    case .lidAwake:
                        LidAwakeTabView(model: model)
                    case .magSafe:
                        MagSafeTabView(model: model)
                    case .gateway:
                        MacGatewayTabView(model: model)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 26)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(loc.language)
        .environment(\.controlAccent, uiAccent)
        .tint(uiAccent)
        .sheet(isPresented: Binding(
            get: { model.utilities.diagnosticsText != nil },
            set: { if !$0 { model.utilities.diagnosticsText = nil } }
        )) {
            DiagnosticsSheetView(
                text: model.utilities.diagnosticsText ?? "",
                onClose: { model.utilities.diagnosticsText = nil }
            )
        }
    }
}

// MARK: - Shared Design System Components

struct PageHeader: View {
    let title: String
    let subtitle: String
    var trailing: AnyView? = nil

    var body: some View {
        if !subtitle.isEmpty || trailing != nil {
            HStack(alignment: .center, spacing: 12) {
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let trailing { trailing }
            }
            .padding(.bottom, 2)
        }
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var trailing: AnyView? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let trailing { trailing }
            }
            content()
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.76))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.13), Color.primary.opacity(0.055)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
    }
}

struct SwitchRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    @Environment(\.controlAccent) private var accent

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(accent)
        }
    }
}

struct NestedOptionContainer<Content: View>: View {
    @Environment(\.controlAccent) private var accent
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 10) {
            Capsule()
                .fill(accent.opacity(0.45))
                .frame(width: 2.5)
                .padding(.vertical, 2)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.038))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.065), lineWidth: 1)
        )
        .padding(.leading, 4)
        .padding(.top, -2)
    }
}

struct CompactSegmentedPicker<Option: Hashable & Identifiable>: View {
    let options: [Option]
    let titleFor: (Option) -> String
    @Binding var selection: Option
    @Environment(\.controlAccent) private var accent

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options) { opt in
                let isSelected = selection == opt
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        selection = opt
                    }
                } label: {
                    Text(titleFor(opt))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? accent : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? accent.opacity(0.18) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(isSelected ? accent.opacity(0.45) : Color.clear, lineWidth: 1)
                        )
                        .dotsInteractiveHover(tint: accent, cornerRadius: 7, scale: DotsHoverTokens.buttonScale)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }
}

private struct ControlAccentKey: EnvironmentKey {
    static let defaultValue: Color = .accentColor
}

extension EnvironmentValues {
    var controlAccent: Color {
        get { self[ControlAccentKey.self] }
        set { self[ControlAccentKey.self] = newValue }
    }
}

struct PillButton: View {
    let title: String
    var symbol: String? = nil
    var active: Bool = false
    var tint: Color = .accentColor
    var compact: Bool = false
    var fullWidth: Bool = false
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: compact ? 11 : 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, compact ? 10 : 12)
            .padding(.vertical, compact ? 6 : 7)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        active
                            ? tint.opacity(hovered ? 0.30 : 0.22)
                            : (hovered ? tint.opacity(0.14) : Color.primary.opacity(0.055))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        active
                            ? tint.opacity(hovered ? 0.90 : 0.75)
                            : (hovered ? tint.opacity(0.50) : Color.primary.opacity(0.08)),
                        lineWidth: 1
                    )
            )
            .foregroundStyle(active || hovered ? tint : .primary)
            .scaleEffect(hovered && !reduceMotion ? 1.02 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { inside in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { hovered = inside }
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear { if hovered { hovered = false; NSCursor.pop() } }
    }
}

struct InfoChip: View {
    let symbol: String
    let text: String
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
    }
}

private struct StatusTile: View {
    let icon: String
    let title: String
    let value: String
    let tint: Color
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(tint.opacity(0.16))
                        .frame(width: 34, height: 34)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(value)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .dotsInteractiveHover(tint: tint == .secondary ? .accentColor : tint, cornerRadius: 12, scale: DotsHoverTokens.tileScale)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }
}

// MARK: - 1. Overview Tab

private struct OverviewTabView: View {
    @ObservedObject var model: ControlCenterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: LT("Обзор"),
                subtitle: LT("Все статусы, анимации и последние карточки в одном месте"),
                trailing: AnyView(
                    HStack(spacing: 8) {
                        PillButton(
                            title: model.companion.micMuted ? LT("Микрофон выкл") : LT("Микрофон"),
                            symbol: model.companion.micMuted ? "mic.slash.fill" : "mic.fill",
                            active: model.companion.micMuted,
                            tint: .red,
                            compact: true
                        ) {
                            model.toggleMicMute()
                        }
                        if model.companion.isWorking {
                            PillButton(title: LT("Сбросить «В работе»"), symbol: "stop.circle", active: true, tint: .orange, compact: true) {
                                model.stopWorking()
                            }
                        }
                        PillButton(title: LT("Обновить"), symbol: "arrow.clockwise", compact: true) {
                            model.utilities.refreshAll()
                            model.syncFromDelegate()
                        }
                    }
                )
            )

            HStack(spacing: 8) {
                InfoChip(
                    symbol: model.healthMonitor.networkOnline ? "wifi" : "wifi.slash",
                    text: model.healthMonitor.networkOnline ? LT("Сеть: ОК") : LT("Нет сети"),
                    tint: model.healthMonitor.networkOnline ? .green : .red
                )
                InfoChip(
                    symbol: model.healthMonitor.vpnActive ? "lock.shield.fill" : "shield",
                    text: model.healthMonitor.vpnActive ? LT("VPN: активен") : LT("VPN: выкл"),
                    tint: model.healthMonitor.vpnActive ? .green : .secondary
                )
                InfoChip(
                    symbol: model.companion.micMuted ? "mic.slash.fill" : "mic",
                    text: model.companion.micMuted ? LT("Микрофон: MUTE") : LT("Микрофон: вкл"),
                    tint: model.companion.micMuted ? .red : .secondary
                )
                Spacer()
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                StatusTile(
                    icon: "sparkles",
                    title: model.companionName,
                    value: model.companion.isWorking ? LT("В работе") : (model.companion.active ? LT("На экране") : LT("Скрыт")),
                    tint: model.companion.isWorking ? .orange : (model.companion.active ? .green : .secondary)
                ) { model.selectedTab = .appearance }

                StatusTile(
                    icon: "timer",
                    title: LT("Помодоро"),
                    value: model.pomodoro.isActive ? "\(model.pomodoro.phase.shortLabel) • \(model.pomodoro.formattedTime)" : "\(model.pomodoro.config.workMinutes)/\(model.pomodoro.config.breakMinutes) \(LT("мин"))",
                    tint: model.pomodoro.isActive ? model.pomodoro.phase.accentColor : .secondary
                ) { model.selectedTab = .pomodoro }

                if model.lidAwakeModuleEnabled {
                    StatusTile(
                        icon: "laptopcomputer",
                        title: "Lid Awake",
                        value: model.utilities.lidAwake.shortStatusLabel,
                        tint: model.utilities.lidAwake.isEnabled ? .green : .secondary
                    ) { model.selectedTab = .lidAwake }
                }

                if model.magSafeModuleEnabled {
                    StatusTile(
                        icon: "bolt.circle",
                        title: "MagSafe LED",
                        value: model.utilities.magSafe.shortStatusLabel,
                        tint: model.utilities.magSafe.currentMode.tintColor
                    ) { model.selectedTab = .magSafe }
                }

                if model.petLink.enabled {
                    StatusTile(
                        icon: "bubble.left.and.bubble.right",
                        title: LT("Питомцы"),
                        value: model.petLink.isConnected ? L("Онлайн (\(model.petLink.peers.count))", "Online (\(model.petLink.peers.count))") : model.petLink.status.label,
                        tint: model.petLink.status.color
                    ) { model.selectedTab = .petLink }
                }
            }

            SectionCard(title: LT("Анимации и фирменные трюки"), subtitle: L("Нажми, чтобы \(model.companionName) исполнил реакцию прямо на экране", "Click to have \(model.companionName) perform a reaction on screen")) {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(ControlCenterModel.basicAnimations, id: \.0) { title, symbol, effect in
                            PillButton(title: title, symbol: symbol, compact: true, fullWidth: true) {
                                model.playEffect(effect)
                            }
                        }
                    }
                    Divider().opacity(0.5)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(SignatureMotion.allCases, id: \.rawValue) { motion in
                            PillButton(title: motion.title, compact: true, fullWidth: true) {
                                if let eff = Effect(rawValue: motion.rawValue) {
                                    model.playEffect(eff)
                                }
                            }
                        }
                    }
                }
            }

            SectionCard(
                title: L("История карточек (\(model.cardHistory.count))", "Card History (\(model.cardHistory.count))"),
                trailing: model.cardHistory.isEmpty ? nil : AnyView(
                    PillButton(title: LT("Очистить"), compact: true) { model.clearHistory() }
                )
            ) {
                if model.cardHistory.isEmpty {
                    Text(LT("Карточек пока не было"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 5) {
                        ForEach(Array(model.cardHistory.prefix(6)), id: \.id) { card in
                            Button {
                                model.reopenCard(card)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "text.bubble")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                    Text(card.text.replacingOccurrences(of: "\n", with: " "))
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text(Self.timeFormatter.string(from: card.at))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Color.primary.opacity(0.045))
                                )
                                .dotsInteractiveHover(tint: model.eyeColor.swiftUIColor, cornerRadius: 8, scale: DotsHoverTokens.tileScale)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

// MARK: - CompanionDelegate Bridge & Compact Menu

extension CompanionDelegate {
    func openControlCenter(tab: ControlCenterTab? = nil) {
        if controlCenter == nil {
            controlCenter = ControlCenterWindowController(delegate: self, utilities: systemUtilities)
        }
        controlCenter?.show(tab: tab)
    }

    @objc func openControlCenterAction() { openControlCenter(tab: nil) }
    @objc func openPomodoroSettingsAction() { openControlCenter(tab: .pomodoro) }
    @objc func openPetLinkSettingsAction() { openControlCenter(tab: .petLink) }
    @objc func openLidAwakeSettingsAction() { openControlCenter(tab: .lidAwake) }
    @objc func openMagSafeSettingsAction() { openControlCenter(tab: .magSafe) }

    func quickPomodoroMenuItem() -> NSMenuItem {
        let p = figure.pomodoro
        let title: String
        if p.isActive {
            let tag = p.paused ? LT("Пауза").lowercased() : p.phase.shortLabel
            title = "\(LT("Помодоро")): \(tag) \(p.formattedTime)"
        } else {
            title = LT("Помодоро")
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: LT("Помодоро"))

        let toggle = NSMenuItem(title: p.isActive ? LT("Стоп") : "\(LT("Старт")) (\(p.config.workMinutes) \(LT("мин")))", action: #selector(togglePomodoroStartStop), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        if p.isActive {
            let pause = NSMenuItem(title: p.paused ? LT("Продолжить") : LT("Пауза"), action: #selector(togglePomodoroPause), keyEquivalent: "")
            pause.target = self
            menu.addItem(pause)

            let skip = NSMenuItem(title: LT("Следующий этап"), action: #selector(skipPomodoroPhase), keyEquivalent: "")
            skip.target = self
            menu.addItem(skip)
        }

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: LT("Настроить Помодоро…"), action: #selector(openPomodoroSettingsAction), keyEquivalent: "")
        prefs.target = self
        menu.addItem(prefs)

        item.submenu = menu
        return item
    }

    func quickLidAwakeMenuItem() -> NSMenuItem {
        let lid = systemUtilities.lidAwake
        let item = NSMenuItem(title: "Lid Awake: \(lid.shortStatusLabel)", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Lid Awake")

        let onItem = NSMenuItem(title: LT("Включить постоянно"), action: #selector(quickLidAwakeOn), keyEquivalent: "")
        onItem.target = self
        onItem.state = (lid.isEnabled && !lid.isTemporary) ? .on : .off
        menu.addItem(onItem)

        let offItem = NSMenuItem(title: LT("Выключить"), action: #selector(quickLidAwakeOff), keyEquivalent: "")
        offItem.target = self
        offItem.state = !lid.isEnabled ? .on : .off
        menu.addItem(offItem)

        menu.addItem(.separator())
        let m15 = NSMenuItem(title: LT("На 15 минут"), action: #selector(quickLidAwake15m), keyEquivalent: "")
        m15.target = self
        menu.addItem(m15)

        let h1 = NSMenuItem(title: LT("На 1 час"), action: #selector(quickLidAwake1h), keyEquivalent: "")
        h1.target = self
        menu.addItem(h1)

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: LT("Настройки Lid Awake…"), action: #selector(openLidAwakeSettingsAction), keyEquivalent: "")
        prefs.target = self
        menu.addItem(prefs)

        item.submenu = menu
        return item
    }

    func quickMagSafeMenuItem() -> NSMenuItem {
        let ms = systemUtilities.magSafe
        let item = NSMenuItem(title: "MagSafe LED: \(ms.currentMode.shortTitle)", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "MagSafe LED")

        let quickModes: [MagSafeLEDMode] = [.system, .off, .green, .orange]
        for mode in quickModes {
            let entry = NSMenuItem(title: mode.title, action: #selector(quickMagSafeMode(_:)), keyEquivalent: "")
            entry.representedObject = mode.rawValue
            entry.target = self
            entry.state = ms.currentMode == mode ? .on : .off
            menu.addItem(entry)
        }

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: LT("Настройки MagSafe…"), action: #selector(openMagSafeSettingsAction), keyEquivalent: "")
        prefs.target = self
        menu.addItem(prefs)

        item.submenu = menu
        return item
    }

    @objc private func quickLidAwakeOn() { systemUtilities.lidAwakeEnable() }
    @objc private func quickLidAwakeOff() { systemUtilities.lidAwakeDisable() }
    @objc private func quickLidAwake15m() { systemUtilities.lidAwakeTemporary(seconds: 900) }
    @objc private func quickLidAwake1h() { systemUtilities.lidAwakeTemporary(seconds: 3600) }

    @objc private func quickMagSafeMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = MagSafeLEDMode(rawValue: raw) else { return }
        systemUtilities.magSafeSetMode(mode)
    }

    // MARK: - Control Center UI Actions

    func applySkin(_ skin: BotSkin) {
        UserDefaults.standard.set(skin.rawValue, forKey: BotSkin.key)
        figure.skin = skin
    }

    func applyEyeColor(_ color: BotEyeColor) {
        UserDefaults.standard.set(color.rawValue, forKey: BotEyeColor.key)
        figure.eyeColor = color
    }

    func applyHDRGlow(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: BotHDRMode.key)
        figure.hdrGlow = enabled
    }

    func applyHDRUnreadBadge(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: BotHDRMode.unreadBadgeKey)
        figure.hdrUnreadBadge = enabled
    }

    func applyHDRIntensity(_ value: Double) {
        let clamped = min(2.0, max(0.5, value))
        UserDefaults.standard.set(clamped, forKey: BotHDRMode.intensityKey)
        figure.hdrIntensity = clamped
    }

    func applySizeIndex(_ index: Int) {
        guard Self.sizes.indices.contains(index) else { return }
        undock(restore: true)
        let oldSize = figure.size
        let newSize = Self.sizes[index]
        if let p = panel, oldSize != newSize {
            let oldFace = avatarFrame() ?? CGRect(
                x: p.frame.minX + p.frame.width - 83 - oldSize,
                y: p.frame.minY + 35,
                width: oldSize,
                height: oldSize
            )
            let delta = newSize - oldSize
            var origin = NSPoint(x: p.frame.origin.x + delta / 2, y: p.frame.origin.y - delta / 2)
            if let screen = activeScreen(oldFace) {
                let b = screen.visibleFrame
                let faceMinX = origin.x + p.frame.width - 83 - newSize
                let faceMinY = origin.y + 35
                let clampedX = min(max(faceMinX, b.minX), max(b.minX, b.maxX - newSize))
                let clampedY = min(max(faceMinY, b.minY), max(b.minY, b.maxY - newSize))
                origin.x += clampedX - faceMinX
                origin.y += clampedY - faceMinY
            }
            placing = true
            p.setFrameOrigin(origin)
            placing = false
            UserDefaults.standard.set(NSStringFromPoint(origin), forKey: "figure-origin-v3")
        }
        figure.size = newSize
        UserDefaults.standard.set(figure.size, forKey: "figure-size")
        alignBubble()
    }

    func applyCardChime(_ choice: CardChime) {
        UserDefaults.standard.set(choice.rawValue, forKey: CardChime.key)
        playCardChime(choice)
    }

    func previewChime(_ choice: CardChime) {
        playCardChime(choice, volume: 0.4)
    }

    func toggleStatusItemFromUI() { toggleStatusItem() }
    func toggleGlobalHotKeysFromUI() { toggleGlobalHotKeys() }
    func toggleMusicReactionFromUI() { toggleMusicReaction() }
    func applyDNDFromUI(until: Double) { applyDND(until: until) }
    func toggleQuietCallsFromUI() { toggleQuietCalls() }
    func toggleVisibilityFromUI() { toggleVisibilityFromBar() }
    func clearCardHistoryFromUI() { clearCardHistory() }
    func togglePomodoroStartStopFromUI() { togglePomodoroStartStop() }

    @objc func toggleMicMuteAction() {
        let muted = SystemMicController.toggleMute()
        figure.micMuted = muted
        if !muted {
            figure.onCallIndicator = isCallActive()
        }
        let chime: CardChime = muted ? .pop : .tink
        playCardChime(chime, volume: 0.32)
        updateStatusItemAppearance()
    }

    func openPetChatWindow() {
        if figure.cardFromPeer {
            figure.card = nil
            bubble?.orderOut(nil)
        }
        if petChatWindow == nil {
            petChatWindow = PetChatWindowController(onOpenSettings: { [weak self] in
                self?.openControlCenter(tab: .petLink)
            })
        }
        petChatWindow?.show()
    }

    @objc func openPetChatAction() {
        openPetChatWindow()
    }

    func playEffectFromUI(_ effect: Effect) {
        if !figure.active { revealPet() }
        figure.act(Command(id: UUID(), kind: effect, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
    }
}
