import React, { useEffect, useRef, useState } from "react";
import { getCurrentWindow } from "@tauri-apps/api/window";
import {
  createPetLinkBridgeClient,
  formatByteCount,
  PET_LINK_REACTIONS,
  PET_LINK_STATUSES,
  PetLinkPresenceStatus,
  PetLinkSnapshot,
} from "../lib/petLink";
import { getBootstrap, listenSettingsUpdated, openControlTab, openPathInExplorer } from "../lib/tauri";
import { AppSettings, CardStyle, EYE_COLORS } from "../types/companion";
import { IconFolder, IconPets, IconSend, IconSliders, IconTrash } from "./Icons";

type ChatMode = "chat" | "reactions" | "card";

function formatMsgTime(sec: number): string {
  const d = new Date(sec * 1000);
  return d.toLocaleTimeString("ru-RU", { hour: "2-digit", minute: "2-digit" });
}

export const PetChatWindow: React.FC = () => {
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
  const [reactionCaption, setReactionCaption] = useState("");
  const [cardTitle, setCardTitle] = useState("");
  const [cardText, setCardText] = useState("");
  const [cardStyle, setCardStyle] = useState<CardStyle>("note");
  const [cardSpeak, setCardSpeak] = useState(false);

  const bridgeRef = useRef<ReturnType<typeof createPetLinkBridgeClient> | null>(null);
  const chatEndRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    const load = async () => {
      try {
        const boot = await getBootstrap();
        setSettings(boot.settings);
      } catch {
        // ignore in browser preview
      }
    };
    void load();
    let unlisten: (() => void) | null = null;
    listenSettingsUpdated(() => void load())
      .then((fn) => {
        unlisten = fn;
      })
      .catch(() => {});

    const bridge = createPetLinkBridgeClient((snap) => setPetSnap(snap));
    bridgeRef.current = bridge;
    bridge.setChatWindowActive(true);

    const onFocus = () => bridge.setChatWindowActive(true);
    const onBlur = () => bridge.setChatWindowActive(false);
    window.addEventListener("focus", onFocus);
    window.addEventListener("blur", onBlur);

    return () => {
      window.removeEventListener("focus", onFocus);
      window.removeEventListener("blur", onBlur);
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

  const accent =
    (settings && EYE_COLORS.find((e) => e.id === settings.eyeColor)?.accent) || "#bde0ff";
  const petEnabled = settings ? settings.petLinkEnabled : petSnap.status !== "disabled";
  const lanPeerSet = new Set(petSnap.lanPeerIds ?? []);
  const connected = petSnap.status === "connected" || lanPeerSet.size > 0;
  const otherPeers = petSnap.peers.filter((p) => p.peerId !== petSnap.peerId);
  const selectedTarget = otherPeers.find((p) => p.peerId === petSnap.selectedTargetPeerId) ?? null;
  const hasDupName = (name: string) =>
    otherPeers.filter((p) => p.name.toLowerCase() === name.toLowerCase()).length > 1;

  const statusLabel =
    petSnap.status === "connected"
      ? "Подключено"
      : petSnap.status === "connecting"
      ? "Подключение…"
      : petSnap.status === "error"
      ? "Ошибка"
      : "Отключено";

  const statusColor =
    petSnap.status === "connected"
      ? "#4ade80"
      : petSnap.status === "connecting"
      ? "#fbbf24"
      : petSnap.status === "error"
      ? "#f87171"
      : "rgba(173,180,198,0.65)";

  const submitChat = () => {
    const clean = chatDraft.trim();
    if (!clean || !connected) return;
    bridgeRef.current?.notifyTyping(false);
    bridgeRef.current?.sendChat(clean);
    setChatDraft("");
  };

  const submitCard = () => {
    const clean = cardText.trim();
    if (!clean || !connected) return;
    bridgeRef.current?.sendCard(cardTitle.trim() || null, clean, cardStyle, cardSpeak);
    setCardTitle("");
    setCardText("");
  };

  const handleClose = () => {
    try {
      void getCurrentWindow().hide();
    } catch {
      window.close();
    }
  };

  const handleMinimize = () => {
    try {
      void getCurrentWindow().minimize();
    } catch {
      // ignore
    }
  };

  const handleToggleMax = () => {
    try {
      void getCurrentWindow().toggleMaximize();
    } catch {
      // ignore
    }
  };

  return (
    <div
      className="pc-shell"
      style={{ ["--cc-accent" as string]: accent }}
    >
      <div className="cc-titlebar" data-tauri-drag-region>
        <div className="cc-traffic-lights">
          <button
            type="button"
            className="cc-tl cc-tl-close"
            onClick={handleClose}
            aria-label="Закрыть"
          />
          <button
            type="button"
            className="cc-tl cc-tl-min"
            onClick={handleMinimize}
            aria-label="Свернуть"
          />
          <button
            type="button"
            className="cc-tl cc-tl-max"
            onClick={handleToggleMax}
            aria-label="Развернуть"
          />
        </div>
        <div className="pc-title-stack" data-tauri-drag-region>
          <div className="pc-title-row" data-tauri-drag-region>
            <IconPets size={13} />
            <span>Мини-чат</span>
          </div>
          <div className="pc-sub-row" data-tauri-drag-region>
            <span className="pc-status-dot" style={{ background: statusColor }} />
            <span>
              {connected && otherPeers.length > 0
                ? `${otherPeers.length} онлайн${lanPeerSet.size > 0 ? " · LAN" : ""}`
                : statusLabel}
            </span>
          </div>
        </div>
        <div className="pc-header-right">
          <select
            className="pc-status-select"
            value={petSnap.myStatus ?? "free"}
            title="Твой статус для собеседника"
            onChange={(e) =>
              bridgeRef.current?.setMyStatus(e.target.value as PetLinkPresenceStatus)
            }
          >
            {PET_LINK_STATUSES.map((s) => (
              <option key={s.id} value={s.id}>
                {s.shortTitle}
              </option>
            ))}
          </select>
          {petSnap.messages.length > 0 && (
            <button
              type="button"
              className="pc-icon-btn pc-icon-danger"
              title="Очистить историю чата"
              onClick={() => bridgeRef.current?.clearHistory()}
            >
              <IconTrash size={12} />
            </button>
          )}
          <button
            type="button"
            className="pc-icon-btn"
            title="Настройки комнаты и сервера"
            onClick={() => void openControlTab("petlink")}
          >
            <IconSliders size={13} />
          </button>
        </div>
      </div>

      {otherPeers.length > 0 && (
        <div className="pc-peers-bar">
          {otherPeers.length > 1 && (
            <button
              type="button"
              className={`pc-peer-chip pc-peer-btn ${!selectedTarget ? "is-selected" : ""}`}
              onClick={() => bridgeRef.current?.setTargetPeer(null)}
              title="Отправлять всем в комнате"
            >
              Все
            </button>
          )}
          {otherPeers.map((peer) => {
            const stId = petSnap.peerStatuses?.[peer.peerId] ?? "free";
            const stMeta =
              PET_LINK_STATUSES.find((s) => s.id === stId) ?? PET_LINK_STATUSES[0];
            const isSelected = petSnap.selectedTargetPeerId === peer.peerId;
            const isLan = lanPeerSet.has(peer.peerId);
            const label = hasDupName(peer.name)
              ? `${peer.name} · ${peer.platform === "macos" ? "Mac" : "Win"}`
              : peer.name;
            return (
              <button
                key={peer.peerId}
                type="button"
                className={`pc-peer-chip pc-peer-btn ${isSelected ? "is-selected" : ""}`}
                style={{ borderColor: isSelected ? accent : `${stMeta.color}44` }}
                onClick={() => bridgeRef.current?.setTargetPeer(isSelected ? null : peer.peerId)}
                title={
                  isSelected
                    ? "Снять личный выбор (писать всем)"
                    : `Писать лично для ${peer.name}${isLan ? " (напрямую по LAN P2P)" : ""}`
                }
              >
                <span className="pc-peer-dot" style={{ background: stMeta.color }} />
                {label}
                {isLan && <span style={{ color: "#4ade80", fontWeight: 700, fontSize: 10 }}>⚡</span>}
                <span className="pc-peer-plat" style={{ color: stMeta.color }}>
                  {stMeta.shortTitle}
                </span>
              </button>
            );
          })}
        </div>
      )}

      {(!petEnabled || !connected) && (
        <div className="pc-banner">
          <span>
            {petEnabled ? "Нет подключения к комнате" : "Связь питомцев выключена"}
          </span>
          <div className="pc-banner-actions">
            {petEnabled && (
              <button
                type="button"
                className="cc-pill-btn"
                onClick={() => bridgeRef.current?.connect()}
              >
                Подключить
              </button>
            )}
            <button
              type="button"
              className="cc-pill-btn"
              onClick={() => void openControlTab("petlink")}
            >
              Настройки
            </button>
          </div>
        </div>
      )}

      <div className="pc-mode-bar">
        <div className="pc-mode-segmented">
          {(
            [
              ["chat", "Чат"],
              ["reactions", "Реакции"],
              ["card", "Карточка"],
            ] as [ChatMode, string][]
          ).map(([id, label]) => (
            <button
              key={id}
              type="button"
              className={`pc-mode-btn ${mode === id ? "is-active" : ""}`}
              onClick={() => setMode(id)}
            >
              {label}
            </button>
          ))}
        </div>
      </div>

      {mode === "chat" && (
        <div className="pc-chat-pane">
          <div className="pc-messages">
            {petSnap.messages.length === 0 ? (
              <div className="pc-empty">
                <div className="pc-empty-title">Сообщений пока нет</div>
                <div className="pc-empty-sub">
                  Напиши привет или отправь быструю реакцию ниже
                </div>
              </div>
            ) : (
              petSnap.messages.slice(-40).map((m) => (
                <div
                  key={m.id}
                  className={`pc-msg ${m.direction === "out" ? "is-out" : "is-in"}`}
                >
                  <div className="pc-msg-meta">
                    <span className="pc-msg-sender">
                      {m.direction === "out" ? "Ты" : m.senderName}
                    </span>
                    {m.toName && (
                      <span className="pc-msg-kind" style={{ color: accent }}>
                        {m.direction === "out" ? `лично → ${m.toName}` : "лично"}
                      </span>
                    )}
                    {m.kind !== "chat" && m.kind !== "image" && m.kind !== "file" && (
                      <span className="pc-msg-kind">
                        {m.kind === "reaction" ? "реакция" : "карточка"}
                      </span>
                    )}
                    {m.transport === "lan" && (
                      <span className="pc-msg-kind" style={{ color: "#4ade80" }}>
                        LAN
                      </span>
                    )}
                    <span className="pc-msg-time">{formatMsgTime(m.at)}</span>
                    <button
                      type="button"
                      className="pc-msg-del"
                      title="Удалить сообщение"
                      onClick={() => bridgeRef.current?.deleteMessage(m.id)}
                    >
                      ×
                    </button>
                  </div>
                  {m.imageBase64 && (
                    <div style={{ position: "relative", display: "inline-block", marginTop: 4, marginBottom: 4 }}>
                      <img
                        src={`data:image/jpeg;base64,${m.imageBase64}`}
                        alt={m.text || "Картинка"}
                        style={{
                          maxWidth: 220,
                          maxHeight: 160,
                          borderRadius: 9,
                          display: "block",
                          border: "1px solid rgba(255,255,255,0.14)",
                        }}
                      />
                      {m.savedFilePath && (
                        <button
                          type="button"
                          className="pc-img-reveal-btn"
                          title="Показать в Проводнике"
                          onClick={() => void openPathInExplorer(m.savedFilePath!, true)}
                        >
                          <IconFolder size={12} />
                        </button>
                      )}
                    </div>
                  )}
                  {m.kind === "file" ? (
                    <div style={{ display: "flex", alignItems: "center", gap: 8, marginTop: 3 }}>
                      <span style={{ fontSize: 15 }}>{m.fileName?.endsWith(".zip") ? "🗜️" : "📄"}</span>
                      <div style={{ minWidth: 0, flex: 1 }}>
                        <div className="pc-msg-text" style={{ fontWeight: 600 }}>
                          {m.fileName ?? m.text}
                        </div>
                        {typeof m.fileSize === "number" && (
                          <div style={{ fontSize: 10.5, opacity: 0.6 }}>
                            {formatByteCount(m.fileSize)}
                          </div>
                        )}
                      </div>
                      {m.savedFilePath && (
                        <button
                          type="button"
                          className="pc-file-reveal-btn"
                          title="Показать в Проводнике"
                          onClick={() => void openPathInExplorer(m.savedFilePath!, true)}
                        >
                          <IconFolder size={12} />
                        </button>
                      )}
                    </div>
                  ) : (
                    (m.kind !== "image" || (m.text && m.text !== "Картинка")) && (
                      <div className="pc-msg-text">
                        {m.title ? `${m.title}: ${m.text}` : m.text}
                      </div>
                    )
                  )}
                </div>
              ))
            )}
            <div ref={chatEndRef} />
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

          {petSnap.typingPeers && Object.keys(petSnap.typingPeers).length > 0 && (
            <div className="pc-typing-row">
              {Object.values(petSnap.typingPeers).join(", ")} печатает…
            </div>
          )}

          <div className="pc-quick-reactions">
            {PET_LINK_REACTIONS.slice(0, 6).map((r) => (
              <button
                key={r.effect}
                type="button"
                className="pc-quick-chip"
                disabled={!connected}
                onClick={() => bridgeRef.current?.sendReaction(r.effect, null)}
              >
                {r.title}
              </button>
            ))}
          </div>

          <div className="pc-composer">
            <div className="pc-composer-capsule">
              <input
                className="pc-composer-input"
                placeholder={
                  selectedTarget
                    ? `Лично для ${selectedTarget.name}…`
                    : otherPeers.length > 1
                    ? "Написать всем… (@имя для лички)"
                    : "Написать питомцу…"
                }
                value={chatDraft}
                onChange={(e) => {
                  const val = e.target.value;
                  setChatDraft(val);
                  bridgeRef.current?.notifyTyping(val.trim().length > 0);
                }}
                onKeyDown={(e) => {
                  if (e.key === "Enter") submitChat();
                }}
              />
              <button
                type="button"
                className="pc-send-circle"
                disabled={!connected || !chatDraft.trim()}
                onClick={submitChat}
                aria-label="Отправить"
              >
                <IconSend size={13} />
              </button>
            </div>
          </div>
        </div>
      )}

      {mode === "reactions" && (
        <div className="pc-scroll-pane">
          <section className="cc-card">
            <h2 className="cc-card-title">Анимация у другого питомца</h2>
            <p className="cc-card-sub">Сразу проиграется на экране собеседника</p>
            <input
              className="cc-input"
              placeholder="Короткая подпись (необязательно)"
              value={reactionCaption}
              onChange={(e) => setReactionCaption(e.target.value)}
              style={{ marginTop: 10, marginBottom: 10 }}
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
                  }}
                >
                  <span className="pc-reaction-title">{r.title}</span>
                </button>
              ))}
            </div>
          </section>
        </div>
      )}

      {mode === "card" && (
        <div className="pc-scroll-pane">
          <section className="cc-card">
            <h2 className="cc-card-title">Отправить карточку</h2>
            <p className="cc-card-sub">
              Прилетит в визор-пузырь с твоим именем и кнопкой «Ответить»
            </p>
            <div className="pc-card-form">
              <input
                className="cc-input"
                placeholder="Заголовок (опционально)"
                value={cardTitle}
                onChange={(e) => setCardTitle(e.target.value)}
              />
              <textarea
                className="cc-input pc-textarea"
                rows={4}
                placeholder="Текст карточки…"
                value={cardText}
                onChange={(e) => setCardText(e.target.value)}
              />
              <div className="cc-row-between">
                <span className="cc-field-label">Стиль</span>
                <select
                  className="cc-select"
                  value={cardStyle}
                  onChange={(e) => setCardStyle(e.target.value as CardStyle)}
                >
                  <option value="note">Заметка</option>
                  <option value="praise">Похвала</option>
                  <option value="reminder">Напоминание</option>
                  <option value="important">Важно</option>
                </select>
              </div>
              <label className="pc-check-row">
                <input
                  type="checkbox"
                  checked={cardSpeak}
                  onChange={(e) => setCardSpeak(e.target.checked)}
                />
                <span>Озвучить карточку у получателя</span>
              </label>
              <button
                type="button"
                className="cc-cta-primary"
                disabled={!connected || !cardText.trim()}
                onClick={submitCard}
              >
                <IconSend size={13} />
                Отправить карточку
              </button>
            </div>
          </section>
        </div>
      )}
    </div>
  );
};
