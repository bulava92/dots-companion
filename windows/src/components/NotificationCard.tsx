import React, { useEffect, useState } from "react";
import { CARD_STYLE_META, EYE_COLORS, type BotEyeColor, type CardStyle } from "../types/companion";
import { formatRelativeTimeRu } from "../lib/timers";
import { useUiLanguage } from "../lib/i18n";
import {
  IconChat,
  IconCheck,
  IconClose,
  IconCopy,
  IconFolder,
  IconReply,
  IconSend,
  IconSpeaker,
  IconStop,
} from "./Icons";

export type CardTapTarget = "none" | "dots" | "miniChat" | "shelf";

export interface ActiveCard {
  id: string;
  text: string;
  style: CardStyle;
  filename: string | null;
  postedAtMs: number;
  lifetimeMs: number | null;
  speakOverride?: boolean | null;
  senderName?: string | null;
  senderPeerId?: string | null;
  senderIsDirect?: boolean;
  fromPeer?: boolean;
  tapTarget?: CardTapTarget;
}

interface NotificationCardProps {
  card: ActiveCard;
  companionName: string;
  eyeColor: BotEyeColor;
  width: number;
  tailX: number;
  tailPointsDown: boolean;
  isSpeakingThis: boolean;
  canSpeak: boolean;
  allowChatAction?: boolean;
  isPaused?: boolean;
  onSpeak: () => void;
  onCopy: () => void;
  onDismiss: () => void;
  onCardClick?: () => void;
  onHoverChange?: (hovering: boolean) => void;
  onResultAction: () => void;
  onReplyPeer?: () => void;
  onQuickReplyPeer?: (text: string) => void;
  onQuickReplyFocus?: (focused: boolean) => void;
  cardRef: React.RefObject<HTMLDivElement>;
}

const TAIL_H = 8;

function bubblePath(w: number, h: number, tailX: number, pointsDown: boolean): string {
  const ins = 0.75;
  const bh = Math.max(36, h - TAIL_H);
  const r = 16;
  const x = Math.min(Math.max(tailX, 24), Math.max(24, w - 24));
  const pt = (xx: number, yy: number) => `${xx.toFixed(1)},${(pointsDown ? yy : h - yy).toFixed(1)}`;
  return [
    `M ${pt(r, ins)}`,
    `L ${pt(w - r, ins)}`,
    `Q ${pt(w - ins, ins)} ${pt(w - ins, r)}`,
    `L ${pt(w - ins, bh - r)}`,
    `Q ${pt(w - ins, bh)} ${pt(w - r, bh)}`,
    `L ${pt(x + 9, bh)}`,
    `C ${pt(x + 5, bh)} ${pt(x + 4, bh + TAIL_H - 1.5)} ${pt(x + 2, bh + TAIL_H - 1.5)}`,
    `Q ${pt(x, bh + TAIL_H - ins)} ${pt(x - 2, bh + TAIL_H - 1.5)}`,
    `C ${pt(x - 4, bh + TAIL_H - 1.5)} ${pt(x - 4, bh)} ${pt(x - 8, bh)}`,
    `L ${pt(r, bh)}`,
    `Q ${pt(ins, bh)} ${pt(ins, bh - r)}`,
    `L ${pt(ins, r)}`,
    `Q ${pt(ins, ins)} ${pt(r, ins)}`,
    "Z",
  ].join(" ");
}

function StyleIcon({ style, color }: { style: CardStyle; color: string }) {
  const props = {
    width: 11,
    height: 11,
    viewBox: "0 0 16 16",
    fill: "none",
    stroke: color,
    strokeWidth: 1.8,
    strokeLinecap: "round" as const,
    strokeLinejoin: "round" as const,
  };
  switch (style) {
    case "praise":
      return (
        <svg {...props}>
          <path d="M8 1.8l1.6 3.8 3.8 1.6-3.8 1.6L8 12.6 6.4 8.8 2.6 7.2l3.8-1.6z" fill={color} stroke="none" />
        </svg>
      );
    case "reminder":
      return (
        <svg {...props}>
          <circle cx="8" cy="8" r="5.5" />
          <path d="M8 4.8v3.5l2.2 1.4" />
        </svg>
      );
    case "important":
      return (
        <svg {...props}>
          <circle cx="8" cy="8" r="5.5" />
          <path d="M8 5.2v3.3" />
          <circle cx="8" cy="11.1" r="0.8" fill={color} stroke="none" />
        </svg>
      );
    case "result":
      return (
        <svg {...props}>
          <circle cx="8" cy="8" r="6" fill={color} stroke="none" />
          <path d="M5.2 8.1l1.9 1.9 3.7-3.9" stroke="#0c0d12" strokeWidth="1.9" />
        </svg>
      );
    default:
      return (
        <svg {...props}>
          <path d="M2.8 4.2A1.8 1.8 0 0 1 4.6 2.4h6.8a1.8 1.8 0 0 1 1.8 1.8v5.1a1.8 1.8 0 0 1-1.8 1.8H6.5L3.6 13.5V11H4.6a1.8 1.8 0 0 1-1.8-1.7z" />
        </svg>
      );
  }
}

