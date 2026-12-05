import AppKit
import SwiftUI
import Combine
import ServiceManagement

enum ControlCenterTab: String, CaseIterable, Identifiable {
    case overview
    case appearance
    case behavior
    case voice
    case pomodoro
    case petLink
    case lidAwake
    case magSafe

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Обзор"
        case .appearance: return "Внешность"
        case .behavior: return "Поведение"
        case .voice: return "Звук и голос"
        case .pomodoro: return "Помодоро"
        case .petLink: return "Питомцы"
        case .lidAwake: return "Lid Awake"
        case .magSafe: return "MagSafe LED"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "sparkles"
        case .appearance: return "paintbrush.pointed"
        case .behavior: return "slider.horizontal.3"
        case .voice: return "waveform"
        case .pomodoro: return "timer"
        case .petLink: return "bubble.left.and.bubble.right"
        case .lidAwake: return "laptopcomputer"
        case .magSafe: return "bolt.circle"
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

    @Published var selectedTab: ControlCenterTab = .overview
    @Published var companionName: String = CompanionBranding.defaultName
    @Published var dotsEnabled: Bool = true
    @Published var chatOpenMode: CompanionChatOpenMode = .app
    @Published var lidAwakeModuleEnabled: Bool = true
    @Published var magSafeModuleEnabled: Bool = true
    @Published var skin: BotSkin = .obsidian
    @Published var eyeColor: BotEyeColor = .ice
    @Published var sizeIndex: Int = 2
    @Published var cardChime: CardChime = .tink
    @Published var edgeDock: Bool = false
    @Published var statusItemEnabled: Bool = true
    @Published var dockIconEnabled: Bool = false
    @Published var hotKeysEnabled: Bool = true
    @Published var musicReaction: Bool = true
    @Published var loginItemEnabled: Bool = false
    @Published var dndUntil: Double = 0
    @Published var quietCalls: Bool = true
    @Published var quietChatGPT: Bool = false
    @Published var cardHistory: [CompanionDelegate.CardSnapshot] = []

    private var cancellables: Set<AnyCancellable> = []

    static let sizeNames = ["Крошечная", "Маленькая", "Обычная", "Крупная", "Огромная"]
    static let basicAnimations: [(String, String, Effect)] = [
        ("Подмигнуть", "eye", .wink),
        ("Помахать", "hand.wave", .wave),
        ("Подпрыгнуть", "arrow.up.circle", .hop),
        ("Пируэт", "arrow.triangle.2.circlepath", .pirouette),
        ("Сальто", "figure.gymnastics", .backflip),
        ("Конфетти", "party.popper", .confetti)
    ]

    init(delegate: CompanionDelegate, utilities: SystemUtilitiesStore) {
        self.delegate = delegate
        self.companion = delegate.figure
        self.pomodoro = delegate.figure.pomodoro
        self.utilities = utilities
        self.pomodoroIntegration = delegate.pomodoroIntegration
        self.healthMonitor = delegate.healthMonitor
        syncFromDelegate()

        companion.objectWillChange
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
    }

