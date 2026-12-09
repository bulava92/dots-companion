import type { PetLinkMessage } from "../types/companion";
import { t } from "./i18n";

export type PetChatGameType = "ttt" | "rps" | "wheel" | "battleship";
export type RpsChoice = "rock" | "paper" | "scissors";
export type WheelMode = "coin" | "wheel";
export type BattleshipPhase = "setup" | "playing" | "finished";

export interface TttGameState {
  cells: string[]; // 9 items: "" | "X" | "O"
  xMoves: number[];
  oMoves: number[];
  turn: "X" | "O";
  xPeerId: string;
  xName: string;
  oPeerId?: string | null;
  oName?: string | null;
  status: "playing" | "finished";
  winnerSymbol?: "X" | "O" | null;
  winnerPeerId?: string | null;
  winnerName?: string | null;
  winLine?: number[] | null;
  round: number;
}

export interface RpsGameState {
  p1PeerId: string;
  p1Name: string;
  p2PeerId?: string | null;
  p2Name?: string | null;
  p1Choice?: RpsChoice | null;
  p2Choice?: RpsChoice | null;
  p1Score: number;
  p2Score: number;
  round: number;
  status: "playing" | "finished";
  winnerPeerId?: string | null; // peerId or "draw"
}

export interface WheelGameState {
  wheelMode: WheelMode;
  options: string[];
  winnerIndex: number;
  spinCount: number;
  creatorPeerId: string;
  creatorName: string;
  lastSpinnerPeerId?: string | null;
  lastSpinnerName?: string | null;
}

export interface BattleshipGameState {
  p1PeerId: string;
  p1Name: string;
  p2PeerId?: string | null;
  p2Name?: string | null;
  p1Ready: boolean;
  p2Ready: boolean;
  phase: BattleshipPhase;
  turnPeerId?: string | null;
  winnerPeerId?: string | null;
  winnerName?: string | null;
  round: number;
  // Local-only board state (never leaked except revealShips on gameOver)
  myShips: number[][];
  incomingHits: number[];
  incomingMisses: number[];
  enemyHits: number[];
  enemyMisses: number[];
  enemySunkCells: number[];
  enemyRevealedShips?: number[];
  pendingFireCell?: number | null;
}

export interface PetChatGameState {
  gameId: string;
  gameType: PetChatGameType;
  ttt?: TttGameState | null;
  rps?: RpsGameState | null;
  wheel?: WheelGameState | null;
  battleship?: BattleshipGameState | null;
}

export type PetGameActionPayload = Record<string, unknown> & {
  kind: "game";
  gameId: string;
  gameType: PetChatGameType;
  action: string;
};

export interface GameTransitionResult {
  state: PetChatGameState | null;
  changed: boolean;
  autoReply?: PetGameActionPayload | null;
  celebrateWin?: { effect: string; caption: string } | null;
}

export const TTT_WIN_LINES: ReadonlyArray<readonly [number, number, number]> = [
  [0, 1, 2],
  [3, 4, 5],
  [6, 7, 8],
  [0, 3, 6],
  [1, 4, 7],
  [2, 5, 8],
  [0, 4, 8],
  [2, 4, 6],
];

const BATTLESHIP_SIZES = [3, 2, 2, 1] as const;
const BS_GRID = 6;

export function checkTttWin(cells: string[]): { symbol: "X" | "O"; line: number[] } | null {
  for (const [a, b, c] of TTT_WIN_LINES) {
    const v = cells[a];
    if ((v === "X" || v === "O") && v === cells[b] && v === cells[c]) {
      return { symbol: v, line: [a, b, c] };
    }
  }
  return null;
}

