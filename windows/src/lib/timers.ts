import { isEnglishUi } from "./i18n";

export interface QuickTimerParsed {
  seconds: number;
  label: string | null;
}

export interface QuickTimerItem {
  id: string;
  totalSeconds: number;
  remainingSeconds: number;
  fireAtMs: number | null;
  label: string | null;
  paused: boolean;
  finished: boolean;
  finishedAtMs: number | null;
  colorIndex: number;
}

export const MAX_QUICK_TIMERS = 6;
const QUICK_TIMERS_STORAGE_KEY = "dots.quickTimers.v1";

export function orderQuickTimers(items: QuickTimerItem[]): QuickTimerItem[] {
  return [...items].sort((a, b) => {
    if (a.finished !== b.finished) return a.finished ? -1 : 1;
    if (a.paused !== b.paused) return a.paused ? 1 : -1;
    return a.remainingSeconds - b.remainingSeconds;
  });
}

export function loadPersistedQuickTimers(nowMs = Date.now()): QuickTimerItem[] {
  try {
    const raw = localStorage.getItem(QUICK_TIMERS_STORAGE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    const out: QuickTimerItem[] = [];
    for (const s of parsed.slice(0, MAX_QUICK_TIMERS)) {
      if (!s || typeof s.id !== "string") continue;
      if (s.paused) {
        if (Number(s.remainingSeconds) > 0) {
          out.push({
            id: s.id,
            totalSeconds: Math.max(Number(s.totalSeconds) || 1, Number(s.remainingSeconds)),
            remainingSeconds: Math.max(1, Math.floor(Number(s.remainingSeconds))),
            fireAtMs: null,
            label: typeof s.label === "string" && s.label.trim() ? s.label.trim() : null,
            paused: true,
            finished: false,
            finishedAtMs: null,
            colorIndex: Number(s.colorIndex) || 0,
          });
        }
      } else if (typeof s.fireAtMs === "number") {
        const rem = Math.ceil((s.fireAtMs - nowMs) / 1000);
        if (rem > 0) {
          out.push({
            id: s.id,
            totalSeconds: Math.max(Number(s.totalSeconds) || rem, rem),
            remainingSeconds: rem,
            fireAtMs: s.fireAtMs,
            label: typeof s.label === "string" && s.label.trim() ? s.label.trim() : null,
            paused: false,
            finished: false,
            finishedAtMs: null,
            colorIndex: Number(s.colorIndex) || 0,
          });
        } else if (nowMs - s.fireAtMs <= 300_000) {
          out.push({
            id: s.id,
            totalSeconds: Math.max(1, Number(s.totalSeconds) || 1),
            remainingSeconds: 0,
            fireAtMs: null,
            label: typeof s.label === "string" && s.label.trim() ? s.label.trim() : null,
            paused: false,
            finished: true,
            finishedAtMs: nowMs,
            colorIndex: Number(s.colorIndex) || 0,
          });
        }
      }
    }
    return out;
  } catch {
    return [];
  }
}

export function savePersistedQuickTimers(items: QuickTimerItem[], nowMs = Date.now()): void {
  try {
    const active = items
      .filter((it) => !it.finished)
      .map((it) => ({
        ...it,
        fireAtMs: it.paused ? null : nowMs + it.remainingSeconds * 1000,
      }));
    if (active.length === 0) {
      localStorage.removeItem(QUICK_TIMERS_STORAGE_KEY);
    } else {
      localStorage.setItem(QUICK_TIMERS_STORAGE_KEY, JSON.stringify(active));
    }
  } catch {
    // ignore storage errors
  }
}

export function addQuickTimerItem(
  items: QuickTimerItem[],
  seconds: number,
  label: string | null,
  nowMs = Date.now()
): QuickTimerItem[] {
  const clamped = Math.max(5, Math.min(86400, Math.round(seconds)));
  const cleanLabel = label && label.trim() ? label.trim() : null;
  const next = [...items];
  if (next.length >= MAX_QUICK_TIMERS) {
    const finIdx = next.findIndex((x) => x.finished);
    next.splice(finIdx >= 0 ? finIdx : 0, 1);
  }
  const maxColor = next.reduce((m, x) => Math.max(m, x.colorIndex), -1);
  next.push({
    id: typeof crypto !== "undefined" && crypto.randomUUID ? crypto.randomUUID() : `qt-${nowMs}-${Math.random().toString(16).slice(2)}`,
    totalSeconds: clamped,
    remainingSeconds: clamped,
    fireAtMs: nowMs + clamped * 1000,
    label: cleanLabel,
    paused: false,
    finished: false,
    finishedAtMs: null,
    colorIndex: maxColor + 1,
  });
  savePersistedQuickTimers(next, nowMs);
  return next;
}

export function toggleQuickTimerItemPause(items: QuickTimerItem[], id: string, nowMs = Date.now()): QuickTimerItem[] {
  const next = items.map((it) =>
    it.id === id && !it.finished
      ? { ...it, paused: !it.paused, fireAtMs: !it.paused ? null : nowMs + it.remainingSeconds * 1000 }
      : it
  );
  savePersistedQuickTimers(next, nowMs);
  return next;
}

export function setQuickTimersPaused(
  items: QuickTimerItem[],
  shouldPause: boolean,
  query?: string | null,
  all = false,
  nowMs = Date.now()
): QuickTimerItem[] {
  const q = query?.trim().toLowerCase() ?? "";
  let matchedOne = false;
  const next = items.map((it) => {
    if (it.finished) return it;
    const hit = all || !q || (it.label ?? "").toLowerCase().includes(q);
    if (!hit || (!all && !q && matchedOne)) return it;
    matchedOne = true;
    return { ...it, paused: shouldPause, fireAtMs: shouldPause ? null : nowMs + it.remainingSeconds * 1000 };
  });
  savePersistedQuickTimers(next, nowMs);
  return next;
}

export function stopQuickTimerItem(items: QuickTimerItem[], id: string): QuickTimerItem[] {
  const next = items.filter((it) => it.id !== id);
  savePersistedQuickTimers(next);
  return next;
}

export function stopQuickTimersMatching(items: QuickTimerItem[], query?: string | null, all = false): QuickTimerItem[] {
  const q = query?.trim().toLowerCase() ?? "";
  if (all || (!q && items.length <= 1)) {
    savePersistedQuickTimers([]);
    return [];
  }
  const next = q
    ? items.filter((it) => !(it.label ?? "").toLowerCase().includes(q))
    : items.slice(0, -1);
  savePersistedQuickTimers(next);
  return next;
}

export function tickQuickTimers(
  items: QuickTimerItem[],
  nowMs = Date.now()
): { next: QuickTimerItem[]; newlyFinishedLabels: (string | null)[] } {
  const newlyFinishedLabels: (string | null)[] = [];
  const updated = items
    .map((it) => {
      if (it.finished || it.paused) return it;
      if (it.remainingSeconds > 1) {
        return { ...it, remainingSeconds: it.remainingSeconds - 1 };
      }
      newlyFinishedLabels.push(it.label);
      return { ...it, remainingSeconds: 0, fireAtMs: null, finished: true, finishedAtMs: nowMs };
    })
    .filter((it) => !(it.finished && it.finishedAtMs != null && nowMs - it.finishedAtMs >= 60_000));
  if (newlyFinishedLabels.length > 0 || updated.length !== items.length) {
    savePersistedQuickTimers(updated, nowMs);
  }
  return { next: updated, newlyFinishedLabels };
}

export function parseQuickTimerInput(raw: string, now = new Date()): QuickTimerParsed | null {
  const trimmed = raw.trim();
  if (!trimmed) return null;

  // 1. Clock format: optional "в " / "at " + HH:MM + optional label
  const clockMatch = trimmed.match(/^(?:(?:в|at)\s+)?(\d{1,2}):(\d{2})(?:\s+(.*))?$/i);
  if (clockMatch) {
    const h = Number.parseInt(clockMatch[1], 10);
    const m = Number.parseInt(clockMatch[2], 10);
    if (h >= 0 && h <= 23 && m >= 0 && m <= 59) {
      const target = new Date(now.getTime());
      target.setHours(h, m, 0, 0);
      if (target.getTime() <= now.getTime()) {
        target.setDate(target.getDate() + 1);
      }
      const secs = Math.ceil((target.getTime() - now.getTime()) / 1000);
      if (secs < 5 || secs > 86400) return null;
      const lbl = clockMatch[3]?.trim();
      const pad = (n: number) => String(n).padStart(2, "0");
      return {
        seconds: secs,
        label: lbl && lbl.length > 0 ? lbl : `${pad(h)}:${pad(m)}`,
      };
    }
  }

  // 2. Duration tokens from the start: "1ч 20м кофе", "15m", "45с", "10"
  const tokenRe = /^(\d+)\s*(ч|час|часа|часов|h|hr|hrs|м|мин|минут|минуты|m|min|mins|с|сек|секунд|секунды|s|sec|secs)?(?:\s+|$)/i;
  let cursor = trimmed;
  let totalSeconds = 0;
  let matchedAny = false;

  while (cursor.length > 0) {
    const m = cursor.match(tokenRe);
    if (!m) break;
    const value = Number.parseInt(m[1], 10);
    if (!Number.isFinite(value) || value <= 0) break;

    const unitRaw = m[2]?.toLowerCase();
    if (!unitRaw && matchedAny) break;
    const unit = unitRaw ?? "m";

    if (unit.startsWith("ч") || unit.startsWith("h")) {
      totalSeconds += value * 3600;
    } else if (unit.startsWith("с") || unit.startsWith("s")) {
      totalSeconds += value;
    } else {
      totalSeconds += value * 60;
    }
    matchedAny = true;
    cursor = cursor.slice(m[0].length).trimStart();
    if (!unitRaw) break;
  }

  if (!matchedAny || totalSeconds < 5 || totalSeconds > 86400) return null;
  const lbl = cursor.trim();
  return {
    seconds: totalSeconds,
    label: lbl.length > 0 ? lbl : null,
  };
}

export function formatClock(seconds: number): string {
  const s = Math.max(0, Math.floor(seconds));
  const pad = (n: number) => String(n).padStart(2, "0");
  if (s >= 3600) {
    return `${Math.floor(s / 3600)}:${pad(Math.floor((s % 3600) / 60))}:${pad(s % 60)}`;
  }
  return `${pad(Math.floor(s / 60))}:${pad(s % 60)}`;
}

export function formatRelativeTimeRu(postedAtMs: number | null, nowMs: number): string {
  const en = isEnglishUi();
  if (!postedAtMs) return en ? "just now" : "сейчас";
  const diffSec = Math.max(0, Math.floor((nowMs - postedAtMs) / 1000));
  if (diffSec <= 50) return en ? "just now" : "сейчас";
  const mins = Math.floor(diffSec / 60);
  if (mins < 60) return en ? `${mins}m ago` : `${mins} мин назад`;
  const hrs = Math.floor(mins / 60);
  if (hrs < 24) return en ? `${hrs}h ago` : `${hrs} ч назад`;
  const days = Math.floor(hrs / 24);
  return en ? `${days}d ago` : `${days} д назад`;
}
