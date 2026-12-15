import type { CardStyle, PetLinkMessage, PetLinkPeer, PetLinkStatus, PetReplyRef } from "../types/companion";
import { t } from "./i18n";
import { formatSharedPetPreview } from "./customPetShare";
import {
  buildStatusRelayBody, CHANNEL_NAME, formatByteCount, PET_LINK_REACTIONS, probeLanHintFromBody,
  type ActiveFileTransfer, type PetLinkConfig, type PetLinkHandlers, type PetLinkPresenceStatus, type PetLinkSnapshot,
} from "./petLinkBridge";
import {
  decryptPayload,
  deriveRoomId,
  generateInviteCode,
  getOrCreatePeerId,
  hydratePetLinkStorageFromDisk,
  isInsecureRemoteURL,
  isWeakCode,
  loadRoomHistories,
  loadSavedRooms,
  makePublicRoom,
  normalizeCode,
  parseMentionTarget,
  PUBLIC_AUTO_FILE_LIMIT_BYTES,
  PUBLIC_ROOM_CODE,
  saveRoomHistories,
  saveRooms,
  type PetLinkRoom,
} from "./petLinkCrypto";
import {
  applyMessageReaction,
  buildSignedRelayEnvelope,
  deliverRelayEnvelope,
  deliverStreamPacket,
  mergePeersList,
  QUICK_REACTION_EMOJIS,
  updateTransferItemProgress,
  upsertTransferItem,
} from "./petLinkReactions";
import { dispatchGameAction, type GameDispatchContext } from "./petChatGames";
import { streamSendFilePath, streamSendTextAsFile, type StreamSendContext } from "./petLinkStreams";
import {
  lanPruneHinted, lanSend, lanStart, lanStop, type LanLocalInfo, type LanPeerInfo,
  listenLanIncoming, listenLanPeers, saveReceivedFile, streamFinishWrite, streamOpenWrite, streamWriteChunk,
} from "./tauri";

export * from "./petLinkBridge";
export {
  generateInviteCode,
  isInsecureRemoteURL,
  isWeakCode,
  PUBLIC_ROOM_CODE,
  QUICK_REACTION_EMOJIS,
  type PetLinkRoom,
};

const STATUS_KEY = "dots-pet-link-presence-status";

export class PetLinkHost {
  readonly peerId = getOrCreatePeerId();
  private ws: WebSocket | null = null;
  private config: PetLinkConfig | null = null;
  private handlers: PetLinkHandlers;
  private status: PetLinkStatus = "disabled";
  private errorText: string | null = null;
  private rooms: PetLinkRoom[] = [];
  private activeRoomId = "default-room";
  private roomsInitialized = false;
  private wireToLocalRoom = new Map<string, string>();
  private joinedRoomIds = new Set<string>();
  private peersByRoom: Record<string, PetLinkPeer[]> = {};
  private peers: PetLinkPeer[] = [];
  private lanPeers: LanPeerInfo[] = [];
  private localLanInfo: LanLocalInfo | null = null;
  private selectedTargetPeerId: string | null = null;
  private seenIds: string[] = [];
  private unlistenLanPeers: (() => void) | null = null;
  private unlistenLanIncoming: (() => void) | null = null;
  private messagesByRoom: Record<string, PetLinkMessage[]> = {};
  private messages: PetLinkMessage[] = [];
  private activeTransfers: ActiveFileTransfer[] = [];
  private streamRxQueue: Promise<void> = Promise.resolve();
  private incomingStreamMeta: Record<
    string,
    {
      fileName: string;
      totalBytes: number;
      receivedBytes: number;
      fromName: string;
      fromPlatform: string;
      isDirect: boolean;
      transport: "lan" | "relay";
      roomId: string;
      isPublicRoom: boolean;
    }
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
  private peerStatusesByRoom: Record<string, Record<string, PetLinkPresenceStatus>> = {};
  private peerStatuses: Record<string, PetLinkPresenceStatus> = {};
  private typingPeersByRoom: Record<string, Record<string, string>> = {};
  private typingPeers: Record<string, string> = {};
  private typingTimers: Record<string, number> = {};
  private lastTypingSentMs = 0;
  private typingStopTimer: number | null = null;
  private unreadByRoom: Record<string, number> = {};
  private unreadCount = 0;
  private lastIncomingBackgroundRoom = false;
  private chatWindowActive = false;
  private reconnectTimer: number | null = null;
  private pingTimer: number | null = null;
  private reconnectAttempt = 0;
  private channel: BroadcastChannel | null = null;

