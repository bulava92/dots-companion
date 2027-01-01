import AppKit
import ApplicationServices
import Combine
import SwiftUI

let dictationLocaleKey = "dictation-locale"

@MainActor private var dictationWatch: AnyCancellable?

extension CompanionDelegate {
    @objc func toggleVoiceDictationAction() { toggleVoiceDictation() }

    @objc func setDictationLocaleAction(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.representedObject as? String ?? "", forKey: dictationLocaleKey)
    }

    func dictationLanguageMenuItem() -> NSMenuItem {
        let current = UserDefaults.standard.string(forKey: dictationLocaleKey) ?? ""
        let item = NSMenuItem(title: L("Язык диктовки", "Dictation language"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let options: [(String, String)] = [
            (L("Как в настройках ИИ", "Same as AI settings"), ""),
            ("Русский", "ru-RU"),
            ("English", "en-US")
        ]
        for (title, id) in options {
            let entry = NSMenuItem(title: title, action: #selector(setDictationLocaleAction(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = id
            entry.state = id == current ? .on : .off
            submenu.addItem(entry)
        }
        item.submenu = submenu
        return item
    }

    /// Global voice dictation: speak, and the text is typed into whatever app has focus.
    func toggleVoiceDictation() {
        let voice = AIVoiceInputController.shared
        if voice.isListening {
            voice.stopAndFinish()
            return
        }
        guard voice.state != .transcribing else { return }
        var began = false
        dictationWatch = voice.$state.dropFirst().receive(on: RunLoop.main).sink { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch state {
                case .listening, .transcribing:
                    if !began, LivePortraitStore.shared.isActiveOnScreen {
                        LivePortraitStore.shared.triggerReaction(.curious)
                    }
                    began = true
                    self.figure.dictating = true
                    self.updateStatusItemAppearance()
                case .idle:
                    self.endDictationIndication()
                case .error(let message):
                    self.endDictationIndication()
                    self.showDictationCard(message)
                }
            }
        }
        let savedLocale = UserDefaults.standard.string(forKey: dictationLocaleKey) ?? ""
        voice.startListening(autoSubmit: true, locale: savedLocale.isEmpty ? nil : savedLocale) { [weak self] text in
            if LivePortraitStore.shared.isActiveOnScreen { LivePortraitStore.shared.triggerReaction(.nod) }
            self?.insertDictatedText(text)
        }
    }

    private func endDictationIndication() {
        figure.dictating = false
        dictationWatch = nil
        updateStatusItemAppearance()
    }

    private func insertDictatedText(_ text: String) {
        guard AXIsProcessTrusted() else {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            showDictationCard(L("Скопировала текст в буфер — чтобы я печатала сама, разреши Универсальный доступ",
                                "Copied to clipboard — allow Accessibility so I can type for you"))
            return
        }
        let units = Array(text.utf16)
        DispatchQueue.global(qos: .userInitiated).async {
            let source = CGEventSource(stateID: .combinedSessionState)
            var start = 0
            while start < units.count {
                var end = min(start + 16, units.count)
                if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
                let chunk = Array(units[start..<end])
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    event?.flags = []
                    chunk.withUnsafeBufferPointer {
                        event?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: $0.baseAddress)
                    }
                    event?.post(tap: .cghidEventTap)
                }
                start = end
                usleep(3000)
            }
        }
    }

    private func showDictationCard(_ text: String) {
        figure.act(Command(
            id: UUID(),
            kind: .card,
            text: text,
            expiresAt: Date().timeIntervalSince1970 + 6,
            style: .note
        ))
    }
}

/// Badge on Pixie while dictating: mic with a ring that follows the voice level,
/// switching to a waveform while the text is being recognised.
struct DictationBadge: View {
    let size: CGFloat
    @ObservedObject private var voice = AIVoiceInputController.shared

    var body: some View {
        let transcribing = voice.state == .transcribing
        let tint = transcribing ? Color(red: 0.98, green: 0.72, blue: 0.22) : Color(red: 0.16, green: 0.78, blue: 0.56)
        ZStack {
            Circle()
                .stroke(tint.opacity(0.55), lineWidth: 2)
                .scaleEffect(1 + min(1, voice.audioLevel) * 0.9)
            Circle()
                .fill(tint)
                .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.5))
                .shadow(color: tint.opacity(0.6), radius: 5, y: 1)
            Image(systemName: transcribing ? "waveform" : "mic.fill")
                .font(.system(size: size * 0.52, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.12), value: voice.audioLevel)
    }
}
