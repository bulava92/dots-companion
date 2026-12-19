import AppKit
import Combine
import SwiftUI

struct AIQuickChatMessage: Identifiable {
    var id: UUID = UUID()
    let isUser: Bool
    var text: String
    var routeLabel: String = ""
    var toolSummaries: [String] = []
    var orchestratorPlan: String = ""
    var orchestratorSteps: [AIOrchestratorStep] = []
    var showOrchestratorTrace: Bool = false
    var contextTag: String? = nil
    var imageThumbnails: [Data] = []
    var isStreaming: Bool = false
}

@MainActor
final class AIQuickAskViewModel: ObservableObject {
    @Published var promptText: String = ""
    @Published var deepMode: Bool = false
    @Published var orchestratorMode: Bool = false
    @Published var showMCPTab: Bool = false
    @Published var activeThreadID: UUID = UUID()
    @Published var messages: [AIQuickChatMessage] = []
    @Published var attachedImages: [AIQuickAttachedImage] = []
    @Published var activeOrchestratorSteps: [AIOrchestratorStep] = []
    @Published var context: AIQuickContext = .plain
    @Published var isBusy: Bool = false
    @Published var statusText: String = ""
    @Published var errorText: String = ""
    @Published var manualRouteOverride: AIRouteBinding? = nil
    @Published var copiedMessageID: UUID? = nil
    @Published var savedMessageID: UUID? = nil

    weak var delegate: CompanionDelegate?
    var onClose: (() -> Void)?
    var onCaptureScreenshotBegin: (() -> Void)?
    var onCaptureScreenshotEnd: (() -> Void)?
    private var activeTask: Task<Void, Never>?
    private var activeRequestID = UUID()
    private var initiatedByVoice: Bool = false

    var currentRole: AITaskRole {
        if orchestratorMode || deepMode { return .deep }
        if !attachedImages.isEmpty { return .vision }
        switch context {
        case .plain: return .quickAsk
        case .clipboard: return .clipboard
        case .shelfItem: return .vision
        }
    }

    var effectiveRoute: AIRouteBinding {
        manualRouteOverride ?? AIConfigStore.shared.resolvedRoute(for: currentRole)
    }

    func resetFor(context: AIQuickContext, autoStartVoice: Bool = false) {
        if context != .plain {
            self.context = context
        }
        self.errorText = ""
        self.initiatedByVoice = autoStartVoice
        if autoStartVoice {
            startVoiceInput()
        }
    }

    func startNewChat() {
        AIVoiceInputController.shared.cancel()
        activeTask?.cancel()
        activeRequestID = UUID()
        activeThreadID = UUID()
        isBusy = false
        statusText = ""
        errorText = ""
        promptText = ""
        context = .plain
        attachedImages = []
        messages = []
        activeOrchestratorSteps = []
        copiedMessageID = nil
        savedMessageID = nil
    }

    func loadThread(_ thread: AIStoredChatThread) {
        AIVoiceInputController.shared.cancel()
        activeTask?.cancel()
        activeRequestID = UUID()
        activeThreadID = thread.id
        isBusy = false
        statusText = ""
        errorText = ""
        promptText = ""
        context = .plain
        attachedImages = []
        messages = AIChatHistoryStore.shared.restoreMessages(from: thread)
        activeOrchestratorSteps = []
        copiedMessageID = nil
        savedMessageID = nil
        showMCPTab = false
    }

    func clearSavedHistory() {
        AIChatHistoryStore.shared.clearAll()
    }

    @discardableResult
    func pasteImageIfPresent() -> Bool {
        guard attachedImages.count < 4, let img = AIQuickImageHelper.fromPasteboard() else { return false }
        attachedImages.append(img)
        return true
    }

    func removeAttachedImage(_ id: UUID) {
        attachedImages.removeAll { $0.id == id }
    }

