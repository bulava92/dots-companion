import {
  aiReadClipboardImage,
  aiReadClipboardText,
  ocrImageBase64,
  openPathInExplorer,
} from "./tauri";
import { t } from "./i18n";

export type PetShelfItemKind = "image" | "text" | "url" | "file";

export interface PetShelfItem {
  id: string;
  kind: PetShelfItemKind;
  title: string;
  text?: string | null;
  ocrText?: string | null;
  filePath?: string | null;
  isDirectory?: boolean;
  imageBase64?: string | null; // JPEG base64 (without data: prefix)
  createdAt: number; // unix seconds
}

const SHELF_KEY = "dots-pet-shelf-v1";
const SHELF_CHANNEL = "dots-pet-shelf-bridge";
export const MAX_SHELF_ITEMS = 10;

function readItems(): PetShelfItem[] {
  try {
    const raw = localStorage.getItem(SHELF_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? parsed.slice(0, MAX_SHELF_ITEMS) : [];
  } catch {
    return [];
  }
}

function writeItems(items: PetShelfItem[]): void {
  const clipped = items.slice(0, MAX_SHELF_ITEMS);
  try {
    localStorage.setItem(SHELF_KEY, JSON.stringify(clipped));
  } catch {
    // If localStorage is tight because of images, drop oldest image payloads
    const trimmed = clipped.slice(0, Math.max(1, clipped.length - 2));
    try {
      localStorage.setItem(SHELF_KEY, JSON.stringify(trimmed));
    } catch {
      // ignore
    }
  }
  try {
    const ch = new BroadcastChannel(SHELF_CHANNEL);
    ch.postMessage({ type: "updated", items: clipped });
    ch.close();
  } catch {
    // ignore
  }
}

export function getShelfItems(): PetShelfItem[] {
  return readItems();
}

export function subscribeShelf(onChange: (items: PetShelfItem[]) => void): () => void {
  onChange(readItems());
  const ch = typeof BroadcastChannel !== "undefined" ? new BroadcastChannel(SHELF_CHANNEL) : null;
  if (ch) {
    ch.onmessage = (ev) => {
      const msg = ev.data as { type?: string; items?: PetShelfItem[] };
      if (msg?.type === "updated" && Array.isArray(msg.items)) {
        onChange(msg.items);
      }
    };
  }
  const onStorage = (e: StorageEvent) => {
    if (e.key === SHELF_KEY) onChange(readItems());
  };
  window.addEventListener("storage", onStorage);
  return () => {
    window.removeEventListener("storage", onStorage);
    ch?.close();
  };
}

function insertShelfItem(item: PetShelfItem): PetShelfItem {
  const next = [item, ...readItems()].slice(0, MAX_SHELF_ITEMS);
  writeItems(next);
  return item;
}

export function addShelfText(raw: string): PetShelfItem {
  const clean = raw.trim();
  const firstLine = clean.split("\n")[0] || t("Текст");
  return insertShelfItem({
    id: crypto.randomUUID().toLowerCase(),
    kind: "text",
    title: firstLine.slice(0, 48),
    text: clean.slice(0, 8000),
    createdAt: Date.now() / 1000,
  });
}

export function addShelfUrl(rawUrl: string): PetShelfItem {
  let title = rawUrl;
  try {
    title = new URL(rawUrl).host || rawUrl;
  } catch {
    // ignore
  }
  return insertShelfItem({
    id: crypto.randomUUID().toLowerCase(),
    kind: "url",
    title: title.slice(0, 48),
    text: rawUrl,
    createdAt: Date.now() / 1000,
  });
}

export function addShelfFile(path: string, isDirectory = false): PetShelfItem {
  const parts = path.split(/[\\/]/).filter(Boolean);
  const name = parts[parts.length - 1] || path;
  return insertShelfItem({
    id: crypto.randomUUID().toLowerCase(),
    kind: "file",
    title: name,
    text: path,
    filePath: path,
    isDirectory,
    createdAt: Date.now() / 1000,
  });
}

export function addShelfImage(
  base64: string,
  title = t("Картинка"),
  ocrText: string | null = null
): PetShelfItem {
  return insertShelfItem({
    id: crypto.randomUUID().toLowerCase(),
    kind: "image",
    title,
    imageBase64: base64,
    ocrText,
    createdAt: Date.now() / 1000,
  });
}

export function updateShelfItemOcr(id: string, ocrText: string): void {
  const items = readItems();
  const idx = items.findIndex((x) => x.id === id);
  if (idx < 0) return;
  items[idx] = { ...items[idx], ocrText };
  writeItems(items);
}

export function removeShelfItem(id: string): void {
  writeItems(readItems().filter((x) => x.id !== id));
}

export function clearShelf(): void {
  writeItems([]);
}

export async function runShelfOcr(item: PetShelfItem): Promise<string | null> {
  if (!item.imageBase64) return null;
  const recognized = await ocrImageBase64(item.imageBase64);
  if (recognized) {
    updateShelfItemOcr(item.id, recognized);
    try {
      await navigator.clipboard.writeText(recognized);
    } catch {
      // ignore
    }
  }
  return recognized;
}

export async function copyShelfItem(item: PetShelfItem): Promise<void> {
  if (item.kind === "image" && item.imageBase64) {
    try {
      const bin = atob(item.imageBase64);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      const blob = new Blob([bytes], { type: "image/jpeg" });
      if (typeof ClipboardItem !== "undefined") {
        await navigator.clipboard.write([new ClipboardItem({ "image/png": await jpegBlobToPngBlob(blob) })]);
        return;
      }
    } catch {
      // fallback to OCR text if available
    }
    if (item.ocrText) {
      await navigator.clipboard.writeText(item.ocrText).catch(() => {});
    }
    return;
  }
  const text = item.text || item.filePath || item.title;
  if (text) {
    await navigator.clipboard.writeText(text).catch(() => {});
  }
}

export async function openShelfItem(item: PetShelfItem): Promise<void> {
  if (item.kind === "url" && item.text) {
    window.open(item.text, "_blank", "noopener,noreferrer");
    return;
  }
  if (item.filePath) {
    await openPathInExplorer(item.filePath, false);
  }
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

export async function compressBlobToJpegBase64(
  blob: Blob,
  maxSide = 960,
  maxBytes = 250_000
): Promise<string | null> {
  try {
    const bmp = await createImageBitmap(blob);
    const scale = Math.min(1, maxSide / Math.max(bmp.width, bmp.height, 1));
    const w = Math.max(1, Math.round(bmp.width * scale));
    const h = Math.max(1, Math.round(bmp.height * scale));
    const canvas = document.createElement("canvas");
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext("2d");
    if (!ctx) {
      bmp.close();
      return null;
    }
    ctx.drawImage(bmp, 0, 0, w, h);
    bmp.close();

    for (const q of [0.78, 0.65, 0.52, 0.38, 0.28]) {
      const dataUrl = canvas.toDataURL("image/jpeg", q);
      const b64 = dataUrl.split(",")[1] ?? "";
      const approxBytes = Math.floor((b64.length * 3) / 4);
      if (approxBytes <= maxBytes || q === 0.28) {
        return b64;
      }
    }
    return null;
  } catch {
    return null;
  }
}

export type ClipboardCaptureResult =
  | { kind: "image"; base64: string; title: string }
  | { kind: "url"; text: string }
  | { kind: "text"; text: string };

export function base64ToBlob(b64: string, mime = ""): Blob | null {
  try {
    const bin = atob(b64);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return mime ? new Blob([bytes], { type: mime }) : new Blob([bytes]);
  } catch {
    return null;
  }
}

export async function readCurrentClipboardContent(options?: {
  allowNavigatorClipboard?: boolean;
  maxImageSide?: number;
  maxImageBytes?: number;
}): Promise<ClipboardCaptureResult | null> {
  const allowNav = options?.allowNavigatorClipboard ?? true;
  const maxSide = options?.maxImageSide ?? 1280;
  const maxBytes = options?.maxImageBytes ?? 450_000;

  if (allowNav && typeof navigator !== "undefined" && navigator.clipboard?.read) {
    try {
      const clipItems = await navigator.clipboard.read();
      for (const ci of clipItems) {
        const imgType = ci.types.find((mt) => mt.startsWith("image/"));
        if (imgType) {
          const blob = await ci.getType(imgType);
          const b64 = await compressBlobToJpegBase64(blob, maxSide, maxBytes);
          if (b64) {
            return { kind: "image", base64: b64, title: t("Скриншот из буфера") };
          }
        }
      }
    } catch {
      // fall through to Rust / text read
    }
  }

  const nativePng = await aiReadClipboardImage();
  if (nativePng) {
    const blob = base64ToBlob(nativePng);
    if (blob) {
      const b64 = await compressBlobToJpegBase64(blob, maxSide, maxBytes);
      if (b64) {
        return { kind: "image", base64: b64, title: t("Скриншот из буфера") };
      }
    }
  }

  let text = (await aiReadClipboardText())?.trim() ?? "";
  if (!text && allowNav && typeof navigator !== "undefined" && navigator.clipboard?.readText) {
    try {
      text = (await navigator.clipboard.readText()).trim();
    } catch {
      // ignore
    }
  }
  if (!text) return null;
  if (/^https?:\/\/\S+$/i.test(text)) {
    return { kind: "url", text };
  }
  return { kind: "text", text };
}

export async function pinCurrentClipboardToShelf(options?: {
  allowNavigatorClipboard?: boolean;
}): Promise<PetShelfItem | null> {
  const captured = await readCurrentClipboardContent(options);
  if (!captured) return null;
  if (captured.kind === "image") {
    return addShelfImage(captured.base64, captured.title);
  }
  if (captured.kind === "url") {
    return addShelfUrl(captured.text);
  }
  return addShelfText(captured.text);
}
