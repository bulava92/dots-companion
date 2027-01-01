import AppKit
import SwiftUI

struct VoiceTTSCardView: View {
    @ObservedObject private var tts = VoiceTTSManager.shared
    @State private var enabled = VoiceTTSPrefs.enabled
    @State private var autoSpeak = VoiceTTSPrefs.autoSpeak
    @State private var muteOnCalls = VoiceTTSPrefs.muteOnCalls
    @State private var provider = VoiceTTSPrefs.provider
    @State private var modelText = VoiceTTSPrefs.activeModel(for: VoiceTTSPrefs.provider)
    @State private var voice = VoiceTTSPrefs.activeVoice(for: VoiceTTSPrefs.provider)
    @State private var instructions = VoiceTTSPrefs.instructions
    @State private var volume = VoiceTTSPrefs.volume
    @State private var localRate = VoiceTTSPrefs.localRate

    private var keyInfo: (key: String?, sourceLabel: String?) { provider.resolveAPIKeyWithSource() }
    private var hasKey: Bool { !provider.requiresAPIKey || keyInfo.key != nil }

    private var activeVoiceOptions: [(id: String, label: String)] {
        if provider == .elevenlabs {
            var base = tts.elevenLabsVoices.isEmpty ? provider.voicePresets : tts.elevenLabsVoices
            if !voice.isEmpty && !base.contains(where: { $0.id == voice }) {
                base.insert((voice, L("Из конфига (\(voice.prefix(8))…)", "From config (\(voice.prefix(8))…)")), at: 0)
            }
            return base
        }
        return provider.voicePresets
    }

    private func syncFieldsForProvider(_ p: VoiceTTSProvider) {
        modelText = VoiceTTSPrefs.activeModel(for: p)
        voice = VoiceTTSPrefs.activeVoice(for: p)
    }

    private func saveModel(_ value: String) {
        modelText = value
        switch provider {
        case .openai: VoiceTTSPrefs.openaiModel = value
        case .gemini: VoiceTTSPrefs.geminiModel = value
        case .elevenlabs: VoiceTTSPrefs.elevenLabsModel = value
        case .deepseek, .local: break
        }
    }

    private func saveVoice(_ value: String) {
        voice = value
        switch provider {
        case .openai: VoiceTTSPrefs.openaiVoice = value
        case .gemini: VoiceTTSPrefs.geminiVoice = value
        case .elevenlabs: VoiceTTSPrefs.elevenLabsVoice = value
        case .deepseek: VoiceTTSPrefs.deepSeekVoice = value
        case .local: VoiceTTSPrefs.localVoice = value
        }
    }

