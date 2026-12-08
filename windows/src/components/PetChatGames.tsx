import React, { useEffect, useMemo, useRef, useState } from "react";
import {
  type BattleshipGameState,
  type PetChatGameState,
  type RpsChoice,
  type RpsGameState,
  type TttGameState,
  type WheelGameState,
} from "../lib/petChatGames";
import { useUiLanguage } from "../lib/i18n";
import { playGameSound } from "../lib/gameSounds";

export interface PetGameLauncherProps {
  myPeerId: string;
  myName: string;
  connected: boolean;
  onStartGame: (payload: Record<string, unknown>) => void;
  onClose: () => void;
}

export const PetGameLauncher: React.FC<PetGameLauncherProps> = ({
  myPeerId,
  myName,
  connected,
  onStartGame,
  onClose,
}) => {
  const { t } = useUiLanguage();
  const [wheelSetup, setWheelSetup] = useState(false);
  const [wheelMode, setWheelMode] = useState<"coin" | "wheel">("coin");
  const [options, setOptions] = useState<string[]>([
    t("Пицца"),
    t("Суши"),
    t("Бургер"),
  ]);

  const startTtt = () => {
    const gameId = crypto.randomUUID().toLowerCase();
    onStartGame({
      kind: "game",
      gameId,
      gameType: "ttt",
      action: "start",
      creatorPeerId: myPeerId,
      creatorName: myName,
    });
    onClose();
  };

  const startRps = () => {
    const gameId = crypto.randomUUID().toLowerCase();
    onStartGame({
      kind: "game",
      gameId,
      gameType: "rps",
      action: "start",
      p1PeerId: myPeerId,
      p1Name: myName,
      round: 1,
    });
    onClose();
  };

  const startBattleship = () => {
    const gameId = crypto.randomUUID().toLowerCase();
    onStartGame({
      kind: "game",
      gameId,
      gameType: "battleship",
      action: "start",
      p1PeerId: myPeerId,
      p1Name: myName,
    });
    onClose();
  };

  const startWheel = () => {
    const gameId = crypto.randomUUID().toLowerCase();
    const cleaned =
      wheelMode === "coin"
        ? ["Орёл", "Решка"]
        : options.map((o) => o.trim()).filter(Boolean).slice(0, 6);
    if (cleaned.length < 2) return;
    const winnerIndex = Math.floor(Math.random() * cleaned.length);
    onStartGame({
      kind: "game",
      gameId,
      gameType: "wheel",
      action: "start",
      wheelMode,
      options: cleaned,
      winnerIndex,
      spinCount: 1,
      creatorPeerId: myPeerId,
      creatorName: myName,
    });
    onClose();
  };

  const validWheelOptions = options.map((o) => o.trim()).filter(Boolean);

  return (
    <div className="pg-launcher" role="dialog" aria-label={t("Мини-игры")}>
      <div className="pg-launcher-head">
        <span className="pg-launcher-title">
          {wheelSetup ? t("Колесо / монетка") : t("Мини-игры в чате")}
        </span>
        <button
          type="button"
          className="pg-launcher-close"
          onClick={wheelSetup ? () => setWheelSetup(false) : onClose}
          title={wheelSetup ? t("Назад") : t("Закрыть")}
        >
          {wheelSetup ? "←" : "×"}
        </button>
      </div>

      {!wheelSetup ? (
        <div className="pg-launcher-grid">
          <button
            type="button"
            className="pg-launcher-item"
            disabled={!connected}
            onClick={startTtt}
          >
            <span className="pg-launcher-icon">⭕</span>
            <span className="pg-launcher-copy">
              <span className="pg-launcher-name">{t("Крестики-нолики")}</span>
              <span className="pg-launcher-sub">{t("3 фишки · без ничьих")}</span>
            </span>
          </button>

          <button
            type="button"
            className="pg-launcher-item"
            disabled={!connected}
            onClick={startRps}
          >
            <span className="pg-launcher-icon">✌️</span>
            <span className="pg-launcher-copy">
              <span className="pg-launcher-name">{t("Камень-ножницы-бумага")}</span>
              <span className="pg-launcher-sub">{t("Тайный выбор · счёт")}</span>
            </span>
          </button>

          <button
            type="button"
            className="pg-launcher-item"
            disabled={!connected}
            onClick={() => setWheelSetup(true)}
          >
            <span className="pg-launcher-icon">🎡</span>
            <span className="pg-launcher-copy">
              <span className="pg-launcher-name">{t("Колесо / монетка")}</span>
              <span className="pg-launcher-sub">{t("Орёл-решка или 2–6 вариантов")}</span>
            </span>
          </button>

          <button
            type="button"
            className="pg-launcher-item"
            disabled={!connected}
            onClick={startBattleship}
          >
            <span className="pg-launcher-icon">⚓</span>
            <span className="pg-launcher-copy">
              <span className="pg-launcher-name">{t("Мини-морской бой")}</span>
              <span className="pg-launcher-sub">{t("Поле 6×6 · 4 корабля")}</span>
            </span>
          </button>
        </div>
      ) : (
        <div className="pg-wheel-setup">
          <div className="pg-seg">
            <button
              type="button"
              className={`pg-seg-btn${wheelMode === "coin" ? " is-active" : ""}`}
              onClick={() => setWheelMode("coin")}
            >
              🪙 {t("Монетка")}
            </button>
            <button
              type="button"
              className={`pg-seg-btn${wheelMode === "wheel" ? " is-active" : ""}`}
              onClick={() => setWheelMode("wheel")}
            >
              🎡 {t("Колесо")}
            </button>
          </div>

          {wheelMode === "coin" ? (
            <div className="pg-wheel-hint">
              {t("Подбросит монетку (Орёл / Решка) для обоих участников")}
            </div>
          ) : (
            <div className="pg-wheel-opts">
              {options.map((opt, idx) => (
                <div key={idx} className="pg-wheel-opt-row">
                  <input
                    className="pg-wheel-input"
                    value={opt}
                    maxLength={28}
                    placeholder={`${t("Вариант")} ${idx + 1}`}
                    onChange={(e) => {
                      const next = options.slice();
                      next[idx] = e.target.value;
                      setOptions(next);
                    }}
                  />
                  {options.length > 2 && (
                    <button
                      type="button"
                      className="pg-wheel-del"
                      onClick={() => setOptions(options.filter((_, i) => i !== idx))}
                      title={t("Удалить")}
                    >
                      ×
                    </button>
                  )}
                </div>
              ))}
              {options.length < 6 && (
                <button
                  type="button"
                  className="pg-btn-ghost pg-btn-sm"
                  onClick={() => setOptions([...options, ""])}
                >
                  + {t("Добавить вариант")}
                </button>
              )}
            </div>
          )}

          <button
            type="button"
            className="pg-btn-primary"
            disabled={!connected || (wheelMode === "wheel" && validWheelOptions.length < 2)}
            onClick={startWheel}
          >
            {wheelMode === "coin" ? t("Подбросить монетку") : t("Крутить колесо")}
          </button>
        </div>
      )}
    </div>
  );
};

