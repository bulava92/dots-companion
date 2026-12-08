import { useCallback, useEffect, useRef, useState } from "react";
import { readUserKv, writeUserKv } from "./tauri";

export type PetGestureAction =
  | "none"
  | "reaction"
  | "dotsChat"
  | "miniChat"
  | "settings"
  | "shelf"
  | "quickTimer"
  | "pomodoro";

export interface PetGesturePrefs {
  singleClick: PetGestureAction;
  doubleClick: PetGestureAction;
  tripleClick: PetGestureAction;
  longPress: PetGestureAction;
  cardClickOpensChat: boolean;
}

export type PetGestureTrigger = "singleClick" | "doubleClick" | "tripleClick" | "longPress";

export const DEFAULT_PET_GESTURES: PetGesturePrefs = {
  singleClick: "reaction",
  doubleClick: "dotsChat",
  tripleClick: "none",
  longPress: "none",
  cardClickOpensChat: true,
};

export const PET_GESTURE_OPTIONS: ReadonlyArray<{ action: PetGestureAction; label: string }> = [
  { action: "none", label: "Ничего" },
  { action: "reaction", label: "Реакция / анимация" },
  { action: "dotsChat", label: "Чат с ИИ" },
  { action: "miniChat", label: "Мини-чат (Pet Link)" },
  { action: "settings", label: "Настройки" },
  { action: "shelf", label: "Кармашек" },
  { action: "quickTimer", label: "Быстрый таймер" },
  { action: "pomodoro", label: "Помодоро (старт/пауза)" },
];

const STORAGE_KEY = "dots.petGestures";
const GESTURES_EVENT = "dots-gestures-change";
const VALID_ACTIONS = new Set<PetGestureAction>(PET_GESTURE_OPTIONS.map((o) => o.action));

const LONG_PRESS_MS = 550;
const MULTI_CLICK_MS = 250;
const DRAG_THRESHOLD_PX = 4;

function normalizeAction(value: unknown, fallback: PetGestureAction): PetGestureAction {
  return typeof value === "string" && VALID_ACTIONS.has(value as PetGestureAction)
    ? (value as PetGestureAction)
    : fallback;
}

export function getPetGesturePrefs(): PetGesturePrefs {
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return { ...DEFAULT_PET_GESTURES };
    const parsed = JSON.parse(raw) as Partial<Record<keyof PetGesturePrefs, unknown>>;
    return {
      singleClick: normalizeAction(parsed.singleClick, DEFAULT_PET_GESTURES.singleClick),
      doubleClick: normalizeAction(parsed.doubleClick, DEFAULT_PET_GESTURES.doubleClick),
      tripleClick: normalizeAction(parsed.tripleClick, DEFAULT_PET_GESTURES.tripleClick),
      longPress: normalizeAction(parsed.longPress, DEFAULT_PET_GESTURES.longPress),
      cardClickOpensChat:
        typeof parsed.cardClickOpensChat === "boolean"
          ? parsed.cardClickOpensChat
          : DEFAULT_PET_GESTURES.cardClickOpensChat,
    };
  } catch {
    return { ...DEFAULT_PET_GESTURES };
  }
}

let gesturesDirty = false;

export function setPetGesturePrefs(patch: Partial<PetGesturePrefs>): PetGesturePrefs {
  gesturesDirty = true;
  const next: PetGesturePrefs = {
    ...getPetGesturePrefs(),
    ...patch,
  };
  try {
    window.localStorage.setItem(STORAGE_KEY, JSON.stringify(next));
  } catch {
    // ignore storage errors
  }
  void writeUserKv("petGestures", JSON.stringify(next));
  window.dispatchEvent(new CustomEvent(GESTURES_EVENT, { detail: next }));
  return next;
}

if (typeof window !== "undefined") {
  void (async () => {
    let localRaw: string | null = null;
    try {
      localRaw = window.localStorage.getItem(STORAGE_KEY);
    } catch {
      localRaw = null;
    }
    if (localRaw) {
      const disk = await readUserKv("petGestures");
      if (!disk && !gesturesDirty) {
        const latest = window.localStorage.getItem(STORAGE_KEY) ?? localRaw;
        void writeUserKv("petGestures", latest);
      }
      return;
    }
    const disk = await readUserKv("petGestures");
    if (disk && !gesturesDirty && !window.localStorage.getItem(STORAGE_KEY)) {
      try {
        window.localStorage.setItem(STORAGE_KEY, disk);
      } catch {
        // ignore
      }
      window.dispatchEvent(new CustomEvent(GESTURES_EVENT, { detail: getPetGesturePrefs() }));
    }
  })();
}

export function usePetGestures() {
  const [prefs, setPrefs] = useState<PetGesturePrefs>(() => getPetGesturePrefs());

  useEffect(() => {
    const sync = () => setPrefs(getPetGesturePrefs());
    const onStorage = (e: StorageEvent) => {
      if (e.key === null || e.key === STORAGE_KEY) sync();
    };
    window.addEventListener(GESTURES_EVENT, sync);
    window.addEventListener("storage", onStorage);
    return () => {
      window.removeEventListener(GESTURES_EVENT, sync);
      window.removeEventListener("storage", onStorage);
    };
  }, []);

  const updatePrefs = useCallback((patch: Partial<PetGesturePrefs>) => {
    const next = setPetGesturePrefs(patch);
    setPrefs(next);
  }, []);

  return { prefs, updatePrefs };
}

export interface PetGestureHandlers {
  reaction: () => void;
  dotsChat: () => void;
  miniChat: () => void;
  settings: () => void;
  shelf: () => void;
  quickTimer: () => void;
  pomodoro: () => void;
}

