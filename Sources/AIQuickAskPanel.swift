import AppKit
import Combine
import SwiftUI

private final class AIAskFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct AIWindowDragBackground: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

@MainActor
final class AIQuickAskViewModel: ObservableObject {
    @Published var promptText: String = ""
    @Published var deepMode: Bool = false
    @Published var context: AIQuickContext = .plain
    @Published var isBusy: Bool = false
    @Published var statusText: String = ""
    @Published var lastReply: String = ""
    @Published var lastToolSummaries: [String] = []
    @Published var lastRouteLabel: String = ""
    @Published var errorText: String = ""
    @Published var manualRouteOverride: AIRouteBinding? = nil
    @Published var copiedReply: Bool = false

    weak var delegate: CompanionDelegate?
    var onClose: (() -> Void)?
    private var activeTask: Task<Void, Never>?
    private var initiatedByVoice: Bool = false

    var currentRole: AITaskRole {
        if deepMode { return .deep }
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
        activeTask?.cancel()
        self.context = context
        self.promptText = ""
        self.errorText = ""
        self.statusText = ""
        self.isBusy = false
        self.copiedReply = false
        self.initiatedByVoice = autoStartVoice
        if context != .plain {
            self.lastReply = ""
            self.lastToolSummaries = []
        }
        if autoStartVoice {
            startVoiceInput()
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

    func submit(spokenText: String? = nil, fromVoice: Bool = false) {
        let raw = (spokenText ?? promptText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty || context != .plain else { return }
        let userQuery = raw.isEmpty ? defaultQueryForContext() : raw

        AIVoiceInputController.shared.cancel()
        activeTask?.cancel()
        isBusy = true
        errorText = ""
        lastReply = ""
        lastToolSummaries = []
        copiedReply = false
        let route = effectiveRoute
        lastRouteLabel = "\(route.provider.shortName) · \(route.model)"
        statusText = L("Думает \(route.provider.shortName)…", "Thinking with \(route.provider.shortName)…")
        let wasVoice = fromVoice || initiatedByVoice
        initiatedByVoice = false

        var fullPrompt = userQuery
        var attachment: AIFileAttachment? = nil
        var allowTools = true

        switch context {
        case .plain:
            break
        case .clipboard(let text, let sourceLabel):
            fullPrompt = "\(userQuery)\n\n[\(sourceLabel)]:\n\(String(text.prefix(12_000)))"
            allowTools = false
        case .shelfItem(let item):
            attachment = AIBrainAttachments.build(from: item)
            allowTools = true
        }

        delegate?.figure.isWorking = true

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isBusy = false
                self.statusText = ""
                self.delegate?.figure.isWorking = false
            }
            do {
                let res = try await AIBrainClient.shared.ask(
                    prompt: fullPrompt,
                    role: self.currentRole,
                    routeOverride: self.manualRouteOverride,
                    attachment: attachment,
                    enableTools: allowTools,
                    delegate: self.delegate,
                    onStatus: { [weak self] st in
                        Task { @MainActor [weak self] in
                            self?.statusText = st
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                self.lastReply = res.text
                self.lastToolSummaries = res.toolSummaries
                self.lastRouteLabel = "\(res.route.provider.shortName) · \(res.route.model)"
                self.promptText = ""
                AIConfigStore.shared.recordHistory(
                    prompt: userQuery,
                    reply: res.text,
                    route: res.route,
                    toolSummaries: res.toolSummaries
                )
                self.deliverCardAndSpeech(res, wasVoice: wasVoice)
            } catch {
                guard !Task.isCancelled else { return }
                self.errorText = error.localizedDescription
            }
        }
    }

    func copyReply() {
        guard !lastReply.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(lastReply, forType: .string)
        copiedReply = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            self?.copiedReply = false
        }
    }

    func speakReply() {
        guard !lastReply.isEmpty else { return }
        VoiceTTSManager.shared.speak(lastReply, automatic: false, requireAutoSpeak: false)
    }

    func saveReplyToShelf() {
        guard !lastReply.isEmpty else { return }
        PetShelfStore.shared.addText(lastReply)
    }

    func openSettings() {
        onClose?()
        delegate?.openControlCenter(tab: .aiBrain)
    }

    private func defaultQueryForContext() -> String {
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

struct AIHoverPillButton: View {
    let title: String
    var symbol: String? = nil
    var tint: Color = .secondary
    var active: Bool = false
    var dotColor: Color? = nil
    var compact: Bool = true
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4.5) {
                if let dotColor {
                    Circle().fill(dotColor).frame(width: 6, height: 6)
                }
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: compact ? 10 : 11, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: compact ? 11 : 11.5, weight: (active || hovered) ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(active || hovered ? (tint == .secondary ? .primary : tint) : .primary)
            .padding(.horizontal, compact ? 9 : 11)
            .padding(.vertical, compact ? 5 : 6)
            .background(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous).fill(
                    active
                        ? tint.opacity(hovered ? 0.28 : 0.20)
                        : (hovered ? tint.opacity(0.14) : Color.primary.opacity(0.055))
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous).strokeBorder(
                    active
                        ? tint.opacity(hovered ? 0.85 : 0.65)
                        : (hovered ? tint.opacity(0.55) : Color.primary.opacity(0.10)),
                    lineWidth: 1
                )
            )
            .scaleEffect(hovered && !reduceMotion ? DotsHoverTokens.buttonScale : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { inside in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { hovered = inside }
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear {
            if hovered { hovered = false; NSCursor.pop() }
        }
    }
}

struct AIHoverIconButton: View {
    let symbol: String
    var tint: Color = .secondary
    var active: Bool = false
    var size: CGFloat = 24
    var iconSize: CGFloat = 11.5
    var helpText: String = ""
    let action: () -> Void

    var body: some View {
        DotsIconButton(
            symbol: symbol,
            tint: tint == .secondary ? nil : tint,
            active: active,
            size: size,
            iconSize: iconSize,
            styleDark: true,
            helpText: helpText,
            action: action
        )
    }
}

struct AIQuickAskView: View {
    @ObservedObject var vm: AIQuickAskViewModel
    @ObservedObject private var store = AIConfigStore.shared
    @ObservedObject private var voice = AIVoiceInputController.shared
    @FocusState private var inputFocused: Bool
    @State private var modelMenuHovered = false
    @State private var micHovered = false
    @State private var sendHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar

            contextBanner

            inputBar

            if voice.isListening {
                listeningBanner
            }

            if vm.isBusy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(vm.statusText.isEmpty ? LT("Думаю…") : vm.statusText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 4)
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

            if !vm.lastReply.isEmpty {
                replyBox
            }
        }
        .padding(14)
        .frame(width: 430)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.ultraThinMaterial)
                AIWindowDragBackground()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            )
        )
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                inputFocused = true
            }
        }
        .onExitCommand {
            AIVoiceInputController.shared.cancel()
            vm.onClose?()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            let route = vm.effectiveRoute
            Menu {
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
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: route.provider.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(route.provider.accentColor)
                    Text("\(route.provider.shortName) · \(route.model)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                        .fill(modelMenuHovered ? route.provider.accentColor.opacity(0.16) : Color.white.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                        .strokeBorder(modelMenuHovered ? route.provider.accentColor.opacity(0.55) : Color.white.opacity(0.11), lineWidth: 1)
                )
                .scaleEffect(modelMenuHovered && !reduceMotion ? DotsHoverTokens.buttonScale : 1.0)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { inside in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { modelMenuHovered = inside }
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onDisappear { if modelMenuHovered { modelMenuHovered = false; NSCursor.pop() } }

            AIHoverPillButton(
                title: LT("Глубже"),
                symbol: "brain.head.profile",
                tint: .purple,
                active: vm.deepMode
            ) {
                vm.deepMode.toggle()
            }

            Spacer()

            AIHoverIconButton(
                symbol: "gearshape",
                tint: .secondary,
                size: 24,
                iconSize: 12,
                helpText: LT("Настройки нейросетей")
            ) {
                vm.openSettings()
            }

            AIHoverIconButton(
                symbol: "xmark",
                tint: .secondary,
                size: 24,
                iconSize: 11,
                helpText: LT("Закрыть")
            ) {
                AIVoiceInputController.shared.cancel()
                vm.onClose?()
            }
        }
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
        HStack(spacing: 8) {
            TextField(
                LT("Спроси Пикси или дай команду (таймер, напоминание, музыка)…"),
                text: $vm.promptText
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($inputFocused)
            .onSubmit { vm.submit() }
            .disabled(vm.isBusy)

            Button {
                vm.startVoiceInput()
            } label: {
                ZStack {
                    if voice.isListening {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.red.opacity(0.24))
                            .frame(width: 28 + voice.audioLevel * 8, height: 28 + voice.audioLevel * 8)
                            .animation(.easeOut(duration: 0.1), value: voice.audioLevel)
                    }
                    Image(systemName: voice.isListening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(voice.isListening ? .red : (micHovered ? vm.effectiveRoute.provider.accentColor : Color.white.opacity(0.72)))
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                                .fill(
                                    voice.isListening
                                        ? Color.red.opacity(micHovered ? 0.30 : 0.22)
                                        : (micHovered ? vm.effectiveRoute.provider.accentColor.opacity(0.16) : Color.white.opacity(0.07))
                                )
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
                }
                .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help(LT("Голосовой ввод (⌃⌥V)"))
            .onHover { inside in
                withAnimation(reduceMotion ? nil : .easeOut(duration: DotsHoverTokens.duration)) { micHovered = inside }
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onDisappear { if micHovered { micHovered = false; NSCursor.pop() } }

            let sendTint = vm.effectiveRoute.provider.accentColor
            Button {
                vm.submit()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(vm.isBusy ? Color.white.opacity(0.45) : (sendHovered ? .white : sendTint))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                            .fill(
                                vm.isBusy
                                    ? Color.white.opacity(0.07)
                                    : (sendHovered ? sendTint : sendTint.opacity(0.22))
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                            .strokeBorder(
                                vm.isBusy
                                    ? Color.white.opacity(0.10)
                                    : sendTint.opacity(sendHovered ? 0.95 : 0.65),
                                lineWidth: 1
                            )
                    )
                    .scaleEffect(sendHovered && !vm.isBusy && !reduceMotion ? DotsHoverTokens.buttonScale : 1.0)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(vm.isBusy)
            .help(LT("Отправить"))
            .onHover { inside in
                withAnimation(reduceMotion ? nil : .easeOut(duration: DotsHoverTokens.duration)) { sendHovered = inside }
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onDisappear { if sendHovered { sendHovered = false; NSCursor.pop() } }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.22))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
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

    private var replyBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !vm.lastToolSummaries.isEmpty {
                HStack(spacing: 5) {
                    ForEach(vm.lastToolSummaries, id: \.self) { summary in
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 9.5))
                            Text(summary).font(.system(size: 10.5, weight: .medium))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.green.opacity(0.18)))
                        .foregroundStyle(.green)
                    }
                }
            }

            ScrollView {
                Text(vm.lastReply)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)

            HStack(spacing: 8) {
                Text(vm.lastRouteLabel)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                AIHoverPillButton(
                    title: vm.copiedReply ? LT("Скопировано") : LT("Копировать"),
                    symbol: vm.copiedReply ? "checkmark" : "doc.on.doc",
                    tint: vm.copiedReply ? .green : vm.effectiveRoute.provider.accentColor,
                    active: vm.copiedReply
                ) {
                    vm.copyReply()
                }

                AIHoverPillButton(
                    title: LT("Озвучить"),
                    symbol: "speaker.wave.2",
                    tint: .mint
                ) {
                    vm.speakReply()
                }

                AIHoverPillButton(
                    title: LT("В Полку"),
                    symbol: "tray.and.arrow.down",
                    tint: .purple
                ) {
                    vm.saveReplyToShelf()
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06)))
    }

    private func quickActionChip(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        AIHoverPillButton(title: title, symbol: symbol, tint: vm.effectiveRoute.provider.accentColor, action: action)
    }
}

