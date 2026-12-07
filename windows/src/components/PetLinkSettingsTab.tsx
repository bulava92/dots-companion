import React, { useEffect, useState } from "react";
import type { AppSettings, PetLinkPeer } from "../types/companion";
import {
  createPetLinkBridgeClient,
  generateInviteCode,
  isInsecureRemoteURL,
  isWeakCode,
  PUBLIC_ROOM_CODE,
  type PetLinkSnapshot,
} from "../lib/petLink";
import { useUiLanguage } from "../lib/i18n";
import { getDefaultDownloadDir, openPathInExplorer, openPetChat, pickDownloadFolder } from "../lib/tauri";
import { IconCheck, IconCopy, IconPets, IconPlay, IconStop, IconTrash } from "./Icons";
import { SwitchRow } from "./SwitchRow";

interface PetLinkSettingsTabProps {
  settings: AppSettings;
  petSnap: PetLinkSnapshot;
  petStatusColor: string;
  petStatusLabel: string;
  otherPeers: PetLinkPeer[];
  serverDraft: string;
  setServerDraft: (v: string) => void;
  patchSettings: (patch: Partial<AppSettings>) => Promise<void>;
  bridge: ReturnType<typeof createPetLinkBridgeClient> | null;
}

export const PetLinkSettingsTab: React.FC<PetLinkSettingsTabProps> = ({
  settings,
  petSnap,
  petStatusColor,
  petStatusLabel,
  otherPeers,
  serverDraft,
  setServerDraft,
  patchSettings,
  bridge,
}) => {
  const { t } = useUiLanguage();
  const rooms = petSnap.rooms ?? [];
  const activeRoomId = petSnap.activeRoomId ?? rooms[0]?.id ?? "";
  const activeRoom = rooms.find((r) => r.id === activeRoomId) ?? rooms[0] ?? null;

  const [activeCodeDraft, setActiveCodeDraft] = useState(activeRoom?.code ?? settings.petLinkRoomCode ?? "");
  const [activePassDraft, setActivePassDraft] = useState(activeRoom?.password ?? "");
  const [copiedRoomId, setCopiedRoomId] = useState<string | null>(null);
  const [showAddRoom, setShowAddRoom] = useState(false);
  const [newRoomName, setNewRoomName] = useState("");
  const [newRoomCode, setNewRoomCode] = useState("");
  const [newRoomPassword, setNewRoomPassword] = useState("");

  useEffect(() => {
    if (activeRoom) {
      setActiveCodeDraft(activeRoom.code);
      setActivePassDraft(activeRoom.password ?? "");
    }
  }, [activeRoom?.id, activeRoom?.code, activeRoom?.password]);

  const hasPublicRoom = rooms.some(
    (r) => r.isPublic || r.code.trim().toLowerCase() === PUBLIC_ROOM_CODE.toLowerCase()
  );
  const configuredCount = rooms.filter((r) => r.code.trim().length > 0).length;
  const joinedCount = petSnap.joinedRoomIds?.length ?? (petSnap.status === "connected" ? configuredCount : 0);

  return (
    <div className="cc-page">
      <header className="cc-page-header">
        <div>
          <h1 className="cc-h1">{t("Питомцы / Мини-чат")}</h1>
          <p className="cc-subtitle">
            {t("Несколько комнат онлайн одновременно, E2EE (AES-256-GCM + PBKDF2) и отдельный мини-чат")}
          </p>
        </div>
        <span className="cc-info-chip">
          <span className="cc-chip-dot" style={{ backgroundColor: petStatusColor }} />
          <span>{petStatusLabel}</span>
        </span>
      </header>

      <section className="cc-card">
        <div className="cc-card-head">
          <div>
            <h2 className="cc-card-title">{t("Подключение")}</h2>
            <p className="cc-card-sub">
              {t("Без регистрации — общий код комнаты и сквозное шифрование E2EE (AES-256-GCM)")}
            </p>
          </div>
        </div>

        <div className="cc-switch-stack">
          <SwitchRow
            title={t("Включить связь питомцев")}
            checked={settings.petLinkEnabled}
            onChange={(v) => void patchSettings({ petLinkEnabled: v })}
          />

          {settings.petLinkEnabled && (
            <>
              <div className="cc-field-group">
                <span className="cc-field-label">{t("Имя в чате (опционально)")}</span>
                <input
                  className="cc-input"
                  value={settings.petLinkDisplayName ?? ""}
                  placeholder={settings.companionName || "Dots"}
                  onChange={(e) => void patchSettings({ petLinkDisplayName: e.target.value })}
                />
              </div>

              <div className="cc-field-group">
                <span className="cc-field-label">{t("Папка загрузок")}</span>
                <div className="cc-inline-field">
                  <input
                    className="cc-input cc-mono"
                    value={settings.petLinkDownloadDir ?? ""}
                    placeholder={t("Загрузки\\Dots Companion")}
                    onChange={(e) => void patchSettings({ petLinkDownloadDir: e.target.value })}
                  />
                  <button
                    type="button"
                    className="cc-pill-btn"
                    onClick={async () => {
                      const p = await pickDownloadFolder(settings.petLinkDownloadDir || null);
                      if (p) void patchSettings({ petLinkDownloadDir: p });
                    }}
                  >
                    {t("Выбрать…")}
                  </button>
                  <button
                    type="button"
                    className="cc-pill-btn"
                    onClick={async () => {
                      const d = (settings.petLinkDownloadDir || "").trim() || (await getDefaultDownloadDir());
                      if (d) void openPathInExplorer(d, false);
                    }}
                  >
                    {t("Открыть")}
                  </button>
                </div>
              </div>

              <div className="cc-field-group">
                <span className="cc-field-label">{t("Relay URL (ws:// или wss://)")}</span>
                <input
                  className="cc-input cc-mono"
                  value={serverDraft}
                  placeholder="ws://127.0.0.1:8787/ws"
                  onChange={(e) => setServerDraft(e.target.value)}
                  onBlur={() =>
                    void patchSettings({
                      petLinkServerUrl: serverDraft.trim() || "ws://127.0.0.1:8787/ws",
                    })
                  }
                />
                {isInsecureRemoteURL(serverDraft) && (
                  <span className="cc-muted" style={{ color: "#fb923c" }}>
                    {t("Используется незашифрованный ws:// для внешнего сервера — лучше wss://")}
                  </span>
                )}
              </div>

              <SwitchRow
                title={t("Шифрование E2EE (AES-256-GCM + PBKDF2)")}
                checked={settings.petLinkE2ee}
                onChange={(v) => void patchSettings({ petLinkE2ee: v })}
              />

              <div className="cc-row-between">
                <div className="cc-pill-row">
                  {petSnap.status === "connected" ? (
                    <button type="button" className="cc-pill-btn" onClick={() => bridge?.disconnect()}>
                      <IconStop size={9} />
                      <span>{t("Отключиться")}</span>
                    </button>
                  ) : (
                    <button
                      type="button"
                      className="cc-pill-btn is-accent"
                      onClick={() => {
                        void patchSettings({
                          petLinkServerUrl: serverDraft.trim() || "ws://127.0.0.1:8787/ws",
                        }).then(() => bridge?.connect());
                      }}
                    >
                      <IconPlay size={9} />
                      <span>{t("Подключиться")}</span>
                    </button>
                  )}
                </div>
                <span className="cc-muted">
                  {t(`Комнат онлайн: ${joinedCount}/${configuredCount}`, `Rooms online: ${joinedCount}/${configuredCount}`)}
                </span>
              </div>
            </>
          )}
        </div>
      </section>

      {settings.petLinkEnabled && (
        <section className="cc-card">
          <div className="cc-card-head">
            <div>
              <h2 className="cc-card-title">{t("Комнаты")}</h2>
              <p className="cc-card-sub">
                {t("Все комнаты из списка держатся онлайн одновременно; переключение мгновенное")}
              </p>
            </div>
          </div>

          <div className="cc-switch-stack">
            {rooms.map((room) => {
              const isActive = room.id === activeRoomId;
              const peersInRoom = (petSnap.peersByRoom?.[room.id] ?? []).filter(
                (p) => p.peerId !== petSnap.peerId
              ).length;
              const unread = petSnap.unreadByRoom?.[room.id] ?? 0;
              return (
                <div key={room.id} className="cc-inline-field">
                  <button
                    type="button"
                    className={`cc-pill-btn ${isActive ? "is-accent" : ""}`}
                    style={{ flex: 1, justifyContent: "space-between" }}
                    onClick={() => bridge?.selectRoom(room.id)}
                  >
                    <span>
                      {room.isPublic ? "🌐 " : room.password ? "🔑 " : "🔒 "}
                      {room.name}
                      {peersInRoom > 0 ? ` (${peersInRoom})` : ""}
                      {unread > 0 ? ` · +${unread}` : ""}
                    </span>
                    <span className="cc-mono" style={{ opacity: 0.72, fontSize: 10 }}>
                      {room.isPublic
                        ? t("публичная")
                        : room.code
                          ? `${room.code.slice(0, 9)}${room.code.length > 9 ? "…" : ""}`
                          : t("без кода")}
                    </span>
                  </button>
                  {rooms.length > 1 && (
                    <button
                      type="button"
                      className="cc-pill-btn"
                      title={t("Удалить комнату")}
                      onClick={() => bridge?.removeRoom(room.id)}
                    >
                      <IconTrash size={11} />
                    </button>
                  )}
                </div>
              );
            })}

            {showAddRoom ? (
              <div className="cc-field-group">
                <div className="cc-inline-field">
                  <input
                    className="cc-input"
                    placeholder={t("Название комнаты")}
                    value={newRoomName}
                    onChange={(e) => setNewRoomName(e.target.value)}
                  />
                  <input
                    className="cc-input cc-mono"
                    placeholder="XXXX-XXXX-XXXX"
                    value={newRoomCode}
                    onChange={(e) => setNewRoomCode(e.target.value)}
                  />
                  <button
                    type="button"
                    className="cc-pill-btn"
                    onClick={() => setNewRoomCode(generateInviteCode())}
                  >
                    {t("Код")}
                  </button>
                </div>
                <input
                  type="password"
                  className="cc-input"
                  placeholder={t("Пароль (опционально)")}
                  value={newRoomPassword}
                  onChange={(e) => setNewRoomPassword(e.target.value)}
                />
                {isWeakCode(newRoomCode, newRoomPassword) && (
                  <span className="cc-muted" style={{ color: "#fb923c" }}>
                    {t("Короткий код легко подобрать — лучше 8+ символов или «Код»")}
                  </span>
                )}
                <div className="cc-pill-row">
                  <button
                    type="button"
                    className="cc-pill-btn is-accent"
                    onClick={() => {
                      const code = newRoomCode.trim() || generateInviteCode();
                      const name = newRoomName.trim() || t(`Комната ${rooms.length + 1}`, `Room ${rooms.length + 1}`);
                      bridge?.addRoom(name, code, false, newRoomPassword);
                      setShowAddRoom(false);
                      setNewRoomName("");
                      setNewRoomCode("");
                      setNewRoomPassword("");
                    }}
                  >
                    {t("Добавить")}
                  </button>
                  <button
                    type="button"
                    className="cc-pill-btn"
                    onClick={() => {
                      setShowAddRoom(false);
                      setNewRoomName("");
                      setNewRoomCode("");
                      setNewRoomPassword("");
                    }}
                  >
                    {t("Отмена")}
                  </button>
                </div>
              </div>
            ) : (
              <div className="cc-pill-row">
                <button
                  type="button"
                  className="cc-pill-btn"
                  onClick={() => {
                    setNewRoomName("");
                    setNewRoomCode(generateInviteCode());
                    setShowAddRoom(true);
                  }}
                >
                  + {t("Добавить комнату")}
                </button>
                {!hasPublicRoom && (
                  <button
                    type="button"
                    className="cc-pill-btn"
                    onClick={() => bridge?.addPublicRoom()}
                  >
                    🌐 {t("Общая комната")}
                  </button>
                )}
              </div>
            )}

            {activeRoom && (
              <div className="cc-field-group">
                <span className="cc-field-label">{t("Код активной комнаты")}</span>
                <div className="cc-inline-field">
                  <input
                    className="cc-input cc-mono"
                    value={activeCodeDraft}
                    disabled={Boolean(activeRoom.isPublic)}
                    placeholder="XXXX-XXXX-XXXX"
                    onChange={(e) => setActiveCodeDraft(e.target.value)}
                    onBlur={() => {
                      if (!activeRoom.isPublic) {
                        bridge?.updateRoomCode(activeRoom.id, activeCodeDraft.trim(), activePassDraft);
                      }
                    }}
                  />
                  {!activeRoom.isPublic && (
                    <button
                      type="button"
                      className="cc-pill-btn"
                      onClick={() => {
                        const code = generateInviteCode();
                        setActiveCodeDraft(code);
                        bridge?.updateRoomCode(activeRoom.id, code, activePassDraft);
                      }}
                    >
                      {t("Новый")}
                    </button>
                  )}
                  {activeCodeDraft.trim() && (
                    <button
                      type="button"
                      className="cc-pill-btn"
                      onClick={() => {
                        void navigator.clipboard?.writeText(activeCodeDraft.trim());
                        setCopiedRoomId(activeRoom.id);
                        setTimeout(() => setCopiedRoomId(null), 1200);
                      }}
                    >
                      {copiedRoomId === activeRoom.id ? <IconCheck size={11} /> : <IconCopy size={11} />}
                      <span>{copiedRoomId === activeRoom.id ? t("Скопировано") : t("Копировать")}</span>
                    </button>
                  )}
                </div>
                {!activeRoom.isPublic && (
                  <input
                    type="password"
                    className="cc-input"
                    placeholder={t("Пароль (опционально)")}
                    value={activePassDraft}
                    onChange={(e) => setActivePassDraft(e.target.value)}
                    onBlur={() => bridge?.updateRoomCode(activeRoom.id, activeCodeDraft.trim(), activePassDraft)}
                  />
                )}
                {!activeRoom.isPublic && isWeakCode(activeCodeDraft, activePassDraft) && (
                  <span className="cc-muted" style={{ color: "#fb923c" }}>
                    {t("Короткий код комнаты легко подобрать — рекомендуется 12 символов")}
                  </span>
                )}
                {activeRoom.isPublic && (
                  <span className="cc-muted">
                    {t("Общая комната: автоприём файлов ограничен 2 МБ для безопасности")}
                  </span>
                )}
              </div>
            )}

            {otherPeers.length > 0 && (
              <div className="cc-peer-list">
                {otherPeers.map((peer) => (
                  <span key={peer.peerId} className="cc-info-chip">
                    <span className="cc-chip-dot" style={{ backgroundColor: "#4be38f" }} />
                    <span>
                      {peer.name} ({peer.platform})
                    </span>
                  </span>
                ))}
              </div>
            )}
          </div>
        </section>
      )}

      {settings.petLinkEnabled && (
        <section className="cc-card">
          <div className="cc-card-head">
            <div>
              <h2 className="cc-card-title">{t("Окно мини-чата")}</h2>
              <p className="cc-card-sub">
                {t("Отдельное компактное окно для переписки, отправки анимаций и карточек")}
              </p>
            </div>
          </div>
          <div className="cc-row-between">
            <button type="button" className="cc-cta-primary" onClick={() => void openPetChat()}>
              <IconPets size={13} />
              <span>{t("Открыть мини-чат питомцев")}</span>
            </button>
            <span className="cc-muted">{t("Также доступно по ПКМ на питомце")}</span>
          </div>
        </section>
      )}
    </div>
  );
};
