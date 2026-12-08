import type { PetLinkMessage } from "../types/companion";
import { t } from "./i18n";
import { readUserKv, writeUserKv } from "./tauri";

export interface PetLinkRoom {
  id: string;
  name: string;
  code: string;
  password?: string;
  isPublic?: boolean;
}

export const PUBLIC_ROOM_ID = "public-lobby";
export const PUBLIC_ROOM_CODE = "DOTS-PUBLIC-LOBBY";
export const PUBLIC_AUTO_FILE_LIMIT_BYTES = 2 * 1024 * 1024; // 2 MB auto-receive cap in public room

const ROOMS_KEY = "dots-petlink-rooms-v1";
const ACTIVE_ROOM_KEY = "dots-petlink-active-room-v1";
const HISTORY_V1_KEY = "dots-petlink-history-v1";
const HISTORY_V2_KEY = "dots-petlink-history-v2";

const KDF_ITERATIONS = 100_000;
const ROOM_SALT = new TextEncoder().encode("dots-petlink-kdf-v2-room");
const KEY_SALT = new TextEncoder().encode("dots-petlink-kdf-v2-key");

const roomIdCache = new Map<string, string>();
const cryptoKeyCache = new Map<string, CryptoKey>();

export function makePublicRoom(): PetLinkRoom {
  return {
    id: PUBLIC_ROOM_ID,
    name: t("Общая"),
    code: PUBLIC_ROOM_CODE,
    isPublic: true,
  };
}

export function normalizeCode(raw: string): string {
  return raw.trim().toLowerCase();
}

export function secretMaterial(code: string, password = ""): string {
  const cleanCode = normalizeCode(code);
  const cleanPass = password.trim();
  return cleanPass ? `${cleanCode}\u0000${cleanPass}` : cleanCode;
}

export function generateInviteCode(): string {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const bytes = new Uint8Array(12);
  crypto.getRandomValues(bytes);
  const chars = Array.from(bytes, (b) => alphabet[b % alphabet.length]).join("");
  return `${chars.slice(0, 4)}-${chars.slice(4, 8)}-${chars.slice(8, 12)}`;
}

export function isWeakCode(raw: string, password = ""): boolean {
  const cleanPass = password.trim();
  const compact = raw.trim().replace(/[-\s]+/g, "");
  if (cleanPass.length > 0 && compact.length + cleanPass.length >= 8) return false;
  return compact.length > 0 && compact.length < 8;
}

export function isInsecureRemoteURL(raw: string): boolean {
  try {
    const u = new URL(raw.trim());
    if (u.protocol !== "ws:") return false;
    const host = u.hostname.toLowerCase();
    return host !== "127.0.0.1" && host !== "localhost" && host !== "::1" && host !== "[::1]";
  } catch {
    return false;
  }
}

async function pbkdf2Bytes(password: string, salt: Uint8Array): Promise<Uint8Array> {
  const keyMaterial = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(password),
    "PBKDF2",
    false,
    ["deriveBits"]
  );
  const bits = await crypto.subtle.deriveBits(
    {
      name: "PBKDF2",
      salt: salt as unknown as BufferSource,
      iterations: KDF_ITERATIONS,
      hash: "SHA-256",
    },
    keyMaterial,
    256
  );
  return new Uint8Array(bits);
}

export async function deriveRoomId(code: string, password = ""): Promise<string> {
  const material = secretMaterial(code, password);
  const cached = roomIdCache.get(material);
  if (cached) return cached;
  const bytes = await pbkdf2Bytes(material, ROOM_SALT);
  const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
  if (roomIdCache.size > 64) roomIdCache.clear();
  roomIdCache.set(material, hex);
  return hex;
}

export async function deriveCryptoKey(code: string, password = ""): Promise<CryptoKey> {
  const material = secretMaterial(code, password);
  const cached = cryptoKeyCache.get(material);
  if (cached) return cached;
  const bytes = await pbkdf2Bytes(material, KEY_SALT);
  const key = await crypto.subtle.importKey(
    "raw",
    bytes as unknown as BufferSource,
    { name: "AES-GCM" },
    false,
    ["encrypt", "decrypt"]
  );
  if (cryptoKeyCache.size > 64) cryptoKeyCache.clear();
  cryptoKeyCache.set(material, key);
  return key;
}

