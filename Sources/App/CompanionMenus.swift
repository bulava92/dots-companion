import AppKit
import Carbon.HIToolbox

// Menus, status bar item, card history, and hotkeys extracted from CompanionDelegate.
extension CompanionDelegate {
    func rightClick(_ event:NSEvent) {
        guard let p=panel,let view=p.contentView, region(at:p.convertPoint(toScreen:event.locationInWindow))=="face" else {return}
        showPetMenu(event,at:view)
    }
    func showPetMenu(_ event:NSEvent,at view:NSView) {
        let menu=NSMenu()
        populatePetMenu(menu, fromMenuBar: false)
        interacting=true
        menu.update()
        let menuSize = menu.size
        let clickScreen = view.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(clickScreen) })
            ?? view.window?.screen
            ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            let margin: CGFloat = 8
            var anchorX = clickScreen.x
            if anchorX + menuSize.width > vf.maxX - margin {
                anchorX = max(vf.minX + margin, vf.maxX - menuSize.width - margin)
            } else if anchorX < vf.minX + margin {
                anchorX = vf.minX + margin
            }
            var anchorY = clickScreen.y
            if anchorY - menuSize.height < vf.minY + margin {
                anchorY = min(vf.maxY - margin, vf.minY + menuSize.height + margin)
            } else if anchorY > vf.maxY - margin {
                anchorY = vf.maxY - margin
            }
            menu.popUp(positioning: nil, at: NSPoint(x: anchorX, y: anchorY), in: nil)
        } else {
            NSMenu.popUpContextMenu(menu,with:event,for:view)
        }
        interacting=false
        updateTracking()
    }
    func syncStatusItem() {
        let enabled = UserDefaults.standard.object(forKey: statusItemEnabledKey) == nil
            ? true : UserDefaults.standard.bool(forKey: statusItemEnabledKey)
        if !enabled {
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
                statusMenu = nil
            }
            return
        }
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
            statusMenu = menu
        }
        updateStatusItemAppearance()
    }
    func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }
        let dnd = isDNDCurrentlyActive()
        let symbolName: String
        let tooltip: String
        let displayName = CompanionBranding.name()
        if figure.dictating {
            symbolName = "mic.fill"
            tooltip = "\(displayName) · \(L("Диктовка", "Dictating"))"
        } else if dnd {
            symbolName = "moon.zzz.fill"
            tooltip = "\(displayName) · \(LT("Не беспокоить"))"
        } else if figure.isWorking {
            symbolName = "ellipsis.circle"
            tooltip = figure.workingStatus.map { "\(displayName) · \($0)" } ?? "\(displayName) · \(LT("В работе"))"
        } else if !figure.active {
            symbolName = "sparkles"
            tooltip = L("\(displayName) (спрятан)", "\(displayName) (hidden)")
        } else {
            symbolName = "sparkles"
            tooltip = displayName
        }
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip) {
            img.isTemplate = true
            button.image = img
        }
        button.contentTintColor = figure.dictating ? .systemGreen : nil
        button.alphaValue = figure.active ? 1.0 : 0.45
        button.toolTip = tooltip
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        menu.removeAllItems()
        populatePetMenu(menu, fromMenuBar: true)
    }
    private func populatePetMenu(_ menu: NSMenu, fromMenuBar: Bool) {
        if systemUtilities.anyModuleEnabled {
            systemUtilities.refreshFastFromDisk()
        }
        let hk = HotKeyStore.shared

        let controlItem = NSMenuItem(title: LT("Панель управления…"), action: #selector(openControlCenterAction), keyEquivalent: ",")
        controlItem.target = self
        menu.addItem(controlItem)

        if CompanionModulePrefs.aiBrainEnabled {
            let askItem = NSMenuItem(
                title: hk.withShortcutLabel(LT("Спроси Пикси…"), for: .aiQuickAsk),
                action: #selector(openAIQuickAskAction),
                keyEquivalent: ""
            )
            askItem.target = self
            menu.addItem(askItem)
        }

        if CompanionModulePrefs.dotsEnabled {
            let chat = NSMenuItem(
                title: hk.withShortcutLabel(LT("Открыть чат с Dots"), for: .openChat),
                action: #selector(openChatAction),
                keyEquivalent: ""
            )
            chat.target = self
            menu.addItem(chat)
        }

        if PetLinkManager.shared.enabled {
            let unread = PetLinkManager.shared.unreadCount
            let title = unread > 0 ? "\(LT("Мини-чат питомцев…")) (\(unread))" : LT("Мини-чат питомцев…")
            let petChat = NSMenuItem(title: title, action: #selector(openPetChatAction), keyEquivalent: "")
            petChat.target = self
            menu.addItem(petChat)
        }

        let shelfCount = PetShelfStore.shared.items.count
        let shelfTitle = shelfCount > 0 ? "\(LT("Кармашек…")) (\(shelfCount))" : LT("Кармашек…")
        let shelfItem = NSMenuItem(title: shelfTitle, action: #selector(openPetShelfAction), keyEquivalent: "")
        shelfItem.target = self
        menu.addItem(shelfItem)

        menu.addItem(.separator())

        let micBase = figure.micMuted ? LT("Включить микрофон") : LT("Выключить микрофон")
        let micItem = NSMenuItem(
            title: hk.withShortcutLabel(micBase, for: .toggleMicMute),
            action: #selector(toggleMicMuteAction),
            keyEquivalent: ""
        )
        micItem.target = self
        micItem.state = figure.micMuted ? .on : .off
        menu.addItem(micItem)

        menu.addItem(dndMenuItem())
        menu.addItem(toolsSubmenuItem())

        menu.addItem(.separator())

        let visBase = figure.active ? LT("Спрятать питомца") : LT("Показать питомца")
        let toggleVis = NSMenuItem(
            title: hk.withShortcutLabel(visBase, for: .toggleVisibility),
            action: #selector(toggleVisibilityFromBar),
            keyEquivalent: ""
        )
        toggleVis.target = self
        menu.addItem(toggleVis)

        if fromMenuBar {
            let updateTitle: String
            switch AppUpdater.shared.state {
            case .available(let rel), .downloading(let rel, _), .installing(let rel):
                updateTitle = L("Обновить до v\(rel.version)…", "Update to v\(rel.version)…")
            case .checking:
                updateTitle = LT("Проверка…")
            default:
                updateTitle = LT("Проверить обновления…")
            }
            let updateItem = NSMenuItem(title: updateTitle, action: #selector(checkForUpdatesAction), keyEquivalent: "")
            updateItem.target = self
            updateItem.isEnabled = !AppUpdater.shared.state.isBusy
            menu.addItem(updateItem)
        }

        let close = NSMenuItem(title: LT("Выйти"), action: #selector(quit), keyEquivalent: "q")
        close.target = self
        menu.addItem(close)
    }
    private func toolsSubmenuItem() -> NSMenuItem {
        let hk = HotKeyStore.shared
        let item = NSMenuItem(title: LT("Инструменты"), action: nil, keyEquivalent: "")
        let sub = NSMenu(title: LT("Инструменты"))

        let qt = QuickTimerManager.shared.controller
        let qtTitle: String
        if qt.activeCount > 1 {
            qtTitle = L("Быстрые таймеры (\(qt.activeCount) · \(qt.formattedTime))…", "Quick Timers (\(qt.activeCount) · \(qt.formattedTime))…")
        } else if qt.isActive {
            qtTitle = L("Быстрый таймер (\(qt.formattedTime))…", "Quick Timer (\(qt.formattedTime))…")
        } else {
            qtTitle = hk.withShortcutLabel(LT("Быстрый таймер…"), for: .quickTimer)
        }
        let qtItem = NSMenuItem(title: qtTitle, action: #selector(toggleQuickTimerInputAction), keyEquivalent: "")
        qtItem.target = self
        sub.addItem(qtItem)

        sub.addItem(quickPomodoroMenuItem())

        let clean = CleanModeManager.shared
        let cleanTitle = clean.isActive
            ? L("Протирка активна (\(clean.remainingSeconds)с)", "Clean Mode active (\(clean.remainingSeconds)s)")
            : LT("Протереть клавиатуру (30с)")
        let cleanItem = NSMenuItem(title: cleanTitle, action: #selector(startCleanModeAction), keyEquivalent: "")
        cleanItem.target = self
        cleanItem.isEnabled = !clean.isActive
        sub.addItem(cleanItem)

        let pinClipItem = NSMenuItem(
            title: hk.withShortcutLabel(LT("Закрепить буфер в Кармашек"), for: .pinClipboard),
            action: #selector(pinClipboardToShelfAction),
            keyEquivalent: ""
        )
        pinClipItem.target = self
        sub.addItem(pinClipItem)

        let dictateItem = NSMenuItem(
            title: hk.withShortcutLabel(L("Голосовой ввод в любое приложение", "Dictate into any app"), for: .dictate),
            action: #selector(toggleVoiceDictationAction),
            keyEquivalent: ""
        )
        dictateItem.target = self
        sub.addItem(dictateItem)
        sub.addItem(dictationLanguageMenuItem())

        if CompanionModulePrefs.aiBrainEnabled {
            sub.addItem(.separator())
            let voiceAskItem = NSMenuItem(
                title: hk.withShortcutLabel(LT("Голосовой запрос"), for: .aiVoiceInput),
                action: #selector(startAIVoiceInputAction),
                keyEquivalent: ""
            )
            voiceAskItem.target = self
            sub.addItem(voiceAskItem)

            let clipAskItem = NSMenuItem(
                title: hk.withShortcutLabel(LT("Разобрать буфер"), for: .aiExplainSelection),
                action: #selector(openAIForClipboardAction),
                keyEquivalent: ""
            )
            clipAskItem.target = self
            sub.addItem(clipAskItem)
        }

        let hasLid = systemUtilities.lidAwakeModuleEnabled && systemUtilities.lidAwake.installed
        let hasMag = systemUtilities.magSafeModuleEnabled && systemUtilities.magSafe.installed
        if hasLid || hasMag {
            sub.addItem(.separator())
            if hasLid { sub.addItem(quickLidAwakeMenuItem()) }
            if hasMag { sub.addItem(quickMagSafeMenuItem()) }
        }

        sub.addItem(.separator())
        sub.addItem(lastCardMenuItem())

        if let customPetsItem = customPetsMenuItem() {
            sub.addItem(customPetsItem)
        }

        if CompanionModulePrefs.dotsEnabled && figure.isWorking {
            sub.addItem(.separator())
            let stopWork = NSMenuItem(title: LT("Сбросить статус «В работе»"), action: #selector(resetWorkingStatus), keyEquivalent: "")
            stopWork.target = self
            sub.addItem(stopWork)
        }

        item.submenu = sub
        return item
    }
    func loadCardHistory(defaults:UserDefaults = .standard) {
        guard let data = defaults.data(forKey: cardHistoryKey),
              let items = try? JSONDecoder().decode([CardSnapshot].self, from: data) else { return }
        cardHistory = Array(items.prefix(maxCardHistoryCount))
    }
    func recordCard(_ snapshot:CardSnapshot, persist:Bool = true, defaults:UserDefaults = .standard) {
        if let first = cardHistory.first,
           first.text == snapshot.text && first.style == snapshot.style && first.filename == snapshot.filename {
            cardHistory[0] = snapshot
        } else {
            cardHistory.insert(snapshot, at: 0)
            if cardHistory.count > maxCardHistoryCount {
                cardHistory = Array(cardHistory.prefix(maxCardHistoryCount))
            }
        }
        if persist, let data = try? JSONEncoder().encode(cardHistory) {
            defaults.set(data, forKey: cardHistoryKey)
        }
    }
    func cardHistoryMenuItem()->NSMenuItem {
        let title = cardHistory.isEmpty ? LT("История карточек") : "\(LT("История карточек")) (\(cardHistory.count))"
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: item.title)
        if cardHistory.isEmpty {
            let empty = NSMenuItem(title: LT("Пока пусто"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            for (idx, entry) in cardHistory.enumerated() {
                let firstLine = entry.text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? entry.text
                let clipped = firstLine.count > 36 ? String(firstLine.prefix(35)) + "…" : firstLine
                let row = NSMenuItem(title: "\(formatter.string(from: entry.at)) · \(clipped)", action: #selector(reopenHistoryCard(_:)), keyEquivalent: "")
                row.target = self
                row.tag = idx
                menu.addItem(row)
            }
            menu.addItem(.separator())
            let clear = NSMenuItem(title: LT("Очистить историю"), action: #selector(clearCardHistory), keyEquivalent: "")
            clear.target = self
            menu.addItem(clear)
        }
        item.submenu = menu
        return item
    }
    func dndMenuItem(defaults:UserDefaults = .standard, now:TimeInterval = Date().timeIntervalSince1970)->NSMenuItem {
        let until = defaults.double(forKey: dndUntilKey)
        let active = isDNDActive(until: until, now: now)
        let title: String
        if until < 0 {
            title = LT("Не беспокоить (вкл)")
        } else if active {
            let mins = max(1, Int(ceil((until - now) / 60)))
            title = L("Не беспокоить (ещё \(mins) мин)", "Do Not Disturb (\(mins) min left)")
        } else {
            title = LT("Не беспокоить")
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        let off = NSMenuItem(title: LT("Выключено"), action: #selector(setDNDOff), keyEquivalent: "")
        off.target = self; off.state = !active ? .on : .off
        menu.addItem(off)
        let m30 = NSMenuItem(title: LT("На 30 минут"), action: #selector(setDND30Minutes), keyEquivalent: "")
        m30.target = self; m30.state = (active && until > 0 && (until - now) <= 1860) ? .on : .off
        menu.addItem(m30)
        let h1 = NSMenuItem(title: LT("На 1 час"), action: #selector(setDND1Hour), keyEquivalent: "")
        h1.target = self; h1.state = (active && until > 0 && (until - now) > 1860) ? .on : .off
        menu.addItem(h1)
        let forever = NSMenuItem(title: LT("До отмены"), action: #selector(setDNDForever), keyEquivalent: "")
        forever.target = self; forever.state = until < 0 ? .on : .off
        menu.addItem(forever)
        menu.addItem(.separator())
        let quietCalls = NSMenuItem(title: LT("Тихо на созвонах"), action: #selector(toggleQuietCalls), keyEquivalent: "")
        quietCalls.target = self
        quietCalls.state = (defaults.object(forKey: quietCallsKey) == nil ? true : defaults.bool(forKey: quietCallsKey)) ? .on : .off
        menu.addItem(quietCalls)
        if CompanionModulePrefs.dotsEnabled {
            let quietChat = NSMenuItem(title: LT("Тихо в ChatGPT"), action: #selector(toggleQuietCards), keyEquivalent: "")
            quietChat.target = self
            quietChat.state = defaults.bool(forKey: quietCardsKey) ? .on : .off
            menu.addItem(quietChat)
        }
        item.submenu = menu
        return item
    }
    func lastCardMenuItem()->NSMenuItem {
        let item=NSMenuItem(title:LT("Последняя карточка"),action:#selector(reopenLastCard),keyEquivalent:"")
        item.target=self
        item.isEnabled=lastPresentedCard != nil
        return item
    }
    @objc func validateMenuItem(_ item:NSMenuItem)->Bool {
        if item.action == #selector(reopenLastCard) {return lastPresentedCard != nil}
        return true
    }
    func presentSnapshot(_ card:CardSnapshot) {
        if !figure.active { setVisibility(true) }
        cardRenderRevision+=1
        restoringLastCard=true
        manualCardVisible=true
        figure.restoreCard(text:card.text,style:card.style,filename:card.filename,senderName:card.senderName,reactionEffect:card.reactionEffect,fromPeer:card.fromPeer)
        restoringLastCard=false
        renderCard(card.text)
    }
    @objc func reopenLastCard() {
        guard let card=lastPresentedCard else {return}
        presentSnapshot(card)
    }
    @objc private func reopenHistoryCard(_ sender:NSMenuItem) {
        guard cardHistory.indices.contains(sender.tag) else { return }
        presentSnapshot(cardHistory[sender.tag])
    }
    @objc func clearCardHistory() {
        cardHistory.removeAll()
        UserDefaults.standard.removeObject(forKey: cardHistoryKey)
    }
    func animationsMenuItem()->NSMenuItem {
        let item = NSMenuItem(title: LT("Анимации"), action: nil, keyEquivalent: "")
        let menu = NSMenu(title: LT("Анимации"))
        let presets: [(String, Effect)] = [
            (LT("Подмигнуть"), .wink),
            (LT("Помахать"), .wave),
            (LT("Подпрыгнуть"), .hop),
            (LT("Пируэт"), .pirouette),
            (LT("Сальто"), .backflip),
            (LT("Конфетти"), .confetti)
        ]
        for (title, effect) in presets {
            let entry = NSMenuItem(title: title, action: #selector(playAnimationFromMenu(_:)), keyEquivalent: "")
            entry.representedObject = effect.rawValue
            entry.target = self
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        for motion in SignatureMotion.allCases {
            let entry = NSMenuItem(title: motion.title, action: #selector(playAnimationFromMenu(_:)), keyEquivalent: "")
            entry.representedObject = motion.rawValue
            entry.target = self
            menu.addItem(entry)
        }
        item.submenu = menu
        return item
    }
    @objc private func playAnimationFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let effect = Effect(rawValue: raw) else { return }
        if !figure.active { revealPet() }
        figure.act(Command(id: UUID(), kind: effect, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
    }
    @objc func toggleVisibilityFromBar() {
        if figure.active { setVisibility(false) }
        else { revealPet() }
    }
    @objc private func openChatAction() { openChat() }
    @objc private func startCleanModeAction() { CleanModeManager.shared.start(seconds: 30) }
    @objc private func resetWorkingStatus() { figure.stopWorking() }
    @objc func toggleStatusItem() {
        let current = UserDefaults.standard.object(forKey: statusItemEnabledKey) == nil
            ? true : UserDefaults.standard.bool(forKey: statusItemEnabledKey)
        UserDefaults.standard.set(!current, forKey: statusItemEnabledKey)
        syncStatusItem()
    }
    func syncHotKeys() {
        ClipboardHistoryStore.shared.syncMonitoring()
        CalendarReminderMonitor.shared.start(delegate: self)
        HotKeyStore.shared.onChange = { [weak self] in
            self?.syncHotKeys()
        }
        let enabled = UserDefaults.standard.object(forKey: globalHotKeysEnabledKey) == nil
            ? true : UserDefaults.standard.bool(forKey: globalHotKeysEnabledKey)
        if !enabled || HotKeyStore.shared.isRecordingPaused {
            hotKeys?.unregister()
            if !enabled { hotKeys = nil }
            return
        }
        if hotKeys == nil {
            hotKeys = GlobalHotKeyManager { [weak self] action in
                guard let self else { return }
                switch action {
                case .openChat:
                    if CompanionModulePrefs.dotsEnabled {
                        self.openChat()
                    } else if PetLinkManager.shared.enabled {
                        self.openPetChatWindow()
                    }
                case .toggleVisibility:
                    self.toggleVisibilityFromBar()
                case .toggleMicMute:
                    self.toggleMicMuteAction()
                case .quickTimer:
                    self.toggleQuickTimerInputAction()
                case .aiQuickAsk:
                    if CompanionModulePrefs.aiBrainEnabled { self.toggleAIQuickAsk() }
                case .aiExplainSelection:
                    if CompanionModulePrefs.aiBrainEnabled { self.openAIForClipboard() }
                case .aiVoiceInput:
                    if CompanionModulePrefs.aiBrainEnabled { self.startAIVoiceInput() }
                case .pinClipboard:
                    self.pinClipboardToShelfAction()
                case .dictate:
                    self.toggleVoiceDictation()
                }
            }
        }
        hotKeys?.register()
    }
    @objc func toggleGlobalHotKeys() {
        let current = UserDefaults.standard.object(forKey: globalHotKeysEnabledKey) == nil
            ? true : UserDefaults.standard.bool(forKey: globalHotKeysEnabledKey)
        UserDefaults.standard.set(!current, forKey: globalHotKeysEnabledKey)
        syncHotKeys()
    }
    @objc func toggleMusicReaction() {
        let current = UserDefaults.standard.object(forKey: musicReactionEnabledKey) == nil
            ? true : UserDefaults.standard.bool(forKey: musicReactionEnabledKey)
        let next = !current
        UserDefaults.standard.set(next, forKey: musicReactionEnabledKey)
        if !next { figure.setMusicPlaying(false) }
    }
    func customPetsMenuItem() -> NSMenuItem? {
        let store = CustomPetStore.shared
        guard !store.pets.isEmpty else { return nil }
        let activeId = store.activePetId
        let title = activeId != nil
            ? "\(LT("Свои питомцы")) (\(store.pets.count))"
            : LT("Свои питомцы")
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: LT("Свои питомцы"))
        for pet in store.pets {
            let entry = NSMenuItem(title: "✦ \(pet.name)", action: #selector(selectCustomPetFromMenu(_:)), keyEquivalent: "")
            entry.representedObject = pet.id
            entry.target = self
            entry.state = pet.id == activeId ? .on : .off
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let standard = NSMenuItem(title: LT("Базовый скин"), action: #selector(selectStandardSkinFromMenu), keyEquivalent: "")
        standard.target = self
        standard.state = activeId == nil ? .on : .off
        menu.addItem(standard)
        item.submenu = menu
        return item
    }
    @objc private func selectCustomPetFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        CustomPetStore.shared.select(id: id)
        PetLinkManager.shared.refreshProfileOnServer()
    }
    @objc private func selectStandardSkinFromMenu() {
        CustomPetStore.shared.select(id: nil)
        PetLinkManager.shared.refreshProfileOnServer()
    }
    func appearanceMenuItem(defaults: UserDefaults = .standard) -> NSMenuItem {
        let item = NSMenuItem(title: LT("Внешность"), action: nil, keyEquivalent: "")
        let menu = NSMenu(title: LT("Внешность"))
        let activeCustomId = CustomPetStore.shared.activePetId
        let pickedSkin = BotSkin.selected(in: defaults)
        for skin in BotSkin.allCases {
            let entry = NSMenuItem(title: skin.title, action: #selector(selectSkin(_:)), keyEquivalent: "")
            entry.representedObject = skin.rawValue
            entry.target = self
            entry.state = (activeCustomId == nil && skin == pickedSkin) ? .on : .off
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let pickedColor = BotEyeColor.selected(in: defaults)
        for color in BotEyeColor.allCases {
            let entry = NSMenuItem(title: "\(LT("Глаза")): \(color.title)", action: #selector(selectEyeColor(_:)), keyEquivalent: "")
            entry.representedObject = color.rawValue
            entry.target = self
            entry.state = color == pickedColor ? .on : .off
            menu.addItem(entry)
        }
        item.submenu = menu
        return item
    }
    @objc private func selectSkin(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let skin = BotSkin(rawValue: raw) else { return }
        CustomPetStore.shared.select(id: nil)
        UserDefaults.standard.set(skin.rawValue, forKey: BotSkin.key)
        figure.skin = skin
        PetLinkManager.shared.refreshProfileOnServer()
    }
    @objc private func selectEyeColor(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let color = BotEyeColor(rawValue: raw) else { return }
        UserDefaults.standard.set(color.rawValue, forKey: BotEyeColor.key)
        figure.eyeColor = color
    }
    func pomodoroMenuItem() -> NSMenuItem {
        let p = figure.pomodoro
        let title: String
        if p.isActive {
            let tag = p.paused ? LT("Пауза").lowercased() : p.phase.shortLabel
            title = "\(LT("Помодоро")) (\(tag) \(p.formattedTime) • \(max(1, p.currentPeriod))/\(p.config.periods))"
        } else {
            title = "\(LT("Помодоро")) (\(p.config.workMinutes)/\(p.config.breakMinutes) \(LT("мин")))"
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: LT("Помодоро"))

        let toggle = NSMenuItem(title: p.isActive ? LT("Стоп") : LT("Старт"), action: #selector(togglePomodoroStartStop), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        if p.isActive {
            let pauseItem = NSMenuItem(title: p.paused ? LT("Продолжить") : LT("Пауза"), action: #selector(togglePomodoroPause), keyEquivalent: "")
            pauseItem.target = self
            menu.addItem(pauseItem)

            let skipItem = NSMenuItem(title: LT("Следующий этап"), action: #selector(skipPomodoroPhase), keyEquivalent: "")
            skipItem.target = self
            menu.addItem(skipItem)
        }

        let showItem = NSMenuItem(title: LT("Показывать таймер"), action: #selector(togglePomodoroHUD), keyEquivalent: "")
        showItem.target = self
        showItem.state = p.config.showTimer ? .on : .off
        menu.addItem(showItem)

        menu.addItem(.separator())

        // 1. Work duration
        let workItem = NSMenuItem(title: "\(LT("Работа")): \(p.config.workMinutes) \(LT("мин"))", action: nil, keyEquivalent: "")
        let workMenu = NSMenu(title: LT("Работа"))
        for m in PomodoroConfig.workPresets {
            let e = NSMenuItem(title: "\(m) \(LT("мин"))", action: #selector(setPomodoroWorkMinutes(_:)), keyEquivalent: "")
            e.tag = m; e.target = self; e.state = p.config.workMinutes == m ? .on : .off
            workMenu.addItem(e)
        }
        workItem.submenu = workMenu
        menu.addItem(workItem)

        // 2. Short break duration
        let breakItem = NSMenuItem(title: "\(LT("Перерыв")): \(p.config.breakMinutes) \(LT("мин"))", action: nil, keyEquivalent: "")
        let breakMenu = NSMenu(title: LT("Перерыв"))
        for m in PomodoroConfig.breakPresets {
            let e = NSMenuItem(title: "\(m) \(LT("мин"))", action: #selector(setPomodoroBreakMinutes(_:)), keyEquivalent: "")
            e.tag = m; e.target = self; e.state = p.config.breakMinutes == m ? .on : .off
            breakMenu.addItem(e)
        }
        breakItem.submenu = breakMenu
        menu.addItem(breakItem)

        // 3. Periods count
        let periodsItem = NSMenuItem(title: "\(LT("Периодов работы")): \(p.config.periods)", action: nil, keyEquivalent: "")
        let periodsMenu = NSMenu(title: LT("Периодов работы"))
        for n in PomodoroConfig.periodPresets {
            let e = NSMenuItem(title: "\(n)", action: #selector(setPomodoroPeriods(_:)), keyEquivalent: "")
            e.tag = n; e.target = self; e.state = p.config.periods == n ? .on : .off
            periodsMenu.addItem(e)
        }
        periodsItem.submenu = periodsMenu
        menu.addItem(periodsItem)

        // 4. Long break duration
        let longItem = NSMenuItem(title: "\(LT("Большой перерыв")): \(p.config.longBreakMinutes) \(LT("мин"))", action: nil, keyEquivalent: "")
        let longMenu = NSMenu(title: LT("Большой перерыв"))
        for m in PomodoroConfig.longBreakPresets {
            let e = NSMenuItem(title: "\(m) \(LT("мин"))", action: #selector(setPomodoroLongBreakMinutes(_:)), keyEquivalent: "")
            e.tag = m; e.target = self; e.state = p.config.longBreakMinutes == m ? .on : .off
            longMenu.addItem(e)
        }
        longItem.submenu = longMenu
        menu.addItem(longItem)

        menu.addItem(.separator())

        // 6. Separate sounds for work & break
        let workSoundItem = NSMenuItem(title: "\(LT("Звук работы")): \(p.config.workSound.title)", action: nil, keyEquivalent: "")
        let workSoundMenu = NSMenu(title: LT("Звук работы"))
        for chime in CardChime.allCases {
            let e = NSMenuItem(title: chime.title, action: #selector(setPomodoroWorkSound(_:)), keyEquivalent: "")
            e.representedObject = chime.rawValue; e.target = self; e.state = p.config.workSound == chime ? .on : .off
            workSoundMenu.addItem(e)
        }
        workSoundItem.submenu = workSoundMenu
        menu.addItem(workSoundItem)

        let breakSoundItem = NSMenuItem(title: "\(LT("Звук перерыва")): \(p.config.breakSound.title)", action: nil, keyEquivalent: "")
        let breakSoundMenu = NSMenu(title: LT("Звук перерыва"))
        for chime in CardChime.allCases {
            let e = NSMenuItem(title: chime.title, action: #selector(setPomodoroBreakSound(_:)), keyEquivalent: "")
            e.representedObject = chime.rawValue; e.target = self; e.state = p.config.breakSound == chime ? .on : .off
            breakSoundMenu.addItem(e)
        }
        breakSoundItem.submenu = breakSoundMenu
        menu.addItem(breakSoundItem)

        item.submenu = menu
        return item
    }
    @objc func togglePomodoroStartStop() {
        if figure.pomodoro.isActive {
            figure.pomodoro.stop()
        } else {
            figure.pomodoro.start()
            let quiet = isDNDCurrentlyActive() || (UserDefaults.standard.bool(forKey: quietCallsKey) && isCallActive())
            if !quiet { playCardChime(figure.pomodoro.config.workSound, volume: 0.38) }
        }
    }
    @objc func togglePomodoroPause() { figure.pomodoro.togglePause() }
    @objc func skipPomodoroPhase() { figure.pomodoro.skipPhase() }
    @objc private func togglePomodoroHUD() {
        figure.pomodoro.updateConfig { $0.showTimer.toggle() }
    }
    @objc private func setPomodoroWorkMinutes(_ sender: NSMenuItem) {
        figure.pomodoro.updateConfig { $0.workMinutes = max(1, sender.tag) }
    }
    @objc private func setPomodoroBreakMinutes(_ sender: NSMenuItem) {
        figure.pomodoro.updateConfig { $0.breakMinutes = max(1, sender.tag) }
    }
    @objc private func setPomodoroPeriods(_ sender: NSMenuItem) {
        figure.pomodoro.updateConfig { $0.periods = max(1, sender.tag) }
    }
    @objc private func setPomodoroLongBreakMinutes(_ sender: NSMenuItem) {
        figure.pomodoro.updateConfig { $0.longBreakMinutes = max(1, sender.tag) }
    }
    @objc private func setPomodoroWorkSound(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let chime = CardChime(rawValue: raw) else { return }
        figure.pomodoro.updateConfig { $0.workSound = chime }
        playCardChime(chime, volume: 0.4)
    }
    @objc private func setPomodoroBreakSound(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let chime = CardChime(rawValue: raw) else { return }
        figure.pomodoro.updateConfig { $0.breakSound = chime }
        playCardChime(chime, volume: 0.4)
    }
    @objc private func setDNDOff() { applyDND(until: 0) }
    @objc private func setDND30Minutes() { applyDND(until: Date().timeIntervalSince1970 + 1800) }
    @objc private func setDND1Hour() { applyDND(until: Date().timeIntervalSince1970 + 3600) }
    @objc private func setDNDForever() { applyDND(until: -1) }
    @objc func checkForUpdatesAction() {
        openControlCenter(tab: .overview)
        if let rel = AppUpdater.shared.state.availableRelease {
            AppUpdater.shared.bannerDismissed = false
            _ = rel
        } else {
            AppUpdater.shared.triggerManualCheck()
        }
    }

    func quickPomodoroMenuItem() -> NSMenuItem {
        let p = figure.pomodoro
        let title: String
        if p.isActive {
            let tag = p.paused ? LT("Пауза").lowercased() : p.phase.shortLabel
            title = "\(LT("Помодоро")): \(tag) \(p.formattedTime)"
        } else {
            title = LT("Помодоро")
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: LT("Помодоро"))

        let toggle = NSMenuItem(title: p.isActive ? LT("Стоп") : "\(LT("Старт")) (\(p.config.workMinutes) \(LT("мин")))", action: #selector(togglePomodoroStartStop), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)

        if p.isActive {
            let pause = NSMenuItem(title: p.paused ? LT("Продолжить") : LT("Пауза"), action: #selector(togglePomodoroPause), keyEquivalent: "")
            pause.target = self
            menu.addItem(pause)

            let skip = NSMenuItem(title: LT("Следующий этап"), action: #selector(skipPomodoroPhase), keyEquivalent: "")
            skip.target = self
            menu.addItem(skip)
        }

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: LT("Настроить Помодоро…"), action: #selector(openPomodoroSettingsAction), keyEquivalent: "")
        prefs.target = self
        menu.addItem(prefs)

        item.submenu = menu
        return item
    }

    func quickLidAwakeMenuItem() -> NSMenuItem {
        let lid = systemUtilities.lidAwake
        let item = NSMenuItem(title: "Lid Awake: \(lid.shortStatusLabel)", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Lid Awake")

        let onItem = NSMenuItem(title: LT("Включить постоянно"), action: #selector(quickLidAwakeOn), keyEquivalent: "")
        onItem.target = self
        onItem.state = (lid.isEnabled && !lid.isTemporary) ? .on : .off
        menu.addItem(onItem)

        let offItem = NSMenuItem(title: LT("Выключить"), action: #selector(quickLidAwakeOff), keyEquivalent: "")
        offItem.target = self
        offItem.state = !lid.isEnabled ? .on : .off
        menu.addItem(offItem)

        menu.addItem(.separator())
        let m15 = NSMenuItem(title: LT("На 15 минут"), action: #selector(quickLidAwake15m), keyEquivalent: "")
        m15.target = self
        menu.addItem(m15)

        let h1 = NSMenuItem(title: LT("На 1 час"), action: #selector(quickLidAwake1h), keyEquivalent: "")
        h1.target = self
        menu.addItem(h1)

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: LT("Настройки Lid Awake…"), action: #selector(openLidAwakeSettingsAction), keyEquivalent: "")
        prefs.target = self
        menu.addItem(prefs)

        item.submenu = menu
        return item
    }

    func quickMagSafeMenuItem() -> NSMenuItem {
        let ms = systemUtilities.magSafe
        let item = NSMenuItem(title: "MagSafe LED: \(ms.currentMode.shortTitle)", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "MagSafe LED")

        let quickModes: [MagSafeLEDMode] = [.system, .off, .green, .orange]
        for mode in quickModes {
            let entry = NSMenuItem(title: mode.title, action: #selector(quickMagSafeMode(_:)), keyEquivalent: "")
            entry.representedObject = mode.rawValue
            entry.target = self
            entry.state = ms.currentMode == mode ? .on : .off
            menu.addItem(entry)
        }

        menu.addItem(.separator())
        let prefs = NSMenuItem(title: LT("Настройки MagSafe…"), action: #selector(openMagSafeSettingsAction), keyEquivalent: "")
        prefs.target = self
        menu.addItem(prefs)

        item.submenu = menu
        return item
    }

    @objc private func quickLidAwakeOn() { systemUtilities.lidAwakeEnable() }
    @objc private func quickLidAwakeOff() { systemUtilities.lidAwakeDisable() }
    @objc private func quickLidAwake15m() { systemUtilities.lidAwakeTemporary(seconds: 900) }
    @objc private func quickLidAwake1h() { systemUtilities.lidAwakeTemporary(seconds: 3600) }

    @objc private func quickMagSafeMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = MagSafeLEDMode(rawValue: raw) else { return }
        systemUtilities.magSafeSetMode(mode)
    }
}
