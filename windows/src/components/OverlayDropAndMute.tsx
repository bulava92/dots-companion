import React, { useEffect, useRef, useState } from "react";
import { listen } from "@tauri-apps/api/event";
import { getCurrentWebview } from "@tauri-apps/api/webview";
import { ORIGINAL_MOTIONS, SIGNATURE_MOTIONS } from "../lib/animations";
import { playChime } from "../lib/audio";
import { formatByteCount, LONG_PASTE_FILE_THRESHOLD, PetLinkHost } from "../lib/petLink";
import { CHANNEL_NAME, PET_LINK_REACTIONS, type ActiveFileTransfer } from "../lib/petLinkBridge";
import {
  addShelfFile,
  addShelfImage,
  addShelfText,
  addShelfUrl,
  compressBlobToJpegBase64,
  pinCurrentClipboardToShelf,
  readCurrentClipboardContent,
  runShelfOcr,
} from "../lib/petShelf";
import { isTauriEnv, listenAction, openAiAsk, setMascotVisible } from "../lib/tauri";
import { loadAIBrainConfig } from "../lib/aiBrain";
import type { PetShelfItem } from "../lib/petShelf";
import { t } from "../lib/i18n";
import type { AppSettings, CardStyle, Effect, SignatureMotion } from "../types/companion";
import { isDndActive } from "./OverlayWidgets";
import type { ActiveCard, CardTapTarget } from "./NotificationCard";

