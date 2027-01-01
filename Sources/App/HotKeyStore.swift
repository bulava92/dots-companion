import AppKit
import SwiftUI
import Carbon.HIToolbox

// MARK: - HotKey Combo & Persistence

struct HotKeyCombo: Codable, Equatable, Hashable {
    let keyCode: UInt32
    let modifiers: UInt32 // Carbon modifier flags (cmdKey, optionKey, controlKey, shiftKey)

    var displayString: String {
        var parts = ""
        if (modifiers & UInt32(controlKey)) != 0 { parts += "⌃" }
        if (modifiers & UInt32(optionKey)) != 0 { parts += "⌥" }
        if (modifiers & UInt32(shiftKey)) != 0 { parts += "⇧" }
        if (modifiers & UInt32(cmdKey)) != 0 { parts += "⌘" }
        parts += Self.keyLabel(for: keyCode)
        return parts
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        return mods
    }

    static func from(event: NSEvent) -> HotKeyCombo? {
        let code = UInt32(event.keyCode)
        // Ignore pure modifier keys
        if Self.modifierKeyCodes.contains(code) { return nil }
        let mods = carbonModifiers(from: event.modifierFlags.intersection([.control, .option, .shift, .command]))
        let isFunctionKey = Self.functionKeyCodes.contains(code)
        // Require at least one non-shift modifier, or shift + function key, or bare function key
        let hasPrimaryMod = (mods & UInt32(controlKey | optionKey | cmdKey)) != 0
        guard hasPrimaryMod || isFunctionKey else { return nil }
        return HotKeyCombo(keyCode: code, modifiers: mods)
    }

    private static let modifierKeyCodes: Set<UInt32> = [
        UInt32(kVK_Command), UInt32(kVK_RightCommand),
        UInt32(kVK_Shift), UInt32(kVK_RightShift),
        UInt32(kVK_Option), UInt32(kVK_RightOption),
        UInt32(kVK_Control), UInt32(kVK_RightControl),
        UInt32(kVK_CapsLock), UInt32(kVK_Function)
    ]

    private static let functionKeyCodes: Set<UInt32> = [
        UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4),
        UInt32(kVK_F5), UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8),
        UInt32(kVK_F9), UInt32(kVK_F10), UInt32(kVK_F11), UInt32(kVK_F12)
    ]

    static func keyLabel(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "#\(keyCode)"
        }
    }
}

extension GlobalHotKeyManager.Action: Identifiable {
    var id: UInt32 { rawValue }

    var storageKey: String {
        switch self {
        case .openChat: return "openChat"
        case .toggleVisibility: return "toggleVisibility"
        case .toggleMicMute: return "toggleMicMute"
        case .quickTimer: return "quickTimer"
        case .aiQuickAsk: return "aiQuickAsk"
        case .aiExplainSelection: return "aiExplainSelection"
        case .aiVoiceInput: return "aiVoiceInput"
        case .pinClipboard: return "pinClipboard"
        case .dictate: return "dictate"
        }
    }

    var defaultCombo: HotKeyCombo? {
        guard let code = defaultKeyCode else { return nil }
        return HotKeyCombo(keyCode: code, modifiers: defaultModifiers)
    }

    var title: String {
        switch self {
        case .aiQuickAsk: return LT("Спроси Пикси")
        case .aiVoiceInput: return LT("Голосовой запрос")
        case .aiExplainSelection: return LT("Разобрать текст / буфер")
        case .openChat: return LT("Открыть чат с Dots")
        case .toggleVisibility: return LT("Показать / спрятать питомца")
        case .toggleMicMute: return LT("Вкл / выкл микрофон")
        case .quickTimer: return LT("Быстрый таймер")
        case .pinClipboard: return LT("Закрепить буфер в Кармашек")
        case .dictate: return L("Голосовой ввод в любое приложение", "Dictate into any app")
        }
    }

    var symbol: String {
        switch self {
        case .aiQuickAsk: return "sparkles"
        case .aiVoiceInput: return "mic.fill"
        case .aiExplainSelection: return "doc.on.clipboard"
        case .openChat: return "bubble.left.and.bubble.right"
        case .toggleVisibility: return "eye"
        case .toggleMicMute: return "mic.slash"
        case .quickTimer: return "timer"
        case .pinClipboard: return "pin.fill"
        case .dictate: return "text.cursor"
        }
    }

