#!/usr/bin/env node
/**
 * Dots Companion — Pet Link WebSocket Relay Server (zero external dependencies)
 *
 * Lightweight stateless room relay for cross-platform pet-to-pet communication
 * (macOS <-> Windows). Supports E2EE opaque payloads (AES-256-GCM on clients),
 * online peer presence, profile updates, and ping/pong keepalive.
 *
 * Usage:
 *   PORT=8787 HOST=0.0.0.0 node relay/server.mjs
 */

import { createServer } from "node:http";
import { createHash, timingSafeEqual } from "node:crypto";

const WS_MAGIC = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
const MAX_FRAME_BYTES = 2 * 1024 * 1024; // 2 MB frame for 512 KB stream chunks + E2EE
const MAX_ROOM_PEERS = 64;
const MAX_ROOMS = 2048;
const MAX_ROOMS_PER_CLIENT = 16;
const MAX_CONNECTIONS_PER_IP = Number(process.env.MAX_CONNECTIONS_PER_IP || 16);
const MAX_TOTAL_CONNECTIONS = Number(process.env.MAX_TOTAL_CONNECTIONS || 1024);
const STREAM_MAX_CHUNKS_5S = 120;
const STREAM_MAX_BYTES_5S = 64 * 1024 * 1024; // 64 MB per 5s window
const RELAY_TOKEN = (process.env.RELAY_TOKEN || "").trim();
const TRUST_PROXY = process.env.TRUST_PROXY === "1";

export function encodeWsFrame(opcode, payloadBuf) {
  const payload = Buffer.isBuffer(payloadBuf) ? payloadBuf : Buffer.from(payloadBuf);
  const len = payload.length;
  let header;
  if (len < 126) {
    header = Buffer.alloc(2);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = len;
  } else if (len < 65536) {
    header = Buffer.alloc(4);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = 126;
    header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.alloc(10);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }
  return Buffer.concat([header, payload]);
}

class WsClient {
  constructor(socket, clientIp, onMessage, onClose) {
    this.socket = socket;
    this.clientIp = clientIp;
    this.onMessage = onMessage;
    this.onClose = onClose;
    this.buffer = Buffer.alloc(0);
    this.fragments = null;
    this.fragmentsLen = 0;
    this.closed = false;
    this.alive = true;
    this.rooms = new Set();
    this.peer = null;
    this.msgTimestamps = [];
    this.streamWindow = []; // { at, bytes }

    socket.on("data", (chunk) => this._onData(chunk));
    socket.on("close", () => this._cleanup());
    socket.on("error", () => this._cleanup());
  }

  sendJson(obj) {
    if (this.closed || this.socket.destroyed) return;
    try {
      const buf = Buffer.from(JSON.stringify(obj), "utf8");
      this.socket.write(encodeWsFrame(0x1, buf));
    } catch {
      this._cleanup();
    }
  }

  ping() {
    if (this.closed || this.socket.destroyed) return;
    try {
      this.socket.write(encodeWsFrame(0x9, Buffer.alloc(0)));
    } catch {
      this._cleanup();
    }
  }

  close(code = 1000) {
    if (this.closed) return;
    this.closed = true;
    try {
      const buf = Buffer.alloc(2);
      buf.writeUInt16BE(code, 0);
      this.socket.end(encodeWsFrame(0x8, buf));
    } catch {
      this.socket.destroy();
    }
    this.onClose(this);
  }

  _cleanup() {
    if (this.closed) return;
    this.closed = true;
    this.onClose(this);
  }

