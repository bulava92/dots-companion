import { isTauriEnv, readUserKv, writeUserKv } from "./tauri";
import type { AIOrchestratorStep } from "./aiOrchestrator";
import { isEnglishUi, t } from "./i18n";

export const MAX_CHAT_SESSIONS = 10;
export const MAX_PENDING_IMAGES = 4;

const KV_KEY = "ai-chats";
const LOCAL_FALLBACK_KEY = "dots-ai-chats-v1";

export interface PreparedChatImage {
  id: string;
  filename: string;
  mimeType: "image/jpeg";
  base64Data: string; // resized <= 1280px JPEG (no data: prefix)
  thumbBase64: string; // resized <= 260px JPEG (no data: prefix)
}

export interface AIChatSavedImage {
  filename: string;
  thumbBase64: string;
}

export interface AIChatHistoryMessage {
  id: string;
  role: "user" | "assistant";
  text: string;
  routeLabel?: string;
  toolSummaries?: string[];
  orchestratorPlan?: string;
  orchestratorSteps?: AIOrchestratorStep[];
  contextTag?: string;
  images?: AIChatSavedImage[];
}

export interface AIChatSession {
  id: string;
  title: string;
  createdAt: number; // unix ms
  updatedAt: number; // unix ms
  messages: AIChatHistoryMessage[];
}

async function decodeImageSource(blob: Blob): Promise<{
  width: number;
  height: number;
  draw: (ctx: CanvasRenderingContext2D, w: number, h: number) => void;
  cleanup: () => void;
} | null> {
  try {
    if (typeof createImageBitmap === "function") {
      const bmp = await createImageBitmap(blob);
      return {
        width: bmp.width,
        height: bmp.height,
        draw: (ctx, w, h) => ctx.drawImage(bmp, 0, 0, w, h),
        cleanup: () => bmp.close(),
      };
    }
  } catch {
    // fall through to HTMLImageElement
  }
  return new Promise((resolve) => {
    const url = URL.createObjectURL(blob);
    const img = new Image();
    img.onload = () => {
      resolve({
        width: img.naturalWidth || img.width,
        height: img.naturalHeight || img.height,
        draw: (ctx, w, h) => ctx.drawImage(img, 0, 0, w, h),
        cleanup: () => URL.revokeObjectURL(url),
      });
    };
    img.onerror = () => {
      URL.revokeObjectURL(url);
      resolve(null);
    };
    img.src = url;
  });
}

function renderResizedJpeg(
  src: { width: number; height: number; draw: (ctx: CanvasRenderingContext2D, w: number, h: number) => void },
  maxSide: number,
  maxBytes: number,
  qualities: number[]
): string | null {
  const scale = Math.min(1, maxSide / Math.max(src.width, src.height, 1));
  const w = Math.max(1, Math.round(src.width * scale));
  const h = Math.max(1, Math.round(src.height * scale));
  const canvas = document.createElement("canvas");
  canvas.width = w;
  canvas.height = h;
  const ctx = canvas.getContext("2d");
  if (!ctx) return null;
  ctx.fillStyle = "#ffffff";
  ctx.fillRect(0, 0, w, h);
  src.draw(ctx, w, h);

  const lastQ = qualities[qualities.length - 1] ?? 0.35;
  for (const q of qualities) {
    const dataUrl = canvas.toDataURL("image/jpeg", q);
    const b64 = dataUrl.split(",")[1] ?? "";
    const approxBytes = Math.floor((b64.length * 3) / 4);
    if (b64 && (approxBytes <= maxBytes || q === lastQ)) {
      return b64;
    }
  }
  return null;
}

