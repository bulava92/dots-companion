import AppKit
import SwiftUI

struct PetStudioPartsEditorView: View {
    @Binding var parts: [CustomPetPart]
    let eyeColor: Color
    @ObservedObject private var loc = AppLocalization.shared
    @State private var selectedIndex: Int? = nil
    @State private var partHdrCancelTick: Int = 0

    private struct PartPreset: Identifiable {
        let id: String
        let title: String
        let make: () -> CustomPetPart
    }

    private var presets: [PartPreset] {
        [
            PartPreset(id: "star-orbit", title: LT("+ Звезда (орбита)")) {
                CustomPetPart(
                    shape: .star,
                    attach: .orbit,
                    pos: [1.15, 0.22, 0],
                    rot: [0, 0, 0],
                    scale: [0.24, 0.24, 0.24],
                    color: "#ffe08a",
                    metalness: 0.2,
                    roughness: 0.3,
                    opacity: 1.0,
                    emissive: true,
                    anim: .pulse,
                    mirror: false
                )
            },
            PartPreset(id: "twin-bows", title: LT("+ Парные бантики")) {
                CustomPetPart(
                    shape: .heart,
                    attach: .head,
                    pos: [0.58, -0.14, 0.12],
                    rot: [0, 0, 0],
                    scale: [0.22, 0.22, 0.22],
                    color: "#ff7be5",
                    metalness: 0.1,
                    roughness: 0.35,
                    opacity: 1.0,
                    emissive: false,
                    anim: .sway,
                    mirror: true
                )
            },
            PartPreset(id: "tail", title: LT("+ Хвостик")) {
                CustomPetPart(
                    shape: .capsule,
                    attach: .back,
                    pos: [0, -0.35, -0.22],
                    rot: [0.95, 0, 0],
                    scale: [0.22, 0.55, 0.22],
                    color: "#c299e6",
                    metalness: 0.15,
                    roughness: 0.35,
                    opacity: 1.0,
                    emissive: false,
                    anim: .sway,
                    mirror: false
                )
            },
            PartPreset(id: "heart-orbit", title: LT("+ Сердечко")) {
                CustomPetPart(
                    shape: .heart,
                    attach: .orbit,
                    pos: [-1.12, 0.35, 0],
                    rot: [0, 0, 0],
                    scale: [0.24, 0.24, 0.24],
                    color: "#ff6ea8",
                    metalness: 0.2,
                    roughness: 0.3,
                    opacity: 1.0,
                    emissive: true,
                    anim: .float,
                    mirror: false
                )
            },
            PartPreset(id: "ring-head", title: LT("+ Кольцо")) {
                CustomPetPart(
                    shape: .torus,
                    attach: .head,
                    pos: [0, 0.32, 0],
                    rot: [1.57, 0, 0],
                    scale: [0.78, 0.78, 0.78],
                    color: "#ffd97d",
                    metalness: 0.6,
                    roughness: 0.2,
                    opacity: 1.0,
                    emissive: true,
                    anim: .float,
                    mirror: false
                )
            },
            PartPreset(id: "sphere-mirror", title: LT("+ Сфера")) {
                CustomPetPart(
                    shape: .sphere,
                    attach: .body,
                    pos: [0.95, 0.1, 0],
                    rot: [0, 0, 0],
                    scale: [0.22, 0.22, 0.22],
                    color: "#9ef6ff",
                    metalness: 0.25,
                    roughness: 0.28,
                    opacity: 1.0,
                    emissive: false,
                    anim: .none,
                    mirror: true
                )
            }
        ]
    }

