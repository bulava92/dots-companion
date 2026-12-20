import React, { useEffect, useRef, useState } from "react";
import { WindowPinButton } from "./WindowPinButton";
import { DarkSelect, type DarkSelectOption } from "./DarkSelect";
import {
  createPetLinkBridgeClient,
  formatByteCount,
  LONG_PASTE_FILE_THRESHOLD,
  PET_LINK_REACTIONS,
  PET_LINK_STATUSES,
  PetLinkPresenceStatus,
  PetLinkSnapshot,
  QUICK_REACTION_EMOJIS,
} from "../lib/petLink";
import {
  aiReadClipboardImage,
  getBootstrap,
  isTauriEnv,
  listenSettingsUpdated,
  openControlTab,
  openPathInExplorer,
  readFilePreview,
} from "../lib/tauri";
import { base64ToBlob, compressBlobToJpegBase64 } from "../lib/petShelf";
import { AppSettings, CardStyle, EYE_COLORS, PetLinkMessage, PetReplyRef } from "../types/companion";
import { isEnglishUi, useUiLanguage } from "../lib/i18n";
import { IconChat, IconFolder, IconMoreHorizontal, IconSend, IconSliders, IconTrash } from "./Icons";
import { cleanReactionBody, resolveReactionTheme } from "./NotificationCard";
import { PetChatGameCard, PetGameLauncher } from "./PetChatGames";
import { SharedPetChatCard } from "./CustomPetThumb";
import { formatSharedPetPreview, parseSharedPetMessage } from "../lib/customPetShare";

type ChatMode = "chat" | "card";

function formatMsgTime(sec: number): string {
  const d = new Date(sec * 1000);
  return d.toLocaleTimeString(isEnglishUi() ? "en-US" : "ru-RU", { hour: "2-digit", minute: "2-digit" });
}