  constructor(handlers: PetLinkHandlers) {
    this.handlers = handlers;
    this.ensureRoomsLoaded("");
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
          void this.sendChat(String(msg.text ?? ""), (msg.toPeerId as string) || null, (msg.replyTo as PetReplyRef) || null);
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
        } else if (msg.cmd === "toggleMessageReaction") {
          void this.toggleMessageReaction(
            String(msg.messageId ?? ""),
            String(msg.emoji ?? ""),
            typeof msg.roomId === "string" ? msg.roomId : undefined
          );
        } else if (msg.cmd === "sendGameAction") {
          void this.sendGameAction(msg.payload as Record<string, unknown>, (msg.toPeerId as string) || null);
        } else if (msg.cmd === "clearHistory") {
          this.messagesByRoom[this.activeRoomId] = [];
          this.messages = [];
          saveRoomHistories(this.messagesByRoom);
          this.broadcastState();
        } else if (msg.cmd === "selectRoom") {
          this.selectRoom(String(msg.roomId ?? ""));
        } else if (msg.cmd === "addRoom") {
          void this.addRoom(String(msg.name ?? ""), String(msg.code ?? ""), Boolean(msg.isPublic), String(msg.password ?? ""));
        } else if (msg.cmd === "addPublicRoom") {
          void this.addPublicRoom();
        } else if (msg.cmd === "removeRoom") {
          void this.removeRoom(String(msg.roomId ?? ""));
        } else if (msg.cmd === "updateRoomCode") {
          void this.updateRoomCode(String(msg.roomId ?? this.activeRoomId), String(msg.code ?? ""), typeof msg.password === "string" ? msg.password : undefined);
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
    return mergePeersList(this.peers, this.lanPeers);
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

  private applyLoadedRooms(legacyCode: string) {
    const loaded = loadSavedRooms(legacyCode);
    this.rooms = loaded.rooms; this.activeRoomId = loaded.activeRoomId;
    this.messagesByRoom = loadRoomHistories(this.activeRoomId);
    this.syncActiveRoomViews();
  }
  private ensureRoomsLoaded(legacyCode: string) {
    if (this.roomsInitialized) {
      if (legacyCode.trim() && this.rooms.length === 1 && !this.rooms[0].code.trim()) {
        this.rooms[0].code = legacyCode.trim();
        saveRooms(this.rooms, this.activeRoomId);
      }
      return;
    }
    this.applyLoadedRooms(legacyCode); this.roomsInitialized = true;
    void hydratePetLinkStorageFromDisk().then((ok) => {
      if (!ok) return;
      this.applyLoadedRooms(legacyCode); this.broadcastState();
      if (this.config?.enabled && this.status === "disconnected") this.connect();
    });
  }

  private getActiveRoom(): PetLinkRoom | null {
    return this.rooms.find((r) => r.id === this.activeRoomId) ?? this.rooms[0] ?? null;
  }

  private async wireRoomIdFor(room: PetLinkRoom): Promise<string> {
    const clean = room.code.trim();
    if (!clean) return "";
    const e2ee = this.config?.e2ee ?? true;
    return e2ee ? deriveRoomId(clean, room.password || "") : normalizeCode(clean);
  }

  private async resolveLocalRoom(wireId: string): Promise<PetLinkRoom | null> {
    if (!wireId) return this.getActiveRoom();
    const mappedId = this.wireToLocalRoom.get(wireId);
    if (mappedId) {
      const found = this.rooms.find((r) => r.id === mappedId);
      if (found) return found;
    }
    for (const r of this.rooms) {
      const wid = await this.wireRoomIdFor(r);
      if (wid === wireId) {
        this.wireToLocalRoom.set(wireId, r.id);
        return r;
      }
    }
    return null;
  }

  private syncActiveRoomViews() {
    const rid = this.activeRoomId;
    this.peers = this.peersByRoom[rid] ?? [];
    this.messages = this.messagesByRoom[rid] ?? [];
    this.peerStatuses = this.peerStatusesByRoom[rid] ?? {};
    this.typingPeers = this.typingPeersByRoom[rid] ?? {};
    this.selectedTargetPeerId = null;
    this.pruneSelectedTarget();
  }

  private recomputeTotalUnread() {
    let total = 0;
    for (const v of Object.values(this.unreadByRoom)) total += v;
    this.unreadCount = total;
    this.handlers.onUnreadChange?.(total);
  }

  private clearUnread(roomId: string) {
    if ((this.unreadByRoom[roomId] ?? 0) > 0) {
      this.unreadByRoom[roomId] = 0;
      this.recomputeTotalUnread();
    }
  }

  private incrementUnread(roomId: string) {
    this.unreadByRoom[roomId] = (this.unreadByRoom[roomId] ?? 0) + 1;
    this.recomputeTotalUnread();
  }

  private async restartLanForActiveRoom() {
    const cfg = this.config;
    const active = this.getActiveRoom();
    if (!cfg?.enabled || !active || !active.code.trim()) {
      this.localLanInfo = null;
      await lanStop();
      return;
    }
    const tag = await this.wireRoomIdFor(active);
    if (tag) {
      const info = await lanStart(tag.slice(0, 16), this.peerId, cfg.name || "Dots");
      this.localLanInfo = info && info.port > 0 ? info : null;
      if (this.localLanInfo && this.status === "connected" && this.peers.some((p) => p.peerId !== this.peerId)) {
        void this.sendEphemeralRelay(buildStatusRelayBody(this.myStatus, true, this.localLanInfo), active, null);
      }
    }
  }

  selectRoom(roomId: string) {
    if (!this.rooms.some((r) => r.id === roomId)) return;
    if (this.activeRoomId === roomId) {
      this.clearUnread(roomId);
      this.broadcastState();
      return;
    }
    this.activeRoomId = roomId;
    saveRooms(this.rooms, this.activeRoomId);
    this.clearUnread(roomId);
    this.syncActiveRoomViews();
    void this.restartLanForActiveRoom();
    this.broadcastState();
  }

  async addRoom(name: string, code: string, isPublic = false, password = "") {
    const cleanCode = code.trim();
    const cleanName = name.trim() || `${t("Комната")} ${this.rooms.length + 1}`;
    const room: PetLinkRoom = {
      id: isPublic ? "public-lobby" : crypto.randomUUID().toLowerCase(),
      name: cleanName,
      code: cleanCode,
      password: isPublic ? "" : password.trim(),
      isPublic,
    };
    this.rooms = [...this.rooms, room];
    this.activeRoomId = room.id;
    saveRooms(this.rooms, this.activeRoomId);
    this.syncActiveRoomViews();
    if (this.config?.enabled) {
      if (this.status === "connected" && this.ws?.readyState === WebSocket.OPEN && cleanCode) {
        await this.sendJoinForRoom(room);
        await this.restartLanForActiveRoom();
      } else {
        this.connect();
      }
    }
    this.broadcastState();
  }

  async addPublicRoom() {
    const existing = this.rooms.find(
      (r) => r.isPublic || normalizeCode(r.code) === normalizeCode(PUBLIC_ROOM_CODE)
    );
    if (existing) {
      this.selectRoom(existing.id);
      return;
    }
    const pub = makePublicRoom();
    await this.addRoom(pub.name, pub.code, true);
  }

  async removeRoom(roomId: string) {
    if (this.rooms.length <= 1) return;
    const target = this.rooms.find((r) => r.id === roomId);
    if (!target) return;
    const oldWire = await this.wireRoomIdFor(target);
    this.rooms = this.rooms.filter((r) => r.id !== roomId);
    if (this.status === "connected" && this.ws?.readyState === WebSocket.OPEN && oldWire) {
      this.ws.send(JSON.stringify({ type: "leave", room: oldWire }));
    }
    this.joinedRoomIds.delete(roomId);
    delete this.peersByRoom[roomId];
    delete this.messagesByRoom[roomId];
    delete this.unreadByRoom[roomId];
    delete this.peerStatusesByRoom[roomId];
    delete this.typingPeersByRoom[roomId];
    if (this.activeRoomId === roomId) {
      this.activeRoomId = this.rooms[0].id;
      this.syncActiveRoomViews();
      void this.restartLanForActiveRoom();
    }
    saveRooms(this.rooms, this.activeRoomId);
    saveRoomHistories(this.messagesByRoom);
    this.recomputeTotalUnread();
    this.broadcastState();
  }

  async updateRoomCode(roomId: string, newCode: string, newPassword?: string) {
    const room = this.rooms.find((r) => r.id === roomId);
    if (!room || room.isPublic) return;
    const oldWire = await this.wireRoomIdFor(room);
    room.code = newCode.trim();
    if (typeof newPassword === "string") room.password = newPassword.trim();
    const newWire = await this.wireRoomIdFor(room);
    saveRooms(this.rooms, this.activeRoomId);
    if (this.status === "connected" && this.ws?.readyState === WebSocket.OPEN && oldWire !== newWire) {
      if (oldWire) {
        this.ws.send(JSON.stringify({ type: "leave", room: oldWire }));
        this.joinedRoomIds.delete(room.id);
        this.peersByRoom[room.id] = [];
        if (room.id === this.activeRoomId) this.peers = [];
      }
      if (newWire) {
        await this.sendJoinForRoom(room);
      }
    } else if (this.config?.enabled && newWire && this.status !== "connected") {
      this.connect();
    }
    if (room.id === this.activeRoomId) {
      void this.restartLanForActiveRoom();
    }
    this.broadcastState();
  }

  deleteMessage(id: string) {
    if (!id) return;
    const rid = this.activeRoomId;
    this.messagesByRoom[rid] = (this.messagesByRoom[rid] ?? []).filter((m) => m.id !== id);
    this.messages = this.messagesByRoom[rid];
    saveRoomHistories(this.messagesByRoom);
    this.broadcastState();
  }

  async toggleMessageReaction(messageId: string, emoji: string, roomId?: string) {
    const cleanId = messageId.trim();
    const cleanEmoji = emoji.trim();
    if (!cleanId || !cleanEmoji) return;
    const rid = roomId || this.activeRoomId;
    const list = this.messagesByRoom[rid] ?? [];
    const targetMsg = list.find((m) => m.id === cleanId);
    if (!targetMsg) return;
    const alreadyMine = Boolean(targetMsg.reactions?.[cleanEmoji]?.includes(this.peerId));
    const action: "add" | "remove" = alreadyMine ? "remove" : "add";
    const { next, changed } = applyMessageReaction(list, cleanId, cleanEmoji, this.peerId, action);
    if (!changed) return;
    this.messagesByRoom[rid] = next;
    if (rid === this.activeRoomId) this.messages = next;
    saveRoomHistories(this.messagesByRoom);
    this.broadcastState();
    const room = this.rooms.find((r) => r.id === rid) ?? this.getActiveRoom();
    if (!room || !this.canSendNow()) return;
    const body = { kind: "msg_reaction", targetMessageId: cleanId, emoji: cleanEmoji, action };
    const env = await this.makeEnvelope(crypto.randomUUID().toLowerCase(), Date.now() / 1000, body, null, room);
    if (!env) return;
    const envJson = JSON.stringify(env);
    if (rid === this.activeRoomId) {
      for (const lp of this.lanPeers) void lanSend(lp.peerId, envJson);
    }
    if (this.ws && this.ws.readyState === WebSocket.OPEN) this.ws.send(envJson);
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
      rooms: this.rooms.map((r) => ({ ...r })),
      activeRoomId: this.activeRoomId,
      peersByRoom: { ...this.peersByRoom },
      unreadByRoom: { ...this.unreadByRoom },
      joinedRoomIds: Array.from(this.joinedRoomIds),
    };
  }

