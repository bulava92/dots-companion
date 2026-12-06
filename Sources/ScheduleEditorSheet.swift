import SwiftUI

struct ScheduleActionOption: Identifiable, Hashable {
    let rawValue: String
    let title: String
    var id: String { rawValue }
}

struct ScheduleEditorSheet: View {
    let title: String
    let options: [ScheduleActionOption]
    let accent: Color
    let onSave: (WeeklyScheduleConfig) -> Void
    let onCancel: () -> Void

    @State private var draft: WeeklyScheduleConfig
    @ObservedObject private var loc = AppLocalization.shared

    private var dayLabels: [(Int, String)] {
        [(1, LT("Пн")), (2, LT("Вт")), (3, LT("Ср")), (4, LT("Чт")), (5, LT("Пт")), (6, LT("Сб")), (7, LT("Вс"))]
    }

    init(
        title: String,
        initial: WeeklyScheduleConfig,
        options: [ScheduleActionOption],
        accent: Color,
        onSave: @escaping (WeeklyScheduleConfig) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self._draft = State(initialValue: initial)
        self.options = options
        self.accent = accent
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 16, weight: .bold))
                    Text(LT("Интервалы могут переходить через полночь (например, 23:00–08:00)"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(LT("Включено"), isOn: $draft.enabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            HStack {
                Text(LT("Вне настроенных интервалов:"))
                    .font(.system(size: 12.5))
                Spacer()
                Picker("", selection: $draft.fallbackAction) {
                    ForEach(options) { opt in
                        Text(opt.title).tag(opt.rawValue)
                    }
                }
                .labelsHidden()
                .frame(width: 200)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))

            ScrollView {
                VStack(spacing: 10) {
                    if draft.windows.isEmpty {
                        Text(LT("Нет интервалов. Нажми «Добавить интервал», чтобы настроить расписание."))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 24)
                    }
                    ForEach($draft.windows) { $window in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                ForEach(dayLabels, id: \.0) { day, label in
                                    let active = window.weekdays.contains(day)
                                    Button(label) {
                                        if active {
                                            window.weekdays.removeAll { $0 == day }
                                        } else {
                                            window.weekdays.append(day)
                                            window.weekdays.sort()
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(active ? accent.opacity(0.24) : Color.primary.opacity(0.06))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(active ? accent.opacity(0.8) : Color.clear, lineWidth: 1)
                                    )
                                    .foregroundStyle(active ? accent : .secondary)
                                }
                                Spacer()
                                Button {
                                    draft.windows.removeAll { $0.id == window.id }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(LT("Удалить интервал"))
                            }

                            HStack(spacing: 10) {
                                Text(LT("С")).font(.system(size: 12)).foregroundStyle(.secondary)
                                timePicker(minute: $window.startMinute)
                                Text(LT("до")).font(.system(size: 12)).foregroundStyle(.secondary)
                                timePicker(minute: $window.endMinute)
                                Spacer()
                                Picker("", selection: $window.action) {
                                    ForEach(options) { opt in
                                        Text(opt.title).tag(opt.rawValue)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 185)
                            }
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                    }
                }
            }

            HStack {
                PillButton(title: LT("Добавить интервал"), symbol: "plus", compact: true) {
                    let defaultAct = options.first?.rawValue ?? draft.fallbackAction
                    draft.windows.append(
                        ScheduleWindow(weekdays: [1, 2, 3, 4, 5, 6, 7], startMinute: 9 * 60, endMinute: 22 * 60, action: defaultAct)
                    )
                }
                Spacer()
                PillButton(title: LT("Отмена"), compact: true, action: onCancel)
                PillButton(title: LT("Сохранить"), symbol: "checkmark", active: true, tint: accent, compact: true) {
                    onSave(draft)
                }
            }
        }
        .padding(18)
        .frame(width: 560, height: 460)
    }

    private func timePicker(minute: Binding<Int>) -> some View {
        let hourBinding = Binding<Int>(
            get: { (minute.wrappedValue / 60) % 24 },
            set: { minute.wrappedValue = $0 * 60 + (minute.wrappedValue % 60) }
        )
        let minBinding = Binding<Int>(
            get: { (minute.wrappedValue % 60) / 15 * 15 },
            set: { minute.wrappedValue = ((minute.wrappedValue / 60) % 24) * 60 + $0 }
        )
        return HStack(spacing: 3) {
            Picker("", selection: hourBinding) {
                ForEach(0..<24, id: \.self) { h in Text(String(format: "%02d", h)).tag(h) }
            }
            .labelsHidden()
            .frame(width: 54)
            Text(":").font(.system(size: 12, weight: .semibold, design: .monospaced))
            Picker("", selection: minBinding) {
                ForEach([0, 15, 30, 45], id: \.self) { m in Text(String(format: "%02d", m)).tag(m) }
            }
            .labelsHidden()
            .frame(width: 54)
        }
    }
}
