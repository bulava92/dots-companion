import type { CardStyle, PetLinkMessage, PetLinkPeer, PetLinkStatus } from "../types/companion";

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
  messages: PetLinkMessage[];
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
}

export interface PetLinkHandlers {
  onReaction: (fromName: string, effect: string, caption: string | null) => void;
  onCard: (fromName: string, title: string | null, text: string, style: CardStyle, speak: boolean | null) => void;
  onChat: (fromName: string, text: string) => void;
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
  private messages: PetLinkMessage[] = loadHistory();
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
          void this.sendChat(String(msg.text ?? ""));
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
  }

  getSnapshot(): PetLinkSnapshot {
    return {
      status: this.status,
      errorText: this.errorText,
      peers: this.peers,
      messages: this.messages,
      peerId: this.peerId,
      myStatus: this.myStatus,
      peerStatuses: { ...this.peerStatuses },
      typingPeers: { ...this.typingPeers },
      unreadCount: this.unreadCount,
    };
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
      this.errorText = "Укажи код комнаты";
      this.broadcastState();
      return;
    }
    if (!(url.startsWith("ws://") || url.startsWith("wss://"))) {
      this.status = "error";
      this.errorText = "URL должен начинаться с ws:// или wss://";
      this.broadcastState();
      return;
    }

    this.teardownSocket();
    this.status = "connecting";
    this.errorText = null;
    this.broadcastState();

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
      this.errorText = "Не удалось открыть WebSocket";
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
    this.peers = [];
    this.errorText = null;
    this.status = keepEnabled && this.config?.enabled ? "disconnected" : "disabled";
    this.broadcastState();
  }

  destroy() {
    this.disconnect(false);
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

  private async handleRelay(env: Record<string, unknown>) {
    const cfg = this.config;
    if (!cfg) return;
    const id = String(env.id ?? crypto.randomUUID());
    const fromPeerId = String(env.fromPeerId ?? "");
    const fromName = String(env.fromName ?? "Питомец");
    const fromPlatform = String(env.fromPlatform ?? "unknown");
    const at = typeof env.at === "number" ? env.at : Date.now() / 1000;
    const encrypted = Boolean(env.encrypted);

    const body = encrypted
      ? typeof env.payload === "string"
        ? await decryptPayload(cfg.roomCode, env.payload)
        : null
      : (env.payload as Record<string, unknown> | null);

    if (!body || typeof body.kind !== "string") return;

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
      });
      this.handlers.onReaction(fromName, effect, caption);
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
      });
      this.handlers.onCard(fromName, title, text, style, speak);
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
      });
      this.handlers.onChat(fromName, text);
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

  private async sendEphemeralRelay(body: Record<string, unknown>) {
    const cfg = this.config;
    if (!cfg || !this.ws || this.ws.readyState !== WebSocket.OPEN) return;
    const payload = cfg.e2ee ? await encryptPayload(cfg.roomCode, body) : body;
    this.ws.send(
      JSON.stringify({
        type: "relay",
        id: crypto.randomUUID().toLowerCase(),
        at: Date.now() / 1000,
        encrypted: cfg.e2ee,
        payload,
      })
    );
  }

  private async sendRelay(body: Record<string, unknown>, message: PetLinkMessage) {
    const cfg = this.config;
    if (!cfg || !this.ws || this.ws.readyState !== WebSocket.OPEN) return;
    const payload = cfg.e2ee ? await encryptPayload(cfg.roomCode, body) : body;
    this.ws.send(
      JSON.stringify({
        type: "relay",
        id: message.id,
        at: message.at,
        encrypted: cfg.e2ee,
        payload,
      })
    );
    this.record(message);
  }

  async sendReaction(effect: string, caption: string | null) {
    const clean = caption?.trim() ? caption.trim().slice(0, 120) : null;
    const meta = PET_LINK_REACTIONS.find((r) => r.effect === effect);
    const body: Record<string, unknown> = { kind: "reaction", effect, ...(clean ? { caption: clean } : {}) };
    await this.sendRelay(body, {
      id: crypto.randomUUID().toLowerCase(),
      direction: "out",
      kind: "reaction",
      senderName: this.config?.name || "Dots",
      senderPlatform: "windows",
      text: clean ?? meta?.title ?? effect,
      effect,
      at: Date.now() / 1000,
    });
  }

  async sendCard(title: string | null, text: string, style: CardStyle, speak: boolean) {
    const cleanText = text.trim().slice(0, 240);
    if (!cleanText) return;
    const cleanTitle = title?.trim() ? title.trim().slice(0, 48) : null;
    const body: Record<string, unknown> = {
      kind: "card",
      text: cleanText,
      style,
      speak,
      ...(cleanTitle ? { title: cleanTitle } : {}),
    };
    await this.sendRelay(body, {
      id: crypto.randomUUID().toLowerCase(),
      direction: "out",
      kind: "card",
      senderName: this.config?.name || "Dots",
      senderPlatform: "windows",
      text: cleanText,
      title: cleanTitle,
      style,
      at: Date.now() / 1000,
    });
  }

  async sendChat(text: string) {
    const cleanText = text.trim().slice(0, 240);
    if (!cleanText) return;
    await this.sendRelay(
      { kind: "chat", text: cleanText },
      {
        id: crypto.randomUUID().toLowerCase(),
        direction: "out",
        kind: "chat",
        senderName: this.config?.name || "Dots",
        senderPlatform: "windows",
        text: cleanText,
        at: Date.now() / 1000,
      }
    );
  }

  private record(msg: PetLinkMessage) {
    this.messages = [...this.messages, msg].slice(-40);
    saveHistory(this.messages);
    this.broadcastState();
  }
}

/**
 * Lightweight client proxy used inside ControlCenter window.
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
    sendReaction: (effect: string, caption: string | null) =>
      ch?.postMessage({ cmd: "sendReaction", effect, caption }),
    sendCard: (title: string | null, text: string, style: CardStyle, speak: boolean) =>
      ch?.postMessage({ cmd: "sendCard", title, text, style, speak }),
    sendChat: (text: string) => ch?.postMessage({ cmd: "sendChat", text }),
    notifyTyping: (active: boolean) => ch?.postMessage({ cmd: "notifyTyping", active }),
    setMyStatus: (status: PetLinkPresenceStatus) => ch?.postMessage({ cmd: "setMyStatus", status }),
    setChatWindowActive: (active: boolean) => ch?.postMessage({ cmd: "setChatWindowActive", active }),
    markAllRead: () => ch?.postMessage({ cmd: "markAllRead" }),
    clearHistory: () => ch?.postMessage({ cmd: "clearHistory" }),
    close: () => ch?.close(),
  };
}