@MainActor
final class AIQuickAskWindowController: NSObject, NSWindowDelegate {
    private var panel: AIAskFloatingPanel?
    private var sizeCancellables = Set<AnyCancellable>()
    private weak var lastDelegate: CompanionDelegate?
    let vm = AIQuickAskViewModel()

    var isVisible: Bool { panel?.isVisible == true }

    func show(delegate: CompanionDelegate, context: AIQuickContext = .plain, autoStartVoice: Bool = false) {
        lastDelegate = delegate
        delegate.figure.card = nil
        vm.delegate = delegate
        vm.onClose = { [weak self] in self?.close() }
        vm.resetFor(context: context, autoStartVoice: autoStartVoice)

        if panel == nil {
            let hosting = NSHostingController(rootView: AIQuickAskView(vm: vm))
            hosting.sizingOptions = [.preferredContentSize]
            let p = AIAskFloatingPanel(
                contentRect: NSRect(x: 0, y: 0, width: 430, height: 120),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isMovableByWindowBackground = true
            p.delegate = self
            p.contentViewController = hosting
            panel = p
            bindAutoResize()
        }

        guard let panel else { return }
        positionPanel(panel, near: delegate.avatarFrame(), preserveOrigin: false)
        // Activate only this floating panel without bringing Control Center or other app windows forward
        NSRunningApplication.current.activate(options: [])
        panel.makeKeyAndOrderFront(nil)
        scheduleRefit(preserveOrigin: false)
    }

    private func bindAutoResize() {
        sizeCancellables.removeAll()
        let schedule: () -> Void = { [weak self] in
            self?.scheduleRefit(preserveOrigin: true)
        }
        vm.$lastReply.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
        vm.$context.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
        vm.$errorText.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
        vm.$isBusy.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
        AIVoiceInputController.shared.$state.receive(on: RunLoop.main).sink { _ in schedule() }.store(in: &sizeCancellables)
    }

    private func scheduleRefit(preserveOrigin: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            self.positionPanel(panel, near: self.lastDelegate?.avatarFrame(), preserveOrigin: preserveOrigin)
        }
    }