export async function prepareChatImageFromBlob(
  blob: Blob,
  filename?: string
): Promise<PreparedChatImage | null> {
  const src = await decodeImageSource(blob);
  if (!src) return null;
  try {
    const fullB64 = renderResizedJpeg(src, 1280, 650_000, [0.84, 0.72, 0.58, 0.44]);
    if (!fullB64) return null;
    const thumbB64 = renderResizedJpeg(src, 260, 32_000, [0.74, 0.58, 0.42]) ?? fullB64;
    const cleanName = (filename || "").trim() || `${t("Скриншот")}.jpg`;
    const id =
      typeof crypto !== "undefined" && crypto.randomUUID
        ? crypto.randomUUID()
        : `img-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
    return {
      id,
      filename: cleanName,
      mimeType: "image/jpeg",
      base64Data: fullB64,
      thumbBase64: thumbB64,
    };
  } finally {
    src.cleanup();
  }
}

export async function makeThumbFromBase64(
  base64: string,
  mimeType = "image/jpeg"
): Promise<string | null> {
  try {
    const bin = atob(base64);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    const blob = new Blob([bytes], { type: mimeType });
    const src = await decodeImageSource(blob);
    if (!src) return null;
    try {
      return renderResizedJpeg(src, 260, 32_000, [0.72, 0.55, 0.4]);
    } finally {
      src.cleanup();
    }
  } catch {
    return null;
  }
}

function sanitizeSessions(raw: unknown): AIChatSession[] {
  if (!Array.isArray(raw)) return [];
  const out: AIChatSession[] = [];
  for (const item of raw) {
    if (!item || typeof item !== "object") continue;
    const obj = item as Partial<AIChatSession>;
    if (typeof obj.id !== "string" || !obj.id.trim()) continue;
    if (!Array.isArray(obj.messages) || obj.messages.length === 0) continue;
    const msgs: AIChatHistoryMessage[] = [];
    for (const m of obj.messages.slice(-40)) {
      if (!m || typeof m !== "object") continue;
      const role = m.role === "assistant" ? "assistant" : "user";
      const text = typeof m.text === "string" ? m.text.slice(0, 12000) : "";
      const images = Array.isArray(m.images)
        ? m.images
            .filter(
              (img): img is AIChatSavedImage =>
                Boolean(img && typeof img.thumbBase64 === "string" && img.thumbBase64.length > 0)
            )
            .slice(0, MAX_PENDING_IMAGES)
            .map((img) => ({
              filename: typeof img.filename === "string" ? img.filename.slice(0, 80) : "image.jpg",
              thumbBase64: img.thumbBase64,
            }))
        : undefined;
      if (!text && (!images || images.length === 0)) continue;
      msgs.push({
        id: typeof m.id === "string" ? m.id : `m-${msgs.length}`,
        role,
        text,
        routeLabel: typeof m.routeLabel === "string" ? m.routeLabel : undefined,
        toolSummaries: Array.isArray(m.toolSummaries)
          ? m.toolSummaries.filter((s): s is string => typeof s === "string").slice(0, 12)
          : undefined,
        orchestratorPlan: typeof m.orchestratorPlan === "string" ? m.orchestratorPlan : undefined,
        orchestratorSteps: Array.isArray(m.orchestratorSteps) ? m.orchestratorSteps.slice(0, 6) : undefined,
        contextTag: typeof m.contextTag === "string" ? m.contextTag : undefined,
        images: images && images.length > 0 ? images : undefined,
      });
    }
    if (msgs.length === 0) continue;
    const now = Date.now();
    out.push({
      id: obj.id,
      title: typeof obj.title === "string" && obj.title.trim() ? obj.title.trim().slice(0, 60) : makeChatSessionTitle(msgs),
      createdAt: typeof obj.createdAt === "number" ? obj.createdAt : now,
      updatedAt: typeof obj.updatedAt === "number" ? obj.updatedAt : now,
      messages: msgs,
    });
  }
  return out
    .sort((a, b) => b.updatedAt - a.updatedAt)
    .slice(0, MAX_CHAT_SESSIONS);
}

export function makeChatSessionTitle(messages: AIChatHistoryMessage[]): string {
  const firstUser = messages.find((m) => m.role === "user");
  const raw = firstUser?.text?.replace(/\s+/g, " ").trim() ?? "";
  if (raw) {
    return raw.length > 46 ? `${raw.slice(0, 45)}…` : raw;
  }
  if (firstUser?.images && firstUser.images.length > 0) {
    return firstUser.images[0].filename || t("Изображение");
  }
  return t("Новый чат");
}

export async function loadChatSessions(): Promise<AIChatSession[]> {
  try {
    const raw = isTauriEnv()
      ? await readUserKv(KV_KEY)
      : localStorage.getItem(LOCAL_FALLBACK_KEY);
    if (!raw) return [];
    return sanitizeSessions(JSON.parse(raw));
  } catch {
    return [];
  }
}

export async function saveChatSessions(sessions: AIChatSession[]): Promise<void> {
  const clipped = sanitizeSessions(sessions);
  const serialized = JSON.stringify(clipped);
  if (isTauriEnv()) {
    await writeUserKv(KV_KEY, serialized);
    return;
  }
  try {
    localStorage.setItem(LOCAL_FALLBACK_KEY, serialized);
  } catch {
    // ignore storage quota errors
  }
}

export function upsertChatSession(
  sessions: AIChatSession[],
  session: AIChatSession
): AIChatSession[] {
  const filtered = sessions.filter((s) => s.id !== session.id);
  return [session, ...filtered]
    .sort((a, b) => b.updatedAt - a.updatedAt)
    .slice(0, MAX_CHAT_SESSIONS);
}

export function deleteChatSession(
  sessions: AIChatSession[],
  sessionId: string
): AIChatSession[] {
  return sessions.filter((s) => s.id !== sessionId);
}

export function formatSessionTime(updatedAtMs: number): string {
  const diffSec = Math.max(0, Math.floor((Date.now() - updatedAtMs) / 1000));
  if (diffSec < 60) return t("только что");
  if (diffSec < 3600) {
    const mins = Math.floor(diffSec / 60);
    return isEnglishUi() ? `${mins}m ago` : `${mins}м назад`;
  }
  const d = new Date(updatedAtMs);
  const now = new Date();
  const sameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate();
  const locale = isEnglishUi() ? "en-US" : "ru-RU";
  if (sameDay) {
    return d.toLocaleTimeString(locale, { hour: "2-digit", minute: "2-digit" });
  }
  return d.toLocaleDateString(locale, { day: "2-digit", month: "2-digit" });
}
