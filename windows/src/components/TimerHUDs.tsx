import React, { useEffect, useRef, useState } from "react";
import { EYE_COLORS, type BotEyeColor, type PomodoroConfig, type PomodoroPhase } from "../types/companion";
import {
  formatClock,
  MAX_QUICK_TIMERS,
  orderQuickTimers,
  parseQuickTimerInput,
  type QuickTimerItem,
} from "../lib/timers";
import { useUiLanguage } from "../lib/i18n";
import {
  IconBell,
  IconBolt,
  IconCheck,
  IconClose,
  IconCoffee,
  IconMoon,
  IconPause,
  IconPlay,
  IconStop,
  IconTimer,
} from "./Icons";

interface QuickTimerInputProps {
  eyeColor: BotEyeColor;
  width: number;
  tailX: number;
  tailPointsDown: boolean;
  activeCount?: number;
  onStart: (seconds: number, label: string | null) => void;
  onClose: () => void;
  boxRef: React.RefObject<HTMLDivElement>;
}

const PRESETS: [string, number][] = [
  ["5м", 300],
  ["10м", 600],
  ["15м", 900],
  ["30м", 1800],
];

export const QuickTimerInputBubble: React.FC<QuickTimerInputProps> = ({
  eyeColor,
  width,
  tailX,
  tailPointsDown,
  activeCount = 0,
  onStart,
  onClose,
  boxRef,
}) => {
  const { t } = useUiLanguage();
  const [text, setText] = useState("");
  const [invalid, setInvalid] = useState(false);
  const inputRef = useRef<HTMLInputElement | null>(null);
  const accent = (EYE_COLORS.find((e) => e.id === eyeColor) ?? EYE_COLORS[0]).accent;

  useEffect(() => {
    const id = setTimeout(() => inputRef.current?.focus(), 40);
    return () => clearTimeout(id);
  }, []);

  const submit = () => {
    const parsed = parseQuickTimerInput(text);
    if (!parsed) {
      setInvalid(true);
      return;
    }
    setInvalid(false);
    onStart(parsed.seconds, parsed.label);
  };

  return (
    <div
      ref={boxRef}
      className="qt-input-bubble"
      style={{
        width,
        borderColor: `${accent}55`,
        boxShadow: `0 12px 28px rgba(0,0,0,0.55), 0 0 18px ${accent}24`,
      }}
      onKeyDown={(e) => {
        if (e.key === "Escape") {
          e.stopPropagation();
          onClose();
        }
      }}
    >
      <div className="qt-input-header">
        <div className="visor-card-title-group">
          <span
            className="visor-card-icon-badge"
            style={{ backgroundColor: `${accent}29`, color: accent }}
          >
            <IconTimer size={10} color={accent} />
          </span>
          <span className="visor-card-title">
            {activeCount > 0 ? t("ДОБАВИТЬ ТАЙМЕР", "ADD TIMER") : t("БЫСТРЫЙ ТАЙМЕР")}
          </span>
          {activeCount > 0 && (
            <span
              className="qt-count-pill"
              style={{ backgroundColor: `${accent}29`, color: accent }}
            >
              {activeCount}/{MAX_QUICK_TIMERS}
            </span>
          )}
        </div>
        <button type="button" className="hud-circle-btn" onClick={onClose} title={t("Закрыть")}>
          <IconClose size={10} />
        </button>
      </div>

      <div className={`qt-field-wrap ${invalid ? "is-invalid" : ""}`}>
        <input
          ref={inputRef}
          type="text"
          className="qt-field"
          placeholder={t("15м кофе или 19:30 созвон")}
          value={text}
          onChange={(e) => {
            setText(e.target.value);
            if (invalid) setInvalid(false);
          }}
          onKeyDown={(e) => {
            if (e.key === "Enter") {
              e.preventDefault();
              submit();
            }
          }}
        />
        <button
          type="button"
          className="qt-submit-btn"
          style={{ color: text.trim() ? accent : "#8e94a4" }}
          onClick={submit}
          title={t("Запустить")}
        >
          ↵
        </button>
      </div>

      <div className="qt-presets">
        {PRESETS.map(([title, secs]) => (
          <button
            key={title}
            type="button"
            className="qt-preset-pill"
            onClick={() => onStart(secs, null)}
          >
            {t(title)}
          </button>
        ))}
      </div>

      <div
        className={`qt-tail ${tailPointsDown ? "is-down" : "is-up"}`}
        style={{ left: Math.min(Math.max(tailX - 7, 18), width - 28) }}
      />
    </div>
  );
};