export function useOverlayPetLinkHost(params: {
  settings: AppSettings;
  settingsRef: React.RefObject<AppSettings>;
  playOriginal: (k: Effect, ifIdle?: boolean) => boolean;
  playSignature: (m: SignatureMotion) => void;
  showCard: (c: Omit<ActiveCard, "postedAtMs" | "lifetimeMs">) => void;
  setBurst: (v: boolean) => void;
  setPetHearts: (v: boolean) => void;
}) {
  const hostRef = useRef<PetLinkHost | null>(null);
  const { settings, settingsRef, playOriginal, playSignature, showCard, setBurst, setPetHearts } = params;

  useEffect(() => {
    if (!isTauriEnv()) return;
    let unlisten: (() => void) | null = null;
    void listen<{ horizontal: boolean; intensity: number; firstHard: boolean }>(
      "companion://fling-bounce",
      (ev) => {
        const { horizontal, intensity, firstHard } = ev.payload;
        setBurst(true);
        window.setTimeout(() => setBurst(false), 180);
        if (settingsRef.current && !isDndActive(settingsRef.current)) {
          playChime("pop", Math.min(0.45, 0.16 + intensity * 0.26));
        }
        if (firstHard) {
          playOriginal(horizontal ? "tilt" : "hop", true);
        }
      }
    ).then((fn) => {
      unlisten = fn;
    });
    return () => {
      unlisten?.();
    };
  }, [playOriginal, setBurst, settingsRef]);

  useEffect(() => {
    const host = new PetLinkHost({
      onReaction: (fromPeerId, fromName, isDirect, effect, caption) => {
        const cfg = settingsRef.current!;
        const chatOpen = host.isChatWindowActive();
        if (!chatOpen && !cfg.visible) void setMascotVisible(true);
        const quiet = isDndActive(cfg) || chatOpen;
        if (effect === "pet") {
          setPetHearts(true);
          window.setTimeout(() => setPetHearts(false), 1550);
          if (!playOriginal("eye_smile")) playOriginal("hop");
          if (!quiet) playChime("purr", 0.38);
        } else if (effect === "confetti") {
          setBurst(true);
          window.setTimeout(() => setBurst(false), 1750);
          playOriginal("hop");
          if (!quiet) playChime(cfg.chime !== "silent" ? cfg.chime : "hero", 0.42);
        } else if (SIGNATURE_MOTIONS.has(effect as SignatureMotion)) {
          playSignature(effect as SignatureMotion);
          if (!quiet) playChime(cfg.chime !== "silent" ? cfg.chime : "tink", 0.36);
        } else if (ORIGINAL_MOTIONS.has(effect as Effect)) {
          playOriginal(effect as Effect);
          if (!quiet) playChime(cfg.chime !== "silent" ? cfg.chime : "tink", 0.36);
        } else {
          playOriginal("hop");
          if (!quiet) playChime("tink", 0.36);
        }
        if (!quiet) {
          const rxMeta = PET_LINK_REACTIONS.find((r) => r.effect === effect);
          const rxTitle = rxMeta ? t(rxMeta.title) : effect;
          showCard({
            id: crypto.randomUUID(),
            text: caption || rxTitle,
            style: "praise",
            filename: null,
            speakOverride: false,
            senderName: fromName,
            senderPeerId: fromPeerId,
            senderIsDirect: isDirect,
            fromPeer: true,
            reactionEffect: effect,
          });
        }
      },
      onCard: (fromPeerId, fromName, isDirect, title, text, style, speak) => {
        const cfg = settingsRef.current!;
        if (isDndActive(cfg) || host.isChatWindowActive()) return;
        if (!cfg.visible) void setMascotVisible(true);
        if (style === "important") {
          setBurst(true);
          window.setTimeout(() => setBurst(false), 1750);
        }
        playOriginal("hop");
        playChime(cfg.chime !== "silent" ? cfg.chime : style === "important" ? "hero" : "glass", 0.78);
        showCard({
          id: crypto.randomUUID(),
          text: title ? `${title}\n${text}` : text,
          style,
          filename: null,
          speakOverride: speak,
          senderName: fromName,
          senderPeerId: fromPeerId,
          senderIsDirect: isDirect,
          fromPeer: true,
        });
      },
      onChat: (fromPeerId, fromName, isDirect, text) => {
        const cfg = settingsRef.current!;
        if (isDndActive(cfg) || host.isChatWindowActive()) return;
        if (!cfg.visible) void setMascotVisible(true);
        playOriginal("hop");
        playChime(cfg.chime !== "silent" ? cfg.chime : "glass", 0.78);
        showCard({
          id: crypto.randomUUID(),
          text,
          style: "praise",
          filename: null,
          speakOverride: false,
          senderName: fromName,
          senderPeerId: fromPeerId,
          senderIsDirect: isDirect,
          fromPeer: true,
        });
      },
      onImage: (fromPeerId, fromName, _b64, caption, isDirect) => {
        const cfg = settingsRef.current!;
        if (isDndActive(cfg) || host.isChatWindowActive()) return;
        if (!cfg.visible) void setMascotVisible(true);
        playOriginal("hop");
        playChime(cfg.chime !== "silent" ? cfg.chime : "glass", 0.4);
        showCard({
          id: crypto.randomUUID(),
          text: caption || t("Картинка (сохранена в Загрузки)", "Image (saved to Downloads)"),
          style: "praise",
          filename: null,
          speakOverride: false,
          senderName: fromName,
          senderPeerId: fromPeerId,
          senderIsDirect: isDirect,
          fromPeer: true,
        });
      },
      onFile: (fromPeerId, fromName, fileName, _savedPath, fileSize, isDirect) => {
        const cfg = settingsRef.current!;
        if (isDndActive(cfg) || host.isChatWindowActive()) return;
        if (!cfg.visible) void setMascotVisible(true);
        playOriginal("hop");
        playChime(cfg.chime !== "silent" ? cfg.chime : "glass", 0.4);
        showCard({
          id: crypto.randomUUID(),
          text: t(
            `${fileName} (${formatByteCount(fileSize)})\nСохранён в Загрузки`,
            `${fileName} (${formatByteCount(fileSize)})\nSaved to Downloads`
          ),
          style: "praise",
          filename: null,
          speakOverride: false,
          senderName: fromName,
          senderPeerId: fromPeerId,
          senderIsDirect: isDirect,
          fromPeer: true,
        });
      },
      onPeerTyping: (_fromName, active) => {
        if (active && settingsRef.current?.visible) {
          playOriginal("typing", true);
        }
      },
    });
    hostRef.current = host;
    return () => {
      host.destroy();
      hostRef.current = null;
    };
  }, [playOriginal, playSignature, showCard, setBurst, setPetHearts, settingsRef]);

  useEffect(() => {
    const chatName = (settings.petLinkDisplayName || "").trim() || settings.companionName || "Dots";
    hostRef.current?.applyConfig({
      enabled: settings.petLinkEnabled,
      serverUrl: settings.petLinkServerUrl,
      roomCode: settings.petLinkRoomCode,
      e2ee: settings.petLinkE2ee,
      name: chatName,
      skin: settings.skin,
      eyeColor: settings.eyeColor,
      downloadDir: settings.petLinkDownloadDir || "",
    });
  }, [
    settings.petLinkEnabled,
    settings.petLinkServerUrl,
    settings.petLinkRoomCode,
    settings.petLinkE2ee,
    settings.petLinkDisplayName,
    settings.petLinkDownloadDir,
    settings.companionName,
    settings.skin,
    settings.eyeColor,
  ]);

  return hostRef;
}

