import type { AppSettings } from "../types/companion";

export type HotkeyActionId =
  | "openChat"
  | "toggleVisibility"
  | "toggleMicMute"
  | "quickTimer"
  | "aiQuickAsk"
  | "aiExplainSelection"
  | "aiVoiceInput"
  | "voiceDictation"
  | "openControl"
  | "pinClipboard";

export interface HotkeyActionMeta {
  id: HotkeyActionId;
  defaultCombo: string | null;
  label: string;
  requiresDots?: boolean;
}

export const HOTKEY_ACTIONS: readonly HotkeyActionMeta[] = [
  { id: "aiQuickAsk", defaultCombo: "ctrl+alt+space", label: "Спроси Пикси" },
  { id: "aiVoiceInput", defaultCombo: "ctrl+alt+v", label: "Голосовой запрос" },
  { id: "voiceDictation", defaultCombo: "ctrl+alt+d", label: "Диктовка голосом" },
  { id: "aiExplainSelection", defaultCombo: "ctrl+alt+e", label: "Разобрать буфер" },
  { id: "pinClipboard", defaultCombo: null, label: "Закрепить буфер в Кармашек" },
  { id: "toggleMicMute", defaultCombo: "ctrl+alt+m", label: "Переключить микрофон" },
  { id: "toggleVisibility", defaultCombo: "ctrl+alt+h", label: "Показать / спрятать" },
  { id: "quickTimer", defaultCombo: "ctrl+alt+t", label: "Быстрый таймер" },
  { id: "openChat", defaultCombo: "ctrl+alt+a", label: "Открыть чат с Dots", requiresDots: true },
  { id: "openControl", defaultCombo: "ctrl+alt+k", label: "Панель управления" },
];

const DEFAULT_BY_ID: Record<HotkeyActionId, string | null> = HOTKEY_ACTIONS.reduce(
  (acc, item) => {
    acc[item.id] = item.defaultCombo;
    return acc;
  },
  {} as Record<HotkeyActionId, string | null>
);

const MOD_ORDER = ["ctrl", "alt", "shift", "super"] as const;

function canonicalMod(token: string): (typeof MOD_ORDER)[number] | null {
  switch (token) {
    case "ctrl":
    case "control":
      return "ctrl";
    case "alt":
      return "alt";
    case "shift":
      return "shift";
    case "super":
    case "meta":
    case "cmd":
    case "command":
    case "win":
      return "super";
    default:
      return null;
  }
}

export function normalizeHotkeyCombo(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const parts = raw
    .split("+")
    .map((p) => p.trim().toLowerCase())
    .filter(Boolean);
  if (parts.length === 0) return null;

  const mods = new Set<(typeof MOD_ORDER)[number]>();
  let key: string | null = null;
  for (const part of parts) {
    const mod = canonicalMod(part);
    if (mod) {
      mods.add(mod);
    } else {
      key = part;
    }
  }
  if (!key) return null;

  const orderedMods = MOD_ORDER.filter((m) => mods.has(m));
  return [...orderedMods, key].join("+");
}

export function resolveHotkey(
  settings: Pick<AppSettings, "customHotkeys"> | null | undefined,
  id: HotkeyActionId
): string | null {
  const map = settings?.customHotkeys;
  if (map && Object.prototype.hasOwnProperty.call(map, id)) {
    const raw = map[id];
    if (raw === null || raw === undefined || !raw.trim()) {
      return null;
    }
    return normalizeHotkeyCombo(raw);
  }
  return DEFAULT_BY_ID[id] ?? null;
}

const DISPLAY_TOKEN_MAP: Record<string, string> = {
  ctrl: "Ctrl",
  control: "Ctrl",
  alt: "Alt",
  shift: "Shift",
  super: "Win",
  meta: "Win",
  cmd: "Win",
  command: "Win",
  win: "Win",
  space: "Space",
  enter: "Enter",
  tab: "Tab",
  backspace: "Backspace",
  delete: "Del",
  insert: "Ins",
  home: "Home",
  end: "End",
  pageup: "PgUp",
  pagedown: "PgDn",
  up: "↑",
  arrowup: "↑",
  down: "↓",
  arrowdown: "↓",
  left: "←",
  arrowleft: "←",
  right: "→",
  arrowright: "→",
  minus: "-",
  equal: "=",
  bracketleft: "[",
  bracketright: "]",
  backslash: "\\",
  semicolon: ";",
  quote: "'",
  backquote: "`",
  comma: ",",
  period: ".",
  slash: "/",
};

