import { isEnglishUi } from "./i18n";

export interface QuickTimerParsed {
  seconds: number;
  label: string | null;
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
