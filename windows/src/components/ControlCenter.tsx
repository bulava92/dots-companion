import React, { useEffect, useMemo, useRef, useState } from "react";
import { Bot3DCanvas } from "./Bot3DCanvas";
import { CustomPetSection } from "./CustomPetSection";
import { PetStudioModal } from "./PetStudioModal";
import { LanguagePicker } from "./LanguagePicker";
import { SmartFeaturesCard } from "./SmartFeaturesCard";
import { PetGesturesCard } from "./PetGesturesCard";
import { PetLinkSettingsTab } from "./PetLinkSettingsTab";
import { AIBrainTab } from "./AIBrainTab";
import { SwitchRow } from "./SwitchRow";
import {
  UpdateBanner,
  UpdateSidebarButton,
  UpdateSystemRow,
  UpdateVersionTrigger,
} from "./UpdateBanner";
import { WindowPinButton } from "./WindowPinButton";
import {
  IconChat,
  IconCheck,
  IconChevronRight,
  IconEye,
  IconEyeOff,
  IconPalette,
  IconPause,
  IconPets,
  IconPlay,
  IconSliders,
  IconSparkles,
  IconTimer,
  IconWaveform,
} from "./Icons";
import {
  getOriginalDuration,
  getSignatureDuration,
  sampleOriginalMotion,
  sampleSignatureMotion,
  SIGNATURE_MOTIONS,
} from "../lib/animations";
import { playChime } from "../lib/audio";
import { useUiLanguage } from "../lib/i18n";
import { useAppUpdater } from "../lib/updater";
import {
  createPetLinkBridgeClient,
  type PetLinkSnapshot,
} from "../lib/petLink";
import {
  getActiveCustomPetId,
  loadCustomPets,
  saveCustomPet,
  selectCustomPet,
  subscribeCustomPets,
  type CustomPetSpec,
} from "../lib/customPets";
import {
  getBootstrap,
  listenPomodoroUpdated,
  listenSelectTab,
  listenSettingsUpdated,
  openChat,
  setAutostart,
  triggerAction,
  updateSettings,
} from "../lib/tauri";
import {
  CARD_STYLE_META,
  CHIME_OPTIONS,
  EYE_COLORS,
  SIZE_OPTIONS,
  SKINS,
  type AppSettings,
  type Bot3DPose,
  type BotSkin,
  type CardChime,
  type ChatOpenMode,
  type Effect,
  type PomodoroStateSnapshot,
  type SignatureMotion,
  type VoiceProvider,
} from "../types/companion";

type TabId = "overview" | "appearance" | "behavior" | "voice" | "aibrain" | "pomodoro" | "petlink";

const BASIC_ANIMATIONS: { title: string; effect: Effect }[] = [
  { title: "Подмигнуть", effect: "wink" },
  { title: "Помахать", effect: "wave" },
  { title: "Подпрыгнуть", effect: "hop" },
  { title: "Пируэт", effect: "pirouette" },
  { title: "Сальто", effect: "backflip" },
  { title: "Конфетти", effect: "confetti" },
];

const SIG_ANIMATIONS: { title: string; effect: SignatureMotion }[] = [
  { title: "Блин в полёте", effect: "skillet" },
  { title: "Карманная комета", effect: "comet" },
  { title: "Клюнуть носом", effect: "doze" },
  { title: "Воздушный поцелуй", effect: "heart" },
  { title: "В наушниках", effect: "music" },
  { title: "Кофе-брейк", effect: "coffee" },
];

const SKIN_GRADIENTS: Record<BotSkin, string> = {
  obsidian: "linear-gradient(135deg, #4d515e, #191b22)",
  ceramic: "linear-gradient(135deg, #f5f5f2, #b8b8b2)",
  copper: "linear-gradient(135deg, #cc7347, #572e1f)",
  smoked: "linear-gradient(135deg, rgba(128,148,184,0.85), #2e323d)",
};

function initialTabFromUrl(): TabId {
  const raw = new URLSearchParams(window.location.search).get("tab");
  if (
    raw === "overview" ||
    raw === "appearance" ||
    raw === "behavior" ||
    raw === "voice" ||
    raw === "aibrain" ||
    raw === "pomodoro" ||
    raw === "petlink"
  ) {
    return raw;
  }
  return "overview";
}