export interface PetChatGameCardProps {
  gameState: PetChatGameState;
  myPeerId: string;
  myName: string;
  connected: boolean;
  toPeerId?: string | null;
  onAction: (payload: Record<string, unknown>, toPeerId?: string | null) => void;
}

export const PetChatGameCard: React.FC<PetChatGameCardProps> = ({
  gameState,
  myPeerId,
  myName,
  connected,
  toPeerId,
  onAction,
}) => {
  const send = (payload: Record<string, unknown>) =>
    onAction({ ...payload, kind: "game", gameId: gameState.gameId, gameType: gameState.gameType }, toPeerId);

  if (gameState.gameType === "ttt" && gameState.ttt) {
    return (
      <TttGameCard
        state={gameState.ttt}
        myPeerId={myPeerId}
        myName={myName}
        connected={connected}
        onSend={send}
      />
    );
  }
  if (gameState.gameType === "rps" && gameState.rps) {
    return (
      <RpsGameCard
        state={gameState.rps}
        myPeerId={myPeerId}
        myName={myName}
        connected={connected}
        onSend={send}
      />
    );
  }
  if (gameState.gameType === "wheel" && gameState.wheel) {
    return (
      <WheelGameCard
        state={gameState.wheel}
        myPeerId={myPeerId}
        myName={myName}
        connected={connected}
        onSend={send}
      />
    );
  }
  if (gameState.gameType === "battleship" && gameState.battleship) {
    return (
      <BattleshipGameCard
        state={gameState.battleship}
        myPeerId={myPeerId}
        myName={myName}
        connected={connected}
        onSend={send}
      />
    );
  }
  return null;
};