export const DropRingOverlay: React.FC<{
  size: number;
  active: boolean;
  sendMode: boolean;
  badgeText: string;
  accent: string;
  mascotX?: number;
  mascotY?: number;
}> = ({ size, active, sendMode, badgeText, mascotX = 190, mascotY = 310 }) => {
  const [transferProgress, setTransferProgress] = useState<number | null>(null);
  const [unreadCount, setUnreadCount] = useState<number>(0);
  useEffect(() => {
    if (typeof BroadcastChannel === "undefined") return;
    const ch = new BroadcastChannel(CHANNEL_NAME);
    ch.onmessage = (ev: MessageEvent) => {
      const msg = ev.data as { type?: string; snapshot?: { activeTransfers?: ActiveFileTransfer[]; unreadCount?: number } };
      if (msg?.type !== "state") return;
      setUnreadCount(Math.max(0, msg.snapshot?.unreadCount ?? 0));
      const out = msg.snapshot?.activeTransfers?.find((tr) => tr.direction === "out");
      if (!out || out.totalBytes <= 0) {
        setTransferProgress(null);
      } else {
        setTransferProgress(Math.min(1, Math.max(0, out.transferredBytes / out.totalBytes)));
      }
    };
    return () => ch.close();
  }, []);

  const ringSize = Math.round(size * 1.12);
  if (!active && transferProgress === null && unreadCount > 0) {
    const badgeH = size <= 48 ? 16 : size <= 76 ? 19 : 22;
    const label = unreadCount > 9 ? "9+" : String(unreadCount);
    return (
      <div
        style={{
          position: "absolute",
          top: Math.max(0, Math.round(badgeH * 0.08)),
          right: Math.max(0, Math.round(badgeH * 0.08)),
          minWidth: badgeH,
          height: badgeH,
          padding: label.length > 1 ? "0 5px" : "0",
          borderRadius: 999,
          background: "#ff475c",
          border: "1.5px solid rgba(255,255,255,0.90)",
          boxShadow: "0 1px 8px rgba(255,71,92,0.70)",
          color: "#ffffff",
          fontSize: Math.round(badgeH * 0.58),
          fontWeight: 700,
          lineHeight: `${badgeH - 3}px`,
          textAlign: "center",
          pointerEvents: "none",
          zIndex: 12,
        }}
      >
        {label}
      </div>
    );
  }
  if (!active && transferProgress !== null) {
    const remaining = Math.max(0, Math.min(1, 1 - transferProgress));
    const sw = 3;
    const r = (ringSize - sw) / 2;
    const c = 2 * Math.PI * r;
    return (
      <div
        style={{
          position: "absolute",
          inset: 0,
          pointerEvents: "none",
          display: "flex",
          alignItems: "center",
          justifyContent: "center",
          zIndex: 10,
        }}
      >
        <svg
          width={ringSize}
          height={ringSize}
          style={{ overflow: "visible", transform: "rotate(-90deg)", filter: "drop-shadow(0 0 8px rgba(56,189,248,0.75))" }}
        >
          <circle cx={ringSize / 2} cy={ringSize / 2} r={r} fill="none" stroke="rgba(56,189,248,0.16)" strokeWidth={2} />
          <circle
            cx={ringSize / 2}
            cy={ringSize / 2}
            r={r}
            fill="none"
            stroke="#38bdf8"
            strokeWidth={sw}
            strokeLinecap="round"
            strokeDasharray={c}
            strokeDashoffset={c * (1 - remaining)}
            style={{ transition: "stroke-dashoffset 0.14s ease-out" }}
          />
        </svg>
      </div>
    );
  }
  if (!active) return null;
  const ringColor = sendMode ? "#38bdf8" : "#fbbf24";
  const ringTint = sendMode ? "rgba(56,189,248,0.18)" : "rgba(251,191,36,0.18)";
  const placeBelow = mascotY - size / 2 < 46;
  const shiftX = mascotX < 76 ? 76 - mascotX : mascotX > 304 ? 304 - mascotX : 0;
  return (
    <div
      style={{
        position: "absolute",
        inset: 0,
        pointerEvents: "none",
        display: "flex",
        alignItems: "center",
        justifyContent: "center",
        zIndex: 10,
      }}
    >
      <div
        style={{
          width: ringSize,
          height: ringSize,
          borderRadius: "50%",
          border: sendMode ? `2.8px solid ${ringColor}` : `2.2px dashed ${ringColor}`,
          boxShadow: `0 0 ${sendMode ? 14 : 10}px ${ringColor}aa`,
          transition: "all 0.2s ease",
        }}
      />
      {badgeText && (
        <div
          style={{
            position: "absolute",
            ...(placeBelow
              ? { bottom: -(Math.round(size * 0.1) + 24) }
              : { top: -(Math.round(size * 0.1) + 24) }),
            transform: shiftX !== 0 ? `translateX(${Math.round(shiftX)}px)` : undefined,
            padding: "3px 9px",
            borderRadius: 999,
            background: `linear-gradient(${ringTint}, ${ringTint}), rgba(10,12,18,0.88)`,
            border: `1.2px solid ${ringColor}`,
            boxShadow: `0 2px 10px ${ringColor}77`,
            color: "#fff",
            fontSize: 10.5,
            fontWeight: 600,
            whiteSpace: "nowrap",
            zIndex: 11,
          }}
        >
          {sendMode ? "✈ " : "📥 "}
          {badgeText}
        </div>
      )}
    </div>
  );
};

