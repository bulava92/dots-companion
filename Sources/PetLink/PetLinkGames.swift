import AppKit
import Foundation

extension PetLinkManager {

    // MARK: - Outgoing Game Starters

    func startTTTGame(toPeerId: String? = nil) {
        guard canSendNow else { return }
        let gameId = UUID().uuidString.lowercased()
        let myName = effectiveDisplayName
        let state = PetChatGameState(
            gameId: gameId,
            gameType: .ttt,
            ttt: TTTGameState.initial(creatorPeerId: peerId, creatorName: myName)
        )
        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "ttt",
            "action": "start",
            "creatorPeerId": peerId,
            "creatorName": myName
        ]
        sendNewGame(gameId: gameId, title: LT("Крестики-нолики"), state: state, body: body, toPeerId: toPeerId)
    }

    func startRPSGame(toPeerId: String? = nil) {
        guard canSendNow else { return }
        let gameId = UUID().uuidString.lowercased()
        let myName = effectiveDisplayName
        let state = PetChatGameState(
            gameId: gameId,
            gameType: .rps,
            rps: RPSGameState.initial(p1PeerId: peerId, p1Name: myName, round: 1)
        )
        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "rps",
            "action": "start",
            "p1PeerId": peerId,
            "p1Name": myName,
            "round": 1
        ]
        sendNewGame(gameId: gameId, title: LT("Камень-ножницы-бумага"), state: state, body: body, toPeerId: toPeerId)
    }

    func startWheelGame(mode: String, options: [String], toPeerId: String? = nil) {
        guard canSendNow else { return }
        let wheelMode = (mode == "coin") ? "coin" : "wheel"
        let cleanOptions: [String]
        if wheelMode == "coin" {
            cleanOptions = ["Орёл", "Решка"]
        } else {
            cleanOptions = options
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(6)
                .map { String($0.prefix(36)) }
            guard cleanOptions.count >= 2 else { return }
        }
        let gameId = UUID().uuidString.lowercased()
        let myName = effectiveDisplayName
        let winnerIndex = Int.random(in: 0..<cleanOptions.count)
        let state = PetChatGameState(
            gameId: gameId,
            gameType: .wheel,
            wheel: WheelGameState.initial(
                wheelMode: wheelMode,
                options: cleanOptions,
                winnerIndex: winnerIndex,
                spinCount: 1,
                creatorPeerId: peerId,
                creatorName: myName
            )
        )
        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "wheel",
            "action": "start",
            "wheelMode": wheelMode,
            "options": cleanOptions,
            "winnerIndex": winnerIndex,
            "spinCount": 1,
            "creatorPeerId": peerId,
            "creatorName": myName
        ]
        let label = wheelMode == "coin" ? LT("Монетка") : LT("Колесо выбора")
        sendNewGame(gameId: gameId, title: label, state: state, body: body, toPeerId: toPeerId)
    }

    func startBattleshipGame(toPeerId: String? = nil) {
        guard canSendNow else { return }
        let gameId = UUID().uuidString.lowercased()
        let myName = effectiveDisplayName
        let state = PetChatGameState(
            gameId: gameId,
            gameType: .battleship,
            battleship: BattleshipGameState.initial(p1PeerId: peerId, p1Name: myName)
        )
        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "battleship",
            "action": "start",
            "p1PeerId": peerId,
            "p1Name": myName
        ]
        sendNewGame(gameId: gameId, title: LT("Морской бой 6×6"), state: state, body: body, toPeerId: toPeerId)
    }

    // MARK: - Outgoing Game Actions

    func sendTTTMove(gameId: String, cell: Int, roomId: String? = nil) {
        let rid = roomId ?? activeRoomId
        guard canSendNow, let (idx, msg) = findGameMessage(gameId: gameId, roomId: rid),
              var gs = msg.gameState, var ttt = gs.ttt else { return }
        let wasFinished = (ttt.status == "finished")
        let myName = effectiveDisplayName
        guard ttt.applyMove(cell: cell, playerPeerId: peerId, playerName: myName) else { return }
        gs.ttt = ttt
        updateGameState(gs, at: idx, roomId: rid)
        if !wasFinished && ttt.status == "finished" {
            if ttt.winnerPeerId == peerId {
                PetGameSounds.win()
                triggerLocalGameWinReaction()
            } else if ttt.winnerPeerId == "draw" {
                PetGameSounds.draw()
            } else {
                PetGameSounds.lose()
            }
        } else {
            PetGameSounds.move()
        }

        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "ttt",
            "action": "move",
            "cell": cell,
            "playerPeerId": peerId,
            "playerName": myName
        ]
        sendGameRelay(body, for: msg, roomId: rid)
    }

    func sendTTTRematch(gameId: String, roomId: String? = nil) {
        let rid = roomId ?? activeRoomId
        guard canSendNow, let (idx, msg) = findGameMessage(gameId: gameId, roomId: rid),
              var gs = msg.gameState, var ttt = gs.ttt else { return }
        let myName = effectiveDisplayName
        ttt.applyRematch(starterPeerId: peerId, starterName: myName)
        gs.ttt = ttt
        updateGameState(gs, at: idx, roomId: rid)

        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "ttt",
            "action": "rematch",
            "starterPeerId": peerId,
            "starterName": myName
        ]
        sendGameRelay(body, for: msg, roomId: rid)
    }

    func sendRPSPick(gameId: String, choice: String, roomId: String? = nil) {
        let rid = roomId ?? activeRoomId
        guard canSendNow, let (idx, msg) = findGameMessage(gameId: gameId, roomId: rid),
              var gs = msg.gameState, var rps = gs.rps else { return }
        let wasFinished = (rps.status == "finished")
        let myName = effectiveDisplayName
        let currentRound = rps.round
        guard rps.applyPick(playerPeerId: peerId, playerName: myName, choice: choice, round: currentRound) else { return }
        gs.rps = rps
        updateGameState(gs, at: idx, roomId: rid)
        if !wasFinished && rps.status == "finished" {
            if rps.winnerPeerId == "draw" {
                PetGameSounds.draw()
            } else if rps.winnerPeerId == peerId {
                PetGameSounds.win()
                triggerLocalGameWinReaction()
            } else {
                PetGameSounds.lose()
            }
        } else {
            PetGameSounds.move()
        }

        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "rps",
            "action": "pick",
            "playerPeerId": peerId,
            "playerName": myName,
            "choice": choice,
            "round": currentRound
        ]
        sendGameRelay(body, for: msg, roomId: rid)
    }

    func sendRPSRematch(gameId: String, roomId: String? = nil) {
        let rid = roomId ?? activeRoomId
        guard canSendNow, let (idx, msg) = findGameMessage(gameId: gameId, roomId: rid),
              var gs = msg.gameState, var rps = gs.rps else { return }
        let nextRound = rps.round + 1
        rps.applyRematch(round: nextRound)
        gs.rps = rps
        updateGameState(gs, at: idx, roomId: rid)

        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "rps",
            "action": "rematch",
            "round": nextRound
        ]
        sendGameRelay(body, for: msg, roomId: rid)
    }

    func sendWheelSpin(gameId: String, roomId: String? = nil) {
        let rid = roomId ?? activeRoomId
        guard canSendNow, let (idx, msg) = findGameMessage(gameId: gameId, roomId: rid),
              var gs = msg.gameState, var wheel = gs.wheel, !wheel.options.isEmpty else { return }
        let winnerIndex = Int.random(in: 0..<wheel.options.count)
        let nextSpin = wheel.spinCount + 1
        let myName = effectiveDisplayName
        wheel.applySpin(winnerIndex: winnerIndex, spinCount: nextSpin, spinnerName: myName)
        gs.wheel = wheel
        updateGameState(gs, at: idx, roomId: rid)

        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "wheel",
            "action": "spin",
            "winnerIndex": winnerIndex,
            "spinCount": nextSpin,
            "spinnerPeerId": peerId,
            "spinnerName": myName
        ]
        sendGameRelay(body, for: msg, roomId: rid)
    }

    func shuffleBattleshipFleet(gameId: String, roomId: String? = nil) {
        let rid = roomId ?? activeRoomId
        guard let (idx, msg) = findGameMessage(gameId: gameId, roomId: rid),
              var gs = msg.gameState, var bs = gs.battleship else { return }
        bs.shuffleMyFleet(for: peerId)
        gs.battleship = bs
        updateGameState(gs, at: idx, roomId: rid)
    }

    func sendBattleshipReady(gameId: String, roomId: String? = nil) {
        let rid = roomId ?? activeRoomId
        guard canSendNow, let (idx, msg) = findGameMessage(gameId: gameId, roomId: rid),
              var gs = msg.gameState, var bs = gs.battleship else { return }
        let myName = effectiveDisplayName
        guard bs.applyReady(playerPeerId: peerId, playerName: myName) else { return }
        gs.battleship = bs
        updateGameState(gs, at: idx, roomId: rid)

        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "battleship",
            "action": "ready",
            "playerPeerId": peerId,
            "playerName": myName
        ]
        sendGameRelay(body, for: msg, roomId: rid)
    }

    func sendBattleshipFire(gameId: String, cell: Int, roomId: String? = nil) {
        let rid = roomId ?? activeRoomId
        guard canSendNow, let (idx, msg) = findGameMessage(gameId: gameId, roomId: rid),
              var gs = msg.gameState, var bs = gs.battleship else { return }
        guard bs.canFire(peerId: peerId, cell: cell) else { return }
        bs.pendingFireCell = cell
        gs.battleship = bs
        updateGameState(gs, at: idx, roomId: rid)
        PetGameSounds.move()

        let myName = effectiveDisplayName
        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "battleship",
            "action": "fire",
            "cell": cell,
            "playerPeerId": peerId,
            "playerName": myName
        ]
        sendGameRelay(body, for: msg, roomId: rid)
    }

    func sendBattleshipRematch(gameId: String, roomId: String? = nil) {
        let rid = roomId ?? activeRoomId
        guard canSendNow, let (idx, msg) = findGameMessage(gameId: gameId, roomId: rid),
              var gs = msg.gameState, var bs = gs.battleship else { return }
        bs.applyRematch()
        gs.battleship = bs
        updateGameState(gs, at: idx, roomId: rid)

        let myName = effectiveDisplayName
        let body: [String: Any] = [
            "kind": "game",
            "gameId": gameId,
            "gameType": "battleship",
            "action": "rematch",
            "starterPeerId": peerId,
            "starterName": myName
        ]
        sendGameRelay(body, for: msg, roomId: rid)
    }

    // MARK: - Incoming Game Handler

    func handleIncomingGame(
        body: [String: Any],
        fromPeerId: String,
        fromName: String,
        senderLabel: String? = nil,
        fromPlatform: String,
        msgId: String,
        at: TimeInterval,
        roomId: String,
        toPeerId: String?
    ) {
        guard let gameId = body["gameId"] as? String, !gameId.isEmpty,
              let gameTypeRaw = body["gameType"] as? String,
              let gameType = PetChatGameType(rawValue: gameTypeRaw),
              let action = body["action"] as? String else { return }

        if action == "start" {
            // Avoid duplicate card if already present
            if findGameMessage(gameId: gameId, roomId: roomId) != nil { return }
            guard let initialState = buildInitialIncomingState(
                gameId: gameId,
                gameType: gameType,
                body: body,
                fromPeerId: fromPeerId,
                fromName: fromName
            ) else { return }
            let label = gameDisplayTitle(for: initialState)
            let msg = PetLinkMessage(
                id: gameId,
                direction: "in",
                kind: "game",
                senderName: fromName,
                senderPlatform: fromPlatform,
                text: label,
                title: label,
                effect: nil,
                style: nil,
                at: at,
                toPeerId: toPeerId,
                toName: toPeerId != nil ? effectiveDisplayName : nil,
                gameState: initialState
            )
            recordMessage(msg, roomId: roomId)
            markIncomingUnread(for: roomId)
            let inviteText = L("🎮 Зовёт в игру: \(label)", "🎮 Invites you to play: \(label)")
            onIncomingChat?(fromPeerId, senderLabel ?? fromName, toPeerId != nil, inviteText)
            return
        }

        guard let (idx, existingMsg) = findGameMessage(gameId: gameId, roomId: roomId),
              var gs = existingMsg.gameState, gs.gameType == gameType else { return }

        switch gameType {
        case .ttt:
            guard var ttt = gs.ttt else { return }
            let wasFinished = (ttt.status == "finished")
            if action == "move", let cell = Self.parseInt(body["cell"]) {
                let pId = (body["playerPeerId"] as? String) ?? fromPeerId
                let pName = (body["playerName"] as? String) ?? fromName
                if ttt.applyMove(cell: cell, playerPeerId: pId, playerName: pName) {
                    gs.ttt = ttt
                    updateGameState(gs, at: idx, roomId: roomId)
                    if !wasFinished && ttt.status == "finished" {
                        if ttt.winnerPeerId == peerId {
                            PetGameSounds.win()
                            triggerLocalGameWinReaction()
                        } else if ttt.winnerPeerId == "draw" {
                            PetGameSounds.draw()
                        } else {
                            PetGameSounds.lose()
                        }
                    } else {
                        PetGameSounds.move()
                    }
                }
            } else if action == "rematch" {
                let sId = (body["starterPeerId"] as? String) ?? fromPeerId
                let sName = (body["starterName"] as? String) ?? fromName
                ttt.applyRematch(starterPeerId: sId, starterName: sName)
                gs.ttt = ttt
                updateGameState(gs, at: idx, roomId: roomId)
            }

        case .rps:
            guard var rps = gs.rps else { return }
            let wasFinished = (rps.status == "finished")
            if action == "pick", let choice = body["choice"] as? String {
                let pId = (body["playerPeerId"] as? String) ?? fromPeerId
                let pName = (body["playerName"] as? String) ?? fromName
                let r = Self.parseInt(body["round"]) ?? rps.round
                if rps.applyPick(playerPeerId: pId, playerName: pName, choice: choice, round: r) {
                    gs.rps = rps
                    updateGameState(gs, at: idx, roomId: roomId)
                    if !wasFinished && rps.status == "finished" {
                        if rps.winnerPeerId == "draw" {
                            PetGameSounds.draw()
                        } else if rps.winnerPeerId == peerId {
                            PetGameSounds.win()
                            triggerLocalGameWinReaction()
                        } else {
                            PetGameSounds.lose()
                        }
                    } else {
                        PetGameSounds.move()
                    }
                }
            } else if action == "rematch" {
                let r = Self.parseInt(body["round"]) ?? (rps.round + 1)
                rps.applyRematch(round: r)
                gs.rps = rps
                updateGameState(gs, at: idx, roomId: roomId)
            }

        case .wheel:
            guard var wheel = gs.wheel else { return }
            if action == "spin", let winnerIdx = Self.parseInt(body["winnerIndex"]) {
                let sc = Self.parseInt(body["spinCount"]) ?? (wheel.spinCount + 1)
                let sName = (body["spinnerName"] as? String) ?? fromName
                wheel.applySpin(winnerIndex: winnerIdx, spinCount: sc, spinnerName: sName)
                gs.wheel = wheel
                updateGameState(gs, at: idx, roomId: roomId)
            }

        case .battleship:
            guard var bs = gs.battleship else { return }
            let wasFinished = (bs.phase == "finished")
            switch action {
            case "ready":
                let pId = (body["playerPeerId"] as? String) ?? fromPeerId
                let pName = (body["playerName"] as? String) ?? fromName
                if bs.applyReady(playerPeerId: pId, playerName: pName) {
                    gs.battleship = bs
                    updateGameState(gs, at: idx, roomId: roomId)
                }

            case "fire":
                guard let cell = Self.parseInt(body["cell"]) else { return }
                let shooterId = (body["playerPeerId"] as? String) ?? fromPeerId
                let shooterName = (body["playerName"] as? String) ?? fromName
                // Only evaluate if I am one of the players in this game
                guard peerId == bs.p1PeerId || peerId == bs.p2PeerId else { return }
                guard let outcome = bs.evaluateIncomingFire(
                    cell: cell,
                    shooterPeerId: shooterId,
                    shooterName: shooterName,
                    myPeerId: peerId
                ) else { return }
                gs.battleship = bs
                updateGameState(gs, at: idx, roomId: roomId)
                if outcome.gameOver {
                    PetGameSounds.lose()
                } else if !outcome.sunkCells.isEmpty {
                    PetGameSounds.sunk()
                } else if outcome.hit {
                    PetGameSounds.hit()
                } else {
                    PetGameSounds.miss()
                }

                var resultBody: [String: Any] = [
                    "kind": "game",
                    "gameId": gameId,
                    "gameType": "battleship",
                    "action": "result",
                    "cell": cell,
                    "shooterPeerId": shooterId,
                    "hit": outcome.hit,
                    "sunkCells": outcome.sunkCells,
                    "gameOver": outcome.gameOver
                ]
                if let rev = outcome.revealShips {
                    resultBody["revealShips"] = rev
                }
                sendGameRelay(resultBody, for: existingMsg, roomId: roomId, overrideDirectPeer: shooterId)

            case "result":
                guard let cell = Self.parseInt(body["cell"]),
                      let hit = body["hit"] as? Bool else { return }
                let shooterId = (body["shooterPeerId"] as? String) ?? peerId
                let sunkCells = Self.parseIntArray(body["sunkCells"])
                let gameOver = (body["gameOver"] as? Bool) ?? false
                let revealShips = Self.parseIntArray(body["revealShips"])
                bs.applyFireResult(
                    cell: cell,
                    shooterPeerId: shooterId,
                    hit: hit,
                    sunkCells: sunkCells,
                    gameOver: gameOver,
                    revealShips: revealShips.isEmpty ? nil : revealShips,
                    myPeerId: peerId
                )
                gs.battleship = bs
                updateGameState(gs, at: idx, roomId: roomId)
                if !wasFinished && bs.phase == "finished" {
                    if bs.winnerPeerId == peerId {
                        PetGameSounds.win()
                        triggerLocalGameWinReaction()
                    } else {
                        PetGameSounds.lose()
                    }
                } else if !sunkCells.isEmpty {
                    PetGameSounds.sunk()
                } else if hit {
                    PetGameSounds.hit()
                } else {
                    PetGameSounds.miss()
                }

            case "rematch":
                bs.applyRematch()
                gs.battleship = bs
                updateGameState(gs, at: idx, roomId: roomId)

            default:
                break
            }
        }
    }

    // MARK: - Helpers

    private func sendNewGame(
        gameId: String,
        title: String,
        state: PetChatGameState,
        body: [String: Any],
        toPeerId: String?
    ) {
        let target = resolvedTarget(overridePeerId: toPeerId)
        let rid = activeRoomId
        let msg = PetLinkMessage(
            id: gameId,
            direction: "out",
            kind: "game",
            senderName: effectiveDisplayName,
            senderPlatform: "macos",
            text: title,
            title: title,
            effect: nil,
            style: nil,
            at: Date().timeIntervalSince1970,
            toPeerId: target.peerId,
            toName: target.name,
            gameState: state
        )
        recordMessage(msg, roomId: rid)
        let targetRoom = rooms.first(where: { $0.id == rid })
        sendEphemeralRelay(body, room: targetRoom, targetOverride: target.peerId)
    }

    private func sendGameRelay(
        _ body: [String: Any],
        for msg: PetLinkMessage,
        roomId: String,
        overrideDirectPeer: String? = nil
    ) {
        let targetRoom = rooms.first(where: { $0.id == roomId })
        let targetOverride: String?
        if msg.direction == "out" {
            targetOverride = msg.toPeerId
        } else if msg.toPeerId == peerId {
            targetOverride = overrideDirectPeer ?? opponentPeerId(for: msg.gameState)
        } else {
            targetOverride = nil
        }
        sendEphemeralRelay(body, room: targetRoom, targetOverride: targetOverride)
    }

    private func opponentPeerId(for state: PetChatGameState?) -> String? {
        guard let state else { return nil }
        switch state.gameType {
        case .ttt:
            guard let t = state.ttt else { return nil }
            return t.xPeerId == peerId ? t.oPeerId : t.xPeerId
        case .rps:
            guard let r = state.rps else { return nil }
            return r.p1PeerId == peerId ? r.p2PeerId : r.p1PeerId
        case .wheel:
            guard let w = state.wheel else { return nil }
            return w.creatorPeerId == peerId ? nil : w.creatorPeerId
        case .battleship:
            guard let b = state.battleship else { return nil }
            return b.p1PeerId == peerId ? b.p2PeerId : b.p1PeerId
        }
    }

    private func findGameMessage(gameId: String, roomId: String) -> (Int, PetLinkMessage)? {
        guard let list = messagesByRoom[roomId],
              let idx = list.firstIndex(where: { $0.id == gameId && $0.kind == "game" }) else {
            return nil
        }
        return (idx, list[idx])
    }

    private func updateGameState(_ state: PetChatGameState, at index: Int, roomId: String) {
        guard var list = messagesByRoom[roomId], list.indices.contains(index) else { return }
        list[index].gameState = state
        messagesByRoom[roomId] = list
        if roomId == activeRoomId {
            messages = list
        }
        saveHistory()
    }

    private func buildInitialIncomingState(
        gameId: String,
        gameType: PetChatGameType,
        body: [String: Any],
        fromPeerId: String,
        fromName: String
    ) -> PetChatGameState? {
        switch gameType {
        case .ttt:
            let cId = (body["creatorPeerId"] as? String) ?? fromPeerId
            let cName = (body["creatorName"] as? String) ?? fromName
            return PetChatGameState(
                gameId: gameId,
                gameType: .ttt,
                ttt: TTTGameState.initial(creatorPeerId: cId, creatorName: cName)
            )
        case .rps:
            let p1Id = (body["p1PeerId"] as? String) ?? fromPeerId
            let p1Name = (body["p1Name"] as? String) ?? fromName
            let round = Self.parseInt(body["round"]) ?? 1
            return PetChatGameState(
                gameId: gameId,
                gameType: .rps,
                rps: RPSGameState.initial(p1PeerId: p1Id, p1Name: p1Name, round: round)
            )
        case .wheel:
            let mode = (body["wheelMode"] as? String) ?? "coin"
            let options = (body["options"] as? [String]) ?? ["Орёл", "Решка"]
            let winnerIdx = Self.parseInt(body["winnerIndex"]) ?? 0
            let spinCount = Self.parseInt(body["spinCount"]) ?? 1
            let cId = (body["creatorPeerId"] as? String) ?? fromPeerId
            let cName = (body["creatorName"] as? String) ?? fromName
            return PetChatGameState(
                gameId: gameId,
                gameType: .wheel,
                wheel: WheelGameState.initial(
                    wheelMode: mode,
                    options: options,
                    winnerIndex: winnerIdx,
                    spinCount: spinCount,
                    creatorPeerId: cId,
                    creatorName: cName
                )
            )
        case .battleship:
            let p1Id = (body["p1PeerId"] as? String) ?? fromPeerId
            let p1Name = (body["p1Name"] as? String) ?? fromName
            return PetChatGameState(
                gameId: gameId,
                gameType: .battleship,
                battleship: BattleshipGameState.initial(p1PeerId: p1Id, p1Name: p1Name)
            )
        }
    }

    private func gameDisplayTitle(for state: PetChatGameState) -> String {
        switch state.gameType {
        case .ttt: return LT("Крестики-нолики")
        case .rps: return LT("Камень-ножницы-бумага")
        case .wheel: return state.wheel?.wheelMode == "coin" ? LT("Монетка") : LT("Колесо выбора")
        case .battleship: return LT("Морской бой 6×6")
        }
    }

    private func triggerLocalGameWinReaction() {
        (NSApp.delegate as? CompanionDelegate)?.playEffectFromUI(.confetti)
    }

    private static func parseInt(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }

    private static func parseIntArray(_ value: Any?) -> [Int] {
        if let arr = value as? [Int] { return arr }
        if let arr = value as? [Any] {
            return arr.compactMap { parseInt($0) }
        }
        return []
    }
}