function ProgressRing({
  progress,
  accent,
  paused,
  pulse,
  icon,
}: {
  progress: number;
  accent: string;
  paused: boolean;
  pulse: boolean;
  icon: React.ReactNode;
}) {
  const r = 9;
  const circ = 2 * Math.PI * r;
  const offset = circ * (1 - Math.max(0.001, Math.min(1, progress)));
  return (
    <div className="hud-ring-wrap">
      {pulse && (
        <span
          className="hud-pulse-ring"
          style={{ borderColor: accent }}
        />
      )}
      <svg width={22} height={22} viewBox="0 0 22 22" style={{ overflow: "visible" }}>
        <circle cx={11} cy={11} r={r} fill="none" stroke="rgba(255,255,255,0.14)" strokeWidth={2.4} />
        <circle
          cx={11}
          cy={11}
          r={r}
          fill="none"
          stroke={accent}
          strokeWidth={2.4}
          strokeLinecap="round"
          strokeDasharray={circ}
          strokeDashoffset={offset}
          transform="rotate(-90 11 11)"
          style={{
            filter: paused ? "none" : `drop-shadow(0 0 3px ${accent})`,
            transition: "stroke-dashoffset 0.85s linear",
          }}
        />
      </svg>
      <span className="hud-ring-icon" style={{ color: accent }}>
        {icon}
      </span>
    </div>
  );
}

export interface QuickTimerHUDProps {
  timers: QuickTimerItem[];
  hudAbove: boolean;
  eyeColor: BotEyeColor;
  onTogglePause: (id: string) => void;
  onStop: (id: string) => void;
  hudRef: React.RefObject<HTMLDivElement>;
}

const TIMER_PALETTE = ["#bde0ff", "#57d6fa", "#fab857", "#b88fff", "#57e6a8", "#ff85ad"];
const CAPSULE_H = 38;
const EXPANDED_STEP = 43;