    static var displayOrder: [GlobalHotKeyManager.Action] {
        [
            .aiQuickAsk,
            .aiVoiceInput,
            .dictate,
            .aiExplainSelection,
            .openChat,
            .toggleVisibility,
            .toggleMicMute,
            .quickTimer,
            .pinClipboard
        ]
    }
}

private struct HotKeyStoredEntry: Codable, Equatable {
    let disabled: Bool
    let combo: HotKeyCombo?
}

let customHotKeysStorageKey = "custom-hotkeys-v1"

@MainActor
final class HotKeyStore: ObservableObject {
    static let shared = HotKeyStore()

    @Published private var entries: [String: HotKeyStoredEntry] = [:]
    @Published var isRecordingPaused: Bool = false

    var onChange: (() -> Void)?

    private init() {
        load()
    }

    func load(defaults: UserDefaults = .standard) {
        guard let data = defaults.data(forKey: customHotKeysStorageKey),
              let decoded = try? JSONDecoder().decode([String: HotKeyStoredEntry].self, from: data) else {
            entries = [:]
            return
        }
        entries = decoded
    }

    private func save(defaults: UserDefaults = .standard) {
        if entries.isEmpty {
            defaults.removeObject(forKey: customHotKeysStorageKey)
        } else if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: customHotKeysStorageKey)
        }
        onChange?()
    }

    func combo(for action: GlobalHotKeyManager.Action) -> HotKeyCombo? {
        if let entry = entries[action.storageKey] {
            return entry.disabled ? nil : entry.combo
        }
        return action.defaultCombo
    }

    func displayString(for action: GlobalHotKeyManager.Action) -> String? {
        combo(for: action)?.displayString
    }

    func withShortcutLabel(_ base: String, for action: GlobalHotKeyManager.Action) -> String {
        guard let label = displayString(for: action), !label.isEmpty else { return base }
        return "\(base) (\(label))"
    }

    var hasCustomOverrides: Bool {
        for action in GlobalHotKeyManager.Action.allCases {
            if combo(for: action) != action.defaultCombo {
                return true
            }
        }
        return false
    }

    func activeCount(dotsEnabled: Bool, aiEnabled: Bool) -> Int {
        visibleActions(dotsEnabled: dotsEnabled, aiEnabled: aiEnabled)
            .filter { combo(for: $0) != nil }
            .count
    }

    func visibleActions(dotsEnabled: Bool, aiEnabled: Bool) -> [GlobalHotKeyManager.Action] {
        GlobalHotKeyManager.Action.displayOrder.filter { action in
            switch action {
            case .openChat: return dotsEnabled || PetLinkManager.shared.enabled
            case .aiQuickAsk, .aiExplainSelection, .aiVoiceInput: return aiEnabled
            default: return true
            }
        }
    }

    /// Returns conflicting action if another action already owns `combo`.
    @discardableResult
    func setCombo(_ combo: HotKeyCombo?, for action: GlobalHotKeyManager.Action) -> GlobalHotKeyManager.Action? {
        if let combo {
            for other in GlobalHotKeyManager.Action.allCases where other != action {
                if self.combo(for: other) == combo {
                    return other
                }
            }
            if combo == action.defaultCombo {
                entries.removeValue(forKey: action.storageKey)
            } else {
                entries[action.storageKey] = HotKeyStoredEntry(disabled: false, combo: combo)
            }
        } else {
            if action.defaultCombo == nil {
                entries.removeValue(forKey: action.storageKey)
            } else {
                entries[action.storageKey] = HotKeyStoredEntry(disabled: true, combo: nil)
            }
        }
        save()
        return nil
    }

    func clear(action: GlobalHotKeyManager.Action) {
        _ = setCombo(nil, for: action)
    }

    func resetToDefaults() {
        entries.removeAll()
        save()
    }

    func setRecordingPaused(_ paused: Bool) {
        guard isRecordingPaused != paused else { return }
        isRecordingPaused = paused
        onChange?()
    }
}

// MARK: - HotKeys Settings UI (Collapsible Section + Key Recorder)

struct HotKeysDisclosureSection: View {
    @ObservedObject var model: ControlCenterModel
    @ObservedObject private var store = HotKeyStore.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var expanded = false
    @State private var recordingAction: GlobalHotKeyManager.Action? = nil
    @State private var conflictMessage: String? = nil
    @State private var keyMonitor: Any? = nil

