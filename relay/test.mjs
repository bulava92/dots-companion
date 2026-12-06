import assert from "node:assert/strict";
import { createHash, createCipheriv, createDecipheriv, randomBytes } from "node:crypto";
import { createRelayServer } from "./server.mjs";

function deriveRoomId(code) {
  return createHash("sha256")
    .update(`dots-petlink-room:${code.trim().toLowerCase()}`)
    .digest("hex");
}

function deriveKey(code) {
  return createHash("sha256")
    .update(`dots-petlink-key:${code.trim().toLowerCase()}`)
    .digest();
}

function encryptPayload(code, obj) {
  const key = deriveKey(code);
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", key, iv);
  const plain = Buffer.from(JSON.stringify(obj), "utf8");
  const enc = Buffer.concat([cipher.update(plain), cipher.final()]);
  const tag = cipher.getAuthTag();
  return Buffer.concat([iv, enc, tag]).toString("base64");
}

function decryptPayload(code, b64) {
  const key = deriveKey(code);
  const raw = Buffer.from(b64, "base64");
  const iv = raw.subarray(0, 12);
  const tag = raw.subarray(raw.length - 16);
  const body = raw.subarray(12, raw.length - 16);
  const decipher = createDecipheriv("aes-256-gcm", key, iv);
  decipher.setAuthTag(tag);
  const plain = Buffer.concat([decipher.update(body), decipher.final()]);
  return JSON.parse(plain.toString("utf8"));
}

function waitMessage(ws, predicate, timeoutMs = 3000) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      ws.removeEventListener("message", onMsg);
      reject(new Error("timeout waiting for ws message"));
    }, timeoutMs);
    const onMsg = (ev) => {
      const data = JSON.parse(String(ev.data));
      if (predicate(data)) {
        clearTimeout(timer);
        ws.removeEventListener("message", onMsg);
        resolve(data);
      }
    };
    ws.addEventListener("message", onMsg);
  });
}

const server = createRelayServer();
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const { port } = server.address();
const baseUrl = `http://127.0.0.1:${port}`;
const wsUrl = `ws://127.0.0.1:${port}/ws`;