  _onData(chunk) {
    this.buffer = Buffer.concat([this.buffer, chunk]);
    if (this.buffer.length > MAX_FRAME_BYTES * 2) {
      this.close(1009);
      return;
    }

    while (this.buffer.length >= 2) {
      const b0 = this.buffer[0];
      const b1 = this.buffer[1];
      const fin = (b0 & 0x80) !== 0;
      const opcode = b0 & 0x0f;
      const masked = (b1 & 0x80) !== 0;
      let payloadLen = b1 & 0x7f;
      let offset = 2;

      if (payloadLen === 126) {
        if (this.buffer.length < 4) return;
        payloadLen = this.buffer.readUInt16BE(2);
        offset = 4;
      } else if (payloadLen === 127) {
        if (this.buffer.length < 10) return;
        const bigLen = this.buffer.readBigUInt64BE(2);
        if (bigLen > BigInt(MAX_FRAME_BYTES)) {
          this.close(1009);
          return;
        }
        payloadLen = Number(bigLen);
        offset = 10;
      }

      if (payloadLen > MAX_FRAME_BYTES) {
        this.close(1009);
        return;
      }

      const maskLen = masked ? 4 : 0;
      const frameEnd = offset + maskLen + payloadLen;
      if (this.buffer.length < frameEnd) return;

      let payload = this.buffer.subarray(offset + maskLen, frameEnd);
      if (masked) {
        const mask = this.buffer.subarray(offset, offset + 4);
        const unmasked = Buffer.allocUnsafe(payloadLen);
        for (let i = 0; i < payloadLen; i++) {
          unmasked[i] = payload[i] ^ mask[i & 3];
        }
        payload = unmasked;
      }
      this.buffer = this.buffer.subarray(frameEnd);

      if (opcode === 0x8) {
        this.close(1000);
        return;
      }
      if (opcode === 0x9) {
        // Ping -> Pong
        this.alive = true;
        try {
          this.socket.write(encodeWsFrame(0xa, payload));
        } catch {
          this._cleanup();
        }
        continue;
      }
      if (opcode === 0xa) {
        this.alive = true;
        continue;
      }
      if (opcode === 0x1) {
        this.alive = true;
        if (fin) {
          this.fragments = null;
          this.fragmentsLen = 0;
          this.onMessage(this, payload.toString("utf8"));
        } else {
          this.fragments = [payload];
          this.fragmentsLen = payload.length;
        }
      } else if (opcode === 0x0 && this.fragments) {
        this.alive = true;
        this.fragmentsLen += payload.length;
        if (this.fragmentsLen > MAX_FRAME_BYTES) {
          this.fragments = null;
          this.fragmentsLen = 0;
          this.close(1009);
          return;
        }
        this.fragments.push(payload);
        if (fin) {
          const full = Buffer.concat(this.fragments, this.fragmentsLen);
          this.fragments = null;
          this.fragmentsLen = 0;
          this.onMessage(this, full.toString("utf8"));
        }
      }
    }
  }
}

function cleanString(v, maxLen, fallback = "") {
  if (typeof v !== "string") return fallback;
  const trimmed = v.trim();
  if (!trimmed) return fallback;
  return trimmed.slice(0, maxLen);
}

function safeTokenEqual(provided, expected) {
  if (typeof provided !== "string" || !expected) return false;
  const a = Buffer.from(provided, "utf8");
  const b = Buffer.from(expected, "utf8");
  if (a.length !== b.length) return false;
  return timingSafeEqual(a, b);
}

function getClientIp(req) {
  if (TRUST_PROXY) {
    const xff = req.headers["x-forwarded-for"];
    if (typeof xff === "string" && xff.trim()) {
      return xff.split(",")[0].trim();
    }
  }
  return req.socket?.remoteAddress || "unknown";
}

