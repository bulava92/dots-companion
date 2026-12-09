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
  reactionEffect?: string | null;
}

export interface ReactionCardTheme {
  effect: string;
  accent: string;
  secondary: string;
  emoji: string;
  titleRu: string;
  titleEn: string;
}

const REACTION_CARD_THEMES: Record<string, ReactionCardTheme> = {
  heart: { effect: "heart", accent: "#ff578f", secondary: "#ff8fbd", emoji: "❤️", titleRu: "Сердечки", titleEn: "Hearts" },
  wink: { effect: "wink", accent: "#ffb84d", secondary: "#ffdc7a", emoji: "😉", titleRu: "Подмигнуть", titleEn: "Wink" },
  wave: { effect: "wave", accent: "#4dc3ff", secondary: "#7dd9ff", emoji: "👋", titleRu: "Помахать", titleEn: "Wave" },
  hop: { effect: "hop", accent: "#4ade80", secondary: "#86efac", emoji: "✨", titleRu: "Попрыгать", titleEn: "Hop" },
  pet: { effect: "pet", accent: "#f472b6", secondary: "#c084fc", emoji: "🫶", titleRu: "Погладить", titleEn: "Pet" },
  doze: { effect: "doze", accent: "#818cf8", secondary: "#a5b4fc", emoji: "🌙", titleRu: "Сон", titleEn: "Doze" },
  coffee: { effect: "coffee", accent: "#d98a4e", secondary: "#f5b971", emoji: "☕", titleRu: "Кофе", titleEn: "Coffee" },
  comet: { effect: "comet", accent: "#38bdf8", secondary: "#a78bfa", emoji: "☄️", titleRu: "Комета", titleEn: "Comet" },
  confetti: { effect: "confetti", accent: "#fb7185", secondary: "#fbbf24", emoji: "🎉", titleRu: "Конфетти", titleEn: "Confetti" },
};

export function resolveReactionTheme(effect?: string | null, fallbackText?: string, allowBareTitle = false): ReactionCardTheme | null {
  if (effect && REACTION_CARD_THEMES[effect]) return REACTION_CARD_THEMES[effect];
  if (!fallbackText) return null;
  const lower = fallbackText.trim().toLowerCase();
  const ruIdx = lower.indexOf("прислал реакцию:");
  const enIdx = lower.indexOf("sent a reaction:");
  const sub = ruIdx >= 0 ? lower.slice(ruIdx + 16).trim() : enIdx >= 0 ? lower.slice(enIdx + 16).trim() : allowBareTitle ? lower : "";
  if (!sub) return null;
  if (sub.includes("сердеч") || sub.includes("heart")) return REACTION_CARD_THEMES.heart;
  if (sub.includes("подмиг") || sub.includes("wink")) return REACTION_CARD_THEMES.wink;
  if (sub.includes("помах") || sub.includes("wave")) return REACTION_CARD_THEMES.wave;
  if (sub.includes("попрыг") || sub.includes("hop")) return REACTION_CARD_THEMES.hop;
  if (sub.includes("поглад") || sub.includes("pet")) return REACTION_CARD_THEMES.pet;
  if (sub.includes("сон") || sub.includes("doze") || sub.includes("sleep")) return REACTION_CARD_THEMES.doze;
  if (sub.includes("кофе") || sub.includes("coffee")) return REACTION_CARD_THEMES.coffee;
  if (sub.includes("комет") || sub.includes("comet")) return REACTION_CARD_THEMES.comet;
  if (sub.includes("конфетт") || sub.includes("confetti")) return REACTION_CARD_THEMES.confetti;
  return null;
}

export function cleanReactionBody(rx: ReactionCardTheme, rawText: string, t: (ru: string, en?: string) => string) {
  const trimmed = rawText.trim();
  const lower = trimmed.toLowerCase();
  let stripped = trimmed;
  const ruIdx = lower.indexOf("прислал реакцию:");
  const enIdx = lower.indexOf("sent a reaction:");
  if (ruIdx >= 0) stripped = trimmed.slice(ruIdx + 16).trim();
  else if (enIdx >= 0) stripped = trimmed.slice(enIdx + 16).trim();
  const locTitle = t(rx.titleRu, rx.titleEn);
  const sLow = stripped.toLowerCase();
  if (!stripped || sLow === locTitle.toLowerCase() || sLow === rx.titleRu.toLowerCase() || sLow === rx.titleEn.toLowerCase() || sLow === rx.effect) {
    return { primary: locTitle, subtitle: t("Реакция", "Reaction") };
  }
  return { primary: stripped, subtitle: locTitle };
}

