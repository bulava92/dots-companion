import Foundation

enum PetChatGameType: String, Codable, Equatable, CaseIterable, Identifiable {
    case ttt
    case rps
    case wheel
    case battleship

    var id: String { rawValue }
}

struct PetChatGameState: Codable, Equatable {
    let gameId: String
    let gameType: PetChatGameType
    var ttt: TTTGameState? = nil
    var rps: RPSGameState? = nil
    var wheel: WheelGameState? = nil
    var battleship: BattleshipGameState? = nil
}

// MARK: - 1. Tic-Tac-Toe (3x3, 3-piece Infinity no-draw rule)

struct TTTGameState: Codable, Equatable {
    var cells: [String] // 9 items: "" | "X" | "O"
    var xMoves: [Int]
    var oMoves: [Int]
    var turn: String // "X" | "O"
    var xPeerId: String
    var xName: String
    var oPeerId: String?
    var oName: String?
    var status: String // "playing" | "finished"
    var winnerSymbol: String?
    var winnerPeerId: String?
    var winnerName: String?
    var winLine: [Int]?
    var round: Int

    static let winLines: [[Int]] = [
        [0, 1, 2], [3, 4, 5], [6, 7, 8],
        [0, 3, 6], [1, 4, 7], [2, 5, 8],
        [0, 4, 8], [2, 4, 6]
    ]

    static func initial(creatorPeerId: String, creatorName: String) -> TTTGameState {
        TTTGameState(
            cells: Array(repeating: "", count: 9),
            xMoves: [],
            oMoves: [],
            turn: "X",
            xPeerId: creatorPeerId,
            xName: creatorName,
            oPeerId: nil,
            oName: nil,
            status: "playing",
            winnerSymbol: nil,
            winnerPeerId: nil,
            winnerName: nil,
            winLine: nil,
            round: 1
        )
    }

    var fadingCellIndex: Int? {
        guard status == "playing" else { return nil }
        if turn == "X" && xMoves.count >= 3 { return xMoves.first }
        if turn == "O" && oMoves.count >= 3 { return oMoves.first }
        return nil
    }

    func canPlay(peerId: String) -> Bool {
        guard status == "playing" else { return false }
        if turn == "X" {
            return peerId == xPeerId
        }
        if let op = oPeerId {
            return peerId == op
        }
        return peerId != xPeerId
    }

    @discardableResult
    mutating func applyMove(cell: Int, playerPeerId: String, playerName: String) -> Bool {
        guard status == "playing", (0..<9).contains(cell), cells.count == 9, cells[cell].isEmpty else {
            return false
        }
        if turn == "X" {
            guard playerPeerId == xPeerId else { return false }
            if xMoves.count >= 3 {
                let oldest = xMoves.removeFirst()
                if (0..<9).contains(oldest), cells[oldest] == "X" {
                    cells[oldest] = ""
                }
            }
            cells[cell] = "X"
            xMoves.append(cell)
        } else {
            if let op = oPeerId {
                guard playerPeerId == op else { return false }
            } else {
                guard playerPeerId != xPeerId else { return false }
                oPeerId = playerPeerId
                oName = playerName
            }
            if oMoves.count >= 3 {
                let oldest = oMoves.removeFirst()
                if (0..<9).contains(oldest), cells[oldest] == "O" {
                    cells[oldest] = ""
                }
            }
            cells[cell] = "O"
            oMoves.append(cell)
        }

        if let line = Self.winLines.first(where: {
            cells[$0[0]] == turn && cells[$0[1]] == turn && cells[$0[2]] == turn
        }) {
            status = "finished"
            winnerSymbol = turn
            winnerPeerId = (turn == "X") ? xPeerId : oPeerId
            winnerName = (turn == "X") ? xName : oName
            winLine = line
        } else {
            turn = (turn == "X") ? "O" : "X"
        }
        return true
    }

    mutating func applyRematch(starterPeerId: String, starterName: String) {
        if let op = oPeerId, let on = oName {
            let prevXId = xPeerId
            let prevXName = xName
            xPeerId = op
            xName = on
            oPeerId = prevXId
            oName = prevXName
        } else if starterPeerId != xPeerId {
            oPeerId = xPeerId
            oName = xName
            xPeerId = starterPeerId
            xName = starterName
        }
        cells = Array(repeating: "", count: 9)
        xMoves = []
        oMoves = []
        turn = "X"
        status = "playing"
        winnerSymbol = nil
        winnerPeerId = nil
        winnerName = nil
        winLine = nil
        round += 1
    }
}

