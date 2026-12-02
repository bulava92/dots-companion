import AppKit
import SwiftUI

// MARK: - Autonomous Daemon Status Banner

struct DaemonStatusBanner: View {
    @ObservedObject var utilities: SystemUtilitiesStore
    let accent: Color

    var body: some View {
        if !utilities.daemonRunning {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Нужен системный помощник Dots Companion")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Один раз запросит пароль администратора macOS для управления сном (pmset) и диодом MagSafe (SMC). Работает полностью автономно.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    PillButton(
                        title: utilities.isBusy ? "Установка…" : "Установить",
                        symbol: "arrow.down.circle.fill",
                        active: true,
                        tint: .orange,
                        compact: true
                    ) {
                        utilities.installDaemonInteractive()
                    }
                    .disabled(utilities.isBusy)
                }
                if let err = utilities.lastError, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.orange.opacity(0.11))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
            )
        }
    }
}

// MARK: - 4. Lid Awake Tab

struct LidAwakeTabView: View {
    @ObservedObject var model: ControlCenterModel
    @State private var customMinutes: String = ""
    @State private var showScheduleEditor = false
    private let batteryOptions = [0, 10, 15, 20, 30, 50]
    private let maxDurationOptions: [(Int, String)] = [
        (3600, "1 час"),
        (7200, "2 часа"),
        (14400, "4 часа"),
        (28800, "8 часов"),
        (43200, "12 часов"),
        (86400, "24 часа")
    ]

    var body: some View {
        let lid = model.utilities.lidAwake
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "Lid Awake",
                subtitle: "Автономная работа MacBook с закрытой крышкой, защита и расписание",
                trailing: AnyView(
                    PillButton(title: "Обновить", symbol: "arrow.clockwise", compact: true) {
                        model.utilities.refreshAll()
                    }
                )
            )

            DaemonStatusBanner(utilities: model.utilities, accent: model.eyeColor.swiftUIColor)

            // Hero Status Card
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill((lid.isEnabled ? Color.green : Color.secondary).opacity(0.16))
                            .frame(width: 44, height: 44)
                        Image(systemName: lid.isEnabled ? (lid.isTemporary ? "timer" : "lock.open.fill") : "moon.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(lid.isEnabled ? .green : .secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(lid.shortStatusLabel)
                            .font(.system(size: 16, weight: .bold))
                        HStack(spacing: 6) {
                            InfoChip(
                                symbol: lid.onAC ? "powerplug.fill" : "battery.75",
                                text: lid.onAC ? "AC" : "Батарея",
                                tint: lid.onAC ? .green : .orange
                            )
                            if let pct = lid.batteryPercent {
                                InfoChip(symbol: "bolt.fill", text: "\(pct)%", tint: pct > 20 ? .green : .red)
                            }
                            InfoChip(
                                symbol: "thermometer.medium",
                                text: lid.thermalLabel,
                                tint: (lid.thermal == "nominal" || lid.thermal == "fair") ? .secondary : .red
                            )
                        }
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    PillButton(
                        title: "Включить",
                        symbol: "lock.open",
                        active: lid.isEnabled && !lid.isTemporary,
                        tint: .green
                    ) { model.utilities.lidAwakeEnable() }

                    PillButton(
                        title: "Выключить",
                        symbol: "moon",
                        active: !lid.isEnabled,
                        tint: .secondary
                    ) { model.utilities.lidAwakeDisable() }

                    if lid.isTemporary {
                        PillButton(
                            title: "Отменить таймер",
                            symbol: "xmark.circle",
                            active: true,
                            tint: .orange
                        ) { model.utilities.lidAwakeCancelTimer() }
                    }
                }

                Divider().opacity(0.5)