    func captureAreaScreenshot() {
        guard attachedImages.count < 4 else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.onCaptureScreenshotBegin?()
            try? await Task.sleep(nanoseconds: 140_000_000)
            let captured = await AIQuickImageHelper.captureAreaScreenshot()
            self.onCaptureScreenshotEnd?()
            if let captured, self.attachedImages.count < 4 {
                self.attachedImages.append(captured)
            }
        }
    }

    func startVoiceInput() {
        let voice = AIVoiceInputController.shared
        if voice.isListening {
            voice.stopAndFinish()
            return
        }
        errorText = ""
        initiatedByVoice = true
        voice.startListening(autoSubmit: true) { [weak self] spoken in
            guard let self else { return }
            self.promptText = spoken
            self.submit(spokenText: spoken, fromVoice: true)
        }
    }

    func triggerPreset(_ instruction: String) {
        promptText = instruction
        submit(spokenText: instruction, fromVoice: false)
    }

    func toggleTrace(for messageID: UUID) {
        guard let idx = messages.firstIndex(where: { $0.id == messageID }) else { return }
        messages[idx].showOrchestratorTrace.toggle()
    }

    func submit(spokenText: String? = nil, fromVoice: Bool = false) {
        let raw = (spokenText ?? promptText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty || context != .plain || !attachedImages.isEmpty else { return }
        let userQuery = raw.isEmpty ? defaultQueryForContext() : raw

        AIVoiceInputController.shared.cancel()
        activeTask?.cancel()
        let reqID = UUID()
        activeRequestID = reqID

        let historySnapshot = messages.filter { !$0.isStreaming }.map { AIChatTurn(role: $0.isUser ? "user" : "assistant", text: $0.text) }
        var fullPrompt = userQuery
        var attachment: AIFileAttachment? = nil
        let pendingImages = attachedImages
        let extraAttachments = pendingImages.map { $0.toFileAttachment() }
        var msgThumbs = pendingImages.map { $0.previewData }
        var allowTools = true
        var ctxTag: String? = nil

        switch context {
        case .plain:
            break
        case .clipboard(let text, let sourceLabel):
            fullPrompt = "\(userQuery)\n\n[\(sourceLabel)]:\n\(String(text.prefix(12_000)))"
            allowTools = false
            ctxTag = sourceLabel
        case .shelfItem(let item):
            attachment = AIBrainAttachments.build(from: item)
            allowTools = true
            ctxTag = item.title
            if item.kind == .image, let img = PetShelfStore.shared.image(for: item),
               let thumb = AIBrainAttachments.resizedJPEGData(from: img, maxDimension: 260, quality: 0.72) {
                msgThumbs.insert(thumb, at: 0)
            }
        }

        let userMsg = AIQuickChatMessage(isUser: true, text: userQuery, contextTag: ctxTag, imageThumbnails: msgThumbs)
        let userMsgID = userMsg.id
        messages.append(userMsg)
        let roleForRequest = currentRole
        let route = effectiveRoute
        promptText = ""
        attachedImages = []

        isBusy = true
        errorText = ""
        activeOrchestratorSteps = []
        statusText = L("Думает \(route.provider.shortName)…", "Thinking with \(route.provider.shortName)…")
        let wasVoice = fromVoice || initiatedByVoice
        initiatedByVoice = false

        let canStream = !orchestratorMode && !route.provider.isCLI
        let streamMsgID: UUID?
        if canStream {
            let placeholder = AIQuickChatMessage(
                isUser: false,
                text: "",
                routeLabel: "\(route.provider.shortName) · \(route.model)",
                isStreaming: true
            )
            streamMsgID = placeholder.id
            messages.append(placeholder)
        } else {
            streamMsgID = nil
        }

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.activeRequestID == reqID {
                    self.isBusy = false
                    self.statusText = ""
                    self.activeOrchestratorSteps = []
                }
            }
            do {
                let res: AIBrainResponse
                var planSummary = ""
                var orchSteps: [AIOrchestratorStep] = []
                let routeLabel: String

                if self.orchestratorMode {
                    let orch = try await AIOrchestrator.shared.run(
                        prompt: fullPrompt,
                        routeOverride: self.manualRouteOverride,
                        attachment: attachment ?? extraAttachments.first,
                        history: historySnapshot,
                        enableTools: allowTools,
                        delegate: self.delegate,
                        onStatus: { [weak self] st in
                            Task { @MainActor [weak self] in
                                guard let self, self.activeRequestID == reqID else { return }
                                self.statusText = st
                            }
                        },
                        onStepsUpdate: { [weak self] updated in
                            Task { @MainActor [weak self] in
                                guard let self, self.activeRequestID == reqID else { return }
                                self.activeOrchestratorSteps = updated
                            }
                        }
                    )
                    res = orch.response
                    planSummary = orch.planSummary
                    orchSteps = orch.steps
                    let workerCount = orch.steps.count
                    routeLabel = workerCount > 0
                        ? "\(orch.orchestratorRoute.provider.shortName) · \(orch.orchestratorRoute.model) + \(workerCount)"
                        : "\(res.route.provider.shortName) · \(res.route.model)"
                } else {
                    let deltaHandler: (@MainActor (String) -> Void)?
                    let resetHandler: (@MainActor () -> Void)?
                    if let sid = streamMsgID {
                        deltaHandler = { [weak self] delta in
                            guard let self, self.activeRequestID == reqID,
                                  let idx = self.messages.firstIndex(where: { $0.id == sid }) else { return }
                            self.messages[idx].text += delta
                        }
                        resetHandler = { [weak self] in
                            guard let self, self.activeRequestID == reqID,
                                  let idx = self.messages.firstIndex(where: { $0.id == sid }) else { return }
                            self.messages[idx].text = ""
                        }
                    } else {
                        deltaHandler = nil
                        resetHandler = nil
                    }
                    res = try await AIBrainClient.shared.ask(
                        prompt: fullPrompt,
                        role: roleForRequest,
                        routeOverride: self.manualRouteOverride,
                        attachment: attachment,
                        attachments: extraAttachments,
                        history: historySnapshot,
                        enableTools: allowTools,
                        delegate: self.delegate,
                        onStatus: { [weak self] st in
                            Task { @MainActor [weak self] in
                                guard let self, self.activeRequestID == reqID else { return }
                                self.statusText = st
                            }
                        },
                        onTextDelta: deltaHandler,
                        onResetStream: resetHandler
                    )
                    routeLabel = "\(res.route.provider.shortName) · \(res.route.model)"
                }
                guard !Task.isCancelled, self.activeRequestID == reqID else { return }
                if let sid = streamMsgID, let idx = self.messages.firstIndex(where: { $0.id == sid }) {
                    self.messages[idx].text = res.text
                    self.messages[idx].routeLabel = routeLabel
                    self.messages[idx].toolSummaries = res.toolSummaries
                    self.messages[idx].isStreaming = false
                } else {
                    self.messages.append(AIQuickChatMessage(
                        isUser: false,
                        text: res.text,
                        routeLabel: routeLabel,
                        toolSummaries: res.toolSummaries,
                        orchestratorPlan: planSummary,
                        orchestratorSteps: orchSteps
                    ))
                }
                if self.context != .plain {
                    self.context = .plain
                }
                AIChatHistoryStore.shared.saveThread(id: self.activeThreadID, messages: self.messages)
                AIConfigStore.shared.recordHistory(
                    prompt: userQuery,
                    reply: res.text,
                    route: res.route,
                    toolSummaries: res.toolSummaries
                )
                self.deliverCardAndSpeech(res, wasVoice: wasVoice)
            } catch {
                guard !Task.isCancelled, self.activeRequestID == reqID else { return }
                if let sid = streamMsgID {
                    self.messages.removeAll { $0.id == sid }
                }
                self.messages.removeAll { $0.id == userMsgID }
                if self.promptText.isEmpty {
                    self.promptText = userQuery
                }
                if self.attachedImages.isEmpty && !pendingImages.isEmpty {
                    self.attachedImages = pendingImages
                }
                self.errorText = error.localizedDescription
            }
        }
    }

    func copyMessage(_ msg: AIQuickChatMessage) {
        guard !msg.text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(msg.text, forType: .string)
        copiedMessageID = msg.id
        let id = msg.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            if self?.copiedMessageID == id { self?.copiedMessageID = nil }
        }
    }

    func speakMessage(_ msg: AIQuickChatMessage) {
        guard !msg.text.isEmpty else { return }
        VoiceTTSManager.shared.speak(msg.text, automatic: false, requireAutoSpeak: false)
    }

    func saveMessageToShelf(_ msg: AIQuickChatMessage) {
        guard !msg.text.isEmpty else { return }
        PetShelfStore.shared.addText(msg.text)
        savedMessageID = msg.id
        let id = msg.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            if self?.savedMessageID == id { self?.savedMessageID = nil }
        }
    }

    func openSettings() {
        delegate?.openControlCenter(tab: .aiBrain)
    }

    private func defaultQueryForContext() -> String {
        if !attachedImages.isEmpty {
            return LT("Опиши, что на изображении, и помоги с главным.")
        }
        switch context {
        case .plain: return ""
        case .clipboard: return LT("Кратко объясни суть этого текста.")
        case .shelfItem: return LT("Коротко разбери содержимое этого файла и выдели главное.")
        }
    }

    private func deliverCardAndSpeech(_ res: AIBrainResponse, wasVoice: Bool) {
        let cfg = AIConfigStore.shared.config
        let panelVisible = delegate?.aiQuickAskController?.isVisible == true
        if panelVisible {
            // Modal already shows the full reply — just give a subtle mascot reaction, no overlapping card
            let effect: Effect = res.toolSummaries.isEmpty ? .nod : .wink
            delegate?.figure.act(Command(
                id: UUID(),
                kind: effect,
                text: nil,
                expiresAt: Date().timeIntervalSince1970 + 8
            ))
        } else {
            let cardText = res.text.count > 260 ? String(res.text.prefix(255)) + "…" : res.text
            delegate?.figure.act(Command(
                id: UUID(),
                kind: .card,
                text: cardText,
                expiresAt: Date().timeIntervalSince1970 + 35,
                style: res.toolSummaries.isEmpty ? .note : .result
            ))
        }
        if (cfg.autoSpeakReplies || (wasVoice && cfg.autoSpeakVoiceQueries)) && VoiceTTSPrefs.enabled {
            VoiceTTSManager.shared.speak(res.text, automatic: false, requireAutoSpeak: false)
        }
    }
}

