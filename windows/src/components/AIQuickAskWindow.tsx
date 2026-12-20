import React, { useEffect, useMemo, useRef, useState } from "react";
import { getCurrentWindow } from "@tauri-apps/api/window";
import { getCurrentWebview } from "@tauri-apps/api/webview";
import {
  AI_PROVIDERS,
  askAIBrain,
  availableModelsFor,
  defaultAIBrainConfig,
  getProviderMeta,
  loadAIBrainConfig,
  resolvedRouteFor,
  resolveProviderKey,
  saveAIBrainConfig,
  transcribeBlobWithCloud,
  type AIBrainConfig,
  type AIChatTurn,
  type AIComputerAccessMode,
  type AIProviderKind,
  type AIRouteBinding,
  type AITaskRole,
} from "../lib/aiBrain";
import {
  deleteChatSession,
  formatSessionTime,
  loadChatSessions,
  makeChatSessionTitle,
  makeThumbFromBase64,
  MAX_PENDING_IMAGES,
  prepareChatImageFromBlob,
  saveChatSessions,
  upsertChatSession,
  type AIChatHistoryMessage,
  type AIChatSavedImage,
  type AIChatSession,
  type PreparedChatImage,
} from "../lib/aiChatHistory";
import {
  aiEmitCommands,
  aiReadClipboardImage,
  aiReadFileAttachment,
  aiTakePendingAsk,
  getBootstrap,
  isTauriEnv,
  listenAiAskOpen,
  listenSettingsUpdated,
  openControlTab,
  type AIAskLaunchPayload,
  type AIFileAttachmentPayload,
  type DetectedProviderKey,
} from "../lib/tauri";
import { formatLiveHotkey } from "../lib/hotkeys";
import type { AppSettings } from "../types/companion";
import {
  buildWorkerCatalog,
  runAIOrchestrator,
  type AIOrchestratorStep,
} from "../lib/aiOrchestrator";
import { addShelfText, base64ToBlob, type PetShelfItem } from "../lib/petShelf";
import { t, useUiLanguage } from "../lib/i18n";
import {
  loadMcpState,
  mcpStdioRunningIds,
  mcpStdioStopAll,
  type AIMCPServerCache,
  type AIMCPServerConfig,
} from "../lib/aiMcp";
import { AIMCPTabView, AIMarkdownText } from "./AIMCPTabView";
import { DarkSelect, type DarkSelectGroup, type DarkSelectOption } from "./DarkSelect";
import {
  IconArrowUp,
  IconBolt,
  IconBrain,
  IconChat,
  IconCheck,
  IconClose,
  IconCopy,
  IconEdit,
  IconGear,
  IconHistory,
  IconImage,
  IconLayers,
  IconLock,
  IconMic,
  IconShield,
  IconSparkles,
  IconSpeaker,
  IconStop,
  IconTimer,
  IconUnlock,
} from "./Icons";
import { WindowPinButton } from "./WindowPinButton";

type QuickContext =
  | { kind: "plain" }
  | { kind: "clipboard"; text: string; sourceLabel: string }
  | { kind: "shelf"; item: PetShelfItem };

interface QuickChatMessage {
  id: string;
  role: "user" | "assistant";
  text: string;
  routeLabel?: string;
  toolSummaries?: string[];
  orchestratorPlan?: string;
  orchestratorSteps?: AIOrchestratorStep[];
  showTrace?: boolean;
  contextTag?: string;
  images?: AIChatSavedImage[];
}