/* ---------- 1. Tic-Tac-Toe (3-piece Infinity) ---------- */

const TttGameCard: React.FC<{
  state: TttGameState;
  myPeerId: string;
  myName: string;
  connected: boolean;
  onSend: (payload: Record<string, unknown>) => void;
}> = ({ state, myPeerId, myName, connected, onSend }) => {
  const { t } = useUiLanguage();
  const iAmX = state.xPeerId === myPeerId;
  const iAmO = state.oPeerId === myPeerId;
  const canPlayO = !state.oPeerId && !iAmX;
  const isMyTurn =
    state.status === "playing" &&
    ((state.turn === "X" && iAmX) || (state.turn === "O" && (iAmO || canPlayO)));

  const fadingCell =
    state.status === "playing"
      ? state.turn === "X" && state.xMoves.length === 3
        ? state.xMoves[0]
        : state.turn === "O" && state.oMoves.length === 3
        ? state.oMoves[0]
        : -1
      : -1;

  const winSet = useMemo(() => new Set(state.winLine ?? []), [state.winLine]);
  const prevTttRef = useRef({ status: state.status, board: state.cells.join("") });

  useEffect(() => {
    const prev = prevTttRef.current;
    const board = state.cells.join("");
    if (state.status === "finished" && prev.status !== "finished") {
      playGameSound(state.winnerPeerId === myPeerId ? "win" : "lose");
    } else if (state.status === "playing" && board !== prev.board && isMyTurn) {
      playGameSound("move");
    }
    prevTttRef.current = { status: state.status, board };
  }, [state.status, state.cells, state.winnerPeerId, myPeerId, isMyTurn]);

  const statusText =
    state.status === "finished"
      ? state.winnerPeerId === myPeerId
        ? t("Победа! 🎉")
        : `${t("Победа:")} ${state.winnerName || state.winnerSymbol}!`
      : isMyTurn
      ? `${t("Твой ход")} (${state.turn})`
      : state.turn === "X"
      ? `${t("Ход")} ${state.xName} (X)…`
      : `${t("Ход")} ${state.oName || t("соперника")} (O)…`;

  return (
    <div className="pg-card">
      <div className="pg-header">
        <span className="pg-title">⭕ {t("Крестики-нолики")}</span>
        <span className="pg-badge">
          ∞ {t("Раунд")} {state.round}
        </span>
      </div>

      <div className="pg-players">
        <span className={`pg-player${state.status === "playing" && state.turn === "X" ? " is-turn" : ""}`}>
          <span className="pg-mark-x">X</span> {state.xName}
        </span>
        <span className="pg-vs">vs</span>
        <span className={`pg-player${state.status === "playing" && state.turn === "O" ? " is-turn" : ""}`}>
          <span className="pg-mark-o">O</span> {state.oName || t("Соперник")}
        </span>
      </div>

      <div className="pg-ttt-grid">
        {state.cells.map((val, idx) => {
          const isWin = winSet.has(idx);
          const isFading = idx === fadingCell;
          const clickable = connected && isMyTurn && val === "";
          return (
            <button
              key={idx}
              type="button"
              className={`pg-ttt-cell${val === "X" ? " is-x" : val === "O" ? " is-o" : ""}${
                isWin ? " is-win" : ""
              }${isFading ? " is-fading" : ""}`}
              disabled={!clickable}
              onClick={() => {
                playGameSound("move");
                onSend({
                  action: "move",
                  cell: idx,
                  playerPeerId: myPeerId,
                  playerName: myName,
                });
              }}
            >
              {val}
            </button>
          );
        })}
      </div>

      <div className="pg-footer">
        <span className={`pg-status${state.status === "finished" ? " is-done" : ""}`}>
          {statusText}
        </span>
        {state.status === "finished" && (
          <button
            type="button"
            className="pg-btn-ghost pg-btn-sm"
            disabled={!connected}
            onClick={() =>
              onSend({
                action: "rematch",
                starterPeerId: myPeerId,
                starterName: myName,
              })
            }
          >
            {t("Реванш")}
          </button>
        )}
      </div>
    </div>
  );
};

