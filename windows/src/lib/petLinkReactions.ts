import type { PetLinkMessage, PetLinkPeer } from "../types/companion";
import type { ActiveFileTransfer, PetLinkConfig } from "./petLinkBridge";
import { encryptPayload, type PetLinkRoom } from "./petLinkCrypto";
import { lanSend, type LanPeerInfo } from "./tauri";

export const QUICK_REACTION_EMOJIS = ["❤️", "😂", "🔥", "👍", "🥹", "👀"] as const;

export function applyMessageReaction(
  messages: PetLinkMessage[],
  messageId: string,
  emoji: string,
  peerId: string,
  action: "add" | "remove"
): { next: PetLinkMessage[]; changed: boolean } {
  if (!messageId || !emoji || !peerId) return { next: messages, changed: false };
  const idx = messages.findIndex((m) => m.id === messageId);
  if (idx < 0) return { next: messages, changed: false };

  const target = messages[idx];
  const prevMap = target.reactions ?? {};
  const prevPeers = Array.isArray(prevMap[emoji]) ? prevMap[emoji] : [];
  let nextPeers: string[];

  if (action === "add") {
    if (prevPeers.includes(peerId)) return { next: messages, changed: false };
    nextPeers = [...prevPeers, peerId];
  } else {
    if (!prevPeers.includes(peerId)) return { next: messages, changed: false };
    nextPeers = prevPeers.filter((id) => id !== peerId);
  }

  const nextMap: Record<string, string[]> = { ...prevMap };
  if (nextPeers.length > 0) {
    nextMap[emoji] = nextPeers;
  } else {
    delete nextMap[emoji];
  }

  const hasAny = Object.keys(nextMap).length > 0;
  const updated: PetLinkMessage = hasAny
    ? { ...target, reactions: nextMap }
    : { ...target, reactions: undefined };

  const next = messages.slice();
  next[idx] = updated;
  return { next, changed: true };
}

export function mergePeersList(peers: PetLinkPeer[], lanPeers: LanPeerInfo[]): PetLinkPeer[] {
  const out: PetLinkPeer[] = [];
  const seen = new Set<string>();
  for (const p of peers) {
    if (!seen.has(p.peerId)) {
      out.push(p);
      seen.add(p.peerId);
    }
  }
  for (const lp of lanPeers) {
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

export async function buildSignedRelayEnvelope(
  cfg: PetLinkConfig,
  room: PetLinkRoom,
  wireRoom: string,
  peerId: string,
  id: string,
  at: number,
  body: Record<string, unknown>,
  toPeerId: string | null
): Promise<Record<string, unknown>> {
  const signedBody: Record<string, unknown> = {
    ...body,
    _senderPeerId: peerId,
    _senderName: cfg.name || "Dots",
    _senderPlatform: "windows",
  };
  const payload = cfg.e2ee
    ? await encryptPayload(room.code, signedBody, room.password || "")
    : signedBody;
  const env: Record<string, unknown> = {
    type: "relay",
    room: wireRoom,
    id,
    fromPeerId: peerId,
    fromName: cfg.name || "Dots",
    fromPlatform: "windows",
    at,
    encrypted: cfg.e2ee,
    payload,
  };
  if (toPeerId) env.toPeerId = toPeerId;
  return env;
}

export function upsertTransferItem(
  list: ActiveFileTransfer[],
  item: ActiveFileTransfer
): ActiveFileTransfer[] {
  const idx = list.findIndex((t) => t.id === item.id);
  if (idx >= 0) {
    const next = list.slice();
    next[idx] = item;
    return next;
  }
  return [...list, item];
}

export function updateTransferItemProgress(
  list: ActiveFileTransfer[],
  id: string,
  bytes: number
): ActiveFileTransfer[] | null {
  const idx = list.findIndex((t) => t.id === id);
  if (idx < 0) return null;
  const next = list.slice();
  next[idx] = { ...next[idx], transferredBytes: bytes };
  return next;
}

export async function deliverRelayEnvelope(
  envJson: string,
  toPeerId: string | null,
  selfPeerId: string,
  peers: PetLinkPeer[],
  lanPeers: LanPeerInfo[],
  ws: WebSocket | null
): Promise<"lan" | "relay" | null> {
  if (toPeerId) {
    if (lanPeers.some((p) => p.peerId === toPeerId)) {
      if (await lanSend(toPeerId, envJson)) return "lan";
    }
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(envJson);
      return "relay";
    }
    return null;
  }

  let usedLan = false;
  const lanIds = new Set(lanPeers.map((p) => p.peerId));
  for (const lp of lanPeers) {
    if (await lanSend(lp.peerId, envJson)) usedLan = true;
  }
  const nonLanPeers = peers.filter((p) => p.peerId !== selfPeerId && !lanIds.has(p.peerId));
  if (ws && ws.readyState === WebSocket.OPEN && (!usedLan || nonLanPeers.length > 0)) {
    ws.send(envJson);
  }
  return usedLan && nonLanPeers.length === 0 ? "lan" : "relay";
}

export async function deliverStreamPacket(
  env: Record<string, unknown>,
  toPeerId: string | null,
  selfPeerId: string,
  peers: PetLinkPeer[],
  lanPeers: LanPeerInfo[],
  ws: WebSocket | null
): Promise<boolean> {
  const envJson = JSON.stringify(env);
  if (toPeerId) {
    if (lanPeers.some((p) => p.peerId === toPeerId)) {
      if (await lanSend(toPeerId, envJson)) return true;
    }
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(envJson);
      return true;
    }
    return false;
  }

  let usedLan = false;
  const lanIds = new Set(lanPeers.map((p) => p.peerId));
  for (const lp of lanPeers) {
    if (await lanSend(lp.peerId, envJson)) usedLan = true;
  }
  const nonLanPeers = peers.filter((p) => p.peerId !== selfPeerId && !lanIds.has(p.peerId));
  if (ws && ws.readyState === WebSocket.OPEN) {
    if (!usedLan) {
      ws.send(envJson);
      return true;
    }
    if (nonLanPeers.length > 0) {
      for (const peer of nonLanPeers) {
        ws.send(JSON.stringify({ ...env, toPeerId: peer.peerId }));
      }
      return true;
    }
  }
  return usedLan;
}