export const PetChatWindow: React.FC = () => {
  const { t } = useUiLanguage();
  const [settings, setSettings] = useState<AppSettings | null>(null);
  const [mode, setMode] = useState<ChatMode>("chat");
  const [petSnap, setPetSnap] = useState<PetLinkSnapshot>({
    status: "disabled",
    errorText: null,
    peers: [],
    messages: [],
    peerId: "",
  });

  const [chatDraft, setChatDraft] = useState("");
  const [replyingTo, setReplyingTo] = useState<PetReplyRef | null>(null);
  const [highlightedMsgId, setHighlightedMsgId] = useState<string | null>(null);
  const [pickerMsgId, setPickerMsgId] = useState<string | null>(null);
  const [headerMenuOpen, setHeaderMenuOpen] = useState(false);
  const [gameLauncherOpen, setGameLauncherOpen] = useState(false);
  const [reactionsOpen, setReactionsOpen] = useState(false);
  const [reactionCaption, setReactionCaption] = useState("");
  const [cardTitle, setCardTitle] = useState("");
  const [cardText, setCardText] = useState("");
  const [cardStyle, setCardStyle] = useState<CardStyle>("note");
  const [cardSpeak, setCardSpeak] = useState(false);
  const [previewItem, setPreviewItem] = useState<{
    name: string;
    path: string | null;
    kind: "image" | "text" | "binary";
    content: string | null;
    size: number | null;
    truncated?: boolean;
    loading?: boolean;
  } | null>(null);

  const bridgeRef = useRef<ReturnType<typeof createPetLinkBridgeClient> | null>(null);
  const chatEndRef = useRef<HTMLDivElement | null>(null);
  const chatInputRef = useRef<HTMLInputElement | null>(null);
  const msgRefs = useRef<Record<string, HTMLDivElement | null>>({});
  const highlightTimerRef = useRef<number | null>(null);
  const hoveredMsgRef = useRef<PetLinkMessage | null>(null);
  const selectedPreviewMsgRef = useRef<PetLinkMessage | null>(null);
  const moreWrapRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    const load = async () => {
      try {
        const boot = await getBootstrap();
        setSettings(boot.settings);
      } catch {
        // ignore in browser preview
      }
    };
    let active = true;
    void load();
    let unlisten: (() => void) | null = null;
    listenSettingsUpdated(() => void load())
      .then((fn) => {
        if (active) unlisten = fn;
        else fn();
      })
      .catch(() => {});

    const bridge = createPetLinkBridgeClient((snap) => setPetSnap(snap));
    bridgeRef.current = bridge;
    bridge.setChatWindowActive(true);

    const onFocus = () => bridge.setChatWindowActive(document.visibilityState === "visible");
    const onBlur = () => bridge.setChatWindowActive(false);
    const onVisibility = () => bridge.setChatWindowActive(document.visibilityState === "visible" && document.hasFocus());
    window.addEventListener("focus", onFocus);
    window.addEventListener("blur", onBlur);
    document.addEventListener("visibilitychange", onVisibility);

    return () => {
      active = false;
      if (highlightTimerRef.current !== null) {
        window.clearTimeout(highlightTimerRef.current);
        highlightTimerRef.current = null;
      }
      window.removeEventListener("focus", onFocus);
      window.removeEventListener("blur", onBlur);
      document.removeEventListener("visibilitychange", onVisibility);
      if (unlisten) unlisten();
      bridge.setChatWindowActive(false);
      bridge.close();
      bridgeRef.current = null;
    };
  }, []);

  useEffect(() => {
    if (mode === "chat") {
      chatEndRef.current?.scrollIntoView({ behavior: "smooth" });
    }
  }, [petSnap.messages.length, mode]);

  const openPreviewForMessage = async (m: PetLinkMessage) => {
    selectedPreviewMsgRef.current = m;
    const name = m.fileName || (m.kind === "image" ? t("Картинка") : m.text || t("Файл"));
    const path = m.savedFilePath ?? null;
    if (m.imageBase64) {
      setPreviewItem({
        name,
        path,
        kind: "image",
        content: `data:image/jpeg;base64,${m.imageBase64}`,
        size: m.fileSize ?? null,
      });
      if (path) {
        const disk = await readFilePreview(path);
        if (disk && disk.kind === "image" && disk.content) {
          setPreviewItem((cur) => (cur && cur.path === path ? { ...cur, content: disk.content, size: disk.size } : cur));
        }
      }
      return;
    }
    if (!path) return;
    setPreviewItem({ name, path, kind: "binary", content: null, size: m.fileSize ?? null, loading: true });
    const data = await readFilePreview(path);
    if (!data) {
      setPreviewItem((cur) => (cur && cur.path === path ? { ...cur, loading: false } : cur));
      return;
    }
    setPreviewItem((cur) =>
      cur && cur.path === path
        ? { ...cur, kind: data.kind, content: data.content, size: data.size, truncated: data.truncated, loading: false }
        : cur
    );
  };

  const openMessageFile = (m: PetLinkMessage) => {
    selectedPreviewMsgRef.current = m;
    if (m.savedFilePath) {
      void openPathInExplorer(m.savedFilePath, false);
    } else if (m.imageBase64) {
      void openPreviewForMessage(m);
    }
  };

  useEffect(() => {
    if (mode !== "chat") return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape" && previewItem) {
        e.preventDefault();
        setPreviewItem(null);
        return;
      }
      if (e.code === "Space" && !e.ctrlKey && !e.altKey && !e.metaKey) {
        const active = document.activeElement as HTMLElement | null;
        const tag = active?.tagName;
        if (tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT" || active?.isContentEditable) return;
        if (previewItem) {
          e.preventDefault();
          setPreviewItem(null);
          return;
        }
        const target = hoveredMsgRef.current ?? selectedPreviewMsgRef.current;
        if (target && (target.imageBase64 || target.savedFilePath)) {
          e.preventDefault();
          void openPreviewForMessage(target);
        }
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [mode, previewItem]);

  const accent =
    (settings && EYE_COLORS.find((e) => e.id === settings.eyeColor)?.accent) || "#bde0ff";
  const petEnabled = settings ? settings.petLinkEnabled : petSnap.status !== "disabled";
  const lanPeerSet = new Set(petSnap.lanPeerIds ?? []);
  const connected = petSnap.status === "connected" || lanPeerSet.size > 0;
  const otherPeers = petSnap.peers.filter((p) => p.peerId !== petSnap.peerId);
  const selectedTarget = otherPeers.find((p) => p.peerId === petSnap.selectedTargetPeerId) ?? null;
  const myDisplayName =
    settings?.petLinkDisplayName?.trim() || settings?.companionName?.trim() || "Dots";
  const hasDupName = (name: string) =>
    otherPeers.filter((p) => p.name.toLowerCase() === name.toLowerCase()).length > 1;

  const statusLabel =
    petSnap.status === "connected"
      ? t("Подключено")
      : petSnap.status === "connecting"
      ? t("Подключение…")
      : petSnap.status === "error"
      ? t("Ошибка")
      : t("Отключено");

  const statusColor =
    connected
      ? "#4ade80"
      : petSnap.status === "connecting"
      ? "#fbbf24"
      : petSnap.status === "error"
      ? "#f87171"
      : "rgba(173,180,198,0.65)";

  useEffect(() => {
    if (!headerMenuOpen) return;
    const onDown = (e: MouseEvent) => {
      if (moreWrapRef.current?.contains(e.target as Node)) return;
      setHeaderMenuOpen(false);
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setHeaderMenuOpen(false);
    };
    window.addEventListener("mousedown", onDown, true);
    window.addEventListener("keydown", onKey, true);
    return () => {
      window.removeEventListener("mousedown", onDown, true);
      window.removeEventListener("keydown", onKey, true);
    };
  }, [headerMenuOpen]);

  useEffect(() => {
    setReplyingTo(null);
    setPickerMsgId(null);
  }, [petSnap.activeRoomId]);

  useEffect(() => {
    if (!pickerMsgId) return;
    const onDocClick = () => setPickerMsgId(null);
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") setPickerMsgId(null);
    };
    window.addEventListener("click", onDocClick);
    window.addEventListener("keydown", onKeyDown);
    return () => {
      window.removeEventListener("click", onDocClick);
      window.removeEventListener("keydown", onKeyDown);
    };
  }, [pickerMsgId]);

  const startReply = (m: PetLinkMessage) => {
    let preview = "";
    if (m.kind === "file" && m.fileName) {
      preview = `📄 ${m.fileName}`;
    } else if (m.kind === "image") {
      const cap = (m.text || "").trim();
      preview = !cap || cap === "Картинка" || cap === "Image" ? `🖼 ${t("Картинка")}` : `🖼 ${cap}`;
    } else {
      preview = (m.title ? `${m.title}: ${m.text}` : m.text).replace(/\s+/g, " ").trim().slice(0, 140);
    }
    if (!preview) return;
    setReplyingTo({ id: m.id, senderName: m.senderName, text: preview });
    chatInputRef.current?.focus();
  };

  const jumpToMessage = (id: string) => {
    const el = msgRefs.current[id];
    if (el) el.scrollIntoView({ behavior: "smooth", block: "center" });
    setHighlightedMsgId(id);
    if (highlightTimerRef.current !== null) window.clearTimeout(highlightTimerRef.current);
    highlightTimerRef.current = window.setTimeout(() => {
      setHighlightedMsgId((cur) => (cur === id ? null : cur));
    }, 1200);
  };

  const submitChat = () => {
    const clean = chatDraft.trim();
    if (!clean || !connected) return;
    const activeReply = replyingTo;
    setReplyingTo(null);
    bridgeRef.current?.notifyTyping(false);
    bridgeRef.current?.sendChat(clean, null, activeReply);
    setChatDraft("");
    requestAnimationFrame(() => chatInputRef.current?.focus());
  };

  const submitCard = () => {
    const clean = cardText.trim();
    if (!clean || !connected) return;
    bridgeRef.current?.sendCard(cardTitle.trim() || null, clean, cardStyle, cardSpeak);
    setCardTitle("");
    setCardText("");
  };

  const roomOptions: DarkSelectOption[] = [
    ...(petSnap.rooms ?? []).map((room) => {
      const cnt = (petSnap.peersByRoom?.[room.id] ?? []).filter(
        (p) => p.peerId !== petSnap.peerId
      ).length;
      const unr = petSnap.unreadByRoom?.[room.id] ?? 0;
      const badgeParts: string[] = [];
      if (cnt > 0) badgeParts.push(String(cnt));
      if (unr > 0) badgeParts.push(`+${unr}`);
      const isJoined =
        connected &&
        (!petSnap.joinedRoomIds?.length || petSnap.joinedRoomIds.includes(room.id));
      const roomLabel = room.isPublic ? `🌐 ${room.name}` : room.name;
      return {
        value: room.id,
        label: roomLabel,
        shortLabel: roomLabel,
        dotColor: isJoined ? "#4ade80" : statusColor,
        badge: badgeParts.length > 0 ? badgeParts.join(" · ") : undefined,
      };
    }),
    ...(!(petSnap.rooms ?? []).some((r) => r.isPublic)
      ? [
          {
            value: "__add_public__",
            label: `+ ${t("Общая комната")}`,
          },
        ]
      : []),
  ];

  const statusOptions: DarkSelectOption[] = PET_LINK_STATUSES.map((s) => ({
    value: s.id,
    label: t(s.title),
    shortLabel: t(s.shortTitle),
    dotColor: s.color,
  }));

  const cardStyleOptions: DarkSelectOption[] = [
    { value: "note", label: t("Заметка"), dotColor: "#bde0ff" },
    { value: "praise", label: t("Похвала"), dotColor: "#4ade80" },
    { value: "reminder", label: t("Напоминание"), dotColor: "#fbbf24" },
    { value: "important", label: t("Важно"), dotColor: "#f87171" },
  ];

  return (
    <div
      className="pc-shell"
      style={{ ["--cc-accent" as string]: accent }}
    >
      <div className="pc-toolbar">
        <div className="pc-title-inline" title={statusLabel}>
          {(petSnap.rooms?.length ?? 0) > 0 ? (
            <DarkSelect
              className="pc-room-select"
              value={petSnap.activeRoomId ?? petSnap.rooms?.[0]?.id ?? ""}
              options={roomOptions}
              triggerDotColor={statusColor}
              title={`${t("Переключить комнату")} · ${statusLabel}`}
              menuAlign="left"
              menuMinWidth={168}
              onChange={(val) => {
                if (val === "__add_public__") {
                  bridgeRef.current?.addPublicRoom();
                } else {
                  bridgeRef.current?.selectRoom(val);
                }
              }}
            />
          ) : (
            <>
              <span className="pc-status-dot" style={{ background: statusColor }} />
              <span className="pc-title-text">{t("Мини-чат")}</span>
            </>
          )}
        </div>
        <div className="pc-header-right">
          <DarkSelect
            className="pc-presence-select"
            value={petSnap.myStatus ?? "free"}
            options={statusOptions}
            title={t("Твой статус для собеседника")}
            menuAlign="right"
            menuMinWidth={148}
            onChange={(val) =>
              bridgeRef.current?.setMyStatus(val as PetLinkPresenceStatus)
            }
          />
          <div className="pc-header-actions">
            <WindowPinButton storageKey="dots-pin-petchat" accent={accent} />
            <div className="pc-more-wrap" ref={moreWrapRef}>
              <button
                type="button"
                className={`win-icon-btn${headerMenuOpen ? " is-active" : ""}`}
                title={t("Действия чата")}
                aria-haspopup="menu"
                aria-expanded={headerMenuOpen}
                onClick={() => setHeaderMenuOpen((v) => !v)}
              >
                <IconMoreHorizontal size={14} />
              </button>
              {headerMenuOpen && (
                <div className="pc-more-menu" role="menu">
                  <button
                    type="button"
                    className="pc-more-item"
                    onClick={() => {
                      setHeaderMenuOpen(false);
                      void openControlTab("petlink");
                    }}
                  >
                    <IconSliders size={12} />
                    <span>{t("Настройки…")}</span>
                  </button>
                  {petSnap.messages.length > 0 && (
                    <button
                      type="button"
                      className="pc-more-item is-danger"
                      onClick={() => {
                        setHeaderMenuOpen(false);
                        bridgeRef.current?.clearHistory();
                      }}
                    >
                      <IconTrash size={12} />
                      <span>{t("Очистить историю чата")}</span>
                    </button>
                  )}
                </div>
              )}
            </div>
          </div>
        </div>
      </div>

      {otherPeers.length === 1 && (() => {
        const peer = otherPeers[0];
        const stId = petSnap.peerStatuses?.[peer.peerId] ?? "free";
        const stMeta =
          PET_LINK_STATUSES.find((s) => s.id === stId) ?? PET_LINK_STATUSES[0];
        const isLan = lanPeerSet.has(peer.peerId);
        const isTyping = Boolean(petSnap.typingPeers?.[peer.peerId]);
        return (
          <div className="pc-peer-single">
            <span className="pc-peer-dot" style={{ background: isTyping ? accent : stMeta.color }} />
            <span className="pc-peer-single-name">{peer.name}</span>
            <span className="pc-peer-single-sep">·</span>
            <span className={`pc-peer-single-status ${isTyping ? "pc-peer-typing" : ""}`}>
              {isTyping ? t("печатает…", "typing…") : t(stMeta.shortTitle)}
            </span>
            {isLan && (
              <span className="pc-peer-lan" title={t("Напрямую по локальной сети (LAN P2P)")}>
                ⚡
              </span>
            )}
          </div>
        );
      })()}

      {otherPeers.length > 1 && (
        <div className="pc-peers-bar">
          <button
            type="button"
            className={`pc-peer-chip pc-peer-btn ${!selectedTarget ? "is-selected" : ""}`}
            onClick={() => bridgeRef.current?.setTargetPeer(null)}
            title={t("Отправлять всем в комнате")}
          >
            {t("Все")} ({otherPeers.length})
          </button>
          {otherPeers.map((peer) => {
            const stId = petSnap.peerStatuses?.[peer.peerId] ?? "free";
            const stMeta =
              PET_LINK_STATUSES.find((s) => s.id === stId) ?? PET_LINK_STATUSES[0];
            const isSelected = petSnap.selectedTargetPeerId === peer.peerId;
            const isLan = lanPeerSet.has(peer.peerId);
            const isTyping = Boolean(petSnap.typingPeers?.[peer.peerId]);
            const label = hasDupName(peer.name)
              ? `${peer.name} · ${peer.platform === "macos" ? "Mac" : "Win"}`
              : peer.name;
            return (
              <button
                key={peer.peerId}
                type="button"
                className={`pc-peer-chip pc-peer-btn ${isSelected ? "is-selected" : ""}`}
                onClick={() => bridgeRef.current?.setTargetPeer(isSelected ? null : peer.peerId)}
                title={
                  isSelected
                    ? t("Снять личный выбор (писать всем)")
                    : t(
                        `Писать лично для ${peer.name}${isLan ? " (напрямую по LAN P2P)" : ""}`,
                        `Direct message ${peer.name}${isLan ? " (direct LAN P2P)" : ""}`
                      )
                }
              >
                <span className="pc-peer-dot" style={{ background: isTyping ? accent : stMeta.color }} />
                {label}
                {isLan && <span className="pc-peer-lan">⚡</span>}
                <span className={`pc-peer-plat ${isTyping ? "pc-peer-typing" : ""}`}>
                  {isTyping ? t("печатает…", "typing…") : t(stMeta.shortTitle)}
                </span>
              </button>
            );
          })}
        </div>
      )}

      {(!petEnabled || !connected) && (
        <div className="pc-banner">
          <span className="pc-banner-text">
            {petEnabled ? t("Нет подключения к комнате") : t("Связь питомцев выключена")}
          </span>
          <div className="pc-banner-actions">
            {petEnabled && (
              <button
                type="button"
                className="win-pill-btn is-accent"
                onClick={() => bridgeRef.current?.connect()}
              >
                {t("Подключить")}
              </button>
            )}
            <button
              type="button"
              className="win-pill-btn"
              onClick={() => void openControlTab("petlink")}
            >
              {t("Настройки")}
            </button>
          </div>
        </div>
      )}

      <div className="win-segmented" role="tablist">
        {(
          [
            ["chat", t("Чат")],
            ["card", t("Карточка")],
          ] as [ChatMode, string][]
        ).map(([id, label]) => (
          <button
            key={id}
            type="button"
            role="tab"
            aria-selected={mode === id}
            className={`win-seg-tab${mode === id ? " is-active" : ""}`}
            onClick={() => setMode(id)}
          >
            {label}
          </button>
        ))}
      </div>

      {mode === "chat" && (
        <div className="pc-chat-pane">
          <div className="pc-messages-wrap">
          <div className="pc-messages">
            {petSnap.messages.length === 0 ? (
              <div className="pc-empty">
                <div className="pc-empty-icon">
                  <IconChat size={19} />
                </div>
                <div className="pc-empty-title">{t("Сообщений пока нет")}</div>
                <div className="pc-empty-sub">
                  {t("Напиши привет или отправь быструю реакцию ниже")}
                </div>
              </div>
            ) : (
              petSnap.messages.slice(-40).map((m) => {
                const rxTheme = m.kind === "reaction" ? resolveReactionTheme(m.effect, m.text, true) : null;
                const rxBody = rxTheme ? cleanReactionBody(rxTheme, m.text, t) : null;
                return (
                <div
                  key={m.id}
                  ref={(el) => { msgRefs.current[m.id] = el; }}
                  className={`pc-msg ${m.direction === "out" ? "is-out" : "is-in"}${rxTheme ? " is-reaction" : ""}${highlightedMsgId === m.id ? " is-highlighted" : ""}`}
                  style={
                    rxTheme
                      ? ({
                          ["--rx-accent" as string]: rxTheme.accent,
                          ["--rx-secondary" as string]: rxTheme.secondary,
                        } as React.CSSProperties)
                      : undefined
                  }
                  onMouseEnter={() => { hoveredMsgRef.current = m; }}
                  onMouseLeave={() => { if (hoveredMsgRef.current?.id === m.id) hoveredMsgRef.current = null; }}
                  onDoubleClick={() => startReply(m)}
                >
                  <div className="pc-msg-meta">
                    <span className="pc-msg-sender" style={rxTheme ? { color: rxTheme.accent } : undefined}>
                      {m.direction === "out" ? t("Ты") : m.senderName}
                    </span>
                    {m.toName && (
                      <span className="pc-msg-kind" style={{ color: rxTheme?.accent ?? accent }}>
                        {m.direction === "out" ? `${t("лично")} → ${m.toName}` : t("лично")}
                      </span>
                    )}
                    {m.kind === "card" && (
                      <span className="pc-msg-kind">{t("карточка")}</span>
                    )}
                    {m.transport === "lan" && (
                      <span className="pc-msg-kind" style={{ color: "#4ade80" }}>
                        LAN
                      </span>
                    )}
                    <span className="pc-msg-time">{formatMsgTime(m.at)}</span>
                    <button
                      type="button"
                      className={`pc-msg-react${pickerMsgId === m.id ? " is-open" : ""}`}
                      title={t("Реакция", "React")}
                      onClick={(e) => {
                        e.stopPropagation();
                        setPickerMsgId((cur) => (cur === m.id ? null : m.id));
                      }}
                    >
                      😊
                    </button>
                    <button
                      type="button"
                      className="pc-msg-reply"
                      title={t("Ответить", "Reply")}
                      onClick={() => startReply(m)}
                    >
                      ↩
                    </button>
                    <button
                      type="button"
                      className="pc-msg-del"
                      title={t("Удалить сообщение")}
                      onClick={() => bridgeRef.current?.deleteMessage(m.id)}
                    >
                      ×
                    </button>
                  </div>
                  {m.replyToText && (
                    <button
                      type="button"
                      className="pc-reply-quote"
                      onClick={() => { if (m.replyToId) jumpToMessage(m.replyToId); }}
                    >
                      {m.replyToSender && <span className="pc-reply-quote-sender">{m.replyToSender}</span>}
                      <span className="pc-reply-quote-text">{formatSharedPetPreview(m.replyToText)}</span>
                    </button>
                  )}
                  {m.imageBase64 && (
                    <div className="pc-img-wrap">
                      <img
                        src={`data:image/jpeg;base64,${m.imageBase64}`}
                        alt={m.text || t("Картинка")}
                        className="pc-img-thumb"
                        title={t("Открыть (Пробел — предпросмотр)", "Open (Space — preview)")}
                        onClick={(e) => {
                          e.stopPropagation();
                          openMessageFile(m);
                        }}
                        onDoubleClick={(e) => e.stopPropagation()}
                      />
                      <div className="pc-img-actions">
                        <button
                          type="button"
                          className="pc-img-reveal-btn"
                          title={t("Быстрый просмотр (Пробел)", "Quick preview (Space)")}
                          onClick={(e) => {
                            e.stopPropagation();
                            void openPreviewForMessage(m);
                          }}
                        >
                          👁
                        </button>
                        {m.savedFilePath && (
                          <button
                            type="button"
                            className="pc-img-reveal-btn"
                            title={t("Показать в Проводнике")}
                            onClick={(e) => {
                              e.stopPropagation();
                              void openPathInExplorer(m.savedFilePath!, true);
                            }}
                          >
                            <IconFolder size={12} />
                          </button>
                        )}
                      </div>
                    </div>
                  )}
                  {m.kind === "game" && m.gameState ? (
                    <PetChatGameCard
                      gameState={m.gameState}
                      myPeerId={petSnap.peerId}
                      myName={myDisplayName}
                      connected={connected}
                      toPeerId={
                        m.toPeerId && m.toPeerId !== petSnap.peerId
                          ? m.toPeerId
                          : selectedTarget?.peerId ?? null
                      }
                      onAction={(payload, targetId) =>
                        bridgeRef.current?.sendGameAction(payload, targetId)
                      }
                    />
                  ) : m.kind === "file" ? (
                    <div className="pc-file-row">
                      <button
                        type="button"
                        className="pc-file-open-btn"
                        disabled={!m.savedFilePath}
                        title={m.savedFilePath ? t("Открыть файл (Пробел — предпросмотр)", "Open file (Space — preview)") : ""}
                        onClick={(e) => {
                          e.stopPropagation();
                          openMessageFile(m);
                        }}
                        onDoubleClick={(e) => e.stopPropagation()}
                      >
                        <span style={{ fontSize: 15 }}>{m.fileName?.endsWith(".zip") ? "🗜️" : "📄"}</span>
                        <div style={{ minWidth: 0, flex: 1, textAlign: "left" }}>
                          <div className="pc-msg-text" style={{ fontWeight: 600 }}>
                            {m.fileName ?? m.text}
                          </div>
                          {typeof m.fileSize === "number" && (
                            <div style={{ fontSize: 10.5, opacity: 0.6 }}>
                              {formatByteCount(m.fileSize)}
                            </div>
                          )}
                        </div>
                      </button>
                      {m.savedFilePath && (
                        <>
                          <button
                            type="button"
                            className="pc-file-reveal-btn"
                            title={t("Быстрый просмотр (Пробел)", "Quick preview (Space)")}
                            onClick={() => void openPreviewForMessage(m)}
                          >
                            👁
                          </button>
                          <button
                            type="button"
                            className="pc-file-reveal-btn"
                            title={t("Показать в Проводнике")}
                            onClick={() => void openPathInExplorer(m.savedFilePath!, true)}
                          >
                            <IconFolder size={12} />
                          </button>
                        </>
                      )}
                    </div>
                  ) : rxTheme && rxBody ? (
                    <div className="pc-rx-row">
                      <div
                        className="pc-rx-medallion"
                        style={{
                          background: `linear-gradient(135deg, ${rxTheme.accent}4d, ${rxTheme.secondary}24)`,
                          borderColor: `${rxTheme.accent}b3`,
                          boxShadow: `0 0 10px ${rxTheme.accent}55`,
                        }}
                      >
                        {rxTheme.emoji}
                      </div>
                      <div className="pc-rx-texts">
                        <div className="pc-rx-title">{rxBody.primary}</div>
                        {rxBody.subtitle && rxBody.subtitle.toLowerCase() !== t("Реакция", "Reaction").toLowerCase() && (
                          <div className="pc-rx-sub" style={{ color: rxTheme.accent }}>
                            {rxBody.subtitle}
                          </div>
                        )}
                      </div>
                    </div>
                  ) : parseSharedPetMessage(m.text) ? (
                    <SharedPetChatCard pet={parseSharedPetMessage(m.text)!} isOut={m.direction === "out"} />
                  ) : (
                    (m.kind !== "image" || (m.text && m.text !== "Картинка" && m.text !== "Image")) && (
                      <div className="pc-msg-text">
                        {m.title ? `${m.title}: ${m.text}` : m.text}
                      </div>
                    )
                  )}
                  {pickerMsgId === m.id && (
                    <div
                      className="pc-reaction-picker"
                      role="menu"
                      aria-label={t("Выбрать реакцию", "Pick a reaction")}
                      onClick={(e) => e.stopPropagation()}
                    >
                      {QUICK_REACTION_EMOJIS.map((emoji) => {
                        const isMine = Boolean(m.reactions?.[emoji]?.includes(petSnap.peerId));
                        return (
                          <button
                            key={emoji}
                            type="button"
                            className={`pc-reaction-pick-btn${isMine ? " is-mine" : ""}`}
                            title={emoji}
                            onClick={() => {
                              bridgeRef.current?.toggleMessageReaction(
                                m.id,
                                emoji,
                                petSnap.activeRoomId
                              );
                              setPickerMsgId(null);
                            }}
                          >
                            {emoji}
                          </button>
                        );
                      })}
                    </div>
                  )}
                  {m.reactions && Object.keys(m.reactions).length > 0 && (
                    <div className="pc-msg-reactions">
                      {Object.entries(m.reactions)
                        .filter(([, peers]) => Array.isArray(peers) && peers.length > 0)
                        .map(([emoji, peers]) => {
                          const isMine = peers.includes(petSnap.peerId);
                          return (
                            <button
                              key={emoji}
                              type="button"
                              className={`pc-reaction-pill${isMine ? " is-mine" : ""}`}
                              title={
                                isMine
                                  ? t("Убрать реакцию", "Remove reaction")
                                  : t("Поставить реакцию", "Add reaction")
                              }
                              onClick={() =>
                                bridgeRef.current?.toggleMessageReaction(
                                  m.id,
                                  emoji,
                                  petSnap.activeRoomId
                                )
                              }
                            >
                              <span className="pc-reaction-emoji">{emoji}</span>
                              {peers.length > 1 && (
                                <span className="pc-reaction-count">{peers.length}</span>
                              )}
                            </button>
                          );
                        })}
                    </div>
                  )}
                </div>
                );
              })
            )}
            <div ref={chatEndRef} />
          </div>
          </div>

          {petSnap.activeTransfers && petSnap.activeTransfers.length > 0 && (
            <div style={{ padding: "4px 14px", display: "flex", flexDirection: "column", gap: 5 }}>
              {petSnap.activeTransfers.map((tr) => {
                const pct = tr.totalBytes > 0 ? Math.min(100, Math.round((tr.transferredBytes / tr.totalBytes) * 100)) : 0;
                return (
                  <div
                    key={tr.id}
                    style={{
                      padding: "6px 10px",
                      borderRadius: 9,
                      background: "rgba(255,255,255,0.06)",
                      display: "flex",
                      flexDirection: "column",
                      gap: 4,
                    }}
                  >
                    <div style={{ display: "flex", alignItems: "center", gap: 6, fontSize: 11 }}>
                      <span style={{ color: accent }}>{tr.direction === "out" ? "⬆" : "⬇"}</span>
                      <span style={{ fontWeight: 600, color: "#fff", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap", flex: 1 }}>
                        {tr.fileName}
                      </span>
                      <span style={{ fontSize: 10, opacity: 0.65, flexShrink: 0 }}>
                        {pct}% · {formatByteCount(tr.transferredBytes)} / {formatByteCount(tr.totalBytes)}
                      </span>
                    </div>
                    <div style={{ height: 4, borderRadius: 99, background: "rgba(255,255,255,0.10)", overflow: "hidden" }}>
                      <div
                        style={{
                          width: `${Math.max(2, pct)}%`,
                          height: "100%",
                          background: accent,
                          transition: "width 0.2s ease",
                        }}
                      />
                    </div>
                  </div>
                );
              })}
            </div>
          )}

          <div className="pc-quick-reactions">
            {PET_LINK_REACTIONS.slice(0, 5).map((r) => (
              <button
                key={r.effect}
                type="button"
                className="pc-quick-chip"
                disabled={!connected}
                onClick={() => bridgeRef.current?.sendReaction(r.effect, null)}
              >
                {t(r.title)}
              </button>
            ))}
            <button
              type="button"
              className={`pc-quick-chip ${reactionsOpen ? "is-active" : ""}`}
              onClick={() => {
                setGameLauncherOpen(false);
                setReactionsOpen((v) => !v);
              }}
            >
              {t("Все реакции", "All reactions")}
            </button>
          </div>

          {replyingTo && (
            <div className="pc-reply-bar">
              <div className="pc-reply-bar-accent" />
              <div className="pc-reply-bar-body">
                <div className="pc-reply-bar-sender">{replyingTo.senderName}</div>
                <div className="pc-reply-bar-text">{replyingTo.text}</div>
              </div>
              <button
                type="button"
                className="pc-reply-bar-close"
                title={t("Отменить ответ", "Cancel reply")}
                onClick={() => setReplyingTo(null)}
              >
                ×
              </button>
            </div>
          )}

          <div className="pc-composer">
            {reactionsOpen && (
              <div className="pc-reactions-popover" role="dialog" aria-label={t("Реакции")}>
                <div className="pc-reactions-popover-head">
                  <span className="pc-reactions-popover-title">
                    {t("Анимация у другого питомца")}
                  </span>
                  <button
                    type="button"
                    className="pc-reply-bar-close"
                    aria-label={t("Закрыть", "Close")}
                    onClick={() => setReactionsOpen(false)}
                  >
                    ×
                  </button>
                </div>
                <input
                  className="cc-input"
                  placeholder={t("Короткая подпись (необязательно)")}
                  value={reactionCaption}
                  onChange={(e) => setReactionCaption(e.target.value)}
                />
                <div className="pc-reactions-grid">
                  {PET_LINK_REACTIONS.map((r) => (
                    <button
                      key={r.effect}
                      type="button"
                      className="pc-reaction-tile"
                      disabled={!connected}
                      onClick={() => {
                        bridgeRef.current?.sendReaction(
                          r.effect,
                          reactionCaption.trim() || null
                        );
                        setReactionCaption("");
                        setReactionsOpen(false);
                      }}
                    >
                      <span className="pc-reaction-title">{t(r.title)}</span>
                    </button>
                  ))}
                </div>
              </div>
            )}
            {gameLauncherOpen && (
              <PetGameLauncher
                myPeerId={petSnap.peerId}
                myName={myDisplayName}
                connected={connected}
                onStartGame={(payload) =>
                  bridgeRef.current?.sendGameAction(payload, selectedTarget?.peerId ?? null)
                }
                onClose={() => setGameLauncherOpen(false)}
              />
            )}
            <div className="pc-composer-row">
              <button
                type="button"
                className={`pc-game-btn${gameLauncherOpen ? " is-open" : ""}`}
                disabled={!connected}
                title={t("Мини-игры")}
                aria-label={t("Мини-игры")}
                onClick={() => {
                  setReactionsOpen(false);
                  setGameLauncherOpen((v) => !v);
                }}
              >
                <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
                  <rect x="2" y="6" width="20" height="12" rx="6" />
                  <path d="M8 10v4M6 12h4" />
                  <circle cx="15.5" cy="11" r="0.8" fill="currentColor" stroke="none" />
                  <circle cx="17.5" cy="13" r="0.8" fill="currentColor" stroke="none" />
                </svg>
              </button>
              <div className="pc-composer-capsule">
              <input
                ref={chatInputRef}
                className="pc-composer-input"
                placeholder={
                  selectedTarget
                    ? t(`Лично для ${selectedTarget.name}…`, `Direct to ${selectedTarget.name}…`)
                    : otherPeers.length > 1
                    ? t("Написать всем… (@имя для лички)")
                    : t("Написать питомцу…")
                }
                value={chatDraft}
                onChange={(e) => {
                  const val = e.target.value;
                  setChatDraft(val);
                  bridgeRef.current?.notifyTyping(val.trim().length > 0);
                }}
                onPaste={(e) => {
                  if (!connected) return;
                  const items = Array.from(e.clipboardData?.items ?? []);
                  const files = Array.from(e.clipboardData?.files ?? []);
                  const imgFile =
                    items
                      .find((it) => it.kind === "file" && it.type.startsWith("image/"))
                      ?.getAsFile() ??
                    files.find(
                      (f) => f.type.startsWith("image/") || /\.(png|jpe?g|webp|gif|bmp)$/i.test(f.name)
                    ) ??
                    null;
                  const targetPeerId = selectedTarget?.peerId ?? null;
                  if (imgFile) {
                    e.preventDefault();
                    void compressBlobToJpegBase64(imgFile, 1024, 250_000).then((b64) => {
                      if (b64) bridgeRef.current?.sendImage(b64, null, targetPeerId);
                    });
                    return;
                  }
                  const pasted = e.clipboardData?.getData("text/plain") ?? "";
                  if (!pasted && isTauriEnv()) {
                    void aiReadClipboardImage().then(async (nativeImg) => {
                      if (!nativeImg) return;
                      const blob = base64ToBlob(nativeImg);
                      if (!blob) return;
                      const b64 = await compressBlobToJpegBase64(blob, 1024, 250_000);
                      if (b64) bridgeRef.current?.sendImage(b64, null, targetPeerId);
                    });
                    return;
                  }
                  if (pasted.length > LONG_PASTE_FILE_THRESHOLD) {
                    e.preventDefault();
                    bridgeRef.current?.notifyTyping(false);
                    bridgeRef.current?.sendTextAsFile(pasted, targetPeerId);
                  }
                }}
                onKeyDown={(e) => {
                  if (e.key === "Enter") submitChat();
                  else if (e.key === "Escape" && replyingTo) setReplyingTo(null);
                }}
              />
              <button
                type="button"
                className="pc-send-circle"
                disabled={!connected || !chatDraft.trim()}
                onClick={submitChat}
                aria-label={t("Отправить")}
              >
                <IconSend size={13} />
              </button>
              </div>
            </div>
          </div>
        </div>
      )}

      {mode === "card" && (
        <div className="pc-scroll-pane">
          <section className="cc-card">
            <h2 className="cc-card-title">{t("Отправить карточку")}</h2>
            <p className="cc-card-sub">
              {t("Прилетит в визор-пузырь с твоим именем и кнопкой «Ответить»")}
            </p>
            <div className="pc-card-form">
              <input
                className="cc-input"
                placeholder={t("Заголовок (опционально)")}
                value={cardTitle}
                onChange={(e) => setCardTitle(e.target.value)}
              />
              <textarea
                className="cc-input pc-textarea"
                rows={4}
                placeholder={t("Текст карточки…")}
                value={cardText}
                onChange={(e) => setCardText(e.target.value)}
              />
              <div className="cc-row-between">
                <span className="cc-field-label">{t("Стиль")}</span>
                <DarkSelect
                  value={cardStyle}
                  options={cardStyleOptions}
                  menuAlign="right"
                  menuMinWidth={144}
                  onChange={(val) => setCardStyle(val as CardStyle)}
                />
              </div>
              <label className="pc-check-row">
                <input
                  type="checkbox"
                  checked={cardSpeak}
                  onChange={(e) => setCardSpeak(e.target.checked)}
                />
                <span>{t("Озвучить карточку у получателя")}</span>
              </label>
              <button
                type="button"
                className="cc-cta-primary"
                disabled={!connected || !cardText.trim()}
                onClick={submitCard}
              >
                <IconSend size={13} />
                {t("Отправить карточку")}
              </button>
            </div>
          </section>
        </div>
      )}

      {previewItem && (
        <div
          className="pc-preview-overlay"
          role="dialog"
          aria-modal="true"
          onClick={() => setPreviewItem(null)}
        >
          <div className="pc-preview-card" onClick={(e) => e.stopPropagation()}>
            <div className="pc-preview-head">
              <div className="pc-preview-title" title={previewItem.name}>
                <span>{previewItem.name}</span>
                {typeof previewItem.size === "number" && (
                  <span className="pc-preview-size">{formatByteCount(previewItem.size)}</span>
                )}
              </div>
              <div className="pc-preview-actions">
                {previewItem.path && (
                  <>
                    <button
                      type="button"
                      className="pc-preview-btn"
                      onClick={() => void openPathInExplorer(previewItem.path!, false)}
                    >
                      {t("Открыть", "Open")}
                    </button>
                    <button
                      type="button"
                      className="pc-preview-btn"
                      title={t("Показать в Проводнике")}
                      onClick={() => void openPathInExplorer(previewItem.path!, true)}
                    >
                      <IconFolder size={12} />
                    </button>
                  </>
                )}
                <button
                  type="button"
                  className="pc-preview-close"
                  title={t("Закрыть")}
                  onClick={() => setPreviewItem(null)}
                >
                  ×
                </button>
              </div>
            </div>
            <div className="pc-preview-body">
              {previewItem.loading ? (
                <div className="pc-preview-empty">{t("Загрузка…", "Loading…")}</div>
              ) : previewItem.kind === "image" && previewItem.content ? (
                <img src={previewItem.content} alt={previewItem.name} className="pc-preview-img" />
              ) : previewItem.kind === "text" && previewItem.content !== null ? (
                <pre className="pc-preview-text">
                  {previewItem.content}
                  {previewItem.truncated ? `\n\n… ${t("показаны первые 64 КБ", "showing first 64 KB")}` : ""}
                </pre>
              ) : (
                <div className="pc-preview-empty">
                  <div style={{ fontSize: 36, marginBottom: 8 }}>📄</div>
                  <div style={{ fontWeight: 600, marginBottom: 4 }}>{previewItem.name}</div>
                  <div style={{ opacity: 0.65, fontSize: 11.5 }}>
                    {t("Предпросмотр недоступен для этого типа файла", "Preview is not available for this file type")}
                  </div>
                </div>
              )}
            </div>
            <div className="pc-preview-foot">Space / Esc — {t("закрыть", "close")}</div>
          </div>
        </div>
      )}
    </div>
  );
};