    private var uiAccent: Color {
        model.uiAccent(for: colorScheme)
    }

    private var actions: [GlobalHotKeyManager.Action] {
        store.visibleActions(dotsEnabled: model.dotsEnabled, aiEnabled: model.aiBrainModuleEnabled)
    }

    var body: some View {
        let activeCount = actions.filter { store.combo(for: $0) != nil }.count
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        expanded.toggle()
                    }
                    if !expanded { stopRecording() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(LT("Глобальные хоткеи"))
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text("\(activeCount)/\(actions.count)")
                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(model.hotKeysEnabled ? uiAccent : .secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill((model.hotKeysEnabled ? uiAccent : Color.secondary).opacity(0.14))
                                    )
                            }
                            Text(LT("Нажми, чтобы переназначить или отключить отдельные комбинации"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .dotsPointerHover()

                Toggle("", isOn: Binding(get: { model.hotKeysEnabled }, set: { model.setHotKeys($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(uiAccent)
            }

            if expanded {
                Divider().opacity(0.35)

                VStack(spacing: 7) {
                    ForEach(actions) { action in
                        hotKeyRow(for: action)
                    }
                }
                .opacity(model.hotKeysEnabled ? 1.0 : 0.55)

                if let msg = conflictMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text(msg)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Spacer()
                    }
                    .padding(.top, 2)
                }

                HStack {
                    Text(LT("Нажми на кнопку комбинации и введи новое сочетание (Esc — отмена)"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if store.hasCustomOverrides {
                        PillButton(title: LT("Сбросить по умолчанию"), symbol: "arrow.counterclockwise", compact: true) {
                            stopRecording()
                            conflictMessage = nil
                            store.resetToDefaults()
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.76))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.13), Color.primary.opacity(0.055)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .onDisappear {
            stopRecording()
        }
    }

    @ViewBuilder
    private func hotKeyRow(for action: GlobalHotKeyManager.Action) -> some View {
        let isRec = recordingAction == action
        let current = store.combo(for: action)

        HStack(spacing: 10) {
            Image(systemName: action.symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(uiAccent.opacity(0.85))
                .frame(width: 18)

            Text(action.title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 8)

            Button {
                if isRec {
                    stopRecording()
                } else {
                    startRecording(action)
                }
            } label: {
                Text(isRec ? LT("Нажми комбинацию…") : (current?.displayString ?? LT("Выкл")))
                    .font(.system(size: 11.5, weight: .semibold, design: isRec || current == nil ? .default : .monospaced))
                    .foregroundStyle(isRec ? uiAccent : (current != nil ? .primary : .secondary))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .frame(minWidth: 96)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isRec ? uiAccent.opacity(0.18) : Color.primary.opacity(0.055))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(isRec ? uiAccent.opacity(0.85) : Color.primary.opacity(0.10), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .dotsPointerHover()

            Button {
                if isRec { stopRecording() }
                conflictMessage = nil
                store.clear(action: action)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(current != nil ? Color.secondary.opacity(0.75) : Color.secondary.opacity(0.2))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(current == nil)
            .help(LT("Отключить хоткей"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.032))
        )
    }

    private func startRecording(_ action: GlobalHotKeyManager.Action) {
        stopRecording()
        conflictMessage = nil
        recordingAction = action
        store.setRecordingPaused(true)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if Int(event.keyCode) == kVK_Escape {
                stopRecording()
                return nil
            }
            let pureMods = event.modifierFlags.intersection([.control, .option, .shift, .command])
            if (Int(event.keyCode) == kVK_Delete || Int(event.keyCode) == kVK_ForwardDelete) && pureMods.isEmpty {
                store.clear(action: action)
                stopRecording()
                return nil
            }
            guard let combo = HotKeyCombo.from(event: event) else {
                NSSound.beep()
                return nil
            }
            if let conflict = store.setCombo(combo, for: action) {
                conflictMessage = L(
                    "Комбинация \(combo.displayString) уже занята: «\(conflict.title)»",
                    "Shortcut \(combo.displayString) is already used by \"\(conflict.title)\""
                )
                NSSound.beep()
                return nil
            }
            conflictMessage = nil
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        recordingAction = nil
        store.setRecordingPaused(false)
    }
}