export function generateBattleshipFleet(): number[][] {
  for (let attempt = 0; attempt < 80; attempt++) {
    const occupied = new Set<number>();
    const ships: number[][] = [];
    let ok = true;

    for (const size of BATTLESHIP_SIZES) {
      let placed: number[] | null = null;
      for (let tries = 0; tries < 50; tries++) {
        const horiz = Math.random() < 0.5;
        const row = Math.floor(Math.random() * (horiz ? BS_GRID : BS_GRID - size + 1));
        const col = Math.floor(Math.random() * (horiz ? BS_GRID - size + 1 : BS_GRID));
        const cells: number[] = [];
        let conflict = false;

        for (let i = 0; i < size; i++) {
          const r = horiz ? row : row + i;
          const c = horiz ? col + i : col;
          const idx = r * BS_GRID + c;
          cells.push(idx);
          for (let dr = -1; dr <= 1 && !conflict; dr++) {
            for (let dc = -1; dc <= 1; dc++) {
              const nr = r + dr;
              const nc = c + dc;
              if (nr >= 0 && nr < BS_GRID && nc >= 0 && nc < BS_GRID) {
                if (occupied.has(nr * BS_GRID + nc)) {
                  conflict = true;
                  break;
                }
              }
            }
          }
          if (conflict) break;
        }

        if (!conflict) {
          placed = cells;
          break;
        }
      }

      if (!placed) {
        ok = false;
        break;
      }
      for (const idx of placed) occupied.add(idx);
      ships.push(placed);
    }

    if (ok && ships.length === BATTLESHIP_SIZES.length) {
      return ships;
    }
  }

  // Deterministic valid fallback (no orthogonal or diagonal touching)
  return [
    [0, 1, 2],
    [16, 17],
    [24, 30],
    [35],
  ];
}

function asStr(val: unknown, fallback = ""): string {
  return typeof val === "string" ? val : fallback;
}

function asInt(val: unknown, fallback = -1): number {
  return typeof val === "number" && Number.isFinite(val) ? Math.trunc(val) : fallback;
}

function isRpsChoice(val: unknown): val is RpsChoice {
  return val === "rock" || val === "paper" || val === "scissors";
}

function dedupeNums(arr: number[]): number[] {
  return Array.from(new Set(arr));
}

function resolveRpsWinner(c1: RpsChoice, c2: RpsChoice): 0 | 1 | 2 {
  if (c1 === c2) return 0;
  if (
    (c1 === "rock" && c2 === "scissors") ||
    (c1 === "scissors" && c2 === "paper") ||
    (c1 === "paper" && c2 === "rock")
  ) {
    return 1;
  }
  return 2;
}

export function gameSummaryText(state: PetChatGameState): string {
  switch (state.gameType) {
    case "ttt":
      return "Крестики-нолики";
    case "rps":
      return "Камень-ножницы-бумага";
    case "wheel":
      return state.wheel?.wheelMode === "coin" ? "Монетка" : "Колесо выбора";
    case "battleship":
      return "Мини-морской бой";
  }
}

