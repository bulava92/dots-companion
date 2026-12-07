import type { PetLinkMessage, PetLinkPeer } from "../types/companion";
import { t } from "./i18n";
import type { ActiveFileTransfer } from "./petLinkBridge";
import { bytesToBase64 } from "./petLinkCrypto";
import { LanPeerInfo, streamCloseRead, streamOpenRead, streamReadChunk } from "./tauri";

export interface StreamSendContext {
  canSendNow: () => boolean;
  resolveTarget: (overridePeerId?: string | null) => { peerId: string | null; name: string | null };
  sendStreamPacket: (body: Record<string, unknown>, toPeerId: string | null) => Promise<boolean>;
  upsertTransfer: (item: ActiveFileTransfer) => void;
  updateTransferProgress: (id: string, bytes: number) => void;
  removeTransfer: (id: string) => void;
  record: (msg: PetLinkMessage) => void;
  getSenderName: () => string;
  getPeerId: () => string;
  getPeers: () => PetLinkPeer[];
  getLanPeers: () => LanPeerInfo[];
}

function isPureLanDelivery(ctx: StreamSendContext, targetPeerId: string | null): boolean {
  const lanPeers = ctx.getLanPeers();
  const lanIds = new Set(lanPeers.map((p) => p.peerId));
  if (targetPeerId) return lanIds.has(targetPeerId);
  const myId = ctx.getPeerId();
  return lanPeers.length > 0 && ctx.getPeers().filter((p) => p.peerId !== myId && !lanIds.has(p.peerId)).length === 0;
}

export async function streamSendFilePath(
  ctx: StreamSendContext,
  path: string,
  toPeerId?: string | null
): Promise<{ ok: boolean; fileName?: string; error?: string }> {
  if (!path || !ctx.canSendNow()) {
    return { ok: false, error: t("Нет подключения к Pet Link") };
  }
  const target = ctx.resolveTarget(toPeerId);
  const transferId = crypto.randomUUID().toLowerCase();
  const chunkSize = 512 * 1024;
  let streamId: string | null = null;

  try {
    const info = await streamOpenRead(path);
    streamId = info.streamId;
    const totalChunks = Math.max(1, Math.ceil(info.fileSize / chunkSize));
    ctx.upsertTransfer({
      id: transferId,
      direction: "out",
      fileName: info.fileName,
      totalBytes: info.fileSize,
      transferredBytes: 0,
      peerName: target.name ?? t("Все"),
    });

    const startOk = await ctx.sendStreamPacket(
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
      const ok = await ctx.sendStreamPacket(
        { kind: "file_chunk", transferId, seq, data: b64 },
        target.peerId
      );
      if (!ok) throw new Error(t(`Обрыв связи на чанке ${seq}`, `Connection dropped at chunk ${seq}`));
      sentBytes += Math.floor((b64.length * 3) / 4);
      seq += 1;
      ctx.updateTransferProgress(transferId, Math.min(info.fileSize, sentBytes));
    }
    streamId = null;

    await ctx.sendStreamPacket(
      { kind: "file_end", transferId, fileName: info.fileName, fileSize: info.fileSize },
      target.peerId
    );

    ctx.removeTransfer(transferId);
    ctx.record({
      id: transferId,
      direction: "out",
      kind: "file",
      senderName: ctx.getSenderName(),
      senderPlatform: "windows",
      text: info.fileName,
      fileName: info.fileName,
      fileSize: info.fileSize,
      savedFilePath: path,
      at: Date.now() / 1000,
      toPeerId: target.peerId,
      toName: target.name,
      transport: isPureLanDelivery(ctx, target.peerId) ? "lan" : "relay",
    });
    return { ok: true, fileName: info.fileName };
  } catch (e) {
    if (streamId) await streamCloseRead(streamId);
    ctx.removeTransfer(transferId);
    return { ok: false, error: e instanceof Error ? e.message : String(e) };
  }
}

export async function streamSendTextAsFile(
  ctx: StreamSendContext,
  text: string,
  toPeerId?: string | null
): Promise<{ ok: boolean; fileName?: string; error?: string }> {
  if (!text || !ctx.canSendNow()) {
    return { ok: false, error: t("Нет подключения к Pet Link") };
  }
  const target = ctx.resolveTarget(toPeerId);
  const transferId = crypto.randomUUID().toLowerCase();
  const bytes = new TextEncoder().encode(text);
  const totalBytes = bytes.length;
  const chunkSize = 512 * 1024;
  const totalChunks = Math.max(1, Math.ceil(totalBytes / chunkSize));
  const now = new Date();
  const pad = (n: number) => String(n).padStart(2, "0");
  const fileName = `text-${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}-${pad(now.getHours())}${pad(now.getMinutes())}${pad(now.getSeconds())}.txt`;

  try {
    ctx.upsertTransfer({
      id: transferId,
      direction: "out",
      fileName,
      totalBytes,
      transferredBytes: 0,
      peerName: target.name ?? t("Все"),
    });

    const startOk = await ctx.sendStreamPacket(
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
      const ok = await ctx.sendStreamPacket(
        { kind: "file_chunk", transferId, seq, data: b64 },
        target.peerId
      );
      if (!ok) throw new Error(t(`Обрыв связи на чанке ${seq}`, `Connection dropped at chunk ${seq}`));
      seq += 1;
      ctx.updateTransferProgress(transferId, Math.min(totalBytes, offset + slice.length));
    }

    await ctx.sendStreamPacket(
      { kind: "file_end", transferId, fileName, fileSize: totalBytes },
      target.peerId
    );

    ctx.removeTransfer(transferId);
    ctx.record({
      id: transferId,
      direction: "out",
      kind: "file",
      senderName: ctx.getSenderName(),
      senderPlatform: "windows",
      text: fileName,
      fileName,
      fileSize: totalBytes,
      at: Date.now() / 1000,
      toPeerId: target.peerId,
      toName: target.name,
      transport: isPureLanDelivery(ctx, target.peerId) ? "lan" : "relay",
    });
    return { ok: true, fileName };
  } catch (e) {
    ctx.removeTransfer(transferId);
    return { ok: false, error: e instanceof Error ? e.message : String(e) };
  }
}
