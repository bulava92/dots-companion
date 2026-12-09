import React, { useEffect, useMemo, useRef, useState } from "react";
import { getCurrentWindow } from "@tauri-apps/api/window";
import {
  AI_PROVIDERS,
  askAIBrain,
  availableModelsFor,
  defaultAIBrainConfig,
  getProviderMeta,
  loadAIBrainConfig,
  resolvedRouteFor,
  resolveProviderKey,
  transcribeBlobWithCloud,
  type AIBrainConfig,
  type AIProviderKind,
  type AIRouteBinding,
  type AITaskRole,
} from "../lib/aiBrain";
import {
  aiEmitCommands,
  aiReadFileAttachment,
  aiTakePendingAsk,
  listenAiAskOpen,
  openControlTab,
  type AIAskLaunchPayload,
  type AIFileAttachmentPayload,
  type DetectedProviderKey,
} from "../lib/tauri";
import { addShelfText, type PetShelfItem } from "../lib/petShelf";
import { t, useUiLanguage } from "../lib/i18n";

type QuickContext =
  | { kind: "plain" }
  | { kind: "clipboard"; text: string; sourceLabel: string }
  | { kind: "shelf"; item: PetShelfItem };

function parseLaunchContext(payload: AIAskLaunchPayload): QuickContext {
  if (payload.mode === "clipboard" && payload.text?.trim()) {
    return {
      kind: "clipboard",
      text: payload.text.trim(),
      sourceLabel: payload.sourceLabel || t("Буфер обмена"),
    };
  }
  if (payload.mode === "shelf" && payload.shelfItemJson) {
    try {
      const item = JSON.parse(payload.shelfItemJson) as PetShelfItem;
      return { kind: "shelf", item };
    } catch {
      return { kind: "plain" };
    }
  }
  return { kind: "plain" };
}