function applyTttAction(
  existing: TttGameState | null | undefined,
  payload: Record<string, unknown>,
  myPeerId: string
): { ttt: TttGameState | null; changed: boolean; celebrateWin?: { effect: string; caption: string } | null } {
  const action = asStr(payload.action);

  if (action === "start") {
    if (existing) return { ttt: existing, changed: false };
    const creatorPeerId = asStr(payload.creatorPeerId);
    const creatorName = asStr(payload.creatorName, "Игрок");
    return {
      changed: true,
      ttt: {
        cells: Array(9).fill(""),
        xMoves: [],
        oMoves: [],
        turn: "X",
        xPeerId: creatorPeerId,
        xName: creatorName,
        oPeerId: null,
        oName: null,
        status: "playing",
        winnerSymbol: null,
        winnerPeerId: null,
        winnerName: null,
        winLine: null,
        round: 1,
      },
    };
  }

  if (!existing) return { ttt: null, changed: false };

  if (action === "move") {
    if (existing.status !== "playing") return { ttt: existing, changed: false };
    const cell = asInt(payload.cell, -1);
    const playerPeerId = asStr(payload.playerPeerId);
    const playerName = asStr(payload.playerName, "Игрок");
    if (cell < 0 || cell > 8 || existing.cells[cell] !== "" || !playerPeerId) {
      return { ttt: existing, changed: false };
    }

    let oPeerId = existing.oPeerId ?? null;
    let oName = existing.oName ?? null;

    if (existing.turn === "X") {
      if (existing.xPeerId && playerPeerId !== existing.xPeerId) {
        return { ttt: existing, changed: false };
      }
    } else {
      if (!oPeerId) {
        if (playerPeerId === existing.xPeerId) return { ttt: existing, changed: false };
        oPeerId = playerPeerId;
        oName = playerName;
      } else if (playerPeerId !== oPeerId) {
        return { ttt: existing, changed: false };
      }
    }

    const cells = [...existing.cells];
    const xMoves = [...existing.xMoves];
    const oMoves = [...existing.oMoves];

    if (existing.turn === "X") {
      if (xMoves.length >= 3) {
        const oldest = xMoves.shift()!;
        cells[oldest] = "";
      }
      cells[cell] = "X";
      xMoves.push(cell);
    } else {
      if (oMoves.length >= 3) {
        const oldest = oMoves.shift()!;
        cells[oldest] = "";
      }
      cells[cell] = "O";
      oMoves.push(cell);
    }

    const win = checkTttWin(cells);
    if (win) {
      const winnerPeerId = win.symbol === "X" ? existing.xPeerId : oPeerId;
      const winnerName = win.symbol === "X" ? existing.xName : oName;
      return {
        changed: true,
        ttt: {
          ...existing,
          cells,
          xMoves,
          oMoves,
          oPeerId,
          oName,
          status: "finished",
          winnerSymbol: win.symbol,
          winnerPeerId,
          winnerName,
          winLine: win.line,
        },
        celebrateWin:
          winnerPeerId && winnerPeerId === myPeerId
            ? { effect: "confetti", caption: "Победа в крестики-нолики! 🎉" }
            : null,
      };
    }

    return {
      changed: true,
      ttt: {
        ...existing,
        cells,
        xMoves,
        oMoves,
        oPeerId,
        oName,
        turn: existing.turn === "X" ? "O" : "X",
      },
    };
  }

  if (action === "rematch") {
    const starterPeerId = asStr(payload.starterPeerId, existing.xPeerId);
    const starterName = asStr(payload.starterName, existing.xName);
    const bothKnown = Boolean(existing.xPeerId && existing.oPeerId);
    const nextXPeerId = bothKnown ? existing.oPeerId! : starterPeerId;
    const nextXName = bothKnown ? (existing.oName || "Игрок") : starterName;
    const nextOPeerId = bothKnown ? existing.xPeerId : null;
    const nextOName = bothKnown ? existing.xName : null;

    return {
      changed: true,
      ttt: {
        cells: Array(9).fill(""),
        xMoves: [],
        oMoves: [],
        turn: "X",
        xPeerId: nextXPeerId,
        xName: nextXName,
        oPeerId: nextOPeerId,
        oName: nextOName,
        status: "playing",
        winnerSymbol: null,
        winnerPeerId: null,
        winnerName: null,
        winLine: null,
        round: existing.round + 1,
      },
    };
  }

  return { ttt: existing, changed: false };
}

