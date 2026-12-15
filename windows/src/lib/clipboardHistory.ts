import { t } from "./i18n";

export const MAX_CLIPBOARD_HISTORY = 15;

export interface ClipboardHistoryEntry {
  id: string;
  kind: "text" | "url" | "image";
  title: string;
  text?: string | null;
  imageBase64?: string | null; // compact JPEG base64 (without data: prefix)
  createdAt: number; // unix seconds
}

const HISTORY_KEY = "dots-clip-history-v1";
const ENABLED_KEY = "dots-clip-history-enabled-v1";
const CHANNEL_NAME = "dots-clip-history-bridge";

function readEnabled(): boolean {
  try {
    return localStorage.getItem(ENABLED_KEY) === "1";
  } catch {
    return false;
  }
}

function readEntries(): ClipboardHistoryEntry[] {
  try {
    const raw = localStorage.getItem(HISTORY_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? parsed.slice(0, MAX_CLIPBOARD_HISTORY) : [];
  } catch {
    return [];
  }
}

function broadcastUpdate(entries: ClipboardHistoryEntry[], enabled: boolean): void {
  try {
    if (typeof BroadcastChannel === "undefined") return;
    const ch = new BroadcastChannel(CHANNEL_NAME);
    ch.postMessage({ type: "updated", entries, enabled });
    ch.close();
  } catch {
    // ignore
  }
}

function writeEntries(entries: ClipboardHistoryEntry[]): void {
  const clipped = entries.slice(0, MAX_CLIPBOARD_HISTORY);
  try {
    localStorage.setItem(HISTORY_KEY, JSON.stringify(clipped));
  } catch {
    // Drop oldest entries if image payloads hit storage limits
    const trimmed = clipped.slice(0, Math.max(1, clipped.length - 3));
    try {
      localStorage.setItem(HISTORY_KEY, JSON.stringify(trimmed));
    } catch {
      // ignore
    }
  }
  broadcastUpdate(clipped, readEnabled());
}

export function isClipboardHistoryEnabled(): boolean {
  return readEnabled();
}

export function setClipboardHistoryEnabled(enabled: boolean): void {
  try {
    localStorage.setItem(ENABLED_KEY, enabled ? "1" : "0");
  } catch {
    // ignore
  }
  broadcastUpdate(readEntries(), enabled);
}

export function getClipboardHistory(): ClipboardHistoryEntry[] {
  return readEntries();
}

export function subscribeClipboardHistory(
  onChange: (state: { entries: ClipboardHistoryEntry[]; enabled: boolean }) => void
): () => void {
  onChange({ entries: readEntries(), enabled: readEnabled() });
  const ch =
    typeof BroadcastChannel !== "undefined" ? new BroadcastChannel(CHANNEL_NAME) : null;
  if (ch) {
    ch.onmessage = (ev) => {
      const msg = ev.data as {
        type?: string;
        entries?: ClipboardHistoryEntry[];
        enabled?: boolean;
      };
      if (msg?.type === "updated") {
        onChange({
          entries: Array.isArray(msg.entries) ? msg.entries : readEntries(),
          enabled: typeof msg.enabled === "boolean" ? msg.enabled : readEnabled(),
        });
      }
    };
  }
  const onStorage = (e: StorageEvent) => {
    if (e.key === HISTORY_KEY || e.key === ENABLED_KEY) {
      onChange({ entries: readEntries(), enabled: readEnabled() });
    }
  };
  window.addEventListener("storage", onStorage);
  return () => {
    window.removeEventListener("storage", onStorage);
    ch?.close();
  };
}

export function recordClipboardText(raw: string): ClipboardHistoryEntry | null {
  const clean = raw.trim();
  if (!clean) return null;
  const clippedText = clean.slice(0, 4000);
  const existing = readEntries();
  if (existing[0] && existing[0].kind !== "image" && existing[0].text === clippedText) {
    return existing[0];
  }
  const isUrl = /^https?:\/\/\S+$/i.test(clippedText);
  let title = clippedText.split("\n")[0]?.trim() || t("Текст");
  if (isUrl) {
    try {
      title = new URL(clippedText).host || title;
    } catch {
      // keep raw
    }
  }
  const entry: ClipboardHistoryEntry = {
    id: crypto.randomUUID().toLowerCase(),
    kind: isUrl ? "url" : "text",
    title: title.slice(0, 48),
    text: clippedText,
    createdAt: Date.now() / 1000,
  };
  const deduped = existing.filter((item) => item.kind === "image" || item.text !== clippedText);
  writeEntries([entry, ...deduped].slice(0, MAX_CLIPBOARD_HISTORY));
  return entry;
}

export function recordClipboardImage(
  base64: string,
  title = t("Скриншот из буфера")
): ClipboardHistoryEntry {
  const existing = readEntries();
  if (existing[0] && existing[0].kind === "image" && existing[0].imageBase64 === base64) {
    return existing[0];
  }
  const entry: ClipboardHistoryEntry = {
    id: crypto.randomUUID().toLowerCase(),
    kind: "image",
    title: title.slice(0, 48),
    imageBase64: base64,
    createdAt: Date.now() / 1000,
  };
  const deduped = existing.filter((item) => item.kind !== "image" || item.imageBase64 !== base64);
  writeEntries([entry, ...deduped].slice(0, MAX_CLIPBOARD_HISTORY));
  return entry;
}

export function removeClipboardHistoryItem(id: string): void {
  writeEntries(readEntries().filter((x) => x.id !== id));
}

export function clearClipboardHistory(): void {
  writeEntries([]);
}

async function jpegBlobToPngBlob(blob: Blob): Promise<Blob> {
  const bmp = await createImageBitmap(blob);
  const canvas = document.createElement("canvas");
  canvas.width = bmp.width;
  canvas.height = bmp.height;
  const ctx = canvas.getContext("2d");
  ctx?.drawImage(bmp, 0, 0);
  bmp.close();
  return new Promise((resolve) => {
    canvas.toBlob((out) => resolve(out ?? blob), "image/png");
  });
}

export async function copyClipboardHistoryItem(entry: ClipboardHistoryEntry): Promise<void> {
  if (entry.kind === "image" && entry.imageBase64) {
    try {
      const bin = atob(entry.imageBase64);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      const blob = new Blob([bytes], { type: "image/jpeg" });
      if (typeof ClipboardItem !== "undefined") {
        await navigator.clipboard.write([
          new ClipboardItem({ "image/png": await jpegBlobToPngBlob(blob) }),
        ]);
        return;
      }
    } catch {
      // ignore
    }
    return;
  }
  if (entry.text) {
    await navigator.clipboard.writeText(entry.text).catch(() => {});
  }
}
