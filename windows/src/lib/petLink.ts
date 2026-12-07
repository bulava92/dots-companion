import type { CardStyle, PetLinkMessage, PetLinkPeer, PetLinkStatus } from "../types/companion";
import { isEnglishUi, t } from "./i18n";
import {
  lanSend,
  lanStart,
  lanStop,
  LanPeerInfo,
  listenLanIncoming,
  listenLanPeers,
  saveReceivedFile,
  streamCloseRead,
  streamFinishWrite,
  streamOpenRead,
  streamOpenWrite,
  streamReadChunk,
  streamWriteChunk,
} from "./tauri";

export interface ActiveFileTransfer {
  id: string;
  direction: "in" | "out";
  fileName: string;
  totalBytes: number;
  transferredBytes: number;
  peerName: string;
}

export function formatByteCount(bytes: number): string {
  const en = isEnglishUi();
  if (bytes < 1024) return `${bytes} ${en ? "B" : "Б"}`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} ${en ? "KB" : "КБ"}`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} ${en ? "MB" : "МБ"}`;
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} ${en ? "GB" : "ГБ"}`;
}

export const LONG_PASTE_FILE_THRESHOLD = 1000;

const PEER_ID_KEY = "dots-pet-link-peer-id";
const HISTORY_KEY = "dots-pet-link-history-v1";
const STATUS_KEY = "dots-pet-link-presence-status";
const CHANNEL_NAME = "dots-pet-link-bridge";

export type PetLinkPresenceStatus = "free" | "busy" | "call" | "coffee";

export const PET_LINK_STATUSES: {
  id: PetLinkPresenceStatus;
  title: string;
  shortTitle: string;
  color: string;
}[] = [
  { id: "free", title: "Свободен", shortTitle: "Свободен", color: "#4ade80" },
  { id: "busy", title: "Занят", shortTitle: "Занят", color: "#fb923c" },
  { id: "call", title: "На созвоне", shortTitle: "Созвон", color: "#f87171" },
  { id: "coffee", title: "Ушёл за кофе", shortTitle: "Кофе", color: "#fbbf24" },
];

export const PET_LINK_REACTIONS: { title: string; effect: string }[] = [
  { title: "Подмигнуть", effect: "wink" },
  { title: "Сердечки", effect: "heart" },
  { title: "Помахать", effect: "wave" },
  { title: "Попрыгать", effect: "hop" },
  { title: "Погладить", effect: "pet" },
  { title: "Сон", effect: "doze" },
  { title: "Кофе", effect: "coffee" },
  { title: "Комета", effect: "comet" },
  { title: "Конфетти", effect: "confetti" },
];

export function generateInviteCode(): string {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const bytes = new Uint8Array(12);
  crypto.getRandomValues(bytes);
  const chars = Array.from(bytes, (b) => alphabet[b % alphabet.length]).join("");
  return `${chars.slice(0, 4)}-${chars.slice(4, 8)}-${chars.slice(8, 12)}`;
}

function normalizeCode(raw: string): string {
  return raw.trim().toLowerCase();
}

async function sha256Bytes(text: string): Promise<Uint8Array> {
  const data = new TextEncoder().encode(text);
  const buf = await crypto.subtle.digest("SHA-256", data);
  return new Uint8Array(buf);
}

async function deriveRoomId(code: string): Promise<string> {
  const bytes = await sha256Bytes(`dots-petlink-room:${normalizeCode(code)}`);
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

async function deriveCryptoKey(code: string): Promise<CryptoKey> {
  const bytes = await sha256Bytes(`dots-petlink-key:${normalizeCode(code)}`);
  return crypto.subtle.importKey("raw", bytes as unknown as BufferSource, { name: "AES-GCM" }, false, [
    "encrypt",
    "decrypt",
  ]);
}

function bytesToBase64(bytes: Uint8Array): string {
  let bin = "";
  for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
  return btoa(bin);
}

function base64ToBytes(b64: string): Uint8Array {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function encryptPayload(code: string, obj: Record<string, unknown>): Promise<string> {
  const key = await deriveCryptoKey(code);
  const iv = new Uint8Array(12);
  crypto.getRandomValues(iv);
  const plain = new TextEncoder().encode(JSON.stringify(obj));
  const cipherBuf = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, plain);
  const cipher = new Uint8Array(cipherBuf);
  const combined = new Uint8Array(iv.length + cipher.length);
  combined.set(iv, 0);
  combined.set(cipher, iv.length);
  return bytesToBase64(combined);
}

async function decryptPayload(code: string, b64: string): Promise<Record<string, unknown> | null> {
  try {
    const raw = base64ToBytes(b64);
    if (raw.length < 28) return null;
    const iv = raw.subarray(0, 12);
    const cipherWithTag = raw.subarray(12);
    const key = await deriveCryptoKey(code);
    const plainBuf = await crypto.subtle.decrypt(
      { name: "AES-GCM", iv: iv as unknown as BufferSource },
      key,
      cipherWithTag as unknown as BufferSource
    );
    return JSON.parse(new TextDecoder().decode(plainBuf)) as Record<string, unknown>;
  } catch {
    return null;
  }
}

export interface PetLinkSnapshot {
  status: PetLinkStatus;
  errorText: string | null;
  peers: PetLinkPeer[];
  lanPeerIds?: string[];
  selectedTargetPeerId?: string | null;
  messages: PetLinkMessage[];
  activeTransfers?: ActiveFileTransfer[];
  peerId: string;
  myStatus?: PetLinkPresenceStatus;
  peerStatuses?: Record<string, PetLinkPresenceStatus>;
  typingPeers?: Record<string, string>;
  unreadCount?: number;
}

export interface PetLinkConfig {
  enabled: boolean;
  serverUrl: string;
  roomCode: string;
  e2ee: boolean;
  name: string;
  skin: string;
  eyeColor: string;
  downloadDir?: string;
}

export interface PetLinkHandlers {
  onReaction: (fromPeerId: string, fromName: string, isDirect: boolean, effect: string, caption: string | null) => void;
  onCard: (fromPeerId: string, fromName: string, isDirect: boolean, title: string | null, text: string, style: CardStyle, speak: boolean | null) => void;
  onChat: (fromPeerId: string, fromName: string, isDirect: boolean, text: string) => void;
  onImage?: (fromPeerId: string, fromName: string, base64: string, caption: string | null, isDirect: boolean) => void;
  onFile?: (fromPeerId: string, fromName: string, fileName: string, savedPath: string | null, fileSize: number, isDirect: boolean) => void;
  onPeerTyping?: (fromName: string, active: boolean) => void;
  onUnreadChange?: (count: number) => void;
}

function getOrCreatePeerId(): string {
  try {
    const existing = localStorage.getItem(PEER_ID_KEY);
    if (existing) return existing;
    const fresh = crypto.randomUUID().toLowerCase();
    localStorage.setItem(PEER_ID_KEY, fresh);
    return fresh;
  } catch {
    return crypto.randomUUID().toLowerCase();
  }
}

function loadHistory(): PetLinkMessage[] {
  try {
    const raw = localStorage.getItem(HISTORY_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? parsed.slice(-40) : [];
  } catch {
    return [];
  }
}

function saveHistory(list: PetLinkMessage[]): void {
  try {
    localStorage.setItem(HISTORY_KEY, JSON.stringify(list.slice(-40)));
  } catch {
    // ignore quota errors
  }
}

/**
 * Host controller running in OverlayApp (always alive while app runs).
 * Bridges live status, peers, and outgoing actions to ControlCenter via BroadcastChannel.
 */
export class PetLinkHost {
  readonly peerId = getOrCreatePeerId();
  private ws: WebSocket | null = null;
  private config: PetLinkConfig | null = null;
  private handlers: PetLinkHandlers;
  private status: PetLinkStatus = "disabled";
  private errorText: string | null = null;
  private peers: PetLinkPeer[] = [];
  private lanPeers: LanPeerInfo[] = [];
  private selectedTargetPeerId: string | null = null;
  private seenIds: string[] = [];
  private unlistenLanPeers: (() => void) | null = null;
  private unlistenLanIncoming: (() => void) | null = null;
  private messages: PetLinkMessage[] = loadHistory();
  private activeTransfers: ActiveFileTransfer[] = [];
  private streamRxQueue: Promise<void> = Promise.resolve();
  private incomingStreamMeta: Record<
    string,
    { fileName: string; totalBytes: number; receivedBytes: number; fromName: string; fromPlatform: string; isDirect: boolean; transport: "lan" | "relay" }
  > = {};
  private myStatus: PetLinkPresenceStatus = (() => {
    try {
      const s = localStorage.getItem(STATUS_KEY);
      if (s === "free" || s === "busy" || s === "call" || s === "coffee") return s;
    } catch {
      // ignore
    }
    return "free";
  })();
  private peerStatuses: Record<string, PetLinkPresenceStatus> = {};
  private typingPeers: Record<string, string> = {};
  private typingTimers: Record<string, number> = {};
  private lastTypingSentMs = 0;
  private typingStopTimer: number | null = null;
  private unreadCount = 0;
  private chatWindowActive = false;
  private reconnectTimer: number | null = null;
  private pingTimer: number | null = null;
  private reconnectAttempt = 0;
  private channel: BroadcastChannel | null = null;

  constructor(handlers: PetLinkHandlers) {
    this.handlers = handlers;
    if (typeof BroadcastChannel !== "undefined") {
      this.channel = new BroadcastChannel(CHANNEL_NAME);
      this.channel.onmessage = (ev) => {
        const msg = ev.data as Record<string, unknown>;
        if (!msg || typeof msg !== "object") return;
        if (msg.cmd === "getState") {
          this.broadcastState();
        } else if (msg.cmd === "connect") {
          this.connect();
        } else if (msg.cmd === "disconnect") {
          this.disconnect(true);
        } else if (msg.cmd === "sendReaction") {
          void this.sendReaction(String(msg.effect ?? "wink"), (msg.caption as string) || null);
        } else if (msg.cmd === "sendCard") {
          void this.sendCard(
            (msg.title as string) || null,
            String(msg.text ?? ""),
            (msg.style as CardStyle) || "note",
            Boolean(msg.speak)
          );
        } else if (msg.cmd === "sendChat") {
          void this.sendChat(String(msg.text ?? ""), (msg.toPeerId as string) || null);
        } else if (msg.cmd === "sendImage") {
          void this.sendImage(String(msg.base64 ?? ""), (msg.caption as string) || null, (msg.toPeerId as string) || null);
        } else if (msg.cmd === "sendFilePath") {
          void this.sendFilePath(String(msg.path ?? ""), (msg.toPeerId as string) || null);
        } else if (msg.cmd === "sendTextAsFile") {
          void this.sendTextAsFile(String(msg.text ?? ""), (msg.toPeerId as string) || null);
        } else if (msg.cmd === "setTargetPeer") {
          this.setTargetPeer((msg.peerId as string) || null);
        } else if (msg.cmd === "deleteMessage") {
          this.deleteMessage(String(msg.id ?? ""));
        } else if (msg.cmd === "clearHistory") {
          this.messages = [];
          saveHistory([]);
          this.broadcastState();
        } else if (msg.cmd === "notifyTyping") {
          this.notifyTyping(Boolean(msg.active));
        } else if (msg.cmd === "setMyStatus") {
          const st = String(msg.status ?? "free");
          if (st === "free" || st === "busy" || st === "call" || st === "coffee") {
            this.setMyStatus(st);
          }
        } else if (msg.cmd === "setChatWindowActive") {
          this.setChatWindowActive(Boolean(msg.active));
        } else if (msg.cmd === "markAllRead") {
          this.markAllRead();
        }
      };
    }

    void listenLanPeers((list) => {
      this.lanPeers = list.filter((p) => p.peerId !== this.peerId);
      this.pruneSelectedTarget();
      this.broadcastState();
    }).then((fn) => {
      this.unlistenLanPeers = fn;
    }).catch(() => {});

    void listenLanIncoming((rawJson) => {
      try {
        const env = JSON.parse(rawJson) as Record<string, unknown>;
        void this.handleRelay(env, true);
      } catch {
        // ignore
      }
    }).then((fn) => {
      this.unlistenLanIncoming = fn;
    }).catch(() => {});
  }

  getMergedPeers(): PetLinkPeer[] {
    const out: PetLinkPeer[] = [];
    const seen = new Set<string>();
    for (const p of this.peers) {
      if (!seen.has(p.peerId)) {
        out.push(p);
        seen.add(p.peerId);
      }
    }
    for (const lp of this.lanPeers) {
      if (!seen.has(lp.peerId)) {
        out.push({
          peerId: lp.peerId,
          name: lp.name || "Dots",
          skin: "obsidian",
          eyeColor: "ice",
          platform: lp.platform || "macos",
        });
        seen.add(lp.peerId);
      }
    }
    return out;
  }

  getOtherPeers(): PetLinkPeer[] {
    return this.getMergedPeers().filter((p) => p.peerId !== this.peerId);
  }

  canSendNow(): boolean {
    return this.status === "connected" || this.lanPeers.length > 0;
  }

  setTargetPeer(peerId: string | null) {
    this.selectedTargetPeerId = peerId;
    this.pruneSelectedTarget();
    this.broadcastState();
  }

  deleteMessage(id: string) {
    if (!id) return;
    this.messages = this.messages.filter((m) => m.id !== id);
    saveHistory(this.messages);
    this.broadcastState();
  }

  private pruneSelectedTarget() {
    if (this.selectedTargetPeerId && !this.getOtherPeers().some((p) => p.peerId === this.selectedTargetPeerId)) {
      this.selectedTargetPeerId = null;
    }
  }

  getSnapshot(): PetLinkSnapshot {
    return {
      status: this.status,
      errorText: this.errorText,
      peers: this.getMergedPeers(),
      lanPeerIds: this.lanPeers.map((p) => p.peerId),
      selectedTargetPeerId: this.selectedTargetPeerId,
      messages: this.messages,
      activeTransfers: [...this.activeTransfers],
      peerId: this.peerId,
      myStatus: this.myStatus,
      peerStatuses: { ...this.peerStatuses },
      typingPeers: { ...this.typingPeers },
      unreadCount: this.unreadCount,
    };
  }

  isChatWindowActive(): boolean {
    return this.chatWindowActive;
  }

  getOtherPeersCount(): number {
    return this.getMergedPeers().filter((p) => p.peerId !== this.peerId).length;
  }

  setChatWindowActive(active: boolean) {
    this.chatWindowActive = active;
    if (active && this.unreadCount > 0) {
      this.unreadCount = 0;
      this.handlers.onUnreadChange?.(0);
    }
    this.broadcastState();
  }

  markAllRead() {
    if (this.unreadCount > 0) {
      this.unreadCount = 0;
      this.handlers.onUnreadChange?.(0);
      this.broadcastState();
    }
  }

  setMyStatus(next: PetLinkPresenceStatus) {
    this.myStatus = next;
    try {
      localStorage.setItem(STATUS_KEY, next);
    } catch {
      // ignore
    }
    void this.sendEphemeralRelay({ kind: "status", status: next });
    this.broadcastState();
  }

  notifyTyping(active: boolean) {
    if (this.status !== "connected") return;
    if (active) {
      const now = Date.now();
      if (now - this.lastTypingSentMs >= 1800) {
        this.lastTypingSentMs = now;
        void this.sendEphemeralRelay({ kind: "typing", active: true });
      }
      if (this.typingStopTimer !== null) window.clearTimeout(this.typingStopTimer);
      this.typingStopTimer = window.setTimeout(() => {
        this.typingStopTimer = null;
        void this.sendEphemeralRelay({ kind: "typing", active: false });
      }, 3200);
    } else {
      if (this.typingStopTimer !== null) {
        window.clearTimeout(this.typingStopTimer);
        this.typingStopTimer = null;
      }
      this.lastTypingSentMs = 0;
      void this.sendEphemeralRelay({ kind: "typing", active: false });
    }
  }

  private broadcastState() {
    this.channel?.postMessage({ type: "state", snapshot: this.getSnapshot() });
  }

  applyConfig(next: PetLinkConfig) {
    const prev = this.config;
    this.config = next;

    if (!next.enabled) {
      this.disconnect(false);
      return;
    }

    const connChanged =
      !prev ||
      prev.enabled !== next.enabled ||
      prev.serverUrl !== next.serverUrl ||
      prev.roomCode !== next.roomCode ||
      prev.e2ee !== next.e2ee;

    if (connChanged) {
      if (next.roomCode.trim()) {
        this.connect();
      } else {
        this.disconnect(true);
      }
    } else if (
      this.status === "connected" &&
      (prev.name !== next.name || prev.skin !== next.skin || prev.eyeColor !== next.eyeColor)
    ) {
      void this.sendJoin();
    }
  }

  connect() {
    const cfg = this.config;
    if (!cfg || !cfg.enabled) {
      this.status = "disabled";
      this.broadcastState();
      return;
    }
    const url = cfg.serverUrl.trim();
    const room = cfg.roomCode.trim();
    if (!room) {
      this.status = "error";
      this.errorText = t("Укажи код комнаты");
      this.broadcastState();
      return;
    }
    if (!(url.startsWith("ws://") || url.startsWith("wss://"))) {
      this.status = "error";
      this.errorText = t("URL должен начинаться с ws:// или wss://");
      this.broadcastState();
      return;
    }

    this.teardownSocket();
    this.status = "connecting";
    this.errorText = null;
    this.broadcastState();

    void (async () => {
      const roomTag = cfg.e2ee ? await deriveRoomId(room) : normalizeCode(room);
      await lanStart(roomTag.slice(0, 16), this.peerId, cfg.name || "Dots");
    })();

    try {
      const ws = new WebSocket(url);
      this.ws = ws;
      ws.onopen = () => {
        if (this.ws !== ws) return;
        void this.sendJoin();
        this.startPing();
      };
      ws.onmessage = (ev) => {
        if (this.ws !== ws) return;
        void this.handleMessage(String(ev.data));
      };
      ws.onerror = () => {
        if (this.ws !== ws) return;
        this.status = "disconnected";
        this.peers = [];
        this.broadcastState();
      };
      ws.onclose = () => {
        if (this.ws !== ws) return;
        this.teardownSocket();
        this.peers = [];
        this.status = cfg.enabled ? "disconnected" : "disabled";
        this.broadcastState();
        this.scheduleReconnect();
      };
    } catch {
      this.status = "error";
      this.errorText = t("Не удалось открыть WebSocket");
      this.broadcastState();
      this.scheduleReconnect();
    }
  }

  disconnect(keepEnabled: boolean) {
    if (this.reconnectTimer !== null) {
      window.clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    this.reconnectAttempt = 0;
    this.teardownSocket();
    void lanStop();
    this.peers = [];
    this.lanPeers = [];
    this.selectedTargetPeerId = null;
    this.errorText = null;
    this.status = keepEnabled && this.config?.enabled ? "disconnected" : "disabled";
    this.broadcastState();
  }

  destroy() {
    this.disconnect(false);
    this.unlistenLanPeers?.();
    this.unlistenLanPeers = null;
    this.unlistenLanIncoming?.();
    this.unlistenLanIncoming = null;
    this.channel?.close();
    this.channel = null;
  }

  private teardownSocket() {
    if (this.pingTimer !== null) {
      window.clearInterval(this.pingTimer);
      this.pingTimer = null;
    }
    if (this.ws) {
      const old = this.ws;
      this.ws = null;
      try {
        old.close(1000);
      } catch {
        // ignore
      }
    }
  }

  private scheduleReconnect() {
    if (!this.config?.enabled || !this.config.roomCode.trim()) return;
    if (this.reconnectTimer !== null) window.clearTimeout(this.reconnectTimer);
    this.reconnectAttempt = Math.min(this.reconnectAttempt + 1, 5);
    const delays = [1500, 3000, 5000, 8000, 12000];
    const delay = delays[Math.min(this.reconnectAttempt - 1, delays.length - 1)];
    this.reconnectTimer = window.setTimeout(() => {
      this.reconnectTimer = null;
      if (this.config?.enabled) this.connect();
    }, delay);
  }

  private startPing() {
    if (this.pingTimer !== null) window.clearInterval(this.pingTimer);
    this.pingTimer = window.setInterval(() => {
      if (this.ws?.readyState === WebSocket.OPEN) {
        this.ws.send(JSON.stringify({ type: "ping" }));
      }
    }, 22000);
  }

  private async sendJoin() {
    const cfg = this.config;
    if (!cfg || !this.ws || this.ws.readyState !== WebSocket.OPEN) return;
    const room = cfg.e2ee ? await deriveRoomId(cfg.roomCode) : normalizeCode(cfg.roomCode);
    this.ws.send(
      JSON.stringify({
        type: "join",
        room,
        peerId: this.peerId,
        name: cfg.name || "Dots",
        skin: cfg.skin,
        eyeColor: cfg.eyeColor,
        platform: "windows",
      })
    );
  }

  private async handleMessage(raw: string) {
    let msg: Record<string, unknown>;
    try {
      msg = JSON.parse(raw) as Record<string, unknown>;
    } catch {
      return;
    }

    if (msg.type === "joined") {
      this.reconnectAttempt = 0;
      this.status = "connected";
      this.errorText = null;
      void this.sendEphemeralRelay({ kind: "status", status: this.myStatus });
      this.broadcastState();
    } else if (msg.type === "peers" && Array.isArray(msg.peers)) {
      const prevIds = new Set(this.peers.map((p) => p.peerId));
      this.peers = msg.peers as PetLinkPeer[];
      if (this.peers.some((p) => !prevIds.has(p.peerId))) {
        void this.sendEphemeralRelay({ kind: "status", status: this.myStatus });
      }
      this.broadcastState();
    } else if (msg.type === "error") {
      this.status = "error";
      this.errorText = String(msg.code ?? "error");
      this.broadcastState();
    } else if (msg.type === "relay") {
      await this.handleRelay(msg);
    }
  }

  private markSeen(id: string): boolean {
    if (this.seenIds.includes(id)) return false;
    this.seenIds.push(id);
    if (this.seenIds.length > 120) this.seenIds.splice(0, this.seenIds.length - 120);
    return true;
  }

  private async handleRelay(env: Record<string, unknown>, viaLan = false) {
    const cfg = this.config;
    if (!cfg) return;
    const id = String(env.id ?? crypto.randomUUID());
    const fromPeerId = String(env.fromPeerId ?? "");
    if (fromPeerId === this.peerId) return;
    const rawToPeer = typeof env.toPeerId === "string" ? env.toPeerId.trim() : "";
    if (rawToPeer && rawToPeer !== this.peerId) return;
    const isDirect = rawToPeer === this.peerId;
    const fromName = String(env.fromName ?? t("Питомец"));
    const fromPlatform = String(env.fromPlatform ?? "unknown");
    const at = typeof env.at === "number" ? env.at : Date.now() / 1000;
    const encrypted = Boolean(env.encrypted);
    const transport: "lan" | "relay" = viaLan ? "lan" : "relay";

    const body = encrypted
      ? typeof env.payload === "string"
        ? await decryptPayload(cfg.roomCode, env.payload)
        : null
      : (env.payload as Record<string, unknown> | null);

    if (!body || typeof body.kind !== "string") return;
    if (body.kind !== "typing" && body.kind !== "status") {
      if (!this.markSeen(id)) return;
    }
    const senderLabel = isDirect ? `${fromName} · ${t("лично")}` : fromName;

    if (body.kind === "reaction") {
      const effect = String(body.effect ?? "wink");
      const caption = typeof body.caption === "string" && body.caption.trim() ? body.caption.trim() : null;
      const reactionMeta = PET_LINK_REACTIONS.find((r) => r.effect === effect);
      if (!this.chatWindowActive) {
        this.unreadCount += 1;
        this.handlers.onUnreadChange?.(this.unreadCount);
      }
      this.record({
        id,
        direction: "in",
        kind: "reaction",
        senderName: fromName,
        senderPlatform: fromPlatform,
        text: caption ?? reactionMeta?.title ?? effect,
        effect,
        at,
        toPeerId: isDirect ? this.peerId : null,
        toName: isDirect ? cfg.name || "Dots" : null,
        transport,
      });
      this.handlers.onReaction(fromPeerId, senderLabel, isDirect, effect, caption);
    } else if (body.kind === "card") {
      const text = typeof body.text === "string" ? body.text.trim() : "";
      if (!text) return;
      const title = typeof body.title === "string" && body.title.trim() ? body.title.trim() : null;
      const style = (["note", "praise", "reminder", "important"].includes(String(body.style))
        ? body.style
        : "note") as CardStyle;
      const speak = typeof body.speak === "boolean" ? body.speak : null;
      if (!this.chatWindowActive) {
        this.unreadCount += 1;
        this.handlers.onUnreadChange?.(this.unreadCount);
      }
      if (fromPeerId) delete this.typingPeers[fromPeerId];
      this.record({
        id,
        direction: "in",
        kind: "card",
        senderName: fromName,
        senderPlatform: fromPlatform,
        text,
        title,
        style,
        at,
        toPeerId: isDirect ? this.peerId : null,
        toName: isDirect ? cfg.name || "Dots" : null,
        transport,
      });
      this.handlers.onCard(fromPeerId, senderLabel, isDirect, title, text, style, speak);
    } else if (body.kind === "chat") {
      const text = typeof body.text === "string" ? body.text.trim() : "";
      if (!text) return;
      if (!this.chatWindowActive) {
        this.unreadCount += 1;
        this.handlers.onUnreadChange?.(this.unreadCount);
      }
      if (fromPeerId) delete this.typingPeers[fromPeerId];
      this.record({
        id,
        direction: "in",
        kind: "chat",
        senderName: fromName,
        senderPlatform: fromPlatform,
        text,
        at,
        toPeerId: isDirect ? this.peerId : null,
        toName: isDirect ? cfg.name || "Dots" : null,
        transport,
      });
      this.handlers.onChat(fromPeerId, senderLabel, isDirect, text);
    } else if (body.kind === "image") {
      const b64 = typeof body.imageBase64 === "string" ? body.imageBase64 : "";
      if (!b64) return;
      const caption = typeof body.caption === "string" && body.caption.trim() ? body.caption.trim() : null;
      const imgFileName = `image-${Math.floor(at)}.jpg`;
      const savedPath = await saveReceivedFile(imgFileName, b64, cfg.downloadDir || null);
      if (!this.chatWindowActive) {
        this.unreadCount += 1;
        this.handlers.onUnreadChange?.(this.unreadCount);
      }
      if (fromPeerId) delete this.typingPeers[fromPeerId];
      this.record({
        id,
        direction: "in",
        kind: "image",
        senderName: fromName,
        senderPlatform: fromPlatform,
        text: caption ?? t("Картинка"),
        imageBase64: b64,
        fileName: imgFileName,
        savedFilePath: savedPath,
        at,
        toPeerId: isDirect ? this.peerId : null,
        toName: isDirect ? cfg.name || "Dots" : null,
        transport,
      });
      this.handlers.onImage?.(fromPeerId, senderLabel, b64, caption, isDirect);
    } else if (body.kind === "file") {
      const b64 = typeof body.fileBase64 === "string" ? body.fileBase64 : "";
      const fileName = typeof body.fileName === "string" && body.fileName.trim() ? body.fileName.trim() : "file.bin";
      const fileSize = typeof body.fileSize === "number" ? body.fileSize : Math.floor((b64.length * 3) / 4);
      if (!b64) return;
      const savedPath = await saveReceivedFile(fileName, b64, cfg.downloadDir || null);
      if (!this.chatWindowActive) {
        this.unreadCount += 1;
        this.handlers.onUnreadChange?.(this.unreadCount);
      }
      if (fromPeerId) delete this.typingPeers[fromPeerId];
      this.record({
        id,
        direction: "in",
        kind: "file",
        senderName: fromName,
        senderPlatform: fromPlatform,
        text: fileName,
        fileName,
        fileSize,
        savedFilePath: savedPath,
        at,
        toPeerId: isDirect ? this.peerId : null,
        toName: isDirect ? cfg.name || "Dots" : null,
        transport,
      });
      this.handlers.onFile?.(fromPeerId, senderLabel, fileName, savedPath, fileSize, isDirect);
    } else if (body.kind === "file_start" || body.kind === "file_chunk" || body.kind === "file_end") {
      const kind = body.kind;
      const bodyCopy = { ...body };
      this.streamRxQueue = this.streamRxQueue
        .then(() =>
          this.handleStreamBody(kind, bodyCopy, fromPeerId, fromName, fromPlatform, senderLabel, isDirect, transport, at)
        )
        .catch(() => {});
    } else if (body.kind === "typing") {
      const active = Boolean(body.active);
      const key = fromPeerId || fromName;
      if (this.typingTimers[key]) {
        window.clearTimeout(this.typingTimers[key]);
        delete this.typingTimers[key];
      }
      if (active) {
        this.typingPeers[key] = fromName;
        this.typingTimers[key] = window.setTimeout(() => {
          delete this.typingPeers[key];
          delete this.typingTimers[key];
          this.broadcastState();
        }, 4500);
      } else {
        delete this.typingPeers[key];
      }
      this.broadcastState();
      this.handlers.onPeerTyping?.(fromName, active);
    } else if (body.kind === "status") {
      const st = String(body.status ?? "");
      if (fromPeerId && (st === "free" || st === "busy" || st === "call" || st === "coffee")) {
        this.peerStatuses[fromPeerId] = st;
        this.broadcastState();
      }
    }
  }

  private resolveTarget(overridePeerId?: string | null): { peerId: string | null; name: string | null } {
    const tid = overridePeerId ?? this.selectedTargetPeerId;
    if (!tid) return { peerId: null, name: null };
    const found = this.getOtherPeers().find((p) => p.peerId === tid);
    return { peerId: tid, name: found?.name ?? null };
  }

  private parseMentionTarget(text: string): { peer: PetLinkPeer; cleaned: string } | null {
    if (!text.startsWith("@")) return null;
    const rest = text.slice(1);
    const peers = [...this.getOtherPeers()].sort((a, b) => b.name.length - a.name.length);
    for (const peer of peers) {
      if (!peer.name) continue;
      if (rest.toLowerCase().startsWith(peer.name.toLowerCase())) {
        const after = rest.slice(peer.name.length);
        if (after.length > 0 && (after[0] === " " || after[0] === "," || after[0] === ":")) {
          const cleaned = after.replace(/^[\s,:]+/, "").trim();
          if (cleaned) return { peer, cleaned };
        }
      }
    }
    return null;
  }

  private hasLanPeer(peerId: string): boolean {
    return this.lanPeers.some((p) => p.peerId === peerId);
  }

  private async makeEnvelope(id: string, at: number, body: Record<string, unknown>, toPeerId: string | null) {
    const cfg = this.config;
    if (!cfg) return null;
    const payload = cfg.e2ee ? await encryptPayload(cfg.roomCode, body) : body;
    const env: Record<string, unknown> = {
      type: "relay",
      id,
      fromPeerId: this.peerId,
      fromName: cfg.name || "Dots",
      fromPlatform: "windows",
      at,
      encrypted: cfg.e2ee,
      payload,
    };
    if (toPeerId) env.toPeerId = toPeerId;
    return env;
  }

  private async sendEphemeralRelay(body: Record<string, unknown>) {
    if (!this.canSendNow()) return;
    const env = await this.makeEnvelope(crypto.randomUUID().toLowerCase(), Date.now() / 1000, body, this.selectedTargetPeerId);
    if (!env) return;
    if (this.ws && this.ws.readyState === WebSocket.OPEN) {
      this.ws.send(JSON.stringify(env));
    }
  }

  private async sendRelay(body: Record<string, unknown>, message: PetLinkMessage, toPeerId: string | null) {
    if (!this.canSendNow()) return;
    const env = await this.makeEnvelope(message.id, message.at, body, toPeerId);
    if (!env) return;
    const envJson = JSON.stringify(env);

    if (toPeerId) {
      if (this.hasLanPeer(toPeerId)) {
        const ok = await lanSend(toPeerId, envJson);
        if (ok) {
          this.record({ ...message, transport: "lan" });
          return;
        }
      }
      if (this.ws && this.ws.readyState === WebSocket.OPEN) {
        this.ws.send(envJson);
        this.record({ ...message, transport: "relay" });
      }
      return;
    }

    let usedLan = false;
    const lanIds = new Set(this.lanPeers.map((p) => p.peerId));
    for (const lp of this.lanPeers) {
      const ok = await lanSend(lp.peerId, envJson);
      if (ok) usedLan = true;
    }
    const nonLanPeers = this.peers.filter((p) => p.peerId !== this.peerId && !lanIds.has(p.peerId));
    if (this.ws && this.ws.readyState === WebSocket.OPEN && (!usedLan || nonLanPeers.length > 0)) {
      this.ws.send(envJson);
    }
    this.record({ ...message, transport: usedLan && nonLanPeers.length === 0 ? "lan" : "relay" });
  }

  async sendReaction(effect: string, caption: string | null, toPeerId?: string | null) {
    const clean = caption?.trim() ? caption.trim().slice(0, 500) : null;
    const meta = PET_LINK_REACTIONS.find((r) => r.effect === effect);
    const target = this.resolveTarget(toPeerId);
    const body: Record<string, unknown> = { kind: "reaction", effect, ...(clean ? { caption: clean } : {}) };
    await this.sendRelay(
      body,
      {
        id: crypto.randomUUID().toLowerCase(),
        direction: "out",
        kind: "reaction",
        senderName: this.config?.name || "Dots",
        senderPlatform: "windows",
        text: clean ?? meta?.title ?? effect,
        effect,
        at: Date.now() / 1000,
        toPeerId: target.peerId,
        toName: target.name,
      },
      target.peerId
    );
  }

  async sendCard(title: string | null, text: string, style: CardStyle, speak: boolean, toPeerId?: string | null) {
    const cleanText = text.trim().slice(0, 4000);
    if (!cleanText) return;
    const cleanTitle = title?.trim() ? title.trim().slice(0, 120) : null;
    const target = this.resolveTarget(toPeerId);
    const body: Record<string, unknown> = {
      kind: "card",
      text: cleanText,
      style,
      speak,
      ...(cleanTitle ? { title: cleanTitle } : {}),
    };
    await this.sendRelay(
      body,
      {
        id: crypto.randomUUID().toLowerCase(),
        direction: "out",
        kind: "card",
        senderName: this.config?.name || "Dots",
        senderPlatform: "windows",
        text: cleanText,
        title: cleanTitle,
        style,
        at: Date.now() / 1000,
        toPeerId: target.peerId,
        toName: target.name,
      },
      target.peerId
    );
  }

  async sendChat(text: string, toPeerId?: string | null) {
    const cleanRaw = text.trim();
    if (!cleanRaw) return;
    let target = this.resolveTarget(toPeerId);
    let effectiveText = cleanRaw;
    if (!toPeerId) {
      const mention = this.parseMentionTarget(cleanRaw);
      if (mention) {
        target = { peerId: mention.peer.peerId, name: mention.peer.name };
        effectiveText = mention.cleaned;
      }
    }
    const clipped = effectiveText.slice(0, 16000);
    await this.sendRelay(
      { kind: "chat", text: clipped },
      {
        id: crypto.randomUUID().toLowerCase(),
        direction: "out",
        kind: "chat",
        senderName: this.config?.name || "Dots",
        senderPlatform: "windows",
        text: clipped,
        at: Date.now() / 1000,
        toPeerId: target.peerId,
        toName: target.name,
      },
      target.peerId
    );
  }

  async sendImage(base64: string, caption: string | null = null, toPeerId?: string | null): Promise<boolean> {
    if (!base64 || !this.canSendNow()) return false;
    const target = this.resolveTarget(toPeerId);
    const cleanCaption = caption?.trim() ? caption.trim().slice(0, 1000) : null;
    const body: Record<string, unknown> = {
      kind: "image",
      imageBase64: base64,
      ...(cleanCaption ? { caption: cleanCaption } : {}),
    };
    await this.sendRelay(
      body,
      {
        id: crypto.randomUUID().toLowerCase(),
        direction: "out",
        kind: "image",
        senderName: this.config?.name || "Dots",
        senderPlatform: "windows",
        text: cleanCaption ?? t("Картинка"),
        imageBase64: base64,
        at: Date.now() / 1000,
        toPeerId: target.peerId,
        toName: target.name,
      },
      target.peerId
    );
    return true;
  }

  private async handleStreamBody(
    kind: string,
    body: Record<string, unknown>,
    fromPeerId: string,
    fromName: string,
    fromPlatform: string,
    senderLabel: string,
    isDirect: boolean,
    transport: "lan" | "relay",
    at: number
  ) {
    const cfg = this.config;
    if (!cfg) return;
    const transferId = typeof body.transferId === "string" ? body.transferId : "";
    if (!transferId) return;

    if (kind === "file_start") {
      if (this.incomingStreamMeta[transferId]) return;
      const fileName = typeof body.fileName === "string" && body.fileName.trim() ? body.fileName.trim() : "file.bin";
      const totalBytes = typeof body.fileSize === "number" ? body.fileSize : 0;
      try {
        await streamOpenWrite(transferId, fileName, cfg.downloadDir || null);
        this.incomingStreamMeta[transferId] = {
          fileName,
          totalBytes,
          receivedBytes: 0,
          fromName,
          fromPlatform,
          isDirect,
          transport,
        };
        this.upsertTransfer({
          id: transferId,
          direction: "in",
          fileName,
          totalBytes,
          transferredBytes: 0,
          peerName: fromName,
        });
      } catch {
        // ignore
      }
    } else if (kind === "file_chunk") {
      const b64 = typeof body.data === "string" ? body.data : "";
      const meta = this.incomingStreamMeta[transferId];
      if (!meta || !b64) return;
      try {
        const written = await streamWriteChunk(transferId, b64);
        meta.receivedBytes += written;
        this.updateTransferProgress(transferId, meta.receivedBytes);
      } catch {
        delete this.incomingStreamMeta[transferId];
        this.removeTransfer(transferId);
      }
    } else if (kind === "file_end") {
      const meta = this.incomingStreamMeta[transferId];
      if (!meta) return;
      delete this.incomingStreamMeta[transferId];
      this.removeTransfer(transferId);
      try {
        const savedPath = await streamFinishWrite(transferId);
        const finalSize = meta.receivedBytes || meta.totalBytes;
        if (!this.chatWindowActive) {
          this.unreadCount += 1;
          this.handlers.onUnreadChange?.(this.unreadCount);
        }
        if (fromPeerId) delete this.typingPeers[fromPeerId];
        this.record({
          id: transferId,
          direction: "in",
          kind: "file",
          senderName: meta.fromName,
          senderPlatform: meta.fromPlatform,
          text: meta.fileName,
          fileName: meta.fileName,
          fileSize: finalSize,
          savedFilePath: savedPath,
          at,
          toPeerId: meta.isDirect ? this.peerId : null,
          toName: meta.isDirect ? cfg.name || "Dots" : null,
          transport: meta.transport,
        });
        this.handlers.onFile?.(fromPeerId, senderLabel, meta.fileName, savedPath, finalSize, meta.isDirect);
      } catch {
        // ignore
      }
    }
  }

  private upsertTransfer(item: ActiveFileTransfer) {
    const idx = this.activeTransfers.findIndex((t) => t.id === item.id);
    if (idx >= 0) this.activeTransfers[idx] = item;
    else this.activeTransfers.push(item);
    this.broadcastState();
  }

  private updateTransferProgress(id: string, bytes: number) {
    const idx = this.activeTransfers.findIndex((t) => t.id === id);
    if (idx >= 0) {
      this.activeTransfers[idx] = { ...this.activeTransfers[idx], transferredBytes: bytes };
      this.broadcastState();
    }
  }

  private removeTransfer(id: string) {
    this.activeTransfers = this.activeTransfers.filter((t) => t.id !== id);
    this.broadcastState();
  }

  private async sendStreamPacket(body: Record<string, unknown>, toPeerId: string | null): Promise<boolean> {
    if (!this.canSendNow()) return false;
    const env = await this.makeEnvelope(crypto.randomUUID().toLowerCase(), Date.now() / 1000, body, toPeerId);
    if (!env) return false;
    env.stream = true;
    const envJson = JSON.stringify(env);

    if (toPeerId) {
      if (this.hasLanPeer(toPeerId)) {
        if (await lanSend(toPeerId, envJson)) return true;
      }
      if (this.ws && this.ws.readyState === WebSocket.OPEN) {
        this.ws.send(envJson);
        return true;
      }
      return false;
    }

    let usedLan = false;
    const lanIds = new Set(this.lanPeers.map((p) => p.peerId));
    for (const lp of this.lanPeers) {
      if (await lanSend(lp.peerId, envJson)) usedLan = true;
    }
    const nonLanPeers = this.peers.filter((p) => p.peerId !== this.peerId && !lanIds.has(p.peerId));
    if (this.ws && this.ws.readyState === WebSocket.OPEN) {
      if (!usedLan) {
        this.ws.send(envJson);
        return true;
      }
      if (nonLanPeers.length > 0) {
        for (const peer of nonLanPeers) {
          this.ws.send(JSON.stringify({ ...env, toPeerId: peer.peerId }));
        }
        return true;
      }
    }
    return usedLan;
  }

  async sendFilePath(path: string, toPeerId?: string | null): Promise<{ ok: boolean; fileName?: string; error?: string }> {
    if (!path || !this.canSendNow()) {
      return { ok: false, error: t("Нет подключения к Pet Link") };
    }
    const target = this.resolveTarget(toPeerId);
    const transferId = crypto.randomUUID().toLowerCase();
    const chunkSize = 512 * 1024;
    let streamId: string | null = null;

    try {
      const info = await streamOpenRead(path);
      streamId = info.streamId;
      const totalChunks = Math.max(1, Math.ceil(info.fileSize / chunkSize));
      this.upsertTransfer({
        id: transferId,
        direction: "out",
        fileName: info.fileName,
        totalBytes: info.fileSize,
        transferredBytes: 0,
        peerName: target.name ?? t("Все"),
      });

      const startOk = await this.sendStreamPacket(
        {
          kind: "file_start",
          transferId,
          fileName: info.fileName,
          fileSize: info.fileSize,
          totalChunks,
        },
        target.peerId
      );
      if (!startOk) throw new Error(t("Обрыв связи при старте передачи"));

      let seq = 0;
      let sentBytes = 0;
      while (true) {
        const b64 = await streamReadChunk(streamId, chunkSize);
        if (!b64) break;
        const ok = await this.sendStreamPacket(
          { kind: "file_chunk", transferId, seq, data: b64 },
          target.peerId
        );
        if (!ok) throw new Error(t(`Обрыв связи на чанке ${seq}`, `Connection dropped at chunk ${seq}`));
        sentBytes += Math.floor((b64.length * 3) / 4);
        seq += 1;
        this.updateTransferProgress(transferId, Math.min(info.fileSize, sentBytes));
      }
      streamId = null;

      await this.sendStreamPacket(
        { kind: "file_end", transferId, fileName: info.fileName, fileSize: info.fileSize },
        target.peerId
      );

      this.removeTransfer(transferId);
      const lanIds = new Set(this.lanPeers.map((p) => p.peerId));
      const isPureLan = target.peerId
        ? lanIds.has(target.peerId)
        : this.lanPeers.length > 0 && this.peers.filter((p) => p.peerId !== this.peerId && !lanIds.has(p.peerId)).length === 0;
      this.record({
        id: transferId,
        direction: "out",
        kind: "file",
        senderName: this.config?.name || "Dots",
        senderPlatform: "windows",
        text: info.fileName,
        fileName: info.fileName,
        fileSize: info.fileSize,
        savedFilePath: path,
        at: Date.now() / 1000,
        toPeerId: target.peerId,
        toName: target.name,
        transport: isPureLan ? "lan" : "relay",
      });
      return { ok: true, fileName: info.fileName };
    } catch (e) {
      if (streamId) await streamCloseRead(streamId);
      this.removeTransfer(transferId);
      return { ok: false, error: e instanceof Error ? e.message : String(e) };
    }
  }

  async sendTextAsFile(text: string, toPeerId?: string | null): Promise<{ ok: boolean; fileName?: string; error?: string }> {
    if (!text || !this.canSendNow()) {
      return { ok: false, error: t("Нет подключения к Pet Link") };
    }
    const target = this.resolveTarget(toPeerId);
    const transferId = crypto.randomUUID().toLowerCase();
    const bytes = new TextEncoder().encode(text);
    const totalBytes = bytes.length;
    const chunkSize = 512 * 1024;
    const totalChunks = Math.max(1, Math.ceil(totalBytes / chunkSize));
    const now = new Date();
    const pad = (n: number) => String(n).padStart(2, "0");
    const fileName = `text-${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}-${pad(now.getHours())}${pad(now.getMinutes())}${pad(now.getSeconds())}.txt`;

    try {
      this.upsertTransfer({
        id: transferId,
        direction: "out",
        fileName,
        totalBytes,
        transferredBytes: 0,
        peerName: target.name ?? t("Все"),
      });

      const startOk = await this.sendStreamPacket(
        {
          kind: "file_start",
          transferId,
          fileName,
          fileSize: totalBytes,
          totalChunks,
        },
        target.peerId
      );
      if (!startOk) throw new Error(t("Обрыв связи при старте передачи"));

      let seq = 0;
      for (let offset = 0; offset < totalBytes; offset += chunkSize) {
        const slice = bytes.subarray(offset, Math.min(offset + chunkSize, totalBytes));
        const b64 = bytesToBase64(slice);
        const ok = await this.sendStreamPacket(
          { kind: "file_chunk", transferId, seq, data: b64 },
          target.peerId
        );
        if (!ok) throw new Error(t(`Обрыв связи на чанке ${seq}`, `Connection dropped at chunk ${seq}`));
        seq += 1;
        this.updateTransferProgress(transferId, Math.min(totalBytes, offset + slice.length));
      }

      await this.sendStreamPacket(
        { kind: "file_end", transferId, fileName, fileSize: totalBytes },
        target.peerId
      );

      this.removeTransfer(transferId);
      const lanIds = new Set(this.lanPeers.map((p) => p.peerId));
      const isPureLan = target.peerId
        ? lanIds.has(target.peerId)
        : this.lanPeers.length > 0 && this.peers.filter((p) => p.peerId !== this.peerId && !lanIds.has(p.peerId)).length === 0;
      this.record({
        id: transferId,
        direction: "out",
        kind: "file",
        senderName: this.config?.name || "Dots",
        senderPlatform: "windows",
        text: fileName,
        fileName,
        fileSize: totalBytes,
        at: Date.now() / 1000,
        toPeerId: target.peerId,
        toName: target.name,
        transport: isPureLan ? "lan" : "relay",
      });
      return { ok: true, fileName };
    } catch (e) {
      this.removeTransfer(transferId);
      return { ok: false, error: e instanceof Error ? e.message : String(e) };
    }
  }

  private record(msg: PetLinkMessage) {
    this.messages = [...this.messages, msg].slice(-40);
    saveHistory(this.messages);
    this.broadcastState();
  }
}

/**
 * Lightweight client proxy used inside ControlCenter / PetChat / Shelf windows.
 */
export function createPetLinkBridgeClient(onSnapshot: (snap: PetLinkSnapshot) => void) {
  const ch = typeof BroadcastChannel !== "undefined" ? new BroadcastChannel(CHANNEL_NAME) : null;
  if (ch) {
    ch.onmessage = (ev) => {
      const data = ev.data as { type?: string; snapshot?: PetLinkSnapshot };
      if (data?.type === "state" && data.snapshot) {
        onSnapshot(data.snapshot);
      }
    };
    ch.postMessage({ cmd: "getState" });
  }
  return {
    requestState: () => ch?.postMessage({ cmd: "getState" }),
    connect: () => ch?.postMessage({ cmd: "connect" }),
    disconnect: () => ch?.postMessage({ cmd: "disconnect" }),
    setTargetPeer: (peerId: string | null) => ch?.postMessage({ cmd: "setTargetPeer", peerId }),
    sendReaction: (effect: string, caption: string | null) =>
      ch?.postMessage({ cmd: "sendReaction", effect, caption }),
    sendCard: (title: string | null, text: string, style: CardStyle, speak: boolean) =>
      ch?.postMessage({ cmd: "sendCard", title, text, style, speak }),
    sendChat: (text: string, toPeerId?: string | null) =>
      ch?.postMessage({ cmd: "sendChat", text, toPeerId }),
    sendImage: (base64: string, caption: string | null = null, toPeerId?: string | null) =>
      ch?.postMessage({ cmd: "sendImage", base64, caption, toPeerId }),
    sendFilePath: (path: string, toPeerId?: string | null) =>
      ch?.postMessage({ cmd: "sendFilePath", path, toPeerId }),
    sendTextAsFile: (text: string, toPeerId?: string | null) =>
      ch?.postMessage({ cmd: "sendTextAsFile", text, toPeerId }),
    deleteMessage: (id: string) => ch?.postMessage({ cmd: "deleteMessage", id }),
    notifyTyping: (active: boolean) => ch?.postMessage({ cmd: "notifyTyping", active }),
    setMyStatus: (status: PetLinkPresenceStatus) => ch?.postMessage({ cmd: "setMyStatus", status }),
    setChatWindowActive: (active: boolean) => ch?.postMessage({ cmd: "setChatWindowActive", active }),
    markAllRead: () => ch?.postMessage({ cmd: "markAllRead" }),
    clearHistory: () => ch?.postMessage({ cmd: "clearHistory" }),
    close: () => ch?.close(),
  };
}