function applyRpsAction(
  existing: RpsGameState | null | undefined,
  payload: Record<string, unknown>,
  myPeerId: string
): { rps: RpsGameState | null; changed: boolean; celebrateWin?: { effect: string; caption: string } | null } {
  const action = asStr(payload.action);

  if (action === "start") {
    if (existing) return { rps: existing, changed: false };
    return {
      changed: true,
      rps: {
        p1PeerId: asStr(payload.p1PeerId),
        p1Name: asStr(payload.p1Name, "Игрок"),
        p2PeerId: null,
        p2Name: null,
        p1Choice: null,
        p2Choice: null,
        p1Score: 0,
        p2Score: 0,
        round: Math.max(1, asInt(payload.round, 1)),
        status: "playing",
        winnerPeerId: null,
      },
    };
  }

  if (!existing) return { rps: null, changed: false };

  if (action === "pick") {
    if (existing.status !== "playing") return { rps: existing, changed: false };
    const playerPeerId = asStr(payload.playerPeerId);
    const playerName = asStr(payload.playerName, "Игрок");
    const choice = payload.choice;
    const round = asInt(payload.round, existing.round);
    if (!playerPeerId || !isRpsChoice(choice) || round !== existing.round) {
      return { rps: existing, changed: false };
    }

    let p2PeerId = existing.p2PeerId ?? null;
    let p2Name = existing.p2Name ?? null;
    let p1Choice = existing.p1Choice ?? null;
    let p2Choice = existing.p2Choice ?? null;

    if (playerPeerId === existing.p1PeerId) {
      if (p1Choice) return { rps: existing, changed: false };
      p1Choice = choice;
    } else {
      if (!p2PeerId) {
        p2PeerId = playerPeerId;
        p2Name = playerName;
      } else if (playerPeerId !== p2PeerId) {
        return { rps: existing, changed: false };
      }
      if (p2Choice) return { rps: existing, changed: false };
      p2Choice = choice;
    }

    if (p1Choice && p2Choice) {
      const res = resolveRpsWinner(p1Choice, p2Choice);
      const p1Score = existing.p1Score + (res === 1 ? 1 : 0);
      const p2Score = existing.p2Score + (res === 2 ? 1 : 0);
      const winnerPeerId = res === 0 ? "draw" : res === 1 ? existing.p1PeerId : p2PeerId;
      return {
        changed: true,
        rps: {
          ...existing,
          p2PeerId,
          p2Name,
          p1Choice,
          p2Choice,
          p1Score,
          p2Score,
          status: "finished",
          winnerPeerId,
        },
        celebrateWin:
          winnerPeerId && winnerPeerId === myPeerId
            ? { effect: "confetti", caption: "Победа в КНБ! ✌️" }
            : null,
      };
    }

    return {
      changed: true,
      rps: {
        ...existing,
        p2PeerId,
        p2Name,
        p1Choice,
        p2Choice,
      },
    };
  }

  if (action === "rematch") {
    const nextRound = Math.max(existing.round + 1, asInt(payload.round, existing.round + 1));
    return {
      changed: true,
      rps: {
        ...existing,
        p1Choice: null,
        p2Choice: null,
        winnerPeerId: null,
        status: "playing",
        round: nextRound,
      },
    };
  }

  return { rps: existing, changed: false };
}

function applyWheelAction(
  existing: WheelGameState | null | undefined,
  payload: Record<string, unknown>
): { wheel: WheelGameState | null; changed: boolean } {
  const action = asStr(payload.action);

  if (action === "start") {
    if (existing) return { wheel: existing, changed: false };
    const wheelMode: WheelMode = payload.wheelMode === "coin" ? "coin" : "wheel";
    const rawOptions = Array.isArray(payload.options)
      ? payload.options.map((o) => String(o ?? "").trim()).filter(Boolean).slice(0, 6)
      : [];
    const options =
      wheelMode === "coin"
        ? ["Орёл", "Решка"]
        : rawOptions.length >= 2
        ? rawOptions
        : ["Да", "Нет"];
    const winnerIndex = Math.max(0, Math.min(options.length - 1, asInt(payload.winnerIndex, 0)));
    const creatorPeerId = asStr(payload.creatorPeerId);
    const creatorName = asStr(payload.creatorName, "Игрок");
    return {
      changed: true,
      wheel: {
        wheelMode,
        options,
        winnerIndex,
        spinCount: Math.max(1, asInt(payload.spinCount, 1)),
        creatorPeerId,
        creatorName,
        lastSpinnerPeerId: creatorPeerId,
        lastSpinnerName: creatorName,
      },
    };
  }

  if (!existing) return { wheel: null, changed: false };

  if (action === "spin") {
    const incomingSpin = asInt(payload.spinCount, existing.spinCount + 1);
    if (incomingSpin <= existing.spinCount) return { wheel: existing, changed: false };
    const winnerIndex = Math.max(0, Math.min(existing.options.length - 1, asInt(payload.winnerIndex, 0)));
    return {
      changed: true,
      wheel: {
        ...existing,
        winnerIndex,
        spinCount: incomingSpin,
        lastSpinnerPeerId: asStr(payload.spinnerPeerId, existing.lastSpinnerPeerId ?? ""),
        lastSpinnerName: asStr(payload.spinnerName, existing.lastSpinnerName ?? ""),
      },
    };
  }

  return { wheel: existing, changed: false };
}