    var visibleTabs: [ControlCenterTab] {
        ControlCenterTab.allCases.filter { tab in
            switch tab {
            case .lidAwake: return lidAwakeModuleEnabled
            case .magSafe: return magSafeModuleEnabled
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
        if !visibleTabs.contains(selectedTab) {
            selectedTab = .overview
        }
        skin = BotSkin.selected(in: d)
        eyeColor = BotEyeColor.selected(in: d)
        sizeIndex = CompanionDelegate.sizes.firstIndex(of: companion.size) ?? 2
        cardChime = CardChime.selected(in: d)
        edgeDock = d.bool(forKey: "tuck-at-screen-edge")
        statusItemEnabled = d.object(forKey: statusItemEnabledKey) == nil ? true : d.bool(forKey: statusItemEnabledKey)
        dockIconEnabled = d.bool(forKey: CompanionBranding.dockIconEnabledKey)
        hotKeysEnabled = d.object(forKey: globalHotKeysEnabledKey) == nil ? true : d.bool(forKey: globalHotKeysEnabledKey)
        musicReaction = d.object(forKey: musicReactionEnabledKey) == nil ? true : d.bool(forKey: musicReactionEnabledKey)
        loginItemEnabled = SMAppService.mainApp.status == .enabled
        dndUntil = d.double(forKey: dndUntilKey)
        quietCalls = d.object(forKey: quietCallsKey) == nil ? true : d.bool(forKey: quietCallsKey)
        quietChatGPT = d.bool(forKey: quietCardsKey)
        cardHistory = delegate.cardHistory
    }

    var isDNDNow: Bool { isDNDActive(until: dndUntil) }

    var dndRemaining: Double {
        guard dndUntil > 0 else { return 0 }
        return max(0, dndUntil - Date().timeIntervalSince1970)
    }

    var dndSummary: String {
        if dndUntil < 0 { return "До отмены" }
        let rem = dndUntil - Date().timeIntervalSince1970
        if rem > 0 { return "Ещё \(formatDurationCompact(Int(ceil(rem))))" }
        return "Выключено"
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
    func pickSize(index: Int) { delegate.applySizeIndex(index); syncFromDelegate() }
    func pickCardChime(_ next: CardChime) { delegate.applyCardChime(next); syncFromDelegate() }
    func setEdgeDock(_ enabled: Bool) { guard enabled != edgeDock else { return }; delegate.toggleEdgeDock(); syncFromDelegate() }
    func setStatusItem(_ enabled: Bool) { guard enabled != statusItemEnabled else { return }; delegate.toggleStatusItemFromUI(); syncFromDelegate() }
    func setHotKeys(_ enabled: Bool) { guard enabled != hotKeysEnabled else { return }; delegate.toggleGlobalHotKeysFromUI(); syncFromDelegate() }
    func setMusicReaction(_ enabled: Bool) { guard enabled != musicReaction else { return }; delegate.toggleMusicReactionFromUI(); syncFromDelegate() }
    func setLoginItem(_ enabled: Bool) { guard enabled != loginItemEnabled else { return }; delegate.toggleLoginItem(); syncFromDelegate() }
    func setDND(until: Double) { delegate.applyDNDFromUI(until: until); syncFromDelegate() }
    func setQuietCalls(_ enabled: Bool) { guard enabled != quietCalls else { return }; delegate.toggleQuietCallsFromUI(); syncFromDelegate() }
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
final class ControlCenterWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let model: ControlCenterModel

    init(delegate: CompanionDelegate, utilities: SystemUtilitiesStore) {
        self.model = ControlCenterModel(delegate: delegate, utilities: utilities)
        super.init()
    }

    func show(tab: ControlCenterTab? = nil) {
        if let tab { model.selectedTab = tab }
        model.syncFromDelegate()

        if window == nil {
            let root = ControlCenterRootView(model: model)
            let hosting = NSHostingController(rootView: root)
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "Dots Companion"
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = true
            win.isReleasedWhenClosed = false
            win.minSize = NSSize(width: 720, height: 520)
            win.contentViewController = hosting
            win.center()
            win.delegate = self
            window = win
        }

        model.utilities.startPolling(interval: 5.0)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self] in
            self?.window?.makeFirstResponder(nil)
        }
    }

    func hide() {
        window?.orderOut(nil)
        model.utilities.stopPolling()
    }

    func windowWillClose(_ notification: Notification) {
        model.utilities.stopPolling()
    }

    var isVisible: Bool { window?.isVisible == true }
}

// MARK: - Native Sidebar Material

struct SidebarVisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

// MARK: - Root View

struct ControlCenterRootView: View {
    @ObservedObject var model: ControlCenterModel

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(Color.primary.opacity(0.09))
                .frame(width: 1)
            detailPane
        }
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.controlAccent, model.eyeColor.swiftUIColor)
        .tint(model.eyeColor.swiftUIColor)
        .frame(minWidth: 740, minHeight: 540)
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

    private struct SidebarSection: Identifiable {
        let id: String
        let title: String
        let tabs: [ControlCenterTab]
    }

    private var sidebarSections: [SidebarSection] {
        var sections: [SidebarSection] = [
            SidebarSection(id: "pet", title: "Питомец", tabs: [.overview, .appearance, .behavior]),
            SidebarSection(id: "tools", title: "Инструменты", tabs: [.voice, .pomodoro, .petLink])
        ]
        let macTabs = model.visibleTabs.filter { $0 == .lidAwake || $0 == .magSafe }
        if !macTabs.isEmpty {
            sections.append(SidebarSection(id: "mac", title: "Система Mac", tabs: macTabs))
        }
        return sections
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Compact brand card neatly below macOS traffic lights
            HStack(spacing: 10) {
                BotBodyFace(
                    size: 38,
                    mood: .neutral(blink: 0, lookX: 0.12, lookY: 0, sly: 0.25),
                    skin: model.skin,
                    eyeColor: model.eyeColor,
                    yaw: 12,
                    pitch: -4
                )
                .frame(width: 38, height: 38)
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
                        Text(model.companion.isWorking ? "В работе" : (model.companion.active ? "На экране" : "Скрыт"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            )
            .padding(.top, 40)
            .padding(.horizontal, 12)
            .padding(.bottom, 12)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(sidebarSections) { section in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(section.title.uppercased())
                                .font(.system(size: 9.5, weight: .semibold))
                                .tracking(0.8)
                                .foregroundStyle(.secondary.opacity(0.72))
                                .padding(.horizontal, 18)
                                .padding(.bottom, 2)

                            ForEach(section.tabs) { tab in
                                SidebarRow(
                                    tab: tab,
                                    selected: model.selectedTab == tab,
                                    accent: model.eyeColor.swiftUIColor,
                                    badgeColor: badgeColor(for: tab),
                                    subtitle: badgeSubtitle(for: tab)
                                ) {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        model.selectedTab = tab
                                    }
                                    DispatchQueue.main.async {
                                        NSApp.keyWindow?.makeFirstResponder(nil)
                                    }
                                    model.syncFromDelegate()
                                    if (tab == .lidAwake && model.lidAwakeModuleEnabled) || (tab == .magSafe && model.magSafeModuleEnabled) || (tab == .overview && model.utilities.anyModuleEnabled) {
                                        model.utilities.refreshAll()
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Divider()
                .opacity(0.35)
                .padding(.horizontal, 14)
                .padding(.top, 8)

            VStack(spacing: 8) {
                if model.dotsEnabled {
                    Button {
                        model.openChat()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bubble.left.and.bubble.right.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("Открыть чат с Dots")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8.5)
                        .background(
                            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                                .fill(model.eyeColor.swiftUIColor.gradient)
                        )
                        .foregroundStyle(.black.opacity(0.88))
                        .shadow(color: model.eyeColor.swiftUIColor.opacity(0.24), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }

                Button {
                    model.toggleVisibility()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: model.companion.active ? "eye.slash" : "eye")
                            .font(.system(size: 11.5, weight: .medium))
                        Text(model.companion.active ? "Спрятать \(model.companionName)" : "Показать \(model.companionName)")
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7.5)
                    .background(
                        RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                            .fill(Color.primary.opacity(0.065))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                    )
                    .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 18)
        }
        .frame(width: 228)
        .background(SidebarVisualEffect())
    }

    private var detailTopBar: some View {
        HStack(spacing: 8) {
            Image(systemName: model.selectedTab.symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(model.eyeColor.swiftUIColor)
            Text(model.selectedTab.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.4.9")")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 24)
        .frame(height: 36)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.92))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 1)
        }
    }

    private var detailPane: some View {
        ZStack(alignment: .topTrailing) {
            Color(nsColor: .windowBackgroundColor)

            // Subtle ambient LED glow matching pet's eye color
            RadialGradient(
                colors: [model.eyeColor.swiftUIColor.opacity(0.10), .clear],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 400
            )
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                detailTopBar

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
                        case .pomodoro:
                            PomodoroTabView(model: model)
                        case .petLink:
                            PetLinkTabView(model: model)
                        case .lidAwake:
                            LidAwakeTabView(model: model)
                        case .magSafe:
                            MagSafeTabView(model: model)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 18)
                    .padding(.bottom, 26)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        }
    }

    private func badgeSubtitle(for tab: ControlCenterTab) -> String? {
        switch tab {
        case .overview:
            return model.companion.isWorking ? "В работе" : (model.companion.active ? "На экране" : "Скрыта")
        case .appearance:
            return model.skin.title
        case .behavior:
            return model.companion.nightVisorActive ? "Ночной визор" : nil
        case .voice:
            if model.isDNDNow { return "Тихо" }
            return VoiceTTSPrefs.enabled ? VoiceTTSPrefs.provider.title : "Выкл"
        case .pomodoro:
            return model.pomodoro.isActive ? model.pomodoro.formattedTime : "\(model.pomodoro.config.workMinutes)/\(model.pomodoro.config.breakMinutes) мин"
        case .petLink:
            if !model.petLink.enabled { return "Выкл" }
            if model.petLink.unreadCount > 0 { return "Новых: \(model.petLink.unreadCount)" }
            return model.petLink.isConnected ? "Онлайн (\(model.petLink.peers.count))" : model.petLink.status.label
        case .lidAwake:
            return model.utilities.lidAwake.installed ? model.utilities.lidAwake.shortStatusLabel : nil
        case .magSafe:
            return model.utilities.magSafe.installed ? model.utilities.magSafe.currentMode.shortTitle : nil
        }
    }
}