                HStack(spacing: 6) {
                    Text("Временно:")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    ForEach([(900, "15м"), (1800, "30м"), (3600, "1ч"), (7200, "2ч"), (14400, "4ч")], id: \.0) { sec, label in
                        PillButton(title: label, compact: true) {
                            model.utilities.lidAwakeTemporary(seconds: sec)
                        }
                    }
                    Spacer(minLength: 4)
                    TextField("мин", text: $customMinutes)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 52)
                        .controlSize(.small)
                        .onSubmit(applyCustomTimer)
                    PillButton(title: "Задать", compact: true) { applyCustomTimer() }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder((lid.isEnabled ? Color.green : Color.primary).opacity(lid.isEnabled ? 0.28 : 0.08), lineWidth: 1)
            )

            SectionCard(title: "Недельное расписание") {
                VStack(alignment: .leading, spacing: 10) {
                    SwitchRow(title: "Расписание включено", isOn: Binding(
                        get: { lid.scheduleEnabled },
                        set: { model.utilities.lidAwakeSetSchedule(enabled: $0) }
                    ))

                    HStack {
                        Text("Интервалов: \(lid.settings.schedule.windows.count) • Следующая смена: \(formatTimeHHMM(lid.scheduleNextDate))")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        PillButton(title: "Настроить расписание…", symbol: "calendar", compact: true) {
                            showScheduleEditor = true
                        }
                    }
                }
            }

            SectionCard(title: "Питание, лимиты и защита") {
                VStack(spacing: 9) {
                    SwitchRow(title: "Только при подключённом питании (AC)", isOn: Binding(
                        get: { lid.settings.acOnly },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.acOnly = v } }
                    ))
                    SwitchRow(title: "Защита от перегрева", isOn: Binding(
                        get: { lid.settings.thermalProtection },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.thermalProtection = v } }
                    ))
                    SwitchRow(title: "Системные уведомления", isOn: Binding(
                        get: { lid.settings.notifications },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.notifications = v } }
                    ))
                    HStack {
                        Text("Отключать при заряде батареи")
                        Spacer()
                        Picker("", selection: Binding(
                            get: { lid.settings.batteryLimit },
                            set: { v in model.utilities.lidAwakeUpdateSettings { $0.batteryLimit = v } }
                        )) {
                            ForEach(batteryOptions, id: \.self) { p in
                                Text(p == 0 ? "Выкл" : "\(p)%").tag(p)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    HStack {
                        Text("Макс. длительность таймера")
                        Spacer()
                        Picker("", selection: Binding(
                            get: { lid.settings.maxDuration },
                            set: { v in model.utilities.lidAwakeUpdateSettings { $0.maxDuration = v } }
                        )) {
                            ForEach(maxDurationOptions, id: \.0) { sec, label in
                                Text(label).tag(sec)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                .toggleStyle(.switch)
                .font(.system(size: 12.5))
            }

            SectionCard(title: "При закрытии крышки") {
                VStack(spacing: 9) {
                    SwitchRow(title: "Не выполнять действия при внешнем мониторе", isOn: Binding(
                        get: { lid.settings.skipLidActionsWithExternalDisplay },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.skipLidActionsWithExternalDisplay = v } }
                    ))
                    SwitchRow(title: "Выключить экран", isOn: Binding(
                        get: { lid.settings.displaySleepOnLidClose },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.displaySleepOnLidClose = v } }
                    ))
                    SwitchRow(title: "Блокировать экран", isOn: Binding(
                        get: { lid.settings.lockOnLidClose },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.lockOnLidClose = v } }
                    ))
                    SwitchRow(title: "Воспроизвести звук", isOn: Binding(
                        get: { lid.settings.soundOnLidClose },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.soundOnLidClose = v } }
                    ))
                    if lid.settings.soundOnLidClose {
                        HStack {
                            Text("Громкость звука: \(lid.settings.lidCloseSoundVolume)%")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Slider(
                                value: Binding(
                                    get: { Double(lid.settings.lidCloseSoundVolume) },
                                    set: { v in model.utilities.lidAwakeUpdateSettings { $0.lidCloseSoundVolume = Int((v / 5).rounded() * 5) } }
                                ),
                                in: 0...100
                            )
                            .controlSize(.small)
                        }
                    }
                }
                .toggleStyle(.switch)
                .font(.system(size: 12.5))
            }

            HStack(spacing: 8) {
                PillButton(title: "Открыть журнал", symbol: "doc.text", compact: true) {
                    model.utilities.lidAwakeOpenLog()
                }
                PillButton(title: "Диагностика", symbol: "stethoscope", compact: true) {
                    model.utilities.lidAwakeLoadDiagnostics()
                }
                Spacer()
                if model.utilities.daemonRunning {
                    PillButton(title: "Удалить помощник", symbol: "trash", compact: true) {
                        model.utilities.uninstallDaemonInteractive()
                    }
                }
            }
        }
        .sheet(isPresented: $showScheduleEditor) {
            ScheduleEditorSheet(
                title: "Расписание Lid Awake",
                initial: lid.settings.schedule,
                options: LidScheduleAction.allCases.map { ScheduleActionOption(rawValue: $0.rawValue, title: $0.title) },
                accent: model.eyeColor.swiftUIColor,
                onSave: { updated in
                    model.utilities.lidAwakeSaveSchedule(updated)
                    showScheduleEditor = false
                },
                onCancel: { showScheduleEditor = false }
            )
        }
    }

    private func applyCustomTimer() {
        let trimmed = customMinutes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let mins = Int(trimmed), mins > 0 else { return }
        model.utilities.lidAwakeTemporary(seconds: mins * 60)
        customMinutes = ""
    }
}

