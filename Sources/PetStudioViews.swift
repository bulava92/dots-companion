import AppKit
import SwiftUI

private enum StudioTab: String, CaseIterable, Identifiable {
    case form
    case material
    case eyes
    case parts

    var id: String { rawValue }
    var title: String {
        switch self {
        case .form: return LT("Силуэт")
        case .material: return LT("Материал")
        case .eyes: return LT("Глаза")
        case .parts: return LT("Детали")
        }
    }
}

struct PetStudioSheetView: View {
    @ObservedObject var store = CustomPetStore.shared
    @ObservedObject private var loc = AppLocalization.shared
    let onClose: () -> Void

    @State private var draft: CustomPetSpec
    @State private var isEditingExisting: Bool
    @State private var originalName: String
    @State private var bodyColor: Color
    @State private var trimColor: Color
    @State private var eyeColor: Color
    @State private var glowColor: Color
    @State private var sheenColor: Color
    @State private var earInnerColor: Color
    @State private var useCustomEarInner: Bool
    @State private var foreheadColor: Color
    @State private var outfitColor: Color
    @State private var outfitAccentColor: Color
    @State private var studioTab: StudioTab = .form
    @State private var yawAngle: Double = 16
    @State private var pitchAngle: Double = -5
    @State private var dragStartYaw: Double = 16
    @State private var dragStartPitch: Double = -5
    @State private var moodIdx: Int = 0
    @State private var copiedJSON = false
    @State private var pasteFeedback: (text: String, isError: Bool)? = nil
    @State private var pasteToken = UUID()
    @State private var eyeHdrCancelTick = 0

    private static var finishPresets: [(title: String, metal: Double, rough: Double, opacity: Double, irid: Double, coat: Double, sheen: Double)] {
        [
            (LT("Перламутр"), 0.04, 0.26, 1.0, 0.88, 0.75, 0.45),
            (LT("Керамика"), 0.06, 0.44, 1.0, 0.0, 0.15, 0.0),
            (LT("Металл"), 0.78, 0.24, 1.0, 0.0, 0.25, 0.0),
            (LT("Глянец"), 0.18, 0.14, 1.0, 0.0, 0.85, 0.0),
            (LT("Стекло"), 0.14, 0.16, 0.56, 0.0, 0.92, 0.0)
        ]
    }

    private static var colorSwatches: [(name: String, body: String, trim: String, eye: String, glow: String)] {
        [
            (LT("Кибер"), "#191726", "#ff4fd8", "#ff85eb", "#ff2ec4"),
            (LT("Сакура"), "#f2dfe8", "#ff8ab8", "#ff9ed0", "#ff5ca8"),
            (LT("Лёд"), "#121b2b", "#6be5ff", "#9ef6ff", "#38d9ff"),
            (LT("Мята"), "#11191d", "#42f5c5", "#75ffe0", "#1be8b8"),
            (LT("Золото"), "#221b16", "#f7c459", "#ffe08a", "#ffaa22"),
            (LT("Индиго"), "#181529", "#9d7aff", "#c8b3ff", "#7b4dff")
        ]
    }

    init(initial: CustomPetSpec? = nil, onClose: @escaping () -> Void) {
        let base = initial ?? CustomPetSpec.presets[0]
        let existing = CustomPetStore.shared.pets.contains(where: { $0.id == base.id })
        self._draft = State(initialValue: base)
        self._isEditingExisting = State(initialValue: existing)
        self._originalName = State(initialValue: base.name)
        self._bodyColor = State(initialValue: Color(hexString: base.body.color))
        self._trimColor = State(initialValue: Color(hexString: base.body.trimColor))
        self._eyeColor = State(initialValue: Color(hexString: base.visor.eyeColor))
        self._glowColor = State(initialValue: Color(hexString: base.visor.eyeGlow))
        self._sheenColor = State(initialValue: Color(hexString: base.body.sheenColor ?? "#e6d4ff"))
        self._earInnerColor = State(initialValue: Color(hexString: base.ears.innerColor ?? base.body.trimColor))
        self._useCustomEarInner = State(initialValue: base.ears.innerColor != nil)
        self._foreheadColor = State(initialValue: Color(hexString: base.forehead?.color ?? "#f0f3fa"))
        self._outfitColor = State(initialValue: Color(hexString: base.outfit?.color ?? "#c299e6"))
        self._outfitAccentColor = State(initialValue: Color(hexString: base.outfit?.accentColor ?? "#f0f3fa"))
        self.onClose = onClose
    }

