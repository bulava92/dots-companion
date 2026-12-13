import type { CardStyle, PetLinkMessage, PetLinkPeer, PetLinkStatus, PetReplyRef } from "../types/companion";
import { isEnglishUi } from "./i18n";
import type { PetLinkRoom } from "./petLinkCrypto";
import { lanProbeCandidates, type LanLocalInfo } from "./tauri";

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
export const CHANNEL_NAME = "dots-pet-link-bridge";

export type PetLinkPresenceStatus = "free" | "busy" | "call" | "coffee";

export const PET_LINK_STATUSES: {
  id: PetLinkPresenceStatus;
  title: string;
  shortTitle: string;
  color: string;
}[] = [
  { id: "free", title: "На связи", shortTitle: "На связи", color: "#4ade80" },
  { id: "busy", title: "В делах", shortTitle: "В делах", color: "#fb923c" },
  { id: "call", title: "На созвоне", shortTitle: "Созвон", color: "#f87171" },
  { id: "coffee", title: "На кофе", shortTitle: "Кофе", color: "#fbbf24" },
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
  rooms?: PetLinkRoom[];
  activeRoomId?: string;
  peersByRoom?: Record<string, PetLinkPeer[]>;
  unreadByRoom?: Record<string, number>;
  joinedRoomIds?: string[];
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

export function buildStatusRelayBody(
  status: PetLinkPresenceStatus,
  isActiveRoom: boolean,
  lanInfo: LanLocalInfo | null
): Record<string, unknown> {
  const body: Record<string, unknown> = { kind: "status", status };
  if (isActiveRoom && lanInfo && lanInfo.port > 0 && lanInfo.addrs.length > 0) {
    body.lanPort = lanInfo.port;
    body.lanAddrs = lanInfo.addrs;
  }
  return body;
}

export function probeLanHintFromBody(
  body: Record<string, unknown>,
  peerId: string,
  name: string,
  platform: string,
  isActiveRoom: boolean
): void {
  if (!isActiveRoom || !peerId) return;
  const port = typeof body.lanPort === "number" ? Math.floor(body.lanPort) : 0;
  const rawAddrs = Array.isArray(body.lanAddrs) ? body.lanAddrs : [];
  const addrs = rawAddrs.filter((a): a is string => typeof a === "string" && a.trim().length > 0);
  if (port > 0 && port <= 65535 && addrs.length > 0) {
    void lanProbeCandidates(peerId, name, platform, addrs, port);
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
    selectRoom: (roomId: string) => ch?.postMessage({ cmd: "selectRoom", roomId }),
    addRoom: (name: string, code: string, isPublic = false, password = "") =>
      ch?.postMessage({ cmd: "addRoom", name, code, isPublic, password }),
    addPublicRoom: () => ch?.postMessage({ cmd: "addPublicRoom" }),
    removeRoom: (roomId: string) => ch?.postMessage({ cmd: "removeRoom", roomId }),
    updateRoomCode: (roomId: string, code: string, password?: string) =>
      ch?.postMessage({ cmd: "updateRoomCode", roomId, code, password }),
    setTargetPeer: (peerId: string | null) => ch?.postMessage({ cmd: "setTargetPeer", peerId }),
    sendReaction: (effect: string, caption: string | null) =>
      ch?.postMessage({ cmd: "sendReaction", effect, caption }),
    sendCard: (title: string | null, text: string, style: CardStyle, speak: boolean) =>
      ch?.postMessage({ cmd: "sendCard", title, text, style, speak }),
    sendChat: (text: string, toPeerId?: string | null, replyTo?: PetReplyRef | null) =>
      ch?.postMessage({ cmd: "sendChat", text, toPeerId, replyTo }),
    sendImage: (base64: string, caption: string | null = null, toPeerId?: string | null) =>
      ch?.postMessage({ cmd: "sendImage", base64, caption, toPeerId }),
    sendFilePath: (path: string, toPeerId?: string | null) =>
      ch?.postMessage({ cmd: "sendFilePath", path, toPeerId }),
    sendTextAsFile: (text: string, toPeerId?: string | null) =>
      ch?.postMessage({ cmd: "sendTextAsFile", text, toPeerId }),
    deleteMessage: (id: string) => ch?.postMessage({ cmd: "deleteMessage", id }),
    toggleMessageReaction: (messageId: string, emoji: string, roomId?: string) =>
      ch?.postMessage({ cmd: "toggleMessageReaction", messageId, emoji, roomId }),
    sendGameAction: (payload: Record<string, unknown>, toPeerId?: string | null) =>
      ch?.postMessage({ cmd: "sendGameAction", payload, toPeerId }),
    notifyTyping: (active: boolean) => ch?.postMessage({ cmd: "notifyTyping", active }),
    setMyStatus: (status: PetLinkPresenceStatus) => ch?.postMessage({ cmd: "setMyStatus", status }),
    setChatWindowActive: (active: boolean) => ch?.postMessage({ cmd: "setChatWindowActive", active }),
    markAllRead: () => ch?.postMessage({ cmd: "markAllRead" }),
    clearHistory: () => ch?.postMessage({ cmd: "clearHistory" }),
    close: () => ch?.close(),
  };
}