export function bytesToBase64(bytes: Uint8Array): string {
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

export async function encryptPayload(code: string, obj: Record<string, unknown>, password = ""): Promise<string> {
  const key = await deriveCryptoKey(code, password);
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

export async function decryptPayload(code: string, b64: string, password = ""): Promise<Record<string, unknown> | null> {
  try {
    const raw = base64ToBytes(b64);
    if (raw.length < 28) return null;
    const iv = raw.subarray(0, 12);
    const cipherWithTag = raw.subarray(12);
    const key = await deriveCryptoKey(code, password);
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

export function loadSavedRooms(legacyCode: string): { rooms: PetLinkRoom[]; activeRoomId: string } {
  let rooms: PetLinkRoom[] = [];
  try {
    const raw = localStorage.getItem(ROOMS_KEY);
    if (raw) {
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed) && parsed.length > 0) {
        rooms = parsed.filter(
          (r): r is PetLinkRoom =>
            r && typeof r.id === "string" && typeof r.name === "string" && typeof r.code === "string"
        );
      }
    }
  } catch {
    // ignore
  }
  if (rooms.length === 0) {
    rooms = [{ id: "default-room", name: t("Основная"), code: legacyCode.trim(), isPublic: false }];
  }
  let activeRoomId = rooms[0].id;
  try {
    const savedActive = localStorage.getItem(ACTIVE_ROOM_KEY);
    if (savedActive && rooms.some((r) => r.id === savedActive)) {
      activeRoomId = savedActive;
    }
  } catch {
    // ignore
  }
  return { rooms, activeRoomId };
}

let roomsDirty = false;
let historyDirty = false;

export function saveRooms(rooms: PetLinkRoom[], activeRoomId: string): void {
  roomsDirty = true;
  try {
    localStorage.setItem(ROOMS_KEY, JSON.stringify(rooms));
    localStorage.setItem(ACTIVE_ROOM_KEY, activeRoomId);
  } catch {
    // ignore
  }
  void writeUserKv("petlink-rooms", JSON.stringify({ rooms, activeRoomId }));
}

export function loadRoomHistories(fallbackRoomId: string): Record<string, PetLinkMessage[]> {
  try {
    const rawV2 = localStorage.getItem(HISTORY_V2_KEY);
    if (rawV2) {
      const parsed = JSON.parse(rawV2) as Record<string, PetLinkMessage[]>;
      if (parsed && typeof parsed === "object") {
        const out: Record<string, PetLinkMessage[]> = {};
        for (const [k, v] of Object.entries(parsed)) {
          if (Array.isArray(v)) out[k] = v.slice(-40);
        }
        return out;
      }
    }
    const rawV1 = localStorage.getItem(HISTORY_V1_KEY);
    if (rawV1) {
      const parsed = JSON.parse(rawV1);
      if (Array.isArray(parsed) && parsed.length > 0) {
        const out = { [fallbackRoomId]: parsed.slice(-40) as PetLinkMessage[] };
        saveRoomHistories(out);
        return out;
      }
    }
  } catch {
    // ignore
  }
  return {};
}

export function parseMentionTarget(
  text: string,
  otherPeers: { peerId: string; name: string }[]
): { peer: { peerId: string; name: string }; cleaned: string } | null {
  if (!text.startsWith("@")) return null;
  const rest = text.slice(1);
  const peers = [...otherPeers].sort((a, b) => b.name.length - a.name.length);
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

export function getOrCreatePeerId(storageKey = "dots-pet-link-peer-id"): string {
  try {
    const existing = localStorage.getItem(storageKey);
    if (existing) return existing;
    const fresh = crypto.randomUUID().toLowerCase();
    localStorage.setItem(storageKey, fresh);
    return fresh;
  } catch {
    return crypto.randomUUID().toLowerCase();
  }
}

export function saveRoomHistories(map: Record<string, PetLinkMessage[]>): void {
  historyDirty = true;
  const compact: Record<string, PetLinkMessage[]> = {};
  for (const [k, v] of Object.entries(map)) {
    if (v.length > 0) compact[k] = v.slice(-40);
  }
  const serialized = JSON.stringify(compact);
  try {
    localStorage.setItem(HISTORY_V2_KEY, serialized);
  } catch {
    // ignore
  }
  void writeUserKv("petlink-history", serialized);
}

export async function hydratePetLinkStorageFromDisk(): Promise<boolean> {
  let restored = false;
  try {
    const localHistory = localStorage.getItem(HISTORY_V2_KEY);
    if (!localHistory || localHistory === "{}") {
      const diskHistory = await readUserKv("petlink-history");
      const curHistory = localStorage.getItem(HISTORY_V2_KEY);
      if (!historyDirty && (!curHistory || curHistory === "{}") && diskHistory && diskHistory !== "{}") {
        localStorage.setItem(HISTORY_V2_KEY, diskHistory);
        restored = true;
      }
    } else {
      const diskHistory = await readUserKv("petlink-history");
      if (!diskHistory && !historyDirty) {
        void writeUserKv("petlink-history", localStorage.getItem(HISTORY_V2_KEY) ?? localHistory);
      }
    }

    const localRooms = localStorage.getItem(ROOMS_KEY);
    if (!localRooms) {
      const diskRooms = await readUserKv("petlink-rooms");
      if (!roomsDirty && !localStorage.getItem(ROOMS_KEY) && diskRooms) {
        const parsed = JSON.parse(diskRooms) as { rooms?: PetLinkRoom[]; activeRoomId?: string };
        if (Array.isArray(parsed.rooms) && parsed.rooms.length > 0) {
          localStorage.setItem(ROOMS_KEY, JSON.stringify(parsed.rooms));
          if (parsed.activeRoomId) localStorage.setItem(ACTIVE_ROOM_KEY, parsed.activeRoomId);
          restored = true;
        }
      }
    } else {
      const diskRooms = await readUserKv("petlink-rooms");
      if (!diskRooms && !roomsDirty) {
        const curRooms = localStorage.getItem(ROOMS_KEY) ?? localRooms;
        void writeUserKv(
          "petlink-rooms",
          JSON.stringify({
            rooms: JSON.parse(curRooms),
            activeRoomId: localStorage.getItem(ACTIVE_ROOM_KEY) ?? "",
          })
        );
      }
    }
  } catch {
    // ignore
  }
  return restored;
}