    func toggle(delegate: CompanionDelegate, context: AIQuickContext = .plain, autoStartVoice: Bool = false) {
        if let panel, panel.isVisible && !autoStartVoice && context == .plain {
            close()
        } else {
            show(delegate: delegate, context: context, autoStartVoice: autoStartVoice)
        }
    }

    func close() {
        AIVoiceInputController.shared.cancel()
        panel?.orderOut(nil)
    }

    private func positionPanel(_ panel: NSPanel, near avatar: CGRect?, preserveOrigin: Bool) {
        panel.contentView?.layoutSubtreeIfNeeded()
        let fitting = panel.contentView?.fittingSize ?? NSSize(width: 430, height: 140)
        let size = NSSize(width: 430, height: min(560, max(108, ceil(fitting.height))))
        let screen = (preserveOrigin ? panel.screen : nil) ?? avatar.flatMap { rect in
            NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) })
        } ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var origin: NSPoint
        if preserveOrigin {
            // Keep top edge anchored when panel grows/shrinks
            let topY = panel.frame.maxY
            let x = max(visible.minX + 16, min(visible.maxX - size.width - 16, panel.frame.origin.x))
            let y = max(visible.minY + 16, min(visible.maxY - size.height - 16, topY - size.height))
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
        panel.setFrame(NSRect(origin: origin, size: size), display: true, animate: false)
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