export function dispatchPetGestureAction(
  action: PetGestureAction,
  handlers: PetGestureHandlers
): void {
  switch (action) {
    case "reaction":
      handlers.reaction();
      break;
    case "dotsChat":
      handlers.dotsChat();
      break;
    case "miniChat":
      handlers.miniChat();
      break;
    case "settings":
      handlers.settings();
      break;
    case "shelf":
      handlers.shelf();
      break;
    case "quickTimer":
      handlers.quickTimer();
      break;
    case "pomodoro":
      handlers.pomodoro();
      break;
    case "none":
    default:
      break;
  }
}

export interface PetGestureTracker {
  onPointerDown: (x: number, y: number) => void;
  onPointerMove: (x: number, y: number) => void;
  onPointerUp: (wasDragged: boolean) => boolean;
  dispose: () => void;
}

export function createPetGestureTracker(
  onTrigger: (trigger: PetGestureTrigger, action: PetGestureAction) => void
): PetGestureTracker {
  let startPos: { x: number; y: number } | null = null;
  let moved = false;
  let longPressFired = false;
  let longPressTimer: number | null = null;
  let clickTimer: number | null = null;
  let clickCount = 0;

  const clearLongPress = () => {
    if (longPressTimer !== null) {
      window.clearTimeout(longPressTimer);
      longPressTimer = null;
    }
  };

  const clearClickTimer = () => {
    if (clickTimer !== null) {
      window.clearTimeout(clickTimer);
      clickTimer = null;
    }
  };

  return {
    onPointerDown(x: number, y: number) {
      clearLongPress();
      startPos = { x, y };
      moved = false;
      longPressFired = false;
      longPressTimer = window.setTimeout(() => {
        longPressTimer = null;
        if (moved) return;
        const prefs = getPetGesturePrefs();
        if (prefs.longPress === "none") return;
        longPressFired = true;
        clearClickTimer();
        clickCount = 0;
        onTrigger("longPress", prefs.longPress);
      }, LONG_PRESS_MS);
    },

    onPointerMove(x: number, y: number) {
      if (!startPos || moved) return;
      if (Math.hypot(x - startPos.x, y - startPos.y) > DRAG_THRESHOLD_PX) {
        moved = true;
        clearLongPress();
      }
    },

    onPointerUp(wasDragged: boolean): boolean {
      clearLongPress();
      startPos = null;
      if (longPressFired) {
        longPressFired = false;
        return true;
      }
      if (wasDragged || moved) {
        clearClickTimer();
        clickCount = 0;
        return false;
      }

      const prefs = getPetGesturePrefs();
      clickCount += 1;
      clearClickTimer();

      if (clickCount >= 3) {
        clickCount = 0;
        onTrigger("tripleClick", prefs.tripleClick);
        return false;
      }

      if (clickCount === 2) {
        if (prefs.tripleClick === "none") {
          clickCount = 0;
          onTrigger("doubleClick", prefs.doubleClick);
        } else {
          clickTimer = window.setTimeout(() => {
            clickTimer = null;
            clickCount = 0;
            onTrigger("doubleClick", getPetGesturePrefs().doubleClick);
          }, MULTI_CLICK_MS);
        }
        return false;
      }

      if (prefs.doubleClick === "none" && prefs.tripleClick === "none") {
        clickCount = 0;
        onTrigger("singleClick", prefs.singleClick);
      } else {
        clickTimer = window.setTimeout(() => {
          clickTimer = null;
          clickCount = 0;
          onTrigger("singleClick", getPetGesturePrefs().singleClick);
        }, MULTI_CLICK_MS);
      }
      return false;
    },

    dispose() {
      clearLongPress();
      clearClickTimer();
      startPos = null;
      moved = false;
      longPressFired = false;
      clickCount = 0;
    },
  };
}

export function usePetGestureTracker(
  onTrigger: (trigger: PetGestureTrigger, action: PetGestureAction) => void
): PetGestureTracker {
  const cbRef = useRef(onTrigger);
  cbRef.current = onTrigger;
  const trackerRef = useRef<PetGestureTracker | null>(null);
  if (!trackerRef.current) {
    trackerRef.current = createPetGestureTracker((tr, act) => cbRef.current(tr, act));
  }
  useEffect(() => () => trackerRef.current?.dispose(), []);
  return trackerRef.current;
}

export async function runPetGesture(
  trigger: PetGestureTrigger,
  action: PetGestureAction,
  opts: {
    tryMuteMic?: () => Promise<boolean>;
    onLongPressStart?: () => void;
    handlers: PetGestureHandlers;
  }
): Promise<void> {
  if (trigger === "longPress") opts.onLongPressStart?.();
  if (trigger === "singleClick" && opts.tryMuteMic && (await opts.tryMuteMic())) return;
  dispatchPetGestureAction(action, opts.handlers);
}

export type CardTapTarget = "none" | "dots" | "miniChat" | "shelf";

export function handleNotificationCardClick(
  card: { senderPeerId?: string | null; fromPeer?: boolean; tapTarget?: CardTapTarget } | null,
  dotsEnabled: boolean,
  dismiss: () => void,
  openDotsChat: () => void,
  openMiniChat: () => void,
  openShelf?: () => void
): void {
  if (!card) return;
  const target: CardTapTarget =
    card.tapTarget ?? (card.senderPeerId || card.fromPeer ? "miniChat" : "none");
  dismiss();
  if (!getPetGesturePrefs().cardClickOpensChat) return;
  if (target === "miniChat") openMiniChat();
  else if (target === "shelf") openShelf?.();
  else if (target === "dots" && dotsEnabled) openDotsChat();
}

export function pickNextClickReaction<T>(pool: readonly T[], last: T | null, fallback: T): T {
  const candidates = pool.filter((x) => x !== last);
  return candidates[Math.floor(Math.random() * candidates.length)] ?? fallback;
}