/* ---------- 2. Rock-Paper-Scissors ---------- */

const RPS_META: Record<RpsChoice, { emoji: string; label: string }> = {
  rock: { emoji: "🪨", label: "Камень" },
  scissors: { emoji: "✂️", label: "Ножницы" },
  paper: { emoji: "📄", label: "Бумага" },
};

const RpsGameCard: React.FC<{
  state: RpsGameState;
  myPeerId: string;
  myName: string;
  connected: boolean;
  onSend: (payload: Record<string, unknown>) => void;
}> = ({ state, myPeerId, myName, connected, onSend }) => {
  const { t } = useUiLanguage();
  const iAmP1 = state.p1PeerId === myPeerId;
  const iAmP2 = state.p2PeerId === myPeerId;
  const canBeP2 = !state.p2PeerId && !iAmP1;
  const myChoice = iAmP1 ? state.p1Choice : iAmP2 ? state.p2Choice : null;
  const canPick = connected && state.status === "playing" && !myChoice && (iAmP1 || iAmP2 || canBeP2);
  const prevRpsStatusRef = useRef(state.status);

  useEffect(() => {
    if (state.status === "finished" && prevRpsStatusRef.current !== "finished") {
      if (state.winnerPeerId === "draw") playGameSound("draw");
      else if (state.winnerPeerId === myPeerId) playGameSound("win");
      else playGameSound("lose");
    }
    prevRpsStatusRef.current = state.status;
  }, [state.status, state.winnerPeerId, myPeerId]);

  const renderSlotChoice = (isMe: boolean, choice?: RpsChoice | null) => {
    if (state.status === "finished" && choice) {
      return (
        <span className="pg-rps-reveal">
          <span className="pg-rps-big">{RPS_META[choice].emoji}</span>
          <span className="pg-rps-label">{t(RPS_META[choice].label)}</span>
        </span>
      );
    }
    if (isMe && choice) {
      return (
        <span className="pg-rps-reveal">
          <span className="pg-rps-big">{RPS_META[choice].emoji}</span>
          <span className="pg-rps-label">{t("Выбрано ✓")}</span>
        </span>
      );
    }
    if (!isMe && choice) {
      return <span className="pg-rps-hidden">🔒 {t("Готово ✓")}</span>;
    }
    return <span className="pg-rps-wait">{isMe ? t("Твой выбор") : t("Думает…")}</span>;
  };

  const resultLabel =
    state.status !== "finished"
      ? myChoice
        ? t("Ждём выбор соперника…")
        : t("Сделай тайный выбор")
      : state.winnerPeerId === "draw"
      ? t("Ничья! 🤝")
      : state.winnerPeerId === myPeerId
      ? t("Победа! 🎉")
      : `${t("Победа:")} ${
          state.winnerPeerId === state.p1PeerId ? state.p1Name : state.p2Name || t("Соперник")
        }!`;

  return (
    <div className="pg-card">
      <div className="pg-header">
        <span className="pg-title">✌️ {t("Камень-ножницы-бумага")}</span>
        <span className="pg-badge">
          {state.p1Score} : {state.p2Score} · {t("Раунд")} {state.round}
        </span>
      </div>

      <div className="pg-rps-arena">
        <div
          className={`pg-rps-slot${
            state.status === "finished" && state.winnerPeerId === state.p1PeerId ? " is-winner" : ""
          }`}
        >
          <div className="pg-rps-name">{state.p1Name}</div>
          {renderSlotChoice(iAmP1, state.p1Choice)}
        </div>
        <div className="pg-rps-vs">VS</div>
        <div
          className={`pg-rps-slot${
            state.status === "finished" && state.winnerPeerId && state.winnerPeerId === state.p2PeerId
              ? " is-winner"
              : ""
          }`}
        >
          <div className="pg-rps-name">{state.p2Name || t("Соперник")}</div>
          {renderSlotChoice(iAmP2, state.p2Choice)}
        </div>
      </div>

      {state.status === "playing" && (
        <div className="pg-rps-picks">
          {(["rock", "scissors", "paper"] as RpsChoice[]).map((choice) => (
            <button
              key={choice}
              type="button"
              className={`pg-rps-btn${myChoice === choice ? " is-picked" : ""}`}
              disabled={!canPick}
              onClick={() => {
                playGameSound("move");
                onSend({
                  action: "pick",
                  playerPeerId: myPeerId,
                  playerName: myName,
                  choice,
                  round: state.round,
                });
              }}
            >
              <span className="pg-rps-btn-emoji">{RPS_META[choice].emoji}</span>
              <span>{t(RPS_META[choice].label)}</span>
            </button>
          ))}
        </div>
      )}

      <div className="pg-footer">
        <span className={`pg-status${state.status === "finished" ? " is-done" : ""}`}>
          {resultLabel}
        </span>
        {state.status === "finished" && (
          <button
            type="button"
            className="pg-btn-ghost pg-btn-sm"
            disabled={!connected}
            onClick={() =>
              onSend({
                action: "rematch",
                round: state.round + 1,
              })
            }
          >
            {t("Ещё раунд")}
          </button>
        )}
      </div>
    </div>
  );
};

