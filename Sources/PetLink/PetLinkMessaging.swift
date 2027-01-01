import AppKit
import Foundation

extension PetLinkManager {
    func makeEnvelope(id: String, at: TimeInterval, body: [String: Any], toPeerId: String?, room: PetLinkRoom? = nil) -> [String: Any]? {
        guard let targetRoom = room ?? activeRoom else { return nil }
        let wid = wireRoomId(for: targetRoom)
        guard !wid.isEmpty else { return nil }
        var envelope: [String: Any] = [
            "type": "relay",
            "room": wid,
            "id": id,
            "fromPeerId": peerId,
            "fromName": effectiveDisplayName,
            "fromPlatform": "macos",
            "at": at,
            "encrypted": e2eeEnabled
        ]
        if let toPeerId, !toPeerId.isEmpty {
            envelope["toPeerId"] = toPeerId
        }
        var signedBody = body
        signedBody["_senderPeerId"] = peerId
        signedBody["_senderName"] = effectiveDisplayName
        signedBody["_senderPlatform"] = "macos"
        if e2eeEnabled {
            guard let enc = PetLinkCrypto.encrypt(jsonObject: signedBody, code: targetRoom.code, password: targetRoom.password) else { return nil }
            envelope["payload"] = enc
        } else {
            envelope["payload"] = signedBody
        }
        return envelope
    }

    private func sendRelayBody(_ body: [String: Any], message: PetLinkMessage, toPeerId: String?) {
        guard canSendNow else { return }
        guard let envelope = makeEnvelope(id: message.id, at: message.at, body: body, toPeerId: toPeerId) else { return }

        var recorded = message
        if let tid = toPeerId, !tid.isEmpty {
            if lanTransport.hasPeer(tid) {
                recorded.transport = "lan"
                recordMessage(recorded)
                lanTransport.send(envelope: envelope, toPeerId: tid) { [weak self] ok in
                    guard !ok, let self, let task = self.socketTask, self.isConnected else { return }
                    self.sendRawJSON(envelope, on: task)
                }
                return
            }
            if let task = socketTask, isConnected {
                recorded.transport = "relay"
                sendRawJSON(envelope, on: task)
                recordMessage(recorded)
            }
            return
        }

        // Broadcast to all peers: send directly via LAN to peers on the same network,
        // and via WebSocket relay for everyone else (or as fallback).
        let lanTargets = Array(lanPeerIds)
        var usedLAN = false
        for pid in lanTargets where lanTransport.hasPeer(pid) {
            usedLAN = true
            lanTransport.send(envelope: envelope, toPeerId: pid) { [weak self] ok in
                guard !ok, let self, let task = self.socketTask, self.isConnected else { return }
                var fallbackEnv = envelope
                fallbackEnv["toPeerId"] = pid
                self.sendRawJSON(fallbackEnv, on: task)
            }
        }
        let nonLanRelayPeers = peers.filter { $0.peerId != peerId && !lanPeerIds.contains($0.peerId) }
        if let task = socketTask, isConnected, (!usedLAN || !nonLanRelayPeers.isEmpty) {
            sendRawJSON(envelope, on: task)
        }
        recorded.transport = (usedLAN && nonLanRelayPeers.isEmpty) ? "lan" : "relay"
        recordMessage(recorded)
    }

    func resolvedTarget(overridePeerId: String? = nil) -> (peerId: String?, name: String?) {
        let tid = overridePeerId ?? selectedTargetPeerId
        guard let tid, !tid.isEmpty else { return (nil, nil) }
        let name = otherPeers.first(where: { $0.peerId == tid })?.name
        return (tid, name)
    }

    func isPureLanTarget(_ toPeerId: String?) -> Bool {
        if let tid = toPeerId, !tid.isEmpty { return lanTransport.hasPeer(tid) }
        return !lanPeerIds.isEmpty && peers.filter({ $0.peerId != peerId && !lanPeerIds.contains($0.peerId) }).isEmpty
    }