private struct SidebarRow: View {
    let tab: ControlCenterTab
    let selected: Bool
    let accent: Color
    let badgeColor: Color?
    let subtitle: String?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Capsule()
                    .fill(selected ? accent : Color.clear)
                    .frame(width: 3, height: 18)

                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? accent.opacity(0.20) : (hovered ? Color.primary.opacity(0.08) : Color.primary.opacity(0.045)))
                        .frame(width: 26, height: 26)
                    Image(systemName: tab.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? accent : (hovered ? .primary : .secondary))
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(tab.title)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.88))
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let badgeColor {
                    Circle()
                        .fill(badgeColor)
                        .frame(width: 6, height: 6)
                        .shadow(color: badgeColor.opacity(0.55), radius: 3)
                }
            }
            .padding(.leading, 5)
            .padding(.trailing, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? accent.opacity(0.11) : (hovered ? Color.primary.opacity(0.05) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? accent.opacity(0.26) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovered = $0 }
        .padding(.horizontal, 10)
    }
}

// MARK: - Shared Design System Components

struct PageHeader: View {
    let title: String
    let subtitle: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 21, weight: .bold))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let trailing { trailing }
        }
        .padding(.bottom, 2)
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

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: compact ? 11 : 12, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: active ? .semibold : .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, compact ? 10 : 12)
            .padding(.vertical, compact ? 6 : 7)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? tint.opacity(0.22) : Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(active ? tint.opacity(0.75) : Color.primary.opacity(0.08), lineWidth: 1)
            )
            .foregroundStyle(active ? tint : .primary)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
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
                title: "Обзор",
                subtitle: "Все статусы, анимации и последние карточки в одном месте",
                trailing: AnyView(
                    HStack(spacing: 8) {
                        PillButton(
                            title: model.companion.micMuted ? "Микрофон выкл" : "Микрофон",
                            symbol: model.companion.micMuted ? "mic.slash.fill" : "mic.fill",
                            active: model.companion.micMuted,
                            tint: .red,
                            compact: true
                        ) {
                            model.toggleMicMute()
                        }
                        if model.companion.isWorking {
                            PillButton(title: "Сбросить «В работе»", symbol: "stop.circle", active: true, tint: .orange, compact: true) {
                                model.stopWorking()
                            }
                        }
                        PillButton(title: "Обновить", symbol: "arrow.clockwise", compact: true) {
                            model.utilities.refreshAll()
                            model.syncFromDelegate()
                        }
                    }
                )
            )

            HStack(spacing: 8) {
                InfoChip(
                    symbol: model.healthMonitor.networkOnline ? "wifi" : "wifi.slash",
                    text: model.healthMonitor.networkOnline ? "Сеть: ОК" : "Нет сети",
                    tint: model.healthMonitor.networkOnline ? .green : .red
                )
                InfoChip(
                    symbol: model.healthMonitor.vpnActive ? "lock.shield.fill" : "shield",
                    text: model.healthMonitor.vpnActive ? "VPN: активен" : "VPN: выкл",
                    tint: model.healthMonitor.vpnActive ? .green : .secondary
                )
                InfoChip(
                    symbol: model.companion.micMuted ? "mic.slash.fill" : "mic",
                    text: model.companion.micMuted ? "Микрофон: MUTE" : "Микрофон: вкл",
                    tint: model.companion.micMuted ? .red : .secondary
                )
                Spacer()
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                StatusTile(
                    icon: "sparkles",
                    title: model.companionName,
                    value: model.companion.isWorking ? "В работе" : (model.companion.active ? "На экране" : "Скрыт"),
                    tint: model.companion.isWorking ? .orange : (model.companion.active ? .green : .secondary)
                ) { model.selectedTab = .appearance }

                StatusTile(
                    icon: "timer",
                    title: "Помодоро",
                    value: model.pomodoro.isActive ? "\(model.pomodoro.phase.shortLabel) • \(model.pomodoro.formattedTime)" : "\(model.pomodoro.config.workMinutes)/\(model.pomodoro.config.breakMinutes) мин",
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
                        title: "Питомцы",
                        value: model.petLink.isConnected ? "Онлайн (\(model.petLink.peers.count))" : model.petLink.status.label,
                        tint: model.petLink.status.color
                    ) { model.selectedTab = .petLink }
                }
            }

            SectionCard(title: "Анимации и фирменные трюки", subtitle: "Нажми, чтобы \(model.companionName) исполнил реакцию прямо на экране") {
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
                title: "История карточек (\(model.cardHistory.count))",
                trailing: model.cardHistory.isEmpty ? nil : AnyView(
                    Button("Очистить") { model.clearHistory() }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                )
            ) {
                if model.cardHistory.isEmpty {
                    Text("Карточек пока не было")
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
                            }
                            .buttonStyle(.plain)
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

// MARK: - 2. Appearance & Behavior Tab

private struct AppearanceTabView: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var customStore = CustomPetStore.shared
    @State private var previewMoodIndex = 0
    @State private var studioOpen = false
    @State private var editingPet: CustomPetSpec? = nil
    @State private var promptCopied = false
    @State private var importFeedback: String? = nil

    private var previewMood: VisorMood {
        switch previewMoodIndex % 3 {
        case 1: return .wink(1)
        case 2: return .happy(1)
        default: return .neutral(blink: 0, lookX: 0.15, lookY: -0.05, sly: 0.35)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "Внешность",
                subtitle: "Живой 3D-превью скина, LED-глаза, размер и отображение"
            )

            // Live 3D Hero Preview Card
            HStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [model.eyeColor.swiftUIColor.opacity(0.28), .clear],
                                center: .center,
                                startRadius: 8,
                                endRadius: 62
                            )
                        )
                        .frame(width: 118, height: 118)
                    BotBodyFace(
                        size: 108,
                        mood: previewMood,
                        skin: model.skin,
                        eyeColor: model.eyeColor,
                        yaw: 16,
                        pitch: -5
                    )
                    .id(customStore.activePet?.signature ?? model.skin.rawValue)
                    .frame(width: 108, height: 108)
                }
                .contentShape(Circle())
                .onTapGesture { previewMoodIndex += 1 }
                .help("Нажми, чтобы сменить эмоцию")

                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.skin.title)
                            .font(.system(size: 15, weight: .semibold))
                        Text("Глаза: \(model.eyeColor.title) • Размер: \(ControlCenterModel.sizeNames[model.sizeIndex]) (\(Int(CompanionDelegate.sizes[model.sizeIndex])) pt)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 7) {
                        ForEach(BotEyeColor.allCases, id: \.rawValue) { color in
                            Button {
                                model.pickEyeColor(color)
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(color.swiftUIColor)
                                        .frame(width: 10, height: 10)
                                        .shadow(color: color.swiftUIColor.opacity(0.8), radius: 3)
                                    Text(color.title)
                                        .font(.system(size: 11.5, weight: model.eyeColor == color ? .semibold : .medium))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6.5)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(model.eyeColor == color ? color.swiftUIColor.opacity(0.22) : Color.primary.opacity(0.055))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(model.eyeColor == color ? color.swiftUIColor.opacity(0.85) : Color.primary.opacity(0.08), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }
                Spacer()
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(model.eyeColor.swiftUIColor.opacity(0.24), lineWidth: 1)
            )

            SectionCard(title: "Скин корпуса и размер") {
                VStack(spacing: 12) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(BotSkin.allCases, id: \.rawValue) { skin in
                            Button {
                                model.pickSkin(skin)
                            } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(skinPreviewGradient(skin))
                                        .frame(width: 22, height: 22)
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                                    Text(skin.title)
                                        .font(.system(size: 12.5, weight: model.skin == skin ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if model.skin == skin {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(model.eyeColor.swiftUIColor)
                                    }
                                }
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(model.skin == skin ? model.eyeColor.swiftUIColor.opacity(0.14) : Color.primary.opacity(0.04))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(model.skin == skin ? model.eyeColor.swiftUIColor.opacity(0.6) : Color.primary.opacity(0.06), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }

                    HStack(spacing: 6) {
                        ForEach(0..<CompanionDelegate.sizes.count, id: \.self) { idx in
                            Button {
                                model.pickSize(index: idx)
                            } label: {
                                VStack(spacing: 2) {
                                    Text(ControlCenterModel.sizeNames[idx])
                                        .font(.system(size: 11.5, weight: model.sizeIndex == idx ? .semibold : .medium))
                                    Text("\(Int(CompanionDelegate.sizes[idx])) pt")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 6.5)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(model.sizeIndex == idx ? model.eyeColor.swiftUIColor.opacity(0.18) : Color.primary.opacity(0.045))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(model.sizeIndex == idx ? model.eyeColor.swiftUIColor.opacity(0.65) : Color.clear, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }
                }
            }

            SectionCard(
                title: "Конструктор и свои питомцы",
                subtitle: "Создай своего питомца вручную или вставь JSON из ChatGPT / Claude / Gemini по подписке"
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        PillButton(title: "Конструктор", symbol: "wand.and.stars", active: true, tint: model.eyeColor.swiftUIColor, compact: true) {
                            editingPet = customStore.activePet ?? CustomPetSpec.presets[0]
                            studioOpen = true
                        }
                        PillButton(title: promptCopied ? "Промпт скопирован!" : "Промпт для ИИ", symbol: "sparkles", compact: true) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(CustomPetStore.aiPromptTemplate, forType: .string)
                            promptCopied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { promptCopied = false }
                        }
                        PillButton(title: "Вставить из буфера", symbol: "doc.on.clipboard", compact: true) {
                            let raw = NSPasteboard.general.string(forType: .string) ?? ""
                            switch customStore.importFromJSONString(raw, activate: true) {
                            case .success(let spec):
                                importFeedback = "Применён питомец «\(spec.name)»"
                            case .failure:
                                importFeedback = "В буфере не найден валидный pet.json"
                            }
                        }
                        Spacer()
                        if customStore.activePetId != nil {
                            Button("Сбросить на базовый") {
                                customStore.select(id: nil)
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        }
                    }

                    if let msg = importFeedback {
                        Text(msg)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    if !customStore.pets.isEmpty {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                            ForEach(customStore.pets) { pet in
                                let isActive = customStore.activePetId == pet.id
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(Color(hexString: pet.body.color))
                                        .overlay(Circle().strokeBorder(Color(hexString: pet.body.trimColor), lineWidth: 2))
                                        .frame(width: 22, height: 22)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(pet.name)
                                            .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                                            .lineLimit(1)
                                        Text("\(pet.ears.style.title) • \(pet.body.shape.title)")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 4)
                                    Button {
                                        editingPet = pet
                                        studioOpen = true
                                    } label: {
                                        Image(systemName: "slider.horizontal.3")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    Button {
                                        customStore.delete(id: pet.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isActive ? Color(hexString: pet.visor.eyeColor).opacity(0.16) : Color.primary.opacity(0.045))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(isActive ? Color(hexString: pet.visor.eyeColor).opacity(0.7) : Color.primary.opacity(0.08), lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    customStore.select(id: pet.id)
                                }
                            }
                        }
                    } else {
                        Text("Пока нет сохранённых питомцев — нажми «Конструктор» или импортируй JSON из ИИ.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .sheet(isPresented: $studioOpen) {
                PetStudioSheetView(initial: editingPet) {
                    studioOpen = false
                }
            }

            SectionCard(title: "Имя и отображение") {
                VStack(spacing: 9) {
                    HStack(spacing: 8) {
                        Text("Имя компаньона")
                        Spacer()
                        TextField("Dots", text: Binding(
                            get: { model.companionName },
                            set: { model.setCompanionName($0) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                        if model.companionName != CompanionBranding.defaultName {
                            PillButton(title: "Сброс", compact: true) {
                                model.setCompanionName(CompanionBranding.defaultName)
                            }
                        }
                    }
                    Divider().opacity(0.5)
                    SwitchRow(title: "Показывать иконку в Dock", isOn: Binding(get: { model.dockIconEnabled }, set: { model.setDockIcon($0) }))
                    SwitchRow(title: "Иконка в строке меню", isOn: Binding(get: { model.statusItemEnabled }, set: { model.setStatusItem($0) }))
                }
                .font(.system(size: 12.5))
            }
        }
    }

    private func skinPreviewGradient(_ skin: BotSkin) -> LinearGradient {
        switch skin {
        case .obsidian:
            return LinearGradient(colors: [Color(white: 0.30), Color(white: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .ceramic:
            return LinearGradient(colors: [Color(white: 0.95), Color(white: 0.72)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .copper:
            return LinearGradient(colors: [Color(red: 0.80, green: 0.45, blue: 0.28), Color(red: 0.34, green: 0.18, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .smoked:
            return LinearGradient(colors: [Color(red: 0.50, green: 0.58, blue: 0.72).opacity(0.85), Color(white: 0.18)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

// MARK: - 3. Pomodoro Tab

private struct PomodoroTabView: View {
    @ObservedObject var model: ControlCenterModel

    var body: some View {
        let p = model.pomodoro
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "Помодоро",
                subtitle: "Фокус-сессии, мини-визор у фигурки и раздельные звуки"
            )

            SectionCard(title: p.isActive ? "\(p.phase.label) • Период \(max(1, p.currentPeriod)) из \(p.config.periods)" : "Готов к старту") {
                HStack(spacing: 22) {
                    ZStack {
                        Circle()
                            .stroke(Color.primary.opacity(0.09), lineWidth: 8)
                        Circle()
                            .trim(from: 0, to: p.isActive ? p.progress : 0)
                            .stroke(p.phase.accentColor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .shadow(color: p.phase.accentColor.opacity(0.55), radius: 6)
                        VStack(spacing: 1) {
                            Text(p.isActive ? p.formattedTime : String(format: "%02d:00", p.config.workMinutes))
                                .font(.system(size: 22, weight: .bold, design: .monospaced))
                            Text(p.isActive ? (p.paused ? "Пауза" : p.phase.shortLabel) : "Фокус")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 112, height: 112)

                    VStack(alignment: .leading, spacing: 11) {
                        HStack(spacing: 8) {
                            PillButton(
                                title: p.isActive ? "Стоп" : "Старт",
                                symbol: p.isActive ? "stop.fill" : "play.fill",
                                active: true,
                                tint: p.isActive ? .red : model.eyeColor.swiftUIColor
                            ) {
                                model.togglePomodoro()
                            }

                            if p.isActive {
                                PillButton(title: p.paused ? "Продолжить" : "Пауза", symbol: p.paused ? "play" : "pause") {
                                    p.togglePause()
                                }
                                PillButton(title: "Дальше", symbol: "forward.end") {
                                    p.skipPhase()
                                }
                            }
                        }

                        SwitchRow(title: "Показывать мини-визор у фигурки", isOn: Binding(
                            get: { p.config.showTimer },
                            set: { next in p.updateConfig { $0.showTimer = next } }
                        ))
                    }
                    Spacer()
                }
            }

            SectionCard(title: "Длительности и периоды") {
                VStack(alignment: .leading, spacing: 10) {
                    presetRow(title: "Работа", values: PomodoroConfig.workPresets, suffix: " мин", current: p.config.workMinutes) { v in
                        p.updateConfig { $0.workMinutes = v }
                    }
                    presetRow(title: "Перерыв", values: PomodoroConfig.breakPresets, suffix: " мин", current: p.config.breakMinutes) { v in
                        p.updateConfig { $0.breakMinutes = v }
                    }
                    presetRow(title: "Периодов до отдыха", values: PomodoroConfig.periodPresets, suffix: "", current: p.config.periods) { v in
                        p.updateConfig { $0.periods = v }
                    }
                    presetRow(title: "Большой перерыв", values: PomodoroConfig.longBreakPresets, suffix: " мин", current: p.config.longBreakMinutes) { v in
                        p.updateConfig { $0.longBreakMinutes = v }
                    }
                }
            }

            SectionCard(
                title: "Автоматизация фокуса",
                subtitle: model.magSafeModuleEnabled ? "Связка Помодоро с «Не беспокоить» и MagSafe LED" : "Связка Помодоро с режимом «Не беспокоить»"
            ) {
                VStack(spacing: 10) {
                    SwitchRow(title: "Авто-DND во время фокуса (снимается на перерыве)", isOn: Binding(
                        get: { model.pomodoroIntegration.autoDND },
                        set: { model.pomodoroIntegration.autoDND = $0 }
                    ))
                    if model.magSafeModuleEnabled {
                        SwitchRow(title: "Подсвечивать MagSafe LED по фазе Помодоро", isOn: Binding(
                            get: { model.pomodoroIntegration.syncMagSafeLED },
                            set: { model.pomodoroIntegration.syncMagSafeLED = $0 }
                        ))
                        if model.pomodoroIntegration.syncMagSafeLED {
                            HStack {
                                Text("LED во время фокуса").font(.system(size: 12.5))
                                Spacer()
                                Picker("", selection: Binding(
                                    get: { model.pomodoroIntegration.workLEDMode },
                                    set: { model.pomodoroIntegration.workLEDMode = $0 }
                                )) {
                                    ForEach(MagSafeLEDMode.allCases) { m in Text(m.title).tag(m.rawValue) }
                                }
                                .labelsHidden()
                                .fixedSize()
                            }
                            HStack {
                                Text("LED во время перерыва").font(.system(size: 12.5))
                                Spacer()
                                Picker("", selection: Binding(
                                    get: { model.pomodoroIntegration.breakLEDMode },
                                    set: { model.pomodoroIntegration.breakLEDMode = $0 }
                                )) {
                                    ForEach(MagSafeLEDMode.allCases) { m in Text(m.title).tag(m.rawValue) }
                                }
                                .labelsHidden()
                                .fixedSize()
                            }
                        }
                    }
                }
            }

            SectionCard(title: "Звуки переходов") {
                VStack(spacing: 10) {
                    HStack {
                        Text("Звук начала работы").font(.system(size: 12.5))
                        Spacer()
                        Picker("", selection: Binding(
                            get: { p.config.workSound },
                            set: { next in p.updateConfig { $0.workSound = next }; model.previewSound(next) }
                        )) {
                            ForEach(CardChime.allCases, id: \.rawValue) { c in Text(c.title).tag(c) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    HStack {
                        Text("Звук перерыва").font(.system(size: 12.5))
                        Spacer()
                        Picker("", selection: Binding(
                            get: { p.config.breakSound },
                            set: { next in p.updateConfig { $0.breakSound = next }; model.previewSound(next) }
                        )) {
                            ForEach(CardChime.allCases, id: \.rawValue) { c in Text(c.title).tag(c) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
        }
    }

    private func presetRow(title: String, values: [Int], suffix: String, current: Int, onPick: @escaping (Int) -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 12.5))
            Spacer()
            HStack(spacing: 6) {
                ForEach(values, id: \.self) { v in
                    PillButton(title: "\(v)\(suffix)", active: current == v, tint: model.eyeColor.swiftUIColor, compact: true) {
                        onPick(v)
                    }
                }
            }
        }
    }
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
            let tag = p.paused ? "пауза" : p.phase.shortLabel
            title = "Помодоро: \(tag) \(p.formattedTime)"
        } else {
            title = "Помодоро"
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Помодоро")

        let toggle = NSMenuItem(title: p.isActive ? "Стоп" : "Старт (\(p.config.workMinutes) мин)", action: #selector(togglePomodoroStartStop), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        if p.isActive {
            let pause = NSMenuItem(title: p.paused ? "Продолжить" : "Пауза", action: #selector(togglePomodoroPause), keyEquivalent: "")
            pause.target = self
            menu.addItem(pause)

            let skip = NSMenuItem(title: "Следующий этап", action: #selector(skipPomodoroPhase), keyEquivalent: "")
            skip.target = self
            menu.addItem(skip)
        }

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: "Настроить Помодоро…", action: #selector(openPomodoroSettingsAction), keyEquivalent: "")
        prefs.target = self
        menu.addItem(prefs)

        item.submenu = menu
        return item
    }

    func quickLidAwakeMenuItem() -> NSMenuItem {
        let lid = systemUtilities.lidAwake
        let item = NSMenuItem(title: "Lid Awake: \(lid.shortStatusLabel)", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Lid Awake")

        let onItem = NSMenuItem(title: "Включить постоянно", action: #selector(quickLidAwakeOn), keyEquivalent: "")
        onItem.target = self
        onItem.state = (lid.isEnabled && !lid.isTemporary) ? .on : .off
        menu.addItem(onItem)

        let offItem = NSMenuItem(title: "Выключить", action: #selector(quickLidAwakeOff), keyEquivalent: "")
        offItem.target = self
        offItem.state = !lid.isEnabled ? .on : .off
        menu.addItem(offItem)

        menu.addItem(.separator())
        let m15 = NSMenuItem(title: "На 15 минут", action: #selector(quickLidAwake15m), keyEquivalent: "")
        m15.target = self
        menu.addItem(m15)

        let h1 = NSMenuItem(title: "На 1 час", action: #selector(quickLidAwake1h), keyEquivalent: "")
        h1.target = self
        menu.addItem(h1)

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: "Настройки Lid Awake…", action: #selector(openLidAwakeSettingsAction), keyEquivalent: "")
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
        let prefs = NSMenuItem(title: "Настройки MagSafe…", action: #selector(openMagSafeSettingsAction), keyEquivalent: "")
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

    func applySizeIndex(_ index: Int) {
        guard Self.sizes.indices.contains(index) else { return }
        undock(restore: true)
        figure.size = Self.sizes[index]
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
        let chime: CardChime = muted ? .pop : .tink
        playCardChime(chime, volume: 0.32)
        updateStatusItemAppearance()
    }

    func openPetChatWindow() {
        if petChatWindow == nil {
            petChatWindow = PetChatWindowController(onOpenSettings: { [weak self] in
                self?.openControlCenter(tab: .petLink)
            })
        }
        petChatWindow?.show()
    }

    func showQuickReplyPopup(recipientName: String) {
        if quickReplyPopup == nil {
            quickReplyPopup = PetQuickReplyPopupController()
        }
        let anchor = panel?.frame ?? NSRect(x: 400, y: 200, width: 140, height: 140)
        quickReplyPopup?.show(near: anchor, recipientName: recipientName) { [weak self] in
            self?.openPetChatWindow()
        }
    }

    @objc func openPetChatAction() {
        openPetChatWindow()
    }

    func playEffectFromUI(_ effect: Effect) {
        if !figure.active { revealPet() }
        figure.act(Command(id: UUID(), kind: effect, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
    }
}