  isChatWindowActive(): boolean {
    return this.chatWindowActive && !this.lastIncomingBackgroundRoom;
  }

  getOtherPeersCount(): number {
    return this.getMergedPeers().filter((p) => p.peerId !== this.peerId).length;
  }

  setChatWindowActive(active: boolean) {
    this.chatWindowActive = active;
    if (active) {
      this.clearUnread(this.activeRoomId);
    }
    this.broadcastState();
  }

  markAllRead() {
    this.unreadByRoom = {};
    this.recomputeTotalUnread();
    this.broadcastState();
  }

  setMyStatus(next: PetLinkPresenceStatus) {
    this.myStatus = next;
    try {
      localStorage.setItem(STATUS_KEY, next);
    } catch {
      // ignore
    }
    for (const room of this.rooms) {
      if (room.code.trim()) {
        void this.sendEphemeralRelay(buildStatusRelayBody(next, room.id === this.activeRoomId, this.localLanInfo), room, null);
      }
    }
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
    this.ensureRoomsLoaded(next.roomCode || "");

    if (!next.enabled) {
      this.disconnect(false);
      return;
    }

    const connChanged =
      !prev ||
      prev.enabled !== next.enabled ||
      prev.serverUrl !== next.serverUrl ||
      prev.e2ee !== next.e2ee;

    const hasAnyRoom = this.rooms.some((r) => r.code.trim().length > 0);

    if (connChanged) {
      if (hasAnyRoom) {
        this.connect();
      } else {
        this.disconnect(true);
      }
    } else if (
      this.status === "connected" &&
      (prev.name !== next.name || prev.skin !== next.skin || prev.eyeColor !== next.eyeColor)
    ) {
      this.sendProfileUpdate();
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
    const configuredRooms = this.rooms.filter((r) => r.code.trim().length > 0);
    if (configuredRooms.length === 0) {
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
    this.joinedRoomIds.clear();
    this.wireToLocalRoom.clear();
    this.status = "connecting";
    this.errorText = null;
    this.broadcastState();

    void this.restartLanForActiveRoom();

    try {
      const ws = new WebSocket(url);
      this.ws = ws;
      ws.onopen = () => {
        if (this.ws !== ws) return;
        void this.sendJoinAllRooms();
        this.startPing();
      };
      ws.onmessage = (ev) => {
        if (this.ws !== ws) return;
        void this.handleMessage(String(ev.data));
      };
      ws.onerror = () => {
        if (this.ws !== ws) return;
        this.status = "disconnected";
        this.joinedRoomIds.clear();
        this.peersByRoom = {};
        this.peers = [];
        this.broadcastState();
      };
      ws.onclose = () => {
        if (this.ws !== ws) return;
        this.teardownSocket();
        this.joinedRoomIds.clear();
        this.peersByRoom = {};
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
    this.localLanInfo = null;
    this.joinedRoomIds.clear();
    this.peersByRoom = {};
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
    if (!this.config?.enabled || !this.rooms.some((r) => r.code.trim().length > 0)) return;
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

  private async sendJoinForRoom(room: PetLinkRoom) {
    const cfg = this.config;
    if (!cfg || !this.ws || this.ws.readyState !== WebSocket.OPEN) return;
    const wireId = await this.wireRoomIdFor(room);
    if (!wireId) return;
    this.wireToLocalRoom.set(wireId, room.id);
    this.ws.send(
      JSON.stringify({
        type: "join",
        room: wireId,
        peerId: this.peerId,
        name: cfg.name || "Dots",
        skin: cfg.skin,
        eyeColor: cfg.eyeColor,
        platform: "windows",
      })
    );
  }

  private async sendJoinAllRooms() {
    for (const room of this.rooms) {
      if (room.code.trim()) {
        await this.sendJoinForRoom(room);
      }
    }
  }

  private sendProfileUpdate() {
    const cfg = this.config;
    if (!cfg || !this.ws || this.ws.readyState !== WebSocket.OPEN) return;
    this.ws.send(
      JSON.stringify({
        type: "profile",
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
      const wid = typeof msg.room === "string" ? msg.room : "";
      const room = await this.resolveLocalRoom(wid);
      if (room) {
        this.joinedRoomIds.add(room.id);
        void this.sendEphemeralRelay(buildStatusRelayBody(this.myStatus, room.id === this.activeRoomId, this.localLanInfo), room, null);
      }
      this.broadcastState();
    } else if (msg.type === "left") {
      const wid = typeof msg.room === "string" ? msg.room : "";
      const room = await this.resolveLocalRoom(wid);
      if (room) {
        this.joinedRoomIds.delete(room.id);
        this.peersByRoom[room.id] = [];
        if (room.id === this.activeRoomId) this.peers = [];
        this.broadcastState();
      }
    } else if (msg.type === "peers" && Array.isArray(msg.peers)) {
      const wid = typeof msg.room === "string" ? msg.room : "";
      const room = (await this.resolveLocalRoom(wid)) ?? this.getActiveRoom();
      if (!room) return;
      const prevIds = new Set((this.peersByRoom[room.id] ?? []).map((p) => p.peerId));
      const nextPeers = msg.peers as PetLinkPeer[];
      this.peersByRoom[room.id] = nextPeers;
      if (room.id === this.activeRoomId) {
        this.peers = nextPeers;
        this.pruneSelectedTarget();
        void lanPruneHinted(nextPeers.map((p) => p.peerId));
      }
      if (nextPeers.some((p) => !prevIds.has(p.peerId))) {
        void this.sendEphemeralRelay(buildStatusRelayBody(this.myStatus, room.id === this.activeRoomId, this.localLanInfo), room, null);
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
    const outerFromPeerId = String(env.fromPeerId ?? "");
    if (outerFromPeerId === this.peerId) return;
    const rawToPeer = typeof env.toPeerId === "string" ? env.toPeerId.trim() : "";
    if (rawToPeer && rawToPeer !== this.peerId) return;
    const isDirect = rawToPeer === this.peerId;
    const outerFromName = String(env.fromName ?? t("Питомец"));
    const outerFromPlatform = String(env.fromPlatform ?? "unknown");
    const at = typeof env.at === "number" ? env.at : Date.now() / 1000;
    const encrypted = Boolean(env.encrypted);
    const transport: "lan" | "relay" = viaLan ? "lan" : "relay";

    // Security fix #1: reject plaintext downgrade when E2EE is enabled
    if (cfg.e2ee && !encrypted) return;

    const wireRoom = typeof env.room === "string" ? env.room : "";
    const targetRoom = (await this.resolveLocalRoom(wireRoom)) ?? this.getActiveRoom();
    if (!targetRoom) return;
    const targetRoomId = targetRoom.id;

    const body = encrypted
      ? typeof env.payload === "string"
        ? await decryptPayload(targetRoom.code, env.payload, targetRoom.password || "")
        : null
      : (env.payload as Record<string, unknown> | null);

    if (!body || typeof body.kind !== "string") return;

    // Security fix #3: verify authenticated sender metadata inside AES-GCM payload
    let fromPeerId = outerFromPeerId;
    let fromName = outerFromName;
    let fromPlatform = outerFromPlatform;
    if (encrypted && typeof body._senderPeerId === "string" && body._senderPeerId) {
      if (outerFromPeerId && outerFromPeerId !== body._senderPeerId) return;
      if (body._senderPeerId === this.peerId) return;
      fromPeerId = body._senderPeerId;
      if (typeof body._senderName === "string" && body._senderName) fromName = body._senderName;
      if (typeof body._senderPlatform === "string" && body._senderPlatform) fromPlatform = body._senderPlatform;
    }

    if (body.kind !== "typing" && body.kind !== "status") {
      if (!this.markSeen(id)) return;
    }
    const isBackgroundRoom = targetRoomId !== this.activeRoomId;
    this.lastIncomingBackgroundRoom = isBackgroundRoom;
    const shouldMarkUnread = !this.chatWindowActive || isBackgroundRoom;
    const roomSuffix = this.rooms.length > 1 && isBackgroundRoom ? ` · ${targetRoom.name}` : "";
    const senderLabel = (isDirect ? `${fromName} · ${t("лично")}` : fromName) + roomSuffix;

    const clearTypingForSender = () => {
      if (!fromPeerId) return;
      if (this.typingPeersByRoom[targetRoomId]) delete this.typingPeersByRoom[targetRoomId][fromPeerId];
      if (targetRoomId === this.activeRoomId) delete this.typingPeers[fromPeerId];
    };

    if (body.kind === "reaction") {
      const effect = String(body.effect ?? "wink");
      const caption = typeof body.caption === "string" && body.caption.trim() ? body.caption.trim() : null;
      const reactionMeta = PET_LINK_REACTIONS.find((r) => r.effect === effect);
      if (shouldMarkUnread) this.incrementUnread(targetRoomId);
      this.record(
        {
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
        },
        targetRoomId
      );
      this.handlers.onReaction(fromPeerId, senderLabel, isDirect, effect, caption);
    } else if (body.kind === "card") {
      const text = typeof body.text === "string" ? body.text.trim() : "";
      if (!text) return;
      const title = typeof body.title === "string" && body.title.trim() ? body.title.trim() : null;
      const style = (["note", "praise", "reminder", "important"].includes(String(body.style))
        ? body.style
        : "note") as CardStyle;
      const speak = typeof body.speak === "boolean" ? body.speak : null;
      if (shouldMarkUnread) this.incrementUnread(targetRoomId);
      clearTypingForSender();
      this.record(
        {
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
        },
        targetRoomId
      );
      this.handlers.onCard(fromPeerId, senderLabel, isDirect, title, text, style, speak);
    } else if (body.kind === "chat") {
      const text = typeof body.text === "string" ? body.text.trim() : "";
      if (!text) return;
      if (shouldMarkUnread) this.incrementUnread(targetRoomId);
      clearTypingForSender();
      this.record(
        {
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
          replyToId: typeof body.replyToId === "string" && body.replyToId ? body.replyToId : null, replyToSender: typeof body.replyToSender === "string" && body.replyToSender ? body.replyToSender : null, replyToText: typeof body.replyToText === "string" && body.replyToText ? body.replyToText : null,
        },
        targetRoomId
      );
      this.handlers.onChat(fromPeerId, senderLabel, isDirect, formatSharedPetPreview(text));
    } else if (body.kind === "image") {
      const b64 = typeof body.imageBase64 === "string" ? body.imageBase64 : "";
      if (!b64) return;
      const caption = typeof body.caption === "string" && body.caption.trim() ? body.caption.trim() : null;
      const imgFileName = `image-${Math.floor(at)}.jpg`;
      const estBytes = Math.floor((b64.length * 3) / 4);
      const savedPath =
        targetRoom.isPublic && estBytes > PUBLIC_AUTO_FILE_LIMIT_BYTES
          ? null
          : await saveReceivedFile(imgFileName, b64, cfg.downloadDir || null);
      if (shouldMarkUnread) this.incrementUnread(targetRoomId);
      clearTypingForSender();
      this.record(
        {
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
        },
        targetRoomId
      );
      this.handlers.onImage?.(fromPeerId, senderLabel, b64, caption, isDirect);
    } else if (body.kind === "file") {
      const b64 = typeof body.fileBase64 === "string" ? body.fileBase64 : "";
      const fileName = typeof body.fileName === "string" && body.fileName.trim() ? body.fileName.trim() : "file.bin";
      const fileSize = typeof body.fileSize === "number" ? body.fileSize : Math.floor((b64.length * 3) / 4);
      if (!b64) return;
      if (targetRoom.isPublic && fileSize > PUBLIC_AUTO_FILE_LIMIT_BYTES) {
        if (shouldMarkUnread) this.incrementUnread(targetRoomId);
        this.record(
          {
            id,
            direction: "in",
            kind: "chat",
            senderName: fromName,
            senderPlatform: fromPlatform,
            text: t(
              `Файл «${fileName}» (${formatByteCount(fileSize)}) не сохранён: лимит 2 МБ в общей комнате`,
              `File «${fileName}» (${formatByteCount(fileSize)}) blocked: 2 MB limit in public room`
            ),
            at,
            toPeerId: isDirect ? this.peerId : null,
            toName: isDirect ? cfg.name || "Dots" : null,
            transport,
          },
          targetRoomId
        );
        return;
      }
      const savedPath = await saveReceivedFile(fileName, b64, cfg.downloadDir || null);
      if (shouldMarkUnread) this.incrementUnread(targetRoomId);
      clearTypingForSender();
      this.record(
        {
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
        },
        targetRoomId
      );
      this.handlers.onFile?.(fromPeerId, senderLabel, fileName, savedPath, fileSize, isDirect);
    } else if (body.kind === "file_start" || body.kind === "file_chunk" || body.kind === "file_end") {
      const kind = body.kind;
      const bodyCopy = { ...body };
      const isPub = Boolean(targetRoom.isPublic);
      this.streamRxQueue = this.streamRxQueue
        .then(() =>
          this.handleStreamBody(
            kind,
            bodyCopy,
            fromPeerId,
            fromName,
            fromPlatform,
            senderLabel,
            isDirect,
            transport,
            at,
            targetRoomId,
            isPub
          )
        )
        .catch(() => {});
    } else if (body.kind === "typing") {
      const active = Boolean(body.active);
      const key = fromPeerId || fromName;
      const timerKey = `${targetRoomId}:${key}`;
      if (this.typingTimers[timerKey]) {
        window.clearTimeout(this.typingTimers[timerKey]);
        delete this.typingTimers[timerKey];
      }
      if (!this.typingPeersByRoom[targetRoomId]) this.typingPeersByRoom[targetRoomId] = {};
      if (active) {
        this.typingPeersByRoom[targetRoomId][key] = fromName;
        if (targetRoomId === this.activeRoomId) this.typingPeers = { ...this.typingPeersByRoom[targetRoomId] };
        this.typingTimers[timerKey] = window.setTimeout(() => {
          if (this.typingPeersByRoom[targetRoomId]) delete this.typingPeersByRoom[targetRoomId][key];
          if (targetRoomId === this.activeRoomId) {
            this.typingPeers = { ...(this.typingPeersByRoom[targetRoomId] ?? {}) };
          }
          delete this.typingTimers[timerKey];
          this.broadcastState();
        }, 4500);
      } else {
        delete this.typingPeersByRoom[targetRoomId][key];
        if (targetRoomId === this.activeRoomId) this.typingPeers = { ...this.typingPeersByRoom[targetRoomId] };
      }
      this.broadcastState();
      if (targetRoomId === this.activeRoomId) {
        this.handlers.onPeerTyping?.(fromName, active);
      }
    } else if (body.kind === "status") {
      const st = String(body.status ?? "");
      if (fromPeerId && (st === "free" || st === "busy" || st === "call" || st === "coffee")) {
        if (!this.peerStatusesByRoom[targetRoomId]) this.peerStatusesByRoom[targetRoomId] = {};
        this.peerStatusesByRoom[targetRoomId][fromPeerId] = st;
        if (targetRoomId === this.activeRoomId) {
          this.peerStatuses = { ...this.peerStatusesByRoom[targetRoomId] };
        }
        this.broadcastState();
      }
      probeLanHintFromBody(body, fromPeerId, fromName, fromPlatform, targetRoomId === this.activeRoomId);
    } else if (body.kind === "msg_reaction") {
      const targetId = typeof body.targetMessageId === "string" ? body.targetMessageId : "";
      const emoji = typeof body.emoji === "string" ? body.emoji : "";
      const action = body.action === "remove" ? "remove" : body.action === "add" ? "add" : null;
      const actorId = fromPeerId || fromName;
      if (targetId && emoji && action && actorId) {
        const list = this.messagesByRoom[targetRoomId] ?? [];
        const { next, changed } = applyMessageReaction(list, targetId, emoji, actorId, action);
        if (changed) {
          this.messagesByRoom[targetRoomId] = next;
          if (targetRoomId === this.activeRoomId) this.messages = next;
          saveRoomHistories(this.messagesByRoom);
          this.broadcastState();
        }
      }
    } else if (body.kind === "game") {
      void this.runGameAction(targetRoomId, body, "in", fromName, fromPlatform, at, isDirect ? this.peerId : null, isDirect ? cfg.name || "Dots" : null, transport, shouldMarkUnread, isDirect ? fromPeerId : null, targetRoom, (txt) => this.handlers.onChat(fromPeerId, senderLabel, isDirect, txt));
    }
  }

  private resolveTarget(overridePeerId?: string | null): { peerId: string | null; name: string | null } {
    const tid = overridePeerId ?? this.selectedTargetPeerId;
    if (!tid) return { peerId: null, name: null };
    const found = this.getOtherPeers().find((p) => p.peerId === tid);
    return { peerId: tid, name: found?.name ?? null };
  }

  private parseMentionTarget(text: string): { peer: PetLinkPeer; cleaned: string } | null {
    const res = parseMentionTarget(text, this.getOtherPeers());
    if (!res) return null;
    const full = this.getOtherPeers().find((p) => p.peerId === res.peer.peerId);
    return full ? { peer: full, cleaned: res.cleaned } : null;
  }

  private async makeEnvelope(
    id: string,
    at: number,
    body: Record<string, unknown>,
    toPeerId: string | null,
    roomOverride?: PetLinkRoom | null
  ) {
    const cfg = this.config;
    const room = roomOverride ?? this.getActiveRoom();
    if (!cfg || !room) return null;
    const wireRoom = await this.wireRoomIdFor(room);
    if (!wireRoom) return null;
    return buildSignedRelayEnvelope(cfg, room, wireRoom, this.peerId, id, at, body, toPeerId);
  }

  private async sendEphemeralRelay(
    body: Record<string, unknown>,
    roomOverride?: PetLinkRoom | null,
    targetOverride?: string | null
  ) {
    if (!this.canSendNow()) return;
    const targetId = targetOverride === undefined ? this.selectedTargetPeerId : targetOverride;
    const env = await this.makeEnvelope(crypto.randomUUID().toLowerCase(), Date.now() / 1000, body, targetId, roomOverride);
    if (!env) return;
    await deliverRelayEnvelope(JSON.stringify(env), targetId, this.peerId, this.peers, this.lanPeers, this.ws);
  }

  private async sendRelay(body: Record<string, unknown>, message: PetLinkMessage, toPeerId: string | null) {
    if (!this.canSendNow()) return;
    const env = await this.makeEnvelope(message.id, message.at, body, toPeerId);
    if (!env) return;
    const transport = await deliverRelayEnvelope(
      JSON.stringify(env),
      toPeerId,
      this.peerId,
      this.peers,
      this.lanPeers,
      this.ws
    );
    if (transport) this.record({ ...message, transport });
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

  async sendChat(text: string, toPeerId?: string | null, replyTo?: PetReplyRef | null) {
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
    const reply = replyTo?.id ? { replyToId: replyTo.id, replyToSender: replyTo.senderName.slice(0, 80), replyToText: replyTo.text.slice(0, 140) } : {};
    await this.sendRelay(
      { kind: "chat", text: clipped, ...reply },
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
        ...reply,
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
    at: number,
    roomId: string,
    isPublicRoom: boolean
  ) {
    const cfg = this.config;
    if (!cfg) return;
    const transferId = typeof body.transferId === "string" ? body.transferId : "";
    if (!transferId) return;

    if (kind === "file_start") {
      if (this.incomingStreamMeta[transferId]) return;
      const fileName = typeof body.fileName === "string" && body.fileName.trim() ? body.fileName.trim() : "file.bin";
      const totalBytes = typeof body.fileSize === "number" ? body.fileSize : 0;
      if (isPublicRoom && totalBytes > PUBLIC_AUTO_FILE_LIMIT_BYTES) {
        if (!this.chatWindowActive || roomId !== this.activeRoomId) this.incrementUnread(roomId);
        this.record(
          {
            id: transferId,
            direction: "in",
            kind: "chat",
            senderName: fromName,
            senderPlatform: fromPlatform,
            text: t(
              `Файл «${fileName}» (${formatByteCount(totalBytes)}) не сохранён: лимит 2 МБ в общей комнате`,
              `File «${fileName}» (${formatByteCount(totalBytes)}) blocked: 2 MB limit in public room`
            ),
            at,
            toPeerId: isDirect ? this.peerId : null,
            toName: isDirect ? cfg.name || "Dots" : null,
            transport,
          },
          roomId
        );
        return;
      }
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
          roomId,
          isPublicRoom,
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
      const estChunk = Math.floor((b64.length * 3) / 4);
      if (meta.isPublicRoom && meta.receivedBytes + estChunk > PUBLIC_AUTO_FILE_LIMIT_BYTES) {
        delete this.incomingStreamMeta[transferId];
        this.removeTransfer(transferId);
        return;
      }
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
        if (!this.chatWindowActive || meta.roomId !== this.activeRoomId) {
          this.incrementUnread(meta.roomId);
        }
        if (fromPeerId) {
          if (this.typingPeersByRoom[meta.roomId]) delete this.typingPeersByRoom[meta.roomId][fromPeerId];
          if (meta.roomId === this.activeRoomId) delete this.typingPeers[fromPeerId];
        }
        this.record(
          {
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
          },
          meta.roomId
        );
        this.handlers.onFile?.(fromPeerId, senderLabel, meta.fileName, savedPath, finalSize, meta.isDirect);
      } catch {
        // ignore
      }
    }
  }

  private upsertTransfer(item: ActiveFileTransfer) {
    this.activeTransfers = upsertTransferItem(this.activeTransfers, item);
    this.broadcastState();
  }

  private updateTransferProgress(id: string, bytes: number) {
    const next = updateTransferItemProgress(this.activeTransfers, id, bytes);
    if (next) {
      this.activeTransfers = next;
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
    return deliverStreamPacket(env, toPeerId, this.peerId, this.peers, this.lanPeers, this.ws);
  }

  private getStreamSendContext(): StreamSendContext {
    return {
      canSendNow: () => this.canSendNow(),
      resolveTarget: (o) => this.resolveTarget(o),
      sendStreamPacket: (b, t) => this.sendStreamPacket(b, t),
      upsertTransfer: (i) => this.upsertTransfer(i),
      updateTransferProgress: (id, b) => this.updateTransferProgress(id, b),
      removeTransfer: (id) => this.removeTransfer(id),
      record: (m) => this.record(m),
      getSenderName: () => this.config?.name || "Dots",
      getPeerId: () => this.peerId,
      getPeers: () => this.peers,
      getLanPeers: () => this.lanPeers,
    };
  }

  async sendFilePath(path: string, toPeerId?: string | null): Promise<{ ok: boolean; fileName?: string; error?: string }> {
    return streamSendFilePath(this.getStreamSendContext(), path, toPeerId);
  }

  async sendTextAsFile(text: string, toPeerId?: string | null): Promise<{ ok: boolean; fileName?: string; error?: string }> {
    return streamSendTextAsFile(this.getStreamSendContext(), text, toPeerId);
  }

  private runGameAction(
    rid: string, payload: Record<string, unknown>, direction: "in" | "out", senderName: string, senderPlatform: string,
    at: number, toPeerId: string | null, toName: string | null, transport?: "lan" | "relay" | null,
    markUnread = false, replyToPeerId: string | null = null, roomOverride: PetLinkRoom | null = null, onInvite?: (text: string) => void
  ) {
    const myName = this.config?.name || "Dots";
    const ctx: GameDispatchContext = {
      getMessages: (r) => this.messagesByRoom[r] ?? [],
      setMessages: (r, next, u) => { this.messagesByRoom[r] = next; if (r === this.activeRoomId) this.messages = next; if (u) this.incrementUnread(r); saveRoomHistories(this.messagesByRoom); this.broadcastState(); },
      getMyPeerId: () => this.peerId, getMyName: () => myName,
      celebrate: (e, c) => this.handlers.onReaction(this.peerId, myName, false, e, c), notifyInvite: onInvite,
      sendPacket: async (p, tp, ro) => { if (!this.canSendNow()) return; const env = await this.makeEnvelope(crypto.randomUUID().toLowerCase(), Date.now() / 1000, { ...p, kind: "game" }, tp, ro as PetLinkRoom | null); if (env) await deliverRelayEnvelope(JSON.stringify(env), tp, this.peerId, this.peers, this.lanPeers, this.ws); },
    };
    return dispatchGameAction(ctx, rid, payload, { direction, senderName, senderPlatform, at, toPeerId, toName, transport, markUnread, replyToPeerId, roomOverride });
  }

  async sendGameAction(payload: Record<string, unknown>, toPeerId?: string | null) {
    if (!payload || typeof payload.gameId !== "string") return;
    const t = this.resolveTarget(toPeerId);
    await this.runGameAction(this.activeRoomId, payload, "out", this.config?.name || "Dots", "windows", Date.now() / 1000, t.peerId, t.name);
  }

  private record(msg: PetLinkMessage, roomId?: string) {
    const rid = roomId ?? this.activeRoomId;
    const next = [...(this.messagesByRoom[rid] ?? []), msg].slice(-40);
    this.messagesByRoom[rid] = next;
    if (rid === this.activeRoomId) this.messages = next;
    saveRoomHistories(this.messagesByRoom);
    this.broadcastState();
  }
}