    private var previewMood: VisorMood {
        switch moodIdx {
        case 1: return .happy(0.9)
        case 2: return .wink(1.0)
        case 3: return .heart(1.0)
        case 4: return .neutral(blink: 0.95, lookX: 0, lookY: 0.2, sly: 0.1)
        default: return .neutral(blink: 0, lookX: 0.12, lookY: -0.04, sly: 0.3)
        }
    }

    private var supportsInnerEarColor: Bool {
        switch draft.ears.style {
        case .cat, .bunny, .fox, .bear: return true
        default: return false
        }
    }

    private func syncColorsIntoDraft() {
        draft.body.color = NSColor(bodyColor).hexString
        draft.body.trimColor = NSColor(trimColor).hexString
        draft.visor.eyeColor = NSColor(eyeColor).hexString
        draft.visor.eyeGlow = NSColor(glowColor).hexString
        if draft.body.sheen > 0.01 || draft.body.iridescence > 0.01 {
            draft.body.sheenColor = NSColor(sheenColor).hexString
        } else {
            draft.body.sheenColor = nil
        }
        draft.ears.innerColor = useCustomEarInner ? NSColor(earInnerColor).hexString : nil
        if var fh = draft.forehead, fh.style != .none {
            fh.color = NSColor(foreheadColor).hexString
            draft.forehead = fh
        }
        if var out = draft.outfit, out.style != .none {
            out.color = NSColor(outfitColor).hexString
            out.accentColor = NSColor(outfitAccentColor).hexString
            draft.outfit = out
        }
    }

    private func applySpec(_ p: CustomPetSpec, asNewTemplate: Bool = true) {
        var next = p
        if asNewTemplate && !isEditingExisting {
            next.id = "\(p.id)-\(Int.random(in: 100...999))"
        } else if asNewTemplate {
            next.id = draft.id
        }
        draft = next
        bodyColor = Color(hexString: p.body.color)
        trimColor = Color(hexString: p.body.trimColor)
        eyeColor = Color(hexString: p.visor.eyeColor)
        glowColor = Color(hexString: p.visor.eyeGlow)
        sheenColor = Color(hexString: p.body.sheenColor ?? "#e6d4ff")
        useCustomEarInner = p.ears.innerColor != nil
        earInnerColor = Color(hexString: p.ears.innerColor ?? p.body.trimColor)
        foreheadColor = Color(hexString: p.forehead?.color ?? "#f0f3fa")
        outfitColor = Color(hexString: p.outfit?.color ?? "#c299e6")
        outfitAccentColor = Color(hexString: p.outfit?.accentColor ?? "#f0f3fa")
    }

