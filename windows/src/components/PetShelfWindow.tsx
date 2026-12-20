import React, { useEffect, useRef, useState } from "react";
import { WindowPinButton } from "./WindowPinButton";
import { createPetLinkBridgeClient, PetLinkSnapshot } from "../lib/petLink";
import {
  addShelfImage,
  addShelfText,
  addShelfUrl,
  clearShelf,
  compressBlobToJpegBase64,
  copyShelfItem,
  MAX_SHELF_ITEMS,
  openShelfItem,
  PetShelfItem,
  pinCurrentClipboardToShelf,
  readCurrentClipboardContent,
  removeShelfItem,
  runShelfOcr,
  subscribeShelf,
} from "../lib/petShelf";
import {
  clearClipboardHistory,
  copyClipboardHistoryItem,
  MAX_CLIPBOARD_HISTORY,
  recordClipboardImage,
  recordClipboardText,
  removeClipboardHistoryItem,
  setClipboardHistoryEnabled,
  subscribeClipboardHistory,
  type ClipboardHistoryEntry,
} from "../lib/clipboardHistory";
import {
  aiReadClipboardText,
  getBootstrap,
  listenSettingsUpdated,
  openAiAsk,
} from "../lib/tauri";
import { AppSettings, EYE_COLORS } from "../types/companion";
import { isEnglishUi, useUiLanguage } from "../lib/i18n";
import { IconClipboard, IconClose, IconHistory, IconLayers, IconSparkles, IconTrash } from "./Icons";

type ShelfTab = "shelf" | "clipboard";

function formatShelfTime(sec: number): string {
  return new Date(sec * 1000).toLocaleTimeString(isEnglishUi() ? "en-US" : "ru-RU", {
    hour: "2-digit",
    minute: "2-digit",
  });
}