export function formatHotkeyDisplay(combo: string | null | undefined): string {
  if (!combo) return "";
  return combo
    .split("+")
    .map((part) => part.trim())
    .filter(Boolean)
    .map((part) => {
      const lower = part.toLowerCase();
      return DISPLAY_TOKEN_MAP[lower] ?? part.toUpperCase();
    })
    .join("+");
}

export function formatLiveHotkey(
  settings: Pick<AppSettings, "hotKeysEnabled" | "customHotkeys"> | null | undefined,
  id: HotkeyActionId
): string {
  if (settings && !settings.hotKeysEnabled) return "";
  const combo = resolveHotkey(settings, id);
  return combo ? formatHotkeyDisplay(combo) : "";
}

const MODIFIER_CODES = new Set([
  "ControlLeft",
  "ControlRight",
  "AltLeft",
  "AltRight",
  "ShiftLeft",
  "ShiftRight",
  "MetaLeft",
  "MetaRight",
  "OSLeft",
  "OSRight",
]);

const SPECIAL_CODE_MAP: Record<string, string> = {
  Space: "space",
  Enter: "enter",
  Tab: "tab",
  Backspace: "backspace",
  Delete: "delete",
  Insert: "insert",
  Home: "home",
  End: "end",
  PageUp: "pageup",
  PageDown: "pagedown",
  ArrowUp: "up",
  ArrowDown: "down",
  ArrowLeft: "left",
  ArrowRight: "right",
  Minus: "minus",
  Equal: "equal",
  BracketLeft: "bracketleft",
  BracketRight: "bracketright",
  Backslash: "backslash",
  Semicolon: "semicolon",
  Quote: "quote",
  Backquote: "backquote",
  Comma: "comma",
  Period: "period",
  Slash: "slash",
};

function codeToCanonicalKey(code: string): string | null {
  if (/^Key[A-Z]$/.test(code)) {
    return code.slice(3).toLowerCase();
  }
  if (/^Digit[0-9]$/.test(code)) {
    return code.slice(5);
  }
  if (/^F([1-9]|1[0-9]|2[0-4])$/.test(code)) {
    return code.toLowerCase();
  }
  return SPECIAL_CODE_MAP[code] ?? null;
}

export type RecordedHotkeyResult =
  | { kind: "ignore" }
  | { kind: "cancel" }
  | { kind: "error"; reason: "needModifier" | "reserved" | "unsupported" }
  | { kind: "ok"; combo: string };

export function eventToCanonicalHotkey(e: KeyboardEvent): RecordedHotkeyResult {
  if (e.code === "Escape" && !e.ctrlKey && !e.altKey && !e.shiftKey && !e.metaKey) {
    return { kind: "cancel" };
  }
  if (MODIFIER_CODES.has(e.code)) {
    return { kind: "ignore" };
  }

  const key = codeToCanonicalKey(e.code);
  if (!key) {
    return { kind: "error", reason: "unsupported" };
  }

  const isFunctionKey = /^f([1-9]|1[0-9]|2[0-4])$/.test(key);
  const hasPrimaryMod = e.ctrlKey || e.altKey || e.metaKey;
  if (!hasPrimaryMod && !isFunctionKey) {
    return { kind: "error", reason: "needModifier" };
  }

  const parts: string[] = [];
  if (e.ctrlKey) parts.push("ctrl");
  if (e.altKey) parts.push("alt");
  if (e.shiftKey) parts.push("shift");
  if (e.metaKey) parts.push("super");
  parts.push(key);

  const combo = parts.join("+");
  if (combo === "ctrl+v") {
    return { kind: "error", reason: "reserved" };
  }
  return { kind: "ok", combo };
}

export function findHotkeyConflict(
  settings: Pick<AppSettings, "customHotkeys"> | null | undefined,
  targetId: HotkeyActionId,
  candidateCombo: string
): HotkeyActionMeta | null {
  const norm = normalizeHotkeyCombo(candidateCombo);
  if (!norm) return null;
  for (const action of HOTKEY_ACTIONS) {
    if (action.id === targetId) continue;
    const current = resolveHotkey(settings, action.id);
    if (current && current === norm) {
      return action;
    }
  }
  return null;
}

export function hasCustomHotkeys(
  settings: Pick<AppSettings, "customHotkeys"> | null | undefined
): boolean {
  for (const action of HOTKEY_ACTIONS) {
    const current = resolveHotkey(settings, action.id);
    if (current !== action.defaultCombo) {
      return true;
    }
  }
  return false;
}