    private var validSelectedIndex: Int? {
        guard let idx = selectedIndex, parts.indices.contains(idx) else { return nil }
        return idx
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionCard(
                title: LT("Быстрое добавление"),
                trailing: AnyView(
                    Text("\(parts.count) / 24")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(parts.count >= 24 ? Color.orange : .secondary)
                )
            ) {
                if parts.count < 24 {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 7) {
                        ForEach(presets) { preset in
                            PillButton(title: preset.title, tint: eyeColor, compact: true, fullWidth: true) {
                                guard parts.count < 24 else { return }
                                parts.append(preset.make())
                                selectedIndex = parts.count - 1
                            }
                        }
                    }
                } else {
                    Text(LT("Достигнут лимит в 24 детали"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            SectionCard(title: LT("Список деталей")) {
                if parts.isEmpty {
                    Text(LT("Добавь готовую деталь выше или вставь JSON питомца от ИИ."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(parts.indices), id: \.self) { idx in
                            partRow(idx: idx, part: parts[idx])
                        }
                    }
                }
            }

            if let idx = validSelectedIndex {
                partInspector(idx: idx)
            }
        }
        .onChange(of: parts.count) { _, newCount in
            if let idx = selectedIndex, idx >= newCount {
                selectedIndex = newCount > 0 ? newCount - 1 : nil
            }
        }
    }

    @ViewBuilder
    private func partRow(idx: Int, part: CustomPetPart) -> some View {
        let isSelected = validSelectedIndex == idx
        HStack(spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    selectedIndex = isSelected ? nil : idx
                }
            } label: {
                HStack(spacing: 7) {
                    Text("#\(idx + 1)")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, alignment: .leading)

                    Circle()
                        .fill(Color(hexString: part.color))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                        .frame(width: 13, height: 13)

                    Text(part.shape.title)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(part.attach.title)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .lineLimit(1)

                    if part.mirror {
                        Text("⇄")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(eyeColor)
                            .help(LT("Зеркальная пара"))
                    }

                    Spacer(minLength: 0)

                    Image(systemName: isSelected ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .dotsPointerHover()
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()

            Button {
                duplicatePart(at: idx)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(parts.count >= 24 ? Color.secondary.opacity(0.35) : Color.secondary)
                    .frame(width: 24, height: 24)
                    .dotsInteractiveHover(tint: eyeColor, cornerRadius: 6, scale: DotsHoverTokens.iconScale)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(parts.count >= 24)
            .help(LT("Дублировать"))

            Button {
                deletePart(at: idx)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.red.opacity(0.8))
                    .frame(width: 24, height: 24)
                    .dotsInteractiveHover(tint: .red, cornerRadius: 6, scale: DotsHoverTokens.iconScale)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help(LT("Удалить"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? eyeColor.opacity(0.16) : Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? eyeColor.opacity(0.65) : Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func partInspector(idx: Int) -> some View {
        let part = parts[idx]
        SectionCard(
            title: "\(LT("Настройка детали")) #\(idx + 1)",
            subtitle: "\(part.shape.title) · \(part.attach.title)"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                // Shape picker
                VStack(alignment: .leading, spacing: 6) {
                    Text(LT("Форма"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(CustomPartShape.allCases) { sh in
                            PillButton(title: sh.title, active: part.shape == sh, tint: eyeColor, compact: true, fullWidth: true) {
                                updatePart(idx) { $0.shape = sh }
                            }
                        }
                    }
                }

                // Attach picker + Mirror toggle
                VStack(alignment: .leading, spacing: 8) {
                    Text(LT("Крепление"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(CustomPartAttach.allCases) { att in
                            PillButton(title: att.title, active: part.attach == att, tint: eyeColor, compact: true, fullWidth: true) {
                                updatePart(idx) { $0.attach = att }
                            }
                        }
                    }
                    HStack {
                        Toggle(LT("Зеркальная пара"), isOn: binding(idx, get: \.mirror, set: { $0.mirror = $1 }))
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .font(.system(size: 12))
                        Spacer()
                        if part.mirror {
                            Text("⇄")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(eyeColor)
                        }
                    }
                }

                Divider().opacity(0.25)

                // Position X / Y / Z
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(LT("Позиция"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(LT("Сброс")) {
                            updatePart(idx) { $0.pos = [0, 0, 0] }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(eyeColor)
                        .dotsPointerHover()
                    }
                    axisSlider(label: "X", value: vecBinding(idx, keyPath: \.pos, axis: 0, fallback: 0), range: -1.5...1.5, format: "%+.2f")
                    axisSlider(label: "Y", value: vecBinding(idx, keyPath: \.pos, axis: 1, fallback: 0), range: -1.5...1.5, format: "%+.2f")
                    axisSlider(label: "Z", value: vecBinding(idx, keyPath: \.pos, axis: 2, fallback: 0), range: -1.5...1.5, format: "%+.2f")
                }

                Divider().opacity(0.25)

                // Scale: uniform + fine X / Y / Z
                VStack(alignment: .leading, spacing: 6) {
                    Text(LT("Масштаб"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    axisSlider(
                        label: LT("Общий"),
                        labelWidth: 52,
                        value: uniformScaleBinding(idx),
                        range: 0.06...1.2,
                        format: "%.2f"
                    )
                    axisSlider(label: "X", value: vecBinding(idx, keyPath: \.scale, axis: 0, fallback: 0.2), range: 0.04...1.5, format: "%.2f")
                    axisSlider(label: "Y", value: vecBinding(idx, keyPath: \.scale, axis: 1, fallback: 0.2), range: 0.04...1.5, format: "%.2f")
                    axisSlider(label: "Z", value: vecBinding(idx, keyPath: \.scale, axis: 2, fallback: 0.2), range: 0.04...1.5, format: "%.2f")
                }

                Divider().opacity(0.25)

                // Rotation in degrees (-180...180)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(LT("Поворот (°)"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(LT("Сброс")) {
                            updatePart(idx) { $0.rot = [0, 0, 0] }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(eyeColor)
                        .dotsPointerHover()
                    }
                    degreeSlider(label: "X", value: rotDegreesBinding(idx, axis: 0))
                    degreeSlider(label: "Y", value: rotDegreesBinding(idx, axis: 1))
                    degreeSlider(label: "Z", value: rotDegreesBinding(idx, axis: 2))
                }

                Divider().opacity(0.25)

                // Color & Material
                VStack(alignment: .leading, spacing: 8) {
                    Text(LT("Цвет и материал"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        ColorPicker(LT("Цвет детали"), selection: colorBinding(idx), supportsOpacity: false)
                            .font(.system(size: 12))
                        Spacer()
                        Toggle(LT("Свечение"), isOn: binding(idx, get: \.emissive, set: {
                            $0.emissive = $1
                            if !$1 { $0.hdrGlow = nil }
                        }))
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .font(.system(size: 12))
                        HStack(spacing: 5) {
                            Toggle("HDR", isOn: Binding(
                                get: { idx < parts.count ? (parts[idx].hdrGlow == true) : false },
                                set: { enabled in
                                    if enabled {
                                        partHdrCancelTick &+= 1
                                        HDRWarningConfirm.confirmEnable(
                                            context: .customPart,
                                            onConfirm: {
                                                updatePart(idx) {
                                                    $0.hdrGlow = true
                                                    $0.emissive = true
                                                }
                                            },
                                            onCancel: { partHdrCancelTick &+= 1 }
                                        )
                                    } else {
                                        updatePart(idx) { $0.hdrGlow = nil }
                                    }
                                }
                            ))
                                .id("part-hdr-\(idx)-\(partHdrCancelTick)")
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                .font(.system(size: 12))
                            HDRWarningBadge(context: .customPart, compact: true)
                        }
                    }
                    percentSlider(label: LT("Плотность"), value: binding(idx, get: \.opacity, set: { $0.opacity = $1 }), range: 0.15...1.0)
                    if !part.emissive && part.hdrGlow != true {
                        percentSlider(label: LT("Металл"), value: binding(idx, get: \.metalness, set: { $0.metalness = $1 }), range: 0...1.0)
                        percentSlider(label: LT("Матовость"), value: binding(idx, get: \.roughness, set: { $0.roughness = $1 }), range: 0.05...1.0)
                    }
                }

                Divider().opacity(0.25)

                // Animation picker
                VStack(alignment: .leading, spacing: 6) {
                    Text(LT("Анимация"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(CustomPartAnim.allCases) { anim in
                            PillButton(title: anim.title, active: part.anim == anim, tint: eyeColor, compact: true, fullWidth: true) {
                                updatePart(idx) { $0.anim = anim }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Slider Helpers

    @ViewBuilder
    private func axisSlider(label: String, labelWidth: CGFloat = 18, value: Binding<Double>, range: ClosedRange<Double>, format: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
            Slider(value: value, in: range)
            Text(String(format: format, value.wrappedValue))
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 44, alignment: .trailing)
        }
    }

    @ViewBuilder
    private func degreeSlider(label: String, value: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .leading)
            Slider(value: value, in: -180...180, step: 1)
            Text("\(Int(round(value.wrappedValue)))°")
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 44, alignment: .trailing)
        }
    }

    @ViewBuilder
    private func percentSlider(label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 78, alignment: .leading)
            Slider(value: value, in: range)
            Text("\(Int(round(value.wrappedValue * 100)))%")
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 36, alignment: .trailing)
        }
    }

    // MARK: - Mutation & Binding Helpers

    private func updatePart(_ idx: Int, _ mutate: (inout CustomPetPart) -> Void) {
        guard parts.indices.contains(idx) else { return }
        mutate(&parts[idx])
    }

    private func duplicatePart(at idx: Int) {
        guard parts.indices.contains(idx), parts.count < 24 else { return }
        let copy = parts[idx]
        let insertIdx = idx + 1
        parts.insert(copy, at: insertIdx)
        selectedIndex = insertIdx
    }

    private func deletePart(at idx: Int) {
        guard parts.indices.contains(idx) else { return }
        parts.remove(at: idx)
        if let sel = selectedIndex {
            if sel == idx {
                selectedIndex = parts.isEmpty ? nil : min(idx, parts.count - 1)
            } else if sel > idx {
                selectedIndex = sel - 1
            }
        }
    }

    private func binding<T>(_ idx: Int, get: @escaping (CustomPetPart) -> T, set: @escaping (inout CustomPetPart, T) -> Void) -> Binding<T> {
        Binding(
            get: {
                guard parts.indices.contains(idx) else { return get(CustomPetPart()) }
                return get(parts[idx])
            },
            set: { newVal in
                guard parts.indices.contains(idx) else { return }
                set(&parts[idx], newVal)
            }
        )
    }

    private func vecBinding(_ idx: Int, keyPath: WritableKeyPath<CustomPetPart, [Double]>, axis: Int, fallback: Double) -> Binding<Double> {
        Binding(
            get: {
                guard parts.indices.contains(idx) else { return fallback }
                let arr = parts[idx][keyPath: keyPath]
                return arr.indices.contains(axis) ? arr[axis] : fallback
            },
            set: { newVal in
                guard parts.indices.contains(idx) else { return }
                var arr = parts[idx][keyPath: keyPath]
                while arr.count < 3 { arr.append(fallback) }
                arr[axis] = newVal
                parts[idx][keyPath: keyPath] = arr
            }
        )
    }

    private func uniformScaleBinding(_ idx: Int) -> Binding<Double> {
        Binding(
            get: {
                guard parts.indices.contains(idx) else { return 0.2 }
                let s = parts[idx].scale
                let sx = s.count > 0 ? s[0] : 0.2
                let sy = s.count > 1 ? s[1] : 0.2
                let sz = s.count > 2 ? s[2] : 0.2
                let avg = (sx + sy + sz) / 3.0
                return max(0.06, min(1.2, avg))
            },
            set: { newVal in
                guard parts.indices.contains(idx) else { return }
                parts[idx].scale = [newVal, newVal, newVal]
            }
        )
    }

    private func rotDegreesBinding(_ idx: Int, axis: Int) -> Binding<Double> {
        Binding(
            get: {
                guard parts.indices.contains(idx) else { return 0 }
                let arr = parts[idx].rot
                let raw = arr.indices.contains(axis) ? arr[axis] : 0
                let rad = CustomPetPart.normalizeAngle(raw)
                let deg = rad * 180.0 / .pi
                return max(-180, min(180, deg))
            },
            set: { deg in
                guard parts.indices.contains(idx) else { return }
                var arr = parts[idx].rot
                while arr.count < 3 { arr.append(0) }
                arr[axis] = deg * .pi / 180.0
                parts[idx].rot = arr
            }
        )
    }

    private func colorBinding(_ idx: Int) -> Binding<Color> {
        Binding(
            get: {
                guard parts.indices.contains(idx) else { return .white }
                return Color(hexString: parts[idx].color, fallback: .white)
            },
            set: { newColor in
                guard parts.indices.contains(idx) else { return }
                parts[idx].color = NSColor(newColor).hexString
            }
        )
    }
}
