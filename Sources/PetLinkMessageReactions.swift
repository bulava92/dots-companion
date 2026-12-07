import Foundation

extension PetLinkManager {
    static let quickMessageReactionEmojis: [String] = ["❤️", "😂", "🔥", "👍", "🥹", "👀"]

    func toggleMessageReaction(messageId: String, emoji: String, roomId: String? = nil) {
        let rid = roomId ?? activeRoomId
        let trimmedEmoji = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !messageId.isEmpty, !trimmedEmoji.isEmpty else { return }
        guard var list = messagesByRoom[rid],
              let idx = list.firstIndex(where: { $0.id == messageId }) else { return }

        var map = list[idx].reactions ?? [:]
        var peers = map[trimmedEmoji] ?? []
        let action: String
        if peers.contains(peerId) {
            peers.removeAll { $0 == peerId }
            action = "remove"
        } else {
            peers.append(peerId)
            action = "add"
        }

        if peers.isEmpty {
            map.removeValue(forKey: trimmedEmoji)
        } else {
            map[trimmedEmoji] = peers
        }

        list[idx].reactions = map.isEmpty ? nil : map
        messagesByRoom[rid] = list
        if rid == activeRoomId {
            messages = list
        }
        saveHistory()

        let targetRoom = rooms.first(where: { $0.id == rid })
        let body: [String: Any] = [
            "kind": "msg_reaction",
            "targetMessageId": messageId,
            "emoji": trimmedEmoji,
            "action": action
        ]
        sendEphemeralRelay(body, room: targetRoom, targetOverride: nil)
    }

    func handleIncomingMessageReaction(body: [String: Any], fromPeerId: String, roomId: String) {
        guard !fromPeerId.isEmpty,
              let targetMessageId = body["targetMessageId"] as? String, !targetMessageId.isEmpty,
              let rawEmoji = body["emoji"] as? String,
              let action = body["action"] as? String else { return }

        let emoji = rawEmoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !emoji.isEmpty, action == "add" || action == "remove" else { return }
        guard var list = messagesByRoom[roomId],
              let idx = list.firstIndex(where: { $0.id == targetMessageId }) else { return }

        var map = list[idx].reactions ?? [:]
        var peers = map[emoji] ?? []
        if action == "remove" {
            peers.removeAll { $0 == fromPeerId }
        } else if !peers.contains(fromPeerId) {
            peers.append(fromPeerId)
        }

        if peers.isEmpty {
            map.removeValue(forKey: emoji)
        } else {
            map[emoji] = peers
        }

        list[idx].reactions = map.isEmpty ? nil : map
        messagesByRoom[roomId] = list
        if roomId == activeRoomId {
            messages = list
        }
        saveHistory()
    }
}