export function createRelayServer(options = {}) {
  const relayToken = typeof options.relayToken === "string" ? options.relayToken.trim() : RELAY_TOKEN;
  const maxPerIp = typeof options.maxConnectionsPerIp === "number" ? options.maxConnectionsPerIp : MAX_CONNECTIONS_PER_IP;
  const maxTotal = typeof options.maxTotalConnections === "number" ? options.maxTotalConnections : MAX_TOTAL_CONNECTIONS;
  const rooms = new Map(); // roomId -> Set<WsClient>
  const allClients = new Set(); // Set<WsClient>
  const ipCounts = new Map(); // ip -> count

  function broadcastPeers(roomId) {
    const members = rooms.get(roomId);
    if (!members || members.size === 0) return;
    const peers = [];
    for (const c of members) {
      if (c.peer) peers.push(c.peer);
    }
    for (const c of members) {
      c.sendJson({ type: "peers", room: roomId, peers });
    }
  }

  function leaveRoom(client, roomId) {
    if (!roomId || !client.rooms.has(roomId)) return;
    client.rooms.delete(roomId);
    const members = rooms.get(roomId);
    if (!members) return;
    members.delete(client);
    if (members.size === 0) {
      rooms.delete(roomId);
    } else {
      broadcastPeers(roomId);
    }
  }

  function removeClient(client) {
    if (allClients.delete(client)) {
      const count = ipCounts.get(client.clientIp) || 0;
      if (count <= 1) {
        ipCounts.delete(client.clientIp);
      } else {
        ipCounts.set(client.clientIp, count - 1);
      }
    }
    for (const roomId of Array.from(client.rooms)) {
      leaveRoom(client, roomId);
    }
  }

  function handleMessage(client, rawText) {
    let msg;
    try {
      msg = JSON.parse(rawText);
    } catch {
      client.sendJson({ type: "error", code: "bad_json" });
      return;
    }
    if (!msg || typeof msg !== "object") return;

    if (msg.type === "ping") {
      client.sendJson({ type: "pong", at: Date.now() / 1000 });
      return;
    }

    if (msg.type === "profile") {
      if (!client.peer) return;
      client.peer = {
        peerId: client.peer.peerId,
        name: cleanString(msg.name, 40, client.peer.name),
        skin: cleanString(msg.skin, 24, client.peer.skin),
        eyeColor: cleanString(msg.eyeColor, 24, client.peer.eyeColor),
        platform: cleanString(msg.platform, 24, client.peer.platform),
      };
      for (const roomId of client.rooms) {
        broadcastPeers(roomId);
      }
      return;
    }

    if (msg.type === "leave") {
      const roomId = cleanString(msg.room, 128);
      if (roomId && client.rooms.has(roomId)) {
        leaveRoom(client, roomId);
        client.sendJson({ type: "left", room: roomId, at: Date.now() / 1000 });
      }
      return;
    }

    if (msg.type === "join") {
      const roomId = cleanString(msg.room, 128);
      const peerId = cleanString(msg.peerId, 64);
      if (!roomId || !peerId) {
        client.sendJson({ type: "error", code: "invalid_join" });
        return;
      }

      if (!client.rooms.has(roomId) && client.rooms.size >= MAX_ROOMS_PER_CLIENT) {
        client.sendJson({ type: "error", code: "too_many_rooms", room: roomId });
        return;
      }

      let members = rooms.get(roomId);
      if (!members) {
        if (rooms.size >= MAX_ROOMS) {
          client.sendJson({ type: "error", code: "server_full", room: roomId });
          return;
        }
        members = new Set();
        rooms.set(roomId, members);
      }

      if (!members.has(client) && members.size >= MAX_ROOM_PEERS) {
        client.sendJson({ type: "error", code: "room_full", room: roomId });
        return;
      }

      client.rooms.add(roomId);
      client.peer = {
        peerId,
        name: cleanString(msg.name, 40, "Dots"),
        skin: cleanString(msg.skin, 24, "obsidian"),
        eyeColor: cleanString(msg.eyeColor, 24, "ice"),
        platform: cleanString(msg.platform, 24, "unknown"),
      };
      members.add(client);

      client.sendJson({
        type: "joined",
        room: roomId,
        peerId,
        at: Date.now() / 1000,
      });
      broadcastPeers(roomId);
      return;
    }

    if (msg.type === "relay") {
      const requestedRoom = cleanString(msg.room, 128);
      const roomId = requestedRoom || client.rooms.values().next().value || "";
      if (!roomId || !client.rooms.has(roomId) || !client.peer) {
        client.sendJson({ type: "error", code: "not_joined", room: roomId || undefined });
        return;
      }
      const now = Date.now();
      const isStream = Boolean(msg.stream);
      if (isStream) {
        client.streamWindow = client.streamWindow.filter((e) => now - e.at < 5000);
        const bytes = Buffer.byteLength(rawText, "utf8");
        let totalBytes = bytes;
        for (const e of client.streamWindow) totalBytes += e.bytes;
        if (client.streamWindow.length >= STREAM_MAX_CHUNKS_5S || totalBytes > STREAM_MAX_BYTES_5S) {
          client.sendJson({ type: "error", code: "rate_limited", room: roomId });
          return;
        }
        client.streamWindow.push({ at: now, bytes });
      } else {
        client.msgTimestamps = client.msgTimestamps.filter((t) => now - t < 5000);
        if (client.msgTimestamps.length >= 25) {
          client.sendJson({ type: "error", code: "rate_limited", room: roomId });
          return;
        }
        client.msgTimestamps.push(now);
      }

      const members = rooms.get(roomId);
      if (!members) return;

      const toPeerId = cleanString(msg.toPeerId, 64);
      const packet = {
        type: "relay",
        room: roomId,
        id: cleanString(msg.id, 64, `${now}-${Math.random().toString(16).slice(2, 8)}`),
        fromPeerId: client.peer.peerId,
        fromName: client.peer.name,
        fromPlatform: client.peer.platform,
        at: typeof msg.at === "number" ? msg.at : now / 1000,
        encrypted: Boolean(msg.encrypted),
        payload: msg.payload,
      };
      if (toPeerId) {
        packet.toPeerId = toPeerId;
      }

      let delivered = 0;
      for (const peer of members) {
        if (peer === client) continue;
        if (toPeerId && peer.peer?.peerId !== toPeerId) continue;
        peer.sendJson(packet);
        delivered++;
      }
      client.sendJson({ type: "ack", room: roomId, id: packet.id, delivered });
    }
  }

  const server = createServer((req, res) => {
    if (req.url === "/health" && req.method === "GET") {
      const body = JSON.stringify({
        ok: true,
        service: "dots-pet-link-relay",
        rooms: rooms.size,
        peers: allClients.size,
        multiRoom: true,
      });
      res.writeHead(200, {
        "Content-Type": "application/json",
        "Cache-Control": "no-store",
      });
      res.end(body);
      return;
    }
    res.writeHead(404, { "Content-Type": "application/json" });
    res.end('{"error":"not_found"}');
  });

  server.on("upgrade", (req, socket) => {
    const rawUrl = req.url || "/";
    const qIdx = rawUrl.indexOf("?");
    const pathname = qIdx >= 0 ? rawUrl.slice(0, qIdx) : rawUrl;
    if (pathname !== "/" && pathname !== "/ws") {
      socket.write("HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n");
      socket.destroy();
      return;
    }

    if (relayToken) {
      const authHeader = req.headers["authorization"];
      const bearer = typeof authHeader === "string" && authHeader.startsWith("Bearer ")
        ? authHeader.slice(7).trim()
        : "";
      let queryToken = "";
      if (qIdx >= 0) {
        try {
          queryToken = new URLSearchParams(rawUrl.slice(qIdx + 1)).get("token") || "";
        } catch {
          queryToken = "";
        }
      }
      if (!safeTokenEqual(bearer, relayToken) && !safeTokenEqual(queryToken, relayToken)) {
        socket.write("HTTP/1.1 401 Unauthorized\r\nConnection: close\r\n\r\n");
        socket.destroy();
        return;
      }
    }

    const clientIp = getClientIp(req);
    const ipCurrent = ipCounts.get(clientIp) || 0;
    if (allClients.size >= maxTotal || ipCurrent >= maxPerIp) {
      socket.write("HTTP/1.1 429 Too Many Requests\r\nConnection: close\r\n\r\n");
      socket.destroy();
      return;
    }

    const key = req.headers["sec-websocket-key"];
    if (!key || typeof key !== "string") {
      socket.write("HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n");
      socket.destroy();
      return;
    }
    const accept = createHash("sha1")
      .update(key + WS_MAGIC)
      .digest("base64");

    socket.write(
      [
        "HTTP/1.1 101 Switching Protocols",
        "Upgrade: websocket",
        "Connection: Upgrade",
        `Sec-WebSocket-Accept: ${accept}`,
        "\r\n",
      ].join("\r\n")
    );
    socket.setNoDelay(true);
    const client = new WsClient(socket, clientIp, handleMessage, removeClient);
    allClients.add(client);
    ipCounts.set(clientIp, ipCurrent + 1);
  });

  const heartbeat = setInterval(() => {
    for (const client of allClients) {
      if (!client.alive) {
        client.close(1001);
        continue;
      }
      client.alive = false;
      client.ping();
    }
  }, 25000);
  heartbeat.unref?.();

  server.on("close", () => clearInterval(heartbeat));
  return server;
}

const isDirectRun =
  process.argv[1] &&
  import.meta.url === new URL(`file://${process.argv[1]}`).href;

if (isDirectRun) {
  const host = process.env.HOST || "0.0.0.0";
  const port = Number(process.env.PORT || 8787);
  const srv = createRelayServer();
  srv.listen(port, host, () => {
    console.log(`[dots-pet-link-relay] listening on ws://${host}:${port}/ws (health: /health)`);
  });
}
