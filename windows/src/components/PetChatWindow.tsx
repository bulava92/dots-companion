import React, { useEffect, useRef, useState } from "react";
import { getCurrentWindow } from "@tauri-apps/api/window";
import {
  createPetLinkBridgeClient,
  PET_LINK_REACTIONS,
  PET_LINK_STATUSES,
  PetLinkPresenceStatus,
  PetLinkSnapshot,
} from "../lib/petLink";
import { getBootstrap, listenSettingsUpdated, openControlTab } from "../lib/tauri";
import { AppSettings, CardStyle, EYE_COLORS } from "../types/companion";
import { IconPets, IconSend, IconSliders } from "./Icons";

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
  const connected = petSnap.status === "connected";
  const otherPeers = petSnap.peers.filter((p) => p.peerId !== petSnap.peerId);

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
        <div className="pc-title-center" data-tauri-drag-region>
          <IconPets size={13} />
          <span>Мини-чат питомцев</span>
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
                {s.title}
              </option>
            ))}
          </select>
          <span className="pc-status-pill" style={{ color: statusColor }}>
            <span className="pc-status-dot" style={{ background: statusColor }} />
            {statusLabel}
          </span>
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
          {otherPeers.map((peer) => {
            const stId = petSnap.peerStatuses?.[peer.peerId] ?? "free";
            const stMeta =
              PET_LINK_STATUSES.find((s) => s.id === stId) ?? PET_LINK_STATUSES[0];
            return (
              <span
                key={peer.peerId}
                className="pc-peer-chip"
                style={{ borderColor: `${stMeta.color}44` }}
              >
                <span className="pc-peer-dot" style={{ background: stMeta.color }} />
                {peer.name}
                <span className="pc-peer-plat" style={{ color: stMeta.color }}>
                  {stMeta.shortTitle}
                </span>
              </span>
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
        <div className="cc-segmented">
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
              className={`cc-seg-btn ${mode === id ? "is-active" : ""}`}
              onClick={() => setMode(id)}
            >
              {label}
            </button>
          ))}
        </div>
        {mode === "chat" && petSnap.messages.length > 0 && (
          <button
            type="button"
            className="cc-link-btn"
            onClick={() => bridgeRef.current?.clearHistory()}
          >
            Очистить
          </button>
        )}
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
                    {m.kind !== "chat" && (
                      <span className="pc-msg-kind">
                        {m.kind === "reaction" ? "реакция" : "карточка"}
                      </span>
                    )}
                    <span className="pc-msg-time">{formatMsgTime(m.at)}</span>
                  </div>
                  <div className="pc-msg-text">
                    {m.title ? `${m.title}: ${m.text}` : m.text}
                  </div>
                </div>
              ))
            )}
            <div ref={chatEndRef} />
          </div>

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
                placeholder="Написать питомцу…"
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