function applyBattleshipAction(
  existing: BattleshipGameState | null | undefined,
  payload: Record<string, unknown>,
  gameId: string,
  myPeerId: string,
  myName: string
): {
  battleship: BattleshipGameState | null;
  changed: boolean;
  autoReply?: PetGameActionPayload | null;
  celebrateWin?: { effect: string; caption: string } | null;
} {
  const action = asStr(payload.action);

  if (action === "start") {
    if (existing) return { battleship: existing, changed: false };
    return {
      changed: true,
      battleship: {
        p1PeerId: asStr(payload.p1PeerId),
        p1Name: asStr(payload.p1Name, "Игрок"),
        p2PeerId: null,
        p2Name: null,
        p1Ready: false,
        p2Ready: false,
        phase: "setup",
        turnPeerId: null,
        winnerPeerId: null,
        winnerName: null,
        round: 1,
        myShips: generateBattleshipFleet(),
        incomingHits: [],
        incomingMisses: [],
        enemyHits: [],
        enemyMisses: [],
        enemySunkCells: [],
        enemyRevealedShips: undefined,
        pendingFireCell: null,
      },
    };
  }

  if (!existing) return { battleship: null, changed: false };

  if (action === "local_shuffle") {
    if (existing.phase !== "setup") return { battleship: existing, changed: false };
    const iAmReady =
      (myPeerId === existing.p1PeerId && existing.p1Ready) ||
      (myPeerId === existing.p2PeerId && existing.p2Ready);
    if (iAmReady) return { battleship: existing, changed: false };
    return {
      changed: true,
      battleship: {
        ...existing,
        myShips: generateBattleshipFleet(),
      },
    };
  }

  if (action === "ready") {
    if (existing.phase !== "setup") return { battleship: existing, changed: false };
    const playerPeerId = asStr(payload.playerPeerId);
    const playerName = asStr(payload.playerName, "Игрок");
    if (!playerPeerId) return { battleship: existing, changed: false };

    let p1Ready = existing.p1Ready;
    let p2Ready = existing.p2Ready;
    let p2PeerId = existing.p2PeerId ?? null;
    let p2Name = existing.p2Name ?? null;

    if (playerPeerId === existing.p1PeerId) {
      if (p1Ready) return { battleship: existing, changed: false };
      p1Ready = true;
    } else {
      if (!p2PeerId) {
        p2PeerId = playerPeerId;
        p2Name = playerName;
      } else if (playerPeerId !== p2PeerId) {
        return { battleship: existing, changed: false };
      }
      if (p2Ready) return { battleship: existing, changed: false };
      p2Ready = true;
    }

    const bothReady = p1Ready && p2Ready;
    return {
      changed: true,
      battleship: {
        ...existing,
        p1Ready,
        p2Ready,
        p2PeerId,
        p2Name,
        phase: bothReady ? "playing" : "setup",
        turnPeerId: bothReady ? existing.p1PeerId : null,
      },
    };
  }

  if (action === "fire") {
    if (existing.phase !== "playing") return { battleship: existing, changed: false };
    const cell = asInt(payload.cell, -1);
    const playerPeerId = asStr(payload.playerPeerId);
    const playerName = asStr(payload.playerName, "Игрок");
    if (cell < 0 || cell >= BS_GRID * BS_GRID || !playerPeerId) {
      return { battleship: existing, changed: false };
    }
    if (existing.turnPeerId && existing.turnPeerId !== playerPeerId) {
      return { battleship: existing, changed: false };
    }

    // Attacker side (local echo): mark pendingFireCell so user can't double-click
    if (playerPeerId === myPeerId) {
      if (existing.enemyHits.includes(cell) || existing.enemyMisses.includes(cell)) {
        return { battleship: existing, changed: false };
      }
      return {
        changed: true,
        battleship: {
          ...existing,
          pendingFireCell: cell,
        },
      };
    }

    // Defender side: only evaluate if I am one of the players
    const iAmPlayer = myPeerId === existing.p1PeerId || myPeerId === existing.p2PeerId;
    if (!iAmPlayer) return { battleship: existing, changed: false };

    const ship = existing.myShips.find((s) => s.includes(cell));
    const hit = Boolean(ship);
    const incomingHits = hit ? dedupeNums([...existing.incomingHits, cell]) : existing.incomingHits;
    const incomingMisses = hit ? existing.incomingMisses : dedupeNums([...existing.incomingMisses, cell]);

    const sunkCells =
      hit && ship && ship.every((c) => incomingHits.includes(c)) ? [...ship] : [];
    const allShipCells = existing.myShips.flat();
    const gameOver = allShipCells.length > 0 && allShipCells.every((c) => incomingHits.includes(c));
    const winnerName =
      playerName || (playerPeerId === existing.p1PeerId ? existing.p1Name : existing.p2Name) || "Игрок";

    const autoReply: PetGameActionPayload = {
      kind: "game",
      gameId,
      gameType: "battleship",
      action: "result",
      cell,
      shooterPeerId: playerPeerId,
      hit,
      sunkCells,
      gameOver,
      ...(gameOver ? { revealShips: allShipCells } : {}),
    };

    return {
      changed: true,
      battleship: {
        ...existing,
        incomingHits,
        incomingMisses,
        phase: gameOver ? "finished" : "playing",
        turnPeerId: gameOver ? null : hit ? playerPeerId : myPeerId,
        winnerPeerId: gameOver ? playerPeerId : null,
        winnerName: gameOver ? winnerName : null,
      },
      autoReply,
    };
  }

  if (action === "result") {
    const cell = asInt(payload.cell, -1);
    const shooterPeerId = asStr(payload.shooterPeerId);
    const hit = Boolean(payload.hit);
    const sunkCells = Array.isArray(payload.sunkCells)
      ? payload.sunkCells.map((c) => asInt(c, -1)).filter((c) => c >= 0 && c < 36)
      : [];
    const gameOver = Boolean(payload.gameOver);
    const revealShips = Array.isArray(payload.revealShips)
      ? payload.revealShips.map((c) => asInt(c, -1)).filter((c) => c >= 0 && c < 36)
      : undefined;

    if (cell < 0 || cell >= 36 || !shooterPeerId) return { battleship: existing, changed: false };

    const otherPeerId =
      shooterPeerId === existing.p1PeerId ? existing.p2PeerId ?? null : existing.p1PeerId;
    const shooterName =
      shooterPeerId === existing.p1PeerId
        ? existing.p1Name
        : shooterPeerId === existing.p2PeerId
        ? existing.p2Name || "Игрок"
        : shooterPeerId === myPeerId
        ? myName
        : "Игрок";

    if (shooterPeerId === myPeerId) {
      const enemyHits = hit ? dedupeNums([...existing.enemyHits, cell]) : existing.enemyHits;
      const enemyMisses = hit ? existing.enemyMisses : dedupeNums([...existing.enemyMisses, cell]);
      const enemySunkCells =
        sunkCells.length > 0 ? dedupeNums([...existing.enemySunkCells, ...sunkCells]) : existing.enemySunkCells;

      return {
        changed: true,
        battleship: {
          ...existing,
          enemyHits,
          enemyMisses,
          enemySunkCells,
          enemyRevealedShips: gameOver && revealShips ? revealShips : existing.enemyRevealedShips,
          pendingFireCell: null,
          phase: gameOver ? "finished" : "playing",
          turnPeerId: gameOver ? null : hit ? shooterPeerId : otherPeerId,
          winnerPeerId: gameOver ? shooterPeerId : null,
          winnerName: gameOver ? shooterName : null,
        },
        celebrateWin: gameOver
          ? { effect: "confetti", caption: "Победа в морском бое! ⚓" }
          : null,
      };
    }

    // Defender/observer sync (idempotent if already updated during "fire")
    const nextPhase: BattleshipPhase = gameOver ? "finished" : existing.phase;
    const nextTurn = gameOver ? null : hit ? shooterPeerId : otherPeerId;
    if (
      existing.phase === nextPhase &&
      existing.turnPeerId === nextTurn &&
      (!gameOver || existing.winnerPeerId === shooterPeerId)
    ) {
      return { battleship: existing, changed: false };
    }
    return {
      changed: true,
      battleship: {
        ...existing,
        phase: nextPhase,
        turnPeerId: nextTurn,
        winnerPeerId: gameOver ? shooterPeerId : existing.winnerPeerId,
        winnerName: gameOver ? shooterName : existing.winnerName,
      },
    };
  }

  if (action === "rematch") {
    const starterPeerId = asStr(payload.starterPeerId, existing.p1PeerId);
    const starterName = asStr(payload.starterName, existing.p1Name);
    const otherPeerId =
      starterPeerId === existing.p1PeerId ? existing.p2PeerId ?? null : existing.p1PeerId;
    const otherName =
      starterPeerId === existing.p1PeerId ? existing.p2Name ?? null : existing.p1Name;

    return {
      changed: true,
      battleship: {
        p1PeerId: starterPeerId,
        p1Name: starterName,
        p2PeerId: otherPeerId,
        p2Name: otherName,
        p1Ready: false,
        p2Ready: false,
        phase: "setup",
        turnPeerId: null,
        winnerPeerId: null,
        winnerName: null,
        round: existing.round + 1,
        myShips: generateBattleshipFleet(),
        incomingHits: [],
        incomingMisses: [],
        enemyHits: [],
        enemyMisses: [],
        enemySunkCells: [],
        enemyRevealedShips: undefined,
        pendingFireCell: null,
      },
    };
  }

  return { battleship: existing, changed: false };
}