function resolveCardPreset(
  card: ActiveCard,
  baseAccent: string,
  companionName: string,
  t: (ru: string, en?: string) => string
): { title: string; emoji: string | null; accent: string; cleanedText: string } {
  const trimmed = card.text.trim();
  const lower = trimmed.toLowerCase();
  if (lower.includes("перерыв окончен") || lower.includes("break is over") || lower.includes("break's over")) {
    return { title: t("Помодоро", "Pomodoro"), emoji: "⏱", accent: "#fb7185", cleanedText: trimmed };
  }
  if (lower.startsWith("период ") || lower.startsWith("session ") || lower.startsWith("period ") || lower.includes("большой перерыв") || lower.includes("long break")) {
    return { title: t("Помодоро", "Pomodoro"), emoji: "☕", accent: "#4ade80", cleanedText: trimmed };
  }
  if (lower.startsWith("время вышло") || lower.startsWith("time's up") || lower.includes("быстрый таймер") || lower.includes("quick timer")) {
    return { title: t("Таймер", "Timer"), emoji: "⏰", accent: "#ffb84d", cleanedText: trimmed };
  }
  if (lower.startsWith("поймала ") || lower.startsWith("сохранила в кармашек") || lower.startsWith("caught ") || lower.startsWith("saved to pocket") || lower.startsWith("saved image") || lower.startsWith("ocr скопирован") || lower.startsWith("ocr copied")) {
    return { title: t("Кармашек", "Pocket"), emoji: "📥", accent: "#a78bfa", cleanedText: trimmed };
  }
  if (!card.fromPeer && (lower.startsWith("отправила ") || lower.startsWith("sent "))) {
    return { title: t("Отправлено", "Sent"), emoji: "✈️", accent: "#38bdf8", cleanedText: trimmed };
  }
  if (lower.startsWith("прислал картинку") || lower.startsWith("sent an image") || lower.startsWith("картинка:") || lower.startsWith("image:") || lower.startsWith("картинка (сохранена") || lower.startsWith("image (saved")) {
    let clean = trimmed;
    if (lower.startsWith("прислал картинку:")) clean = trimmed.slice(17).trim();
    else if (lower.startsWith("sent an image:")) clean = trimmed.slice(14).trim();
    else if (lower.startsWith("прислал картинку")) clean = t("Картинка (сохранена в Загрузки)", "Image (saved to Downloads)");
    else if (lower.startsWith("sent an image")) clean = t("Картинка (сохранена в Загрузки)", "Image (saved to Downloads)");
    return { title: t("Картинка", "Image"), emoji: "🖼", accent: "#60a5fa", cleanedText: clean };
  }
  if (lower.startsWith("прислал файл:") || lower.startsWith("sent a file:") || lower.includes("сохранён в загрузки") || lower.includes("сохранён в папку загрузок") || lower.includes("saved to downloads")) {
    let clean = trimmed;
    if (lower.startsWith("прислал файл:")) clean = trimmed.slice(13).trim();
    else if (lower.startsWith("sent a file:")) clean = trimmed.slice(12).trim();
    return { title: t("Файл", "File"), emoji: "📄", accent: "#2dd4bf", cleanedText: clean };
  }
  if (card.fromPeer || card.senderName?.trim()) {
    return { title: t("Сообщение", "Message"), emoji: "💬", accent: baseAccent, cleanedText: trimmed };
  }
  const styleTitles: Record<CardStyle, string> = {
    note: companionName,
    praise: t("Здорово", "Great"),
    reminder: t("Напоминание", "Reminder"),
    important: t("Важно", "Important"),
    result: t("Готово", "Done"),
  };
  return { title: styleTitles[card.style], emoji: null, accent: baseAccent, cleanedText: trimmed };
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
  const [quickReplyOpen, setQuickReplyOpen] = useState(false);
  const [quickDraft, setQuickDraft] = useState("");
  const [nowMs, setNowMs] = useState(() => Date.now());
  const [boxH, setBoxH] = useState(110);

  const eyeAccent = (EYE_COLORS.find((e) => e.id === eyeColor) ?? EYE_COLORS[0]).accent;
  const baseAccent =
    card.style === "note" || card.style === "result"
      ? eyeAccent
      : CARD_STYLE_META[card.style].accent;
  const rxTheme = resolveReactionTheme(card.reactionEffect, card.text);
  const preset = resolveCardPreset(card, baseAccent, companionName, t);
  const accent = rxTheme ? rxTheme.accent : preset.accent;
  const hasSender = Boolean(card.senderName?.trim());
  const headerTitle = hasSender
    ? card.senderName!.trim()
    : rxTheme
    ? t("Реакция", "Reaction")
    : preset.title;
  const emphasized = card.style === "important" || rxTheme !== null;
  const rxBody = rxTheme ? cleanReactionBody(rxTheme, card.text, t) : null;

  useEffect(() => {
    setNowMs(Date.now());
    setQuickReplyOpen(false);
    setQuickDraft("");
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
  const showActions = hovering || copied || isSpeakingThis || quickReplyOpen;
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
            <stop offset="0%" stopColor="rgba(22, 24, 32, 0.94)" />
            <stop offset="100%" stopColor="rgba(8, 9, 13, 0.98)" />
          </linearGradient>
          <radialGradient id={`rad-${card.id}`} cx="0.12" cy="0.30" r="0.78">
            <stop offset="0%" stopColor={accent} stopOpacity={emphasized ? 0.24 : 0.13} />
            <stop offset="100%" stopColor={accent} stopOpacity={0} />
          </radialGradient>
          {rxTheme && (
            <radialGradient id={`rad2-${card.id}`} cx="0.92" cy="0.88" r="0.70">
              <stop offset="0%" stopColor={rxTheme.secondary} stopOpacity={0.11} />
              <stop offset="100%" stopColor={rxTheme.secondary} stopOpacity={0} />
            </radialGradient>
          )}
          <linearGradient id={`stroke-${card.id}`} x1="0" y1="0" x2="1" y2="1">
            <stop
              offset="0%"
              stopColor={emphasized ? accent : "rgba(255,255,255,0.28)"}
              stopOpacity={emphasized ? 0.78 : 1}
            />
            <stop offset="55%" stopColor={accent} stopOpacity={emphasized ? 0.36 : 0.24} />
            <stop offset="100%" stopColor="rgba(255,255,255,0.08)" />
          </linearGradient>
        </defs>
        <path d={svgPath} fill={`url(#bg-${card.id})`} />
        <path d={svgPath} fill={`url(#rad-${card.id})`} />
        {rxTheme && <path d={svgPath} fill={`url(#rad2-${card.id})`} />}
        <path
          d={svgPath}
          fill="none"
          stroke={`url(#stroke-${card.id})`}
          strokeWidth={emphasized ? 1.15 : 0.85}
        />
      </svg>

      {/* Header Row */}
      <div className="visor-card-header">
        <div className="visor-card-title-group">
          {!rxTheme && (
            <span
              className="visor-card-icon-badge"
              style={{
                backgroundColor: `${accent}29`,
                boxShadow: `0 0 8px ${accent}66`,
              }}
            >
              {preset.emoji ? (
                <span style={{ fontSize: 10, lineHeight: 1 }}>{preset.emoji}</span>
              ) : (
                <StyleIcon style={card.style} color={accent} />
              )}
            </span>
          )}
          <span
            className={`visor-card-title ${hasSender ? "is-sender" : ""}`}
            style={hasSender ? undefined : { color: accent }}
          >
            {headerTitle}
          </span>
        </div>

        <div className="visor-card-right">
          <span className={`visor-card-stamp ${showActions ? "is-hidden" : ""}`}>
            {formatRelativeTimeRu(card.postedAtMs, nowMs)}
          </span>
          <div className={`visor-card-actions ${showActions ? "is-visible" : ""}`}>
            {card.fromPeer && onQuickReplyPeer && (
              <button
                type="button"
                className={`hud-circle-btn ${quickReplyOpen ? "is-active" : ""}`}
                title={t("Ответить")}
                onClick={(e) => {
                  e.stopPropagation();
                  setQuickReplyOpen((v) => !v);
                }}
              >
                <IconReply size={10} />
              </button>
            )}
            {card.fromPeer && onReplyPeer && (
              <button
                type="button"
                className="hud-circle-btn"
                title={t("Открыть мини-чат")}
                onClick={(e) => {
                  e.stopPropagation();
                  onReplyPeer();
                }}
              >
                <IconChat size={10} />
              </button>
            )}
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
          {rxTheme && rxBody ? (
            <div className="visor-rx-row">
              <div
                className="visor-rx-medallion"
                style={{
                  background: `linear-gradient(135deg, ${rxTheme.accent}4d, ${rxTheme.secondary}24)`,
                  borderColor: `${rxTheme.accent}b3`,
                  boxShadow: `0 0 12px ${rxTheme.accent}66`,
                }}
              >
                <span>{rxTheme.emoji}</span>
              </div>
              <div className="visor-rx-texts">
                <div className="visor-card-primary">{rxBody.primary}</div>
                {rxBody.subtitle && (hasSender || rxBody.subtitle.toLowerCase() !== t("Реакция", "Reaction").toLowerCase()) && (
                  <div className="visor-rx-sub" style={{ color: rxTheme.accent }}>
                    {rxBody.subtitle}
                  </div>
                )}
              </div>
            </div>
          ) : (
            <div className="visor-card-primary">{preset.cleanedText}</div>
          )}
          {card.fromPeer && quickReplyOpen && onQuickReplyPeer && (
            <div className="visor-quick-reply-row" onClick={(e) => e.stopPropagation()}>
              <div className="visor-quick-reply-box">
                <input
                  autoFocus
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
                      setQuickReplyOpen(false);
                    } else if (e.key === "Escape") {
                      setQuickReplyOpen(false);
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
                    setQuickReplyOpen(false);
                  }}
                  title={t("Отправить")}
                >
                  <IconSend size={10} />
                </button>
              </div>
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