export const MicMutedBadge: React.FC<{ size: number; muted: boolean }> = ({ size, muted }) => {
  if (!muted) return null;
  const badgeSize = size <= 44 ? 16 : size <= 76 ? 19 : 22;
  const offset = size <= 48 ? -2 : 2;
  return (
    <div
      style={{
        position: "absolute",
        right: offset,
        bottom: offset,
        width: badgeSize,
        height: badgeSize,
        borderRadius: "50%",
        background: "#eb383d",
        border: "1.5px solid rgba(255,255,255,0.92)",
        boxShadow: "0 2px 8px rgba(235,56,61,0.72)",
        display: "flex",
        alignItems: "center",
        justifyContent: "center",
        pointerEvents: "none",
        zIndex: 12,
      }}
    >
      <svg
        width={Math.round(badgeSize * 0.56)}
        height={Math.round(badgeSize * 0.56)}
        viewBox="0 0 24 24"
        fill="none"
        stroke="#fff"
        strokeWidth="2.4"
        strokeLinecap="round"
        strokeLinejoin="round"
      >
        <line x1="2" y1="2" x2="22" y2="22" />
        <path d="M18.89 13.23A7.12 7.12 0 0 0 19 12v-2" />
        <path d="M5 10v2a7 7 0 0 0 12 5" />
        <path d="M15 9.34V5a3 3 0 0 0-5.68-1.33" />
        <path d="M9 9v3a3 3 0 0 0 5.12 2.12" />
        <line x1="12" y1="19" x2="12" y2="22" />
      </svg>
    </div>
  );
};