    private func toggleAccessory(_ acc: CustomAccessoryStyle) {
        if acc == .none {
            draft.accessory = .none
            draft.accessories = nil
            return
        }
        var current = draft.effectiveAccessories
        if let idx = current.firstIndex(of: acc) {
            current.remove(at: idx)
        } else {
            current.append(acc)
        }
        draft.accessory = current.first ?? .none
        draft.accessories = current.count > 1 ? current : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(eyeColor)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(LT("Студия питомца"))
                                .font(.system(size: 15, weight: .bold))
                            if let partsCount = draft.parts?.count, partsCount > 0 {
                                HStack(spacing: 4) {
                                    Image(systemName: "cube.fill")
                                        .font(.system(size: 9.5))
                                    Text("\(LT("3D-детали")): \(partsCount)")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundStyle(eyeColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(eyeColor.opacity(0.18)))
                                .overlay(Capsule().strokeBorder(eyeColor.opacity(0.45), lineWidth: 0.8))
                            }
                        }
                        Text(LT("Потяни 3D-модель, чтобы покрутить со всех сторон"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                PillButton(title: LT("Случайный"), symbol: "dice.fill", compact: true) {
                    applySpec(CustomPetSpec.random())
                }
                PillButton(title: LT("Закрыть"), compact: true) {
                    onClose()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)

            Divider().opacity(0.35)

            // Main 2-column studio
            HStack(spacing: 0) {
                // LEFT: Interactive 360° Turntable Stage
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(
                                RadialGradient(
                                    colors: [glowColor.opacity(0.24), Color(red: 0.07, green: 0.075, blue: 0.11)],
                                    center: .center,
                                    startRadius: 16,
                                    endRadius: 160
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(glowColor.opacity(0.28), lineWidth: 1)
                            )

                        VStack(spacing: 4) {
                            ZStack {
                                Ellipse()
                                    .fill(
                                        RadialGradient(
                                            colors: [glowColor.opacity(0.32), Color.clear],
                                            center: .center,
                                            startRadius: 4,
                                            endRadius: 68
                                        )
                                    )
                                    .frame(width: 126, height: 22)
                                    .offset(y: 78)

                                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !draft.hasAnimatedParts)) { tick in
                                    BotBodyFace(
                                        size: 168,
                                        mood: previewMood,
                                        skin: .obsidian,
                                        eyeColor: .ice,
                                        yaw: yawAngle,
                                        pitch: pitchAngle,
                                        customPet: draft,
                                        hdrEnabled: BotHDRMode.isEnabled(),
                                        liveMetal: true,
                                        isolatedScene: true,
                                        animTick: draft.hasAnimatedParts ? tick.date.timeIntervalSinceReferenceDate : 0
                                    )
                                }
                                .frame(width: 196, height: 196)
                            }
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture()
                                    .onChanged { val in
                                        yawAngle = dragStartYaw + Double(val.translation.width) * 0.9
                                        pitchAngle = max(-25, min(25, dragStartPitch + Double(val.translation.height) * 0.25))
                                    }
                                    .onEnded { _ in
                                        dragStartYaw = yawAngle
                                        dragStartPitch = pitchAngle
                                    }
                            )
                            .onTapGesture(count: 2) {
                                yawAngle = 16; pitchAngle = -5
                                dragStartYaw = 16; dragStartPitch = -5
                            }

                            HStack(spacing: 5) {
                                ForEach([(0.0, LT("Спереди")), (22.0, "¾"), (88.0, LT("Сбоку")), (180.0, LT("Сзади"))], id: \.0) { deg, lbl in
                                    Button {
                                        yawAngle = deg
                                        pitchAngle = deg == 22.0 ? -5 : 0
                                        dragStartYaw = yawAngle
                                        dragStartPitch = pitchAngle
                                    } label: {
                                        Text(lbl)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(abs(yawAngle.truncatingRemainder(dividingBy: 360) - deg) < 12 ? .white : .white.opacity(0.55))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2.5)
                                            .background(
                                                RoundedRectangle(cornerRadius: DotsHoverTokens.cornerRadius, style: .continuous).fill(
                                                    abs(yawAngle.truncatingRemainder(dividingBy: 360) - deg) < 12
                                                        ? eyeColor.opacity(0.32)
                                                        : Color.white.opacity(0.08)
                                                )
                                            )
                                            .dotsInteractiveHover(tint: eyeColor, cornerRadius: DotsHoverTokens.cornerRadius, scale: DotsHoverTokens.buttonScale)
                                    }
                                    .buttonStyle(.plain)
                                    .focusEffectDisabled()
                                }
                            }
                        }
                    }
                    .frame(height: 244)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    // Emotion preview bar
                    HStack(spacing: 4) {
                        ForEach([(0, LT("Обычный")), (1, LT("Радость")), (2, LT("Подмиг")), (3, LT("Сердца")), (4, LT("Сон"))], id: \.0) { idx, label in
                            let active = moodIdx == idx
                            Button {
                                moodIdx = idx
                            } label: {
                                Text(label)
                                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                    .padding(.vertical, 5.5)
                                    .frame(maxWidth: .infinity)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(active ? eyeColor.opacity(0.24) : Color.white.opacity(0.06))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(active ? eyeColor.opacity(0.75) : Color.white.opacity(0.09), lineWidth: 1)
                                    )
                                    .foregroundStyle(active ? eyeColor : .white.opacity(0.78))
                                    .dotsInteractiveHover(tint: eyeColor, cornerRadius: 7, scale: DotsHoverTokens.buttonScale)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                    }

                    TextField(LT("Название питомца"), text: $draft.name)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, weight: .medium))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(LT("Готовые образы"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                                ForEach(CustomPetSpec.presets) { preset in
                                    Button {
                                        applySpec(preset)
                                    } label: {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(Color(hexString: preset.body.color))
                                                .overlay(Circle().strokeBorder(Color(hexString: preset.body.trimColor), lineWidth: 1.8))
                                                .frame(width: 15, height: 15)
                                            Text(preset.name)
                                                .font(.system(size: 11, weight: .medium))
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.055)))
                                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                                        .dotsInteractiveHover(tint: eyeColor, cornerRadius: 8, scale: DotsHoverTokens.tileScale)
                                    }
                                    .buttonStyle(.plain)
                                    .focusEffectDisabled()
                                }
                            }
                        }
                        .frame(maxHeight: 165)
                    }

                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(width: 310)

                Divider().opacity(0.3)

                // RIGHT: Tabbed Studio Controls
                VStack(spacing: 0) {
                    HStack {
                        CompactSegmentedPicker(
                            options: StudioTab.allCases,
                            titleFor: { $0.title },
                            selection: $studioTab
                        )
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 8)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            switch studioTab {
                            case .form:
                                formTabContent
                            case .material:
                                materialTabContent
                            case .eyes:
                                eyesTabContent
                            case .parts:
                                PetStudioPartsEditorView(
                                    parts: Binding(
                                        get: { draft.parts ?? [] },
                                        set: { draft.parts = $0.isEmpty ? nil : $0 }
                                    ),
                                    eyeColor: eyeColor
                                )
                            }
                        }
                        .padding(16)
                    }
                }
                .frame(maxWidth: .infinity)
            }

            Divider().opacity(0.35)

            // Footer
            HStack(spacing: 10) {
                PillButton(title: copiedJSON ? LT("JSON скопирован!") : LT("Скопировать JSON"), symbol: "doc.on.doc", compact: true) {
                    syncColorsIntoDraft()
                    let enc = JSONEncoder()
                    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                    if let data = try? enc.encode(draft), let txt = String(data: data, encoding: .utf8) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(txt, forType: .string)
                        copiedJSON = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedJSON = false }
                    }
                }
                PillButton(title: LT("Вставить JSON"), symbol: "doc.on.clipboard", compact: true) {
                    let raw = NSPasteboard.general.string(forType: .string) ?? ""
                    let token = UUID()
                    pasteToken = token
                    switch CustomPetStore.shared.parseDraftFromJSONString(raw) {
                    case .success(let parsed):
                        applySpec(parsed, asNewTemplate: false)
                        pasteFeedback = (LT("JSON вставлен!"), false)
                    case .failure:
                        pasteFeedback = (LT("Некорректный JSON"), true)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                        if pasteToken == token {
                            pasteFeedback = nil
                        }
                    }
                }
                if let fb = pasteFeedback {
                    Text(fb.text)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(fb.isError ? Color.red.opacity(0.9) : eyeColor)
                        .lineLimit(1)
                }
                Spacer()
                PillButton(title: LT("Сохранить и применить"), symbol: "checkmark", active: true) {
                    syncColorsIntoDraft()
                    var toSave = draft
                    if !isEditingExisting && store.pets.contains(where: { $0.id == toSave.id }) {
                        toSave.id = "\(toSave.id)-\(Int.random(in: 100...999))"
                    } else if isEditingExisting && toSave.name != originalName && CustomPetSpec.presets.contains(where: { $0.id == toSave.id }) {
                        // Keep editing in-place when user explicitly clicked edit on their own saved pet
                    }
                    store.save(toSave, activate: true)
                    onClose()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 780, height: 660)
        .background(Color(red: 0.082, green: 0.088, blue: 0.118))
        .preferredColorScheme(.dark)
        .onChange(of: bodyColor) { _, _ in syncColorsIntoDraft() }
        .onChange(of: trimColor) { _, _ in syncColorsIntoDraft() }
        .onChange(of: eyeColor) { _, _ in syncColorsIntoDraft() }
        .onChange(of: glowColor) { _, _ in syncColorsIntoDraft() }
        .onChange(of: sheenColor) { _, _ in syncColorsIntoDraft() }
        .onChange(of: earInnerColor) { _, _ in syncColorsIntoDraft() }
        .onChange(of: useCustomEarInner) { _, _ in syncColorsIntoDraft() }
        .onChange(of: foreheadColor) { _, _ in syncColorsIntoDraft() }
        .onChange(of: outfitColor) { _, _ in syncColorsIntoDraft() }
        .onChange(of: outfitAccentColor) { _, _ in syncColorsIntoDraft() }
    }

    @ViewBuilder
    private var formTabContent: some View {
        SectionCard(title: LT("Форма корпуса")) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                ForEach(CustomBodyShape.allCases) { sh in
                    PillButton(title: sh.title, active: draft.body.shape == sh, tint: eyeColor, compact: true, fullWidth: true) {
                        draft.body.shape = sh
                        syncColorsIntoDraft()
                    }
                }
            }
        }

        SectionCard(title: LT("Ушки и детали головы")) {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                    ForEach(CustomEarStyle.allCases) { st in
                        PillButton(title: st.title, active: draft.ears.style == st, tint: eyeColor, compact: true, fullWidth: true) {
                            draft.ears.style = st
                            syncColorsIntoDraft()
                        }
                    }
                }
                if draft.ears.style != .none {
                    HStack {
                        Text(LT("Размер")).font(.system(size: 12)).foregroundStyle(.secondary)
                        Slider(value: $draft.ears.scale, in: 0.7...1.5)
                        Text(String(format: "%.2f×", draft.ears.scale))
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 38, alignment: .trailing)
                    }
                }
                if supportsInnerEarColor {
                    HStack {
                        Toggle(LT("Цвет внутри ушек"), isOn: $useCustomEarInner)
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .font(.system(size: 12))
                        Spacer()
                        if useCustomEarInner {
                            ColorPicker("", selection: $earInnerColor, supportsOpacity: false)
                                .labelsHidden()
                        }
                    }
                }
            }
        }

        SectionCard(title: LT("Знак на лбу")) {
            VStack(alignment: .leading, spacing: 10) {
                let fhStyle = draft.forehead?.style ?? .none
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                    ForEach(CustomForeheadStyle.allCases) { st in
                        PillButton(title: st.title, active: fhStyle == st, tint: eyeColor, compact: true, fullWidth: true) {
                            if st == .none {
                                draft.forehead = nil
                            } else {
                                var fh = draft.forehead ?? CustomPetForehead(style: st, color: NSColor(foreheadColor).hexString, glow: false)
                                fh.style = st
                                draft.forehead = fh
                            }
                            syncColorsIntoDraft()
                        }
                    }
                }
                if let fh = draft.forehead, fh.style != .none {
                    HStack(spacing: 12) {
                        ColorPicker(LT("Цвет знака"), selection: $foreheadColor, supportsOpacity: false)
                            .font(.system(size: 12))
                        Spacer()
                        Toggle(LT("Свечение"), isOn: Binding(
                            get: { draft.forehead?.glow ?? false },
                            set: { val in
                                var next = draft.forehead ?? CustomPetForehead(style: fh.style)
                                next.glow = val
                                draft.forehead = next
                            }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.system(size: 12))
                    }
                }
            }
        }

        SectionCard(title: LT("Наряд и шарф")) {
            VStack(alignment: .leading, spacing: 10) {
                let outStyle = draft.outfit?.style ?? .none
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                    ForEach(CustomOutfitStyle.allCases) { st in
                        PillButton(title: st.title, active: outStyle == st, tint: eyeColor, compact: true, fullWidth: true) {
                            if st == .none {
                                draft.outfit = nil
                            } else {
                                var out = draft.outfit ?? CustomPetOutfit(
                                    style: st,
                                    color: NSColor(outfitColor).hexString,
                                    accentColor: NSColor(outfitAccentColor).hexString,
                                    opacity: 0.85,
                                    pin: .none
                                )
                                out.style = st
                                draft.outfit = out
                            }
                            syncColorsIntoDraft()
                        }
                    }
                }
                if let out = draft.outfit, out.style != .none {
                    HStack(spacing: 12) {
                        ColorPicker(LT("Цвет ткани"), selection: $outfitColor, supportsOpacity: false)
                        ColorPicker(LT("Декор / брошь"), selection: $outfitAccentColor, supportsOpacity: false)
                    }
                    .font(.system(size: 12))

                    HStack {
                        Text(LT("Плотность")).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
                        Slider(value: Binding(
                            get: { draft.outfit?.opacity ?? 0.85 },
                            set: { val in
                                var next = draft.outfit ?? out
                                next.opacity = val
                                draft.outfit = next
                            }
                        ), in: 0.2...1.0)
                        Text("\(Int((draft.outfit?.opacity ?? 0.85) * 100))%").font(.system(size: 11, design: .monospaced)).frame(width: 34, alignment: .trailing)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(LT("Значок / пин"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(CustomPinStyle.allCases) { pin in
                                PillButton(title: pin.title, active: out.pin == pin, tint: eyeColor, compact: true, fullWidth: true) {
                                    var next = draft.outfit ?? out
                                    next.pin = pin
                                    draft.outfit = next
                                }
                            }
                        }
                    }
                }
            }
        }

        SectionCard(title: LT("Ручки")) {
            let armStyle = draft.arms?.style ?? .classic
            HStack(spacing: 7) {
                ForEach(CustomArmStyle.allCases) { st in
                    PillButton(title: st.title, active: armStyle == st, tint: eyeColor, compact: true, fullWidth: true) {
                        draft.arms = CustomPetArms(style: st)
                    }
                }
            }
        }

        SectionCard(title: LT("Аксессуары")) {
            let activeSet = Set(draft.effectiveAccessories)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                ForEach(CustomAccessoryStyle.allCases) { acc in
                    let isOn = acc == .none ? activeSet.isEmpty : activeSet.contains(acc)
                    PillButton(title: acc.title, active: isOn, tint: eyeColor, compact: true, fullWidth: true) {
                        toggleAccessory(acc)
                        syncColorsIntoDraft()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var materialTabContent: some View {
        SectionCard(title: LT("Готовые палитры")) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                ForEach(Self.colorSwatches, id: \.name) { sw in
                    Button {
                        bodyColor = Color(hexString: sw.body)
                        trimColor = Color(hexString: sw.trim)
                        eyeColor = Color(hexString: sw.eye)
                        glowColor = Color(hexString: sw.glow)
                        syncColorsIntoDraft()
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(hexString: sw.body))
                                .overlay(Circle().strokeBorder(Color(hexString: sw.trim), lineWidth: 2))
                                .frame(width: 16, height: 16)
                            Text(sw.name).font(.system(size: 11.5, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.055)))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                        .dotsInteractiveHover(tint: eyeColor, cornerRadius: 8, scale: DotsHoverTokens.buttonScale)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
        }

        SectionCard(title: LT("Точные цвета")) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ColorPicker(LT("Корпус"), selection: $bodyColor, supportsOpacity: false)
                ColorPicker(LT("Акцент / ободок"), selection: $trimColor, supportsOpacity: false)
                ColorPicker(LT("Глаза"), selection: $eyeColor, supportsOpacity: false)
                ColorPicker(LT("Свечение"), selection: $glowColor, supportsOpacity: false)
            }
            .font(.system(size: 12))
        }

        SectionCard(title: LT("Фактура PBR")) {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(Self.finishPresets, id: \.title) { fin in
                        PillButton(title: fin.title, compact: true, fullWidth: true) {
                            draft.body.metalness = fin.metal
                            draft.body.roughness = fin.rough
                            draft.body.opacity = fin.opacity
                            draft.body.iridescence = fin.irid
                            draft.body.clearcoat = fin.coat
                            draft.body.sheen = fin.sheen
                            syncColorsIntoDraft()
                        }
                    }
                }
                HStack {
                    Text(LT("Металл")).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                    Slider(value: $draft.body.metalness, in: 0...1)
                    Text("\(Int(draft.body.metalness * 100))%").font(.system(size: 11, design: .monospaced)).frame(width: 34, alignment: .trailing)
                }
                HStack {
                    Text(LT("Матовость")).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                    Slider(value: $draft.body.roughness, in: 0.1...0.95)
                    Text("\(Int(draft.body.roughness * 100))%").font(.system(size: 11, design: .monospaced)).frame(width: 34, alignment: .trailing)
                }
                HStack {
                    Text(LT("Плотность")).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                    Slider(value: $draft.body.opacity, in: 0.45...1.0)
                    Text("\(Int(draft.body.opacity * 100))%").font(.system(size: 11, design: .monospaced)).frame(width: 34, alignment: .trailing)
                }
                HStack {
                    Text(LT("Перламутр")).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                    Slider(value: $draft.body.iridescence, in: 0...1)
                    Text("\(Int(draft.body.iridescence * 100))%").font(.system(size: 11, design: .monospaced)).frame(width: 34, alignment: .trailing)
                }
                HStack {
                    Text(LT("Лак")).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                    Slider(value: $draft.body.clearcoat, in: 0...1)
                    Text("\(Int(draft.body.clearcoat * 100))%").font(.system(size: 11, design: .monospaced)).frame(width: 34, alignment: .trailing)
                }
                HStack {
                    Text(LT("Отлив")).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 82, alignment: .leading)
                    Slider(value: $draft.body.sheen, in: 0...1)
                    Text("\(Int(draft.body.sheen * 100))%").font(.system(size: 11, design: .monospaced)).frame(width: 34, alignment: .trailing)
                }
                if draft.body.sheen > 0.01 || draft.body.iridescence > 0.01 {
                    ColorPicker(LT("Цвет отлива"), selection: $sheenColor, supportsOpacity: false)
                        .font(.system(size: 12))
                }
            }
        }
    }

    @ViewBuilder
    private var eyesTabContent: some View {
        SectionCard(title: LT("Стиль глаз на визоре")) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(CustomEyeStyle.allCases) { st in
                    PillButton(title: st.title, active: draft.visor.eyeStyle == st, tint: eyeColor, compact: false, fullWidth: true) {
                        draft.visor.eyeStyle = st
                        syncColorsIntoDraft()
                    }
                }
            }
        }

        SectionCard(title: LT("HDR-свечение глаз")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(LT("HDR для глаз"))
                                .font(.system(size: 12.5, weight: .medium))
                            HDRWarningBadge(context: .visorEyes)
                        }
                        Text(LT("Яркое XDR-свечение визора даже при выключенном общем HDR"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { draft.visor.hdrGlow == true },
                        set: { enabled in
                            if enabled {
                                eyeHdrCancelTick &+= 1
                                HDRWarningConfirm.confirmEnable(
                                    context: .visorEyes,
                                    onConfirm: {
                                        draft.visor.hdrGlow = true
                                        if draft.visor.hdrIntensity == nil {
                                            draft.visor.hdrIntensity = 1.2
                                        }
                                    },
                                    onCancel: { eyeHdrCancelTick &+= 1 }
                                )
                            } else {
                                draft.visor.hdrGlow = nil
                            }
                        }
                    ))
                    .id("eye-hdr-\(eyeHdrCancelTick)")
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                if draft.visor.hdrGlow == true {
                    Divider().opacity(0.45)
                    HStack {
                        Text(LT("Яркость HDR"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 92, alignment: .leading)
                        Slider(
                            value: Binding(
                                get: { draft.visor.effectiveHDRIntensity },
                                set: { draft.visor.hdrIntensity = min(2.0, max(0.5, $0)) }
                            ),
                            in: 0.5...2.0,
                            step: 0.05
                        )
                        Text("\(Int((draft.visor.effectiveHDRIntensity * 100).rounded()))%")
                            .font(.system(size: 11, design: .monospaced))
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
        }

        SectionCard(title: LT("Детали лица")) {
            SwitchRow(
                title: LT("Румянец на визоре"),
                subtitle: LT("Мягкие розовые щёчки под глазами"),
                isOn: $draft.visor.blush
            )
        }
    }
}