private struct AIQuickAskHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

private struct AIChatFeedHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

struct AIQuickAskView: View {
    @ObservedObject var vm: AIQuickAskViewModel
    var onHeightChange: ((CGFloat) -> Void)? = nil
    var onTogglePin: ((Bool) -> Void)? = nil
    @ObservedObject private var store = AIConfigStore.shared
    @ObservedObject private var voice = AIVoiceInputController.shared
    @ObservedObject private var mcp = AIMCPManager.shared
    @FocusState private var inputFocused: Bool
    @State private var micHovered = false
    @State private var sendHovered = false
    @State private var chatContentHeight: CGFloat = 0
    @State private var hoveredMessageID: UUID? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        cardContent
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    inputFocused = true
                }
            }
            .onChange(of: vm.showMCPTab) { _, showingMCP in
                if !showingMCP {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                        inputFocused = true
                    }
                }
            }
            .onExitCommand {
                if vm.showMCPTab {
                    vm.showMCPTab = false
                    return
                }
                AIVoiceInputController.shared.cancel()
                vm.onClose?()
            }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar

            if vm.showMCPTab {
                AIMCPTabView(
                    delegate: vm.delegate,
                    isCLIProvider: vm.effectiveRoute.provider.isCLI,
                    onBackToChat: { vm.showMCPTab = false }
                )
            } else {
                if vm.orchestratorMode {
                    orchestratorBanner
                }

                if !vm.messages.isEmpty || vm.isBusy {
                    chatFeed
                }

                contextBanner

                if !vm.attachedImages.isEmpty {
                    AIQuickImageAttachmentsBar(
                        images: vm.attachedImages,
                        accent: vm.effectiveRoute.provider.accentColor,
                        onRemove: { vm.removeAttachedImage($0) }
                    )
                }

                if voice.isListening {
                    listeningBanner
                }

                if !vm.errorText.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                        Text(vm.errorText)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        if vm.errorText.contains("API") || vm.errorText.contains("ключ") || vm.errorText.contains("key") {
                            AIHoverPillButton(title: LT("Настроить"), tint: .orange, active: true) {
                                vm.openSettings()
                            }
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.14)))
                }

                inputBar
            }
        }
        .padding(14)
        .frame(width: 624, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: AIQuickAskHeightKey.self, value: geo.size.height)
            }
        )
        .onPreferenceChange(AIQuickAskHeightKey.self) { height in
            onHeightChange?(height)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            let route = vm.effectiveRoute
            AIHeaderMenuPill(
                title: "\(route.provider.shortName) · \(route.model)",
                symbol: route.provider.symbol,
                tint: route.provider.accentColor,
                symbolTint: route.provider.accentColor,
                minWidth: 108,
                maxWidth: 230
            ) {
                Button(LT("Авто по задаче")) { vm.manualRouteOverride = nil }
                Divider()
                ForEach(AIProviderKind.allCases) { provider in
                    if store.isProviderReady(provider) || provider == route.provider {
                        Menu(provider.title) {
                            ForEach(store.availableModels(for: provider), id: \.self) { model in
                                Button(model) {
                                    vm.manualRouteOverride = AIRouteBinding(provider: provider, model: model)
                                }
                            }
                        }
                    }
                }
                Divider()
                Button(LT("Настройки нейросетей…")) { vm.openSettings() }
            }

            let modeTitle = vm.orchestratorMode ? LT("Оркестратор") : (vm.deepMode ? LT("Глубже") : LT("Быстрый"))
            let modeSymbol = vm.orchestratorMode ? "point.3.connected.trianglepath.dotted" : (vm.deepMode ? "brain.head.profile" : "bolt.fill")
            let modeTint: Color = vm.orchestratorMode ? .cyan : (vm.deepMode ? .purple : .secondary)
            AIHeaderMenuPill(
                title: modeTitle,
                symbol: modeSymbol,
                tint: modeTint,
                active: vm.deepMode || vm.orchestratorMode
            ) {
                Button {
                    vm.deepMode = false
                    vm.orchestratorMode = false
                } label: {
                    Label(LT("Быстрый"), systemImage: (!vm.deepMode && !vm.orchestratorMode) ? "checkmark" : "bolt.fill")
                }
                Button {
                    vm.deepMode = true
                    vm.orchestratorMode = false
                } label: {
                    Label(LT("Глубже"), systemImage: (vm.deepMode && !vm.orchestratorMode) ? "checkmark" : "brain.head.profile")
                }
                Button {
                    vm.orchestratorMode = true
                    vm.deepMode = false
                } label: {
                    Label(LT("Оркестратор"), systemImage: vm.orchestratorMode ? "checkmark" : "point.3.connected.trianglepath.dotted")
                }
            }
            .layoutPriority(1)

            AIHoverPillButton(
                title: mcp.enabledServerCount > 0 ? "MCP · \(mcp.enabledServerCount)" : "MCP",
                symbol: "puzzlepiece.extension",
                tint: .mint,
                active: vm.showMCPTab,
                dotColor: mcp.activeStdioCount > 0 ? .green : (mcp.enabledServerCount > 0 ? .mint : nil)
            ) {
                vm.showMCPTab.toggle()
            }
            .layoutPriority(1)

            let accessMode = store.config.computerAccessMode
            AIHeaderMenuPill(
                title: accessMode.shortBadge,
                symbol: accessMode.symbol,
                tint: accessMode.tint,
                symbolTint: accessMode.tint,
                active: accessMode.isFullAccess
            ) {
                ForEach(AIComputerAccessMode.allCases) { m in
                    Button {
                        store.config.computerAccessMode = m
                        store.save()
                    } label: {
                        Label(m.title, systemImage: accessMode == m ? "checkmark" : m.symbol)
                    }
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 2)

            HStack(spacing: 5) {
                AIQuickHistoryMenuButton(
                    activeThreadID: vm.activeThreadID,
                    accent: route.provider.accentColor,
                    onSelectThread: { vm.loadThread($0) },
                    onNewChat: { vm.startNewChat() },
                    onClearAll: { vm.clearSavedHistory() }
                )

                if !vm.messages.isEmpty || vm.isBusy {
                    AIHoverIconButton(
                        symbol: "square.and.pencil",
                        tint: .secondary,
                        size: 26,
                        iconSize: 11.5,
                        helpText: LT("Новый чат")
                    ) {
                        vm.startNewChat()
                    }
                }

                WindowPinButton(
                    storageKey: AIQuickAskWindowController.pinKey,
                    accent: route.provider.accentColor,
                    styleDark: true,
                    size: 26
                ) { pinned in
                    onTogglePin?(pinned)
                }

                AIHoverIconButton(
                    symbol: "xmark",
                    tint: .secondary,
                    size: 26,
                    iconSize: 11,
                    helpText: LT("Закрыть")
                ) {
                    AIVoiceInputController.shared.cancel()
                    vm.onClose?()
                }
            }
            .fixedSize()
            .layoutPriority(2)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var contextBanner: some View {
        switch vm.context {
        case .plain:
            EmptyView()
        case .clipboard(let text, let sourceLabel):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 11))
                        .foregroundStyle(.mint)
                    Text(sourceLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.mint)
                    Spacer()
                    AIHoverIconButton(symbol: "xmark", tint: .secondary, size: 20, iconSize: 9.5) {
                        vm.context = .plain
                    }
                }
                Text(String(text.replacingOccurrences(of: "\n", with: " ").prefix(140)))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    quickActionChip(LT("Объяснить"), "questionmark.circle") {
                        vm.triggerPreset(LT("Объясни этот текст простыми словами и по делу."))
                    }
                    quickActionChip(LT("Перевести"), "globe") {
                        vm.triggerPreset(LT("Переведи этот текст на русский естественно (если он уже на русском — на английский)."))
                    }
                    quickActionChip(LT("Ответить"), "arrowshape.turn.up.left") {
                        vm.triggerPreset(LT("Предложи короткий, вежливый и естественный ответ на это сообщение."))
                    }
                    quickActionChip(LT("Кратко"), "text.alignleft") {
                        vm.triggerPreset(LT("Сделай краткую выжимку в 2–4 пункта."))
                    }
                }
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(0.06)))

        case .shelfItem(let item):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    if item.kind == .image, let img = PetShelfStore.shared.image(for: item) {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    } else {
                        Image(systemName: "doc.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.blue)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.blue.opacity(0.15)))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(LT("Умный разбор файла"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    AIHoverIconButton(symbol: "xmark", tint: .secondary, size: 20, iconSize: 9.5) {
                        vm.context = .plain
                    }
                }

                HStack(spacing: 6) {
                    quickActionChip(LT("Суть"), "sparkles") {
                        vm.triggerPreset(LT("Кратко разбери содержимое и выдели главное."))
                    }
                    quickActionChip(LT("Перевод"), "globe") {
                        vm.triggerPreset(LT("Извлеки текст и переведи на русский."))
                    }
                    quickActionChip(LT("Ошибка"), "wrench.and.screwdriver") {
                        vm.triggerPreset(LT("Разбери проблему или ошибку на этом скрине/в файле и скажи, как починить."))
                    }
                    quickActionChip(LT("В Напоминания"), "checklist") {
                        vm.triggerPreset(LT("Выдели задачи из этого файла и создай напоминания через mac_reminders_create (если шлюз доступен)."))
                    }
                }
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(0.06)))
        }
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(
                vm.messages.isEmpty
                    ? LT("Спроси Пикси или дай команду (таймер, напоминание)…")
                    : LT("Напиши продолжение…"),
                text: $vm.promptText,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .lineLimit(1...4)
            .focused($inputFocused)
            .onSubmit {
                vm.submit()
                DispatchQueue.main.async { inputFocused = true }
            }
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .padding(.trailing, 4)

            AIHoverIconButton(
                symbol: "camera.viewfinder",
                tint: vm.effectiveRoute.provider.accentColor,
                size: 28,
                iconSize: 12,
                helpText: LT("Скриншот области (или ⌘V для вставки картинки)")
            ) {
                vm.captureAreaScreenshot()
            }

            Button {
                vm.startVoiceInput()
            } label: {
                Image(systemName: voice.isListening ? "stop.fill" : "mic.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(voice.isListening ? .red : (micHovered ? vm.effectiveRoute.provider.accentColor : Color.white.opacity(0.72)))
                    .frame(width: 28, height: 28)
                    .background(
                        ZStack {
                            if voice.isListening {
                                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius + 1, style: .continuous)
                                    .fill(Color.red.opacity(0.24))
                                    .frame(width: 28 + voice.audioLevel * 8, height: 28 + voice.audioLevel * 8)
                                    .animation(.easeOut(duration: 0.1), value: voice.audioLevel)
                            }
                            RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                                .fill(
                                    voice.isListening
                                        ? Color.red.opacity(micHovered ? 0.30 : 0.22)
                                        : (micHovered ? vm.effectiveRoute.provider.accentColor.opacity(0.16) : Color.white.opacity(0.07))
                                )
                        }
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                            .strokeBorder(
                                voice.isListening
                                    ? Color.red.opacity(micHovered ? 0.85 : 0.60)
                                    : (micHovered ? vm.effectiveRoute.provider.accentColor.opacity(0.60) : Color.white.opacity(0.11)),
                                lineWidth: 1
                            )
                    )
                    .scaleEffect(micHovered && !reduceMotion ? DotsHoverTokens.buttonScale : 1.0)
                    .animation(reduceMotion ? nil : .easeOut(duration: DotsHoverTokens.duration), value: micHovered)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help(HotKeyStore.shared.withShortcutLabel(LT("Голосовой ввод"), for: .aiVoiceInput))
            .onHover { inside in
                if inside && DotsScrollCoordinator.scrolling { return }
                micHovered = inside
                DotsScrollCoordinator.setPointer(inside)
            }
            .onDisappear { if micHovered { micHovered = false; DotsScrollCoordinator.setPointer(false) } }

            let sendTint = vm.effectiveRoute.provider.accentColor
            let canSend = !vm.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.context != .plain || !vm.attachedImages.isEmpty
            Button {
                vm.submit()
                DispatchQueue.main.async { inputFocused = true }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(!canSend ? Color.white.opacity(0.42) : (sendHovered ? .white : sendTint))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                            .fill(
                                !canSend
                                    ? Color.white.opacity(0.07)
                                    : (sendHovered ? sendTint : sendTint.opacity(0.22))
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                            .strokeBorder(
                                !canSend
                                    ? Color.white.opacity(0.10)
                                    : sendTint.opacity(sendHovered ? 0.95 : 0.65),
                                lineWidth: 1
                            )
                    )
                    .scaleEffect(sendHovered && canSend && !reduceMotion ? DotsHoverTokens.buttonScale : 1.0)
                    .animation(reduceMotion ? nil : .easeOut(duration: DotsHoverTokens.duration), value: sendHovered)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(!canSend)
            .help(LT("Отправить"))
            .onHover { inside in
                if inside && DotsScrollCoordinator.scrolling { return }
                sendHovered = inside
                DotsScrollCoordinator.setPointer(inside)
            }
            .onDisappear { if sendHovered { sendHovered = false; DotsScrollCoordinator.setPointer(false) } }
        }
        .padding(.leading, 11)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.22))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                )
        )
    }

    private var listeningBanner: some View {
        HStack(spacing: 8) {
            Circle().fill(.red).frame(width: 7, height: 7)
            Text(voice.transcript.isEmpty ? LT("Слушаю… говори, и я отправлю после паузы") : voice.transcript)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer()
            AIHoverPillButton(title: LT("Отправить"), tint: .red, active: true) {
                voice.stopAndFinish()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.red.opacity(0.12)))
    }

    private var chatFeed: some View {
        let maxFeedHeight: CGFloat = 360
        let feedHeight = chatContentHeight > 0 ? min(maxFeedHeight, ceil(chatContentHeight)) : 52

        return ScrollViewReader { proxy in
            ScrollView {
                chatMessagesColumn
                    .padding(.trailing, chatContentHeight > maxFeedHeight ? 4 : 0)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: AIChatFeedHeightKey.self, value: geo.size.height)
                        }
                    )
            }
            .scrollIndicators(chatContentHeight > maxFeedHeight ? .automatic : .hidden)
            .frame(height: feedHeight)
            .onPreferenceChange(AIChatFeedHeightKey.self) { height in
                if height > 0 && abs(height - chatContentHeight) >= 2 {
                    chatContentHeight = height
                    if vm.isBusy {
                        proxy.scrollTo("ai-chat-bottom", anchor: .bottom)
                    }
                }
            }
            .onChange(of: vm.messages.count) { _, newCount in
                if newCount == 0 && !vm.isBusy {
                    chatContentHeight = 0
                    return
                }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    proxy.scrollTo("ai-chat-bottom", anchor: .bottom)
                }
            }
            .onChange(of: vm.isBusy) { _, _ in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    proxy.scrollTo("ai-chat-bottom", anchor: .bottom)
                }
            }
            .onAppear {
                proxy.scrollTo("ai-chat-bottom", anchor: .bottom)
            }
        }
    }

    private var chatMessagesColumn: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(vm.messages) { msg in
                if msg.isUser {
                    userBubble(msg)
                } else if !msg.isStreaming || !msg.text.isEmpty {
                    assistantBubble(msg)
                }
            }
            if vm.isBusy && !(vm.messages.last?.isStreaming == true && !(vm.messages.last?.text.isEmpty ?? true)) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(vm.statusText.isEmpty ? LT("Думаю…") : vm.statusText)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                    }
                    if !vm.activeOrchestratorSteps.isEmpty {
                        orchestratorProgressList(vm.activeOrchestratorSteps)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
            }
            Color.clear.frame(height: 1).id("ai-chat-bottom")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func userBubble(_ msg: AIQuickChatMessage) -> some View {
        let tint = vm.effectiveRoute.provider.accentColor
        return HStack(spacing: 0) {
            Spacer(minLength: 68)
            VStack(alignment: .trailing, spacing: 4) {
                if let tag = msg.contextTag, !tag.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "paperclip").font(.system(size: 9.5))
                        Text(tag).font(.system(size: 10, weight: .medium)).lineLimit(1)
                    }
                    .foregroundStyle(tint)
                }
                if !msg.imageThumbnails.isEmpty {
                    AIQuickMessageImagesRow(imageDatas: msg.imageThumbnails)
                }
                Text(msg.text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(0.17))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(tint.opacity(0.32), lineWidth: 1)
                    )
            )
        }
    }

    private func assistantBubble(_ msg: AIQuickChatMessage) -> some View {
        let isCopied = vm.copiedMessageID == msg.id
        let isSaved = vm.savedMessageID == msg.id
        let isHovered = hoveredMessageID == msg.id
        let showActions = isHovered || isCopied || isSaved
        return VStack(alignment: .leading, spacing: 6) {
            if !msg.toolSummaries.isEmpty {
                let grouped = Self.groupedToolSummaries(msg.toolSummaries)
                ChipFlowLayout(spacing: 5, lineSpacing: 5) {
                    ForEach(grouped, id: \.key) { item in
                        let isWarn = Self.isWarningToolSummary(item.text)
                        let chipTint: Color = isWarn ? .orange : Color(red: 0.28, green: 0.84, blue: 0.56)
                        HStack(spacing: 4) {
                            Image(systemName: isWarn ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(item.count > 1 ? "\(item.text) ×\(item.count)" : item.text)
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .frame(maxWidth: 268, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: true)
                        .background(
                            Capsule(style: .continuous)
                                .fill(chipTint.opacity(0.14))
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(chipTint.opacity(0.28), lineWidth: 0.8)
                                )
                        )
                        .foregroundStyle(chipTint)
                    }
                }
            }

            if !msg.orchestratorSteps.isEmpty {
                orchestratorTraceDisclosure(for: msg)
            }

            AIMarkdownText(raw: msg.text)

            HStack(spacing: 6) {
                Text(msg.routeLabel)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if msg.isStreaming {
                    ProgressView().controlSize(.mini).scaleEffect(0.65)
                }
                Spacer(minLength: 6)
                if !msg.isStreaming {
                HStack(spacing: 4) {
                    AIHoverIconButton(
                        symbol: isCopied ? "checkmark" : "doc.on.doc",
                        tint: isCopied ? .green : vm.effectiveRoute.provider.accentColor,
                        active: isCopied,
                        size: 20,
                        iconSize: 9.5,
                        helpText: isCopied ? LT("Скопировано") : LT("Копировать")
                    ) {
                        vm.copyMessage(msg)
                    }

                    AIHoverIconButton(
                        symbol: "speaker.wave.2",
                        tint: .mint,
                        size: 20,
                        iconSize: 9.5,
                        helpText: LT("Озвучить")
                    ) {
                        vm.speakMessage(msg)
                    }

                    AIHoverIconButton(
                        symbol: isSaved ? "checkmark" : "tray.and.arrow.down",
                        tint: isSaved ? .green : .purple,
                        active: isSaved,
                        size: 20,
                        iconSize: 9.5,
                        helpText: isSaved ? LT("Готово") : LT("В Полку")
                    ) {
                        vm.saveMessageToShelf(msg)
                    }
                }
                .opacity(showActions ? 1 : 0.42)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: showActions)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
        )
        .onHover { inside in
            if inside && DotsScrollCoordinator.scrolling { return }
            hoveredMessageID = inside ? msg.id : (hoveredMessageID == msg.id ? nil : hoveredMessageID)
        }
    }

    private var orchestratorBanner: some View {
        let catalog = AIWorkerCatalog.build(from: store)
        return HStack(spacing: 6) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.cyan)
            Text(L(
                "Оркестратор: \(vm.effectiveRoute.provider.shortName) → \(catalog.shortSummary)",
                "Orchestrator: \(vm.effectiveRoute.provider.shortName) → \(catalog.shortSummary)"
            ))
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 4)
            Button(LT("Модели")) {
                vm.openSettings()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.cyan)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .dotsInteractiveHover(tint: .cyan, cornerRadius: 6, scale: DotsHoverTokens.buttonScale)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.cyan.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.cyan.opacity(0.24), lineWidth: 0.8)
                )
        )
    }

    private func orchestratorProgressList(_ steps: [AIOrchestratorStep]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(steps) { step in
                HStack(spacing: 6) {
                    switch step.status {
                    case .queued, .running:
                        ProgressView().controlSize(.mini).scaleEffect(0.75)
                    case .done:
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.green)
                    case .failed:
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.orange)
                    }
                    Text(step.role)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(step.routeShortLabel)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    private func orchestratorTraceDisclosure(for msg: AIQuickChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                    vm.toggleTrace(for: msg.id)
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: msg.showOrchestratorTrace ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.cyan)
                    Text(L(
                        "Ход работы (\(msg.orchestratorSteps.count) ворк.)",
                        "Worker trace (\(msg.orchestratorSteps.count))"
                    ))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.cyan)
                    Spacer()
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.cyan.opacity(0.09)))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .dotsInteractiveHover(tint: .cyan, cornerRadius: 7)

            if msg.showOrchestratorTrace {
                VStack(alignment: .leading, spacing: 6) {
                    if !msg.orchestratorPlan.isEmpty {
                        Text(msg.orchestratorPlan)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(msg.orchestratorSteps) { step in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(step.role)
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text("· \(step.routeShortLabel)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if let ms = step.durationMs {
                                    Text(String(format: "%.1fs", Double(ms) / 1000.0))
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            if case .failed(let err) = step.status {
                                Text(err)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.orange)
                                    .lineLimit(2)
                            } else if !step.output.isEmpty {
                                Text(step.output)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                            }
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black.opacity(0.18)))
                    }
                }
            }
        }
    }

    private struct GroupedToolSummary {
        let key: String
        let text: String
        let count: Int
    }

    private static func groupedToolSummaries(_ summaries: [String]) -> [GroupedToolSummary] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for raw in summaries {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if counts[trimmed] == nil { order.append(trimmed) }
            counts[trimmed, default: 0] += 1
        }
        return order.enumerated().map { idx, text in
            GroupedToolSummary(key: "\(idx)|\(text)", text: text, count: counts[text] ?? 1)
        }
    }

    private static func isWarningToolSummary(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("error")
            || lower.contains("denied")
            || lower.contains("disabled")
            || lower.contains("ошибк")
            || lower.contains("отклон")
            || lower.contains("отключ")
    }

    private func quickActionChip(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        AIHoverPillButton(title: title, symbol: symbol, tint: vm.effectiveRoute.provider.accentColor, action: action)
    }
}