/** Voice dictation badge: mic with a ring following the voice level; waveform (yellow) while transcribing. */
export const DictationBadge: React.FC<{ size: number; state: "idle" | "listening" | "transcribing"; level: number }> = ({
  size,
  state,
  level,
}) => {
  if (state === "idle") return null;
  const transcribing = state === "transcribing";
  const tint = transcribing ? "#fab838" : "#29c78f";
  const badgeSize = size <= 44 ? 16 : size <= 76 ? 19 : 22;
  const offset = size <= 48 ? -2 : 2;
  const iconSize = Math.round(badgeSize * 0.56);
  return (
    <div
      style={{
        position: "absolute",
        right: offset,
        bottom: offset,
        width: badgeSize,
        height: badgeSize,
        borderRadius: "50%",
        background: tint,
        border: "1.5px solid rgba(255,255,255,0.92)",
        boxShadow: `0 2px 8px ${tint}b8`,
        display: "flex",
        alignItems: "center",
        justifyContent: "center",
        pointerEvents: "none",
        zIndex: 12,
      }}
    >
      <div
        style={{
          position: "absolute",
          inset: -2,
          borderRadius: "50%",
          border: `2px solid ${tint}8c`,
          transform: `scale(${1 + Math.min(1, level) * 0.9})`,
          transition: "transform 0.12s ease-out",
        }}
      />
      <svg
        width={iconSize}
        height={iconSize}
        viewBox="0 0 24 24"
        fill="none"
        stroke="#fff"
        strokeWidth="2.4"
        strokeLinecap="round"
        strokeLinejoin="round"
      >
        {transcribing ? (
          <path d="M3 12v0M7 8v8M12 4v16M17 8v8M21 12v0" />
        ) : (
          <>
            <rect x="9" y="3" width="6" height="11" rx="3" />
            <path d="M5 11a7 7 0 0 0 14 0M12 18v3" />
          </>
        )}
      </svg>
    </div>
  );
};

export interface DropAndPasteCallbacks {
  petLinkHostRef: React.RefObject<PetLinkHost | null>;
  hoveringFace: boolean;
  onReactionHop: () => void;
  onChime: (sound: "tink" | "pop" | "glass") => void;
  onCard: (text: string, style: CardStyle, tapTarget?: CardTapTarget) => void;
}

