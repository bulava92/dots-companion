import AppKit
import SwiftUI

// MARK: - 2. Appearance & Behavior Tab

private struct PetStudioSession: Identifiable {
    let id = UUID()
    let pet: CustomPetSpec?
}

private enum AppearanceModeTab: Int, CaseIterable, Identifiable {
    case pixie3D = 0
    case livePortrait = 1

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .pixie3D: return LT("3D Пикси")
        case .livePortrait: return LT("Живой портрет")
        }
    }
}

struct AppearanceTabView: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var loc = AppLocalization.shared
    @ObservedObject private var customStore = CustomPetStore.shared
    @ObservedObject private var livePortrait = LivePortraitStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var modeTab: AppearanceModeTab = LivePortraitStore.shared.enabled ? .livePortrait : .pixie3D
    @State private var previewMoodIndex = 0
    @State private var studioSession: PetStudioSession? = nil
    @State private var hdrCancelTick: Int = 0
    @State private var promptCopied = false
    @State private var importFeedback: String? = nil

    private var uiAccent: Color {
        model.uiAccent(for: colorScheme)
    }

    private var previewMood: VisorMood {
        switch previewMoodIndex % 3 {
        case 1: return .wink(1)
        case 2: return .happy(1)
        default: return .neutral(blink: 0, lookX: 0.15, lookY: -0.05, sly: 0.35)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                PageHeader(
                    title: LT("Внешность"),
                    subtitle: modeTab == .livePortrait
                        ? LT("120 Hz живой портрет из фото, эмоции, физика волос и Lip-Sync")
                        : LT("Живое 3D-превью скина, LED-глаза, размер и отображение")
                )
                Spacer(minLength: 8)
                CompactSegmentedPicker(
                    options: AppearanceModeTab.allCases,
                    titleFor: { $0.title },
                    selection: $modeTab
                )
                .padding(.top, 2)
            }

            if modeTab == .livePortrait {
                LivePortraitSettingsView(model: model)
            } else {
            if livePortrait.enabled {
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.circle.badge.sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(uiAccent)
                    Text(LT("Сейчас на экране включён Живой портрет"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    PillButton(
                        title: LT("Включить 3D Пикси"),
                        symbol: "cube.transparent",
                        active: true,
                        tint: uiAccent,
                        compact: true
                    ) {
                        livePortrait.enabled = false
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(uiAccent.opacity(0.11))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(uiAccent.opacity(0.32), lineWidth: 1)
                )
            }

            // Live 3D Hero Preview Card
            let activeCustom = customStore.activePet
            let heroTint = activeCustom.map { Color(hexString: $0.visor.eyeColor) } ?? model.eyeColor.swiftUIColor
            HStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [heroTint.opacity(0.28), .clear],
                                center: .center,
                                startRadius: 8,
                                endRadius: 62
                            )
                        )
                        .frame(width: 118, height: 118)
                    BotBodyFace(
                        size: 92,
                        mood: previewMood,
                        skin: model.skin,
                        eyeColor: model.eyeColor,
                        yaw: 16,
                        pitch: -5,
                        customPet: activeCustom,
                        hdrEnabled: model.hdrGlow,
                        hdrIntensity: model.hdrIntensity
                    )
                    .frame(width: 96, height: 96)
                    .offset(y: 5)
                }
                .contentShape(Circle())
                .dotsPointerHover()
                .onTapGesture { previewMoodIndex += 1 }
                .help(LT("Нажми, чтобы сменить эмоцию"))

                VStack(alignment: .leading, spacing: 9) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(activeCustom?.name ?? model.skin.title)
                            .font(.system(size: 15, weight: .semibold))
                        Text(activeCustom != nil
                             ? L("Кастомный скин • \(activeCustom!.ears.style.title) • Размер: \(ControlCenterModel.sizeNames[model.sizeIndex]) (\(Int(CompanionDelegate.sizes[model.sizeIndex])) pt)", "Custom skin • \(activeCustom!.ears.style.title) • Size: \(ControlCenterModel.sizeNames[model.sizeIndex]) (\(Int(CompanionDelegate.sizes[model.sizeIndex])) pt)")
                             : L("Глаза: \(model.eyeColor.title) • Размер: \(ControlCenterModel.sizeNames[model.sizeIndex]) (\(Int(CompanionDelegate.sizes[model.sizeIndex])) pt)", "Eyes: \(model.eyeColor.title) • Size: \(ControlCenterModel.sizeNames[model.sizeIndex]) (\(Int(CompanionDelegate.sizes[model.sizeIndex])) pt)"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        if activeCustom != nil {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(uiAccent)
                                    .frame(width: 8, height: 8)
                                    .shadow(color: uiAccent.opacity(0.85), radius: 3)
                                Text(LT("Тема окна из скина"))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.top, 1)
                        }
                    }

                    if let activeCustom {
                        HStack(spacing: 8) {
                            PillButton(title: LT("В Студию"), symbol: "wand.and.stars", active: true, tint: uiAccent, compact: true) {
                                studioSession = PetStudioSession(pet: activeCustom)
                            }
                            PillButton(title: LT("Базовый"), compact: true) {
                                customStore.select(id: nil)
                            }
                        }
                    } else {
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
                                    .dotsInteractiveHover(tint: color.swiftUIColor, cornerRadius: 8, scale: DotsHoverTokens.buttonScale)
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(uiAccent.opacity(0.28), lineWidth: 1)
            )

            SectionCard(title: LT("Скин корпуса и размер")) {
                VStack(spacing: 12) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(BotSkin.allCases, id: \.rawValue) { skin in
                            let isStockSelected = customStore.activePetId == nil && model.skin == skin
                            Button {
                                model.pickSkin(skin)
                            } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(skinPreviewGradient(skin))
                                        .frame(width: 22, height: 22)
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                                    Text(skin.title)
                                        .font(.system(size: 12.5, weight: isStockSelected ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if isStockSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(uiAccent)
                                    }
                                }
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(isStockSelected ? uiAccent.opacity(0.14) : Color.primary.opacity(0.04))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(isStockSelected ? uiAccent.opacity(0.6) : Color.primary.opacity(0.06), lineWidth: 1)
                                )
                                .dotsInteractiveHover(tint: uiAccent, cornerRadius: 9, scale: DotsHoverTokens.tileScale)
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
                                        .fill(model.sizeIndex == idx ? uiAccent.opacity(0.16) : Color.primary.opacity(0.045))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(model.sizeIndex == idx ? uiAccent.opacity(0.65) : Color.clear, lineWidth: 1)
                                )
                                .dotsInteractiveHover(tint: uiAccent, cornerRadius: 8, scale: DotsHoverTokens.buttonScale)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }

                    Divider().opacity(0.25)

                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(LT("HDR-режим (EDR)"))
                                    .font(.system(size: 12.5, weight: .medium))
                                HDRWarningBadge(context: .global3D)
                            }
                            Text(LT("На XDR-экранах глаза, акценты и блики металла светятся ярче белого; ночью приглушается"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { model.hdrGlow },
                            set: { enabled in
                                if enabled {
                                    hdrCancelTick &+= 1
                                    HDRWarningConfirm.confirmEnable(
                                        context: .global3D,
                                        onConfirm: { model.setHDRGlow(true) },
                                        onCancel: { hdrCancelTick &+= 1 }
                                    )
                                } else {
                                    model.setHDRGlow(false)
                                }
                            }
                        ))
                            .id("hdr-glow-\(hdrCancelTick)")
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(uiAccent)
                    }

                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(LT("HDR-метка непрочитанных"))
                                    .font(.system(size: 12.5, weight: .medium))
                                HDRWarningBadge(context: .unreadBadge)
                            }
                            Text(LT("Счётчик новых сообщений на Пикси светится в HDR ярче белого (работает отдельно от 3D HDR)"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { model.hdrUnreadBadge },
                            set: { enabled in
                                if enabled {
                                    hdrCancelTick &+= 1
                                    HDRWarningConfirm.confirmEnable(
                                        context: .unreadBadge,
                                        onConfirm: { model.setHDRUnreadBadge(true) },
                                        onCancel: { hdrCancelTick &+= 1 }
                                    )
                                } else {
                                    model.setHDRUnreadBadge(false)
                                }
                            }
                        ))
                            .id("hdr-unread-\(hdrCancelTick)")
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(uiAccent)
                    }

                    if model.hdrGlow || model.hdrUnreadBadge {
                        NestedOptionContainer {
                            HStack(alignment: .center, spacing: 10) {
                                Text(LT("Яркость HDR"))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Slider(
                                    value: Binding(get: { model.hdrIntensity }, set: { model.setHDRIntensity($0) }),
                                    in: 0.5...2.0,
                                    step: 0.05
                                )
                                .tint(uiAccent)
                                Text("\(Int((model.hdrIntensity * 100).rounded()))%")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, alignment: .trailing)
                            }
                        }
                    }
                }
            }

            SectionCard(
                title: LT("Конструктор и свои питомцы"),
                subtitle: LT("Создай своего питомца вручную или вставь JSON из ChatGPT / Claude / Gemini по подписке")
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    ChipFlowLayout(spacing: 8, lineSpacing: 8) {
                        PillButton(title: LT("Конструктор"), symbol: "wand.and.stars", active: true, tint: uiAccent, compact: true) {
                            studioSession = PetStudioSession(pet: customStore.activePet ?? CustomPetSpec.presets[0])
                        }
                        PillButton(title: promptCopied ? LT("Промпт скопирован!") : LT("Промпт для ИИ"), symbol: "sparkles", compact: true) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(CustomPetStore.aiPromptTemplate, forType: .string)
                            promptCopied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { promptCopied = false }
                        }
                        PillButton(title: LT("Вставить из буфера"), symbol: "doc.on.clipboard", compact: true) {
                            let raw = NSPasteboard.general.string(forType: .string) ?? ""
                            switch customStore.importFromJSONString(raw, activate: true) {
                            case .success(let spec):
                                importFeedback = L("Применён питомец «\(spec.name)»", "Applied pet \"\(spec.name)\"")
                            case .failure:
                                importFeedback = LT("В буфере не найден валидный pet.json")
                            }
                        }
                        if customStore.activePetId != nil {
                            PillButton(title: LT("Сбросить на базовый"), compact: true) {
                                customStore.select(id: nil)
                            }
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
                                HStack(spacing: 7) {
                                    CustomPetThumbnailView(pet: pet, size: 38)
                                    Text(pet.name)
                                        .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                                        .lineLimit(2)
                                        .minimumScaleFactor(0.9)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 2)
                                    HStack(spacing: 4) {
                                        CustomPetShareButton(pet: pet)
                                        DotsIconButton(symbol: "slider.horizontal.3", size: 22, iconSize: 10.5, helpText: LT("Настроить")) {
                                            studioSession = PetStudioSession(pet: pet)
                                        }
                                        DotsIconButton(symbol: "trash", tint: .red, size: 22, iconSize: 10.5, helpText: LT("Удалить")) {
                                            if confirmDestructive(
                                                title: L("Удалить «\(pet.name)»?", "Delete “\(pet.name)”?"),
                                                message: LT("Персонаж будет удалён безвозвратно."),
                                                confirmTitle: LT("Удалить")
                                            ) {
                                                customStore.delete(id: pet.id)
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isActive ? Color(hexString: pet.visor.eyeColor).opacity(0.16) : Color.primary.opacity(0.045))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(isActive ? Color(hexString: pet.visor.eyeColor).opacity(0.7) : Color.primary.opacity(0.08), lineWidth: 1)
                                )
                                .contentShape(Rectangle())
                                .dotsInteractiveHover(tint: Color(hexString: pet.visor.eyeColor), cornerRadius: 10)
                                .onTapGesture {
                                    customStore.select(id: pet.id)
                                }
                            }
                        }
                    } else {
                        Text(LT("Пока нет сохранённых питомцев — нажми «Конструктор» или импортируй JSON из ИИ."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .sheet(item: $studioSession) { session in
                PetStudioSheetView(initial: session.pet) {
                    studioSession = nil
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
            }
            }

            SectionCard(title: LT("Имя и отображение")) {
                VStack(spacing: 9) {
                    HStack(spacing: 8) {
                        Text(LT("Имя компаньона"))
                        Spacer()
                        TextField("Dots", text: Binding(
                            get: { model.companionName },
                            set: { model.setCompanionName($0) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                        if model.companionName != CompanionBranding.defaultName {
                            PillButton(title: LT("Сброс"), compact: true) {
                                model.setCompanionName(CompanionBranding.defaultName)
                            }
                        }
                    }
                    Divider().opacity(0.5)
                    HStack(spacing: 8) {
                        Text(L("Язык / Language", "Language / Язык"))
                        Spacer()
                        CompactSegmentedPicker(
                            options: AppLanguage.allCases,
                            titleFor: { $0.title },
                            selection: $loc.language
                        )
                    }
                    Divider().opacity(0.5)
                    SwitchRow(title: LT("Показывать иконку в Dock"), isOn: Binding(get: { model.dockIconEnabled }, set: { model.setDockIcon($0) }))
                    SwitchRow(title: LT("Иконка в строке меню"), isOn: Binding(get: { model.statusItemEnabled }, set: { model.setStatusItem($0) }))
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

struct PomodoroTabView: View {
    @ObservedObject var model: ControlCenterModel
    @Environment(\.colorScheme) private var colorScheme

    private var uiAccent: Color {
        model.uiAccent(for: colorScheme)
    }

    var body: some View {
        let p = model.pomodoro
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: LT("Помодоро"),
                subtitle: LT("Фокус-сессии, мини-визор у фигурки и раздельные звуки")
            )

            SectionCard(title: p.isActive ? L("\(p.phase.label) • Период \(max(1, p.currentPeriod)) из \(p.config.periods)", "\(p.phase.label) • Period \(max(1, p.currentPeriod)) of \(p.config.periods)") : LT("Готов к старту")) {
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
                            Text(p.isActive ? (p.paused ? LT("Пауза") : p.phase.shortLabel) : LT("Фокус"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 112, height: 112)

                    VStack(alignment: .leading, spacing: 11) {
                        ChipFlowLayout(spacing: 8, lineSpacing: 8) {
                            PillButton(
                                title: p.isActive ? LT("Стоп") : LT("Старт"),
                                symbol: p.isActive ? "stop.fill" : "play.fill",
                                active: true,
                                tint: p.isActive ? .red : uiAccent
                            ) {
                                model.togglePomodoro()
                            }

                            if p.isActive {
                                PillButton(title: p.paused ? LT("Продолжить") : LT("Пауза"), symbol: p.paused ? "play" : "pause") {
                                    p.togglePause()
                                }
                                PillButton(title: LT("Дальше"), symbol: "forward.end") {
                                    p.skipPhase()
                                }
                            }
                        }

                        SwitchRow(title: LT("Показывать мини-визор у фигурки"), isOn: Binding(
                            get: { p.config.showTimer },
                            set: { next in p.updateConfig { $0.showTimer = next } }
                        ))
                    }
                    Spacer()
                }
            }

            SectionCard(title: LT("Длительности и периоды")) {
                VStack(alignment: .leading, spacing: 10) {
                    presetRow(title: LT("Работа"), values: PomodoroConfig.workPresets, suffix: " \(LT("мин"))", current: p.config.workMinutes) { v in
                        p.updateConfig { $0.workMinutes = v }
                    }
                    presetRow(title: LT("Перерыв"), values: PomodoroConfig.breakPresets, suffix: " \(LT("мин"))", current: p.config.breakMinutes) { v in
                        p.updateConfig { $0.breakMinutes = v }
                    }
                    presetRow(title: LT("Периодов до отдыха"), values: PomodoroConfig.periodPresets, suffix: "", current: p.config.periods) { v in
                        p.updateConfig { $0.periods = v }
                    }
                    presetRow(title: LT("Большой перерыв"), values: PomodoroConfig.longBreakPresets, suffix: " \(LT("мин"))", current: p.config.longBreakMinutes) { v in
                        p.updateConfig { $0.longBreakMinutes = v }
                    }
                }
            }

            SectionCard(
                title: LT("Автоматизация фокуса"),
                subtitle: model.magSafeModuleEnabled ? LT("Связка Помодоро с «Не беспокоить» и MagSafe LED") : LT("Связка Помодоро с режимом «Не беспокоить»")
            ) {
                VStack(spacing: 10) {
                    SwitchRow(title: LT("Авто-DND во время фокуса (снимается на перерыве)"), isOn: Binding(
                        get: { model.pomodoroIntegration.autoDND },
                        set: { model.pomodoroIntegration.autoDND = $0 }
                    ))
                    if model.magSafeModuleEnabled {
                        SwitchRow(title: LT("Подсвечивать MagSafe LED по фазе Помодоро"), isOn: Binding(
                            get: { model.pomodoroIntegration.syncMagSafeLED },
                            set: { model.pomodoroIntegration.syncMagSafeLED = $0 }
                        ))
                        if model.pomodoroIntegration.syncMagSafeLED {
                            NestedOptionContainer {
                                VStack(spacing: 8) {
                                    HStack {
                                        Text(LT("LED во время фокуса")).font(.system(size: 12.5))
                                        Spacer()
                                        DotsDropdownPicker(
                                            options: MagSafeLEDMode.allCases.map(\.rawValue),
                                            selection: Binding(
                                                get: { model.pomodoroIntegration.workLEDMode },
                                                set: { model.pomodoroIntegration.workLEDMode = $0 }
                                            ),
                                            titleFor: { raw in MagSafeLEDMode(rawValue: raw)?.title ?? raw },
                                            minWidth: 150
                                        )
                                    }
                                    HStack {
                                        Text(LT("LED во время перерыва")).font(.system(size: 12.5))
                                        Spacer()
                                        DotsDropdownPicker(
                                            options: MagSafeLEDMode.allCases.map(\.rawValue),
                                            selection: Binding(
                                                get: { model.pomodoroIntegration.breakLEDMode },
                                                set: { model.pomodoroIntegration.breakLEDMode = $0 }
                                            ),
                                            titleFor: { raw in MagSafeLEDMode(rawValue: raw)?.title ?? raw },
                                            minWidth: 150
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            SectionCard(title: LT("Звуки переходов")) {
                VStack(spacing: 10) {
                    HStack {
                        Text(LT("Звук начала работы")).font(.system(size: 12.5))
                        Spacer()
                        DotsDropdownPicker(
                            options: CardChime.allCases,
                            selection: Binding(
                                get: { p.config.workSound },
                                set: { next in p.updateConfig { $0.workSound = next }; model.previewSound(next) }
                            ),
                            titleFor: { $0.title },
                            minWidth: 140
                        )
                    }
                    HStack {
                        Text(LT("Звук перерыва")).font(.system(size: 12.5))
                        Spacer()
                        DotsDropdownPicker(
                            options: CardChime.allCases,
                            selection: Binding(
                                get: { p.config.breakSound },
                                set: { next in p.updateConfig { $0.breakSound = next }; model.previewSound(next) }
                            ),
                            titleFor: { $0.title },
                            minWidth: 140
                        )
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
                    PillButton(title: "\(v)\(suffix)", active: current == v, tint: uiAccent, compact: true) {
                        onPick(v)
                    }
                }
            }
        }
    }
}
