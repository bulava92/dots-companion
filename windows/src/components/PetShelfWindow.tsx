import React, { useEffect, useRef, useState } from "react";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { WindowPinButton } from "./WindowPinButton";
import { createPetLinkBridgeClient, PetLinkSnapshot } from "../lib/petLink";
import {
  clearShelf,
  copyShelfItem,
  MAX_SHELF_ITEMS,
  openShelfItem,
  PetShelfItem,
  removeShelfItem,
  runShelfOcr,
  subscribeShelf,
} from "../lib/petShelf";
import { getBootstrap, listenSettingsUpdated } from "../lib/tauri";
import { AppSettings, EYE_COLORS } from "../types/companion";
import { isEnglishUi, useUiLanguage } from "../lib/i18n";
import { IconTrash } from "./Icons";

function formatShelfTime(sec: number): string {
  return new Date(sec * 1000).toLocaleTimeString(isEnglishUi() ? "en-US" : "ru-RU", {
    hour: "2-digit",
    minute: "2-digit",
  });
}

export const PetShelfWindow: React.FC = () => {
  const { t } = useUiLanguage();
  const [settings, setSettings] = useState<AppSettings | null>(null);
  const [items, setItems] = useState<PetShelfItem[]>([]);
  const [petSnap, setPetSnap] = useState<PetLinkSnapshot>({
    status: "disabled",
    errorText: null,
    peers: [],
    messages: [],
    peerId: "",
  });
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const [sentId, setSentId] = useState<string | null>(null);
  const [ocrBusyId, setOcrBusyId] = useState<string | null>(null);
  const bridgeRef = useRef<ReturnType<typeof createPetLinkBridgeClient> | null>(null);

  useEffect(() => {
    const load = async () => {
      try {
        const boot = await getBootstrap();
        setSettings(boot.settings);
      } catch {
        // ignore
      }
    };
    void load();
    let unlisten: (() => void) | null = null;
    listenSettingsUpdated(() => void load())
      .then((fn) => {
        unlisten = fn;
      })
      .catch(() => {});

    const unsubShelf = subscribeShelf((list) => setItems(list));
    const bridge = createPetLinkBridgeClient((snap) => setPetSnap(snap));
    bridgeRef.current = bridge;

    return () => {
      if (unlisten) unlisten();
      unsubShelf();
      bridge.close();
      bridgeRef.current = null;
    };
  }, []);

  const accent =
    (settings && EYE_COLORS.find((e) => e.id === settings.eyeColor)?.accent) || "#bde0ff";
  const canSendPetLink =
    (settings?.petLinkEnabled ?? petSnap.status !== "disabled") &&
    (petSnap.status === "connected" || (petSnap.lanPeerIds?.length ?? 0) > 0);
  const targetPeer = petSnap.peers.find((p) => p.peerId === petSnap.selectedTargetPeerId) ?? null;

  const flashCopied = (id: string) => {
    setCopiedId(id);
    window.setTimeout(() => setCopiedId((cur) => (cur === id ? null : cur)), 1400);
  };

  const handleSendToPetLink = (item: PetShelfItem) => {
    if (!canSendPetLink || !bridgeRef.current) return;
    if (item.kind === "image" && item.imageBase64) {
      bridgeRef.current.sendImage(item.imageBase64, item.ocrText ? item.ocrText.slice(0, 120) : null);
    } else if (item.kind === "file" && item.filePath) {
      bridgeRef.current.sendFilePath(item.filePath);
    } else if (item.text) {
      bridgeRef.current.sendChat(item.text);
    } else {
      return;
    }
    setSentId(item.id);
    window.setTimeout(() => setSentId((cur) => (cur === item.id ? null : cur)), 1500);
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

  return (
    <div className="pc-shell" style={{ ["--cc-accent" as string]: accent }}>
      <div className="cc-titlebar" data-tauri-drag-region>
        <div className="cc-traffic-lights">
          <button type="button" className="cc-tl cc-tl-close" onClick={handleClose} aria-label={t("Закрыть")} />
          <button type="button" className="cc-tl cc-tl-min" onClick={handleMinimize} aria-label={t("Свернуть")} />
        </div>
        <div className="pc-title-center" data-tauri-drag-region>
          <span>{t("Кармашек")}</span>
          <span
            style={{
              fontSize: 10,
              fontWeight: 700,
              color: accent,
              background: `${accent}24`,
              padding: "1px 6px",
              borderRadius: 999,
            }}
          >
            {items.length}/{MAX_SHELF_ITEMS}
          </span>
        </div>
        <div className="pc-header-right">
          <WindowPinButton storageKey="dots-pin-petshelf" accent={accent} />
          {items.length > 0 && (
            <button
              type="button"
              className="pc-icon-btn pc-icon-danger"
              title={t("Очистить кармашек")}
              onClick={() => clearShelf()}
            >
              <IconTrash size={12} />
            </button>
          )}
        </div>
      </div>

      <div style={{ padding: "6px 14px 8px", fontSize: 11, color: "rgba(255,255,255,0.52)", borderBottom: "1px solid rgba(255,255,255,0.07)" }}>
        {t("Дроп на питомца (быстро — сюда, удержать 0.85с — в чат) или Ctrl+V при наведении")}
      </div>

      <div className="pc-scroll-pane" style={{ padding: 14 }}>
        {items.length === 0 ? (
          <div className="pc-empty" style={{ marginTop: 48 }}>
            <div className="pc-empty-title">{t("Кармашек пуст")}</div>
            <div className="pc-empty-sub">
              {t("Перетащи картинку, файл, папку, ссылку или текст прямо на питомца — или наведи курсор и нажми Ctrl+V.")}
            </div>
          </div>
        ) : (
          <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
            {items.map((item) => (
              <div
                key={item.id}
                style={{
                  padding: 11,
                  borderRadius: 13,
                  background: "rgba(255,255,255,0.055)",
                  border: "1px solid rgba(255,255,255,0.09)",
                  display: "flex",
                  flexDirection: "column",
                  gap: 9,
                }}
              >
                <div style={{ display: "flex", gap: 10, alignItems: "flex-start" }}>
                  {item.kind === "image" && item.imageBase64 ? (
                    <img
                      src={`data:image/jpeg;base64,${item.imageBase64}`}
                      alt={item.title}
                      style={{
                        width: 52,
                        height: 52,
                        objectFit: "cover",
                        borderRadius: 9,
                        border: "1px solid rgba(255,255,255,0.14)",
                        flexShrink: 0,
                      }}
                    />
                  ) : (
                    <div
                      style={{
                        width: 40,
                        height: 40,
                        borderRadius: 9,
                        background: `${accent}22`,
                        color: accent,
                        display: "flex",
                        alignItems: "center",
                        justifyContent: "center",
                        fontSize: 18,
                        flexShrink: 0,
                      }}
                    >
                      {item.kind === "url"
                        ? "🔗"
                        : item.kind === "file"
                        ? item.isDirectory
                          ? "📁"
                          : item.title.toLowerCase().endsWith(".zip")
                          ? "🗜️"
                          : "📄"
                        : "📝"}
                    </div>
                  )}

                  <div style={{ minWidth: 0, flex: 1 }}>
                    <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                      <div
                        style={{
                          fontSize: 12.5,
                          fontWeight: 600,
                          color: "#fff",
                          overflow: "hidden",
                          textOverflow: "ellipsis",
                          whiteSpace: "nowrap",
                          flex: 1,
                        }}
                      >
                        {item.title}
                      </div>
                      <span style={{ fontSize: 10, color: "rgba(255,255,255,0.42)", flexShrink: 0 }}>
                        {formatShelfTime(item.createdAt)}
                      </span>
                    </div>
                    {item.ocrText ? (
                      <div style={{ fontSize: 11, color: "rgba(255,255,255,0.76)", marginTop: 3, lineHeight: 1.35, userSelect: "text", cursor: "text" }}>
                        {item.ocrText.slice(0, 140)}
                      </div>
                    ) : item.text ? (
                      <div
                        style={{
                          fontSize: 11,
                          color: "rgba(255,255,255,0.7)",
                          marginTop: 3,
                          overflow: "hidden",
                          textOverflow: "ellipsis",
                          whiteSpace: "nowrap",
                          userSelect: "text",
                          cursor: "text",
                        }}
                      >
                        {item.text}
                      </div>
                    ) : item.kind === "image" ? (
                      <div style={{ fontSize: 10.5, color: "rgba(255,255,255,0.42)", marginTop: 3 }}>
                        {t("Изображение · нажми OCR, чтобы вытащить текст")}
                      </div>
                    ) : null}
                  </div>
                </div>

                <div className="pc-shelf-actions">
                  <button
                    type="button"
                    className="pc-quick-chip"
                    style={{ color: accent }}
                    onClick={() => {
                      void copyShelfItem(item);
                      flashCopied(item.id);
                    }}
                  >
                    {copiedId === item.id ? t("✓ Готово") : t("Копировать")}
                  </button>

                  {item.kind === "image" && (
                    <button
                      type="button"
                      className="pc-quick-chip"
                      style={{ color: "#66f2cc" }}
                      onClick={async () => {
                        if (item.ocrText) {
                          await navigator.clipboard.writeText(item.ocrText).catch(() => {});
                          flashCopied(item.id);
                        } else {
                          setOcrBusyId(item.id);
                          await runShelfOcr(item);
                          setOcrBusyId(null);
                          flashCopied(item.id);
                        }
                      }}
                    >
                      {item.ocrText ? t("OCR текст") : ocrBusyId === item.id ? t("Читаю…") : "OCR"}
                    </button>
                  )}

                  {canSendPetLink && (
                    <button
                      type="button"
                      className="pc-quick-chip"
                      style={{ color: "#4ade80" }}
                      onClick={() => handleSendToPetLink(item)}
                    >
                      {sentId === item.id ? t("✓ Ушло!") : targetPeer ? `→ ${targetPeer.name}` : t("В чат")}
                    </button>
                  )}

                  <div style={{ flex: 1, minWidth: 4 }} />

                  {(item.kind === "url" || item.kind === "file") && (
                    <button
                      type="button"
                      className="pc-icon-btn"
                      title={t("Открыть")}
                      onClick={() => void openShelfItem(item)}
                    >
                      ↗
                    </button>
                  )}

                  <button
                    type="button"
                    className="pc-icon-btn pc-icon-danger"
                    title={t("Удалить")}
                    onClick={() => removeShelfItem(item.id)}
                  >
                    ×
                  </button>
                </div>
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
};