export function applyGameAction(
  existing: PetChatGameState | null,
  payload: Record<string, unknown>,
  myPeerId: string,
  myName: string
): GameTransitionResult {
  const gameId = asStr(payload.gameId);
  const gameType = payload.gameType as PetChatGameType;
  if (!gameId || (gameType !== "ttt" && gameType !== "rps" && gameType !== "wheel" && gameType !== "battleship")) {
    return { state: existing, changed: false };
  }

  if (gameType === "ttt") {
    const res = applyTttAction(existing?.ttt, payload, myPeerId);
    if (!res.ttt) return { state: existing, changed: false };
    return {
      state: { gameId, gameType: "ttt", ttt: res.ttt },
      changed: res.changed,
      celebrateWin: res.celebrateWin,
    };
  }

  if (gameType === "rps") {
    const res = applyRpsAction(existing?.rps, payload, myPeerId);
    if (!res.rps) return { state: existing, changed: false };
    return {
      state: { gameId, gameType: "rps", rps: res.rps },
      changed: res.changed,
      celebrateWin: res.celebrateWin,
    };
  }

  if (gameType === "wheel") {
    const res = applyWheelAction(existing?.wheel, payload);
    if (!res.wheel) return { state: existing, changed: false };
    return {
      state: { gameId, gameType: "wheel", wheel: res.wheel },
      changed: res.changed,
    };
  }

  const res = applyBattleshipAction(existing?.battleship, payload, gameId, myPeerId, myName);
  if (!res.battleship) return { state: existing, changed: false };
  return {
    state: { gameId, gameType: "battleship", battleship: res.battleship },
    changed: res.changed,
    autoReply: res.autoReply,
    celebrateWin: res.celebrateWin,
  };
}