export function useOverlayDropAndPaste(cb: DropAndPasteCallbacks) {
  const [dropTargeted, setDropTargeted] = useState(false);
  const [dropSendMode, setDropSendMode] = useState(false);
  const [dropBadgeText, setDropBadgeText] = useState("");
  const holdTimerRef = useRef<number | null>(null);
  const dropSendModeRef = useRef(false);
  const dropTargetedRef = useRef(false);
  const cbRef = useRef(cb);
  cbRef.current = cb;

  const clearHold = () => {
    if (holdTimerRef.current !== null) {
      window.clearTimeout(holdTimerRef.current);
      holdTimerRef.current = null;
    }
    dropTargetedRef.current = false;
    dropSendModeRef.current = false;
    setDropTargeted(false);
    setDropSendMode(false);
    setDropBadgeText("");
  };

  const startHold = () => {
    if (dropTargetedRef.current) return;
    dropTargetedRef.current = true;
    dropSendModeRef.current = false;
    setDropTargeted(true);
    setDropSendMode(false);
    setDropBadgeText(t("В кармашек"));
    const host = cbRef.current.petLinkHostRef.current;
    if (host && host.canSendNow() && host.getOtherPeers().length > 0) {
      holdTimerRef.current = window.setTimeout(() => {
        if (!dropTargetedRef.current) return;
        const snap = host.getSnapshot();
        const target = snap.peers.find((p) => p.peerId === snap.selectedTargetPeerId);
        dropSendModeRef.current = true;
        setDropSendMode(true);
        setDropBadgeText(target ? `→ ${target.name}` : t("Отправить"));
        cbRef.current.onChime("tink");
      }, 850);
    }
  };

  const ingestImageBlob = async (blob: Blob, title: string, sendNow: boolean) => {
    const host = cbRef.current.petLinkHostRef.current;
    const canPush = sendNow && !!host && host.canSendNow() && host.getOtherPeers().length > 0;
    const b64 = await compressBlobToJpegBase64(blob, canPush ? 1024 : 1280, canPush ? 250_000 : 750_000);
    if (!b64) return;
    if (canPush && host) {
      const snap = host.getSnapshot();
      const target = snap.peers.find((p) => p.peerId === snap.selectedTargetPeerId);
      await host.sendImage(b64, null);
      cbRef.current.onCard(
        target
          ? t(`Отправила картинку для ${target.name}`, `Sent image to ${target.name}`)
          : t("Отправила картинку в комнату", "Sent image to room"),
        "praise",
        "miniChat"
      );
      return;
    }
    const item = addShelfImage(b64, title);
    const ocr = await runShelfOcr(item);
    if (ocr) {
      const snippet = ocr.replace(/\n+/g, " ").slice(0, 130);
      cbRef.current.onCard(t(`OCR скопирован в буфер:\n${snippet}`, `OCR copied to clipboard:\n${snippet}`), "praise", "shelf");
    } else {
      cbRef.current.onCard(t(`Поймала картинку «${title}» в кармашек`, `Saved image "${title}" to pocket`), "note", "shelf");
    }
    void maybeOpenSmartDrop(item);
  };

  const maybeOpenSmartDrop = async (item: PetShelfItem) => {
    try {
      const { config } = await loadAIBrainConfig();
      if (config.smartDropAutoAnalyze) {
        await openAiAsk({ mode: "shelf", shelfItemJson: JSON.stringify(item) });
      }
    } catch {
      // ignore
    }
  };

  const handleFilePaths = async (paths: string[], sendNow: boolean) => {
    const cleanPaths = paths.map((p) => p.trim()).filter(Boolean);
    if (!cleanPaths.length) return;
    const host = cbRef.current.petLinkHostRef.current;
    const canPush = sendNow && !!host && host.canSendNow() && host.getOtherPeers().length > 0;
    const snap = host?.getSnapshot();
    const target = snap?.peers.find((p) => p.peerId === snap.selectedTargetPeerId);
    const targetDesc = target ? t(`для ${target.name}`, `to ${target.name}`) : t("в комнату", "to room");
    cbRef.current.onReactionHop();
    cbRef.current.onChime(canPush ? "glass" : "pop");

    if (canPush && host) {
      let sentCount = 0;
      let lastFileName = "";
      let lastErr = "";
      for (const filePath of cleanPaths) {
        const res = await host.sendFilePath(filePath);
        if (res.ok) {
          sentCount += 1;
          lastFileName = res.fileName ?? filePath.split(/[\\/]/).filter(Boolean).pop() ?? filePath;
        } else {
          lastErr = res.error ?? t("ошибка", "error");
        }
      }
      if (sentCount === 1 && cleanPaths.length === 1) {
        cbRef.current.onCard(
          t(`Отправила ${targetDesc}: ${lastFileName}`, `Sent ${targetDesc}: ${lastFileName}`),
          "praise",
          "miniChat"
        );
      } else if (sentCount > 0) {
        const suffix = sentCount < cleanPaths.length ? ` (${sentCount}/${cleanPaths.length})` : ` (${sentCount})`;
        cbRef.current.onCard(
          t(`Отправила файлы ${targetDesc}${suffix}`, `Sent files ${targetDesc}${suffix}`),
          "praise",
          "miniChat"
        );
      } else {
        cbRef.current.onCard(
          t(`Не удалось отправить файл: ${lastErr}`, `Failed to send file: ${lastErr}`),
          "important",
          "miniChat"
        );
      }
    } else {
      let firstItem: PetShelfItem | null = null;
      for (const filePath of cleanPaths) {
        const item = addShelfFile(filePath, false);
        if (!firstItem) firstItem = item;
      }
      if (cleanPaths.length === 1) {
        const name = cleanPaths[0].split(/[\\/]/).filter(Boolean).pop() || cleanPaths[0];
        cbRef.current.onCard(t(`Поймала в кармашек: ${name}`, `Saved to pocket: ${name}`), "praise", "shelf");
        if (firstItem) void maybeOpenSmartDrop(firstItem);
      } else {
        cbRef.current.onCard(
          t(`Поймала в кармашек файлы (${cleanPaths.length})`, `Saved ${cleanPaths.length} files to pocket`),
          "praise",
          "shelf"
        );
      }
    }
  };

  const handleHtmlDrop = async (dt: DataTransfer, sendNow: boolean) => {
    const host = cbRef.current.petLinkHostRef.current;
    const canPush = sendNow && !!host && host.canSendNow() && host.getOtherPeers().length > 0;
    const snap = host?.getSnapshot();
    const target = snap?.peers.find((p) => p.peerId === snap.selectedTargetPeerId);
    const targetDesc = target ? t(`для ${target.name}`, `to ${target.name}`) : t("в комнату", "to room");

    cbRef.current.onReactionHop();
    cbRef.current.onChime(canPush ? "glass" : "pop");

    const imageFiles = Array.from(dt.files ?? []).filter((f) => f.type.startsWith("image/"));
    if (imageFiles.length > 0) {
      for (const imgFile of imageFiles) {
        await ingestImageBlob(imgFile, imgFile.name || t("Картинка"), sendNow);
      }
      return;
    }
    const text = (dt.getData("text/uri-list") || dt.getData("text/plain") || "").trim();
    if (!text) return;
    if (canPush && host) {
      if (text.length > LONG_PASTE_FILE_THRESHOLD) {
        const res = await host.sendTextAsFile(text);
        if (res.ok) {
          cbRef.current.onCard(
            t(`Отправила файлом ${targetDesc}: ${res.fileName ?? "text.txt"}`, `Sent as file ${targetDesc}: ${res.fileName ?? "text.txt"}`),
            "praise",
            "miniChat"
          );
        } else {
          cbRef.current.onCard(
            t(`Не удалось отправить текст файлом: ${res.error ?? ""}`, `Failed to send text file: ${res.error ?? ""}`),
            "important",
            "miniChat"
          );
        }
      } else {
        await host.sendChat(text);
        cbRef.current.onCard(t(`Отправила ${targetDesc}: «${text.slice(0, 80)}»`, `Sent ${targetDesc}: "${text.slice(0, 80)}"`), "praise", "miniChat");
      }
    } else {
      const isUrl = /^https?:\/\//i.test(text);
      const item = isUrl ? addShelfUrl(text) : addShelfText(text);
      cbRef.current.onCard(t(`Сохранила в кармашек: «${text.slice(0, 80)}»`, `Saved to pocket: "${text.slice(0, 80)}"`), "praise", "shelf");
      void maybeOpenSmartDrop(item);
    }
  };

  // Tauri native drag-and-drop (handles Explorer files & folders)
  useEffect(() => {
    if (!isTauriEnv()) return;
    let unlisten: (() => void) | null = null;
    void getCurrentWebview()
      .onDragDropEvent((event) => {
        const p = event.payload;
        if (p.type === "enter" || p.type === "over") {
          startHold();
        } else if (p.type === "leave") {
          clearHold();
        } else if (p.type === "drop") {
          const sendNow = dropSendModeRef.current;
          clearHold();
          if (p.paths && p.paths.length > 0) {
            void handleFilePaths(p.paths, sendNow);
          }
        }
      })
      .then((fn) => {
        unlisten = fn;
      })
      .catch(() => {});
    return () => {
      if (unlisten) unlisten();
      clearHold();
    };
  }, []);

  // Hover Ctrl+V (both global shortcut from Rust when hovering non-focusable pet & local keydown)
  useEffect(() => {
    const triggerHoverPaste = async () => {
      const host = cbRef.current.petLinkHostRef.current;
      const canPush = !!host && host.canSendNow() && host.getOtherPeers().length > 0;
      const snap = host?.getSnapshot();
      const target = snap?.peers.find((p) => p.peerId === snap.selectedTargetPeerId);
      const targetDesc = target ? t(`для ${target.name}`, `to ${target.name}`) : t("в комнату", "to room");
      cbRef.current.onReactionHop();
      cbRef.current.onChime("tink");

      const captured = await readCurrentClipboardContent({
        allowNavigatorClipboard: !isTauriEnv(),
        maxImageSide: canPush ? 1024 : 1280,
        maxImageBytes: canPush ? 250_000 : 750_000,
      });
      if (!captured) return;
      if (captured.kind === "image") {
        if (canPush && host) {
          await host.sendImage(captured.base64, null);
          cbRef.current.onCard(
            target
              ? t(`Отправила картинку для ${target.name}`, `Sent image to ${target.name}`)
              : t("Отправила картинку в комнату", "Sent image to room"),
            "praise",
            "miniChat"
          );
          return;
        }
        const item = addShelfImage(captured.base64, captured.title);
        const ocr = await runShelfOcr(item);
        if (ocr) {
          const snippet = ocr.replace(/\n+/g, " ").slice(0, 130);
          cbRef.current.onCard(
            t(`OCR скопирован в буфер:\n${snippet}`, `OCR copied to clipboard:\n${snippet}`),
            "praise",
            "shelf"
          );
        } else {
          cbRef.current.onCard(
            t(`Поймала картинку «${captured.title}» в кармашек`, `Saved image "${captured.title}" to pocket`),
            "note",
            "shelf"
          );
        }
        void maybeOpenSmartDrop(item);
        return;
      }
      const text = captured.text.trim();
      if (!text) return;
      if (canPush && host) {
        if (text.length > LONG_PASTE_FILE_THRESHOLD) {
          const res = await host.sendTextAsFile(text);
          if (res.ok) {
            cbRef.current.onCard(
              t(
                `Отправила файлом ${targetDesc}: ${res.fileName ?? "text.txt"}`,
                `Sent as file ${targetDesc}: ${res.fileName ?? "text.txt"}`
              ),
              "praise",
              "miniChat"
            );
          } else {
            cbRef.current.onCard(
              t(
                `Не удалось отправить текст файлом: ${res.error ?? ""}`,
                `Failed to send text file: ${res.error ?? ""}`
              ),
              "important",
              "miniChat"
            );
          }
        } else {
          await host.sendChat(text);
          cbRef.current.onCard(t(`Отправила ${targetDesc}: «${text.slice(0, 80)}»`, `Sent ${targetDesc}: "${text.slice(0, 80)}"`), "praise", "miniChat");
        }
      } else {
        const item = captured.kind === "url" ? addShelfUrl(text) : addShelfText(text);
        cbRef.current.onCard(t(`Сохранила в кармашек: «${text.slice(0, 80)}»`, `Saved to pocket: "${text.slice(0, 80)}"`), "note", "shelf");
        void maybeOpenSmartDrop(item);
      }
    };

    const triggerPinClipboardToShelf = async () => {
      const pinned = await pinCurrentClipboardToShelf({ allowNavigatorClipboard: false });
      cbRef.current.onReactionHop();
      if (!pinned) {
        cbRef.current.onChime("tink");
        cbRef.current.onCard(t("Буфер обмена пуст"), "note", "shelf");
        return;
      }
      cbRef.current.onChime("pop");
      if (pinned.kind === "image") {
        cbRef.current.onCard(
          t("Закрепила картинку из буфера в Кармашек", "Pinned clipboard image to Pocket"),
          "praise",
          "shelf"
        );
      } else {
        const snippet = (pinned.text || pinned.title).replace(/\s+/g, " ").slice(0, 80);
        cbRef.current.onCard(
          t(`Закрепила в Кармашек: «${snippet}»`, `Pinned to Pocket: "${snippet}"`),
          "praise",
          "shelf"
        );
      }
    };

    const onKeyDown = (e: KeyboardEvent) => {
      if (!cbRef.current.hoveringFace) return;
      if (!(e.ctrlKey || e.metaKey) || e.key.toLowerCase() !== "v") return;
      e.preventDefault();
      void triggerHoverPaste();
    };
    window.addEventListener("keydown", onKeyDown);

    let unlistenAction: (() => void) | null = null;
    if (isTauriEnv()) {
      void listenAction((act) => {
        if (act?.type === "hoverPaste") void triggerHoverPaste();
        else if (act?.type === "pinClipboardToShelf") void triggerPinClipboardToShelf();
      })
        .then((fn) => {
          unlistenAction = fn;
        })
        .catch(() => {});
    }
    return () => {
      window.removeEventListener("keydown", onKeyDown);
      if (unlistenAction) unlistenAction();
    };
  }, []);

  return {
    dropTargeted,
    dropSendMode,
    dropBadgeText,
    dragHandlers: {
      onDragEnter: (e: React.DragEvent) => {
        e.preventDefault();
        startHold();
      },
      onDragOver: (e: React.DragEvent) => {
        e.preventDefault();
        startHold();
      },
      onDragLeave: () => {
        clearHold();
      },
      onDrop: (e: React.DragEvent) => {
        e.preventDefault();
        const sendNow = dropSendModeRef.current;
        clearHold();
        void handleHtmlDrop(e.dataTransfer, sendNow);
      },
    },
  };
}