    var body: some View {
        SectionCard(title: LT("Озвучка (TTS)")) {
            VStack(alignment: .leading, spacing: 11) {
                SwitchRow(
                    title: LT("Включить озвучку голосом"),
                    isOn: Binding(
                        get: { enabled },
                        set: { val in
                            enabled = val
                            VoiceTTSPrefs.enabled = val
                            if !val { tts.stop() }
                        }
                    )
                )

                if enabled {
                    SwitchRow(
                        title: LT("Озвучивать карточки автоматически"),
                        isOn: Binding(
                            get: { autoSpeak },
                            set: { val in
                                autoSpeak = val
                                VoiceTTSPrefs.autoSpeak = val
                            }
                        )
                    )
                    SwitchRow(
                        title: LT("Молчать на созвонах и в «Не беспокоить»"),
                        isOn: Binding(
                            get: { muteOnCalls },
                            set: { val in
                                muteOnCalls = val
                                VoiceTTSPrefs.muteOnCalls = val
                            }
                        )
                    )

                    Divider().opacity(0.5)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(LT("Провайдер"))
                        CompactSegmentedPicker(
                            options: VoiceTTSProvider.allCases,
                            titleFor: { $0.title },
                            selection: Binding(
                                get: { provider },
                                set: { p in
                                    provider = p
                                    VoiceTTSPrefs.provider = p
                                    syncFieldsForProvider(p)
                                    tts.lastError = nil
                                }
                            )
                        )
                    }

                    HStack(spacing: 6) {
                        Circle()
                            .fill(hasKey ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text(
                            provider == .local
                                ? LT("Встроенный синтез речи macOS (офлайн, без ключа)")
                                : (hasKey
                                    ? L("Ключ найден (\(keyInfo.sourceLabel ?? provider.configPath))", "Key found (\(keyInfo.sourceLabel ?? provider.configPath))")
                                    : L("Ключ не найден в \(provider.configPath)", "Key not found in \(provider.configPath)"))
                        )
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, -2)

                    if provider == .deepseek {
                        Text(LT("DeepSeek TTS поддерживает EN, ZH, JA, KO и др. (русский официально пока не поддерживается)."))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !provider.modelPresets.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(LT("Модель"))
                                Spacer()
                                DotsDropdownMenu(title: LT("Выбрать пресет")) {
                                    ForEach(provider.modelPresets, id: \.self) { preset in
                                        Button(preset) { saveModel(preset) }
                                    }
                                }
                            }
                            TextField(
                                provider == .openai ? VoiceTTSPrefs.defaultOpenAIModel : (provider == .elevenlabs ? VoiceTTSPrefs.defaultElevenLabsModel : VoiceTTSPrefs.defaultGeminiModel),
                                text: Binding(
                                    get: { modelText },
                                    set: { saveModel($0) }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        }
                    }

                    HStack {
                        Text(LT("Голос"))
                        Spacer()
                        if provider == .elevenlabs && hasKey {
                            Button(tts.isLoadingElevenVoices ? LT("Загрузка…") : LT("Из аккаунта")) {
                                tts.refreshElevenLabsVoices()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .dotsInteractiveHover(cornerRadius: 6, scale: DotsHoverTokens.buttonScale)
                            .disabled(tts.isLoadingElevenVoices)
                        }
                        let presets = activeVoiceOptions
                        DotsDropdownPicker(
                            options: presets.map(\.id),
                            selection: Binding(
                                get: { voice },
                                set: { saveVoice($0) }
                            ),
                            titleFor: { id in presets.first(where: { $0.id == id })?.label ?? id },
                            minWidth: 160
                        )
                    }

                    if provider == .elevenlabs {
                        HStack(spacing: 8) {
                            Text("Voice ID")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            TextField(
                                VoiceTTSPrefs.defaultElevenLabsVoice,
                                text: Binding(
                                    get: { voice },
                                    set: { saveVoice($0) }
                                )
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                        }
                    }

                    if provider == .local {
                        HStack(spacing: 10) {
                            Text(LT("Скорость"))
                            Slider(
                                value: Binding(
                                    get: { localRate },
                                    set: { val in
                                        localRate = val
                                        VoiceTTSPrefs.localRate = val
                                    }
                                ),
                                in: 0.35...0.65
                            )
                            Text(String(format: "%.2f×", localRate / 0.50))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 42, alignment: .trailing)
                        }
                    } else if provider.supportsInstructions {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(LT("Инструкция (стиль и интонация)"))
                                Spacer()
                                if !instructions.isEmpty {
                                    Button(LT("Очистить")) {
                                        instructions = ""
                                        VoiceTTSPrefs.instructions = ""
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .dotsInteractiveHover(cornerRadius: 6, scale: DotsHoverTokens.buttonScale)
                                }
                            }
                            TextEditor(text: Binding(
                                get: { instructions },
                                set: { val in
                                    instructions = val
                                    VoiceTTSPrefs.instructions = val
                                }
                            ))
                            .font(.system(size: 12))
                            .frame(minHeight: 54, maxHeight: 78)
                            .padding(4)
                            .background(Color(nsColor: .textBackgroundColor).opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                            )
                            Text(LT("Опционально. Например: «Говори тепло, живо и лаконично»."))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 10) {
                        Text(LT("Громкость"))
                        Slider(
                            value: Binding(
                                get: { volume },
                                set: { val in
                                    volume = val
                                    VoiceTTSPrefs.volume = val
                                }
                            ),
                            in: 0.1...1.0
                        )
                        Text("\(Int(round(volume * 100)))%")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }

                    HStack(spacing: 8) {
                        PillButton(
                            title: tts.isLoading ? LT("Генерация…") : LT("Проверить голос"),
                            symbol: "speaker.wave.2.fill",
                            active: true,
                            compact: true
                        ) {
                            let sample = L("Привет! Я \(CompanionBranding.name()), готов озвучивать твои уведомления и таймеры.", "Hi! I'm \(CompanionBranding.name()), ready to speak your notifications and timers.")
                            tts.speak(sample, automatic: false)
                        }
                        .disabled(tts.isLoading || !hasKey)

                        if tts.isSpeaking || tts.isLoading {
                            PillButton(title: LT("Стоп"), compact: true) {
                                tts.stop()
                            }
                        }
                        Spacer()
                    }

                    if let err = tts.lastError {
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(LT("Когда выключено, компаньон работает без голосовых запросов к API."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12.5))
        }
    }
}

struct VoiceAndSoundTabView: View {
    @ObservedObject var model: ControlCenterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(
                title: LT("Звук и голос"),
                subtitle: LT("Озвучка карточек (OpenAI, Gemini, ElevenLabs, DeepSeek, macOS), сигналы и «Не беспокоить»")
            )

            VoiceTTSCardView()

            SectionCard(title: LT("Звук карточек и «Не беспокоить»")) {
                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        Text(LT("Звук карточки"))
                            .font(.system(size: 12.5))
                        Spacer()
                        DotsDropdownPicker(
                            options: CardChime.allCases,
                            selection: Binding(get: { model.cardChime }, set: { model.pickCardChime($0) }),
                            titleFor: { $0.title },
                            minWidth: 140
                        )
                    }

                    Divider().opacity(0.5)

                    HStack {
                        Text("\(LT("Не беспокоить")): \(model.dndSummary)")
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                    }
                    ChipFlowLayout(spacing: 7, lineSpacing: 7) {
                        PillButton(title: LT("Выкл"), active: !model.isDNDNow, tint: model.uiAccentColor, compact: true) {
                            model.setDND(until: 0)
                        }
                        PillButton(title: LT("30 мин"), active: model.dndRemaining > 0 && model.dndRemaining <= 1800, tint: .orange, compact: true) {
                            model.setDND(until: Date().timeIntervalSince1970 + 1800)
                        }
                        PillButton(title: LT("1 час"), active: model.dndRemaining > 1800, tint: .orange, compact: true) {
                            model.setDND(until: Date().timeIntervalSince1970 + 3600)
                        }
                        PillButton(title: LT("До отмены"), active: model.dndUntil < 0, tint: .orange, compact: true) {
                            model.setDND(until: -1)
                        }
                    }

                    SwitchRow(title: LT("Тихо на созвонах"), isOn: Binding(get: { model.quietCalls }, set: { model.setQuietCalls($0) }))
                    SwitchRow(
                        title: LT("Клик по питомцу мьютит микрофон"),
                        subtitle: LT("Когда микрофон активен или замьючен, одиночный клик переключает MUTE"),
                        isOn: Binding(get: { model.clickToMuteMic }, set: { model.setClickToMuteMic($0) })
                    )
                    if model.dotsEnabled {
                        SwitchRow(title: LT("Тихо в ChatGPT"), isOn: Binding(get: { model.quietChatGPT }, set: { model.setQuietChatGPT($0) }))
                    }
                }
            }
        }
    }
}