export const NotificationCard: React.FC<NotificationCardProps> = ({
  card,
  companionName,
  eyeColor,
  width,
  tailX,
  tailPointsDown,
  isSpeakingThis,
  canSpeak,
  allowChatAction = true,
  isPaused = false,
  onSpeak,
  onCopy,
  onDismiss,
  onCardClick,
  onHoverChange,
  onResultAction,
  onReplyPeer,
  onQuickReplyPeer,
  onQuickReplyFocus,
  cardRef,
}) => {
  const { t } = useUiLanguage();
  const [hovering, setHovering] = useState(false);
  const [copied, setCopied] = useState(false);
  const [quickDraft, setQuickDraft] = useState("");
  const [nowMs, setNowMs] = useState(() => Date.now());
  const [boxH, setBoxH] = useState(110);

  const eyeAccent = (EYE_COLORS.find((e) => e.id === eyeColor) ?? EYE_COLORS[0]).accent;
  const accent =
    card.style === "note" || card.style === "result"
      ? eyeAccent
      : CARD_STYLE_META[card.style].accent;
  const headerTitle = card.senderName?.trim()
    ? card.senderName.trim().toUpperCase()
    : card.style === "note"
    ? companionName.toUpperCase()
    : t(CARD_STYLE_META[card.style].label);
  const emphasized = card.style === "important";

  useEffect(() => {
    setNowMs(Date.now());
    const id = setInterval(() => setNowMs(Date.now()), 15000);
    return () => clearInterval(id);
  }, [card.id]);

  useEffect(() => {
    const el = cardRef.current;
    if (!el) return;
    const update = () => setBoxH(Math.max(60, el.offsetHeight));
    update();
    const ro = new ResizeObserver(update);
    ro.observe(el);
    return () => ro.disconnect();
  }, [card.id, card.text, card.filename, cardRef]);

  const lines = card.text.split("\n");
  const primaryLine = lines[0] ?? card.text;
  const secondaryLine = lines.length > 1 ? lines.slice(1).join("\n") : null;
  const showActions = hovering || copied || isSpeakingThis;
  const svgPath = bubblePath(width, boxH, tailX, tailPointsDown);

  return (
    <div
      ref={cardRef}
      className={`visor-card ${emphasized ? "is-important" : ""}`}
      style={{
        width,
        paddingTop: tailPointsDown ? 12 : 12 + TAIL_H,
        paddingBottom: (card.lifetimeMs ? 20 : 14) + (tailPointsDown ? TAIL_H : 0),
        paddingLeft: 15,
        paddingRight: 15,
        transformOrigin: `${tailX}px ${tailPointsDown ? "100%" : "0%"}`,
        ["--card-accent" as string]: accent,
      }}
      onMouseEnter={() => {
        setHovering(true);
        onHoverChange?.(true);
      }}
      onMouseLeave={() => {
        setHovering(false);
        onHoverChange?.(false);
      }}
      onClick={(e) => {
        if ((e.target as HTMLElement).closest("button, input, textarea, .visor-quick-reply-row")) return;
        if (onCardClick) onCardClick();
        else onDismiss();
      }}
    >
      {/* Speech Bubble SVG Glass Shape */}
      <svg
        className="visor-card-bg"
        width={width}
        height={boxH}
        viewBox={`0 0 ${width} ${boxH}`}
        aria-hidden
      >
        <defs>
          <linearGradient id={`bg-${card.id}`} x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="rgba(26, 28, 36, 0.94)" />
            <stop offset="100%" stopColor="rgba(8, 9, 13, 0.97)" />
          </linearGradient>
          <radialGradient id={`rad-${card.id}`} cx="0.12" cy="0.08" r="0.85">
            <stop offset="0%" stopColor={accent} stopOpacity={emphasized ? 0.26 : 0.14} />
            <stop offset="100%" stopColor={accent} stopOpacity={0} />
          </radialGradient>
          <linearGradient id={`stroke-${card.id}`} x1="0" y1="0" x2="1" y2="1">
            <stop
              offset="0%"
              stopColor={emphasized ? accent : "rgba(255,255,255,0.34)"}
              stopOpacity={emphasized ? 0.85 : 1}
            />
            <stop offset="55%" stopColor={accent} stopOpacity={emphasized ? 0.4 : 0.25} />
            <stop offset="100%" stopColor="rgba(255,255,255,0.1)" />
          </linearGradient>
        </defs>
        <path d={svgPath} fill={`url(#bg-${card.id})`} />
        <path d={svgPath} fill={`url(#rad-${card.id})`} />
        <path
          d={svgPath}
          fill="none"
          stroke={`url(#stroke-${card.id})`}
          strokeWidth={emphasized ? 1.25 : 0.9}
        />
      </svg>

      {/* Header Row */}
      <div className="visor-card-header">
        <div className="visor-card-title-group">
          <span
            className="visor-card-icon-badge"
            style={{
              backgroundColor: `${accent}29`,
              boxShadow: `0 0 8px ${accent}66`,
            }}
          >
            <StyleIcon style={card.style} color={accent} />
          </span>
          <span className="visor-card-title">{headerTitle}</span>
        </div>

        <div className="visor-card-right">
          <span className={`visor-card-stamp ${showActions ? "is-hidden" : ""}`}>
            {formatRelativeTimeRu(card.postedAtMs, nowMs)}
          </span>
          <div className={`visor-card-actions ${showActions ? "is-visible" : ""}`}>
            {canSpeak && (
              <button
                type="button"
                className={`hud-circle-btn ${isSpeakingThis ? "is-active" : ""}`}
                title={isSpeakingThis ? t("Остановить озвучку") : t("Озвучить")}
                onClick={onSpeak}
              >
                {isSpeakingThis ? <IconStop size={8} /> : <IconSpeaker size={10} />}
              </button>
            )}
            <button
              type="button"
              className={`hud-circle-btn ${copied ? "is-active" : ""}`}
              title={t("Копировать")}
              onClick={() => {
                onCopy();
                setCopied(true);
                setTimeout(() => setCopied(false), 1100);
              }}
            >
              {copied ? <IconCheck size={10} /> : <IconCopy size={10} />}
            </button>
            <button
              type="button"
              className="hud-circle-btn"
              title={t("Закрыть")}
              onClick={onDismiss}
            >
              <IconClose size={10} />
            </button>
          </div>
        </div>
      </div>

      {/* Body */}
      {card.style === "result" ? (
        <div className="visor-card-body">
          <div className="visor-card-primary">{primaryLine}</div>
          {secondaryLine && <div className="visor-card-secondary">{secondaryLine}</div>}
          {card.filename && (
            <div className="visor-card-file-row" title={card.filename}>
              <IconFolder size={12} color="currentColor" />
              <span className="visor-card-file-name">{card.filename}</span>
            </div>
          )}
          {(card.filename || allowChatAction) && (
            <button
              type="button"
              className="visor-result-btn"
              style={{ ["--btn-accent" as string]: accent }}
              onClick={onResultAction}
            >
              {card.filename ? <IconFolder size={12} /> : <IconChat size={12} />}
              <span>{card.filename ? t("Показать в Explorer") : t("Открыть чат")}</span>
            </button>
          )}
        </div>
      ) : (
        <div className="visor-card-body">
          <div className="visor-card-primary">{card.text}</div>
          {card.fromPeer && (onQuickReplyPeer || onReplyPeer) && (
            <div className="visor-quick-reply-row" onClick={(e) => e.stopPropagation()}>
              {onQuickReplyPeer && (
                <div className="visor-quick-reply-box">
                  <input
                    className="visor-quick-reply-input"
                    placeholder={t("Быстрый ответ…")}
                    value={quickDraft}
                    onFocus={() => onQuickReplyFocus?.(true)}
                    onBlur={() => onQuickReplyFocus?.(false)}
                    onChange={(e) => setQuickDraft(e.target.value)}
                    onKeyDown={(e) => {
                      if (e.key === "Enter" && quickDraft.trim()) {
                        onQuickReplyPeer(quickDraft.trim());
                        setQuickDraft("");
                      }
                    }}
                  />
                  <button
                    type="button"
                    className="visor-quick-send-btn"
                    disabled={!quickDraft.trim()}
                    onClick={() => {
                      if (!quickDraft.trim()) return;
                      onQuickReplyPeer(quickDraft.trim());
                      setQuickDraft("");
                    }}
                    title={t("Отправить")}
                  >
                    <IconSend size={10} />
                  </button>
                </div>
              )}
              {onReplyPeer && (
                <button
                  type="button"
                  className="visor-reply-btn"
                  style={{ ["--btn-accent" as string]: accent }}
                  onClick={onReplyPeer}
                  title={t("Открыть мини-чат")}
                >
                  <IconReply size={11} />
                  <span>{t("Чат")}</span>
                </button>
              )}
            </div>
          )}
        </div>
      )}

      {/* Draining Progress Bar */}
      {card.lifetimeMs !== null && (
        <div
          className="visor-card-drain-track"
          style={{ bottom: tailPointsDown ? 7 + TAIL_H : 7 }}
        >
          <div
            key={card.id}
            className="visor-card-drain-fill"
            style={{
              backgroundColor: accent,
              boxShadow: `0 0 6px ${accent}`,
              animationDuration: `${card.lifetimeMs}ms`,
              animationPlayState: isPaused ? "paused" : "running",
            }}
          />
        </div>
      )}
    </div>
  );
};
