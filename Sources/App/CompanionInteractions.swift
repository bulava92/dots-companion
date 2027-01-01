import AppKit
import ServiceManagement

extension CompanionDelegate {
    private func prepareIncomingPeer(_ motion: Effect = .hop) -> Bool {
        let chatOpen = petChatWindow?.isOpenOnScreen == true && !PetLinkManager.shared.lastIncomingIsBackgroundRoom
        guard !shouldSuppressIncomingCards(), !chatOpen else { return false }
        if !figure.active { revealPet() }
        if isTucked { moveDock(tucked: false, animated: true) }
        figure.act(Command(id: UUID(), kind: motion, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
        return true
    }

    func setupPetLink() {
        let link = PetLinkManager.shared
        link.profileProvider = { [weak self] in
            let name = CompanionBranding.name()
            let skin = self?.figure.skin.rawValue ?? BotSkin.selected().rawValue
            let eye = self?.figure.eyeColor.rawValue ?? BotEyeColor.selected().rawValue
            return (name, skin, eye)
        }
        link.onIncomingReaction = { [weak self] fromPeerId, fromName, isDirect, effectRaw, caption in
            guard let self else { return }
            let chatOpen = self.petChatWindow?.isOpenOnScreen == true && !PetLinkManager.shared.lastIncomingIsBackgroundRoom
            if !chatOpen {
                if !self.figure.active { self.revealPet() }
                if self.isTucked { self.moveDock(tucked: false, animated: true) }
            }
            let quiet = self.shouldSuppressIncomingCards() || chatOpen
            if effectRaw == "pet" {
                self.figure.triggerPetReaction()
                if !quiet { self.playCardChime(.purr, volume: 0.38) }
            } else if let eff = Effect(rawValue: effectRaw) {
                self.figure.act(Command(id: UUID(), kind: eff, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
                if !quiet {
                    let sound = CardChime.selected() == .silent ? .tink : CardChime.selected()
                    self.playCardChime(sound, volume: 0.36)
                }
            } else {
                self.figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
                if !quiet { self.playCardChime(.tink, volume: 0.36) }
            }
            if LivePortraitStore.shared.isActiveOnScreen {
                LivePortraitStore.shared.triggerReaction(.forIncomingEffect(effectRaw))
            }
            if !quiet {
                let title = PetLinkManager.reactions.first(where: { $0.effect == effectRaw })?.title ?? effectRaw
                let body = (caption?.isEmpty == false) ? caption! : title
                self.figure.presentPeerCard(sender: fromName, peerId: fromPeerId, isDirect: isDirect, text: body, style: .praise, speak: false, reactionEffect: effectRaw)
            }
        }
        link.onIncomingCard = { [weak self] fromPeerId, fromName, isDirect, title, text, style, speak in
            guard let self, self.prepareIncomingPeer(style == .important ? .confetti : .hop) else { return }
            let fullText = title.map { "\($0)\n\(text)" } ?? text
            self.figure.presentPeerCard(sender: fromName, peerId: fromPeerId, isDirect: isDirect, text: fullText, style: style, speak: speak)
        }
        link.onIncomingChat = { [weak self] fromPeerId, fromName, isDirect, text in
            guard let self, self.prepareIncomingPeer() else { return }
            self.figure.presentPeerCard(sender: fromName, peerId: fromPeerId, isDirect: isDirect, text: CustomPetShare.displayPreview(for: text), style: .praise, speak: false)
        }
        link.onIncomingImage = { [weak self] fromPeerId, fromName, _, caption, isDirect in
            guard let self, self.prepareIncomingPeer() else { return }
            let body = (caption?.isEmpty == false) ? caption! : LT("Картинка (сохранена в Загрузки)")
            self.figure.presentPeerCard(sender: fromName, peerId: fromPeerId, isDirect: isDirect, text: body, style: .praise, speak: false)
        }
        link.onIncomingFile = { [weak self] fromPeerId, fromName, fileName, _, fileSize, isDirect in
            guard let self, self.prepareIncomingPeer() else { return }
            let sz = PetLinkManager.formatByteCount(fileSize)
            self.figure.presentPeerCard(sender: fromName, peerId: fromPeerId, isDirect: isDirect, text: L("\(fileName) (\(sz))\nСохранён в Загрузки", "\(fileName) (\(sz))\nSaved to Downloads"), style: .praise, speak: false)
        }
        link.onPeerTyping = { [weak self] _, active in
            guard let self, active, self.figure.active, !self.figure.isWorking, !self.figure.originalMotionBusy, self.figure.signature == nil else { return }
            self.figure.act(Command(id: UUID(), kind: .typing, text: nil, expiresAt: Date().timeIntervalSince1970 + 4))
        }
        link.onOutgoingTransferProgress = { [weak self] progress in self?.figure.transferRingProgress = progress }
        link.connectIfConfigured()
    }

    func openChat() {
        guard CompanionModulePrefs.dotsEnabled else { return }
        let workspace = NSWorkspace.shared
        guard let url = companionChatURL() else { return }
        if CompanionModulePrefs.chatOpenMode == .app,
           let appURL = workspace.urlForApplication(withBundleIdentifier:companionChatBundle),
           Bundle(url:appURL)?.bundleIdentifier == companionChatBundle {
            workspace.open([url], withApplicationAt:appURL, configuration:NSWorkspace.OpenConfiguration())
            return
        }
        workspace.open(url)
    }
    func openPetShelfWindow() {
        if shelfController == nil {
            shelfController = PetShelfWindowController()
            shelfController?.onAnalyzeWithAI = { [weak self] item in
                self?.openAIForShelfItem(item)
            }
        }
        shelfController?.show()
    }

    @objc func openPetShelfAction() {
        openPetShelfWindow()
    }

    func handleHoverPaste() {
        guard let payload = PetPastePayload.extract(from: .general) else {
            figure.act(Command(id: UUID(), kind: .tilt, text: nil, expiresAt: Date().timeIntervalSince1970 + 10))
            return
        }
        let link = PetLinkManager.shared
        let canPushToPeer = link.enabled && link.canSendNow && !link.otherPeers.isEmpty
        let targetDesc = link.selectedTargetPeer.map { L("для \($0.name)", "to \($0.name)") } ?? L("в комнату", "to the room")
        figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
        if !isDNDCurrentlyActive() { playCardChime(.tink, volume: 0.34) }

        switch payload {
        case .image(let img, let title, let sourceURL):
            if canPushToPeer {
                if let sourceURL {
                    sendFileToPetLinkWithCard(sourceURL, targetDesc: targetDesc)
                } else {
                    _ = link.sendImage(image: img, caption: nil)
                    figure.act(Command(id: UUID(), kind: .card, text: L("Отправила картинку \(targetDesc)", "Sent image \(targetDesc)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .miniChat)
                }
            } else {
                ingestImageWithOCR(img, title: title)
            }
        case .url(let url):
            if canPushToPeer {
                link.sendChat(text: url.absoluteString)
                figure.act(Command(id: UUID(), kind: .card, text: L("Отправила ссылку \(targetDesc): \(url.host ?? url.absoluteString)", "Sent link \(targetDesc): \(url.host ?? url.absoluteString)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .miniChat)
            } else {
                PetShelfStore.shared.addURL(url)
                figure.act(Command(id: UUID(), kind: .card, text: L("Сохранила ссылку в кармашек: \(url.host ?? url.absoluteString)", "Saved link to Pocket: \(url.host ?? url.absoluteString)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .note), cardTarget: .shelf)
            }
        case .text(let text):
            let preview = String(text.prefix(80))
            if canPushToPeer {
                if text.count > PetLinkManager.longPasteFileThreshold {
                    sendLongTextAsFileToPetLinkWithCard(text, targetDesc: targetDesc)
                } else {
                    link.sendChat(text: text)
                    figure.act(Command(id: UUID(), kind: .card, text: L("Отправила \(targetDesc): «\(preview)»", "Sent \(targetDesc): \"\(preview)\""), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .miniChat)
                }
            } else {
                PetShelfStore.shared.addText(text)
                figure.act(Command(id: UUID(), kind: .card, text: L("Сохранила в кармашек: «\(preview)»", "Saved to Pocket: \"\(preview)\""), expiresAt: Date().timeIntervalSince1970 + 20, style: .note), cardTarget: .shelf)
            }
        case .file(let url):
            if canPushToPeer { sendFileToPetLinkWithCard(url, targetDesc: targetDesc) }
            else {
                PetShelfStore.shared.addFile(url)
                figure.act(Command(id: UUID(), kind: .card, text: L("Положила в кармашек: \(url.lastPathComponent)", "Saved to Pocket: \(url.lastPathComponent)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .note), cardTarget: .shelf)
            }
        case .files(let urls):
            if canPushToPeer { sendMultipleFilesToPetLink(urls, targetDesc: targetDesc) } else { saveMultipleFilesToShelf(urls) }
        }
    }

    func handleDropHoverChanged(_ active: Bool) {
        if active {
            guard !figure.dropTargeted else { return }
            figure.dropTargeted = true
            figure.dropSendMode = false
            figure.dropBadgeText = LT("В кармашек")
            dropHoldTimer?.cancel()
            let link = PetLinkManager.shared
            if link.enabled && link.canSendNow && !link.otherPeers.isEmpty {
                dropHoldTimer = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(850))
                    guard !Task.isCancelled, let self, self.figure.dropTargeted else { return }
                    let target = PetLinkManager.shared.selectedTargetPeer.map { "→ \($0.name)" } ?? LT("Отправить")
                    self.figure.dropSendMode = true
                    self.figure.dropBadgeText = target
                    if !self.isDNDCurrentlyActive() {
                        self.playCardChime(.tink, volume: 0.25)
                    }
                }
            }
        } else {
            dropHoldTimer?.cancel()
            dropHoldTimer = nil
            figure.dropTargeted = false
            figure.dropSendMode = false
            figure.dropBadgeText = ""
        }
    }

    func handleDropPasteboard(_ pb: NSPasteboard) -> Bool {
        let shouldSend = figure.dropSendMode
        dropHoldTimer?.cancel()
        dropHoldTimer = nil
        figure.dropTargeted = false
        figure.dropSendMode = false
        figure.dropBadgeText = ""

        guard let payload = PetPastePayload.extract(from: pb) else { return false }
        let link = PetLinkManager.shared
        let canPush = shouldSend && link.enabled && link.canSendNow && !link.otherPeers.isEmpty
        let targetDesc = link.selectedTargetPeer.map { L("для \($0.name)", "to \($0.name)") } ?? L("в комнату", "to the room")
        figure.act(Command(id: UUID(), kind: .hop, text: nil, expiresAt: Date().timeIntervalSince1970 + 15))
        if !isDNDCurrentlyActive() { playCardChime(canPush ? .glass : .pop, volume: 0.36) }

        let optionHeld = NSEvent.modifierFlags.contains(.option)

        switch payload {
        case .image(let img, let title, let sourceURL):
            if canPush {
                if let sourceURL {
                    sendFileToPetLinkWithCard(sourceURL, targetDesc: targetDesc)
                } else {
                    _ = link.sendImage(image: img, caption: nil)
                    figure.act(Command(id: UUID(), kind: .card, text: L("Отправила картинку \(targetDesc)", "Sent image \(targetDesc)"), expiresAt: Date().timeIntervalSince1970 + 22, style: .praise), cardTarget: .miniChat)
                }
            } else {
                maybeTriggerSmartDrop(ingestImageWithOCR(img, title: title), optionHeld: optionHeld)
            }
        case .url(let url):
            if canPush {
                link.sendChat(text: url.absoluteString)
                figure.act(Command(id: UUID(), kind: .card, text: L("Отправила ссылку \(targetDesc): \(url.host ?? url.absoluteString)", "Sent link \(targetDesc): \(url.host ?? url.absoluteString)"), expiresAt: Date().timeIntervalSince1970 + 22, style: .praise), cardTarget: .miniChat)
            } else {
                let item = PetShelfStore.shared.addURL(url)
                figure.act(Command(id: UUID(), kind: .card, text: L("Поймала ссылку в кармашек: \(url.host ?? url.absoluteString)", "Caught link in Pocket: \(url.host ?? url.absoluteString)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .shelf)
                maybeTriggerSmartDrop(item, optionHeld: optionHeld)
            }
        case .file(let url):
            if canPush { sendFileToPetLinkWithCard(url, targetDesc: targetDesc) }
            else {
                let item = PetShelfStore.shared.addFile(url)
                var isDir: ObjCBool = false
                let isFolder = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
                let label = isFolder ? L("папку", "folder") : L("файл", "file")
                figure.act(Command(id: UUID(), kind: .card, text: L("Поймала \(label) в кармашек: \(url.lastPathComponent)", "Caught \(label) in Pocket: \(url.lastPathComponent)"), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .shelf)
                if !isFolder { maybeTriggerSmartDrop(item, optionHeld: optionHeld) }
            }
        case .files(let urls):
            if canPush { sendMultipleFilesToPetLink(urls, targetDesc: targetDesc) } else { saveMultipleFilesToShelf(urls) }
        case .text(let text):
            let preview = String(text.prefix(90))
            if canPush {
                if text.count > PetLinkManager.longPasteFileThreshold {
                    sendLongTextAsFileToPetLinkWithCard(text, targetDesc: targetDesc)
                } else {
                    link.sendChat(text: text)
                    figure.act(Command(id: UUID(), kind: .card, text: L("Отправила \(targetDesc): «\(preview)»", "Sent \(targetDesc): \"\(preview)\""), expiresAt: Date().timeIntervalSince1970 + 22, style: .praise), cardTarget: .miniChat)
                }
            } else {
                let item = PetShelfStore.shared.addText(text)
                figure.act(Command(id: UUID(), kind: .card, text: L("Сохранила в кармашек: «\(preview)»", "Saved to Pocket: \"\(preview)\""), expiresAt: Date().timeIntervalSince1970 + 20, style: .praise), cardTarget: .shelf)
                maybeTriggerSmartDrop(item, optionHeld: optionHeld)
            }
        }
        return true
    }

    private func sendFileToPetLinkWithCard(_ url: URL, targetDesc: String) {
        PetLinkManager.shared.sendFile(url: url) { [weak self] result in self?.presentFileSendResultCard(result, targetDesc: targetDesc) }
    }
    private func sendLongTextAsFileToPetLinkWithCard(_ text: String, targetDesc: String) {
        PetLinkManager.shared.sendTextAsFile(text) { [weak self] result in self?.presentFileSendResultCard(result, targetDesc: targetDesc) }
    }

    private func presentFileSendResultCard(_ result: Result<String, Error>, targetDesc: String) {
        switch result {
        case .success(let sentName):
            figure.act(Command(
                id: UUID(),
                kind: .card,
                text: L("Отправила \(targetDesc): \(sentName)", "Sent \(targetDesc): \(sentName)"),
                expiresAt: Date().timeIntervalSince1970 + 22,
                style: .praise
            ), cardTarget: .miniChat)
        case .failure(let err):
            figure.act(Command(
                id: UUID(),
                kind: .card,
                text: L("Сохранила в кармашек, но отправить не вышло: \(err.localizedDescription)", "Saved to Pocket, but failed to send: \(err.localizedDescription)"),
                expiresAt: Date().timeIntervalSince1970 + 26,
                style: .important
            ), cardTarget: .miniChat)
        }
    }

    @discardableResult
    private func ingestImageWithOCR(_ img: NSImage, title: String) -> PetShelfItem {
        return PetShelfStore.shared.addImage(img, title: title, runOCR: true) { [weak self] recognized, _ in
            guard let self else { return }
            if let recognized, !recognized.isEmpty {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(recognized, forType: .string)
                let preview = String(recognized.replacingOccurrences(of: "\n", with: " ").prefix(130))
                self.figure.act(Command(
                    id: UUID(),
                    kind: .card,
                    text: L("OCR скопирован в буфер:\n\(preview)", "OCR copied to clipboard:\n\(preview)"),
                    expiresAt: Date().timeIntervalSince1970 + 28,
                    style: .praise
                ), cardTarget: .shelf)
            } else {
                self.figure.act(Command(
                    id: UUID(),
                    kind: .card,
                    text: L("Поймала картинку «\(title)» в кармашек", "Caught image \"\(title)\" in Pocket"),
                    expiresAt: Date().timeIntervalSince1970 + 20,
                    style: .note
                ), cardTarget: .shelf)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeys?.unregister()
        hotKeys = nil
        CursorShakeSummonManager.shared.stop()
        ScreenshotClipboardWatcher.shared.stop()
        hoverPasteHotKey?.disarm()
        hoverPasteHotKey = nil
        healthMonitor.stop()
        CleanModeManager.shared.stop()
        PetLinkManager.shared.disconnect(keepEnabled: true)
    }
    func handleExtendedCommand(_ command: Command) {
        switch command.kind {
        case .speak:
            if let text = command.text {
                VoiceTTSManager.shared.speak(text, automatic: true, requireAutoSpeak: false, instructionsOverride: command.instructions)
            }
        case .timer:
            guard let t = command.timer else { return }
            let qt = QuickTimerManager.shared.controller
            switch t.action {
            case "start":
                if let s = t.seconds { qt.start(seconds: s, label: t.label) }
            case "stop":
                qt.stop()
            case "pause":
                if qt.isActive && !qt.paused { qt.togglePause() }
            case "resume":
                if qt.isActive && qt.paused { qt.togglePause() }
            default:
                break
            }
            QuickTimerManager.shared.syncHUD(for: self)
        case .dnd:
            guard let d = command.dnd else { return }
            if d.action == "off" {
                applyDND(until: 0)
            } else if d.action == "on" {
                if let m = d.minutes {
                    applyDND(until: Date().timeIntervalSince1970 + Double(m * 60))
                } else {
                    applyDND(until: -1)
                }
            }
        case .magsafe:
            guard systemUtilities.magSafeModuleEnabled else { return }
            guard let m = command.magsafe, let mode = MagSafeLEDMode(rawValue: m.mode) else { return }
            if let minutes = m.minutes {
                systemUtilities.magSafeSetTemporary(seconds: minutes * 60, mode: mode)
            } else {
                systemUtilities.magSafeSetMode(mode)
            }
        default:
            handleModernMCPCommand(command)
        }
    }

    func applyDND(until:Double) {
        UserDefaults.standard.set(until, forKey: dndUntilKey)
        if isDNDActive(until: until) {
            figure.card = nil
            bubble?.orderOut(nil)
        }
        scheduleDNDTimer()
        updateStatusItemAppearance()
    }
    func scheduleDNDTimer() {
        dndTimer?.invalidate()
        dndTimer = nil
        let until = UserDefaults.standard.double(forKey: dndUntilKey)
        let remaining = until - Date().timeIntervalSince1970
        guard until > 0, remaining > 0 else {
            if until > 0 { UserDefaults.standard.set(0.0, forKey: dndUntilKey) }
            updateStatusItemAppearance()
            return
        }
        let timer = Timer(timeInterval: remaining + 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                UserDefaults.standard.set(0.0, forKey: dndUntilKey)
                self?.updateStatusItemAppearance()
            }
        }
        dndTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    @objc func toggleQuietCalls() {
        let defaults = UserDefaults.standard
        let current = defaults.object(forKey: quietCallsKey) == nil ? true : defaults.bool(forKey: quietCallsKey)
        defaults.set(!current, forKey: quietCallsKey)
        if shouldSuppressIncomingCards() { figure.card = nil; bubble?.orderOut(nil) }
    }
    func cardChimeMenuItem(defaults:UserDefaults = .standard)->NSMenuItem {
        let item=NSMenuItem(title:LT("Звук карточки"),action:nil,keyEquivalent:"")
        let menu=NSMenu(title:item.title)
        let picked=CardChime.selected(in:defaults)
        for choice in CardChime.allCases {
            let entry=NSMenuItem(title:choice.title,action:#selector(selectCardChime(_:)),keyEquivalent:"")
            entry.representedObject=choice.rawValue
            entry.target=self
            entry.state=(choice==picked ? .on : .off)
            menu.addItem(entry)
            if choice == .silent {menu.addItem(.separator())}
        }
        item.submenu=menu
        return item
    }
    @objc private func selectCardChime(_ sender:NSMenuItem) {
        guard let raw=sender.representedObject as? String, let choice=CardChime(rawValue:raw) else {return}
        UserDefaults.standard.set(choice.rawValue,forKey:CardChime.key)
        playCardChime(choice)
    }
    func playCardChime(_ choice:CardChime, volume:Float = 0.45) {
        chimePlayer?.stop()
        chimePlayer=nil
        guard let url=choice.url, let sound=NSSound(contentsOf:url,byReference:true) else {return}
        sound.volume=volume
        chimePlayer=sound
        sound.play()
    }
    @objc func changeSize(_ sender:NSMenuItem) {
        applySizeIndex(sender.tag)
    }
    func setVisibility(_ visible:Bool) {
        figure.active=visible
        if visible {
            panel?.orderFrontRegardless();startMouseTracking();updateTracking()
            if figure.pomodoro.isActive && figure.pomodoro.config.showTimer { syncPomodoroHUD() }
            QuickTimerManager.shared.ensureHUDVisible(for: self)
            DispatchQueue.main.async { [weak self] in self?.restartAmbient() }
        }
        else {
            stopAmbient()
            figure.stopWorking()
            figure.card=nil;figure.cancelOriginal();figure.signature=nil;figure.stillExpression=nil
            bubble?.orderOut(nil);undock(restore:true);panel?.orderOut(nil)
            stopMouseTracking()
        }
        UserDefaults.standard.set(!visible,forKey:"figure-hidden")
        updateStatusItemAppearance()
    }
    func isDNDCurrentlyActive()->Bool {
        isDNDActive(until: UserDefaults.standard.double(forKey: dndUntilKey))
    }
    var foregroundCall: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(callBundleIdentifiers.contains) ?? false
    }
    func isCallActive()->Bool { foregroundCall || isMicrophoneInUse() }
    func shouldSuppressIncomingCards()->Bool {
        let defaults = UserDefaults.standard
        let quietCalls = defaults.object(forKey: quietCallsKey) == nil ? true : defaults.bool(forKey: quietCallsKey)
        return shouldSuppressCards(
            quietChatGPT: defaults.bool(forKey: quietCardsKey),
            quietCalls: quietCalls,
            dndUntil: defaults.double(forKey: dndUntilKey),
            frontBundle: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            callActive: quietCalls ? isCallActive() : false
        )
    }
    @objc func frontApplicationChanged(_ note:Notification) {
        guard figure.card != nil || bubble?.isVisible == true else { return }
        if shouldSuppressIncomingCards() {figure.card=nil;bubble?.orderOut(nil)}
    }
    @objc func toggleQuietCards() {
        let defaults=UserDefaults.standard
        defaults.set(!defaults.bool(forKey:quietCardsKey),forKey:quietCardsKey)
        if shouldSuppressIncomingCards() {figure.card=nil;bubble?.orderOut(nil)}
    }
    @objc func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister(); return }
            if service.status != .requiresApproval { try service.register() }
            if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
                return
            }
            let alert = NSAlert()
            alert.messageText = LT("Не удалось изменить автозапуск")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
    @objc func hideLocal() {setVisibility(false)}
    @objc func quit() {NSApplication.shared.terminate(nil)}
}
