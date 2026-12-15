import AppKit
import SwiftUI

// MARK: - Combined Mac Utilities Tab

enum MacUtilitiesSection: String, CaseIterable, Identifiable {
    case lidAwake
    case magSafe
    case systemMonitor

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lidAwake: return "Lid Awake"
        case .magSafe: return "MagSafe LED"
        case .systemMonitor: return LT("Монитор системы")
        }
    }
}

struct MacUtilitiesTabView: View {
    @ObservedObject var model: ControlCenterModel

    private var availableSections: [MacUtilitiesSection] {
        var list: [MacUtilitiesSection] = []
        if model.lidAwakeModuleEnabled { list.append(.lidAwake) }
        if model.magSafeModuleEnabled { list.append(.magSafe) }
        list.append(.systemMonitor)
        return list
    }

    private var activeSection: MacUtilitiesSection {
        if availableSections.contains(model.macUtilitiesSection) {
            return model.macUtilitiesSection
        }
        return availableSections.first ?? .systemMonitor
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if availableSections.count > 1 {
                HStack {
                    CompactSegmentedPicker(
                        options: availableSections,
                        titleFor: { $0.title },
                        selection: Binding(
                            get: { activeSection },
                            set: { model.macUtilitiesSection = $0 }
                        )
                    )
                    Spacer()
                }
            }

            switch activeSection {
            case .lidAwake:
                LidAwakeTabView(model: model)
            case .magSafe:
                MagSafeTabView(model: model)
            case .systemMonitor:
                SystemMonitorTabSectionView(model: model)
            }
        }
        .onAppear {
            if !availableSections.contains(model.macUtilitiesSection) {
                model.macUtilitiesSection = availableSections.first ?? .systemMonitor
            }
        }
    }
}