export const PetShelfWindow: React.FC = () => {
  const { t } = useUiLanguage();
  const [settings, setSettings] = useState<AppSettings | null>(null);
  const [activeTab, setActiveTab] = useState<ShelfTab>("shelf");
  const [items, setItems] = useState<PetShelfItem[]>([]);
  const [clipEntries, setClipEntries] = useState<ClipboardHistoryEntry[]>([]);
  const [clipHistoryEnabled, setClipHistoryEnabledState] = useState(false);
  const [petSnap, setPetSnap] = useState<PetLinkSnapshot>({
    status: "disabled",
    errorText: null,
    peers: [],
    messages: [],
    peerId: "",
  });
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const [pinnedEntryId, setPinnedEntryId] = useState<string | null>(null);
  const [sentId, setSentId] = useState<string | null>(null);
  const [ocrBusyId, setOcrBusyId] = useState<string | null>(null);
  const [pinBusy, setPinBusy] = useState(false);
  const [toastText, setToastText] = useState<string | null>(null);

  const bridgeRef = useRef<ReturnType<typeof createPetLinkBridgeClient> | null>(null);
  const activeTabRef = useRef<ShelfTab>(activeTab);
  const clipEnabledRef = useRef(clipHistoryEnabled);
  const lastPolledTextRef = useRef<string>("");
  const toastTimerRef = useRef<number | null>(null);

  activeTabRef.current = activeTab;
  clipEnabledRef.current = clipHistoryEnabled;

  const showToast = (msg: string) => {
    setToastText(msg);
    if (toastTimerRef.current !== null) {
      window.clearTimeout(toastTimerRef.current);
    }
    toastTimerRef.current = window.setTimeout(() => {
      setToastText(null);
      toastTimerRef.current = null;
    }, 1800);
  };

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
    const unsubClip = subscribeClipboardHistory(({ entries, enabled }) => {
      setClipEntries(entries);
      setClipHistoryEnabledState(enabled);
      if (entries[0] && entries[0].kind !== "image" && entries[0].text && !lastPolledTextRef.current) {
        lastPolledTextRef.current = entries[0].text;
      }
    });
    const bridge = createPetLinkBridgeClient((snap) => setPetSnap(snap));
    bridgeRef.current = bridge;

    return () => {
      if (unlisten) unlisten();
      unsubShelf();
      unsubClip();
      bridge.close();
      bridgeRef.current = null;
      if (toastTimerRef.current !== null) {
        window.clearTimeout(toastTimerRef.current);
      }
    };
  }, []);

  // Lightweight 1.5s text polling ONLY when clipboard history toggle is ON
  useEffect(() => {
    if (!clipHistoryEnabled) return;
    let cancelled = false;
    let timerId: number | null = null;

    const tick = async () => {
      try {
        const raw = await aiReadClipboardText();
        if (cancelled) return;
        const clean = raw?.trim() ?? "";
        if (clean && clean !== lastPolledTextRef.current) {
          lastPolledTextRef.current = clean;
          recordClipboardText(clean);
        }
      } catch {
        // ignore poll failures
      }
      if (!cancelled) {
        timerId = window.setTimeout(() => void tick(), 1500);
      }
    };

    void tick();
    return () => {
      cancelled = true;
      if (timerId !== null) window.clearTimeout(timerId);
    };
  }, [clipHistoryEnabled]);

  // Ctrl+V paste support directly inside PetShelfWindow (images + text)
  useEffect(() => {
    const onPaste = async (e: ClipboardEvent) => {
      const dt = e.clipboardData;
      if (!dt) return;

      const imgFile = Array.from(dt.items ?? [])
        .find((it) => it.kind === "file" && it.type.startsWith("image/"))
        ?.getAsFile();

      if (imgFile) {
        e.preventDefault();
        const isClipTab = activeTabRef.current === "clipboard";
        const b64 = await compressBlobToJpegBase64(
          imgFile,
          isClipTab ? 960 : 1280,
          isClipTab ? 220_000 : 450_000
        );
        if (!b64) return;
        const title = imgFile.name || t("Скриншот из буфера");
        if (isClipTab) {
          recordClipboardImage(b64, title);
          showToast(t("Картинка добавлена в историю буфера"));
        } else {
          addShelfImage(b64, title);
          if (clipEnabledRef.current) recordClipboardImage(b64, title);
          showToast(t("Закреплено в Кармашек"));
        }
        return;
      }

      const text = dt.getData("text/plain")?.trim();
      if (!text) return;
      e.preventDefault();
      lastPolledTextRef.current = text;
      if (activeTabRef.current === "clipboard") {
        recordClipboardText(text);
        showToast(t("Текст добавлен в историю буфера"));
      } else {
        if (/^https?:\/\/\S+$/i.test(text)) addShelfUrl(text);
        else addShelfText(text);
        if (clipEnabledRef.current) recordClipboardText(text);
        showToast(t("Закреплено в Кармашек"));
      }
    };

    window.addEventListener("paste", onPaste);
    return () => window.removeEventListener("paste", onPaste);
  }, [t]);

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

  const handleQuickPinClipboard = async () => {
    if (pinBusy) return;
    setPinBusy(true);
    try {
      const pinned = await pinCurrentClipboardToShelf({ allowNavigatorClipboard: true });
      if (!pinned) {
        showToast(t("Буфер обмена пуст"));
        return;
      }
      if (clipEnabledRef.current) {
        if (pinned.kind === "image" && pinned.imageBase64) {
          recordClipboardImage(pinned.imageBase64, pinned.title);
        } else if (pinned.text) {
          lastPolledTextRef.current = pinned.text;
          recordClipboardText(pinned.text);
        }
      }
      setActiveTab("shelf");
      showToast(t("Закреплено в Кармашек"));
    } finally {
      setPinBusy(false);
    }
  };

  const handleCaptureToHistory = async () => {
    if (pinBusy) return;
    setPinBusy(true);
    try {
      const captured = await readCurrentClipboardContent({
        allowNavigatorClipboard: true,
        maxImageSide: 960,
        maxImageBytes: 220_000,
      });
      if (!captured) {
        showToast(t("Буфер обмена пуст"));
        return;
      }
      if (captured.kind === "image") {
        recordClipboardImage(captured.base64, captured.title);
      } else {
        lastPolledTextRef.current = captured.text;
        recordClipboardText(captured.text);
      }
      showToast(t("Добавлено из буфера"));
    } finally {
      setPinBusy(false);
    }
  };

  const handlePinHistoryEntry = (entry: ClipboardHistoryEntry) => {
    if (entry.kind === "image" && entry.imageBase64) {
      addShelfImage(entry.imageBase64, entry.title);
    } else if (entry.kind === "url" && entry.text) {
      addShelfUrl(entry.text);
    } else if (entry.text) {
      addShelfText(entry.text);
    } else {
      return;
    }
    setPinnedEntryId(entry.id);
    window.setTimeout(() => setPinnedEntryId((cur) => (cur === entry.id ? null : cur)), 1400);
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

  return (
    <div className="pc-shell" style={{ ["--cc-accent" as string]: accent }}>
      <div className="pc-toolbar">
        <div
          className="pc-shelf-counter"
          title={t("Дроп на питомца (быстро — сюда, удержать 0.85с — в чат) или Ctrl+V при наведении")}
        >
          <span className="pc-shelf-counter-badge">
            {activeTab === "shelf"
              ? `${items.length} / ${MAX_SHELF_ITEMS}`
              : `${clipEntries.length} / ${MAX_CLIPBOARD_HISTORY}`}
          </span>
          <span className="pc-shelf-counter-label">
            {activeTab === "shelf"
              ? t("элементов", "items")
              : t("в буфере", "in history")}
          </span>
        </div>
        <div className="pc-header-right">
          <div className="pc-header-actions">
            <button
              type="button"
              className="win-pill-btn is-accent"
              disabled={pinBusy}
              title={t("Закрепить буфер в Кармашек")}
              onClick={() => void handleQuickPinClipboard()}
            >
              <IconClipboard size={12} />
              <span>{t("Из буфера")}</span>
            </button>
            {activeTab === "shelf" && items.length > 0 && (
              <button
                type="button"
                className="win-icon-btn is-danger"
                title={t("Очистить кармашек")}
                onClick={() => clearShelf()}
              >
                <IconTrash size={13} />
              </button>
            )}
            {activeTab === "clipboard" && clipEntries.length > 0 && (
              <button
                type="button"
                className="win-icon-btn is-danger"
                title={t("Очистить историю буфера")}
                onClick={() => clearClipboardHistory()}
              >
                <IconTrash size={13} />
              </button>
            )}
            <WindowPinButton storageKey="dots-pin-petshelf" accent={accent} />
          </div>
        </div>
      </div>

      <div className="win-segmented" role="tablist">
        <button
          type="button"
          role="tab"
          aria-selected={activeTab === "shelf"}
          className={`win-seg-tab${activeTab === "shelf" ? " is-active" : ""}`}
          onClick={() => setActiveTab("shelf")}
        >
          <span>{t("Закреплено")}</span>
          <span className="win-seg-badge">{items.length}</span>
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={activeTab === "clipboard"}
          className={`win-seg-tab${activeTab === "clipboard" ? " is-active" : ""}`}
          onClick={() => setActiveTab("clipboard")}
        >
          {clipHistoryEnabled && <span className="shelf-tab-live-dot" />}
          <span>{t("Буфер")}</span>
          <span className="win-seg-badge">{clipEntries.length}</span>
        </button>
      </div>

      {toastText && <div className="shelf-toast">{toastText}</div>}

      <div className="pc-scroll-pane pc-shelf-pane">
        {activeTab === "shelf" ? (
          items.length === 0 ? (
            <div className="pc-empty">
              <div className="pc-empty-icon">
                <IconLayers size={19} />
              </div>
              <div className="pc-empty-title">{t("Кармашек пуст")}</div>
              <div className="pc-empty-sub">
                {t("Перетащи картинку, файл, папку, ссылку или текст прямо на питомца — или нажми Ctrl+V / «Из буфера».")}
              </div>
            </div>
          ) : (
            <div className="pc-shelf-list">
              {items.map((item) => (
                <div key={item.id} className="pc-shelf-card">
                  <div className="pc-shelf-card-head">
                    {item.kind === "image" && item.imageBase64 ? (
                      <img
                        className="pc-shelf-thumb"
                        src={`data:image/jpeg;base64,${item.imageBase64}`}
                        alt={item.title}
                      />
                    ) : (
                      <div className="pc-shelf-icon">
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

                    <div className="pc-shelf-card-body">
                      <div className="pc-shelf-card-title-row">
                        <div className="pc-shelf-card-title">{item.title}</div>
                        <span className="pc-shelf-card-time">
                          {formatShelfTime(item.createdAt)}
                        </span>
                      </div>
                      {item.ocrText ? (
                        <div className="pc-shelf-card-ocr">
                          {item.ocrText.slice(0, 140)}
                        </div>
                      ) : item.text ? (
                        <div className="pc-shelf-card-text">{item.text}</div>
                      ) : item.kind === "image" ? (
                        <div className="pc-shelf-card-hint">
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

                    <button
                      type="button"
                      className="pc-quick-chip pc-quick-chip-ai"
                      onClick={() => {
                        void openAiAsk({
                          mode: "shelf",
                          shelfItemJson: JSON.stringify(item),
                        });
                      }}
                    >
                      <IconSparkles size={11} />
                      <span>{t("ИИ")}</span>
                    </button>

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

                    <div className="pc-shelf-spacer" />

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
                      <IconClose size={11} />
                    </button>
                  </div>
                </div>
              ))}
            </div>
          )
        ) : (
          <div className="shelf-clip-pane">
            <div className="shelf-clip-controls">
              <label className="shelf-clip-toggle">
                <input
                  type="checkbox"
                  checked={clipHistoryEnabled}
                  onChange={(e) => setClipboardHistoryEnabled(e.target.checked)}
                />
                <span className="shelf-clip-switch" />
                <span className="shelf-clip-toggle-label">
                  {t("История буфера")} ({MAX_CLIPBOARD_HISTORY})
                </span>
              </label>

              <div className="shelf-clip-control-btns">
                <button
                  type="button"
                  className="pc-quick-chip"
                  disabled={pinBusy}
                  title={t("Захватить текущий текст или картинку из буфера")}
                  onClick={() => void handleCaptureToHistory()}
                >
                  + {t("Захватить")}
                </button>
                {clipEntries.length > 0 && (
                  <button
                    type="button"
                    className="pc-quick-chip shelf-clip-clear-chip"
                    onClick={() => clearClipboardHistory()}
                  >
                    {t("Очистить")}
                  </button>
                )}
              </div>
            </div>

            {clipEntries.length === 0 ? (
              <div className="pc-empty pc-empty-compact">
                <div className="pc-empty-icon">
                  <IconHistory size={19} />
                </div>
                <div className="pc-empty-title">
                  {clipHistoryEnabled ? t("История буфера пуста") : t("История буфера выключена")}
                </div>
                <div className="pc-empty-sub">
                  {clipHistoryEnabled
                    ? t("Копируй текст где угодно — он появится здесь. Для картинок нажми Ctrl+V или «Захватить».")
                    : t("Включи тумблер выше, чтобы запоминать до 15 последних копирований. Пока выключено — в фоне ничего не опрашивается.")}
                </div>
              </div>
            ) : (
              <div className="shelf-clip-list">
                {clipEntries.map((entry) => (
                  <div key={entry.id} className="shelf-clip-card">
                    <div className="shelf-clip-card-head">
                      {entry.kind === "image" && entry.imageBase64 ? (
                        <img
                          className="shelf-clip-thumb"
                          src={`data:image/jpeg;base64,${entry.imageBase64}`}
                          alt={entry.title}
                        />
                      ) : (
                        <div className="shelf-clip-icon">
                          {entry.kind === "url" ? "🔗" : "📝"}
                        </div>
                      )}
                      <div className="shelf-clip-copy">
                        <div className="shelf-clip-title-row">
                          <span className="shelf-clip-title">{entry.title}</span>
                          <span className="shelf-clip-time">{formatShelfTime(entry.createdAt)}</span>
                        </div>
                        {entry.text && (
                          <div className="shelf-clip-preview">{entry.text}</div>
                        )}
                      </div>
                    </div>

                    <div className="pc-shelf-actions">
                      <button
                        type="button"
                        className="pc-quick-chip"
                        style={{ color: accent }}
                        onClick={() => {
                          if (entry.text) lastPolledTextRef.current = entry.text;
                          void copyClipboardHistoryItem(entry);
                          flashCopied(entry.id);
                        }}
                      >
                        {copiedId === entry.id ? t("✓ Готово") : t("Копировать")}
                      </button>

                      <button
                        type="button"
                        className="pc-quick-chip shelf-clip-pin-chip"
                        onClick={() => handlePinHistoryEntry(entry)}
                      >
                        {pinnedEntryId === entry.id ? (
                          t("✓ Закреплено")
                        ) : (
                          <>
                            <IconClipboard size={11} />
                            <span>{t("Закрепить")}</span>
                          </>
                        )}
                      </button>

                      <div className="pc-shelf-spacer" />

                      <button
                        type="button"
                        className="pc-icon-btn pc-icon-danger"
                        title={t("Удалить")}
                        onClick={() => removeClipboardHistoryItem(entry.id)}
                      >
                        <IconClose size={11} />
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            )}
          </div>
        )}
      </div>
    </div>
  );
};