// MARK: - 2. Rock-Paper-Scissors

struct RPSGameState: Codable, Equatable {
    var p1PeerId: String
    var p1Name: String
    var p2PeerId: String?
    var p2Name: String?
    var p1Choice: String? // "rock" | "paper" | "scissors"
    var p2Choice: String?
    var p1Score: Int
    var p2Score: Int
    var round: Int
    var status: String // "playing" | "finished"
    var winnerPeerId: String? // peerId or "draw"

    static let validChoices: Set<String> = ["rock", "paper", "scissors"]

    static func initial(p1PeerId: String, p1Name: String, round: Int = 1) -> RPSGameState {
        RPSGameState(
            p1PeerId: p1PeerId,
            p1Name: p1Name,
            p2PeerId: nil,
            p2Name: nil,
            p1Choice: nil,
            p2Choice: nil,
            p1Score: 0,
            p2Score: 0,
            round: round,
            status: "playing",
            winnerPeerId: nil
        )
    }

    func myChoice(for peerId: String) -> String? {
        if peerId == p1PeerId { return p1Choice }
        if peerId == p2PeerId { return p2Choice }
        return nil
    }

    func canPick(peerId: String) -> Bool {
        guard status == "playing" else { return false }
        if peerId == p1PeerId { return p1Choice == nil }
        if let p2 = p2PeerId {
            return peerId == p2 && p2Choice == nil
        }
        return true
    }

    @discardableResult
    mutating func applyPick(playerPeerId: String, playerName: String, choice: String, round pickRound: Int) -> Bool {
        guard Self.validChoices.contains(choice) else { return false }
        if pickRound > round {
            round = pickRound
            p1Choice = nil
            p2Choice = nil
            status = "playing"
            winnerPeerId = nil
        }
        guard pickRound == round, status == "playing" else { return false }

        if playerPeerId == p1PeerId {
            guard p1Choice == nil else { return false }
            p1Choice = choice
        } else {
            if p2PeerId == nil {
                p2PeerId = playerPeerId
                p2Name = playerName
            }
            guard playerPeerId == p2PeerId, p2Choice == nil else { return false }
            p2Choice = choice
        }

        if let c1 = p1Choice, let c2 = p2Choice {
            status = "finished"
            if c1 == c2 {
                winnerPeerId = "draw"
            } else if Self.beats(c1, c2) {
                winnerPeerId = p1PeerId
                p1Score += 1
            } else {
                winnerPeerId = p2PeerId
                p2Score += 1
            }
        }
        return true
    }

    mutating func applyRematch(round newRound: Int) {
        let nextRound = max(round + 1, newRound)
        round = nextRound
        p1Choice = nil
        p2Choice = nil
        status = "playing"
        winnerPeerId = nil
    }

    private static func beats(_ a: String, _ b: String) -> Bool {
        (a == "rock" && b == "scissors") ||
        (a == "scissors" && b == "paper") ||
        (a == "paper" && b == "rock")
    }
}

// MARK: - 3. Decision Wheel / Coin Flip

struct WheelGameState: Codable, Equatable {
    var wheelMode: String // "coin" | "wheel"
    var options: [String]
    var winnerIndex: Int
    var spinCount: Int
    var creatorPeerId: String
    var creatorName: String
    var lastSpinnerName: String

    static func initial(
        wheelMode: String,
        options: [String],
        winnerIndex: Int,
        spinCount: Int = 1,
        creatorPeerId: String,
        creatorName: String
    ) -> WheelGameState {
        let safeOptions = options.isEmpty ? ["Орёл", "Решка"] : options
        let clamped = max(0, min(winnerIndex, safeOptions.count - 1))
        return WheelGameState(
            wheelMode: wheelMode == "coin" ? "coin" : "wheel",
            options: safeOptions,
            winnerIndex: clamped,
            spinCount: max(1, spinCount),
            creatorPeerId: creatorPeerId,
            creatorName: creatorName,
            lastSpinnerName: creatorName
        )
    }