// MARK: - 5. MagSafe Dark Tab

struct MagSafeTabView: View {
    @ObservedObject var model: ControlCenterModel
    @State private var timerMode: MagSafeLEDMode = .off
    @State private var showScheduleEditor = false
    private let codexDurationOptions = [3, 5, 10, 15, 30]

    var body: some View {
        let ms = model.utilities.magSafe
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "MagSafe LED",
                subtitle: "Автономное управление диодом MagSafe 3 через AppleSMC",
                trailing: AnyView(
                    PillButton(title: "Обновить", symbol: "arrow.clockwise", compact: true) {
                        model.utilities.refreshAll()
                    }
                )
            )

            DaemonStatusBanner(utilities: model.utilities, accent: model.eyeColor.swiftUIColor)

            // Hero MagSafe Connector Preview + Modes Grid
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(white: 0.34), Color(white: 0.16)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: 62, height: 34)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                            )
                        Circle()
                            .fill(ms.currentMode == .off ? Color(white: 0.12) : ms.currentMode.tintColor)
                            .frame(width: 9, height: 9)
                            .shadow(
                                color: ms.currentMode == .off ? .clear : ms.currentMode.tintColor.opacity(0.95),
                                radius: 6
                            )
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(ms.currentMode.title)
                            .font(.system(size: 16, weight: .bold))
                        Text(ms.scheduleEnabled ? "Расписание активно • смена в \(formatTimeHHMM(ms.scheduleNextDate))" : "Ручное управление")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if ms.hasActiveTimer {
                        PillButton(title: "Отменить таймер", symbol: "xmark.circle", active: true, tint: .orange, compact: true) {
                            model.utilities.magSafeCancelTimer()
                        }
                    }
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(MagSafeLEDMode.allCases) { mode in
                        Button {
                            model.utilities.magSafeSetMode(mode)
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: mode.symbol)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(mode.tintColor)
                                Text(mode.shortTitle)
                                    .font(.system(size: 11, weight: ms.currentMode == mode ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(ms.currentMode == mode ? mode.tintColor.opacity(0.20) : Color.primary.opacity(0.045))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(ms.currentMode == mode ? mode.tintColor.opacity(0.8) : Color.primary.opacity(0.06), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(ms.currentMode.tintColor.opacity(0.24), lineWidth: 1)
            )

            SectionCard(title: "Временный режим") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Режим для таймера").font(.system(size: 12.5))
                        Spacer()
                        Picker("", selection: $timerMode) {
                            ForEach(MagSafeLEDMode.allCases) { m in Text(m.title).tag(m) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    HStack(spacing: 6) {
                        ForEach([(900, "15м"), (1800, "30м"), (3600, "1ч"), (7200, "2ч"), (28800, "8ч")], id: \.0) { sec, label in
                            PillButton(title: label, compact: true) {
                                model.utilities.magSafeSetTemporary(seconds: sec, mode: timerMode)
                            }
                        }
                        Spacer()
                    }
                    if ms.hasActiveTimer {
                        Text("Таймер: \(ms.timerStatusText)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            SectionCard(title: "Недельное расписание") {
                VStack(alignment: .leading, spacing: 10) {
                    SwitchRow(title: "Расписание включено", isOn: Binding(
                        get: { ms.scheduleEnabled },
                        set: { model.utilities.magSafeSetSchedule(enabled: $0) }
                    ))

                    HStack {
                        Text("Интервалов: \(ms.config.schedule.windows.count) • Следующая граница: \(formatTimeHHMM(ms.scheduleNextDate))")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        PillButton(title: "Настроить расписание…", symbol: "calendar", compact: true) {
                            showScheduleEditor = true
                        }
                    }
                }
            }

            SectionCard(
                title: "Codex CLI и команды (codex-led / dots-led)",
                subtitle: "Настраиваемая подсветка работы, успеха и ошибок в терминале",
                trailing: AnyView(
                    model.utilities.cliToolsInstalled
                        ? AnyView(InfoChip(symbol: "checkmark.circle.fill", text: "CLI установлен", tint: .green))
                        : AnyView(
                            PillButton(title: "Установить CLI", symbol: "terminal", active: true, tint: model.eyeColor.swiftUIColor, compact: true) {
                                model.utilities.installCLIToolsInteractive()
                            }
                        )
                )
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                        GridRow {
                            Text("Событие")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("Режим LED")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                            Text("Длительность")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                        }

                        Divider().opacity(0.45)

                        GridRow {
                            Text("При работе")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { ms.workingMode },
                                set: { model.utilities.magSafeUpdateCodexSettings(workingMode: $0) }
                            )) {
                                ForEach(MagSafeLEDMode.allCases) { m in Text(m.title).tag(m.rawValue) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            Text("пока идёт")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                        GridRow {
                            Text("При успехе")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { ms.successMode },
                                set: { model.utilities.magSafeUpdateCodexSettings(successMode: $0) }
                            )) {
                                ForEach(MagSafeLEDMode.allCases) { m in Text(m.title).tag(m.rawValue) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            Picker("", selection: Binding(
                                get: { ms.successSeconds },
                                set: { model.utilities.magSafeUpdateCodexSettings(successSeconds: $0) }
                            )) {
                                ForEach(codexDurationOptions, id: \.self) { s in Text("\(s) с").tag(s) }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }

                        GridRow {
                            Text("При ошибке")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { ms.errorMode },
                                set: { model.utilities.magSafeUpdateCodexSettings(errorMode: $0) }
                            )) {
                                ForEach(MagSafeLEDMode.allCases) { m in Text(m.title).tag(m.rawValue) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            Picker("", selection: Binding(
                                get: { ms.errorSeconds },
                                set: { model.utilities.magSafeUpdateCodexSettings(errorSeconds: $0) }
                            )) {
                                ForEach(codexDurationOptions, id: \.self) { s in Text("\(s) с").tag(s) }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }

                    Divider().opacity(0.45)

                    SwitchRow(title: "Уведомлять при успешном завершении", isOn: Binding(
                        get: { ms.successNotifications },
                        set: { model.utilities.magSafeUpdateCodexSettings(successNotifications: $0) }
                    ))

                    SwitchRow(title: "Уведомлять при ошибке", isOn: Binding(
                        get: { ms.errorNotifications },
                        set: { model.utilities.magSafeUpdateCodexSettings(errorNotifications: $0) }
                    ))

                    Divider().opacity(0.5)

                    SwitchRow(title: "Дублировать статус «В работе» \(model.companionName) на LED", isOn: Binding(
                        get: { model.utilities.magSafeFollowWorking },
                        set: { model.utilities.magSafeFollowWorking = $0 }
                    ))

                    Text("Запуск в терминале: codex-led ... или dots-led run -- <команда>")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        PillButton(title: "Тест: Работа", compact: true) { model.utilities.magSafeTriggerAutomation("working", testDuration: 5) }
                        PillButton(title: "Тест: Успех", compact: true) { model.utilities.magSafeTriggerAutomation("success") }
                        PillButton(title: "Тест: Ошибка", compact: true) { model.utilities.magSafeTriggerAutomation("error") }
                        Spacer()
                    }
                }
                .font(.system(size: 12.5))
            }

            HStack(spacing: 8) {
                PillButton(title: "Открыть журнал", symbol: "doc.text", compact: true) {
                    model.utilities.magSafeOpenLog()
                }
                PillButton(title: "Диагностика", symbol: "stethoscope", compact: true) {
                    model.utilities.magSafeLoadDiagnostics()
                }
            }
        }
        .sheet(isPresented: $showScheduleEditor) {
            ScheduleEditorSheet(
                title: "Расписание MagSafe LED",
                initial: ms.config.schedule,
                options: MagSafeLEDMode.allCases.map { ScheduleActionOption(rawValue: $0.rawValue, title: $0.title) },
                accent: model.eyeColor.swiftUIColor,
                onSave: { updated in
                    model.utilities.magSafeSaveSchedule(updated)
                    showScheduleEditor = false
                },
                onCancel: { showScheduleEditor = false }
            )
        }
    }
}

// MARK: - Diagnostics Sheet

struct DiagnosticsSheetView: View {
    let text: String
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Диагностика")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                PillButton(title: "Скопировать", symbol: "doc.on.doc", compact: true) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                PillButton(title: "Закрыть", active: true, compact: true, action: onClose)
            }
            ScrollView {
                Text(text)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .padding(16)
        .frame(width: 560, height: 420)
    }
}