    func sendStreamPacket(body: [String: Any], toPeerId: String?) async -> Bool {
        guard canSendNow else { return false }
        guard var envelope = makeEnvelope(
            id: UUID().uuidString.lowercased(),
            at: Date().timeIntervalSince1970,
            body: body,
            toPeerId: toPeerId
        ) else { return false }
        envelope["stream"] = true

        if let tid = toPeerId, !tid.isEmpty {
            if lanTransport.hasPeer(tid) {
                if await lanTransport.sendAsync(envelope: envelope, toPeerId: tid) {
                    return true
                }
            }
            return await sendRawJSONAsync(envelope)
        }

        var usedLAN = false
        for pid in Array(lanPeerIds) where lanTransport.hasPeer(pid) {
            if await lanTransport.sendAsync(envelope: envelope, toPeerId: pid) {
                usedLAN = true
            }
        }
        let nonLanPeers = peers.filter { $0.peerId != peerId && !lanPeerIds.contains($0.peerId) }
        if !usedLAN {
            return await sendRawJSONAsync(envelope)
        }
        if !nonLanPeers.isEmpty {
            var relayOk = false
            for peer in nonLanPeers {
                var targeted = envelope
                targeted["toPeerId"] = peer.peerId
                if await sendRawJSONAsync(targeted) { relayOk = true }
            }
            return usedLAN || relayOk
        }
        return usedLAN
    }