export const AIQuickAskWindow: React.FC = () => {
  useUiLanguage();

  const [config, setConfig] = useState<AIBrainConfig>(defaultAIBrainConfig);
  const [externalKeys, setExternalKeys] = useState<Record<string, DetectedProviderKey>>({});
  const [cliBinaries, setCliBinaries] = useState<Record<string, string>>({});
  const [context, setContext] = useState<QuickContext>({ kind: "plain" });
  const [prompt, setPrompt] = useState("");
  const [deepMode, setDeepMode] = useState(false);
  const [manualRoute, setManualRoute] = useState<AIRouteBinding | null>(null);
  const [busy, setBusy] = useState(false);
  const [statusText, setStatusText] = useState("");
  const [reply, setReply] = useState("");
  const [toolSummaries, setToolSummaries] = useState<string[]>([]);
  const [routeLabel, setRouteLabel] = useState("");
  const [errorText, setErrorText] = useState("");
  const [copied, setCopied] = useState(false);
  const [savedToShelf, setSavedToShelf] = useState(false);

  // Voice recording state
  const [listening, setListening] = useState(false);
  const [liveTranscript, setLiveTranscript] = useState("");
  const speechRecRef = useRef<any>(null);
  const mediaRecRef = useRef<MediaRecorder | null>(null);
  const audioChunksRef = useRef<Blob[]>([]);
  const inputRef = useRef<HTMLInputElement | null>(null);
  const voiceTriggeredRef = useRef(false);

  const currentRole: AITaskRole = useMemo(() => {
    if (deepMode) return "deep";
    if (context.kind === "clipboard") return "clipboard";
    if (context.kind === "shelf") return "vision";
    return "quickAsk";
  }, [deepMode, context.kind]);

  const effectiveRoute: AIRouteBinding = useMemo(() => {
    return manualRoute ?? resolvedRouteFor(config, currentRole);
  }, [manualRoute, config, currentRole]);

  const activeMeta = useMemo(() => getProviderMeta(effectiveRoute.provider), [effectiveRoute.provider]);

  const reloadConfig = async () => {
    const loaded = await loadAIBrainConfig();
    setConfig(loaded.config);
    setExternalKeys(loaded.externalKeys);
    setCliBinaries(loaded.cliBinaries);
    return loaded;
  };

  const applyLaunch = async (payload: AIAskLaunchPayload) => {
    stopVoice(false);
    const loaded = await reloadConfig();
    const nextCtx = parseLaunchContext(payload);
    setContext(nextCtx);
    setPrompt("");
    setErrorText("");
    setStatusText("");
    if (nextCtx.kind !== "plain") {
      setReply("");
      setToolSummaries([]);
    }
    if (payload.mode === "clipboard" && !payload.text?.trim()) {
      setErrorText(t("Буфер обмена пуст."));
    }
    setTimeout(() => inputRef.current?.focus(), 60);
    if (payload.mode === "voice") {
      startVoice(loaded.config, loaded.externalKeys);
    }
  };

  useEffect(() => {
    let unlisten: (() => void) | null = null;
    (async () => {
      await reloadConfig();
      const pending = await aiTakePendingAsk();
      if (pending) {
        await applyLaunch(pending);
      } else {
        setTimeout(() => inputRef.current?.focus(), 60);
      }
      unlisten = await listenAiAskOpen((payload) => {
        void applyLaunch(payload);
      });
    })();

    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        stopVoice(false);
        void getCurrentWindow().hide().catch(() => {});
      }
    };
    window.addEventListener("keydown", onKey);
    return () => {
      unlisten?.();
      window.removeEventListener("keydown", onKey);
      stopVoice(false);
    };
  }, []);

  const stopVoice = (submitIfText: boolean) => {
    if (speechRecRef.current) {
      const rec = speechRecRef.current;
      speechRecRef.current = null;
      try {
        rec.onend = null;
        rec.stop();
      } catch {
        // ignore
      }
    }
    if (mediaRecRef.current) {
      const mr = mediaRecRef.current;
      mediaRecRef.current = null;
      if (!submitIfText) {
        mr.onstop = null;
        audioChunksRef.current = [];
      }
      try {
        if (mr.state !== "inactive") mr.stop();
      } catch {
        // ignore
      }
    }
    setListening(false);
  };

  const startVoice = (cfgOverride?: AIBrainConfig, extOverride?: Record<string, DetectedProviderKey>) => {
    if (listening) {
      if (mediaRecRef.current) {
        stopVoice(true);
      } else {
        const captured = liveTranscript.trim();
        stopVoice(false);
        if (captured) {
          setPrompt(captured);
          void handleSubmit(captured, true);
        }
      }
      return;
    }

    const activeCfg = cfgOverride ?? config;
    const activeExt = extOverride ?? externalKeys;
    setErrorText("");
    setLiveTranscript("");
    voiceTriggeredRef.current = true;

    if (activeCfg.sttProvider === "browser") {
      const SR = (window as any).SpeechRecognition || (window as any).webkitSpeechRecognition;
      if (!SR) {
        setErrorText(t("Встроенное распознавание речи недоступно — выбери OpenAI или DeepSeek ASR в Настройках → Нейросети."));
        return;
      }
      try {
        const rec = new SR();
        rec.lang = activeCfg.sttLocale || "ru-RU";
        rec.interimResults = true;
        rec.continuous = false;
        let finalStr = "";
        rec.onresult = (ev: any) => {
          let text = "";
          for (let i = 0; i < ev.results.length; i++) {
            text += ev.results[i][0].transcript;
          }
          finalStr = text.trim();
          setLiveTranscript(finalStr);
        };
        rec.onerror = (ev: any) => {
          setListening(false);
          speechRecRef.current = null;
          if (ev.error !== "aborted") {
            setErrorText(`${t("Ошибка распознавания речи")}: ${ev.error}`);
          }
        };
        rec.onend = () => {
          setListening(false);
          speechRecRef.current = null;
          if (finalStr) {
            setPrompt(finalStr);
            void handleSubmit(finalStr, true);
          }
        };
        speechRecRef.current = rec;
        rec.start();
        setListening(true);
      } catch (err) {
        setErrorText(String(err));
      }
      return;
    }

    // Cloud STT via MediaRecorder -> Rust curl multipart
    if (!navigator.mediaDevices?.getUserMedia) {
      setErrorText(t("Микрофон недоступен в этом окне."));
      return;
    }
    navigator.mediaDevices
      .getUserMedia({ audio: true })
      .then((stream) => {
        audioChunksRef.current = [];
        const mr = new MediaRecorder(stream);
        mr.ondataavailable = (ev) => {
          if (ev.data.size > 0) audioChunksRef.current.push(ev.data);
        };
        mr.onstop = async () => {
          stream.getTracks().forEach((tr) => tr.stop());
          const blob = new Blob(audioChunksRef.current, { type: "audio/webm" });
          audioChunksRef.current = [];
          if (blob.size < 256) return;
          setBusy(true);
          setStatusText(t("Распознаю речь…"));
          try {
            const text = await transcribeBlobWithCloud({
              blob,
              config: activeCfg,
              externalKeys: activeExt,
            });
            setBusy(false);
            setStatusText("");
            if (text) {
              setPrompt(text);
              void handleSubmit(text, true);
            }
          } catch (err) {
            setBusy(false);
            setStatusText("");
            setErrorText(err instanceof Error ? err.message : String(err));
          }
        };
        mediaRecRef.current = mr;
        mr.start();
        setListening(true);
      })
      .catch((err) => {
        setErrorText(`${t("Нет доступа к микрофону")}: ${err instanceof Error ? err.message : String(err)}`);
      });
  };

  const buildAttachmentFromShelf = async (item: PetShelfItem): Promise<AIFileAttachmentPayload | null> => {
    if (item.kind === "image" && item.imageBase64) {
      return {
        filename: item.title || "image.jpg",
        mimeType: "image/jpeg",
        base64Data: item.imageBase64,
        extractedText: item.ocrText ?? null,
      };
    }
    if (item.kind === "text") {
      return {
        filename: item.title || "note.txt",
        mimeType: "text/plain",
        base64Data: null,
        extractedText: item.text ?? item.title,
      };
    }
    if (item.kind === "url") {
      return {
        filename: item.title || "link",
        mimeType: "text/uri-list",
        base64Data: null,
        extractedText: `URL: ${item.text ?? item.title}`,
      };
    }
    if (item.kind === "file" && item.filePath) {
      return aiReadFileAttachment(item.filePath);
    }
    return null;
  };

  const handleSubmit = async (overrideText?: string, fromVoice = false) => {
    const raw = (overrideText ?? prompt).trim();
    if (!raw && context.kind === "plain") return;
    const userQuery =
      raw ||
      (context.kind === "clipboard"
        ? t("Кратко объясни суть этого текста.")
        : t("Коротко разбери содержимое этого файла и выдели главное."));

    stopVoice(false);
    setBusy(true);
    setErrorText("");
    setReply("");
    setToolSummaries([]);
    setCopied(false);
    setSavedToShelf(false);
    setRouteLabel(`${activeMeta.shortName} · ${effectiveRoute.model}`);
    setStatusText(`${t("Думает")} ${activeMeta.shortName}…`);

    const wasVoice = fromVoice || voiceTriggeredRef.current;
    voiceTriggeredRef.current = false;

    let fullPrompt = userQuery;
    let attachment: AIFileAttachmentPayload | null = null;
    let enableTools = true;

    if (context.kind === "clipboard") {
      fullPrompt = `${userQuery}\n\n[${context.sourceLabel}]:\n${context.text.slice(0, 12000)}`;
      enableTools = false;
    } else if (context.kind === "shelf") {
      attachment = await buildAttachmentFromShelf(context.item);
    }

    try {
      const res = await askAIBrain({
        config,
        externalKeys,
        prompt: fullPrompt,
        role: currentRole,
        routeOverride: manualRoute,
        attachment,
        enableTools,
        onStatus: (st) => setStatusText(st),
      });
      setReply(res.text);
      setToolSummaries(res.toolSummaries);
      setRouteLabel(`${getProviderMeta(res.route.provider).shortName} · ${res.route.model}`);
      setPrompt("");

      // Subtle mascot emotion without popping a duplicate card over the open modal
      const now = Date.now() / 1000;
      const cmds: unknown[] = [
        {
          id: `ai-anim-${Date.now()}`,
          kind: res.toolSummaries.length > 0 ? "wink" : "nod",
          expiresAt: now + 8,
        },
      ];
      if (config.autoSpeakReplies || (wasVoice && config.autoSpeakVoiceQueries)) {
        cmds.push({
          id: `ai-speak-${Date.now()}`,
          kind: "speak",
          text: res.text,
          expiresAt: now + 30,
        });
      }
      await aiEmitCommands(cmds);
    } catch (err) {
      setErrorText(err instanceof Error ? err.message : String(err));
    } finally {
      setBusy(false);
      setStatusText("");
    }
  };

  const handleCopy = async () => {
    if (!reply) return;
    await navigator.clipboard.writeText(reply).catch(() => {});
    setCopied(true);
    setTimeout(() => setCopied(false), 1400);
  };

  const handleSpeak = async () => {
    if (!reply) return;
    const now = Date.now() / 1000;
    await aiEmitCommands([{ id: `ai-tts-${Date.now()}`, kind: "speak", text: reply, expiresAt: now + 30 }]);
  };

  const handleSaveToShelf = () => {
    if (!reply) return;
    addShelfText(reply);
    setSavedToShelf(true);
    setTimeout(() => setSavedToShelf(false), 1400);
  };

  const readyProviders = AI_PROVIDERS.filter((p) => {
    if (p.id === effectiveRoute.provider) return true;
    if (p.isCLI) return Boolean(config.providers[p.id]?.baseURL?.trim() || cliBinaries[p.id]);
    return !p.requiresAPIKey || Boolean(resolveProviderKey(config, externalKeys, p.id).key);
  });

  return (
    <div className="aiask-shell">
      <div className="aiask-header">
        <div className="aiask-route-picker">
          <select
            className="aiask-select"
            value={`${effectiveRoute.provider}::${effectiveRoute.model}`}
            onChange={(e) => {
              const val = e.target.value;
              if (val === "AUTO") {
                setManualRoute(null);
                return;
              }
              const [provider, model] = val.split("::") as [AIProviderKind, string];
              setManualRoute({ provider, model });
            }}
          >
            <option value="AUTO">{t("Авто по задаче")}</option>
            {readyProviders.map((p) => (
              <optgroup key={p.id} label={p.title}>
                {availableModelsFor(config, p.id).map((m) => (
                  <option key={`${p.id}::${m}`} value={`${p.id}::${m}`}>
                    {p.shortName} · {m}
                  </option>
                ))}
              </optgroup>
            ))}
          </select>

          <button
            type="button"
            className={`aiask-chip ${deepMode ? "is-active-purple" : ""}`}
            onClick={() => setDeepMode((v) => !v)}
          >
            {t("Глубже")}
          </button>
        </div>

        <button
          type="button"
          className="aiask-icon-btn"
          title={t("Настройки нейросетей")}
          onClick={() => void openControlTab("aibrain")}
        >
          ⚙
        </button>
      </div>

      {context.kind === "clipboard" && (
        <div className="aiask-context">
          <div className="aiask-context-head">
            <span className="aiask-context-tag">{context.sourceLabel}</span>
            <button type="button" className="aiask-mini-close" onClick={() => setContext({ kind: "plain" })}>
              ×
            </button>
          </div>
          <div className="aiask-context-preview">{context.text.replace(/\s+/g, " ").slice(0, 150)}</div>
          <div className="aiask-preset-row">
            <button type="button" className="aiask-chip" onClick={() => void handleSubmit(t("Объясни этот текст простыми словами и по делу."))}>
              {t("Объяснить")}
            </button>
            <button type="button" className="aiask-chip" onClick={() => void handleSubmit(t("Переведи этот текст на русский естественно (если он уже на русском — на английский)."))}>
              {t("Перевести")}
            </button>
            <button type="button" className="aiask-chip" onClick={() => void handleSubmit(t("Предложи короткий, вежливый и естественный ответ на это сообщение."))}>
              {t("Ответить")}
            </button>
            <button type="button" className="aiask-chip" onClick={() => void handleSubmit(t("Сделай краткую выжимку в 2–4 пункта."))}>
              {t("Кратко")}
            </button>
          </div>
        </div>
      )}

      {context.kind === "shelf" && (
        <div className="aiask-context">
          <div className="aiask-context-head">
            <span className="aiask-context-tag">✨ {context.item.title}</span>
            <button type="button" className="aiask-mini-close" onClick={() => setContext({ kind: "plain" })}>
              ×
            </button>
          </div>
          <div className="aiask-preset-row">
            <button type="button" className="aiask-chip" onClick={() => void handleSubmit(t("Кратко разбери содержимое и выдели главное."))}>
              {t("Суть")}
            </button>
            <button type="button" className="aiask-chip" onClick={() => void handleSubmit(t("Извлеки текст и переведи на русский."))}>
              {t("Перевод")}
            </button>
            <button type="button" className="aiask-chip" onClick={() => void handleSubmit(t("Разбери проблему или ошибку на этом скрине/в файле и скажи, как починить."))}>
              {t("Ошибка")}
            </button>
          </div>
        </div>
      )}

      <form
        className="aiask-input-bar"
        onSubmit={(e) => {
          e.preventDefault();
          void handleSubmit();
        }}
      >
        <input
          ref={inputRef}
          className="aiask-input"
          type="text"
          value={prompt}
          disabled={busy}
          placeholder={t("Спроси Пикси или дай команду (таймер, помодоро, заметка)…")}
          onChange={(e) => setPrompt(e.target.value)}
        />
        <button
          type="button"
          className={`aiask-mic-btn ${listening ? "is-listening" : ""}`}
          title={t("Голосовой ввод (Ctrl+Alt+V)")}
          onClick={() => startVoice()}
        >
          {listening ? "■" : "🎙"}
        </button>
        <button type="submit" className="aiask-send-btn" disabled={busy} title={t("Отправить")}>
          ↑
        </button>
      </form>

      {listening && (
        <div className="aiask-listening">
          <span className="aiask-rec-dot" />
          <span className="aiask-listening-text">
            {liveTranscript || t("Слушаю… нажми ■ чтобы отправить")}
          </span>
        </div>
      )}

      {busy && (
        <div className="aiask-status">
          <span className="aiask-spinner" />
          <span>{statusText || t("Думаю…")}</span>
        </div>
      )}

      {errorText && (
        <div className="aiask-error">
          <span>{errorText}</span>
          {(errorText.includes("API") || errorText.includes("ключ") || errorText.includes("key")) && (
            <button type="button" className="aiask-chip" onClick={() => void openControlTab("aibrain")}>
              {t("Настроить")}
            </button>
          )}
        </div>
      )}

      {reply && (
        <div className="aiask-reply">
          {toolSummaries.length > 0 && (
            <div className="aiask-tools-row">
              {toolSummaries.map((s, idx) => (
                <span key={`${s}-${idx}`} className="aiask-tool-badge">
                  ✓ {s}
                </span>
              ))}
            </div>
          )}
          <div className="aiask-reply-text">{reply}</div>
          <div className="aiask-reply-footer">
            <span className="aiask-route-meta">{routeLabel}</span>
            <div className="aiask-reply-actions">
              <button type="button" className="aiask-chip" onClick={() => void handleCopy()}>
                {copied ? t("Скопировано") : t("Копировать")}
              </button>
              <button type="button" className="aiask-chip" onClick={() => void handleSpeak()}>
                {t("Озвучить")}
              </button>
              <button type="button" className="aiask-chip" onClick={handleSaveToShelf}>
                {savedToShelf ? t("Готово") : t("В Полку")}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