export const ControlCenter: React.FC = () => {
  const { t } = useUiLanguage();
  const [tab, setTab] = useState<TabId>(initialTabFromUrl);
  const [settings, setSettings] = useState<AppSettings | null>(null);
  const [runtimeDir, setRuntimeDir] = useState("");
  const [autostartOn, setAutostartOn] = useState(false);
  const [nameDraft, setNameDraft] = useState("Dots");
  const [chatDraft, setChatDraft] = useState("https://chatgpt.com/");
  const [chatAppDraft, setChatAppDraft] = useState("");
  const [serverDraft, setServerDraft] = useState("ws://127.0.0.1:8787/ws");
  const [previewMoodIdx, setPreviewMoodIdx] = useState(0);

  // Pet Link state bridged from OverlayApp
  const [petSnap, setPetSnap] = useState<PetLinkSnapshot>({
    status: "disabled",
    errorText: null,
    peers: [],
    messages: [],
    peerId: "",
  });
  const [activeCustomId, setActiveCustomId] = useState<string | null>(() => getActiveCustomPetId());
  const [customPetIds, setCustomPetIds] = useState<Set<string>>(() => new Set(loadCustomPets().map((p) => p.id)));
  const [studioOpen, setStudioOpen] = useState(false);
  const [studioInitialPet, setStudioInitialPet] = useState<CustomPetSpec | null>(null);
  const [diagOpen, setDiagOpen] = useState(false);
  const [diagCopied, setDiagCopied] = useState(false);
  const [pomodoroSnap, setPomodoroSnap] = useState<PomodoroStateSnapshot | null>(null);
  const [pomodoroNowMs, setPomodoroNowMs] = useState(() => Date.now());
  const updater = useAppUpdater();

  const bridgeRef = useRef<ReturnType<typeof createPetLinkBridgeClient> | null>(null);
  const previewClipRef = useRef<{ kind: Effect; start: number; dur: number } | null>(null);

  const miniPoseRef = useRef<Bot3DPose>({
    mood: { type: "neutral", blink: 0, lookX: 0.12, lookY: 0, sly: 0.25 },
    skin: "obsidian",
    eyeColor: "ice",
    prop: { type: "none" },
    visorLabel: null,
    ringAlert: false,
    yaw: 12,
    pitch: -4,
    roll: 0,
    scaleX: 1,
    scaleY: 1,
    scaleZ: 1,
    dx: 0,
    dy: 0,
    workingGlow: 0,
    nightDim: false,
    earL: 0,
    earR: 0,
    armL: 0,
    armR: 0,
  });

  const poseRef = useRef<Bot3DPose>({
    mood: { type: "neutral", blink: 0, lookX: 0.15, lookY: -0.05, sly: 0.35 },
    skin: "obsidian",
    eyeColor: "ice",
    prop: { type: "none" },
    visorLabel: null,
    ringAlert: false,
    yaw: 14,
    pitch: -4,
    roll: 0,
    scaleX: 1,
    scaleY: 1,
    scaleZ: 1,
    dx: 0,
    dy: 0,
    workingGlow: 0,
    nightDim: false,
    earL: 0,
    earR: 0,
    armL: 0,
    armR: 0,
  });

  const refresh = async () => {
    try {
      const boot = await getBootstrap();
      setSettings(boot.settings);
      setRuntimeDir(boot.runtimeDir);
      setAutostartOn(boot.autostartEnabled);
      setNameDraft(boot.settings.companionName || "Dots");
      setChatDraft(boot.settings.chatUrl || "https://chatgpt.com/");
      setChatAppDraft(boot.settings.chatAppPath || "");
      setServerDraft(boot.settings.petLinkServerUrl || "ws://127.0.0.1:8787/ws");
    } catch {
      // ignore in browser preview
    }
  };

  useEffect(() => {
    let active = true;
    void refresh();
    const unlisteners: Array<() => void> = [];
    const register = (p: Promise<() => void>) => {
      p.then((fn) => {
        if (active) unlisteners.push(fn);
        else fn();
      }).catch(() => {});
    };
    register(listenSettingsUpdated(() => void refresh()));
    register(listenPomodoroUpdated((snap) => setPomodoroSnap(snap)));
    register(
      listenSelectTab((t) => {
        if (
          t === "overview" ||
          t === "appearance" ||
          t === "behavior" ||
          t === "voice" ||
          t === "aibrain" ||
          t === "pomodoro" ||
          t === "petlink"
        ) {
          setTab(t);
        }
      })
    );

    const bridge = createPetLinkBridgeClient((snap) => setPetSnap(snap));
    bridgeRef.current = bridge;
    const unsubPets = subscribeCustomPets(() => {
      setActiveCustomId(getActiveCustomPetId());
      setCustomPetIds(new Set(loadCustomPets().map((p) => p.id)));
    });

    return () => {
      active = false;
      unsubPets();
      unlisteners.forEach((f) => f());
      bridge.close();
      bridgeRef.current = null;
    };
  }, []);

  useEffect(() => {
    if (tab !== "pomodoro" || !pomodoroSnap?.running || pomodoroSnap.paused) return;
    setPomodoroNowMs(Date.now());
    const id = window.setInterval(() => setPomodoroNowMs(Date.now()), 500);
    return () => window.clearInterval(id);
  }, [tab, pomodoroSnap?.running, pomodoroSnap?.paused]);

  useEffect(() => {
    if (!settings) return;
    miniPoseRef.current = {
      ...miniPoseRef.current,
      skin: settings.skin,
      eyeColor: settings.eyeColor,
      hdrGlow: !!settings.hdrGlow,
      hdrIntensity: settings.hdrIntensity ?? 1.0,
    };
  }, [settings?.skin, settings?.eyeColor, settings?.hdrGlow, settings?.hdrIntensity]);

  useEffect(() => {
    if (!settings || tab !== "appearance" || studioOpen) return;
    let raf = 0;
    const tick = (nowMs: number) => {
      if (document.hidden) {
        raf = 0;
        return;
      }
      const clip = previewClipRef.current;
      if (clip) {
        const t = Math.min(1, (nowMs - clip.start) / 1000 / clip.dur);
        if (t >= 1) {
          previewClipRef.current = null;
        } else {
          const p = SIGNATURE_MOTIONS.has(clip.kind as SignatureMotion)
            ? sampleSignatureMotion(clip.kind as SignatureMotion, t)
            : sampleOriginalMotion(clip.kind, t);
          poseRef.current = {
            ...p,
            skin: settings.skin,
            eyeColor: settings.eyeColor,
            visorLabel: null,
            ringAlert: false,
            scaleZ: (p.scaleX + p.scaleY) * 0.5,
            workingGlow: 0,
            nightDim: false,
            hdrGlow: !!settings.hdrGlow,
            hdrIntensity: settings.hdrIntensity ?? 1.0,
          };
          raf = requestAnimationFrame(tick);
          return;
        }
      }

      const t = nowMs / 1000;
      const mood: Bot3DPose["mood"] =
        previewMoodIdx % 3 === 1
          ? { type: "wink", amount: 1 }
          : previewMoodIdx % 3 === 2
          ? { type: "happy", amount: 1 }
          : { type: "neutral", blink: 0, lookX: Math.sin(t * 0.7) * 0.22, lookY: -0.04, sly: 0.35 };

      poseRef.current = {
        mood,
        skin: settings.skin,
        eyeColor: settings.eyeColor,
        prop: { type: "none" },
        visorLabel: null,
        ringAlert: false,
        yaw: 10 + Math.sin(t * 0.7) * 7,
        pitch: -3 + Math.sin(t * 1.1) * 2.5,
        roll: Math.sin(t * 0.9) * 1.4,
        scaleX: 1,
        scaleY: 1,
        scaleZ: 1,
        dx: 0,
        dy: Math.sin(t * 1.6) * 0.014,
        workingGlow: 0,
        nightDim: false,
        hdrGlow: !!settings.hdrGlow,
        hdrIntensity: settings.hdrIntensity ?? 1.0,
        earL: 0,
        earR: 0,
        armL: 0,
        armR: 0,
      };
      raf = requestAnimationFrame(tick);
    };
    const onVis = () => {
      if (!document.hidden && !raf) raf = requestAnimationFrame(tick);
    };
    document.addEventListener("visibilitychange", onVis);
    if (!document.hidden) raf = requestAnimationFrame(tick);
    return () => {
      document.removeEventListener("visibilitychange", onVis);
      if (raf) cancelAnimationFrame(raf);
    };
  }, [settings, previewMoodIdx, tab, studioOpen]);

  const patchSettings = async (patch: Partial<AppSettings>) => {
    if (!settings) return;
    const next = { ...settings, ...patch };
    setSettings(next);
    const saved = await updateSettings(next);
    setSettings(saved);
  };

  const patchPomodoro = async (patch: Partial<AppSettings["pomodoro"]>) => {
    if (!settings) return;
    await patchSettings({ pomodoro: { ...settings.pomodoro, ...patch } });
  };

  const playPreviewAndMascot = (effect: Effect) => {
    const dur = SIGNATURE_MOTIONS.has(effect as SignatureMotion)
      ? getSignatureDuration(effect as SignatureMotion)
      : getOriginalDuration(effect);
    previewClipRef.current = { kind: effect, start: performance.now(), dur };
    void triggerAction({ type: "animate", effect });
  };

  const accentMeta = useMemo(() => {
    const id = settings?.eyeColor ?? "ice";
    return EYE_COLORS.find((c) => c.id === id) ?? EYE_COLORS[0];
  }, [settings?.eyeColor]);

  if (!settings) {
    return <div className="cc-loading">{t("Загрузка настроек…")}</div>;
  }

  const dndActive = settings.dndUntil < 0 || settings.dndUntil > Date.now() / 1000;
  const displayName = settings.companionName?.trim() || "Dots";
  const currentSkinTitle = t(SKINS.find((s) => s.id === settings.skin)?.title ?? "Обсидиан + Титан");
  const currentSizeOpt =
    SIZE_OPTIONS.find((o) => Math.abs(o.size - settings.size) < 1) ?? SIZE_OPTIONS[2];
  const otherPeers = petSnap.peers.filter((p) => p.peerId !== petSnap.peerId);
  const petStatusLabel =
    !settings.petLinkEnabled
      ? t("Выкл")
      : petSnap.status === "connected"
      ? t(`Онлайн (${petSnap.peers.length})`, `Online (${petSnap.peers.length})`)
      : petSnap.status === "connecting"
      ? t("Подключение…")
      : petSnap.status === "error"
      ? petSnap.errorText || t("Ошибка")
      : t("Оффлайн");
  const petStatusColor =
    !settings.petLinkEnabled
      ? "#7f8699"
      : petSnap.status === "connected"
      ? "#4be38f"
      : petSnap.status === "connecting"
      ? "#ffad52"
      : petSnap.status === "error"
      ? "#ff6b6b"
      : "#7f8699";

  const tabs: {
    id: TabId;
    title: string;
    subtitle?: string;
    badge?: string | null;
    icon: React.ReactNode;
  }[] = [
    {
      id: "overview",
      title: t("Обзор"),
      subtitle: settings.visible ? t("На экране") : t("Скрыт"),
      badge: settings.visible ? "#4be38f" : "#7f8699",
      icon: <IconSparkles size={13} />,
    },
    {
      id: "appearance",
      title: t("Внешность"),
      subtitle: currentSkinTitle,
      badge: accentMeta.accent,
      icon: <IconPalette size={13} />,
    },
    {
      id: "behavior",
      title: t("Поведение"),
      subtitle: settings.dotsEnabled ? "Dots / MCP" : t("Автономно"),
      badge: settings.gazeEverywhere ? accentMeta.accent : null,
      icon: <IconSliders size={13} />,
    },
    {
      id: "voice",
      title: t("Звук и голос"),
      subtitle: dndActive ? t("Тихо") : settings.voiceEnabled ? settings.voiceProvider : t("Выкл"),
      badge: dndActive ? "#ffad52" : settings.voiceEnabled ? "#4be38f" : null,
      icon: <IconWaveform size={13} />,
    },
    {
      id: "aibrain",
      title: t("Нейросети"),
      subtitle: t("DeepSeek / GPT / Gemini / Claude"),
      badge: null,
      icon: <IconSparkles size={13} />,
    },
    {
      id: "pomodoro",
      title: t("Помодоро"),
      subtitle: t(`${settings.pomodoro.workMinutes}/${settings.pomodoro.breakMinutes} мин`, `${settings.pomodoro.workMinutes}/${settings.pomodoro.breakMinutes} min`),
      badge: null,
      icon: <IconTimer size={13} />,
    },
    {
      id: "petlink",
      title: t("Питомцы"),
      subtitle:
        (petSnap.unreadCount ?? 0) > 0
          ? t(`Новых: ${petSnap.unreadCount}`, `Unread: ${petSnap.unreadCount}`)
          : petStatusLabel,
      badge:
        (petSnap.unreadCount ?? 0) > 0
          ? "#fb923c"
          : settings.petLinkEnabled
          ? petStatusColor
          : null,
      icon: <IconPets size={13} />,
    },
  ];

  return (
    <div
      className="cc-shell"
      style={{
        ["--cc-accent" as string]: accentMeta.accent,
        ["--cc-accent-glow" as string]: accentMeta.glow,
      }}
    >
      {/* Sidebar */}
      <aside className="cc-sidebar">
        <div className="cc-brand">
          <div className="cc-brand-avatar">
            <div className="cc-brand-glow" />
            <Bot3DCanvas size={38} poseRef={miniPoseRef} />
          </div>
          <div className="cc-brand-meta">
            <div className="cc-brand-title">{displayName}</div>
            <UpdateVersionTrigger
              currentVersion={updater.currentVersion}
              state={updater.state}
              onCheck={() => void updater.checkForUpdates(true)}
              onShowBanner={updater.showBanner}
            />
          </div>
          <div className="cc-brand-pin">
            <WindowPinButton storageKey="dots-pin-control" accent={accentMeta.accent} compact />
          </div>
        </div>

        <nav className="cc-nav">
          {tabs.map((navTab) => {
            const active = tab === navTab.id;
            return (
              <button
                key={navTab.id}
                type="button"
                className={`cc-nav-item ${active ? "is-active" : ""}`}
                onClick={() => setTab(navTab.id)}
              >
                <span className="cc-nav-icon-box">{navTab.icon}</span>
                <span className="cc-nav-text">
                  <span className="cc-nav-title">{navTab.title}</span>
                  {navTab.subtitle && <span className="cc-nav-sub">{navTab.subtitle}</span>}
                </span>
                {navTab.badge && (
                  <span
                    className="cc-nav-dot"
                    style={{ backgroundColor: navTab.badge, boxShadow: `0 0 6px ${navTab.badge}` }}
                  />
                )}
              </button>
            );
          })}
        </nav>

        <div className="cc-sidebar-footer">
          {settings.dotsEnabled && (
            <button
              type="button"
              className="cc-cta-primary"
              onClick={() => void openChat()}
            >
              <IconChat size={13} color="#0b0d12" />
              <span>{t("Открыть чат с Dots")}</span>
            </button>
          )}
          <button
            type="button"
            className="cc-cta-secondary"
            onClick={() => void patchSettings({ visible: !settings.visible })}
          >
            {settings.visible ? <IconEyeOff size={13} /> : <IconEye size={13} />}
            <span>{settings.visible ? t("Спрятать питомца") : t("Показать питомца")}</span>
          </button>
          <UpdateSidebarButton
            currentVersion={updater.currentVersion}
            state={updater.state}
            dismissed={updater.dismissed}
            onCheck={() => void updater.checkForUpdates(true)}
            onInstall={(rel) => void updater.installUpdate(rel)}
            onShowBanner={updater.showBanner}
          />
        </div>
      </aside>

      {/* Detail Pane */}
      <main className="cc-main">
        <div className="cc-ambient-glow" />
        <UpdateBanner
          state={updater.state}
          dismissed={updater.dismissed}
          onInstall={(rel) => void updater.installUpdate(rel)}
          onOpenRelease={(url) => void updater.openReleasePage(url)}
          onRetry={() => void updater.checkForUpdates(true)}
          onDismiss={updater.dismissBanner}
        />

        {tab === "overview" && (
          <div className="cc-page">
            <header className="cc-page-header">
              <div>
                <h1 className="cc-h1">{t("Обзор")}</h1>
                <p className="cc-subtitle">{t("Статусы, анимации и последние карточки в одном месте")}</p>
              </div>
              <div className="cc-header-actions">
                <button
                  type="button"
                  className="cc-pill-btn"
                  onClick={() => void triggerAction({ type: "toggleQuickTimer" })}
                >
                  <IconTimer size={12} />
                  <span>{t("Быстрый таймер")}</span>
                </button>
                <button
                  type="button"
                  className="cc-pill-btn is-accent"
                  onClick={() => playPreviewAndMascot("confetti")}
                >
                  <IconSparkles size={12} />
                  <span>{t("Конфетти")}</span>
                </button>
              </div>
            </header>

            <div className="cc-tile-grid">
              <button type="button" className="cc-status-tile" onClick={() => setTab("appearance")}>
                <span className="cc-tile-icon" style={{ color: settings.visible ? "#4be38f" : "#8b92a6", background: settings.visible ? "rgba(75,227,143,0.16)" : "rgba(255,255,255,0.06)" }}>
                  <IconSparkles size={15} />
                </span>
                <span className="cc-tile-body">
                  <span className="cc-tile-label">{displayName}</span>
                  <span className="cc-tile-value">{settings.visible ? t("На экране") : t("Скрыт")}</span>
                </span>
                <IconChevronRight size={13} color="rgba(255,255,255,0.28)" />
              </button>

              <button type="button" className="cc-status-tile" onClick={() => setTab("pomodoro")}>
                <span className="cc-tile-icon" style={{ color: "#ffad52", background: "rgba(255,173,82,0.16)" }}>
                  <IconTimer size={15} />
                </span>
                <span className="cc-tile-body">
                  <span className="cc-tile-label">{t("Помодоро")}</span>
                  <span className="cc-tile-value">
                    {t(`${settings.pomodoro.workMinutes}/${settings.pomodoro.breakMinutes} мин`, `${settings.pomodoro.workMinutes}/${settings.pomodoro.breakMinutes} min`)}
                  </span>
                </span>
                <IconChevronRight size={13} color="rgba(255,255,255,0.28)" />
              </button>

              <button type="button" className="cc-status-tile" onClick={() => setTab("behavior")}>
                <span className="cc-tile-icon" style={{ color: settings.dotsEnabled ? accentMeta.accent : "#8b92a6", background: settings.dotsEnabled ? "rgba(189,224,255,0.14)" : "rgba(255,255,255,0.06)" }}>
                  <IconChat size={15} />
                </span>
                <span className="cc-tile-body">
                  <span className="cc-tile-label">Dots / MCP</span>
                  <span className="cc-tile-value">
                    {settings.dotsEnabled ? (settings.chatOpenMode === "app" ? t("Приложение") : t("Браузер")) : t("Выключен")}
                  </span>
                </span>
                <IconChevronRight size={13} color="rgba(255,255,255,0.28)" />
              </button>

              <button type="button" className="cc-status-tile" onClick={() => setTab("petlink")}>
                <span className="cc-tile-icon" style={{ color: petStatusColor, background: "rgba(255,255,255,0.06)" }}>
                  <IconPets size={15} />
                </span>
                <span className="cc-tile-body">
                  <span className="cc-tile-label">{t("Питомцы")}</span>
                  <span className="cc-tile-value">{petStatusLabel}</span>
                </span>
                <IconChevronRight size={13} color="rgba(255,255,255,0.28)" />
              </button>
            </div>

            <section className="cc-card">
              <div className="cc-card-head">
                <div>
                  <h2 className="cc-card-title">{t("Анимации и фирменные трюки")}</h2>
                  <p className="cc-card-sub">{t(`Нажми, чтобы ${displayName} исполнил реакцию прямо на экране`, `Click to make ${displayName} perform a reaction right on screen`)}</p>
                </div>
              </div>
              <div className="cc-grid-3">
                {BASIC_ANIMATIONS.map((a) => (
                  <button
                    key={a.effect}
                    type="button"
                    className="cc-pill-btn is-full"
                    onClick={() => playPreviewAndMascot(a.effect)}
                  >
                    {t(a.title)}
                  </button>
                ))}
              </div>
              <div className="cc-divider" />
              <div className="cc-grid-3">
                {SIG_ANIMATIONS.map((a) => (
                  <button
                    key={a.effect}
                    type="button"
                    className="cc-pill-btn is-full"
                    onClick={() => playPreviewAndMascot(a.effect)}
                  >
                    {t(a.title)}
                  </button>
                ))}
              </div>
            </section>

            <section className="cc-card">
              <div className="cc-card-head">
                <h2 className="cc-card-title">{t(`История карточек (${settings.cardHistory.length})`, `Card History (${settings.cardHistory.length})`)}</h2>
                {settings.cardHistory.length > 0 && (
                  <button
                    type="button"
                    className="cc-link-btn"
                    onClick={() => void patchSettings({ cardHistory: [] })}
                  >
                    {t("Очистить")}
                  </button>
                )}
              </div>
              {settings.cardHistory.length === 0 ? (
                <div className="cc-muted">{t("Карточек пока не было")}</div>
              ) : (
                <div className="cc-history-list">
                  {settings.cardHistory.slice(0, 6).map((item, idx) => (
                    <button
                      key={item.id}
                      type="button"
                      className="cc-history-item"
                      onClick={() => void triggerAction({ type: "reopenHistory", index: idx })}
                    >
                      <span className="cc-history-style">{t(CARD_STYLE_META[item.style]?.label ?? item.style.toUpperCase())}</span>
                      <span className="cc-history-text">{item.text}</span>
                    </button>
                  ))}
                </div>
              )}
            </section>
          </div>
        )}

        {tab === "appearance" && (
          <div className="cc-page">
            <header className="cc-page-header">
              <div>
                <h1 className="cc-h1">{t("Внешность")}</h1>
                <p className="cc-subtitle">{t("Живое 3D-превью скина, LED-глаза, размер и имя")}</p>
              </div>
            </header>

            <div className="cc-hero-preview">
              <div
                className="cc-preview-stage"
                title={t("Нажми, чтобы сменить эмоцию")}
                onClick={() => setPreviewMoodIdx((n) => n + 1)}
              >
                <div className="cc-preview-halo" />
                {!studioOpen && <Bot3DCanvas size={108} poseRef={poseRef} />}
              </div>
              <div className="cc-hero-controls">
                <div>
                  <div className="cc-hero-title">{currentSkinTitle}</div>
                  <div className="cc-hero-meta">
                    {t(`Глаза: ${t(accentMeta.title)} · Размер: ${t(currentSizeOpt.label)} (${currentSizeOpt.size} pt)`, `Eyes: ${t(accentMeta.title)} · Size: ${t(currentSizeOpt.label)} (${currentSizeOpt.size} pt)`)}
                  </div>
                </div>
                <div className="cc-grid-2">
                  {EYE_COLORS.map((c) => (
                    <button
                      key={c.id}
                      type="button"
                      className={`cc-eye-btn ${settings.eyeColor === c.id ? "is-selected" : ""}`}
                      style={{
                        ["--eye-color" as string]: c.accent,
                      }}
                      onClick={() => void patchSettings({ eyeColor: c.id })}
                    >
                      <span
                        className="cc-swatch"
                        style={{ backgroundColor: c.accent, boxShadow: `0 0 8px ${c.glow}` }}
                      />
                      <span>{t(c.title)}</span>
                    </button>
                  ))}
                </div>
              </div>
            </div>

            <section className="cc-card">
              <h2 className="cc-card-title">{t("Скин корпуса и размер")}</h2>
              <div className="cc-grid-2">
                {SKINS.map((s) => (
                  <button
                    key={s.id}
                    type="button"
                    className={`cc-skin-btn ${!activeCustomId && settings.skin === s.id ? "is-selected" : ""}`}
                    onClick={() => {
                      selectCustomPet(null);
                      void patchSettings({ skin: s.id });
                    }}
                  >
                    <span className="cc-skin-orb" style={{ background: SKIN_GRADIENTS[s.id] }} />
                    <span className="cc-skin-name">{t(s.title)}</span>
                    {settings.skin === s.id && (
                      <span className="cc-skin-check">
                        <IconCheck size={12} color={accentMeta.accent} />
                      </span>
                    )}
                  </button>
                ))}
              </div>

              <div className="cc-size-row">
                {SIZE_OPTIONS.map((opt) => (
                  <button
                    key={opt.size}
                    type="button"
                    className={`cc-size-btn ${Math.abs(settings.size - opt.size) < 1 ? "is-selected" : ""}`}
                    onClick={() => void patchSettings({ size: opt.size })}
                  >
                    <span className="cc-size-name">{t(opt.label)}</span>
                    <span className="cc-size-pt">{opt.size} pt</span>
                  </button>
                ))}
              </div>
              <div className="cc-switch-stack">
                <SwitchRow
                  title={t("HDR-режим")}
                  subtitle={t("Усиленное свечение глаз, акцентов и бликов металла (и Display P3, если экран поддерживает); ночью приглушается")}
                  checked={!!settings.hdrGlow}
                  onChange={(v) => void patchSettings({ hdrGlow: v })}
                />
                {settings.hdrGlow && (
                  <div className="cc-inline-field" style={{ gap: 10, paddingTop: 4 }}>
                    <span className="cc-muted" style={{ fontSize: 12 }}>{t("Яркость HDR")}</span>
                    <input type="range" min={0.5} max={2.0} step={0.05} value={settings.hdrIntensity ?? 1.0} onChange={(e) => void patchSettings({ hdrIntensity: Number(e.target.value) })} style={{ flex: 1 }} />
                    <span className="cc-muted" style={{ fontSize: 12, width: 38, textAlign: "right" }}>{Math.round((settings.hdrIntensity ?? 1.0) * 100)}%</span>
                  </div>
                )}
              </div>
            </section>

            <CustomPetSection
              activeCustomId={activeCustomId}
              onOpenStudio={(pet) => {
                setStudioInitialPet(pet);
                setStudioOpen(true);
              }}
            />

            <section className="cc-card">
              <h2 className="cc-card-title">{t("Имя и отображение")}</h2>
              <div className="cc-inline-field">
                <input
                  className="cc-input"
                  value={nameDraft}
                  placeholder="Dots"
                  onChange={(e) => setNameDraft(e.target.value)}
                  onBlur={() => void patchSettings({ companionName: nameDraft.trim() || "Dots" })}
                  onKeyDown={(e) => {
                    if (e.key === "Enter") {
                      void patchSettings({ companionName: nameDraft.trim() || "Dots" });
                    }
                  }}
                />
                {displayName !== "Dots" && (
                  <button
                    type="button"
                    className="cc-pill-btn"
                    onClick={() => {
                      setNameDraft("Dots");
                      void patchSettings({ companionName: "Dots" });
                    }}
                  >
                    {t("Сброс")}
                  </button>
                )}
              </div>
              <div className="cc-divider" />
              <LanguagePicker />
            </section>
          </div>
        )}

        {tab === "behavior" && (
          <div className="cc-page">
            <header className="cc-page-header">
              <div>
                <h1 className="cc-h1">{t("Поведение и система")}</h1>
                <p className="cc-subtitle">{t("Слежение за курсором, модули, чат и хоткеи Windows")}</p>
              </div>
            </header>

            <section className="cc-card">
              <h2 className="cc-card-title">{t("Умное поведение")}</h2>
              <div className="cc-switch-stack">
                <SwitchRow
                  title={t("Слежение за курсором")}
                  checked={settings.gazeTracking}
                  onChange={(v) => void patchSettings({ gazeTracking: v })}
                />
                {settings.gazeTracking && (
                  <div className="cc-sub-panel">
                    <SwitchRow
                      title={t("Следить по всему экрану")}
                      checked={settings.gazeEverywhere}
                      onChange={(v) => void patchSettings({ gazeEverywhere: v })}
                    />
                  </div>
                )}
                <SwitchRow
                  title={t("Ночной режим визора (23:00–07:00)")}
                  checked={settings.nightVisorEnabled}
                  onChange={(v) => void patchSettings({ nightVisorEnabled: v })}
                />
                <SwitchRow
                  title={t("Реакции на низкий заряд батареи (≤ 15%)")}
                  checked={settings.batteryReactions}
                  onChange={(v) => void patchSettings({ batteryReactions: v })}
                />
              </div>
            </section>

            <section className="cc-card">
              <div className="cc-card-head">
                <div>
                  <h2 className="cc-card-title">{t("Модули и интеграции")}</h2>
                  <p className="cc-card-sub">{t("Отключи Dots / MCP, чтобы питомец работал полностью автономно")}</p>
                </div>
              </div>
              <div className="cc-switch-stack">
                <SwitchRow
                  title={t("Интеграция Dots / MCP (inbox и чат)")}
                  checked={settings.dotsEnabled}
                  onChange={(v) => void patchSettings({ dotsEnabled: v })}
                />
                {settings.dotsEnabled && (
                  <div className="cc-sub-panel">
                    <div className="cc-row-between">
                      <span className="cc-field-label">{t("Открывать чат через")}</span>
                      <div className="cc-segmented">
                        {(
                          [
                            ["app", t("Приложение")],
                            ["browser", t("Сайт (браузер)")],
                          ] as [ChatOpenMode, string][]
                        ).map(([mode, label]) => (
                          <button
                            key={mode}
                            type="button"
                            className={`cc-seg-btn ${settings.chatOpenMode === mode ? "is-active" : ""}`}
                            onClick={() => void patchSettings({ chatOpenMode: mode })}
                          >
                            {label}
                          </button>
                        ))}
                      </div>
                    </div>

                    <div className="cc-field-group">
                      <span className="cc-field-label">{t("URL чата")}</span>
                      <input
                        className="cc-input"
                        value={chatDraft}
                        onChange={(e) => setChatDraft(e.target.value)}
                        onBlur={() =>
                          void patchSettings({ chatUrl: chatDraft.trim() || "https://chatgpt.com/" })
                        }
                      />
                    </div>

                    {settings.chatOpenMode === "app" && (
                      <div className="cc-field-group">
                        <span className="cc-field-label">{t("Путь к приложению (опционально — автопоиск ChatGPT/Codex)")}</span>
                        <input
                          className="cc-input"
                          placeholder="C:\\Users\\...\\ChatGPT.exe"
                          value={chatAppDraft}
                          onChange={(e) => setChatAppDraft(e.target.value)}
                          onBlur={() => void patchSettings({ chatAppPath: chatAppDraft.trim() })}
                        />
                      </div>
                    )}

                    <div className="cc-field-group">
                      <span className="cc-field-label">{t("Папка протокола MCP")}</span>
                      <code className="cc-code">{runtimeDir || "%APPDATA%\\dots-companion"}</code>
                    </div>
                  </div>
                )}

                <div className="cc-divider" />

                <SwitchRow
                  title={t("Связь питомцев (Pet Link / Мини-чат)")}
                  checked={settings.petLinkEnabled}
                  onChange={(v) => void patchSettings({ petLinkEnabled: v })}
                />
              </div>
            </section>

            <section className="cc-card">
              <h2 className="cc-card-title">{t("Управление и система")}</h2>
              <div className="cc-switch-stack">
                <SwitchRow
                  title={t("Запускать при входе в Windows")}
                  checked={autostartOn}
                  onChange={(v) => void setAutostart(v).then(setAutostartOn)}
                />
                <SwitchRow
                  title={t("Глобальные горячие клавиши")}
                  checked={settings.hotKeysEnabled}
                  onChange={(v) => void patchSettings({ hotKeysEnabled: v })}
                />
              </div>
              <div className="cc-shortcuts-grid">
                {settings.dotsEnabled && (
                  <div className="cc-shortcut-row">
                    <code>Ctrl + Alt + A</code>
                    <span>{t("Открыть чат с Dots")}</span>
                  </div>
                )}
                <div className="cc-shortcut-row">
                  <code>Ctrl + Alt + H</code>
                  <span>{t("Показать / спрятать")}</span>
                </div>
                <div className="cc-shortcut-row">
                  <code>Ctrl + Alt + T</code>
                  <span>{t("Быстрый таймер")}</span>
                </div>
                <div className="cc-shortcut-row">
                  <code>Ctrl + Alt + K</code>
                  <span>{t("Панель управления")}</span>
                </div>
              </div>
              <div className="cc-divider" />
              <div className="cc-row-between" style={{ marginBottom: 8 }}>
                <span className="cc-field-label">{t("Диагностика приложения", "App diagnostics")}</span>
                <button
                  type="button"
                  className="cc-pill-btn"
                  onClick={() => {
                    setDiagCopied(false);
                    setDiagOpen(true);
                  }}
                >
                  {t("Открыть отчёт", "Open report")}
                </button>
              </div>
              <UpdateSystemRow
                currentVersion={updater.currentVersion}
                state={updater.state}
                onCheck={() => void updater.checkForUpdates(true)}
                onInstall={(rel) => void updater.installUpdate(rel)}
              />
            </section>
          </div>
        )}

        {tab === "voice" && (
          <div className="cc-page">
            <header className="cc-page-header">
              <div>
                <h1 className="cc-h1">{t("Звук и голос")}</h1>
                <p className="cc-subtitle">{t("Озвучка карточек (OpenAI, Gemini, Windows), сигналы и «Не беспокоить»")}</p>
              </div>
            </header>

            <section className="cc-card">
              <h2 className="cc-card-title">{t("Озвучка (TTS)")}</h2>
              <div className="cc-switch-stack">
                <SwitchRow
                  title={t("Включить озвучку голосом")}
                  checked={settings.voiceEnabled}
                  onChange={(v) => void patchSettings({ voiceEnabled: v })}
                />
                {settings.voiceEnabled && (
                  <>
                    <SwitchRow
                      title={t("Озвучивать карточки автоматически")}
                      checked={settings.autoSpeakCards}
                      onChange={(v) => void patchSettings({ autoSpeakCards: v })}
                    />
                    <div className="cc-divider" />
                    <div className="cc-row-between">
                      <span className="cc-field-label">{t("Провайдер")}</span>
                      <div className="cc-segmented">
                        {(
                          [
                            ["local", "Windows"],
                            ["openai", "OpenAI"],
                            ["gemini", "Gemini"],
                          ] as [VoiceProvider, string][]
                        ).map(([id, label]) => (
                          <button
                            key={id}
                            type="button"
                            className={`cc-seg-btn ${settings.voiceProvider === id ? "is-active" : ""}`}
                            onClick={() => void patchSettings({ voiceProvider: id })}
                          >
                            {label}
                          </button>
                        ))}
                      </div>
                    </div>

                    {settings.voiceProvider !== "local" && (
                      <div className="cc-sub-panel">
                        <div className="cc-field-group">
                          <span className="cc-field-label">
                            {settings.voiceProvider === "openai" ? "OpenAI API Key" : "Gemini API Key"}
                          </span>
                          <input
                            type="password"
                            className="cc-input"
                            placeholder="sk-... / AIza..."
                            value={
                              settings.voiceProvider === "openai"
                                ? settings.apiKeyOpenAI
                                : settings.apiKeyGemini
                            }
                            onChange={(e) =>
                              void patchSettings(
                                settings.voiceProvider === "openai"
                                  ? { apiKeyOpenAI: e.target.value }
                                  : { apiKeyGemini: e.target.value }
                              )
                            }
                          />
                        </div>
                        <div className="cc-field-group">
                          <span className="cc-field-label">{t("Голос (например coral / Aoede)")}</span>
                          <input
                            className="cc-input"
                            value={settings.voiceName}
                            onChange={(e) => void patchSettings({ voiceName: e.target.value })}
                          />
                        </div>
                      </div>
                    )}
                  </>
                )}
              </div>
            </section>

            <section className="cc-card">
              <h2 className="cc-card-title">{t("Звук карточек и «Не беспокоить»")}</h2>
              <div className="cc-pill-row">
                {CHIME_OPTIONS.map((c) => (
                  <button
                    key={c.id}
                    type="button"
                    className={`cc-pill-btn ${settings.chime === c.id ? "is-accent" : ""}`}
                    onClick={() => {
                      playChime(c.id, 0.45);
                      void patchSettings({ chime: c.id });
                    }}
                  >
                    {t(c.title)}
                  </button>
                ))}
              </div>
              <div className="cc-divider" />
              <div className="cc-pill-row">
                <button
                  type="button"
                  className={`cc-pill-btn ${!dndActive ? "is-accent" : ""}`}
                  onClick={() => void patchSettings({ dndUntil: 0 })}
                >
                  {t("Выкл")}
                </button>
                <button
                  type="button"
                  className="cc-pill-btn"
                  onClick={() => void patchSettings({ dndUntil: Date.now() / 1000 + 1800 })}
                >
                  {t("30 мин")}
                </button>
                <button
                  type="button"
                  className="cc-pill-btn"
                  onClick={() => void patchSettings({ dndUntil: Date.now() / 1000 + 3600 })}
                >
                  {t("1 час")}
                </button>
                <button
                  type="button"
                  className={`cc-pill-btn ${settings.dndUntil < 0 ? "is-warn" : ""}`}
                  onClick={() => void patchSettings({ dndUntil: -1 })}
                >
                  {t("До отмены")}
                </button>
              </div>
              <SwitchRow
                title={t("Тихо во время режима «Не беспокоить»")}
                checked={settings.quietCalls}
                onChange={(v) => void patchSettings({ quietCalls: v })}
              />
              <SwitchRow
                title={t("Клик по питомцу мьютит микрофон")}
                checked={settings.clickToMuteMic ?? true}
                onChange={(v) => void patchSettings({ clickToMuteMic: v })}
              />
            </section>
            <PetGesturesCard />
            <SmartFeaturesCard settings={settings} patchSettings={patchSettings} />
          </div>
        )}

        {tab === "pomodoro" && (
          <div className="cc-page">
            <header className="cc-page-header">
              <div>
                <h1 className="cc-h1">{t("Помодоро")}</h1>
                <p className="cc-subtitle">{t("Фокус-сессии, мини-визор у фигурки и раздельные звуки")}</p>
              </div>
            </header>

            <section className="cc-card">
              {(() => {
                const pomActive = Boolean(pomodoroSnap && pomodoroSnap.phase !== "idle");
                const pomTotalSec = Math.max(
                  1,
                  pomActive
                    ? (pomodoroSnap!.phase === "work"
                        ? pomodoroSnap!.workMinutes
                        : pomodoroSnap!.phase === "long_break"
                        ? pomodoroSnap!.longBreakMinutes
                        : pomodoroSnap!.breakMinutes) * 60
                    : settings.pomodoro.workMinutes * 60
                );
                const pomRemSec = pomActive
                  ? pomodoroSnap!.running && !pomodoroSnap!.paused && pomodoroSnap!.endsAt
                    ? Math.max(0, Math.ceil(pomodoroSnap!.endsAt - pomodoroNowMs / 1000))
                    : Math.max(0, Math.round(pomodoroSnap!.remainingSeconds))
                  : pomTotalSec;
                const pomRatio = pomActive ? Math.max(0, Math.min(1, pomRemSec / pomTotalSec)) : 0.75;
                const pomMins = String(Math.floor(pomRemSec / 60)).padStart(2, "0");
                const pomSecs = String(pomRemSec % 60).padStart(2, "0");
                const pomPhaseLabel = !pomActive
                  ? t("Фокус")
                  : pomodoroSnap!.paused
                  ? t("Пауза", "Paused")
                  : pomodoroSnap!.phase === "work"
                  ? t("Фокус")
                  : pomodoroSnap!.phase === "long_break"
                  ? t("Отдых")
                  : t("Перерыв");
                const circ = 2 * Math.PI * 46;
                return (
                  <div className="cc-pom-hero">
                    <div className="cc-pom-ring">
                      <svg width="108" height="108" viewBox="0 0 108 108">
                        <circle cx="54" cy="54" r="46" fill="none" stroke="rgba(255,255,255,0.09)" strokeWidth="7" />
                        <circle
                          cx="54"
                          cy="54"
                          r="46"
                          fill="none"
                          stroke={accentMeta.accent}
                          strokeWidth="7"
                          strokeLinecap="round"
                          strokeDasharray={circ}
                          strokeDashoffset={circ * (1 - pomRatio)}
                          transform="rotate(-90 54 54)"
                          style={{ filter: `drop-shadow(0 0 6px ${accentMeta.glow})`, transition: "stroke-dashoffset 0.35s linear" }}
                        />
                      </svg>
                      <div className="cc-pom-ring-text">
                        <div className="cc-pom-clock">
                          {pomMins}:{pomSecs}
                        </div>
                        <div className="cc-pom-phase">{pomPhaseLabel}</div>
                      </div>
                    </div>

                <div className="cc-pom-actions">
                  <div className="cc-pill-row">
                    <button
                      type="button"
                      className="cc-pill-btn is-accent"
                      onClick={() => void triggerAction({ type: "pomodoroToggle" })}
                    >
                      <IconPlay size={10} />
                      <span>{t("Старт / Стоп")}</span>
                    </button>
                    <button
                      type="button"
                      className="cc-pill-btn"
                      onClick={() => void triggerAction({ type: "pomodoroPause" })}
                    >
                      <IconPause size={10} />
                      <span>{t("Пауза")}</span>
                    </button>
                    <button
                      type="button"
                      className="cc-pill-btn"
                      onClick={() => void triggerAction({ type: "pomodoroSkip" })}
                    >
                      <span>{t("Дальше")}</span>
                    </button>
                  </div>
                  <SwitchRow
                    title={t("Показывать мини-визор у фигурки")}
                    checked={settings.pomodoro.showTimer}
                    onChange={(v) => void patchPomodoro({ showTimer: v })}
                  />
                </div>
                  </div>
                );
              })()}
            </section>

            <section className="cc-card">
              <h2 className="cc-card-title">{t("Длительности и периоды")}</h2>
              <div className="cc-preset-rows">
                <div className="cc-row-between">
                  <span className="cc-field-label">{t("Работа")}</span>
                  <div className="cc-pill-row">
                    {[15, 20, 25, 30].map((m) => (
                      <button
                        key={m}
                        type="button"
                        className={`cc-pill-btn ${settings.pomodoro.workMinutes === m ? "is-accent" : ""}`}
                        onClick={() => void patchPomodoro({ workMinutes: m })}
                      >
                        {t(`${m} мин`, `${m} min`)}
                      </button>
                    ))}
                  </div>
                </div>
                <div className="cc-row-between">
                  <span className="cc-field-label">{t("Перерыв")}</span>
                  <div className="cc-pill-row">
                    {[5, 10, 15].map((m) => (
                      <button
                        key={m}
                        type="button"
                        className={`cc-pill-btn ${settings.pomodoro.breakMinutes === m ? "is-accent" : ""}`}
                        onClick={() => void patchPomodoro({ breakMinutes: m })}
                      >
                        {t(`${m} мин`, `${m} min`)}
                      </button>
                    ))}
                  </div>
                </div>
                <div className="cc-row-between">
                  <span className="cc-field-label">{t("Периодов до отдыха")}</span>
                  <div className="cc-pill-row">
                    {[2, 3, 4, 6].map((n) => (
                      <button
                        key={n}
                        type="button"
                        className={`cc-pill-btn ${settings.pomodoro.periods === n ? "is-accent" : ""}`}
                        onClick={() => void patchPomodoro({ periods: n })}
                      >
                        {n}
                      </button>
                    ))}
                  </div>
                </div>
                <div className="cc-row-between">
                  <span className="cc-field-label">{t("Большой перерыв")}</span>
                  <div className="cc-pill-row">
                    {[15, 20, 25, 30].map((m) => (
                      <button
                        key={m}
                        type="button"
                        className={`cc-pill-btn ${settings.pomodoro.longBreakMinutes === m ? "is-accent" : ""}`}
                        onClick={() => void patchPomodoro({ longBreakMinutes: m })}
                      >
                        {t(`${m} мин`, `${m} min`)}
                      </button>
                    ))}
                  </div>
                </div>
              </div>
            </section>

            <section className="cc-card">
              <h2 className="cc-card-title">{t("Звуки переходов")}</h2>
              <div className="cc-grid-2">
                <div className="cc-field-group">
                  <span className="cc-field-label">{t("Начало работы")}</span>
                  <select
                    className="cc-select"
                    value={settings.pomodoro.workSound}
                    onChange={(e) => {
                      const c = e.target.value as CardChime;
                      playChime(c, 0.4);
                      void patchPomodoro({ workSound: c });
                    }}
                  >
                    {CHIME_OPTIONS.map((c) => (
                      <option key={c.id} value={c.id}>
                        {t(c.title)}
                      </option>
                    ))}
                  </select>
                </div>
                <div className="cc-field-group">
                  <span className="cc-field-label">{t("Перерыв")}</span>
                  <select
                    className="cc-select"
                    value={settings.pomodoro.breakSound}
                    onChange={(e) => {
                      const c = e.target.value as CardChime;
                      playChime(c, 0.4);
                      void patchPomodoro({ breakSound: c });
                    }}
                  >
                    {CHIME_OPTIONS.map((c) => (
                      <option key={c.id} value={c.id}>
                        {t(c.title)}
                      </option>
                    ))}
                  </select>
                </div>
              </div>
            </section>
          </div>
        )}

        {tab === "aibrain" && <AIBrainTab />}

        {tab === "petlink" && (
          <PetLinkSettingsTab
            settings={settings}
            petSnap={petSnap}
            petStatusColor={petStatusColor}
            petStatusLabel={petStatusLabel}
            otherPeers={otherPeers}
            serverDraft={serverDraft}
            setServerDraft={setServerDraft}
            patchSettings={patchSettings}
            bridge={bridgeRef.current}
          />
        )}
      </main>

      {studioOpen && (
        <PetStudioModal
          initialPet={studioInitialPet}
          existingIds={customPetIds}
          onSave={(spec) => {
            saveCustomPet(spec, true);
            setStudioOpen(false);
          }}
          onClose={() => setStudioOpen(false)}
        />
      )}

      {diagOpen && (() => {
        const diagText = [
          `Dots Companion v${updater.currentVersion}`,
          `Platform: ${navigator.userAgent}`,
          `Runtime dir: ${runtimeDir || "(default)"}`,
          `Autostart: ${autostartOn ? "enabled" : "disabled"}`,
          `Hotkeys: ${settings.hotKeysEnabled ? "enabled" : "disabled"}`,
          `Skin: ${settings.skin} | Eyes: ${settings.eyeColor} | Size: ${settings.size}pt`,
          `Custom pet: ${activeCustomId || "none"} (saved: ${customPetIds.size})`,
          `Dots / MCP: ${settings.dotsEnabled ? `on (${settings.chatOpenMode})` : "off"}`,
          `PetLink: ${settings.petLinkEnabled ? `${petSnap.status} (${petSnap.peers.length} peers)` : "disabled"}`,
          `Voice TTS: ${settings.voiceEnabled ? settings.voiceProvider : "off"}`,
          `Pomodoro: ${pomodoroSnap ? `${pomodoroSnap.phase} (${pomodoroSnap.currentPeriod}/${pomodoroSnap.totalPeriods})` : "idle"}`,
        ].join("\n");
        return (
          <div
            className="cps-modal-backdrop"
            role="dialog"
            aria-modal="true"
            aria-label={t("Диагностика", "Diagnostics")}
            onClick={(e) => {
              if (e.target === e.currentTarget) setDiagOpen(false);
            }}
          >
            <div className="cps-modal cps-modal--compact">
              <div className="cps-modal-head">
                <div className="cps-modal-title-wrap">
                  <h2 className="cps-modal-title">{t("Диагностика", "Diagnostics")}</h2>
                  <p className="cps-modal-sub">{t("Состояние приложения и окружения Windows", "Windows app & runtime state")}</p>
                </div>
                <button type="button" className="cc-pill-btn" onClick={() => setDiagOpen(false)}>
                  {t("Закрыть", "Close")}
                </button>
              </div>
              <pre className="cc-diag-pre">{diagText}</pre>
              <div className="cps-modal-foot">
                <span className="cc-muted" style={{ fontSize: 11.5 }}>
                  {diagCopied ? t("Отчёт скопирован!", "Report copied!") : ""}
                </span>
                <div className="cps-modal-foot-right">
                  <button
                    type="button"
                    className="cc-pill-btn is-accent"
                    onClick={() => void navigator.clipboard?.writeText(diagText).then(() => setDiagCopied(true))}
                  >
                    {t("Скопировать", "Copy")}
                  </button>
                </div>
              </div>
            </div>
          </div>
        );
      })()}
    </div>
  );
};