    private func sendRawJSONAsync(_ dict: [String: Any]) async -> Bool {
        guard let task = socketTask, isConnected,
              let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return false }
        do {
            try await task.send(.string(text))
            return true
        } catch {
            return false
        }
    }

    private func parseMentionTarget(from text: String) -> (peer: PetLinkPeer, cleanedText: String)? {
        guard text.hasPrefix("@") else { return nil }
        let rest = String(text.dropFirst())
        // Match longest peer name first so multi-word names work too
        let sortedPeers = otherPeers.sorted { $0.name.count > $1.name.count }
        for peer in sortedPeers {
            let candidate = peer.name
            guard !candidate.isEmpty else { continue }
            if rest.lowercased().hasPrefix(candidate.lowercased()) {
                let after = rest.dropFirst(candidate.count)
                if after.isEmpty { continue }
                if let first = after.first, first == " " || first == "," || first == ":" {
                    let cleaned = after.drop(while: { $0 == " " || $0 == "," || $0 == ":" })
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        return (peer, cleaned)
                    }
                }
            }
        }
        return nil
    }

    func sendReaction(effect: String, caption: String?, toPeerId: String? = nil) {
        let cleanCaption = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = ["kind": "reaction", "effect": effect]
        if let cleanCaption, !cleanCaption.isEmpty {
            body["caption"] = String(cleanCaption.prefix(500))
        }
        let target = resolvedTarget(overridePeerId: toPeerId)
        let myName = effectiveDisplayName
        let msg = PetLinkMessage(
            id: UUID().uuidString.lowercased(),
            direction: "out",
            kind: "reaction",
            senderName: myName,
            senderPlatform: "macos",
            text: (cleanCaption?.isEmpty == false) ? cleanCaption! : reactionTitle(for: effect),
            title: nil,
            effect: effect,
            style: nil,
            at: Date().timeIntervalSince1970,
            toPeerId: target.peerId,
            toName: target.name
        )
        sendRelayBody(body, message: msg, toPeerId: target.peerId)
    }

    func sendCard(title: String?, text: String, style: CardStyle, speak: Bool, toPeerId: String? = nil) {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = [
            "kind": "card",
            "text": String(cleanText.prefix(4000)),
            "style": style.rawValue,
            "speak": speak
        ]
        if let cleanTitle, !cleanTitle.isEmpty {
            body["title"] = String(cleanTitle.prefix(120))
        }
        let target = resolvedTarget(overridePeerId: toPeerId)
        let myName = effectiveDisplayName
        let msg = PetLinkMessage(
            id: UUID().uuidString.lowercased(),
            direction: "out",
            kind: "card",
            senderName: myName,
            senderPlatform: "macos",
            text: String(cleanText.prefix(4000)),
            title: cleanTitle?.isEmpty == false ? cleanTitle : nil,
            effect: nil,
            style: style.rawValue,
            at: Date().timeIntervalSince1970,
            toPeerId: target.peerId,
            toName: target.name
        )
        sendRelayBody(body, message: msg, toPeerId: target.peerId)
    }

    func sendChat(text: String, toPeerId: String? = nil, replyTo: PetLinkReplyRef? = nil) {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }
        var effectiveText = cleanText
        var target = resolvedTarget(overridePeerId: toPeerId)
        if toPeerId == nil, let mention = parseMentionTarget(from: cleanText) {
            target = (mention.peer.peerId, mention.peer.name)
            effectiveText = mention.cleanedText
        }
        let clipped = String(effectiveText.prefix(16000))
        var body: [String: Any] = ["kind": "chat", "text": clipped]
        let rId = replyTo?.id
        let rSender = replyTo.map { String($0.senderName.prefix(80)) }
        let rText = replyTo.map { String($0.text.prefix(140)) }
        if let rId, let rSender, let rText {
            body["replyToId"] = rId
            body["replyToSender"] = rSender
            body["replyToText"] = rText
        }
        let myName = effectiveDisplayName
        let msg = PetLinkMessage(
            id: UUID().uuidString.lowercased(),
            direction: "out",
            kind: "chat",
            senderName: myName,
            senderPlatform: "macos",
            text: clipped,
            title: nil,
            effect: nil,
            style: nil,
            at: Date().timeIntervalSince1970,
            toPeerId: target.peerId,
            toName: target.name,
            replyToId: rId,
            replyToSender: rSender,
            replyToText: rText
        )
        sendRelayBody(body, message: msg, toPeerId: target.peerId)
    }

    @discardableResult
    func sendImage(image: NSImage, caption: String? = nil, toPeerId: String? = nil) -> Bool {
        guard canSendNow else { return false }
        let target = resolvedTarget(overridePeerId: toPeerId)
        let isPureLAN = isPureLanTarget(target.peerId)
        let maxSide: CGFloat = isPureLAN ? 1280 : 900
        let maxBytes = isPureLAN ? 650_000 : 250_000
        guard let jpegData = Self.compressImageForTransfer(image, maxSide: maxSide, maxBytes: maxBytes) else { return false }
        let b64 = jpegData.base64EncodedString()
        let cleanCaption = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = [
            "kind": "image",
            "imageBase64": b64
        ]
        if let cleanCaption, !cleanCaption.isEmpty {
            body["caption"] = String(cleanCaption.prefix(1000))
        }
        let myName = effectiveDisplayName
        let msg = PetLinkMessage(
            id: UUID().uuidString.lowercased(),
            direction: "out",
            kind: "image",
            senderName: myName,
            senderPlatform: "macos",
            text: (cleanCaption?.isEmpty == false) ? cleanCaption! : LT("Картинка"),
            title: nil,
            effect: nil,
            style: nil,
            at: Date().timeIntervalSince1970,
            toPeerId: target.peerId,
            toName: target.name,
            imageBase64: b64
        )
        sendRelayBody(body, message: msg, toPeerId: target.peerId)
        return true
    }

    func sendFile(url: URL, toPeerId: String? = nil, completion: @escaping @MainActor (Result<String, Error>) -> Void) {
        streamFile(url: url, toPeerId: toPeerId, completion: completion)
    }

    func deleteMessage(id: String) {
        let rid = activeRoomId
        messagesByRoom[rid]?.removeAll { $0.id == id }
        messages = messagesByRoom[rid] ?? []
        saveHistory()
    }

    func clearHistory() {
        let rid = activeRoomId
        messagesByRoom[rid] = []
        messages = []
        saveHistory()
    }

    func recordMessage(_ msg: PetLinkMessage, roomId: String? = nil) {
        let rid = roomId ?? activeRoomId
        var list = messagesByRoom[rid] ?? []
        list.append(msg)
        if list.count > 40 {
            list = Array(list.suffix(40))
        }
        messagesByRoom[rid] = list
        if rid == activeRoomId {
            messages = list
        }
        saveHistory()
    }

    func markIncomingUnread(for roomId: String) {
        if !isChatWindowActive || roomId != activeRoomId {
            incrementUnread(for: roomId)
        }
    }

    func saveHistory() {
        let nonEmpty = messagesByRoom.filter { !$0.value.isEmpty }
        if nonEmpty.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.historyV2Key)
        } else if let data = try? JSONEncoder().encode(nonEmpty) {
            UserDefaults.standard.set(data, forKey: Self.historyV2Key)
        }
    }

    func loadHistory() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: Self.historyV2Key),
           let saved = try? JSONDecoder().decode([String: [PetLinkMessage]].self, from: data) {
            messagesByRoom = saved.mapValues { Array($0.suffix(40)) }
            return
        }
        if let data = d.data(forKey: Self.historyKey),
           let saved = try? JSONDecoder().decode([PetLinkMessage].self, from: data),
           let firstId = rooms.first?.id {
            messagesByRoom[firstId] = Array(saved.suffix(40))
            saveHistory()
        }
    }

    func reactionTitle(for effect: String) -> String {
        Self.reactions.first(where: { $0.effect == effect })?.title ?? effect
    }
}
