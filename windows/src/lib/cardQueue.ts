import { useCallback, useEffect, useRef, useState } from "react";
import type { ActiveCard, CardTapTarget } from "../components/NotificationCard";
import { isDndActive } from "../components/OverlayWidgets";
import type { AppSettings, CardStyle } from "../types/companion";
import { playChime, voiceTTS } from "./audio";
import { recordCardHistory } from "./tauri";

export interface ShowCardParams {
  id: string;
  text: string;
  style: CardStyle;
  filename: string | null;
  speakOverride?: boolean | null;
  recordHistory?: boolean;
  senderName?: string | null;
  senderPeerId?: string | null;
  senderIsDirect?: boolean;
  fromPeer?: boolean;
  tapTarget?: CardTapTarget;
  reactionEffect?: string | null;
}

const MAX_CARD_QUEUE = 20;
const MIN_RESUME_MS = 1500;

export function useCardQueue(settingsRef: React.RefObject<AppSettings>) {
  const [activeCard, setActiveCard] = useState<ActiveCard | null>(null);
  const [isCardPaused, setIsCardPaused] = useState(false);

  const activeCardRef = useRef<ActiveCard | null>(null);
  activeCardRef.current = activeCard;

  const queueRef = useRef<ShowCardParams[]>([]);
  const timerRef = useRef<number | null>(null);
  const remainingMsRef = useRef<number | null>(null);
  const timerStartedAtRef = useRef<number | null>(null);
  const hoveredRef = useRef(false);
  const replyFocusedRef = useRef(false);

  const clearTimer = useCallback(() => {
    if (timerRef.current !== null) {
      window.clearTimeout(timerRef.current);
      timerRef.current = null;
    }
    timerStartedAtRef.current = null;
  }, []);

  const isPausedNow = () => hoveredRef.current || replyFocusedRef.current;

  const presentRef = useRef<(params: ShowCardParams) => void>(() => {});
  const dismissRef = useRef<() => void>(() => {});

  const scheduleTimer = useCallback(
    (cardId: string, ms: number) => {
      clearTimer();
      remainingMsRef.current = ms;
      timerStartedAtRef.current = Date.now();
      timerRef.current = window.setTimeout(() => {
        timerRef.current = null;
        timerStartedAtRef.current = null;
        if (activeCardRef.current?.id === cardId && !isPausedNow()) {
          dismissRef.current();
        }
      }, Math.max(100, ms));
    },
    [clearTimer]
  );

  const presentCard = useCallback(
    (params: ShowCardParams) => {
      clearTimer();
      const cfg = settingsRef.current;
      const isResult = params.style === "result";
      const lifetimeMs = isResult ? null : params.fromPeer ? 10000 : 8000;
      const postedAtMs = Date.now();
      const next: ActiveCard = {
        id: params.id,
        text: params.text,
        style: params.style,
        filename: params.filename,
        postedAtMs,
        lifetimeMs,
        speakOverride: params.speakOverride,
        senderName: params.senderName ?? null,
        senderPeerId: params.senderPeerId ?? null,
        senderIsDirect: Boolean(params.senderIsDirect),
        fromPeer: Boolean(params.fromPeer),
        tapTarget: params.tapTarget,
        reactionEffect: params.reactionEffect ?? null,
      };
      activeCardRef.current = next;
      remainingMsRef.current = lifetimeMs;
      setActiveCard(next);

      if (params.recordHistory !== false) {
        void recordCardHistory({
          id: params.id,
          text: params.text,
          style: params.style,
          filename: params.filename,
          at: postedAtMs / 1000,
          senderName: params.senderName ?? null,
          reactionEffect: params.reactionEffect ?? null,
          fromPeer: Boolean(params.fromPeer),
        });
      }

      if (cfg && !isDndActive(cfg)) {
        playChime(cfg.chime, 0.42);
        if (params.speakOverride === true) {
          void voiceTTS.speak(params.text, cfg, { automatic: true, requireAutoSpeak: false });
        } else if (params.speakOverride !== false) {
          void voiceTTS.speak(params.text, cfg, { automatic: true, requireAutoSpeak: true });
        }
      }

      if (lifetimeMs !== null && !isPausedNow()) {
        scheduleTimer(params.id, lifetimeMs);
      }
    },
    [clearTimer, scheduleTimer, settingsRef]
  );
  presentRef.current = presentCard;

  const dismissCard = useCallback(() => {
    clearTimer();
    remainingMsRef.current = null;
    hoveredRef.current = false;
    replyFocusedRef.current = false;
    setIsCardPaused(false);
    const next = queueRef.current.shift();
    if (next) {
      presentRef.current(next);
    } else {
      activeCardRef.current = null;
      setActiveCard(null);
    }
  }, [clearTimer]);
  dismissRef.current = dismissCard;

  const clearAllCards = useCallback(() => {
    clearTimer();
    queueRef.current = [];
    remainingMsRef.current = null;
    hoveredRef.current = false;
    replyFocusedRef.current = false;
    setIsCardPaused(false);
    activeCardRef.current = null;
    setActiveCard(null);
  }, [clearTimer]);

  const showCard = useCallback(
    (params: ShowCardParams) => {
      if (activeCardRef.current && isPausedNow()) {
        if (queueRef.current.length >= MAX_CARD_QUEUE) queueRef.current.shift();
        queueRef.current.push(params);
        return;
      }
      presentCard(params);
    },
    [presentCard]
  );

  const syncPause = useCallback(() => {
    const paused = isPausedNow();
    setIsCardPaused(paused);
    const cur = activeCardRef.current;
    if (!cur) return;
    if (paused) {
      if (timerStartedAtRef.current !== null && remainingMsRef.current !== null) {
        const elapsed = Date.now() - timerStartedAtRef.current;
        remainingMsRef.current = Math.max(MIN_RESUME_MS, remainingMsRef.current - elapsed);
      }
      clearTimer();
    } else if (remainingMsRef.current !== null) {
      scheduleTimer(cur.id, remainingMsRef.current);
    }
  }, [clearTimer, scheduleTimer]);

  const setCardHovered = useCallback(
    (hovered: boolean) => {
      if (hoveredRef.current === hovered) return;
      hoveredRef.current = hovered;
      syncPause();
    },
    [syncPause]
  );

  const setQuickReplyFocused = useCallback(
    (focused: boolean) => {
      if (replyFocusedRef.current === focused) return;
      replyFocusedRef.current = focused;
      syncPause();
    },
    [syncPause]
  );

  useEffect(() => () => clearTimer(), [clearTimer]);

  return {
    activeCard,
    isCardPaused,
    showCard,
    dismissCard,
    clearAllCards,
    setCardHovered,
    setQuickReplyFocused,
  };
}