export function applyGamePayloadToMessages(
  list: PetLinkMessage[],
  payload: Record<string, unknown>,
  opts: {
    direction: "in" | "out";
    senderName: string;
    senderPlatform: string;
    myPeerId: string;
    myName: string;
    at: number;
    toPeerId?: string | null;
    toName?: string | null;
    transport?: "lan" | "relay" | null;
  }
): {
  next: PetLinkMessage[];
  changed: boolean;
  isNew: boolean;
  autoReply?: PetGameActionPayload | null;
  celebrateWin?: { effect: string; caption: string } | null;
} {
  const gameId = asStr(payload.gameId);
  if (!gameId) return { next: list, changed: false, isNew: false };

  const idx = list.findIndex((m) => m.id === gameId && m.kind === "game");
  const existing = idx >= 0 ? list[idx].gameState ?? null : null;
  const res = applyGameAction(existing, payload, opts.myPeerId, opts.myName);
  if (!res.changed || !res.state) {
    return { next: list, changed: false, isNew: false, autoReply: res.autoReply, celebrateWin: res.celebrateWin };
  }

  if (idx >= 0) {
    const next = list.slice();
    next[idx] = {
      ...next[idx],
      text: gameSummaryText(res.state),
      gameState: res.state,
    };
    return {
      next,
      changed: true,
      isNew: false,
      autoReply: res.autoReply,
      celebrateWin: res.celebrateWin,
    };
  }

  const msg: PetLinkMessage = {
    id: gameId,
    direction: opts.direction,
    kind: "game",
    senderName: opts.senderName,
    senderPlatform: opts.senderPlatform,
    text: gameSummaryText(res.state),
    at: opts.at,
    toPeerId: opts.toPeerId ?? null,
    toName: opts.toName ?? null,
    transport: opts.transport ?? null,
    gameState: res.state,
  };

  return {
    next: [...list, msg].slice(-40),
    changed: true,
    isNew: true,
    autoReply: res.autoReply,
    celebrateWin: res.celebrateWin,
  };
}