/* ---------- 3. Wheel of Choice / Coin Flip ---------- */

const WHEEL_COLORS = ["#60a5fa", "#a78bfa", "#34d399", "#fbbf24", "#f472b6", "#38bdf8"];

function polarToCartesian(cx: number, cy: number, r: number, angleDeg: number) {
  const rad = ((angleDeg - 90) * Math.PI) / 180;
  return { x: cx + r * Math.cos(rad), y: cy + r * Math.sin(rad) };
}

function slicePath(cx: number, cy: number, r: number, startAngle: number, endAngle: number): string {
  const start = polarToCartesian(cx, cy, r, endAngle);
  const end = polarToCartesian(cx, cy, r, startAngle);
  const largeArc = endAngle - startAngle <= 180 ? "0" : "1";
  return `M ${cx} ${cy} L ${start.x} ${start.y} A ${r} ${r} 0 ${largeArc} 0 ${end.x} ${end.y} Z`;
}

const WheelGameCard: React.FC<{
  state: WheelGameState;
  myPeerId: string;
  myName: string;
  connected: boolean;
  onSend: (payload: Record<string, unknown>) => void;
}> = ({ state, myPeerId, myName, connected, onSend }) => {
  const { t } = useUiLanguage();
  const [spinning, setSpinning] = useState(false);
  const [wheelDeg, setWheelDeg] = useState(() => {
    const n = Math.max(2, state.options.length);
    const slice = 360 / n;
    return 360 - (state.winnerIndex * slice + slice / 2);
  });
  const prevSpinRef = useRef<number>(state.spinCount);

  useEffect(() => {
    if (state.spinCount === prevSpinRef.current) return;
    prevSpinRef.current = state.spinCount;
    playGameSound("move");
    const n = Math.max(2, state.options.length);
    const slice = 360 / n;
    const targetMod = (360 - (state.winnerIndex * slice + slice / 2) + 360) % 360;
    setWheelDeg((prev) => {
      const base = prev - (prev % 360);
      return base + 1080 + targetMod;
    });
    setSpinning(true);
    const timer = window.setTimeout(() => {
      setSpinning(false);
      playGameSound("win");
    }, 1200);
    return () => window.clearTimeout(timer);
  }, [state.spinCount, state.winnerIndex, state.options.length]);

  const winnerText = state.options[state.winnerIndex] ?? state.options[0] ?? "";
  const isCoin = state.wheelMode === "coin";

  const triggerRespin = () => {
    const nextWinner = Math.floor(Math.random() * state.options.length);
    onSend({
      action: "spin",
      winnerIndex: nextWinner,
      spinCount: state.spinCount + 1,
      spinnerPeerId: myPeerId,
      spinnerName: myName,
    });
  };

  return (
    <div className="pg-card">
      <div className="pg-header">
        <span className="pg-title">
          {isCoin ? `🪙 ${t("Монетка")}` : `🎡 ${t("Колесо выбора")}`}
        </span>
        <span className="pg-badge">#{state.spinCount}</span>
      </div>

      <div className="pg-wheel-stage">
        {isCoin ? (
          <div className={`pg-coin${spinning ? " is-spinning" : ""}`}>
            <span className="pg-coin-face">
              {spinning ? "🪙" : state.winnerIndex === 0 ? "🦅" : "👑"}
            </span>
            <span className="pg-coin-label">
              {spinning ? "…" : t(winnerText)}
            </span>
          </div>
        ) : (
          <div className="pg-wheel-wrap">
            <div className="pg-wheel-pointer">▼</div>
            <svg className="pg-wheel-svg" viewBox="0 0 120 120" width="116" height="116">
              <g
                className="pg-wheel-rotor"
                style={{ transform: `rotate(${wheelDeg}deg)` }}
              >
                {state.options.map((opt, idx) => {
                  const n = state.options.length;
                  const slice = 360 / n;
                  const start = idx * slice;
                  const end = start + slice;
                  const mid = start + slice / 2;
                  const labelPos = polarToCartesian(60, 60, 36, mid);
                  return (
                    <g key={idx}>
                      <path
                        d={slicePath(60, 60, 56, start, end)}
                        fill={WHEEL_COLORS[idx % WHEEL_COLORS.length]}
                        fillOpacity="0.82"
                        stroke="rgba(12,14,22,0.75)"
                        strokeWidth="1.2"
                      />
                      <text
                        x={labelPos.x}
                        y={labelPos.y}
                        textAnchor="middle"
                        dominantBaseline="central"
                        fill="#0c0e16"
                        fontSize="8.5"
                        fontWeight="700"
                        transform={`rotate(${mid} ${labelPos.x} ${labelPos.y})`}
                      >
                        {opt.length > 7 ? `${opt.slice(0, 6)}…` : opt}
                      </text>
                    </g>
                  );
                })}
                <circle cx="60" cy="60" r="9" fill="#141724" stroke="rgba(255,255,255,0.4)" strokeWidth="1.5" />
              </g>
            </svg>
          </div>
        )}

        <div className="pg-wheel-result">
          <div className="pg-wheel-result-kicker">
            {spinning ? t("Крутится…") : t("Выпало:")}
          </div>
          <div className="pg-wheel-result-val">
            {spinning ? "···" : t(winnerText)}
          </div>
        </div>
      </div>

      <div className="pg-footer">
        <span className="pg-status">
          {state.lastSpinnerName ? `${state.lastSpinnerName}` : state.creatorName}
        </span>
        <button
          type="button"
          className="pg-btn-ghost pg-btn-sm"
          disabled={!connected || spinning}
          onClick={triggerRespin}
        >
          {isCoin ? t("Подбросить ещё") : t("Крутить ещё")}
        </button>
      </div>
    </div>
  );
};