    var winnerLabel: String {
        guard !options.isEmpty else { return "" }
        let idx = max(0, min(winnerIndex, options.count - 1))
        return options[idx]
    }

    mutating func applySpin(winnerIndex: Int, spinCount: Int, spinnerName: String) {
        guard !options.isEmpty else { return }
        self.winnerIndex = max(0, min(winnerIndex, options.count - 1))
        self.spinCount = max(self.spinCount + 1, spinCount)
        self.lastSpinnerName = spinnerName
    }
}

// MARK: - 4. Mini Battleship 6x6

struct BattleshipFireOutcome {
    let hit: Bool
    let sunkCells: [Int]
    let gameOver: Bool
    let revealShips: [Int]?
}

struct BattleshipGameState: Codable, Equatable {
    static let gridSize = 6
    static let shipSizes = [3, 2, 2, 1]

    var p1PeerId: String
    var p1Name: String
    var p2PeerId: String?
    var p2Name: String?
    var p1Ready: Bool
    var p2Ready: Bool
    var phase: String // "setup" | "playing" | "finished"
    var turnPeerId: String?
    var winnerPeerId: String?
    var winnerName: String?
    var round: Int

    // Local-only board state
    var myShips: [[Int]]
    var incomingHits: [Int]
    var incomingMisses: [Int]

    // Fog-of-war enemy board state
    var enemyHits: [Int]
    var enemyMisses: [Int]
    var enemySunkCells: [Int]
    var enemyRevealedShips: [Int]
    var pendingFireCell: Int?

    static func initial(p1PeerId: String, p1Name: String) -> BattleshipGameState {
        BattleshipGameState(
            p1PeerId: p1PeerId,
            p1Name: p1Name,
            p2PeerId: nil,
            p2Name: nil,
            p1Ready: false,
            p2Ready: false,
            phase: "setup",
            turnPeerId: nil,
            winnerPeerId: nil,
            winnerName: nil,
            round: 1,
            myShips: generateRandomFleet(),
            incomingHits: [],
            incomingMisses: [],
            enemyHits: [],
            enemyMisses: [],
            enemySunkCells: [],
            enemyRevealedShips: [],
            pendingFireCell: nil
        )
    }

    static func generateRandomFleet() -> [[Int]] {
        let n = gridSize
        for _ in 0..<250 {
            var occupied = Set<Int>()
            var ships: [[Int]] = []
            var allPlaced = true

            for size in shipSizes {
                var placed = false
                for _ in 0..<80 {
                    let horizontal = Bool.random()
                    let row = Int.random(in: 0..<(horizontal ? n : (n - size + 1)))
                    let col = Int.random(in: 0..<(horizontal ? (n - size + 1) : n))
                    var candidate: [Int] = []
                    var valid = true

                    for step in 0..<size {
                        let r = horizontal ? row : (row + step)
                        let c = horizontal ? (col + step) : col
                        let idx = r * n + c
                        if occupied.contains(idx) {
                            valid = false
                            break
                        }
                        for dr in -1...1 where valid {
                            for dc in -1...1 {
                                let nr = r + dr
                                let nc = c + dc
                                if nr >= 0 && nr < n && nc >= 0 && nc < n {
                                    if occupied.contains(nr * n + nc) {
                                        valid = false
                                        break
                                    }
                                }
                            }
                        }
                        if !valid { break }
                        candidate.append(idx)
                    }

                    if valid {
                        for idx in candidate { occupied.insert(idx) }
                        ships.append(candidate)
                        placed = true
                        break
                    }
                }
                if !placed {
                    allPlaced = false
                    break
                }
            }
            if allPlaced {
                return ships
            }
        }
        // Guaranteed valid non-touching 6x6 fallback: [3, 2, 2, 1]
        return [[0, 1, 2], [12, 13], [16, 17], [30]]
    }

    var myShipCells: Set<Int> {
        Set(myShips.flatMap { $0 })
    }

    func isPlayerReady(_ peerId: String) -> Bool {
        if peerId == p1PeerId { return p1Ready }
        if peerId == p2PeerId { return p2Ready }
        return false
    }

    func canFire(peerId: String, cell: Int) -> Bool {
        guard phase == "playing",
              turnPeerId == peerId,
              pendingFireCell == nil,
              (0..<(Self.gridSize * Self.gridSize)).contains(cell),
              !enemyHits.contains(cell),
              !enemyMisses.contains(cell) else {
            return false
        }
        return true
    }

