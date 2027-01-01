import AppKit
import SwiftUI

struct AIBrainSection: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var store = AIConfigStore.shared
    @ObservedObject private var hooks = AIAgentHooksManager.shared
    @ObservedObject private var hotKeys = HotKeyStore.shared

    @State private var selectedProvider: AIProviderKind = .deepseek
    @State private var apiKeyDraft: String = ""
    @State private var baseURLDraft: String = ""
    @State private var revealKey: Bool = false
    @State private var testingProvider: Bool = false
    @State private var providerTestStatus: String = ""
    @State private var providerTestIsError: Bool = false
    @State private var copiedCLI: Bool = false

    private var accent: Color {
        model.uiAccentColor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            quickLaunchCard
            providersCard
            routingCard
            voiceAndDropCard
            agentHooksCard
        }
        .onAppear {
            loadDraft(for: selectedProvider)
            hooks.refreshStatus()
        }
        .onChange(of: selectedProvider) { _, newValue in
            loadDraft(for: newValue)
            providerTestStatus = ""
            providerTestIsError = false
        }
    }

    // MARK: - 1. Quick Launch & Status

    private var quickLaunchCard: some View {
        SectionCard(
            title: LT("Мозг Пикси (AI)"),
            subtitle: LT("Встроенные DeepSeek, OpenAI, Gemini, Claude и локальные модели + голос, умный дроп и хуки")
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    let route = store.config.defaultRoute
                    Circle()
                        .fill(store.isProviderReady(route.provider) ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(
                        store.isProviderReady(route.provider)
                            ? L("Готова к работе · \(route.provider.title) (\(route.model))", "Ready · \(route.provider.title) (\(route.model))")
                            : LT("Добавь API-ключ любого провайдера ниже или укажи локальный Ollama")
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    Spacer()
                }

                ChipFlowLayout(spacing: 8, lineSpacing: 8) {
                    PillButton(title: hotKeys.withShortcutLabel(LT("Спроси Пикси"), for: .aiQuickAsk), symbol: "sparkles", active: true, tint: accent, compact: true) {
                        model.delegate.openAIQuickAsk()
                    }
                    PillButton(title: hotKeys.withShortcutLabel(LT("Голосом"), for: .aiVoiceInput), symbol: "mic.fill", tint: .red, compact: true) {
                        model.delegate.startAIVoiceInput()
                    }
                    PillButton(title: hotKeys.withShortcutLabel(LT("Буфер"), for: .aiExplainSelection), symbol: "doc.on.clipboard", tint: .mint, compact: true) {
                        model.delegate.openAIForClipboard()
                    }
                }
            }
        }
    }

    // MARK: - 2. Providers & Keys

    private var providersCard: some View {
        SectionCard(
            title: LT("Провайдеры (API и CLI-подписки)"),
            subtitle: LT("API-ключи хранятся в ~/.config/dots-companion/ai-config.json (0600), а AGY / Claude / Codex CLI работают по твоим подпискам без ключей")
        ) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(AIProviderKind.allCases.filter { !$0.isCLI }) { provider in
                            let ready = store.isProviderReady(provider)
                            AIHoverPillButton(
                                title: provider.shortName,
                                tint: provider.accentColor,
                                active: selectedProvider == provider,
                                dotColor: ready ? Color.green : Color.secondary.opacity(0.35),
                                compact: false
                            ) {
                                selectedProvider = provider
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 6) {
                        ForEach(AIProviderKind.allCases.filter { $0.isCLI }) { provider in
                            let ready = store.isProviderReady(provider)
                            AIHoverPillButton(
                                title: provider.shortName,
                                tint: provider.accentColor,
                                active: selectedProvider == provider,
                                dotColor: ready ? Color.green : Color.secondary.opacity(0.35),
                                compact: false
                            ) {
                                selectedProvider = provider
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }

                if selectedProvider.isCLI {
                    let bin = store.resolveCLIBinary(for: selectedProvider)
                    HStack(spacing: 8) {
                        Image(systemName: selectedProvider.symbol)
                            .foregroundStyle(selectedProvider.accentColor)
                        Text(selectedProvider.title)
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(bin != nil ? LT("CLI найден") : LT("CLI не найден"))
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(bin != nil ? Color.green.opacity(0.16) : Color.secondary.opacity(0.14)))
                            .foregroundStyle(bin != nil ? Color.green : Color.secondary)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text(LT("Путь"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(width: 58, alignment: .leading)
                            TextField(bin ?? (selectedProvider.cliBinaryName ?? ""), text: $baseURLDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }

                        ChipFlowLayout(spacing: 8, lineSpacing: 8) {
                            PillButton(title: LT("Сохранить"), symbol: "checkmark", active: true, tint: accent, compact: true) {
                                saveDraft(for: selectedProvider)
                                store.refreshCLIBinaryCache()
                                providerTestIsError = false
                                providerTestStatus = LT("Сохранено")
                            }

                            PillButton(
                                title: testingProvider ? LT("Проверяю…") : LT("Проверить и обновить модели"),
                                symbol: "arrow.triangle.2.circlepath",
                                tint: selectedProvider.accentColor,
                                compact: true
                            ) {
                                saveDraft(for: selectedProvider)
                                store.refreshCLIBinaryCache()
                                testAndFetchModels(for: selectedProvider)
                            }
                            .disabled(testingProvider)
                        }

                        if !providerTestStatus.isEmpty {
                            Text(providerTestStatus)
                                .font(.system(size: 11))
                                .foregroundStyle(providerTestIsError ? .orange : .green)
                        }
                    }
                } else {
                    let resolved = store.resolveAPIKey(for: selectedProvider)
                    HStack(spacing: 8) {
                        Image(systemName: selectedProvider.symbol)
                            .foregroundStyle(selectedProvider.accentColor)
                        Text(selectedProvider.title)
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text(resolved.source.badgeText)
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(resolved.source.isConfigured ? Color.green.opacity(0.16) : Color.secondary.opacity(0.14)))
                            .foregroundStyle(resolved.source.isConfigured ? Color.green : Color.secondary)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Group {
                                if revealKey {
                                    TextField(LT("API-ключ (оставь пустым для авто-поиска в ~/.config и ENV)"), text: $apiKeyDraft)
                                } else {
                                    SecureField(LT("API-ключ (оставь пустым для авто-поиска в ~/.config и ENV)"), text: $apiKeyDraft)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))

                            DotsIconButton(
                                symbol: revealKey ? "eye.slash" : "eye",
                                tint: accent,
                                size: 26,
                                iconSize: 12
                            ) {
                                revealKey.toggle()
                            }
                        }

                        HStack(spacing: 6) {
                            Text("Base URL")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .frame(width: 58, alignment: .leading)
                            TextField(selectedProvider.defaultBaseURL, text: $baseURLDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))
                        }

                        ChipFlowLayout(spacing: 8, lineSpacing: 8) {
                            PillButton(title: LT("Сохранить"), symbol: "checkmark", active: true, tint: accent, compact: true) {
                                saveDraft(for: selectedProvider)
                                providerTestIsError = false
                                providerTestStatus = LT("Сохранено")
                            }

                            PillButton(
                                title: testingProvider ? LT("Проверяю…") : LT("Проверить и обновить модели"),
                                symbol: "arrow.triangle.2.circlepath",
                                tint: selectedProvider.accentColor,
                                compact: true
                            ) {
                                saveDraft(for: selectedProvider)
                                testAndFetchModels(for: selectedProvider)
                            }
                            .disabled(testingProvider)

                            if !store.settings(for: selectedProvider).apiKey.isEmpty {
                                PillButton(title: LT("Очистить ключ"), symbol: "trash", tint: .red, compact: true) {
                                    apiKeyDraft = ""
                                    saveDraft(for: selectedProvider)
                                }
                            }
                        }

                        if !providerTestStatus.isEmpty {
                            Text(providerTestStatus)
                                .font(.system(size: 11))
                                .foregroundStyle(providerTestIsError ? .orange : .green)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 3. Model Routing by Task

    private var routingCard: some View {
        SectionCard(
            title: LT("Какую модель для чего использовать"),
            subtitle: LT("Задай основную модель и при желании назначь отдельные модели под быстрые команды, файлы, буфер и сложный режим")
        ) {
            VStack(alignment: .leading, spacing: 11) {
                routeEditorRow(
                    title: LT("Модель по умолчанию"),
                    subtitle: LT("Используется везде, где не задан отдельный выбор"),
                    symbol: "star.fill",
                    isOverride: false,
                    binding: Binding(
                        get: { store.config.defaultRoute },
                        set: { newRoute in
                            store.config.defaultRoute = newRoute
                            store.save()
                        }
                    ),
                    onReset: nil
                )

                Divider().opacity(0.35)

                ForEach(AITaskRole.allCases) { role in
                    let override = store.routeOverride(for: role)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Image(systemName: role.symbol)
                                .font(.system(size: 12))
                                .foregroundStyle(accent)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(role.title)
                                    .font(.system(size: 12, weight: .semibold))
                                Text(role.subtitle)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { override != nil },
                                set: { enabled in
                                    if enabled {
                                        let fallback = store.resolvedRoute(for: role)
                                        store.setRouteOverride(fallback, for: role)
                                    } else {
                                        store.setRouteOverride(nil, for: role)
                                    }
                                }
                            ))
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .controlSize(.small)
                        }

                        if let current = override {
                            routePickerControls(
                                binding: Binding(
                                    get: { current },
                                    set: { store.setRouteOverride($0, for: role) }
                                )
                            )
                            .padding(.leading, 26)
                        } else {
                            let auto = store.resolvedRoute(for: role)
                            Text(L("Авто: \(auto.provider.shortName) · \(auto.model)", "Auto: \(auto.provider.shortName) · \(auto.model)"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 26)
                        }
                    }

                    if role != AITaskRole.allCases.last {
                        Divider().opacity(0.22)
                    }
                }
            }
        }
    }

    private func routeEditorRow(
        title: String,
        subtitle: String,
        symbol: String,
        isOverride: Bool,
        binding: Binding<AIRouteBinding>,
        onReset: (() -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(accent)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12.5, weight: .semibold))
                    Text(subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer()
                if isOverride, let onReset {
                    Button(LT("Сброс"), action: onReset)
                        .font(.system(size: 11))
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .dotsPointerHover()
                }
            }
            routePickerControls(binding: binding)
                .padding(.leading, 26)
        }
    }

    private func routePickerControls(binding: Binding<AIRouteBinding>) -> some View {
        let provider = binding.wrappedValue.provider
        let models = store.availableModels(for: provider)

        return HStack(spacing: 8) {
            DotsDropdownPicker(
                options: AIProviderKind.allCases,
                selection: Binding(
                    get: { provider },
                    set: { nextProvider in
                        binding.wrappedValue = AIRouteBinding(provider: nextProvider, model: nextProvider.defaultFastModel)
                    }
                ),
                titleFor: { $0.shortName },
                width: 118,
                tint: accent
            )

            DotsDropdownMenu(title: LT("Пресет"), tint: accent) {
                ForEach(models, id: \.self) { m in
                    Button(m) {
                        binding.wrappedValue = AIRouteBinding(provider: provider, model: m)
                    }
                }
            }

            TextField(LT("ID модели"), text: Binding(
                get: { binding.wrappedValue.model },
                set: { binding.wrappedValue = AIRouteBinding(provider: provider, model: $0) }
            ))
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 11.5, design: .monospaced))
        }
    }

    // MARK: - 4. Voice Input (Push-to-Talk) & Smart Drop

    private var voiceAndDropCard: some View {
        SectionCard(
            title: LT("Голос, Умный дроп и действия"),
            subtitle: LT("Распознавание речи (⌃⌥V), авто-разбор файлов на питомце и доступ к инструментам Шлюза Mac")
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(LT("Распознавание речи (STT)"))
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    DotsDropdownPicker(
                        options: AISTTProvider.allCases,
                        selection: Binding(
                            get: { store.config.sttProvider },
                            set: { store.config.sttProvider = $0; store.save() }
                        ),
                        titleFor: { $0.title },
                        width: 240,
                        tint: accent
                    )
                }

                HStack(spacing: 10) {
                    Text(LT("Язык распознавания"))
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    DotsDropdownPicker(
                        options: ["ru-RU", "en-US", ""],
                        selection: Binding(
                            get: { store.config.sttLocale },
                            set: { store.config.sttLocale = $0; store.save() }
                        ),
                        titleFor: { code in
                            switch code {
                            case "ru-RU": return "Русский (ru-RU)"
                            case "en-US": return "English (en-US)"
                            default: return LT("Системный")
                            }
                        },
                        width: 170,
                        tint: accent
                    )
                }

                HStack(spacing: 8) {
                    permissionBadge(LT("Микрофон"), granted: AIVoiceInputController.micPermissionGranted())
                    permissionBadge("Apple Speech", granted: AIVoiceInputController.speechPermissionGranted())
                    Spacer()
                    PillButton(title: LT("Права macOS…"), symbol: "lock.shield", tint: accent, compact: true) {
                        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                            NSWorkspace.shared.open(u)
                        }
                    }
                }

                Divider().opacity(0.3)

                SwitchRow(
                    title: LT("Озвучивать ответы на голосовые запросы"),
                    subtitle: LT("Если спросила голосом (⌃⌥V), Пикси ответит вслух через настроенный TTS"),
                    isOn: Binding(get: { store.config.autoSpeakVoiceQueries }, set: { store.config.autoSpeakVoiceQueries = $0; store.save() })
                )

                SwitchRow(
                    title: LT("Озвучивать вообще все ответы Пикси"),
                    isOn: Binding(get: { store.config.autoSpeakReplies }, set: { store.config.autoSpeakReplies = $0; store.save() })
                )

                SwitchRow(
                    title: LT("Авто-разбор при дропе файла на питомца"),
                    subtitle: LT("Если выключено — файлы тихо падают в Полку, а разобрать можно кнопкой ✨ или дропом с зажатым ⌥ Option"),
                    isOn: Binding(get: { store.config.smartDropAutoAnalyze }, set: { store.config.smartDropAutoAnalyze = $0; store.save() })
                )

                SwitchRow(
                    title: LT("Подключать инструменты Шлюза Mac (Напоминания, Музыка, Файлы)"),
                    subtitle: LT("Позволяет Пикси самой создавать напоминания, искать файлы и управлять Apple Music"),
                    isOn: Binding(get: { store.config.enableGatewayTools }, set: { store.config.enableGatewayTools = $0; store.save() })
                )

                Divider().opacity(0.3)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: store.config.computerAccessMode.symbol)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(store.config.computerAccessMode.tint)
                            Text(LT("Доступ к компьютеру"))
                                .font(.system(size: 12, weight: .semibold))
                        }
                        Spacer()
                        DotsDropdownPicker(
                            options: AIComputerAccessMode.allCases,
                            selection: Binding(
                                get: { store.config.computerAccessMode },
                                set: { store.config.computerAccessMode = $0; store.save() }
                            ),
                            titleFor: { $0.title },
                            width: 250,
                            tint: store.config.computerAccessMode.isFullAccess ? store.config.computerAccessMode.tint : accent
                        )
                    }

                    Text(store.config.computerAccessMode.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if store.config.computerAccessMode.isFullAccess {
                        HStack(spacing: 8) {
                            Image(systemName: store.config.computerAccessMode == .unrestricted ? "exclamationmark.triangle.fill" : "shield.lefthalf.filled")
                                .font(.system(size: 11.5))
                                .foregroundStyle(store.config.computerAccessMode.tint)
                            Text(store.config.computerAccessMode == .unrestricted
                                 ? LT("Пикси может выполнять любые команды и править файлы без вопросов. Будь внимателен с недоверенными файлами.")
                                 : LT("Опасные команды (rm, sudo, системные пути, ключи) запрашивают подтверждение перед запуском."))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.primary.opacity(0.88))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            PillButton(title: LT("Доступ к диску…"), symbol: "externaldrive.badge.checkmark", tint: store.config.computerAccessMode.tint, compact: true) {
                                if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                                    NSWorkspace.shared.open(u)
                                }
                            }
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 9).fill(store.config.computerAccessMode.tint.opacity(0.11)))
                    }
                }

                Divider().opacity(0.3)

                VStack(alignment: .leading, spacing: 4) {
                    Text(LT("Дополнительный промпт / стиль общения Пикси (необязательно)"))
                        .font(.system(size: 11.5, weight: .medium))
                    TextField(
                        LT("Например: отвечай максимально кратко, на ты, без воды"),
                        text: Binding(
                            get: { store.config.customSystemPrompt },
                            set: { store.config.customSystemPrompt = $0; store.save() }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                }
            }
        }
    }

    // MARK: - 5. Coding Agent Hooks

    private var agentHooksCard: some View {
        SectionCard(
            title: LT("Хуки кодинг-агентов"),
            subtitle: LT("Пикси подпрыгивает, показывает карточку и мигает MagSafe, когда Claude Code, Codex или Antigravity закончили задачу или ждут ответа")
        ) {
            VStack(alignment: .leading, spacing: 10) {
                SwitchRow(
                    title: LT("Принимать уведомления от хуков агентов"),
                    isOn: Binding(get: { store.config.agentHooksEnabled }, set: { store.config.agentHooksEnabled = $0; store.save() })
                )
                SwitchRow(
                    title: LT("Мигать MagSafe LED при завершении / вопросе агента"),
                    isOn: Binding(get: { store.config.agentHooksMagSafe }, set: { store.config.agentHooksMagSafe = $0; store.save() })
                )

                Divider().opacity(0.3)

                // Claude Code row
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Circle().fill(hooks.claudeInstalled ? Color.green : Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                            Text("Claude Code")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        Text("~/.claude/settings.json (Stop + Notification)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if hooks.claudeInstalled {
                        PillButton(title: LT("Удалить"), symbol: "trash", tint: .red, compact: true) {
                            hooks.uninstallClaudeHooks()
                        }
                    } else {
                        PillButton(title: LT("Установить"), symbol: "plus.circle", active: true, tint: accent, compact: true) {
                            hooks.installClaudeHooks()
                        }
                    }
                }

                Divider().opacity(0.22)

                // Codex CLI row
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Circle().fill(hooks.codexInstalled ? Color.green : Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                            Text("Codex CLI")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        Text(hooks.codexHasForeignNotify
                             ? LT("Есть другой notify — установится цепочкой без потери старого")
                             : "~/.codex/config.toml (notify)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(hooks.codexHasForeignNotify ? .mint : .secondary)
                    }
                    Spacer()
                    if hooks.codexInstalled {
                        PillButton(title: LT("Удалить"), symbol: "trash", tint: .red, compact: true) {
                            hooks.uninstallCodexHook()
                        }
                    } else {
                        PillButton(title: LT("Установить"), symbol: "plus.circle", active: true, tint: accent, compact: true) {
                            hooks.installCodexHook()
                        }
                    }
                }

                Divider().opacity(0.22)

                // Universal CLI (Antigravity / Cursor / Scripts)
                VStack(alignment: .leading, spacing: 6) {
                    Text(LT("Antigravity / Cursor / любые скрипты"))
                        .font(.system(size: 12, weight: .semibold))
                    HStack(spacing: 6) {
                        Text(hooks.universalCLISnippet)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .textSelection(.enabled)
                            .padding(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))

                        PillButton(title: copiedCLI ? LT("Готово") : LT("Копировать"), symbol: copiedCLI ? "checkmark" : "doc.on.doc", tint: accent, compact: true) {
                            hooks.ensureHookScriptInstalled()
                            let pb = NSPasteboard.general
                            pb.clearContents()
                            pb.setString(hooks.universalCLISnippet, forType: .string)
                            copiedCLI = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedCLI = false }
                        }
                    }
                }

                HStack(spacing: 8) {
                    PillButton(title: LT("Проверить уведомление"), symbol: "bell.badge", tint: .mint, compact: true) {
                        hooks.sendTestHook()
                    }
                    if !hooks.lastActionMessage.isEmpty {
                        Text(hooks.lastActionMessage)
                            .font(.system(size: 11))
                            .foregroundStyle(hooks.lastActionIsError ? .orange : .green)
                            .lineLimit(2)
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: - Helpers

    private func permissionBadge(_ title: String, granted: Bool) -> some View {
        HStack(spacing: 4) {
            Circle().fill(granted ? Color.green : Color.orange).frame(width: 6, height: 6)
            Text(title).font(.system(size: 10.5, weight: .medium))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill((granted ? Color.green : Color.orange).opacity(0.14)))
    }

    private func loadDraft(for provider: AIProviderKind) {
        let s = store.settings(for: provider)
        apiKeyDraft = s.apiKey
        baseURLDraft = s.baseURL
    }

    private func saveDraft(for provider: AIProviderKind) {
        store.updateSettings(for: provider) { s in
            s.apiKey = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            s.baseURL = baseURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func testAndFetchModels(for provider: AIProviderKind) {
        testingProvider = true
        providerTestStatus = ""
        providerTestIsError = false
        let baseURL = store.effectiveBaseURL(for: provider)
        let apiKey = store.resolveAPIKey(for: provider).key
        Task { @MainActor in
            defer { testingProvider = false }
            do {
                let models = try await AIBrainClient.shared.fetchModels(provider: provider, baseURL: baseURL, apiKey: apiKey)
                store.updateSettings(for: provider) { s in
                    s.fetchedModels = models
                }
                providerTestIsError = false
                providerTestStatus = L("Подключено! Найдено моделей: \(models.count)", "Connected! Models found: \(models.count)")
            } catch {
                providerTestIsError = true
                providerTestStatus = error.localizedDescription
            }
        }
    }
}