function makeSessionId(): string {
  return typeof crypto !== "undefined" && crypto.randomUUID
    ? crypto.randomUUID()
    : `chat-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
}

function toHistoryMessages(msgs: QuickChatMessage[]): AIChatHistoryMessage[] {
  return msgs.map((m) => ({
    id: m.id,
    role: m.role,
    text: m.text,
    routeLabel: m.routeLabel,
    toolSummaries: m.toolSummaries,
    orchestratorPlan: m.orchestratorPlan,
    orchestratorSteps: m.orchestratorSteps,
    contextTag: m.contextTag,
    images: m.images,
  }));
}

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
  const { isEnglish } = useUiLanguage();

  const [config, setConfig] = useState<AIBrainConfig>(defaultAIBrainConfig);
  const [appSettings, setAppSettings] = useState<AppSettings | null>(null);
  const [externalKeys, setExternalKeys] = useState<Record<string, DetectedProviderKey>>({});
  const [cliBinaries, setCliBinaries] = useState<Record<string, string>>({});
  const [context, setContext] = useState<QuickContext>({ kind: "plain" });
  const [prompt, setPrompt] = useState("");
  const [deepMode, setDeepMode] = useState(false);
  const [orchestratorMode, setOrchestratorMode] = useState(false);
  const [showMcpTab, setShowMcpTab] = useState(false);
  const [mcpServers, setMcpServers] = useState<AIMCPServerConfig[]>([]);
  const [mcpCaches, setMcpCaches] = useState<Record<string, AIMCPServerCache>>({});
  const [mcpRunningIds, setMcpRunningIds] = useState<string[]>([]);
  const [messages, setMessages] = useState<QuickChatMessage[]>([]);
  const [streamingText, setStreamingText] = useState("");
  const [pendingImages, setPendingImages] = useState<PreparedChatImage[]>([]);
  const [sessions, setSessions] = useState<AIChatSession[]>([]);
  const [sessionId, setSessionId] = useState<string>(() => makeSessionId());
  const [sessionCreatedAt, setSessionCreatedAt] = useState<number>(() => Date.now());
  const [historyOpen, setHistoryOpen] = useState(false);
  const [activeSteps, setActiveSteps] = useState<AIOrchestratorStep[]>([]);
  const [manualRoute, setManualRoute] = useState<AIRouteBinding | null>(null);
  const [busy, setBusy] = useState(false);
  const [statusText, setStatusText] = useState("");
  const [errorText, setErrorText] = useState("");
  const [copiedId, setCopiedId] = useState<string | null>(null);
  const [savedId, setSavedId] = useState<string | null>(null);

  // Voice recording state
  const [listening, setListening] = useState(false);
  const [liveTranscript, setLiveTranscript] = useState("");
  const speechRecRef = useRef<any>(null);
  const mediaRecRef = useRef<MediaRecorder | null>(null);
  const audioChunksRef = useRef<Blob[]>([]);
  const inputRef = useRef<HTMLInputElement | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const historyWrapRef = useRef<HTMLDivElement | null>(null);
  const messagesEndRef = useRef<HTMLDivElement | null>(null);
  const messagesRef = useRef<QuickChatMessage[]>([]);
  const sessionsRef = useRef<AIChatSession[]>([]);
  const sessionIdRef = useRef(sessionId);
  const sessionCreatedAtRef = useRef(sessionCreatedAt);
  const voiceTriggeredRef = useRef(false);
  const activeRequestIdRef = useRef(0);
  const showMcpTabRef = useRef(false);
  const historyOpenRef = useRef(false);

  useEffect(() => {
    showMcpTabRef.current = showMcpTab;
    if (!showMcpTab) {
      setTimeout(() => inputRef.current?.focus(), 40);
    }
  }, [showMcpTab]);

  const enabledMcpCount = useMemo(() => mcpServers.filter((s) => s.enabled).length, [mcpServers]);

  useEffect(() => {
    messagesRef.current = messages;
  }, [messages]);

  useEffect(() => {
    sessionsRef.current = sessions;
  }, [sessions]);

  useEffect(() => {
    sessionIdRef.current = sessionId;
    sessionCreatedAtRef.current = sessionCreatedAt;
  }, [sessionId, sessionCreatedAt]);

  useEffect(() => {
    historyOpenRef.current = historyOpen;
    if (!historyOpen) return;
    const onPointerDown = (e: MouseEvent) => {
      if (historyWrapRef.current && !historyWrapRef.current.contains(e.target as Node)) {
        setHistoryOpen(false);
      }
    };
    window.addEventListener("mousedown", onPointerDown);
    return () => window.removeEventListener("mousedown", onPointerDown);
  }, [historyOpen]);

  useEffect(() => {
    messagesEndRef.current?.scrollIntoView({
      behavior: streamingText ? "auto" : "smooth",
      block: "end",
    });
  }, [messages.length, busy, activeSteps.length, streamingText]);

  const currentRole: AITaskRole = useMemo(() => {
    if (orchestratorMode || deepMode) return "deep";
    if (pendingImages.length > 0 || context.kind === "shelf") return "vision";
    if (context.kind === "clipboard") return "clipboard";
    return "quickAsk";
  }, [orchestratorMode, deepMode, pendingImages.length, context.kind]);

  const workerCatalogSummary = useMemo(
    () => buildWorkerCatalog(config, externalKeys, cliBinaries).shortSummary,
    [config, externalKeys, cliBinaries]
  );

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
    if (nextCtx.kind !== "plain") {
      setContext(nextCtx);
    }
    setErrorText("");
    if (payload.mode === "clipboard" && !payload.text?.trim()) {
      setErrorText(t("Буфер обмена пуст."));
    }
    setTimeout(() => inputRef.current?.focus(), 60);
    if (payload.mode === "voice") {
      startVoice(loaded.config, loaded.externalKeys);
    }
  };

  const persistSession = (nextMessages: QuickChatMessage[], sid: string, createdAt: number) => {
    const historyMsgs = toHistoryMessages(nextMessages);
    if (historyMsgs.length === 0) return;
    const nextSession: AIChatSession = {
      id: sid,
      title: makeChatSessionTitle(historyMsgs),
      createdAt,
      updatedAt: Date.now(),
      messages: historyMsgs,
    };
    const nextList = upsertChatSession(sessionsRef.current, nextSession);
    sessionsRef.current = nextList;
    setSessions(nextList);
    void saveChatSessions(nextList);
  };

  const handleNewChat = () => {
    stopVoice(false);
    activeRequestIdRef.current += 1;
    setBusy(false);
    setStreamingText("");
    setMessages([]);
    setPendingImages([]);
    setActiveSteps([]);
    setContext({ kind: "plain" });
    setPrompt("");
    setErrorText("");
    setStatusText("");
    setCopiedId(null);
    setSavedId(null);
    setHistoryOpen(false);
    const nextId = makeSessionId();
    const now = Date.now();
    setSessionId(nextId);
    setSessionCreatedAt(now);
    setTimeout(() => inputRef.current?.focus(), 40);
  };

  const handleSelectSession = (session: AIChatSession) => {
    stopVoice(false);
    activeRequestIdRef.current += 1;
    setBusy(false);
    setStreamingText("");
    setActiveSteps([]);
    setContext({ kind: "plain" });
    setPendingImages([]);
    setErrorText("");
    setStatusText("");
    setSessionId(session.id);
    setSessionCreatedAt(session.createdAt);
    setMessages(session.messages.map((m) => ({ ...m, showTrace: false })));
    setHistoryOpen(false);
    setShowMcpTab(false);
    setTimeout(() => inputRef.current?.focus(), 40);
  };

  const handleDeleteSession = (id: string) => {
    const nextList = deleteChatSession(sessionsRef.current, id);
    sessionsRef.current = nextList;
    setSessions(nextList);
    void saveChatSessions(nextList);
    if (sessionIdRef.current === id) {
      handleNewChat();
    }
  };

  const handleClearHistory = () => {
    sessionsRef.current = [];
    setSessions([]);
    void saveChatSessions([]);
    setHistoryOpen(false);
  };

  const addImageBlobs = async (items: Array<{ blob: Blob; name?: string }>) => {
    if (!items.length) return;
    const prepared: PreparedChatImage[] = [];
    for (const item of items) {
      const img = await prepareChatImageFromBlob(item.blob, item.name);
      if (img) prepared.push(img);
    }
    if (!prepared.length) return;
    setPendingImages((prev) => {
      const slots = Math.max(0, MAX_PENDING_IMAGES - prev.length);
      if (slots <= 0) return prev;
      return [...prev, ...prepared.slice(0, slots)];
    });
    setErrorText("");
  };

  const handleClipboardPasteEvent = (e: ClipboardEvent | React.ClipboardEvent) => {
    const dt = e.clipboardData;
    const imgEntries: Array<{ blob: Blob; name?: string }> = [];
    if (dt?.items) {
      for (let i = 0; i < dt.items.length; i++) {
        const item = dt.items[i];
        if (item.kind === "file" && item.type.startsWith("image/")) {
          const file = item.getAsFile();
          if (file) {
            imgEntries.push({
              blob: file,
              name: file.name || `${t("Скриншот")}.jpg`,
            });
          }
        }
      }
    }
    if (imgEntries.length === 0 && dt?.files?.length) {
      for (let i = 0; i < dt.files.length; i++) {
        const file = dt.files[i];
        if (file.type.startsWith("image/") || /\.(png|jpe?g|webp|gif|bmp)$/i.test(file.name)) {
          imgEntries.push({
            blob: file,
            name: file.name || `${t("Скриншот")}.jpg`,
          });
        }
      }
    }
    const hasText = Boolean(dt?.getData("text/plain")?.trim());
    if (imgEntries.length > 0) {
      if (!hasText) {
        e.preventDefault();
      }
      void addImageBlobs(imgEntries);
      return;
    }
    if (!hasText && isTauriEnv()) {
      void (async () => {
        const nativeImg = await aiReadClipboardImage();
        if (!nativeImg) return;
        const blob = base64ToBlob(nativeImg);
        if (blob) {
          await addImageBlobs([{ blob, name: `${t("Скриншот")}.png` }]);
        }
      })();
    }
  };

  const handleDroppedFilePaths = async (paths: string[]) => {
    const imgEntries: Array<{ blob: Blob; name?: string }> = [];
    for (const p of paths) {
      if (!/\.(png|jpe?g|webp|gif|bmp)$/i.test(p)) continue;
      const att = await aiReadFileAttachment(p);
      if (att?.base64Data && att.mimeType.startsWith("image/")) {
        const blob = base64ToBlob(att.base64Data, att.mimeType);
        if (blob) imgEntries.push({ blob, name: att.filename });
      }
    }
    if (imgEntries.length > 0) {
      await addImageBlobs(imgEntries);
    }
  };

  const handleFileInputChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    const files = Array.from(e.target.files ?? []).filter((f) => f.type.startsWith("image/"));
    e.target.value = "";
    if (!files.length) return;
    void addImageBlobs(files.map((f) => ({ blob: f, name: f.name })));
    setTimeout(() => inputRef.current?.focus(), 30);
  };

  useEffect(() => {
    let unlisten: (() => void) | null = null;
    let unlistenSettings: (() => void) | null = null;
    let unlistenDrop: (() => void) | null = null;
    const refreshSettings = () => {
      void getBootstrap()
        .then((b) => setAppSettings(b.settings))
        .catch(() => {});
    };
    (async () => {
      refreshSettings();
      await reloadConfig();
      const [mcpState, running, savedSessions] = await Promise.all([
        loadMcpState(),
        mcpStdioRunningIds(),
        loadChatSessions(),
      ]);
      setMcpServers(mcpState.servers);
      setMcpCaches(mcpState.caches);
      setMcpRunningIds(running);
      setSessions(savedSessions);
      const pending = await aiTakePendingAsk();
      if (pending) {
        await applyLaunch(pending);
      } else {
        setTimeout(() => inputRef.current?.focus(), 60);
      }
      unlisten = await listenAiAskOpen((payload) => {
        void applyLaunch(payload);
      });
      unlistenSettings = await listenSettingsUpdated(refreshSettings).catch(() => null);
      if (isTauriEnv()) {
        unlistenDrop = await getCurrentWebview()
          .onDragDropEvent((event) => {
            if (event.payload.type === "drop" && event.payload.paths?.length) {
              void handleDroppedFilePaths(event.payload.paths);
            }
          })
          .catch(() => null);
      }
    })();

    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        if (historyOpenRef.current) {
          setHistoryOpen(false);
          return;
        }
        if (showMcpTabRef.current) {
          setShowMcpTab(false);
          return;
        }
        stopVoice(false);
        void mcpStdioStopAll();
        void getCurrentWindow().close().catch(() => {});
      }
    };
    const onWindowPaste = (e: ClipboardEvent) => {
      if (showMcpTabRef.current) return;
      const target = e.target as HTMLElement | null;
      if (target && (target.tagName === "INPUT" || target.tagName === "TEXTAREA")) {
        return;
      }
      handleClipboardPasteEvent(e);
    };
    window.addEventListener("keydown", onKey);
    window.addEventListener("paste", onWindowPaste);
    return () => {
      unlisten?.();
      unlistenSettings?.();
      unlistenDrop?.();
      window.removeEventListener("keydown", onKey);
      window.removeEventListener("paste", onWindowPaste);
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
    const attachedImages = [...pendingImages];
    if (!raw && context.kind === "plain" && attachedImages.length === 0) return;
    const userQuery =
      raw ||
      (attachedImages.length > 0
        ? attachedImages.length > 1
          ? t("Разбери эти изображения и выдели главное.")
          : t("Разбери это изображение и выдели главное.")
        : context.kind === "clipboard"
        ? t("Кратко объясни суть этого текста.")
        : t("Коротко разбери содержимое этого файла и выдели главное."));

    stopVoice(false);
    setHistoryOpen(false);
    const reqId = activeRequestIdRef.current + 1;
    activeRequestIdRef.current = reqId;
    const currentSid = sessionIdRef.current;
    const currentCreatedAt = sessionCreatedAtRef.current;
    const historySnapshot: AIChatTurn[] = messagesRef.current.map((m) => ({
      role: m.role,
      text: m.text,
    }));

    let fullPrompt = userQuery;
    let attachment: AIFileAttachmentPayload | null = null;
    let enableTools = true;
    let ctxTag: string | undefined;
    const savedThumbs: AIChatSavedImage[] = attachedImages.map((img) => ({
      filename: img.filename,
      thumbBase64: img.thumbBase64,
    }));

    if (context.kind === "clipboard") {
      fullPrompt = `${userQuery}\n\n[${context.sourceLabel}]:\n${context.text.slice(0, 12000)}`;
      enableTools = false;
      ctxTag = context.sourceLabel;
    } else if (context.kind === "shelf") {
      attachment = await buildAttachmentFromShelf(context.item);
      ctxTag = context.item.title;
      if (
        attachment?.base64Data &&
        attachment.mimeType.startsWith("image/") &&
        savedThumbs.length < MAX_PENDING_IMAGES
      ) {
        const shelfThumb = await makeThumbFromBase64(attachment.base64Data, attachment.mimeType);
        if (shelfThumb) {
          savedThumbs.unshift({ filename: attachment.filename, thumbBase64: shelfThumb });
        }
      }
    }

    const userMsgId = `u-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`;
    const userMsg: QuickChatMessage = {
      id: userMsgId,
      role: "user",
      text: userQuery,
      contextTag: ctxTag,
      images: savedThumbs.length > 0 ? savedThumbs : undefined,
    };
    const nextWithUser = [...messagesRef.current, userMsg];
    setMessages(nextWithUser);
    setPrompt("");
    setPendingImages([]);
    setStreamingText("");
    setBusy(true);
    setErrorText("");
    setActiveSteps([]);
    setStatusText(`${t("Думает")} ${activeMeta.shortName}…`);
    requestAnimationFrame(() => inputRef.current?.focus());

    const wasVoice = fromVoice || voiceTriggeredRef.current;
    voiceTriggeredRef.current = false;

    const imageInputs = attachedImages.map((img) => ({
      filename: img.filename,
      mimeType: img.mimeType,
      base64Data: img.base64Data,
    }));

    const onDelta = (delta: string) => {
      if (activeRequestIdRef.current === reqId) {
        setStreamingText((prev) => prev + delta);
      }
    };
    const onStreamReset = () => {
      if (activeRequestIdRef.current === reqId) {
        setStreamingText("");
      }
    };

    try {
      let res;
      let planSummary = "";
      let steps: AIOrchestratorStep[] = [];
      let label: string;

      if (orchestratorMode) {
        const orch = await runAIOrchestrator({
          config,
          externalKeys,
          cliBinaries,
          prompt: fullPrompt,
          routeOverride: manualRoute,
          attachment,
          images: imageInputs,
          history: historySnapshot,
          enableTools,
          onStatus: (st) => {
            if (activeRequestIdRef.current === reqId) setStatusText(st);
          },
          onStepsUpdate: (st) => {
            if (activeRequestIdRef.current === reqId) setActiveSteps(st);
          },
          onDelta,
          onStreamReset,
        });
        res = orch.reply;
        planSummary = orch.planSummary;
        steps = orch.steps;
        label =
          orch.steps.length > 0
            ? `${getProviderMeta(orch.orchestratorRoute.provider).shortName} · ${orch.orchestratorRoute.model} + ${orch.steps.length}`
            : `${getProviderMeta(res.route.provider).shortName} · ${res.route.model}`;
      } else {
        res = await askAIBrain({
          config,
          externalKeys,
          prompt: fullPrompt,
          role: currentRole,
          routeOverride: manualRoute,
          attachment,
          images: imageInputs,
          history: historySnapshot,
          enableTools,
          onStatus: (st) => {
            if (activeRequestIdRef.current === reqId) setStatusText(st);
          },
          onDelta,
          onStreamReset,
        });
        label = `${getProviderMeta(res.route.provider).shortName} · ${res.route.model}`;
      }

      if (activeRequestIdRef.current !== reqId) return;

      const botMsg: QuickChatMessage = {
        id: `a-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
        role: "assistant",
        text: res.text,
        routeLabel: label,
        toolSummaries: res.toolSummaries,
        orchestratorPlan: planSummary,
        orchestratorSteps: steps,
        showTrace: false,
      };
      const finalMessages = [...nextWithUser, botMsg];
      setStreamingText("");
      setMessages(finalMessages);
      persistSession(finalMessages, currentSid, currentCreatedAt);
      if (context.kind !== "plain") {
        setContext({ kind: "plain" });
      }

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
      if (activeRequestIdRef.current !== reqId) return;
      setStreamingText("");
      setMessages((prev) => prev.filter((m) => m.id !== userMsgId));
      setPrompt((cur) => (cur ? cur : raw));
      if (attachedImages.length > 0) {
        setPendingImages((cur) => (cur.length > 0 ? cur : attachedImages));
      }
      setErrorText(err instanceof Error ? err.message : String(err));
    } finally {
      if (activeRequestIdRef.current === reqId) {
        setBusy(false);
        setStreamingText("");
        setStatusText("");
        setActiveSteps([]);
        void mcpStdioRunningIds().then(setMcpRunningIds);
      }
    }
  };

  const handleToggleTrace = (id: string) => {
    setMessages((prev) => prev.map((m) => (m.id === id ? { ...m, showTrace: !m.showTrace } : m)));
  };

  const handleCopy = async (msg: QuickChatMessage) => {
    if (!msg.text) return;
    await navigator.clipboard.writeText(msg.text).catch(() => {});
    setCopiedId(msg.id);
    setTimeout(() => setCopiedId((cur) => (cur === msg.id ? null : cur)), 1400);
  };

  const handleSpeak = async (msg: QuickChatMessage) => {
    if (!msg.text) return;
    const now = Date.now() / 1000;
    await aiEmitCommands([{ id: `ai-tts-${Date.now()}`, kind: "speak", text: msg.text, expiresAt: now + 30 }]);
  };

  const handleSaveToShelf = (msg: QuickChatMessage) => {
    if (!msg.text) return;
    addShelfText(msg.text);
    setSavedId(msg.id);
    setTimeout(() => setSavedId((cur) => (cur === msg.id ? null : cur)), 1400);
  };

  const handleCancelRequest = () => {
    activeRequestIdRef.current += 1;
    setBusy(false);
    setStreamingText("");
    setStatusText("");
    setActiveSteps([]);
    setTimeout(() => inputRef.current?.focus(), 30);
  };

  const applyQuickPrompt = (text: string) => {
    setPrompt(text);
    requestAnimationFrame(() => {
      const el = inputRef.current;
      if (el) {
        el.focus();
        el.setSelectionRange(text.length, text.length);
      }
    });
  };

  const readyProviders = AI_PROVIDERS.filter((p) => {
    if (p.id === effectiveRoute.provider) return true;
    if (p.isCLI) return Boolean(config.providers[p.id]?.baseURL?.trim() || cliBinaries[p.id]);
    return !p.requiresAPIKey || Boolean(resolveProviderKey(config, externalKeys, p.id).key);
  });

  const routeAutoOptions: DarkSelectOption[] = useMemo(
    () => [
      {
        value: "AUTO",
        label: t("Авто по задаче"),
        icon: <IconSparkles size={12} />,
        badge: t("Авто"),
      },
    ],
    [isEnglish]
  );

  const routeGroups: DarkSelectGroup[] = useMemo(
    () =>
      readyProviders.map((p) => ({
        label: p.title,
        options: availableModelsFor(config, p.id).map((m) => ({
          value: `${p.id}::${m}`,
          label: m,
          shortLabel: `${p.shortName} · ${m}`,
          dotColor: p.accent,
          badge: p.isCLI ? "CLI" : undefined,
        })),
      })),
    [readyProviders, config]
  );

  const modeOptions: DarkSelectOption[] = useMemo(
    () => [
      {
        value: "fast",
        label: t("Быстрый"),
        icon: <IconBolt size={12} />,
      },
      {
        value: "deep",
        label: t("Глубже"),
        icon: <IconBrain size={12} />,
      },
      {
        value: "orchestrator",
        label: t("Оркестратор"),
        icon: <IconLayers size={12} />,
      },
    ],
    [isEnglish]
  );

  const accessOptions: DarkSelectOption[] = useMemo(
    () => [
      {
        value: "restricted",
        label: t("Ограниченный", "Restricted"),
        shortLabel: t("Огр.", "Safe"),
        icon: <IconLock size={12} />,
      },
      {
        value: "confirmDangerous",
        label: t("С подтверждением", "Confirm"),
        shortLabel: t("Подтв.", "Confirm"),
        icon: <IconShield size={12} />,
      },
      {
        value: "unrestricted",
        label: t("Полный доступ", "Full access"),
        shortLabel: t("Полный", "Full"),
        icon: <IconUnlock size={12} />,
      },
    ],
    [isEnglish]
  );

  const quickPromptChips = useMemo(
    () => [
      {
        id: "explain",
        label: t("Объяснить", "Explain"),
        prompt: t("Объясни простыми словами: ", "Explain in simple terms: "),
        icon: <IconSparkles size={12} />,
      },
      {
        id: "translate",
        label: t("Перевести", "Translate"),
        prompt: t("Переведи естественно на русский: ", "Translate naturally to English: "),
        icon: <IconChat size={12} />,
      },
      {
        id: "summarize",
        label: t("Суммаризовать", "Summarize"),
        prompt: t("Сделай краткую выжимку по пунктам: ", "Summarize into key bullet points: "),
        icon: <IconLayers size={12} />,
      },
      {
        id: "timer",
        label: t("Таймер 15 мин", "15m Timer"),
        prompt: t("Поставь таймер на 15 минут: ", "Set a timer for 15 minutes: "),
        icon: <IconTimer size={12} />,
      },
    ],
    [isEnglish]
  );

  return (
    <div
      className="aiask-shell"
      style={{ "--aiask-accent": activeMeta.accent } as React.CSSProperties}
      onDragOver={(e) => {
        if (e.dataTransfer?.types?.includes("Files")) e.preventDefault();
      }}
      onDrop={(e) => {
        const files = Array.from(e.dataTransfer?.files ?? []).filter(
          (f) => f.type.startsWith("image/") || /\.(png|jpe?g|webp|gif|bmp)$/i.test(f.name)
        );
        if (!files.length) return;
        e.preventDefault();
        void addImageBlobs(files.map((f) => ({ blob: f, name: f.name })));
      }}
    >
      <div className="aiask-header">
        <div className="aiask-route-picker">
          <DarkSelect
            className="aiask-route-select"
            title={t("Модель", "Model")}
            value={manualRoute ? `${effectiveRoute.provider}::${effectiveRoute.model}` : "AUTO"}
            displayLabel={`${activeMeta.shortName} · ${effectiveRoute.model}`}
            triggerDotColor={activeMeta.accent}
            options={routeAutoOptions}
            groups={routeGroups}
            menuMinWidth={224}
            onChange={(val) => {
              if (val === "AUTO") {
                setManualRoute(null);
                return;
              }
              const [provider, model] = val.split("::") as [AIProviderKind, string];
              setManualRoute({ provider, model });
            }}
          />

          <DarkSelect
            className={`aiask-mode-select ${orchestratorMode ? "is-orch" : deepMode ? "is-deep" : ""}`}
            title={t("Режим ответа", "Response mode")}
            value={orchestratorMode ? "orchestrator" : deepMode ? "deep" : "fast"}
            options={modeOptions}
            menuMinWidth={154}
            onChange={(mode) => {
              setDeepMode(mode === "deep");
              setOrchestratorMode(mode === "orchestrator");
            }}
          />

          <button
            type="button"
            className={`win-pill-btn aiask-mcp-btn ${showMcpTab ? "is-active-mint" : ""}`}
            onClick={() => setShowMcpTab((v) => !v)}
          >
            {(mcpRunningIds.length > 0 || enabledMcpCount > 0) && (
              <span className={`mcp-dot ${mcpRunningIds.length > 0 ? "is-green" : "is-mint"}`} />
            )}
            <span>{enabledMcpCount > 0 ? `MCP · ${enabledMcpCount}` : "MCP"}</span>
          </button>

          <DarkSelect
            className={`aiask-access-select ${
              config.computerAccessMode === "unrestricted"
                ? "is-unrestricted"
                : config.computerAccessMode === "confirmDangerous"
                ? "is-confirm"
                : ""
            }`}
            title={t("Доступ к компьютеру", "Computer Access")}
            value={config.computerAccessMode ?? "restricted"}
            options={accessOptions}
            menuAlign="right"
            menuMinWidth={176}
            onChange={(val) => {
              const nextMode = val as AIComputerAccessMode;
              const nextCfg: AIBrainConfig = { ...config, computerAccessMode: nextMode };
              setConfig(nextCfg);
              void saveAIBrainConfig(nextCfg);
            }}
          />
        </div>

        <div className="aiask-header-actions">
          <div className="aiask-history-wrap" ref={historyWrapRef}>
            <button
              type="button"
              className={`win-icon-btn aiask-history-btn ${historyOpen ? "is-active" : ""}`}
              title={t("История диалогов")}
              onClick={() => setHistoryOpen((v) => !v)}
            >
              <IconHistory size={14} />
              {sessions.length > 0 && <span className="aiask-history-badge">{sessions.length}</span>}
            </button>

            {historyOpen && (
              <div className="aiask-history-menu">
                <div className="aiask-history-head">
                  <span className="aiask-history-title">{t("История диалогов")}</span>
                  <button
                    type="button"
                    className="aiask-history-new-btn"
                    onClick={handleNewChat}
                  >
                    + {t("Новый чат")}
                  </button>
                </div>

                {sessions.length === 0 ? (
                  <div className="aiask-history-empty">{t("История пока пуста")}</div>
                ) : (
                  <div className="aiask-history-list">
                    {sessions.map((s) => (
                      <div
                        key={s.id}
                        className={`aiask-history-item ${s.id === sessionId ? "is-current" : ""}`}
                        onClick={() => handleSelectSession(s)}
                      >
                        <div className="aiask-history-item-copy">
                          <div className="aiask-history-item-title">{s.title}</div>
                          <div className="aiask-history-item-meta">
                            <span>{formatSessionTime(s.updatedAt)}</span>
                            <span>·</span>
                            <span>{s.messages.length}</span>
                          </div>
                        </div>
                        <button
                          type="button"
                          className="aiask-history-del-btn"
                          title={t("Удалить")}
                          onClick={(e) => {
                            e.stopPropagation();
                            handleDeleteSession(s.id);
                          }}
                        >
                          <IconClose size={11} />
                        </button>
                      </div>
                    ))}
                  </div>
                )}

                {sessions.length > 0 && (
                  <div className="aiask-history-foot">
                    <button
                      type="button"
                      className="aiask-history-clear-btn"
                      onClick={handleClearHistory}
                    >
                      {t("Очистить историю")}
                    </button>
                  </div>
                )}
              </div>
            )}
          </div>
          {(messages.length > 0 || busy) && (
            <button
              type="button"
              className="win-icon-btn"
              title={t("Новый чат")}
              onClick={handleNewChat}
            >
              <IconEdit size={13} />
            </button>
          )}
          <WindowPinButton storageKey="dots-pin-aiask" accent={activeMeta.accent} compact />
          <button
            type="button"
            className="win-icon-btn"
            title={t("Настройки нейросетей")}
            onClick={() => void openControlTab("aibrain")}
          >
            <IconGear size={14} />
          </button>
        </div>
      </div>

      {showMcpTab ? (
        <AIMCPTabView
          servers={mcpServers}
          caches={mcpCaches}
          isCLIProvider={Boolean(activeMeta.isCLI)}
          onServersChange={setMcpServers}
          onCachesChange={setMcpCaches}
          onRunningIdsChange={setMcpRunningIds}
          onBackToChat={() => setShowMcpTab(false)}
        />
      ) : (
        <>
          {orchestratorMode && (
        <div className="aiask-orch-banner">
          <span className="aiask-orch-text">
            {t("Оркестратор")}: {activeMeta.shortName} → {workerCatalogSummary}
          </span>
          <button
            type="button"
            className="aiask-orch-link"
            onClick={() => void openControlTab("aibrain")}
          >
            {t("Модели")}
          </button>
        </div>
      )}

      {messages.length === 0 && !busy && context.kind === "plain" && (
        <div className={`aiask-empty ${pendingImages.length > 0 ? "is-compact" : ""}`}>
          <div className="aiask-empty-medallion" aria-hidden="true">
            <IconSparkles size={22} />
          </div>
          <h2 className="aiask-empty-title">{t("Чем помочь?", "How can I help?")}</h2>
          <p className="aiask-empty-sub">
            {t(
              "Спроси о чём угодно, вставь скрин через Ctrl+V или перетащи картинку сюда",
              "Ask anything, paste a screenshot with Ctrl+V, or drop an image here"
            )}
          </p>
          <div className="aiask-empty-chips">
            {quickPromptChips.map((chip) => (
              <button
                key={chip.id}
                type="button"
                className="aiask-empty-chip"
                onClick={() => applyQuickPrompt(chip.prompt)}
              >
                <span className="aiask-empty-chip-icon">{chip.icon}</span>
                <span>{chip.label}</span>
              </button>
            ))}
          </div>
        </div>
      )}

      {(messages.length > 0 || busy) && (
        <div className="aiask-messages">
          {messages.map((msg) =>
            msg.role === "user" ? (
              <div key={msg.id} className="aiask-msg-user">
                {msg.contextTag && <div className="aiask-msg-tag">📎 {msg.contextTag}</div>}
                {msg.images && msg.images.length > 0 && (
                  <div className="aiask-msg-images">
                    {msg.images.map((img, idx) => (
                      <img
                        key={`${msg.id}-img-${idx}`}
                        className="aiask-msg-thumb"
                        src={`data:image/jpeg;base64,${img.thumbBase64}`}
                        alt={img.filename}
                        title={img.filename}
                      />
                    ))}
                  </div>
                )}
                <div className="aiask-msg-text">{msg.text}</div>
              </div>
            ) : (
              <div key={msg.id} className="aiask-msg-assistant">
                {msg.toolSummaries && msg.toolSummaries.length > 0 && (
                  <div className="aiask-tools-row">
                    {msg.toolSummaries.map((s, idx) => (
                      <span key={`${s}-${idx}`} className="aiask-tool-badge">
                        ✓ {s}
                      </span>
                    ))}
                  </div>
                )}
                {msg.orchestratorSteps && msg.orchestratorSteps.length > 0 && (
                  <div className="aiask-orch-trace">
                    <button
                      type="button"
                      className="aiask-orch-trace-toggle"
                      onClick={() => handleToggleTrace(msg.id)}
                    >
                      {msg.showTrace ? "▾" : "▸"} {t("Ход работы")} ({msg.orchestratorSteps.length})
                    </button>
                    {msg.showTrace && (
                      <div className="aiask-orch-trace-body">
                        {msg.orchestratorPlan && <div className="aiask-orch-plan">{msg.orchestratorPlan}</div>}
                        {msg.orchestratorSteps.map((st) => (
                          <div key={st.id} className="aiask-orch-trace-item">
                            <div className="aiask-orch-trace-head">
                              <span>{st.role}</span>
                              <span className="aiask-orch-route">
                                {st.routeLabel}
                                {st.durationMs ? ` · ${(st.durationMs / 1000).toFixed(1)}s` : ""}
                              </span>
                            </div>
                            <div className="aiask-orch-trace-out">
                              {st.status === "failed" ? st.error : st.output.slice(0, 260)}
                            </div>
                          </div>
                        ))}
                      </div>
                    )}
                  </div>
                )}
                <AIMarkdownText text={msg.text} />
                <div className="aiask-reply-footer">
                  <span className="aiask-route-meta">{msg.routeLabel}</span>
                  <div className="aiask-reply-actions">
                    <button
                      type="button"
                      className={`aiask-msg-icon-btn ${copiedId === msg.id ? "is-done" : ""}`}
                      title={copiedId === msg.id ? t("Скопировано") : t("Копировать")}
                      onClick={() => void handleCopy(msg)}
                    >
                      {copiedId === msg.id ? <IconCheck size={11} /> : <IconCopy size={11} />}
                    </button>
                    <button
                      type="button"
                      className="aiask-msg-icon-btn"
                      title={t("Озвучить")}
                      onClick={() => void handleSpeak(msg)}
                    >
                      <IconSpeaker size={12} />
                    </button>
                    <button
                      type="button"
                      className={`aiask-msg-icon-btn ${savedId === msg.id ? "is-done" : ""}`}
                      title={savedId === msg.id ? t("Готово") : t("В Полку")}
                      onClick={() => handleSaveToShelf(msg)}
                    >
                      {savedId === msg.id ? <IconCheck size={11} /> : "↓"}
                    </button>
                  </div>
                </div>
              </div>
            )
          )}

          {busy && (
            <div className="aiask-msg-assistant aiask-msg-streaming">
              {streamingText ? (
                <>
                  <AIMarkdownText text={streamingText} />
                  <div className="aiask-stream-foot">
                    <span className="aiask-stream-dot" />
                    <span>{activeMeta.shortName} · {effectiveRoute.model}</span>
                  </div>
                </>
              ) : (
                <div className="aiask-status-col">
                  <div className="aiask-status">
                    <span className="aiask-spinner" />
                    <span>{statusText || t("Думаю…")}</span>
                  </div>
                  {activeSteps.length > 0 && (
                    <div className="aiask-orch-list">
                      {activeSteps.map((st) => (
                        <div key={st.id} className="aiask-orch-row">
                          <span className={`aiask-orch-dot is-${st.status}`}>
                            {st.status === "done" ? "✓" : st.status === "failed" ? "!" : "…"}
                          </span>
                          <span className="aiask-orch-role">{st.role}</span>
                          <span className="aiask-orch-route">{st.routeLabel}</span>
                        </div>
                      ))}
                    </div>
                  )}
                </div>
              )}
            </div>
          )}
          <div ref={messagesEndRef} />
        </div>
      )}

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

      {listening && (
        <div className="aiask-listening">
          <span className="aiask-rec-dot" />
          <span className="aiask-listening-text">
            {liveTranscript || t("Слушаю… нажми ■ чтобы отправить")}
          </span>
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

      {pendingImages.length > 0 && (
        <div className="aiask-pending-images">
          {pendingImages.map((img) => (
            <div key={img.id} className="aiask-pending-thumb-wrap" title={img.filename}>
              <img
                className="aiask-pending-thumb"
                src={`data:image/jpeg;base64,${img.thumbBase64}`}
                alt={img.filename}
              />
              <button
                type="button"
                className="aiask-pending-remove"
                title={t("Убрать картинку")}
                onClick={() =>
                  setPendingImages((prev) => prev.filter((x) => x.id !== img.id))
                }
              >
                ×
              </button>
            </div>
          ))}
          <span className="aiask-pending-count">
            {pendingImages.length}/{MAX_PENDING_IMAGES}
          </span>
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
          ref={fileInputRef}
          type="file"
          accept="image/*"
          multiple
          className="aiask-hidden-file"
          onChange={handleFileInputChange}
        />
        <input
          ref={inputRef}
          className="aiask-input"
          type="text"
          value={prompt}
          placeholder={
            pendingImages.length > 0
              ? t("Что сделать с изображением? (Enter — разобрать)")
              : messages.length > 0
              ? t("Напиши продолжение…")
              : t("Спроси Пикси или вставь скрин (Ctrl+V)…")
          }
          onChange={(e) => setPrompt(e.target.value)}
          onPaste={handleClipboardPasteEvent}
        />
        <button
          type="button"
          className={`aiask-attach-btn ${pendingImages.length > 0 ? "has-items" : ""}`}
          disabled={pendingImages.length >= MAX_PENDING_IMAGES}
          title={t("Прикрепить картинку (или Ctrl+V)")}
          onClick={() => fileInputRef.current?.click()}
        >
          <IconImage size={14} />
        </button>
        <button
          type="button"
          className={`aiask-mic-btn ${listening ? "is-listening" : ""}`}
          title={(() => {
            const hk = formatLiveHotkey(appSettings, "aiVoiceInput");
            return hk ? `${t("Голосовой ввод")} (${hk})` : t("Голосовой ввод");
          })()}
          onClick={() => startVoice()}
        >
          {listening ? <IconStop size={11} /> : <IconMic size={14} />}
        </button>
        {busy ? (
          <button
            type="button"
            className="aiask-send-btn is-stop"
            title={t("Остановить", "Stop")}
            onClick={handleCancelRequest}
          >
            <IconStop size={11} />
          </button>
        ) : (
          <button
            type="submit"
            className="aiask-send-btn"
            disabled={!prompt.trim() && context.kind === "plain" && pendingImages.length === 0}
            title={t("Отправить")}
          >
            <IconArrowUp size={14} />
          </button>
        )}
      </form>
        </>
      )}
    </div>
  );
};