    mutating func shuffleMyFleet(for peerId: String) {
        guard phase == "setup", !isPlayerReady(peerId) else { return }
        myShips = Self.generateRandomFleet()
    }

    @discardableResult
    mutating func applyReady(playerPeerId: String, playerName: String) -> Bool {
        guard phase == "setup" else { return false }
        if playerPeerId == p1PeerId {
            p1Ready = true
        } else {
            if p2PeerId == nil {
                p2PeerId = playerPeerId
                p2Name = playerName
            }
            guard playerPeerId == p2PeerId else { return false }
            p2Ready = true
        }
        if p1Ready && p2Ready {
            phase = "playing"
            turnPeerId = p1PeerId
        }
        return true
    }

    /// Evaluated on the defender's client when receiving an incoming "fire" packet.
    mutating func evaluateIncomingFire(cell: Int, shooterPeerId: String, shooterName: String, myPeerId: String) -> BattleshipFireOutcome? {
        guard phase == "playing",
              shooterPeerId != myPeerId,
              (0..<(Self.gridSize * Self.gridSize)).contains(cell) else {
            return nil
        }

        let isHit = myShipCells.contains(cell)
        if isHit {
            if !incomingHits.contains(cell) {
                incomingHits.append(cell)
            }
            var sunkCells: [Int] = []
            if let ship = myShips.first(where: { $0.contains(cell) }) {
                if ship.allSatisfy({ incomingHits.contains($0) }) {
                    sunkCells = ship
                }
            }
            let hitSet = Set(incomingHits)
            let allSunk = !myShipCells.isEmpty && myShipCells.isSubset(of: hitSet)
            if allSunk {
                phase = "finished"
                winnerPeerId = shooterPeerId
                winnerName = (shooterPeerId == p1PeerId) ? p1Name : (p2Name ?? shooterName)
                turnPeerId = nil
                return BattleshipFireOutcome(
                    hit: true,
                    sunkCells: sunkCells,
                    gameOver: true,
                    revealShips: myShips.flatMap { $0 }
                )
            } else {
                turnPeerId = shooterPeerId
                return BattleshipFireOutcome(
                    hit: true,
                    sunkCells: sunkCells,
                    gameOver: false,
                    revealShips: nil
                )
            }
        } else {
            if !incomingMisses.contains(cell) {
                incomingMisses.append(cell)
            }
            turnPeerId = myPeerId
            return BattleshipFireOutcome(
                hit: false,
                sunkCells: [],
                gameOver: false,
                revealShips: nil
            )
        }
    }

    /// Applied on the attacker's client (or spectator) when receiving a "result" packet.
    mutating func applyFireResult(
        cell: Int,
        shooterPeerId: String,
        hit: Bool,
        sunkCells: [Int],
        gameOver: Bool,
        revealShips: [Int]?,
        myPeerId: String
    ) {
        pendingFireCell = nil
        if shooterPeerId == myPeerId {
            if hit {
                if !enemyHits.contains(cell) { enemyHits.append(cell) }
                for s in sunkCells where !enemySunkCells.contains(s) {
                    enemySunkCells.append(s)
                }
            } else {
                if !enemyMisses.contains(cell) { enemyMisses.append(cell) }
            }
            if let rev = revealShips, !rev.isEmpty {
                enemyRevealedShips = rev
            }
        }

        if gameOver {
            phase = "finished"
            winnerPeerId = shooterPeerId
            winnerName = (shooterPeerId == p1PeerId) ? p1Name : p2Name
            turnPeerId = nil
        } else if hit {
            turnPeerId = shooterPeerId
        } else {
            turnPeerId = (shooterPeerId == p1PeerId) ? p2PeerId : p1PeerId
        }
    }

    mutating func applyRematch() {
        p1Ready = false
        p2Ready = false
        phase = "setup"
        turnPeerId = nil
        winnerPeerId = nil
        winnerName = nil
        round += 1
        myShips = Self.generateRandomFleet()
        incomingHits = []
        incomingMisses = []
        enemyHits = []
        enemyMisses = []
        enemySunkCells = []
        enemyRevealedShips = []
        pendingFireCell = nil
    }
}