export const QuickTimerHUD: React.FC<QuickTimerHUDProps> = ({
  timers,
  hudAbove,
  eyeColor,
  onTogglePause,
  onStop,
  hudRef,
}) => {
  const { t } = useUiLanguage();
  const [expanded, setExpanded] = useState(false);
  const [hoveredId, setHoveredId] = useState<string | null>(null);
  const collapseTimerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (collapseTimerRef.current) window.clearTimeout(collapseTimerRef.current);
    };
  }, []);

  if (timers.length === 0) return null;

  const sorted = orderQuickTimers(timers);
  const hasFinished = sorted.some((it) => it.finished);
  const isExpanded = expanded || hasFinished;
  const eyeAccent = (EYE_COLORS.find((e) => e.id === eyeColor) ?? EYE_COLORS[0]).accent;
  const alertRed = "#ff6b5c";
  const extraCount = sorted.length > 1 ? sorted.length - 1 : 0;
  const dir = hudAbove ? -1 : 1;
  const activeHeight = isExpanded
    ? CAPSULE_H + Math.max(0, sorted.length - 1) * EXPANDED_STEP
    : CAPSULE_H + (extraCount > 0 ? 14 : 0);

  const handleEnter = () => {
    if (collapseTimerRef.current) {
      window.clearTimeout(collapseTimerRef.current);
      collapseTimerRef.current = null;
    }
    setExpanded(true);
  };

  const handleLeave = () => {
    if (collapseTimerRef.current) window.clearTimeout(collapseTimerRef.current);
    collapseTimerRef.current = window.setTimeout(() => {
      setExpanded(false);
      setHoveredId(null);
    }, 200);
  };

  return (
    <div
      ref={hudRef}
      className={`qt-deck ${hudAbove ? "is-above" : "is-below"} ${isExpanded ? "is-expanded" : ""} ${sorted.length > 1 ? "is-multi" : ""}`}
      style={{ height: activeHeight }}
      onMouseEnter={handleEnter}
      onMouseLeave={handleLeave}
    >
      {sorted.map((item, idx) => {
        const baseColor = item.colorIndex === 0 ? eyeAccent : TIMER_PALETTE[Math.abs(item.colorIndex) % TIMER_PALETTE.length];
        const accent = item.finished ? alertRed : item.paused ? "#94a1b8" : baseColor;
        const progress = item.finished ? 1 : item.totalSeconds > 0 ? item.remainingSeconds / item.totalSeconds : 0;
        const shouldPulse = item.finished || (!item.paused && item.remainingSeconds <= 60);
        const rawLabel = item.label?.trim() || "";
        const subtitle = item.finished
          ? rawLabel
            ? `${rawLabel.toUpperCase()} · ${t("ГОТОВО")}`
            : t("ВРЕМЯ ВЫШЛО")
          : item.paused
          ? rawLabel
            ? `${rawLabel.toUpperCase()} · ${t("ПАУЗА")}`
            : t("ПАУЗА")
          : (rawLabel || t("ТАЙМЕР")).toUpperCase();

        const yOff = isExpanded
          ? dir * idx * EXPANDED_STEP
          : dir * (idx === 0 ? 0 : idx === 1 ? 7.5 : idx === 2 ? 13.5 : 16);
        const scale = isExpanded ? 1 : idx === 0 ? 1 : idx === 1 ? 0.925 : idx === 2 ? 0.855 : 0.8;
        const opacity = isExpanded ? 1 : idx === 0 ? 1 : idx === 1 ? 0.72 : idx === 2 ? 0.38 : 0;
        const controlsVisible = isExpanded || item.finished;
        const showExtraPill = idx === 0 && extraCount > 0 && !controlsVisible;
        const hasRightSlot = showExtraPill || controlsVisible;
        const marqueeActive = (hoveredId === item.id || item.finished) && subtitle.length > 13;

        return (
          <div
            key={item.id}
            className={`hud-capsule qt-deck-card ${idx === 0 ? "is-front" : "is-back"} ${hasRightSlot ? "has-right" : ""} ${item.finished ? "is-alerting" : ""} ${hoveredId === item.id ? "is-row-hover" : ""}`}
            style={{
              ["--hud-accent" as string]: accent,
              transform: `translateY(${yOff}px) scale(${scale})`,
              opacity,
              zIndex: sorted.length - idx,
              pointerEvents: isExpanded || idx === 0 ? "auto" : "none",
            }}
            onMouseEnter={() => setHoveredId(item.id)}
            onMouseLeave={() => setHoveredId((cur) => (cur === item.id ? null : cur))}
            onClick={() => {
              if (item.finished) onStop(item.id);
            }}
          >
            <ProgressRing
              progress={progress}
              accent={accent}
              paused={item.paused}
              pulse={shouldPulse}
              icon={
                item.finished ? (
                  <IconBell size={9} color={accent} />
                ) : item.paused ? (
                  <IconPause size={8} color={accent} />
                ) : (
                  <IconTimer size={9} color={accent} />
                )
              }
            />
            <div className="hud-text-col qt-deck-text">
              <div
                className="hud-time"
                style={{ color: item.finished ? alertRed : item.paused ? "rgba(245,247,252,0.6)" : "#f5f7fc" }}
              >
                {formatClock(item.remainingSeconds)}
              </div>
              <div className={`hud-sub qt-marquee-wrap ${marqueeActive ? "is-scrolling" : ""}`} style={{ color: accent }}>
                <span className="qt-marquee-inner">{subtitle}</span>
              </div>
            </div>

            {hasRightSlot && (
              <div className="qt-deck-right">
                {showExtraPill && (
                  <span className="qt-extra-pill">+{extraCount}</span>
                )}
                {controlsVisible && (
                  <div className="hud-controls">
                    {!item.finished && (
                      <button
                        type="button"
                        className="hud-circle-btn"
                        title={item.paused ? t("Продолжить") : t("Пауза")}
                        onClick={(e) => {
                          e.stopPropagation();
                          onTogglePause(item.id);
                        }}
                      >
                        {item.paused ? <IconPlay size={8} /> : <IconPause size={8} />}
                      </button>
                    )}
                    <button
                      type="button"
                      className="hud-circle-btn is-danger"
                      title={item.finished ? t("Закрыть") : t("Остановить")}
                      onClick={(e) => {
                        e.stopPropagation();
                        onStop(item.id);
                      }}
                    >
                      {item.finished ? <IconCheck size={9} /> : <IconStop size={8} />}
                    </button>
                  </div>
                )}
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
};

export interface PomodoroHUDProps {
  phase: PomodoroPhase;
  paused: boolean;
  remainingSeconds: number;
  currentPeriod: number;
  config: PomodoroConfig;
  phaseAlertActive: boolean;
  eyeColor: BotEyeColor;
  onTogglePause: () => void;
  onStop: () => void;
  onDismissAlert: () => void;
  hudRef: React.RefObject<HTMLDivElement>;
}

export const PomodoroHUD: React.FC<PomodoroHUDProps> = ({
  phase,
  paused,
  remainingSeconds,
  currentPeriod,
  config,
  phaseAlertActive,
  eyeColor,
  onTogglePause,
  onStop,
  onDismissAlert,
  hudRef,
}) => {
  const { t } = useUiLanguage();
  const [hovering, setHovering] = useState(false);
  if (phase === "idle" || !config.showTimer) return null;

  const eyeAccent = (EYE_COLORS.find((e) => e.id === eyeColor) ?? EYE_COLORS[0]).accent;
  const ledColor = paused
    ? "#94a1b8"
    : phase === "work"
    ? eyeAccent
    : phase === "break"
    ? "#73ffd6"
    : "#c2b8ff";

  const totalSec =
    phase === "work"
      ? config.workMinutes * 60
      : phase === "break"
      ? config.breakMinutes * 60
      : config.longBreakMinutes * 60;
  const progress = totalSec > 0 ? remainingSeconds / totalSec : 0;
  const shortLabel =
    paused
      ? t("ПАУЗА")
      : phase === "work"
      ? t("ФОКУС")
      : phase === "break"
      ? t("ПЕРЕРЫВ")
      : t("ОТДЫХ");
  const finalMinute = phaseAlertActive || (!paused && remainingSeconds <= 60);

  return (
    <div
      ref={hudRef}
      className={`hud-capsule ${phaseAlertActive ? "is-alerting" : ""}`}
      style={{ ["--hud-accent" as string]: ledColor }}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      onClick={() => {
        if (phaseAlertActive) onDismissAlert();
      }}
    >
      <ProgressRing
        progress={progress}
        accent={ledColor}
        paused={paused}
        pulse={finalMinute}
        icon={
          paused ? (
            <IconPause size={8} color={ledColor} />
          ) : phase === "work" ? (
            <IconBolt size={9} color={ledColor} />
          ) : phase === "break" ? (
            <IconCoffee size={9} color={ledColor} />
          ) : (
            <IconMoon size={9} color={ledColor} />
          )
        }
      />
      <div className="hud-text-col">
        <div
          className="hud-time"
          style={{ color: paused ? "rgba(245,247,252,0.6)" : "#f5f7fc" }}
        >
          {formatClock(remainingSeconds)}
        </div>
        <div className="hud-pom-meta">
          <span className="hud-sub" style={{ color: ledColor }}>
            {shortLabel}
          </span>
          {config.periods > 1 && (
            <div className="hud-dots">
              {Array.from({ length: config.periods }, (_, i) => {
                const idx = i + 1;
                const filled = idx <= currentPeriod;
                const current = idx === currentPeriod && phase === "work";
                return (
                  <span
                    key={idx}
                    className={`hud-dot ${current ? "is-current" : ""}`}
                    style={{
                      backgroundColor: filled
                        ? ledColor
                        : "rgba(255,255,255,0.18)",
                      opacity: filled ? (current ? 1 : 0.55) : 1,
                    }}
                  />
                );
              })}
            </div>
          )}
        </div>
      </div>

      {hovering && (
        <div className="hud-controls">
          <button
            type="button"
            className="hud-circle-btn"
            title={paused ? "Продолжить" : "Пауза"}
            onClick={(e) => {
              e.stopPropagation();
              onTogglePause();
            }}
          >
            {paused ? <IconPlay size={8} /> : <IconPause size={8} />}
          </button>
          <button
            type="button"
            className="hud-circle-btn is-danger"
            title={t("Остановить")}
            onClick={(e) => {
              e.stopPropagation();
              onStop();
            }}
          >
            <IconStop size={8} />
          </button>
        </div>
      )}
    </div>
  );
};
