import AppKit
import SwiftUI

private enum AIMCPTabScreen: Equatable {
    case list
    case editor(serverID: String?)
    case importJSON
}

struct AIMCPTabView: View {
    weak var delegate: CompanionDelegate?
    let isCLIProvider: Bool
    let onBackToChat: () -> Void

    @ObservedObject private var mcp = AIMCPManager.shared
    @ObservedObject private var aiStore = AIConfigStore.shared
    @ObservedObject private var gatewayStore = MacGatewayStore.shared

    @State private var screen: AIMCPTabScreen = .list
    @State private var expandedServerID: String? = nil
    @State private var toolSearchByServer: [String: String] = [:]

    // Editor form fields
    @State private var editID: String? = nil
    @State private var editName: String = ""
    @State private var editTransport: AIMCPTransport = .http
    @State private var editURL: String = ""
    @State private var editBearerToken: String = ""
    @State private var editHeadersText: String = ""
    @State private var editCommand: String = ""
    @State private var editArgsText: String = ""
    @State private var editEnvText: String = ""
    @State private var editWorkDir: String = ""
    @State private var editToolMode: AIMCPToolMode = .auto
    @State private var editEnabled: Bool = true
    @State private var formError: String = ""

    // Import JSON fields
    @State private var importText: String = ""
    @State private var importError: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch screen {
            case .list:
                listHeader
                listBody
            case .editor:
                editorView
            case .importJSON:
                importJSONView
            }
        }
    }

    // MARK: - List View

    private var listHeader: some View {
        HStack(spacing: 6) {
            AIHoverPillButton(title: LT("К чату"), symbol: "chevron.left", tint: .secondary) {
                onBackToChat()
            }

            Text(LT("MCP-серверы"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer(minLength: 4)

            if mcp.activeStdioCount > 0 {
                AIHoverPillButton(
                    title: L("Стоп (\(mcp.activeStdioCount))", "Stop (\(mcp.activeStdioCount))"),
                    symbol: "stop.fill",
                    tint: .orange,
                    active: true
                ) {
                    mcp.stopAllStdioSessions()
                }
            }

            AIHoverPillButton(title: LT("Импорт JSON"), symbol: "curlybraces", tint: .cyan) {
                importText = ""
                importError = ""
                screen = .importJSON
            }

            AIHoverPillButton(title: LT("Добавить"), symbol: "plus", tint: .mint, active: true) {
                openEditor(for: nil)
            }
        }
    }

    private var listBody: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 8) {
                dotsGatewayCard

                if mcp.servers.isEmpty {
                    emptyServersHint
                } else {
                    ForEach(mcp.servers) { server in
                        serverCard(server)
                    }
                }

                if isCLIProvider {
                    cliNoticeBanner
                }
            }
            .padding(.trailing, 2)
        }
        .frame(maxHeight: 440)
    }

    private var dotsGatewayCard: some View {
        let running = gatewayStore.snapshot.runningCount > 0
            || FileManager.default.fileExists(atPath: CompanionRuntime.gatewayDir.appendingPathComponent("mcp-rich-token").path)
            || FileManager.default.fileExists(atPath: CompanionRuntime.gatewayDir.appendingPathComponent("mcp-token").path)

        return HStack(spacing: 8) {
            Image(systemName: "macbook")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.mint)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.mint.opacity(0.14)))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("DotsGateway (Mac)")
                        .font(.system(size: 12, weight: .semibold))
                    Circle()
                        .fill(running ? Color.green : Color.secondary.opacity(0.45))
                        .frame(width: 6, height: 6)
                    Text(LT("Встроенный"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                Text(LT("Напоминания, Apple Music, поиск и открытие файлов"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            AIHoverIconButton(
                symbol: "slider.horizontal.3",
                tint: .secondary,
                size: 24,
                iconSize: 11,
                helpText: LT("Открыть Шлюз Mac")
            ) {
                delegate?.openControlCenter(tab: .gateway)
            }

            Toggle("", isOn: Binding(
                get: { aiStore.config.enableGatewayTools },
                set: { newVal in
                    aiStore.config.enableGatewayTools = newVal
                    aiStore.save()
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
        )
    }

    private var emptyServersHint: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(LT("Пока нет подключённых MCP-серверов"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)
            Text(LT("Подключи любой HTTP (Streamable HTTP) или локальный Stdio MCP-сервер вручную, либо вставь JSON из Claude / Cursor / Antigravity. В простое ничего не запускается и не тратит память."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    private func serverCard(_ server: AIMCPServerConfig) -> some View {
        let st = mcp.status(for: server.id)
        let cache = mcp.cache(for: server.id)
        let totalCount = cache.tools.count
        let activeCount = mcp.enabledTools(for: server).count
        let isExpanded = expandedServerID == server.id
        let isCompact = mcp.isEffectiveCompact(for: server)

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: server.transport.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(server.enabled ? (server.transport == .http ? .cyan : .purple) : .secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill((server.transport == .http ? Color.cyan : Color.purple).opacity(server.enabled ? 0.16 : 0.07))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(server.displayName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(server.enabled ? .primary : .secondary)
                            .lineLimit(1)

                        Text(server.transport.title)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.white.opacity(0.08)))

                        if totalCount > 0 {
                            let label = activeCount == totalCount ? "\(totalCount)" : "\(activeCount)/\(totalCount)"
                            Text(L("\(label) тул.", "\(label) tools"))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(activeCount > 0 ? .mint : .secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.mint.opacity(activeCount > 0 ? 0.14 : 0.06)))
                        }

                        if isCompact && totalCount > 0 {
                            Text(LT("Поиск"))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.cyan)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.cyan.opacity(0.14)))
                        }

                        if st.isStdioRunning {
                            HStack(spacing: 3) {
                                Circle().fill(Color.green).frame(width: 5.5, height: 5.5)
                                Text(LT("Запущен"))
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.green)
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.green.opacity(0.14)))
                        }
                    }

                    Text(server.endpointSummary)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                if st.isStdioRunning {
                    AIHoverIconButton(
                        symbol: "stop.fill",
                        tint: .orange,
                        size: 22,
                        iconSize: 10,
                        helpText: LT("Остановить процесс")
                    ) {
                        mcp.stopStdio(serverID: server.id)
                    }
                }

                if st.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 22, height: 22)
                } else {
                    AIHoverIconButton(
                        symbol: "arrow.clockwise",
                        tint: .secondary,
                        size: 22,
                        iconSize: 10.5,
                        helpText: LT("Обновить список инструментов")
                    ) {
                        Task { await mcp.refreshTools(for: server.id) }
                    }
                }

                AIHoverIconButton(
                    symbol: "pencil",
                    tint: .secondary,
                    size: 22,
                    iconSize: 10.5,
                    helpText: LT("Редактировать")
                ) {
                    openEditor(for: server)
                }

                AIHoverIconButton(
                    symbol: "trash",
                    tint: .red,
                    size: 22,
                    iconSize: 10.5,
                    helpText: LT("Удалить")
                ) {
                    if expandedServerID == server.id { expandedServerID = nil }
                    mcp.deleteServer(id: server.id)
                }

                Toggle("", isOn: Binding(
                    get: { server.enabled },
                    set: { mcp.setServerEnabled(id: server.id, enabled: $0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            }

            if let err = st.lastError, !err.isEmpty {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                    Text(err)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
            }

            HStack(spacing: 6) {
                Button {
                    expandedServerID = isExpanded ? nil : server.id
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                        Text(totalCount > 0
                             ? L("Инструменты (\(activeCount) из \(totalCount))", "Tools (\(activeCount) of \(totalCount))")
                             : LT("Инструменты не загружены — нажми ↻"))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Spacer()

                if !cache.instructions.isEmpty {
                    Text(LT("Есть инструкции"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary.opacity(0.85))
                }
            }

            if isExpanded {
                serverToolsDrawer(server: server, tools: cache.tools)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(server.enabled ? 0.065 : 0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    server.enabled ? Color.white.opacity(0.11) : Color.white.opacity(0.06),
                    lineWidth: 1
                )
        )
    }

    private func serverToolsDrawer(server: AIMCPServerConfig, tools: [AIMCPToolRecord]) -> some View {
        let query = toolSearchByServer[server.id] ?? ""
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = trimmedQuery.isEmpty
            ? tools
            : tools.filter {
                $0.name.lowercased().contains(trimmedQuery)
                || $0.description.lowercased().contains(trimmedQuery)
            }
        let allNames = tools.map(\.name)

        return VStack(alignment: .leading, spacing: 7) {
            Divider().opacity(0.25)

            HStack(spacing: 6) {
                Text(LT("Режим:"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Picker("", selection: Binding(
                    get: { server.toolMode },
                    set: { mode in
                        mcp.updateServer(server.id) { $0.toolMode = mode }
                    }
                )) {
                    ForEach(AIMCPToolMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(maxWidth: 200)

                Spacer()

                if trimmedQuery.isEmpty {
                    AIHoverPillButton(title: LT("Все"), tint: .mint) {
                        mcp.updateServer(server.id) { $0.enableAllTools() }
                    }
                    AIHoverPillButton(title: LT("Снять все"), tint: .secondary) {
                        mcp.updateServer(server.id) { $0.disableAllTools() }
                    }
                } else {
                    AIHoverPillButton(title: LT("Выбрать найденные"), tint: .mint) {
                        let names = filtered.map(\.name)
                        mcp.updateServer(server.id) { $0.setTools(names, enabled: true, allToolNames: allNames) }
                    }
                    AIHoverPillButton(title: LT("Снять найденные"), tint: .secondary) {
                        let names = filtered.map(\.name)
                        mcp.updateServer(server.id) { $0.setTools(names, enabled: false, allToolNames: allNames) }
                    }
                }
            }

            if tools.isEmpty {
                HStack(spacing: 6) {
                    Text(LT("Список инструментов пока пуст."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    AIHoverPillButton(title: LT("Загрузить тулы"), symbol: "arrow.clockwise", tint: .cyan) {
                        Task { await mcp.refreshTools(for: server.id) }
                    }
                }
                .padding(.vertical, 4)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    TextField(LT("Поиск по названию или описанию…"), text: Binding(
                        get: { toolSearchByServer[server.id] ?? "" },
                        set: { toolSearchByServer[server.id] = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    if !trimmedQuery.isEmpty {
                        Button {
                            toolSearchByServer[server.id] = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.18)))

                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(filtered) { tool in
                            let checked = server.isToolEnabled(tool.name)
                            Button {
                                mcp.updateServer(server.id) { $0.setToolEnabled(tool.name, enabled: !checked) }
                            } label: {
                                HStack(alignment: .top, spacing: 7) {
                                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 12))
                                        .foregroundStyle(checked ? .mint : .secondary)
                                        .padding(.top, 1)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(tool.name)
                                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                                            .foregroundStyle(checked ? .primary : .secondary)
                                            .lineLimit(1)
                                        if !tool.description.isEmpty {
                                            Text(tool.description)
                                                .font(.system(size: 10))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 2)
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 190)
            }
        }
    }

    private var cliNoticeBanner: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .foregroundStyle(.cyan)
                .padding(.top, 1)
            Text(LT("Сейчас выбрана локальная CLI-модель — она использует свой собственный MCP-конфиг. Серверы выше работают с API-провайдерами (DeepSeek, OpenAI, Gemini, Claude, Ollama)."))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.cyan.opacity(0.09)))
    }

    // MARK: - Inline Editor View

    private var editorView: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                AIHoverPillButton(title: LT("Назад"), symbol: "chevron.left", tint: .secondary) {
                    screen = .list
                }
                Text(editID == nil ? LT("Новый MCP-сервер") : LT("Редактировать MCP"))
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        fieldBlock(label: LT("Название")) {
                            TextField("shd-global / github / local", text: $editName)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(LT("Транспорт"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Picker("", selection: $editTransport) {
                                ForEach(AIMCPTransport.allCases) { t in
                                    Text(t.title).tag(t)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 140)
                        }
                    }

                    if editTransport == .http {
                        fieldBlock(label: "URL (Streamable HTTP)") {
                            TextField("https://tun.shd.guru/mcp", text: $editURL)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, design: .monospaced))
                        }

                        fieldBlock(label: LT("Bearer-токен (необязательно)")) {
                            SecureField("sk-… / token", text: $editBearerToken)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, design: .monospaced))
                        }

                        multilineFieldBlock(
                            label: LT("Доп. заголовки (по одному: Key: Value)"),
                            text: $editHeadersText,
                            height: 52
                        )
                    } else {
                        fieldBlock(label: LT("Команда")) {
                            TextField("npx / uvx / node / python3", text: $editCommand)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, design: .monospaced))
                        }

                        fieldBlock(label: LT("Аргументы (через пробел или в кавычках)")) {
                            TextField("-y @modelcontextprotocol/server-filesystem ~/Documents", text: $editArgsText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11.5, design: .monospaced))
                        }

                        multilineFieldBlock(
                            label: LT("Переменные окружения (KEY=VALUE по строкам)"),
                            text: $editEnvText,
                            height: 54
                        )

                        fieldBlock(label: LT("Рабочая папка (необязательно)")) {
                            TextField("~/Developer", text: $editWorkDir)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11.5, design: .monospaced))
                        }
                    }

                    HStack(spacing: 8) {
                        Text(LT("Передача тулов модели:"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Picker("", selection: $editToolMode) {
                            ForEach(AIMCPToolMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                        .controlSize(.small)
                        Spacer()
                    }
                }
            }
            .frame(maxHeight: 360)

            if !formError.isEmpty {
                Text(formError)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }

            HStack {
                Spacer()
                AIHoverPillButton(title: LT("Отмена"), tint: .secondary) {
                    screen = .list
                }
                AIHoverPillButton(title: LT("Сохранить и загрузить тулы"), symbol: "checkmark", tint: .mint, active: true) {
                    saveEditorAndRefresh()
                }
            }
        }
    }

    // MARK: - Inline Import JSON View

    private var importJSONView: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                AIHoverPillButton(title: LT("Назад"), symbol: "chevron.left", tint: .secondary) {
                    screen = .list
                }
                Text(LT("Импорт JSON (mcpServers)"))
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
            }

            Text(LT("Вставь блок mcpServers из Claude Desktop, Cursor, Antigravity или конфиг одного сервера:"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            ZStack(alignment: .topLeading) {
                TextEditor(text: $importText)
                    .font(.system(size: 11.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(6)
                if importText.isEmpty {
                    Text("{\n  \"mcpServers\": {\n    \"shd\": {\n      \"url\": \"https://tun.shd.guru/mcp\",\n      \"headers\": { \"Authorization\": \"Bearer ...\" }\n    }\n  }\n}")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary.opacity(0.55))
                        .padding(11)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 170)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.22)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))

            if !importError.isEmpty {
                Text(importError)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }

            HStack {
                Spacer()
                AIHoverPillButton(title: LT("Отмена"), tint: .secondary) {
                    screen = .list
                }
                AIHoverPillButton(title: LT("Импортировать"), symbol: "square.and.arrow.down", tint: .cyan, active: true) {
                    performImport()
                }
            }
        }
    }

    // MARK: - Field Helpers

    private func fieldBlock<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            content()
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.20)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
        }
    }

    private func multilineFieldBlock(label: String, text: Binding<String>, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            TextEditor(text: text)
                .font(.system(size: 11.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(height: height)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.20)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
        }
    }

    // MARK: - Actions & Parsing

    private func openEditor(for server: AIMCPServerConfig?) {
        formError = ""
        if let s = server {
            editID = s.id
            editName = s.name
            editTransport = s.transport
            editURL = s.url
            editBearerToken = s.bearerToken
            editHeadersText = s.headers.keys.sorted().map { "\($0): \(s.headers[$0] ?? "")" }.joined(separator: "\n")
            editCommand = s.command
            editArgsText = Self.joinShellArgs(s.args)
            editEnvText = s.env.keys.sorted().map { "\($0)=\(s.env[$0] ?? "")" }.joined(separator: "\n")
            editWorkDir = s.workingDirectory
            editToolMode = s.toolMode
            editEnabled = s.enabled
        } else {
            editID = nil
            editName = ""
            editTransport = .http
            editURL = ""
            editBearerToken = ""
            editHeadersText = ""
            editCommand = ""
            editArgsText = ""
            editEnvText = ""
            editWorkDir = ""
            editToolMode = .auto
            editEnabled = true
        }
        screen = .editor(serverID: server?.id)
    }

    private func saveEditorAndRefresh() {
        formError = ""
        if editTransport == .http {
            let trimmedURL = editURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let parsed = URL(string: trimmedURL),
                  let scheme = parsed.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                formError = LT("Укажи корректный http:// или https:// URL")
                return
            }
        } else {
            if editCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                formError = LT("Укажи команду для запуска (например npx, uvx или node)")
                return
            }
        }

        var cfg = editID.flatMap { id in mcp.servers.first(where: { $0.id == id }) } ?? AIMCPServerConfig()
        cfg.name = editName.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.transport = editTransport
        cfg.url = editURL.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.bearerToken = editBearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.headers = Self.parseKeyValueLines(editHeadersText, separator: ":")
        cfg.command = editCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.args = Self.splitShellArgs(editArgsText)
        cfg.env = Self.parseKeyValueLines(editEnvText, separator: "=")
        cfg.workingDirectory = editWorkDir.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.toolMode = editToolMode
        cfg.enabled = editEnabled

        mcp.upsertServer(cfg)
        expandedServerID = cfg.id
        screen = .list
        let savedID = cfg.id
        Task { await mcp.refreshTools(for: savedID) }
    }

    private func performImport() {
        importError = ""
        do {
            let imported = try mcp.importServers(fromJSON: importText)
            screen = .list
            if let first = imported.first {
                expandedServerID = first.id
            }
            for srv in imported where srv.enabled {
                let id = srv.id
                Task { await mcp.refreshTools(for: id) }
            }
        } catch {
            importError = error.localizedDescription
        }
    }

    private static func parseKeyValueLines(_ text: String, separator: Character) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let idx = trimmed.firstIndex(of: separator) else { continue }
            let key = String(trimmed[..<idx]).trimmingCharacters(in: .whitespaces)
            let val = String(trimmed[trimmed.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { result[key] = val }
        }
        return result
    }

    private static func splitShellArgs(_ raw: String) -> [String] {
        var args: [String] = []
        var current = ""
        var quote: Character? = nil
        var escaped = false

        for ch in raw {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if ch == "\\" && quote != "'" {
                escaped = true
                continue
            }
            if let q = quote {
                if ch == q {
                    quote = nil
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch.isWhitespace {
                if !current.isEmpty {
                    args.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { args.append(current) }
        return args
    }

    private static func joinShellArgs(_ args: [String]) -> String {
        args.map { arg in
            if arg.contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" }) {
                let escaped = arg.replacingOccurrences(of: "\"", with: "\\\"")
                return "\"\(escaped)\""
            }
            return arg
        }.joined(separator: " ")
    }
}

// MARK: - Shared AI Chat Header Menu Pill & Inline Markdown View

struct AIHeaderMenuPill<MenuContent: View>: View {
    let title: String
    let symbol: String
    var tint: Color = .secondary
    var symbolTint: Color? = nil
    var active: Bool = false
    var minWidth: CGFloat? = nil
    var maxWidth: CGFloat? = nil
    @ViewBuilder let menuContent: () -> MenuContent

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var highlightTint: Color { tint == .secondary ? .primary : tint }

    var body: some View {
        Menu {
            menuContent()
        } label: {
            Label {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(active || hovered ? highlightTint : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } icon: {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(symbolTint ?? (active || hovered ? highlightTint : .secondary))
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: maxWidth == nil, vertical: true)
        .padding(.leading, 9)
        .padding(.trailing, 22)
        .frame(minWidth: minWidth, maxWidth: maxWidth, minHeight: 26, maxHeight: 26, alignment: .leading)
        .overlay(alignment: .trailing) {
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(active || hovered ? highlightTint : .secondary)
                .padding(.trailing, 8)
                .allowsHitTesting(false)
        }
        .background(
            RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                .fill(
                    active
                        ? tint.opacity(hovered ? 0.28 : 0.20)
                        : (hovered ? tint.opacity(0.14) : Color.white.opacity(0.07))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous)
                .strokeBorder(
                    active
                        ? tint.opacity(hovered ? 0.85 : 0.65)
                        : (hovered ? tint.opacity(0.55) : Color.white.opacity(0.11)),
                    lineWidth: 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous))
        .animation(reduceMotion ? nil : .easeOut(duration: DotsHoverTokens.duration), value: hovered)
        .onHover { inside in
            if inside && DotsScrollCoordinator.scrolling { return }
            hovered = inside
            DotsScrollCoordinator.setPointer(inside)
        }
        .onDisappear { if hovered { hovered = false; DotsScrollCoordinator.setPointer(false) } }
    }
}

struct AIMarkdownText: View {
    let raw: String

    var body: some View {
        renderedText
            .font(.system(size: 12.5))
            .foregroundStyle(.primary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var renderedText: Text {
        let opts = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        if var attr = try? AttributedString(markdown: raw, options: opts) {
            for run in attr.runs {
                if run.inlinePresentationIntent?.contains(.code) == true {
                    attr[run.range].font = .system(size: 11.5, design: .monospaced)
                    attr[run.range].backgroundColor = Color.white.opacity(0.10)
                }
            }
            return Text(attr)
        }
        return Text(raw)
    }
}