/* ---------- 4. Mini-Battleship 6x6 ---------- */

const BS_CELLS = Array.from({ length: 36 }, (_, i) => i);

const BattleshipGameCard: React.FC<{
  state: BattleshipGameState;
  myPeerId: string;
  myName: string;
  connected: boolean;
  onSend: (payload: Record<string, unknown>) => void;
}> = ({ state, myPeerId, myName, connected, onSend }) => {
  const { t } = useUiLanguage();
  const iAmP1 = state.p1PeerId === myPeerId;
  const iAmP2 = state.p2PeerId === myPeerId;
  const iAmReady = (iAmP1 && state.p1Ready) || (iAmP2 && state.p2Ready);
  const canJoinReady = !iAmReady && (iAmP1 || iAmP2 || !state.p2PeerId);
  const isMyTurn = state.phase === "playing" && state.turnPeerId === myPeerId;

  const myShipSet = useMemo(() => new Set(state.myShips.flat()), [state.myShips]);
  const incHitSet = useMemo(() => new Set(state.incomingHits), [state.incomingHits]);
  const incMissSet = useMemo(() => new Set(state.incomingMisses), [state.incomingMisses]);
  const enemyHitSet = useMemo(() => new Set(state.enemyHits), [state.enemyHits]);
  const enemyMissSet = useMemo(() => new Set(state.enemyMisses), [state.enemyMisses]);
  const enemySunkSet = useMemo(() => new Set(state.enemySunkCells), [state.enemySunkCells]);
  const enemyRevealSet = useMemo(() => new Set(state.enemyRevealedShips ?? []), [state.enemyRevealedShips]);
  const prevBsRef = useRef({
    phase: state.phase,
    eHit: state.enemyHits.length,
    eMiss: state.enemyMisses.length,
    eSunk: state.enemySunkCells.length,
    iHit: state.incomingHits.length,
    iMiss: state.incomingMisses.length,
  });

  useEffect(() => {
    const prev = prevBsRef.current;
    if (state.phase === "finished" && prev.phase !== "finished") {
      playGameSound(state.winnerPeerId === myPeerId ? "win" : "lose");
    } else if (state.enemySunkCells.length > prev.eSunk) {
      playGameSound("sunk");
    } else if (state.enemyHits.length > prev.eHit || state.incomingHits.length > prev.iHit) {
      playGameSound("hit");
    } else if (state.enemyMisses.length > prev.eMiss || state.incomingMisses.length > prev.iMiss) {
      playGameSound("miss");
    }
    prevBsRef.current = {
      phase: state.phase,
      eHit: state.enemyHits.length,
      eMiss: state.enemyMisses.length,
      eSunk: state.enemySunkCells.length,
      iHit: state.incomingHits.length,
      iMiss: state.incomingMisses.length,
    };
  }, [
    state.phase,
    state.winnerPeerId,
    myPeerId,
    state.enemyHits.length,
    state.enemyMisses.length,
    state.enemySunkCells.length,
    state.incomingHits.length,
    state.incomingMisses.length,
  ]);

  const phaseLabel =
    state.phase === "setup"
      ? t("Расстановка")
      : state.phase === "finished"
      ? state.winnerPeerId === myPeerId
        ? t("Победа! ⚓")
        : `${t("Победа:")} ${state.winnerName || t("Соперник")}`
      : isMyTurn
      ? t("Твой залп!")
      : t("Ход соперника…");

  return (
    <div className="pg-card pg-card-bs">
      <div className="pg-header">
        <span className="pg-title">⚓ {t("Мини-морской бой")} 6×6</span>
        <span className={`pg-badge${isMyTurn ? " is-turn" : ""}`}>{phaseLabel}</span>
      </div>

      {state.phase === "setup" ? (
        <div className="pg-bs-setup">
          <div className="pg-bs-readiness">
            <span className={`pg-ready-pill${state.p1Ready ? " is-ready" : ""}`}>
              {state.p1Name}: {state.p1Ready ? "✓" : "…"}
            </span>
            <span className={`pg-ready-pill${state.p2Ready ? " is-ready" : ""}`}>
              {state.p2Name || t("Соперник")}: {state.p2Ready ? "✓" : "…"}
            </span>
          </div>

          <div className="pg-bs-board-wrap">
            <div className="pg-bs-board-label">{t("Мой флот (3, 2, 2, 1)")}</div>
            <div className="pg-bs-grid">
              {BS_CELLS.map((cell) => (
                <div
                  key={cell}
                  className={`pg-bs-cell${myShipSet.has(cell) ? " is-ship" : ""}`}
                />
              ))}
            </div>
          </div>

          <div className="pg-bs-actions">
            {canJoinReady ? (
              <>
                <button
                  type="button"
                  className="pg-btn-ghost pg-btn-sm"
                  onClick={() => {
                    playGameSound("move");
                    onSend({ action: "local_shuffle" });
                  }}
                >
                  🔀 {t("Перемешать")}
                </button>
                <button
                  type="button"
                  className="pg-btn-primary pg-btn-sm"
                  disabled={!connected}
                  onClick={() =>
                    onSend({
                      action: "ready",
                      playerPeerId: myPeerId,
                      playerName: myName,
                    })
                  }
                >
                  ✓ {t("Готово")}
                </button>
              </>
            ) : (
              <span className="pg-status">{t("Ждём готовности соперника…")}</span>
            )}
          </div>
        </div>
      ) : (
        <div className="pg-bs-battle">
          <div className="pg-bs-boards">
            <div className="pg-bs-board-wrap">
              <div className="pg-bs-board-label">{t("Поле соперника")}</div>
              <div className="pg-bs-grid is-enemy">
                {BS_CELLS.map((cell) => {
                  const isSunk = enemySunkSet.has(cell);
                  const isHit = enemyHitSet.has(cell);
                  const isMiss = enemyMissSet.has(cell);
                  const isRevealed = !isHit && enemyRevealSet.has(cell);
                  const isPending = state.pendingFireCell === cell;
                  const canFire =
                    connected &&
                    isMyTurn &&
                    state.pendingFireCell == null &&
                    !isHit &&
                    !isMiss;

                  return (
                    <button
                      key={cell}
                      type="button"
                      className={`pg-bs-cell${
                        isSunk
                          ? " is-sunk"
                          : isHit
                          ? " is-hit"
                          : isMiss
                          ? " is-miss"
                          : isRevealed
                          ? " is-ship"
                          : ""
                      }${isPending ? " is-pending" : ""}`}
                      disabled={!canFire}
                      onClick={() => {
                        playGameSound("move");
                        onSend({
                          action: "fire",
                          cell,
                          playerPeerId: myPeerId,
                          playerName: myName,
                        });
                      }}
                    >
                      {isSunk ? "✕" : isHit ? "●" : isMiss ? "·" : ""}
                    </button>
                  );
                })}
              </div>
            </div>

            <div className="pg-bs-board-wrap">
              <div className="pg-bs-board-label">{t("Мой флот")}</div>
              <div className="pg-bs-grid is-mini">
                {BS_CELLS.map((cell) => {
                  const isShip = myShipSet.has(cell);
                  const isHit = incHitSet.has(cell);
                  const isMiss = incMissSet.has(cell);
                  return (
                    <div
                      key={cell}
                      className={`pg-bs-cell${
                        isHit ? " is-hit" : isShip ? " is-ship" : isMiss ? " is-miss" : ""
                      }`}
                    >
                      {isHit ? "✕" : isMiss ? "·" : ""}
                    </div>
                  );
                })}
              </div>
            </div>
          </div>

          <div className="pg-footer">
            <span className={`pg-status${state.phase === "finished" ? " is-done" : ""}`}>
              {state.phase === "finished"
                ? phaseLabel
                : isMyTurn
                ? t("Попадание даёт доп. ход")
                : t("Ожидание выстрела соперника…")}
            </span>
            {state.phase === "finished" && (
              <button
                type="button"
                className="pg-btn-ghost pg-btn-sm"
                disabled={!connected}
                onClick={() =>
                  onSend({
                    action: "rematch",
                    starterPeerId: myPeerId,
                    starterName: myName,
                  })
                }
              >
                {t("Реванш")}
              </button>
            )}
          </div>
        </div>
      )}
    </div>
  );
};