export interface GameDispatchContext {
  getMessages: (rid: string) => PetLinkMessage[];
  setMessages: (rid: string, next: PetLinkMessage[], markUnread: boolean) => void;
  getMyPeerId: () => string;
  getMyName: () => string;
  celebrate: (effect: string, caption: string) => void;
  notifyInvite?: (text: string) => void;
  sendPacket: (payload: Record<string, unknown>, toPeerId: string | null, roomOverride?: unknown) => Promise<void>;
}

export async function dispatchGameAction(
  ctx: GameDispatchContext,
  rid: string,
  payload: Record<string, unknown>,
  opts: {
    direction: "in" | "out";
    senderName: string;
    senderPlatform: string;
    at: number;
    toPeerId: string | null;
    toName: string | null;
    transport?: "lan" | "relay" | null;
    markUnread?: boolean;
    replyToPeerId?: string | null;
    roomOverride?: unknown;
  }
) {
  const res = applyGamePayloadToMessages(ctx.getMessages(rid), payload, {
    direction: opts.direction,
    senderName: opts.senderName,
    senderPlatform: opts.senderPlatform,
    myPeerId: ctx.getMyPeerId(),
    myName: ctx.getMyName(),
    at: opts.at,
    toPeerId: opts.toPeerId,
    toName: opts.toName,
    transport: opts.transport ?? null,
  });
  if (res.changed) {
    ctx.setMessages(rid, res.next, Boolean(res.isNew && opts.markUnread));
    if (res.isNew && opts.direction === "in") {
      const title = t(res.next[res.next.length - 1]?.text ?? "");
      if (title) ctx.notifyInvite?.(t(`🎮 Зовёт в игру: ${title}`, `🎮 Invites you to play: ${title}`));
    }
  }
  if (res.celebrateWin) {
    ctx.celebrate(res.celebrateWin.effect, res.celebrateWin.caption);
  }
  if (opts.direction === "out" && payload.action !== "local_shuffle") {
    await ctx.sendPacket(payload, opts.toPeerId, opts.roomOverride);
  }
  if (res.autoReply) {
    await dispatchGameAction(ctx, rid, res.autoReply, {
      direction: "out",
      senderName: ctx.getMyName(),
      senderPlatform: "windows",
      at: Date.now() / 1000,
      toPeerId: opts.replyToPeerId ?? null,
      toName: null,
      roomOverride: opts.roomOverride,
    });
  }
}