private struct SystemMonitorTabSectionView: View {
    @ObservedObject var model: ControlCenterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: LT("Монитор системы"),
                subtitle: LT("Карточки-предупреждения при перегреве Mac, обрыве VPN и потере интернета")
            )

            ChipFlowLayout(spacing: 8, lineSpacing: 6) {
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
                    symbol: "thermometer.medium",
                    text: model.utilities.lidAwake.thermalLabel,
                    tint: (model.utilities.lidAwake.thermal == "nominal" || model.utilities.lidAwake.thermal == "fair") ? .secondary : .red
                )
            }

            SectionCard(title: LT("Монитор системы"), subtitle: LT("Карточки-предупреждения при критических событиях")) {
                VStack(spacing: 9) {
                    SwitchRow(title: LT("Предупреждать о перегреве Mac (serious / critical)"), isOn: Binding(
                        get: { model.healthMonitor.monitorThermal },
                        set: { model.healthMonitor.monitorThermal = $0 }
                    ))
                    SwitchRow(title: LT("Предупреждать при отключении VPN"), isOn: Binding(
                        get: { model.healthMonitor.monitorVPN },
                        set: { model.healthMonitor.monitorVPN = $0 }
                    ))
                    SwitchRow(title: LT("Предупреждать при потере / возврате интернета"), isOn: Binding(
                        get: { model.healthMonitor.monitorNetwork },
                        set: { model.healthMonitor.monitorNetwork = $0 }
                    ))
                }
                .font(.system(size: 12.5))
            }
        }
    }
}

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
                        Text(LT("Нужен системный помощник Dots Companion"))
                            .font(.system(size: 13, weight: .semibold))
                        Text(LT("Один раз запросит пароль администратора macOS для управления сном (pmset) и диодом MagSafe (SMC). Работает полностью автономно."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    PillButton(
                        title: utilities.isBusy ? LT("Установка…") : LT("Установить"),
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
    private var maxDurationOptions: [(Int, String)] {
        [
            (3600, LT("1 час")),
            (7200, LT("2 часа")),
            (14400, LT("4 часа")),
            (28800, LT("8 часов")),
            (43200, LT("12 часов")),
            (86400, LT("24 часа"))
        ]
    }

    var body: some View {
        let lid = model.utilities.lidAwake
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: "Lid Awake",
                subtitle: LT("Автономная работа MacBook с закрытой крышкой, защита и расписание"),
                trailing: AnyView(
                    PillButton(title: LT("Обновить"), symbol: "arrow.clockwise", compact: true) {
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
                                text: lid.onAC ? "AC" : LT("Батарея"),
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
                        title: LT("Включить"),
                        symbol: "lock.open",
                        active: lid.isEnabled && !lid.isTemporary,
                        tint: .green
                    ) { model.utilities.lidAwakeEnable() }

                    PillButton(
                        title: LT("Выключить"),
                        symbol: "moon",
                        active: !lid.isEnabled,
                        tint: .secondary
                    ) { model.utilities.lidAwakeDisable() }

                    if lid.isTemporary {
                        PillButton(
                            title: LT("Отменить таймер"),
                            symbol: "xmark.circle",
                            active: true,
                            tint: .orange
                        ) { model.utilities.lidAwakeCancelTimer() }
                    }
                }

                Divider().opacity(0.5)

                HStack(spacing: 6) {
                    Text(LT("Временно:"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    ForEach([(900, LT("15м")), (1800, LT("30м")), (3600, LT("1ч")), (7200, LT("2ч")), (14400, LT("4ч"))], id: \.0) { sec, label in
                        PillButton(title: label, compact: true) {
                            model.utilities.lidAwakeTemporary(seconds: sec)
                        }
                    }
                    Spacer(minLength: 4)
                    TextField(LT("мин"), text: $customMinutes)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 52)
                        .controlSize(.small)
                        .onSubmit(applyCustomTimer)
                    PillButton(title: LT("Задать"), compact: true) { applyCustomTimer() }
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

            SectionCard(title: LT("Недельное расписание")) {
                VStack(alignment: .leading, spacing: 10) {
                    SwitchRow(title: LT("Расписание включено"), isOn: Binding(
                        get: { lid.scheduleEnabled },
                        set: { model.utilities.lidAwakeSetSchedule(enabled: $0) }
                    ))

                    HStack {
                        Text(L("Интервалов: \(lid.settings.schedule.windows.count) • Следующая смена: \(formatTimeHHMM(lid.scheduleNextDate))", "Intervals: \(lid.settings.schedule.windows.count) • Next switch: \(formatTimeHHMM(lid.scheduleNextDate))"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        PillButton(title: LT("Настроить расписание…"), symbol: "calendar", compact: true) {
                            showScheduleEditor = true
                        }
                    }
                }
            }

            SectionCard(title: LT("Питание, лимиты и защита")) {
                VStack(spacing: 9) {
                    SwitchRow(title: LT("Только при подключённом питании (AC)"), isOn: Binding(
                        get: { lid.settings.acOnly },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.acOnly = v } }
                    ))
                    SwitchRow(title: LT("Защита от перегрева"), isOn: Binding(
                        get: { lid.settings.thermalProtection },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.thermalProtection = v } }
                    ))
                    SwitchRow(title: LT("Системные уведомления"), isOn: Binding(
                        get: { lid.settings.notifications },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.notifications = v } }
                    ))
                    HStack {
                        Text(LT("Отключать при заряде батареи"))
                        Spacer()
                        DotsDropdownPicker(
                            options: batteryOptions,
                            selection: Binding(
                                get: { lid.settings.batteryLimit },
                                set: { v in model.utilities.lidAwakeUpdateSettings { $0.batteryLimit = v } }
                            ),
                            titleFor: { p in p == 0 ? LT("Выкл") : "\(p)%" },
                            minWidth: 110
                        )
                    }
                    HStack {
                        Text(LT("Макс. длительность таймера"))
                        Spacer()
                        DotsDropdownPicker(
                            options: maxDurationOptions.map(\.0),
                            selection: Binding(
                                get: { lid.settings.maxDuration },
                                set: { v in model.utilities.lidAwakeUpdateSettings { $0.maxDuration = v } }
                            ),
                            titleFor: { sec in maxDurationOptions.first(where: { $0.0 == sec })?.1 ?? "\(sec)" },
                            minWidth: 140
                        )
                    }
                }
                .toggleStyle(.switch)
                .font(.system(size: 12.5))
            }

            SectionCard(title: LT("При закрытии крышки")) {
                VStack(spacing: 9) {
                    SwitchRow(title: LT("Не выполнять действия при внешнем мониторе"), isOn: Binding(
                        get: { lid.settings.skipLidActionsWithExternalDisplay },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.skipLidActionsWithExternalDisplay = v } }
                    ))
                    SwitchRow(title: LT("Выключить экран"), isOn: Binding(
                        get: { lid.settings.displaySleepOnLidClose },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.displaySleepOnLidClose = v } }
                    ))
                    SwitchRow(title: LT("Блокировать экран"), isOn: Binding(
                        get: { lid.settings.lockOnLidClose },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.lockOnLidClose = v } }
                    ))
                    SwitchRow(title: LT("Воспроизвести звук"), isOn: Binding(
                        get: { lid.settings.soundOnLidClose },
                        set: { v in model.utilities.lidAwakeUpdateSettings { $0.soundOnLidClose = v } }
                    ))
                    if lid.settings.soundOnLidClose {
                        NestedOptionContainer {
                            HStack {
                                Text(L("Громкость звука: \(lid.settings.lidCloseSoundVolume)%", "Sound volume: \(lid.settings.lidCloseSoundVolume)%"))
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
                }
                .toggleStyle(.switch)
                .font(.system(size: 12.5))
            }

            HStack(spacing: 8) {
                PillButton(title: LT("Открыть журнал"), symbol: "doc.text", compact: true) {
                    model.utilities.lidAwakeOpenLog()
                }
                PillButton(title: LT("Диагностика"), symbol: "stethoscope", compact: true) {
                    model.utilities.lidAwakeLoadDiagnostics()
                }
                Spacer()
                if model.utilities.daemonRunning {
                    PillButton(title: LT("Удалить помощник"), symbol: "trash", compact: true) {
                        model.utilities.uninstallDaemonInteractive()
                    }
                }
            }
        }
        .sheet(isPresented: $showScheduleEditor) {
            ScheduleEditorSheet(
                title: LT("Расписание Lid Awake"),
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
                subtitle: LT("Автономное управление диодом MagSafe 3 через AppleSMC"),
                trailing: AnyView(
                    PillButton(title: LT("Обновить"), symbol: "arrow.clockwise", compact: true) {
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
                        Text(ms.scheduleEnabled ? L("Расписание активно • смена в \(formatTimeHHMM(ms.scheduleNextDate))", "Schedule active • next at \(formatTimeHHMM(ms.scheduleNextDate))") : LT("Ручное управление"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if ms.hasActiveTimer {
                        PillButton(title: LT("Отменить таймер"), symbol: "xmark.circle", active: true, tint: .orange, compact: true) {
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
                            .dotsInteractiveHover(tint: mode.tintColor, cornerRadius: 9, scale: DotsHoverTokens.buttonScale)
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

            SectionCard(title: LT("Временный режим")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(LT("Режим для таймера")).font(.system(size: 12.5))
                        Spacer()
                        DotsDropdownPicker(
                            options: MagSafeLEDMode.allCases,
                            selection: $timerMode,
                            titleFor: { $0.title },
                            minWidth: 150
                        )
                    }
                    HStack(spacing: 6) {
                        ForEach([(900, LT("15м")), (1800, LT("30м")), (3600, LT("1ч")), (7200, LT("2ч")), (28800, LT("8ч"))], id: \.0) { sec, label in
                            PillButton(title: label, compact: true) {
                                model.utilities.magSafeSetTemporary(seconds: sec, mode: timerMode)
                            }
                        }
                        Spacer()
                    }
                    if ms.hasActiveTimer {
                        Text(L("Таймер: \(ms.timerStatusText)", "Timer: \(ms.timerStatusText)"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            SectionCard(title: LT("Недельное расписание")) {
                VStack(alignment: .leading, spacing: 10) {
                    SwitchRow(title: LT("Расписание включено"), isOn: Binding(
                        get: { ms.scheduleEnabled },
                        set: { model.utilities.magSafeSetSchedule(enabled: $0) }
                    ))

                    HStack {
                        Text(L("Интервалов: \(ms.config.schedule.windows.count) • Следующая граница: \(formatTimeHHMM(ms.scheduleNextDate))", "Intervals: \(ms.config.schedule.windows.count) • Next switch: \(formatTimeHHMM(ms.scheduleNextDate))"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        PillButton(title: LT("Настроить расписание…"), symbol: "calendar", compact: true) {
                            showScheduleEditor = true
                        }
                    }
                }
            }

            SectionCard(
                title: LT("Codex CLI и команды (codex-led / dots-led)"),
                subtitle: LT("Настраиваемая подсветка работы, успеха и ошибок в терминале"),
                trailing: AnyView(
                    model.utilities.cliToolsInstalled
                        ? AnyView(InfoChip(symbol: "checkmark.circle.fill", text: LT("CLI установлен"), tint: .green))
                        : AnyView(
                            PillButton(title: LT("Установить CLI"), symbol: "terminal", active: true, tint: model.eyeColor.swiftUIColor, compact: true) {
                                model.utilities.installCLIToolsInteractive()
                            }
                        )
                )
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                        GridRow {
                            Text(LT("Событие"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(LT("Режим LED"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                            Text(LT("Длительность"))
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                        }

                        Divider().opacity(0.45)

                        GridRow {
                            Text(LT("При работе"))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            DotsDropdownPicker(
                                options: MagSafeLEDMode.allCases.map(\.rawValue),
                                selection: Binding(
                                    get: { ms.workingMode },
                                    set: { model.utilities.magSafeUpdateCodexSettings(workingMode: $0) }
                                ),
                                titleFor: { raw in MagSafeLEDMode(rawValue: raw)?.title ?? raw },
                                width: 155
                            )
                            Text(LT("пока идёт"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                        GridRow {
                            Text(LT("При успехе"))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            DotsDropdownPicker(
                                options: MagSafeLEDMode.allCases.map(\.rawValue),
                                selection: Binding(
                                    get: { ms.successMode },
                                    set: { model.utilities.magSafeUpdateCodexSettings(successMode: $0) }
                                ),
                                titleFor: { raw in MagSafeLEDMode(rawValue: raw)?.title ?? raw },
                                width: 155
                            )
                            DotsDropdownPicker(
                                options: codexDurationOptions,
                                selection: Binding(
                                    get: { ms.successSeconds },
                                    set: { model.utilities.magSafeUpdateCodexSettings(successSeconds: $0) }
                                ),
                                titleFor: { s in L("\(s) с", "\(s) s") },
                                width: 78
                            )
                        }

                        GridRow {
                            Text(LT("При ошибке"))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            DotsDropdownPicker(
                                options: MagSafeLEDMode.allCases.map(\.rawValue),
                                selection: Binding(
                                    get: { ms.errorMode },
                                    set: { model.utilities.magSafeUpdateCodexSettings(errorMode: $0) }
                                ),
                                titleFor: { raw in MagSafeLEDMode(rawValue: raw)?.title ?? raw },
                                width: 155
                            )
                            DotsDropdownPicker(
                                options: codexDurationOptions,
                                selection: Binding(
                                    get: { ms.errorSeconds },
                                    set: { model.utilities.magSafeUpdateCodexSettings(errorSeconds: $0) }
                                ),
                                titleFor: { s in L("\(s) с", "\(s) s") },
                                width: 78
                            )
                        }
                    }

                    Divider().opacity(0.45)

                    SwitchRow(title: LT("Уведомлять при успешном завершении"), isOn: Binding(
                        get: { ms.successNotifications },
                        set: { model.utilities.magSafeUpdateCodexSettings(successNotifications: $0) }
                    ))

                    SwitchRow(title: LT("Уведомлять при ошибке"), isOn: Binding(
                        get: { ms.errorNotifications },
                        set: { model.utilities.magSafeUpdateCodexSettings(errorNotifications: $0) }
                    ))

                    Divider().opacity(0.5)

                    SwitchRow(title: L("Дублировать статус «В работе» \(model.companionName) на LED", "Mirror \(model.companionName)'s \"Working\" status to LED"), isOn: Binding(
                        get: { model.utilities.magSafeFollowWorking },
                        set: { model.utilities.magSafeFollowWorking = $0 }
                    ))

                    Text(LT("Запуск в терминале: codex-led ... или dots-led run -- <команда>"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        PillButton(title: LT("Тест: Работа"), compact: true) { model.utilities.magSafeTriggerAutomation("working", testDuration: 5) }
                        PillButton(title: LT("Тест: Успех"), compact: true) { model.utilities.magSafeTriggerAutomation("success") }
                        PillButton(title: LT("Тест: Ошибка"), compact: true) { model.utilities.magSafeTriggerAutomation("error") }
                        Spacer()
                    }
                }
                .font(.system(size: 12.5))
            }

            HStack(spacing: 8) {
                PillButton(title: LT("Открыть журнал"), symbol: "doc.text", compact: true) {
                    model.utilities.magSafeOpenLog()
                }
                PillButton(title: LT("Диагностика"), symbol: "stethoscope", compact: true) {
                    model.utilities.magSafeLoadDiagnostics()
                }
            }
        }
        .sheet(isPresented: $showScheduleEditor) {
            ScheduleEditorSheet(
                title: LT("Расписание MagSafe LED"),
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
                Text(LT("Диагностика"))
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                PillButton(title: LT("Скопировать"), symbol: "doc.on.doc", compact: true) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                PillButton(title: LT("Закрыть"), active: true, compact: true, action: onClose)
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
