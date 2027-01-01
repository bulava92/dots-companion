import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Live Portrait Settings Tab

struct LivePortraitSettingsView: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var store = LivePortraitStore.shared
    @ObservedObject private var loc = AppLocalization.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var hdrCancelTick: Int = 0

    private var uiAccent: Color {
        model.uiAccent(for: colorScheme)
    }

    private var heroThumb: NSImage? {
        guard let entry = store.activeEntry else { return nil }
        return store.thumbnailImage(for: entry)
    }

    private static let testReactions: [(LivePortraitReaction, String)] = [
        (.smile, "face.smiling"),
        (.coySmile, "sparkles"),
        (.kiss, "mouth"),
        (.airKiss, "heart.fill"),
        (.wink, "eye"),
        (.talk, "waveform"),
        (.sly, "theatermasks"),
        (.pout, "cloud.rain"),
        (.flustered, "heart"),
        (.skeptical, "eyebrow"),
        (.stifledLaugh, "face.smiling.inverse"),
        (.surprised, "exclamationmark"),
        (.shySmile, "sun.haze"),
        (.curious, "questionmark"),
        (.dreamy, "moon.stars"),
        (.winkRight, "eye.fill"),
        (.eyeRoll, "eyes"),
        (.thinking, "brain.head.profile"),
        (.laugh, "face.smiling.fill"),
        (.sleepy, "zzz"),
        (.stern, "minus.circle"),
        (.angry, "flame"),
        (.smirk, "theatermask.and.paintbrush"),
        (.annoyed, "bolt.slash"),
        (.plead, "hands.sparkles"),
        (.awe, "sparkles.tv"),
        (.bored, "clock"),
        (.nod, "checkmark.circle"),
        (.shakeHead, "xmark.circle"),
        (.sigh, "wind"),
        (.sad, "heart.slash"),
        (.sneeze, "allergens"),
        (.sultry, "moon.haze"),
        (.headTilt, "face.smiling.inverse"),
        (.tease, "sparkles.rectangle.stack")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            heroCard

            if let err = store.lastError, !err.isEmpty {
                errorBanner(err)
            }

            if store.isActiveOnScreen {
                reactionsCard
            }

            galleryCard
            if let entry = store.activeEntry, let image = heroThumb {
                LivePortraitFilterCard(image: image, colors: store.colors(for: entry.id), accent: uiAccent)
            }
            frameAndSizeCard
            behaviorCard
            modelsAndCacheCard
        }
    }

    // MARK: - Hero Card

    private var heroCard: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [uiAccent.opacity(0.32), .clear],
                            center: .center,
                            startRadius: 8,
                            endRadius: 58
                        )
                    )
                    .frame(width: 110, height: 110)

                if let img = heroThumb, let entry = store.activeEntry {
                    PortraitColorPreview(image: img, colors: store.colors(for: entry.id))
                        .frame(width: 88, height: 88)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(uiAccent.opacity(store.isActiveOnScreen ? 0.85 : 0.35), lineWidth: 2)
                        )
                        .shadow(color: uiAccent.opacity(0.28), radius: 10)
                } else {
                    Circle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 88, height: 88)
                        .overlay(
                            Image(systemName: "person.crop.circle.badge.sparkles")
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(uiAccent.opacity(0.85))
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                        )
                }

                if store.isBaking || store.isLoadingPack {
                    Circle()
                        .fill(Color.black.opacity(0.45))
                        .frame(width: 88, height: 88)
                        .overlay {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(store.activeEntry?.name ?? LT("Живой портрет"))
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)

                        statusPill
                    }

                    Text(heroSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if store.isBaking {
                    VStack(alignment: .leading, spacing: 5) {
                        ProgressView(value: store.bakeProgress, total: 1.0)
                            .tint(uiAccent)
                        HStack {
                            Text(store.bakeStatusText.isEmpty ? LT("Запекание портрета...") : store.bakeStatusText)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(store.bakeProgress * 100))%")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(uiAccent)
                        }
                    }
                    .padding(.top, 2)
                } else {
                    HStack(spacing: 8) {
                        if store.activeEntry != nil {
                            if store.enabled {
                                PillButton(
                                    title: LT("Вернуть 3D Пикси"),
                                    symbol: "cube.transparent",
                                    active: false,
                                    tint: uiAccent,
                                    compact: true
                                ) {
                                    store.enabled = false
                                }
                            } else {
                                PillButton(
                                    title: LT("Показать на экране"),
                                    symbol: "sparkles",
                                    active: true,
                                    tint: uiAccent,
                                    compact: true
                                ) {
                                    store.enabled = true
                                }
                            }
                        }

                        PillButton(
                            title: LT("Выбрать фото…"),
                            symbol: "photo.badge.plus",
                            active: store.activeEntry == nil,
                            tint: uiAccent,
                            compact: true
                        ) {
                            choosePhotoAndBake()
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
                .strokeBorder(uiAccent.opacity(store.isActiveOnScreen ? 0.38 : 0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var statusPill: some View {
        let (label, color): (String, Color) = {
            if store.isBaking { return (LT("Генерация"), .orange) }
            if store.isLoadingPack { return (LT("Загрузка…"), .orange) }
            if store.isActiveOnScreen { return (LT("На экране · 120 Hz"), .green) }
            if store.activeEntry != nil { return (LT("Готов"), .secondary) }
            return (LT("Не выбран"), .secondary)
        }()
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color == .secondary ? .secondary : color)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(color.opacity(0.14)))
    }

    private var heroSubtitle: String {
        if let entry = store.activeEntry {
            let mb = max(1, Int(round(Double(entry.packSizeBytes) / (1024 * 1024))))
            let codec = entry.isASTC ? "ASTC 4×4" : "RGBA8"
            return L(
                "\(store.frameStyle.title) • \(Int(store.portraitSize)) pt • \(codec) (\(mb) MB)",
                "\(store.frameStyle.title) • \(Int(store.portraitSize)) pt • \(codec) (\(mb) MB)"
            )
        }
        return LT("Загрузи любой портрет — соберётся живой 120 Hz компаньон с эмоциями, физикой волос и Lip-Sync")
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                store.lastError = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.orange.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Quick Emotion Test

    private var needsReactionRebake: Bool {
        guard let pack = store.loadedPack,
              let entry = store.activeEntry,
              store.cachedSourcePath(for: entry) != nil else { return false }
        return pack.reactionStream.cycleCount != LivePortraitLayout.cycles.count
    }

    private func reactionAvailable(_ reaction: LivePortraitReaction) -> Bool {
        guard reaction != .talk, let pack = store.loadedPack else { return true }
        guard let idx = LivePortraitLayout.cycles.firstIndex(of: reaction) else { return true }
        return pack.reactionStream.supportsCycle(idx)
    }

    private var reactionsCard: some View {
        SectionCard(
            title: LT("Проверить эмоции"),
            subtitle: needsReactionRebake
                ? LT("Для новых эмоций обнови текущий портрет")
                : LT("Мгновенная реакция прямо на экране"),
            trailing: needsReactionRebake ? AnyView(
                PillButton(
                    title: LT("Обновить эмоции"),
                    symbol: "arrow.clockwise",
                    active: true,
                    tint: uiAccent,
                    compact: true
                ) {
                    if let id = store.activeEntry?.id {
                        store.rebakePortrait(id: id)
                    }
                }
                .disabled(store.isBaking)
            ) : nil
        ) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 144), spacing: 7)],
                spacing: 7
            ) {
                ForEach(Self.testReactions, id: \.0.rawValue) { reaction, symbol in
                    let available = reactionAvailable(reaction)
                    PillButton(
                        title: reaction.title,
                        symbol: symbol,
                        active: false,
                        tint: uiAccent,
                        compact: true,
                        fullWidth: true
                    ) {
                        store.triggerReaction(reaction)
                    }
                    .minimumScaleFactor(0.8)
                    .opacity(available ? 1.0 : 0.45)
                    .disabled(!available)
                    .help(available ? "" : LT("Нажми «Обновить эмоции», чтобы запечь в этот портрет"))
                }
            }
        }
    }

    // MARK: - Gallery

    private var galleryCard: some View {
        SectionCard(
            title: LT("Галерея портретов"),
            subtitle: store.entries.isEmpty
                ? LT("Пока пусто — добавь первое фото, и оно сохранится локально")
                : L("Готовые паки на диске (\(store.entries.count)) — переключение мгновенное",
                    "Ready packs on disk (\(store.entries.count)) — instant switching"),
            trailing: AnyView(
                PillButton(
                    title: LT("Добавить"),
                    symbol: "plus",
                    active: false,
                    tint: uiAccent,
                    compact: true
                ) {
                    choosePhotoAndBake()
                }
                .disabled(store.isBaking)
            )
        ) {
            if store.entries.isEmpty {
                Text(LT("Лучше всего работают портреты по плечи или грудь с хорошим светом и взглядом примерно в камеру."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 7) {
                    ForEach(store.entries) { entry in
                        portraitRow(entry)
                    }
                }
            }
        }
    }

    private func portraitRow(_ entry: LivePortraitEntry) -> some View {
        let isSelected = store.activeEntry?.id == entry.id
        let isOnScreen = isSelected && store.enabled
        let mb = max(1, Int(round(Double(entry.packSizeBytes) / (1024 * 1024))))
        return HStack(spacing: 11) {
            if let thumb = store.thumbnailImage(for: entry) {
                PortraitColorPreview(image: thumb, colors: store.colors(for: entry.id))
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(isOnScreen ? uiAccent : Color.white.opacity(0.22), lineWidth: isOnScreen ? 1.8 : 1)
                    )
            } else {
                Circle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 40, height: 40)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                Text("\(entry.isASTC ? "ASTC 4×4" : "RGBA8") · \(mb) MB")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 6)

            if isOnScreen {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(uiAccent)
            } else {
                PillButton(
                    title: LT("Включить"),
                    active: false,
                    tint: uiAccent,
                    compact: true
                ) {
                    store.selectPortrait(id: entry.id, activate: true)
                }
                .disabled(store.isBaking)
            }

            if store.cachedSourcePath(for: entry) != nil {
                Button {
                    store.rebakePortrait(id: entry.id)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plain)
                .help(LT("Перепечь портрет"))
                .disabled(store.isBaking)
            }

            Button {
                if confirmDestructive(
                    title: L("Удалить портрет «\(entry.name)»?", "Delete portrait “\(entry.name)”?"),
                    message: LT("Запечённый пак будет удалён с диска. Чтобы вернуть портрет, его придётся создать заново из фото."),
                    confirmTitle: LT("Удалить")
                ) {
                    store.deletePortrait(id: entry.id)
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .help(LT("Удалить портрет из кэша"))
            .disabled(store.isBaking)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isOnScreen ? uiAccent.opacity(0.14) : Color.primary.opacity(0.038))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isOnScreen ? uiAccent.opacity(0.55) : Color.primary.opacity(0.06), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture {
            guard !store.isBaking else { return }
            store.selectPortrait(id: entry.id, activate: true)
        }
    }

    // MARK: - Frame & Size

    private var frameAndSizeCard: some View {
        SectionCard(title: LT("Оформление и размер")) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LT("Стиль рамки"))
                            .font(.system(size: 12.5, weight: .medium))
                        Text(LT("Медальон или карточка со скруглением"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    CompactSegmentedPicker(
                        options: LivePortraitFrameStyle.allCases,
                        titleFor: { $0.title },
                        selection: $store.frameStyle
                    )
                }

                HStack(spacing: 5) {
                    ForEach(0..<LivePortraitStore.portraitSizes.count, id: \.self) { idx in
                        let sz = LivePortraitStore.portraitSizes[idx]
                        let isSelected = abs(store.portraitSize - sz) < 0.5
                        Button {
                            store.portraitSize = sz
                        } label: {
                            VStack(spacing: 2) {
                                Text(LivePortraitStore.portraitSizeNames[idx])
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.78)
                                Text("\(Int(sz)) pt")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 3)
                            .padding(.vertical, 6.5)
                            .frame(maxWidth: .infinity)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? uiAccent.opacity(0.16) : Color.primary.opacity(0.045))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(isSelected ? uiAccent.opacity(0.65) : Color.clear, lineWidth: 1)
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
                            Text(LT("HDR-портрет (EDR)"))
                                .font(.system(size: 12.5, weight: .medium))
                            HDRWarningBadge(context: .global3D)
                        }
                        Text(LT("Светлые блики на портрете и свечение рамки выходят в HDR выше обычного белого"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { store.hdrEnabled },
                        set: { enabled in
                            if enabled {
                                hdrCancelTick &+= 1
                                HDRWarningConfirm.confirmEnable(
                                    context: .global3D,
                                    onConfirm: { store.hdrEnabled = true },
                                    onCancel: { hdrCancelTick &+= 1 }
                                )
                            } else {
                                store.hdrEnabled = false
                            }
                        }
                    ))
                    .id("lp-hdr-portrait-\(hdrCancelTick)")
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(uiAccent)
                }

                if store.hdrEnabled {
                    NestedOptionContainer {
                        VStack(spacing: 8) {
                            HStack(alignment: .center, spacing: 10) {
                                Text(LT("Хайлайты портрета"))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 132, alignment: .leading)
                                Slider(value: $store.hdrHighlights, in: 0.0...2.0, step: 0.05)
                                    .tint(uiAccent)
                                Text("\(Int((store.hdrHighlights * 100).rounded()))%")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, alignment: .trailing)
                            }
                            HStack(alignment: .center, spacing: 10) {
                                Text(LT("Свечение рамки"))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 132, alignment: .leading)
                                Slider(value: $store.hdrFrameGlow, in: 0.0...2.0, step: 0.05)
                                    .tint(uiAccent)
                                Text("\(Int((store.hdrFrameGlow * 100).rounded()))%")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 40, alignment: .trailing)
                            }
                        }
                    }
                }

                Divider().opacity(0.25)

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
                    .id("lp-hdr-unread-\(hdrCancelTick)")
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(uiAccent)
                }

                if model.hdrUnreadBadge {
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
    }

    // MARK: - Behavior

    private var behaviorCard: some View {
        SectionCard(title: LT("Живость и озвучка")) {
            VStack(spacing: 10) {
                SwitchRow(
                    title: LT("Холостые эмоции"),
                    subtitle: LT("Периодические улыбки, подмигивания, чмок и воздушные поцелуи в покое"),
                    isOn: $store.idleEmotionsEnabled
                )
                Divider().opacity(0.25)
                SwitchRow(
                    title: LT("Физика волос"),
                    subtitle: LT("Мягкая инерция прядей при поворотах головы и резких движениях курсора"),
                    isOn: $store.hairPhysicsEnabled
                )
                if MacMotionSensor.isHardwareAvailable {
                    Divider().opacity(0.25)
                    SwitchRow(
                        title: LT("Датчик положения Mac"),
                        subtitle: LT("Живой 3D-параллакс, физика волос и реакции при наклоне крышки или корпуса"),
                        isOn: $store.motionSensorEnabled
                    )
                }
                Divider().opacity(0.25)
                SwitchRow(
                    title: LT("Синхронизация губ с озвучкой (Lip-Sync)"),
                    subtitle: LT("Рот открывается в такт голосу ElevenLabs, OpenAI, Gemini, DeepSeek и macOS"),
                    isOn: $store.lipSyncEnabled
                )
                if store.lipSyncEnabled && store.speechModelsAvailable {
                    Divider().opacity(0.25)
                    SwitchRow(
                        title: L("Экономичная артикуляция", "Low-power lip sync"),
                        subtitle: L("Готовые позы губ из портрета. Выключи для генерации через Ditto.",
                                    "Use the portrait’s saved mouth poses. Turn off to render with Ditto."),
                        isOn: $store.bakedLips
                    )
                }
                Divider().opacity(0.25)
                SwitchRow(
                    title: LT("Тема окон из палитры портрета"),
                    subtitle: LT("Подбирает акцент интерфейса под светлую окантовку активного портрета"),
                    isOn: $store.themeFromPortrait
                )
            }
        }
    }

    // MARK: - Models & Cache

    private var modelsAndCacheCard: some View {
        let modelMB = max(0, Int(round(Double(store.modelsSizeBytes) / (1024 * 1024))))
        let speechMB = max(0, Int(round(Double(store.speechModelsSizeBytes) / (1024 * 1024))))
        let cacheMB = max(0, Int(round(Double(store.totalCacheBytes) / (1024 * 1024))))
        return SectionCard(title: LT("Локальные модели и кэш")) {
            VStack(alignment: .leading, spacing: 10) {
                modelPackRow(
                    pack: .base,
                    installed: store.modelsAvailable,
                    installedMB: modelMB,
                    title: store.modelsAvailable
                        ? L("LivePortrait CoreML · \(modelMB) MB", "LivePortrait CoreML · \(modelMB) MB")
                        : L("LivePortrait CoreML · ~\(LivePortraitModelPack.base.approxMB) MB", "LivePortrait CoreML · ~\(LivePortraitModelPack.base.approxMB) MB"),
                    subtitle: store.modelsAvailable
                        ? L("Установлены · создание новых портретов из фото", "Installed · baking new portraits from photos")
                        : L("Нужны для создания новых живых портретов из фото", "Required to bake new live portraits from photos"),
                    dotColor: store.modelsAvailable ? .green : .orange
                )

                Divider().opacity(0.25)

                modelPackRow(
                    pack: .speech,
                    installed: store.speechModelsAvailable,
                    installedMB: speechMB,
                    title: store.speechModelsAvailable
                        ? L("Ditto Speech CoreML · \(speechMB) MB", "Ditto Speech CoreML · \(speechMB) MB")
                        : L("Ditto Speech CoreML · ~\(LivePortraitModelPack.speech.approxMB) MB", "Ditto Speech CoreML · ~\(LivePortraitModelPack.speech.approxMB) MB"),
                    subtitle: store.speechModelsAvailable
                        ? L("Установлены · живая речь (+0 MB RAM в простое)", "Installed · live speech (+0 MB idle RAM)")
                        : L("Опционально · нейросетевая артикуляция речи", "Optional · neural speech lip-sync"),
                    dotColor: store.speechModelsAvailable ? .green : .secondary
                )

                Divider().opacity(0.25)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Кэш портретов: \(cacheMB) MB", "Portrait cache: \(cacheMB) MB"))
                            .font(.system(size: 12, weight: .medium))
                        Text(LT("Сжатие ASTC 4×4 экономит до 4× памяти GPU и диска; при переключении на 3D Пикси VRAM освобождается"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    PillButton(
                        title: LT("Проверить"),
                        symbol: "arrow.clockwise",
                        compact: true
                    ) {
                        store.refreshModelsStatus()
                    }
                    if store.entries.count > 1 {
                        PillButton(
                            title: LT("Очистить лишние"),
                            symbol: "trash",
                            compact: true
                        ) {
                            if confirmDestructive(
                                title: LT("Удалить неактивные портреты?"),
                                message: LT("Останется только выбранный портрет. Остальные паки будут удалены с диска."),
                                confirmTitle: LT("Удалить")
                            ) {
                                store.clearUnusedCache()
                            }
                        }
                        .disabled(store.isBaking)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func modelPackRow(
        pack: LivePortraitModelPack,
        installed: Bool,
        installedMB: Int,
        title: String,
        subtitle: String,
        dotColor: Color
    ) -> some View {
        let isThisInstalling = store.installingPack == pack
        let busyOther = (store.installingPack != nil && !isThisInstalling) || store.isBaking
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Circle()
                    .fill(isThisInstalling ? Color.orange : dotColor)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                    Text(isThisInstalling ? store.modelInstallStatus : subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isThisInstalling {
                    if !store.isExtractingModelPack {
                        PillButton(
                            title: L("Отмена", "Cancel"),
                            symbol: "xmark",
                            compact: true
                        ) {
                            store.cancelModelInstall()
                        }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } else if installed {
                    PillButton(
                        title: L("Удалить", "Remove"),
                        symbol: "trash",
                        compact: true
                    ) {
                        confirmUninstall(pack: pack, sizeMB: installedMB)
                    }
                    .disabled(busyOther)
                } else {
                    PillButton(
                        title: L("Установить", "Install"),
                        symbol: "arrow.down.circle",
                        active: true,
                        tint: uiAccent,
                        compact: true
                    ) {
                        store.installModelPack(pack)
                    }
                    .disabled(busyOther)
                }
            }
            if isThisInstalling {
                ProgressView(value: store.modelInstallProgress, total: 1.0)
                    .tint(uiAccent)
            }
        }
    }

    private func confirmUninstall(pack: LivePortraitModelPack, sizeMB: Int) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        let name = pack == .base ? "LivePortrait CoreML" : "Ditto Speech CoreML"
        alert.messageText = L("Удалить модели \(name)?", "Remove \(name) models?")
        alert.informativeText = pack == .base
            ? L("Освободится ~\(sizeMB) MB на диске. Уже готовые портреты продолжат работать, но для создания новых потребуется снова установить модели.",
                "Frees ~\(sizeMB) MB on disk. Already baked portraits will keep working, but creating new ones will require reinstalling the models.")
            : L("Освободится ~\(sizeMB) MB на диске. Портрет продолжит работать с базовым Lip-Sync.",
                "Frees ~\(sizeMB) MB on disk. The portrait will keep working with basic Lip-Sync.")
        alert.addButton(withTitle: L("Удалить", "Remove"))
        alert.addButton(withTitle: L("Отмена", "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            store.uninstallModelPack(pack)
        }
    }

    // MARK: - Photo Picker

    private func choosePhotoAndBake() {
        let panel = NSOpenPanel()
        panel.title = LT("Выбери портретное фото")
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        // The companion windows sit above floating panels; keep the picker in front of them.
        panel.level = .modalPanel
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            DispatchQueue.main.async {
                store.bakeNewPortrait(from: url, activateOnComplete: true)
            }
        }
    }
}

private struct PortraitColorPreview: View {
    let image: NSImage
    @ObservedObject var colors: LivePortraitColors

    var body: some View {
        Image(nsImage: colors.preview(.original, on: image)).resizable().scaledToFill()
            .overlay {
                if colors.filter != .original {
                    Image(nsImage: colors.preview(colors.filter, on: image))
                        .resizable().scaledToFill().opacity(colors.strength)
                }
            }
    }
}

struct LivePortraitFilterCard: View {
    let image: NSImage
    @ObservedObject var colors: LivePortraitColors
    let accent: Color

    var body: some View {
        SectionCard(title: L("Цвет портрета", "Portrait color")) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(LivePortraitFilter.allCases, id: \.self) { style in
                    let selected = colors.filter == style
                    Button {
                        colors.filter = style
                    } label: {
                        VStack(spacing: 5) {
                            Color.clear.frame(height: 70)
                                .overlay {
                                    if selected {
                                        PortraitColorPreview(image: image, colors: colors)
                                    } else {
                                        Image(nsImage: colors.preview(style, on: image)).resizable().scaledToFill()
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(selected ? accent : .primary.opacity(0.10), lineWidth: selected ? 2.5 : 1)
                                }
                                .overlay(alignment: .bottomTrailing) {
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, accent)
                                            .font(.system(size: 15, weight: .bold))
                                            .shadow(radius: 2).padding(5)
                                    }
                                }
                            Text(style.title)
                                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(style.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            HStack(spacing: 10) {
                Text(L("Интенсивность", "Intensity")).font(.system(size: 12, weight: .medium))
                Slider(value: colors.filter == .original ? .constant(0) : $colors.strength, in: 0...1)
                    .tint(accent)
                    .accessibilityLabel(L("Интенсивность фильтра", "Filter intensity"))
                Text(colors.filter == .original ? "0%" : "\(Int((colors.strength * 100).rounded()))%")
                    .font(.system(size: 11).monospacedDigit())
                    .frame(width: 38, alignment: .trailing)
            }
            .disabled(colors.filter == .original)
            Divider()
            HStack(spacing: 8) {
                Text(L("Коррекция", "Adjustments")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    colors.adjustments = .automatic(in: image)
                } label: {
                    Label(L("Авто", "Auto"), systemImage: "wand.and.stars")
                }
                .help(L("Подобрать значения по исходному портрету", "Set adjustments from the original portrait"))
                Button(L("Сбросить", "Reset")) {
                    colors.adjustments = LivePortraitAdjustments()
                }
                .disabled(colors.adjustments == LivePortraitAdjustments())
                .help(L("Сбросить коррекцию, сохранив фильтр", "Reset adjustments and keep the filter"))
            }
            .controlSize(.small)
            VStack(spacing: 7) {
                adjustment(L("Яркость", "Brightness"), "sun.max", $colors.adjustments.brightness)
                adjustment(L("Контраст", "Contrast"), "circle.lefthalf.filled", $colors.adjustments.contrast)
                adjustment(L("Насыщенность", "Saturation"), "drop", $colors.adjustments.saturation)
                adjustment(L("Красочность", "Vibrance"), "sparkles", $colors.adjustments.vibrance)
                adjustment(L("Температура", "Temperature"), "thermometer.medium", $colors.adjustments.temperature)
            }
        }
    }

    private func adjustment(_ title: String, _ icon: String, _ value: Binding<Double>) -> some View {
        let number = Int(value.wrappedValue.rounded())
        return HStack(spacing: 8) {
            Image(systemName: icon).frame(width: 16).foregroundStyle(.secondary)
            Text(title).frame(width: 94, alignment: .leading)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.rounded() }),
                   in: -100...100)
                .tint(accent)
                .accessibilityLabel(title)
                .accessibilityValue(String(number))
            Button {
                value.wrappedValue = 0
            } label: {
                Text(number > 0 ? "+\(number)" : String(number))
                    .monospacedDigit()
                    .frame(width: 38, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(number == 0 ? Color.secondary : accent)
            .help(L("Вернуть к нулю", "Reset to zero"))
            .accessibilityLabel(L("Сбросить", "Reset") + " " + title)
        }
        .font(.system(size: 12, weight: .medium))
    }
}