try {
  const health = await fetch(`${baseUrl}/health`).then((r) => r.json());
  assert.equal(health.ok, true);
  assert.equal(health.rooms, 0);

  const code = "TEST-ROOM-42";
  const room = deriveRoomId(code);

  const a = new WebSocket(wsUrl);
  const b = new WebSocket(wsUrl);
  await Promise.all([
    new Promise((r) => a.addEventListener("open", r, { once: true })),
    new Promise((r) => b.addEventListener("open", r, { once: true })),
  ]);

  const joinedA = waitMessage(a, (m) => m.type === "joined");
  a.send(JSON.stringify({ type: "join", room, peerId: "mac-1", name: "Ника", skin: "obsidian", eyeColor: "ice", platform: "macos" }));
  await joinedA;

  const peersA = waitMessage(a, (m) => m.type === "peers" && m.peers.length === 2);
  const peersB = waitMessage(b, (m) => m.type === "peers" && m.peers.length === 2);
  b.send(JSON.stringify({ type: "join", room, peerId: "win-1", name: "Dots Win", skin: "ceramic", eyeColor: "mint", platform: "windows" }));
  const [pa, pb] = await Promise.all([peersA, peersB]);
  assert.equal(pa.peers.length, 2);
  assert.equal(pb.peers.length, 2);

  // Send E2EE reaction from macOS -> Windows
  const recvB = waitMessage(b, (m) => m.type === "relay");
  const ackA = waitMessage(a, (m) => m.type === "ack");
  const payload = encryptPayload(code, { kind: "reaction", effect: "heart", caption: "Привет с Mac!" });
  a.send(JSON.stringify({ type: "relay", id: "msg-1", encrypted: true, payload }));
  const [relayed, ack] = await Promise.all([recvB, ackA]);
  assert.equal(ack.delivered, 1);
  assert.equal(relayed.fromName, "Ника");
  assert.equal(relayed.encrypted, true);
  const decrypted = decryptPayload(code, relayed.payload);
  assert.deepEqual(decrypted, { kind: "reaction", effect: "heart", caption: "Привет с Mac!" });

  // Direct message with toPeerId: join peer C, send A -> B only, verify C does not receive it
  const c = new WebSocket(wsUrl);
  await new Promise((r) => c.addEventListener("open", r, { once: true }));
  const peersA3 = waitMessage(a, (m) => m.type === "peers" && m.peers.length === 3);
  c.send(JSON.stringify({ type: "join", room, peerId: "mac-2", name: "Третий", skin: "copper", eyeColor: "amber", platform: "macos" }));
  await peersA3;

  let cReceivedDirect = false;
  const onCMsg = (ev) => {
    const m = JSON.parse(String(ev.data));
    if (m.type === "relay" && m.id === "msg-direct-1") cReceivedDirect = true;
  };
  c.addEventListener("message", onCMsg);

  const recvDirectB = waitMessage(b, (m) => m.type === "relay" && m.id === "msg-direct-1");
  const ackDirectA = waitMessage(a, (m) => m.type === "ack" && m.id === "msg-direct-1");
  const dmPayload = encryptPayload(code, { kind: "chat", text: "Только тебе" });
  a.send(JSON.stringify({ type: "relay", id: "msg-direct-1", toPeerId: "win-1", encrypted: true, payload: dmPayload }));
  const [dmRelayed, dmAck] = await Promise.all([recvDirectB, ackDirectA]);
  await new Promise((r) => setTimeout(r, 80));
  c.removeEventListener("message", onCMsg);

  assert.equal(dmAck.delivered, 1);
  assert.equal(dmRelayed.toPeerId, "win-1");
  assert.equal(cReceivedDirect, false);
  assert.deepEqual(decryptPayload(code, dmRelayed.payload), { kind: "chat", text: "Только тебе" });

  // Streamed multi-chunk file transfer (> 25 packets in < 1s) must not hit rate_limited
  const totalChunks = 32;
  const receivedChunks = new Map();
  let streamError = null;
  const onAError = (ev) => {
    const m = JSON.parse(String(ev.data));
    if (m.type === "error") streamError = m.code;
  };
  a.addEventListener("error", onAError);
  a.addEventListener("message", onAError);
  const allChunksDone = new Promise((resolve, reject) => {
    const t = setTimeout(() => reject(new Error("timeout waiting for stream chunks")), 4000);
    const onBMsg = (ev) => {
      const m = JSON.parse(String(ev.data));
      if (m.type === "relay") {
        const dec = decryptPayload(code, m.payload);
        if (dec.kind === "file_chunk") {
          receivedChunks.set(dec.seq, Buffer.from(dec.data, "base64"));
        } else if (dec.kind === "file_end" && dec.transferId === "tr-big-1") {
          clearTimeout(t);
          b.removeEventListener("message", onBMsg);
          resolve();
        }
      }
    };
    b.addEventListener("message", onBMsg);
  });

  const expectedParts = [];
  a.send(JSON.stringify({
    type: "relay", id: "tr-start", toPeerId: "win-1", stream: true, encrypted: true,
    payload: encryptPayload(code, { kind: "file_start", transferId: "tr-big-1", fileName: "big.bin", fileSize: totalChunks * 8192, totalChunks }),
  }));
  for (let i = 0; i < totalChunks; i++) {
    const chunk = randomBytes(8192);
    expectedParts.push(chunk);
    a.send(JSON.stringify({
      type: "relay", id: `tr-ch-${i}`, toPeerId: "win-1", stream: true, encrypted: true,
      payload: encryptPayload(code, { kind: "file_chunk", transferId: "tr-big-1", seq: i, data: chunk.toString("base64") }),
    }));
  }
  a.send(JSON.stringify({
    type: "relay", id: "tr-end", toPeerId: "win-1", stream: true, encrypted: true,
    payload: encryptPayload(code, { kind: "file_end", transferId: "tr-big-1", fileName: "big.bin", fileSize: totalChunks * 8192 }),
  }));
  await allChunksDone;
  a.removeEventListener("message", onAError);
  assert.equal(streamError, null);
  assert.equal(receivedChunks.size, totalChunks);
  for (let i = 0; i < totalChunks; i++) {
    assert.deepEqual(receivedChunks.get(i), expectedParts[i]);
  }

  // Disconnect C and B -> A sees 1 peer
  c.close();
  const peersAfterLeave = waitMessage(a, (m) => m.type === "peers" && m.peers.length === 1);
  b.close();
  const left = await peersAfterLeave;
  assert.equal(left.peers.length, 1);
  assert.equal(left.peers[0].peerId, "mac-1");

  a.close();
  console.log("Pet Link WebSocket relay + E2EE + direct toPeerId + 32-chunk stream tests OK");
} finally {
  await new Promise((resolve) => server.close(resolve));
}
