import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  Bot3DCanvas,
  ConfettiOverlay,
  PetHeartsOverlay,
  Signature2DOverlay,
} from "./Bot3DCanvas";
import { NotificationCard, type ActiveCard } from "./NotificationCard";
import { PomodoroHUD, QuickTimerHUD, QuickTimerInputBubble } from "./TimerHUDs";
import {
  ORIGINAL_MOTIONS,
  SIGNATURE_MOTIONS,
  getOriginalDuration,
  getSignatureDuration,
  sampleOriginalMotion,
  sampleSignatureMotion,
} from "../lib/animations";
import { playChime, voiceTTS } from "../lib/audio";
import { PetGestureDetector } from "../lib/petDetector";
import { PetLinkHost } from "../lib/petLink";
import {
  beginDrag,
  drainPendingCommands,
  endDrag,
  getBootstrap,
  listenAction,
  listenCursor,
  listenInboxCommands,
  listenMascotPos,
  listenSettingsUpdated,
  markSeenIds,
  openChat,
  openControlCenter,
  openPetChat,
  recordCardHistory,
  revealResultFile,
  setHitRects,
  setInputFocusable,
  setMascotVisible,
  showContextMenu,
  syncRuntimeStatus,
  updateSettings,
  writeDisplayedReceipt,
} from "../lib/tauri";
import { formatClock } from "../lib/timers";
import type {
  AppSettings,
  Bot3DPose,
  BotEyeColor,
  CardStyle,
  Command,
  Effect,
  HitRect,
  MascotLocalPos,
  PomodoroPhase,
  SignatureMotion,
} from "../types/companion";

const WIN_W = 380;
const WIN_H = 620;

const DEFAULT_SETTINGS: AppSettings = {
  companionName: "Dots",
  skin: "obsidian",
  eyeColor: "ice",
  size: 96,
  visible: true,
  chime: "tink",
  hotKeysEnabled: true,
  gazeTracking: true,
  gazeEverywhere: false,
  nightVisorEnabled: true,
  batteryReactions: true,
  dndUntil: 0,
  quietCalls: true,
  dotsEnabled: true,
  chatOpenMode: "browser",
  chatAppPath: "",
  chatUrl: "https://chatgpt.com/",
  petLinkEnabled: false,
  petLinkServerUrl: "ws://127.0.0.1:8787/ws",
  petLinkRoomCode: "",
  petLinkE2ee: true,
  voiceEnabled: true,
  autoSpeakCards: false,
  voiceProvider: "local",
  voiceName: "",
  voiceModel: "gpt-4o-mini-tts",
  apiKeyOpenAI: "",
  apiKeyGemini: "",
  mascotX: null,
  mascotY: null,
  pomodoro: {
    workMinutes: 25,
    breakMinutes: 5,
    longBreakMinutes: 15,
    periods: 4,
    showTimer: true,
    workSound: "tink",
    breakSound: "glass",
  },
  cardHistory: [],
  seenCommandIds: [],
};

interface ActiveOriginalClip {
  kind: Effect;
  startMs: number;
  durationMs: number;
}

interface ActiveSignatureClip {
  motion: SignatureMotion;
  startMs: number;
  durationMs: number;
}

interface QuickTimerState {
  active: boolean;
  finished: boolean;
  paused: boolean;
  remainingSeconds: number;
  totalSeconds: number;
  label: string | null;
}

interface PomodoroState {
  phase: PomodoroPhase;
  paused: boolean;
  remainingSeconds: number;
  currentPeriod: number;
  phaseAlertActive: boolean;
}

function isNightHour(d = new Date()): boolean {
  const h = d.getHours();
  return h >= 23 || h < 7;
}

function isDndActive(settings: AppSettings, nowSec = Date.now() / 1000): boolean {
  return settings.dndUntil < 0 || settings.dndUntil > nowSec;
}

export const OverlayApp: React.FC = () => {
  const [settings, setSettings] = useState<AppSettings>(DEFAULT_SETTINGS);
  const settingsRef = useRef<AppSettings>(DEFAULT_SETTINGS);
  settingsRef.current = settings;

  const [mascotPos, setMascotPos] = useState<MascotLocalPos>({ x: WIN_W / 2, y: WIN_H / 2 });
  const mascotPosRef = useRef(mascotPos);
  mascotPosRef.current = mascotPos;

  const [activeCard, setActiveCard] = useState<ActiveCard | null>(null);
  const [qtInputOpen, setQtInputOpen] = useState(false);
  const [qt, setQt] = useState<QuickTimerState>({
    active: false,
    finished: false,
    paused: false,
    remainingSeconds: 0,
    totalSeconds: 1,
    label: null,
  });
  const qtRef = useRef(qt);
  qtRef.current = qt;

  const [pomodoro, setPomodoro] = useState<PomodoroState>({
    phase: "idle",
    paused: false,
    remainingSeconds: 0,
    currentPeriod: 0,
    phaseAlertActive: false,
  });
  const pomodoroRef = useRef(pomodoro);
  pomodoroRef.current = pomodoro;

  const [isWorking, setIsWorking] = useState(false);
  const [workingStatus, setWorkingStatus] = useState<string | null>(null);
  const isWorkingRef = useRef(false);
  isWorkingRef.current = isWorking;

  const [burst, setBurst] = useState(false);
  const [petHearts, setPetHearts] = useState(false);
  const [hoveringFace, setHoveringFace] = useState(false);
  const [dragging, setDragging] = useState(false);
  const [landingBounce, setLandingBounce] = useState(false);
  const [dragTilt, setDragTilt] = useState(0);
  const [lowBattery, setLowBattery] = useState(false);
  const [nightVisor, setNightVisor] = useState(false);
  const [timerAlertLabel, setTimerAlertLabel] = useState<string | null>(null);
  const [activeSigMotion, setActiveSigMotion] = useState<SignatureMotion | null>(null);
  const [speakingText, setSpeakingText] = useState<string | null>(null);

  const originalClipRef = useRef<ActiveOriginalClip | null>(null);
  const signatureClipRef = useRef<ActiveSignatureClip | null>(null);
  const gazeTargetRef = useRef({ x: 0, y: 0 });
  const gazeCurrentRef = useRef({ x: 0, y: 0 });
  const blinkRef = useRef(false);
  const lastClickReactionRef = useRef<Effect | null>(null);
  const petDetectorRef = useRef(new PetGestureDetector());
  const dragMotionRef = useRef<{ lastX: number; lastT: number; tilt: number }>({
    lastX: WIN_W / 2,
    lastT: performance.now(),
    tilt: 0,
  });
  const dragDistanceRef = useRef(0);
  const dragStartPosRef = useRef<{ x: number; y: number } | null>(null);
  const clickTimerRef = useRef<number | null>(null);
  const cardTimerRef = useRef<number | null>(null);
  const alertTimerRef = useRef<number | null>(null);
  const qtFinishDismissRef = useRef<number | null>(null);
  const pomAlertTimerRef = useRef<number | null>(null);
  const workingTimeoutRef = useRef<number | null>(null);
  const dragTiltDecayRef = useRef<number | null>(null);

  const faceRef = useRef<HTMLDivElement | null>(null);
  const cardRef = useRef<HTMLDivElement | null>(null);
  const qtInputRef = useRef<HTMLDivElement | null>(null);
  const qtHudRef = useRef<HTMLDivElement | null>(null);
  const pomHudRef = useRef<HTMLDivElement | null>(null);

  const poseRef = useRef<Bot3DPose>({
    mood: { type: "neutral", blink: 0, lookX: 0, lookY: 0, sly: 0.35 },
    skin: "obsidian",
    eyeColor: "ice",
    prop: { type: "none" },
    visorLabel: null,
    ringAlert: false,
    yaw: 0,
    pitch: 0,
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

  // Subscribe to TTS updates
  useEffect(() => {
    return voiceTTS.subscribe({
      onChange: (activeText) => setSpeakingText(activeText),
    });
  }, []);

  // Night visor & battery checks
  useEffect(() => {
    const syncNight = () => {
      setNightVisor(settingsRef.current.nightVisorEnabled && isNightHour());
    };
    syncNight();
    const id = window.setInterval(syncNight, 30000);

    let batteryCleanup: (() => void) | undefined;
    const nav = navigator as Navigator & {
      getBattery?: () => Promise<{
        charging: boolean;
        level: number;
        addEventListener: (ev: string, fn: () => void) => void;
        removeEventListener: (ev: string, fn: () => void) => void;
      }>;
    };
    if (typeof nav.getBattery === "function") {
      nav
        .getBattery()
        .then((bat) => {
          const check = () => {
            setLowBattery(
              settingsRef.current.batteryReactions && !bat.charging && bat.level <= 0.15
            );
          };
          check();
          bat.addEventListener("chargingchange", check);
          bat.addEventListener("levelchange", check);
          batteryCleanup = () => {
            bat.removeEventListener("chargingchange", check);
            bat.removeEventListener("levelchange", check);
          };
        })
        .catch(() => {});
    }

    return () => {
      window.clearInterval(id);
      batteryCleanup?.();
    };
  }, [settings.nightVisorEnabled, settings.batteryReactions]);

  // Helper: alerts & motions
  const triggerTimerAlert = useCallback((label: string, durationSec = 8.0) => {
    if (alertTimerRef.current) window.clearTimeout(alertTimerRef.current);
    setTimerAlertLabel(label);
    alertTimerRef.current = window.setTimeout(() => {
      setTimerAlertLabel(null);
      alertTimerRef.current = null;
    }, durationSec * 1000);
  }, []);

  const clearTimerAlert = useCallback(() => {
    if (alertTimerRef.current) {
      window.clearTimeout(alertTimerRef.current);
      alertTimerRef.current = null;
    }
    setTimerAlertLabel(null);
  }, []);

  const playOriginal = useCallback((kind: Effect): boolean => {
    if (!ORIGINAL_MOTIONS.has(kind)) return false;
    const durationMs = getOriginalDuration(kind) * 1000;
    originalClipRef.current = { kind, startMs: performance.now(), durationMs };
    return true;
  }, []);

  const playSignature = useCallback((motion: SignatureMotion) => {
    originalClipRef.current = null;
    const durationMs = getSignatureDuration(motion) * 1000;
    signatureClipRef.current = { motion, startMs: performance.now(), durationMs };
    setActiveSigMotion(motion);
  }, []);

  const showCard = useCallback(
    (params: {
      id: string;
      text: string;
      style: CardStyle;
      filename: string | null;
      speakOverride?: boolean | null;
      recordHistory?: boolean;
      senderName?: string | null;
      fromPeer?: boolean;
    }) => {
      if (cardTimerRef.current) {
        window.clearTimeout(cardTimerRef.current);
        cardTimerRef.current = null;
      }
      const cfg = settingsRef.current;
      const isResult = params.style === "result";
      const lifetimeMs = isResult ? null : params.fromPeer ? 10000 : 8000;
      const postedAtMs = Date.now();
      setActiveCard({
        id: params.id,
        text: params.text,
        style: params.style,
        filename: params.filename,
        postedAtMs,
        lifetimeMs,
        speakOverride: params.speakOverride,
        senderName: params.senderName ?? null,
        fromPeer: Boolean(params.fromPeer),
      });

      if (params.recordHistory !== false) {
        void recordCardHistory({
          id: params.id,
          text: params.text,
          style: params.style,
          filename: params.filename,
          at: postedAtMs / 1000,
        });
      }

      if (!isDndActive(cfg)) {
        playChime(cfg.chime, 0.42);
        if (params.speakOverride === true) {
          void voiceTTS.speak(params.text, cfg, { automatic: true, requireAutoSpeak: false });
        } else if (params.speakOverride !== false) {
          void voiceTTS.speak(params.text, cfg, { automatic: true, requireAutoSpeak: true });
        }
      }

      if (lifetimeMs !== null) {
        cardTimerRef.current = window.setTimeout(() => {
          setActiveCard((prev) => (prev?.id === params.id ? null : prev));
          cardTimerRef.current = null;
        }, lifetimeMs);
      }
    },
    []
  );

  // Quick Timer actions
  const startQuickTimer = useCallback((seconds: number, label: string | null) => {
    const clamped = Math.max(5, Math.min(86400, seconds));
    if (qtFinishDismissRef.current) {
      window.clearTimeout(qtFinishDismissRef.current);
      qtFinishDismissRef.current = null;
    }
    setQt({
      active: true,
      finished: false,
      paused: false,
      remainingSeconds: clamped,
      totalSeconds: clamped,
      label,
    });
  }, []);

  const stopQuickTimer = useCallback(() => {
    if (qtFinishDismissRef.current) {
      window.clearTimeout(qtFinishDismissRef.current);
      qtFinishDismissRef.current = null;
    }
    setQt({
      active: false,
      finished: false,
      paused: false,
      remainingSeconds: 0,
      totalSeconds: 1,
      label: null,
    });
    clearTimerAlert();
  }, [clearTimerAlert]);

  const toggleQuickTimerPause = useCallback(() => {
    setQt((prev) => (prev.active ? { ...prev, paused: !prev.paused } : prev));
  }, []);

  // Quick Timer tick
  useEffect(() => {
    if (!qt.active || qt.paused) return;
    const id = window.setInterval(() => {
      setQt((prev) => {
        if (!prev.active || prev.paused) return prev;
        if (prev.remainingSeconds > 1) {
          return { ...prev, remainingSeconds: prev.remainingSeconds - 1 };
        }
        const finishedLabel = prev.label;
        window.setTimeout(() => {
          const cfg = settingsRef.current;
          if (!cfg.visible) void setMascotVisible(true);
          if (!isDndActive(cfg)) playChime(cfg.chime, 0.5);
          triggerTimerAlert("TIME!", 10.0);
          setBurst(true);
          window.setTimeout(() => setBurst(false), 1750);
          void playOriginal("hop");
          const msg =
            finishedLabel && finishedLabel.trim()
              ? `Время вышло: ${finishedLabel.trim()}`
              : "Быстрый таймер завершён!";
          showCard({
            id: crypto.randomUUID(),
            text: msg,
            style: "important",
            filename: null,
          });
          if (qtFinishDismissRef.current) window.clearTimeout(qtFinishDismissRef.current);
          qtFinishDismissRef.current = window.setTimeout(() => {
            stopQuickTimer();
          }, 60000);
        }, 0);
        return {
          ...prev,
          active: false,
          finished: true,
          paused: false,
          remainingSeconds: 0,
        };
      });
    }, 1000);
    return () => window.clearInterval(id);
  }, [qt.active, qt.paused, playOriginal, showCard, stopQuickTimer, triggerTimerAlert]);

  // Pomodoro actions
  const triggerPomodoroPhaseEffects = useCallback(
    (entered: PomodoroPhase, completedPeriod: number, cfg: AppSettings) => {
      if (entered === "idle") return;
      if (!cfg.visible) void setMascotVisible(true);
      const quiet = isDndActive(cfg);
      if (pomAlertTimerRef.current) window.clearTimeout(pomAlertTimerRef.current);
      setPomodoro((p) => ({ ...p, phaseAlertActive: true }));
      pomAlertTimerRef.current = window.setTimeout(() => {
        setPomodoro((p) => ({ ...p, phaseAlertActive: false }));
        pomAlertTimerRef.current = null;
      }, (entered === "long_break" ? 10 : 8) * 1000);

      if (entered === "work") {
        if (!quiet) playChime(cfg.pomodoro.workSound, 0.45);
        triggerTimerAlert("WORK", 8.0);
        void playOriginal("hop");
        showCard({
          id: crypto.randomUUID(),
          text: `Перерыв окончен — период ${Math.min(cfg.pomodoro.periods, completedPeriod + 1)}/${cfg.pomodoro.periods}, поехали!`,
          style: "important",
          filename: null,
        });
      } else if (entered === "break") {
        if (!quiet) playChime(cfg.pomodoro.breakSound, 0.45);
        triggerTimerAlert("BREAK", 8.0);
        setBurst(true);
        window.setTimeout(() => setBurst(false), 1750);
        void playOriginal("hop");
        showCard({
          id: crypto.randomUUID(),
          text: `Период ${completedPeriod}/${cfg.pomodoro.periods} готов! Перерыв ${cfg.pomodoro.breakMinutes} мин.`,
          style: "praise",
          filename: null,
        });
      } else if (entered === "long_break") {
        if (!quiet) playChime(cfg.pomodoro.breakSound, 0.5);
        triggerTimerAlert("BREAK", 10.0);
        playSignature("coffee");
        showCard({
          id: crypto.randomUUID(),
          text: `Все ${cfg.pomodoro.periods} периода сделаны! Большой перерыв ${cfg.pomodoro.longBreakMinutes} мин.`,
          style: "praise",
          filename: null,
        });
      }
    },
    [playOriginal, playSignature, showCard, triggerTimerAlert]
  );

  const startPomodoro = useCallback((cfg = settingsRef.current) => {
    if (pomAlertTimerRef.current) window.clearTimeout(pomAlertTimerRef.current);
    setPomodoro({
      phase: "work",
      paused: false,
      remainingSeconds: Math.max(1, cfg.pomodoro.workMinutes * 60),
      currentPeriod: 1,
      phaseAlertActive: false,
    });
    if (!isDndActive(cfg)) playChime(cfg.pomodoro.workSound, 0.38);
  }, []);

  const stopPomodoro = useCallback(() => {
    if (pomAlertTimerRef.current) window.clearTimeout(pomAlertTimerRef.current);
    setPomodoro({
      phase: "idle",
      paused: false,
      remainingSeconds: 0,
      currentPeriod: 0,
      phaseAlertActive: false,
    });
    clearTimerAlert();
  }, [clearTimerAlert]);

  const advancePomodoroPhase = useCallback(() => {
    const cfg = settingsRef.current;
    setPomodoro((prev) => {
      if (prev.phase === "idle") return prev;
      const completedPeriod = prev.currentPeriod;
      let nextPhase: PomodoroPhase = "work";
      let nextPeriod = prev.currentPeriod;
      let nextSeconds = cfg.pomodoro.workMinutes * 60;

      if (prev.phase === "work") {
        if (prev.currentPeriod >= cfg.pomodoro.periods) {
          nextPhase = "long_break";
          nextSeconds = cfg.pomodoro.longBreakMinutes * 60;
        } else {
          nextPhase = "break";
          nextSeconds = cfg.pomodoro.breakMinutes * 60;
        }
      } else if (prev.phase === "break") {
        nextPhase = "work";
        nextPeriod = Math.min(cfg.pomodoro.periods, prev.currentPeriod + 1);
        nextSeconds = cfg.pomodoro.workMinutes * 60;
      } else {
        nextPhase = "work";
        nextPeriod = 1;
        nextSeconds = cfg.pomodoro.workMinutes * 60;
      }

      window.setTimeout(() => {
        triggerPomodoroPhaseEffects(nextPhase, completedPeriod, cfg);
      }, 0);

      return {
        phase: nextPhase,
        paused: false,
        remainingSeconds: Math.max(1, nextSeconds),
        currentPeriod: nextPeriod,
        phaseAlertActive: true,
      };
    });
  }, [triggerPomodoroPhaseEffects]);

  // Pomodoro tick
  useEffect(() => {
    if (pomodoro.phase === "idle" || pomodoro.paused) return;
    const id = window.setInterval(() => {
      const prev = pomodoroRef.current;
      if (prev.phase === "idle" || prev.paused) return;
      if (prev.remainingSeconds > 1) {
        setPomodoro((p) => ({ ...p, remainingSeconds: Math.max(0, p.remainingSeconds - 1) }));
      } else {
        advancePomodoroPhase();
      }
    }, 1000);
    return () => window.clearInterval(id);
  }, [pomodoro.phase, pomodoro.paused, advancePomodoroPhase]);

  // Sync runtime status to Rust (companion-pomodoro.json + tray label)
  useEffect(() => {
    const nowSec = Date.now() / 1000;
    const running = pomodoro.phase !== "idle" && !pomodoro.paused;
    const shortLabel =
      pomodoro.phase === "work"
        ? "Фокус"
        : pomodoro.phase === "break"
        ? "Перерыв"
        : pomodoro.phase === "long_break"
        ? "Отдых"
        : "Помодоро";
    void syncRuntimeStatus({
      pomodoroSnapshot: {
        phase: pomodoro.phase,
        running,
        paused: pomodoro.phase !== "idle" && pomodoro.paused,
        remainingSeconds: pomodoro.remainingSeconds,
        endsAt: running ? nowSec + pomodoro.remainingSeconds : null,
        currentPeriod: pomodoro.currentPeriod,
        totalPeriods: settings.pomodoro.periods,
        workMinutes: settings.pomodoro.workMinutes,
        breakMinutes: settings.pomodoro.breakMinutes,
        longBreakMinutes: settings.pomodoro.longBreakMinutes,
        showTimer: settings.pomodoro.showTimer,
        workSound: settings.pomodoro.workSound,
        breakSound: settings.pomodoro.breakSound,
        updatedAt: nowSec,
      },
      pomodoroShortLabel: shortLabel,
      pomodoroFormatted: formatClock(pomodoro.remainingSeconds),
      quickTimerActive: qt.active || qt.finished,
      quickTimerFormatted: formatClock(qt.remainingSeconds),
      isWorking,
      workingStatus,
    });
  }, [
    pomodoro.phase,
    pomodoro.paused,
    pomodoro.remainingSeconds,
    pomodoro.currentPeriod,
    settings.pomodoro,
    qt.active,
    qt.finished,
    qt.remainingSeconds,
    isWorking,
    workingStatus,
  ]);

  // Working status helpers
  const startWorking = useCallback(
    (status: string | null) => {
      const clean = status?.trim() ? status.trim() : null;
      setWorkingStatus(clean);
      setIsWorking(true);
      if (!originalClipRef.current && !signatureClipRef.current) {
        void playOriginal("typing");
      }
      if (workingTimeoutRef.current) window.clearTimeout(workingTimeoutRef.current);
      workingTimeoutRef.current = window.setTimeout(() => {
        setIsWorking(false);
        setWorkingStatus(null);
      }, 1800 * 1000);
    },
    [playOriginal]
  );

  const stopWorking = useCallback(() => {
    if (workingTimeoutRef.current) {
      window.clearTimeout(workingTimeoutRef.current);
      workingTimeoutRef.current = null;
    }
    setIsWorking(false);
    setWorkingStatus(null);
  }, []);

  // Periodic working micro-motions
  useEffect(() => {
    if (!isWorking) return;
    const id = window.setInterval(() => {
      if (
        settingsRef.current.visible &&
        !originalClipRef.current &&
        !signatureClipRef.current &&
        !activeCard &&
        !burst
      ) {
        const picks: Effect[] = ["typing", "thinking", "inspect"];
        void playOriginal(picks[Math.floor(Math.random() * picks.length)]);
      }
    }, 8500);
    return () => window.clearInterval(id);
  }, [isWorking, activeCard, burst, playOriginal]);

  // Execute incoming Command (from inbox or UI triggers)
  const executeCommand = useCallback(
    async (cmd: Command, sourceDir?: string) => {
      let cfg = settingsRef.current;
      let suppressed = false;

      if (cmd.kind === "magsafe") return;

      if (cmd.kind === "show" || cmd.kind === "hide") {
        const vis = cmd.kind === "show";
        if (!vis) {
          stopWorking();
          originalClipRef.current = null;
          signatureClipRef.current = null;
          setActiveSigMotion(null);
        }
        await setMascotVisible(vis);
      } else if (cmd.kind === "working") {
        if (!cfg.visible) await setMascotVisible(true);
        startWorking(cmd.text ?? null);
      } else if (cmd.kind === "idle") {
        stopWorking();
      } else if (cmd.kind === "speak") {
        if (cmd.text && !isDndActive(cfg)) {
          await voiceTTS.speak(cmd.text, cfg, {
            automatic: true,
            requireAutoSpeak: false,
            instructions: cmd.instructions ?? undefined,
          });
        }
      } else if (cmd.kind === "timer" && cmd.timer) {
        if (cmd.timer.action === "start" && cmd.timer.seconds) {
          startQuickTimer(cmd.timer.seconds, cmd.timer.label ?? null);
        } else if (cmd.timer.action === "stop") {
          stopQuickTimer();
        } else if (cmd.timer.action === "pause") {
          setQt((p) => (p.active && !p.paused ? { ...p, paused: true } : p));
        } else if (cmd.timer.action === "resume") {
          setQt((p) => (p.active && p.paused ? { ...p, paused: false } : p));
        }
      } else if (cmd.kind === "dnd" && cmd.dnd) {
        const until =
          cmd.dnd.action === "off"
            ? 0
            : cmd.dnd.minutes
            ? Date.now() / 1000 + cmd.dnd.minutes * 60
            : -1;
        const nextCfg = { ...cfg, dndUntil: until };
        setSettings(nextCfg);
        cfg = await updateSettings(nextCfg);
        if (isDndActive(cfg)) setActiveCard(null);
      } else if (cmd.kind === "pomodoro" && cmd.pomodoro) {
        const p = cmd.pomodoro;
        const nextPom = {
          ...cfg.pomodoro,
          ...(p.workMinutes !== undefined ? { workMinutes: p.workMinutes } : {}),
          ...(p.breakMinutes !== undefined ? { breakMinutes: p.breakMinutes } : {}),
          ...(p.longBreakMinutes !== undefined ? { longBreakMinutes: p.longBreakMinutes } : {}),
          ...(p.periods !== undefined ? { periods: p.periods } : {}),
          ...(p.showTimer !== undefined ? { showTimer: p.showTimer } : {}),
          ...(p.workSound !== undefined ? { workSound: p.workSound } : {}),
          ...(p.breakSound !== undefined ? { breakSound: p.breakSound } : {}),
        };
        const nextCfg = { ...cfg, pomodoro: nextPom };
        setSettings(nextCfg);
        cfg = await updateSettings(nextCfg);
        if (p.action === "start") startPomodoro(cfg);
        else if (p.action === "stop") stopPomodoro();
        else if (p.action === "pause") setPomodoro((s) => (s.phase !== "idle" ? { ...s, paused: true } : s));
        else if (p.action === "resume") setPomodoro((s) => (s.phase !== "idle" ? { ...s, paused: false } : s));
        else if (p.action === "skip") advancePomodoroPhase();
      } else if (cmd.kind === "card") {
        if (cmd.style === "result") stopWorking();
        if (isDndActive(cfg)) {
          suppressed = true;
          setActiveCard(null);
        } else {
          if (!cfg.visible) await setMascotVisible(true);
          showCard({
            id: cmd.id,
            text: cmd.text ?? "",
            style: cmd.style ?? "note",
            filename: cmd.filename ?? null,
            speakOverride: cmd.speak,
          });
        }
      } else if (cmd.kind === "confetti") {
        if (!cfg.visible) await setMascotVisible(true);
        setBurst(true);
        window.setTimeout(() => setBurst(false), 1750);
        if (!originalClipRef.current) playOriginal("hop");
      } else if (SIGNATURE_MOTIONS.has(cmd.kind as SignatureMotion)) {
        if (!cfg.visible) await setMascotVisible(true);
        playSignature(cmd.kind as SignatureMotion);
      } else if (ORIGINAL_MOTIONS.has(cmd.kind)) {
        if (!cfg.visible) await setMascotVisible(true);
        playOriginal(cmd.kind);
      }

      if (sourceDir !== undefined) {
        await writeDisplayedReceipt({
          id: cmd.id.toLowerCase(),
          kind: cmd.kind,
          original: originalClipRef.current !== null,
          working: isWorkingRef.current,
          cardSuppressed: cmd.kind === "card" && suppressed,
          resultAction:
            cmd.style === "result" && !suppressed
              ? cmd.filename
                ? "downloads"
                : "chat"
              : "none",
          signature: signatureClipRef.current?.motion ?? null,
          at: Date.now() / 1000,
          sourceDir,
        });
      }
    },
    [
      advancePomodoroPhase,
      playOriginal,
      playSignature,
      showCard,
      startPomodoro,
      startQuickTimer,
      startWorking,
      stopPomodoro,
      stopQuickTimer,
      stopWorking,
    ]
  );

  // Pet Link WebSocket Host
  const petLinkHostRef = useRef<PetLinkHost | null>(null);
  useEffect(() => {
    const host = new PetLinkHost({
      onReaction: (fromName, effect, caption) => {
        const cfg = settingsRef.current;
        if (!cfg.visible) void setMascotVisible(true);
        if (effect === "pet") {
          setPetHearts(true);
          window.setTimeout(() => setPetHearts(false), 1550);
          if (!playOriginal("eye_smile")) playOriginal("hop");
          if (!isDndActive(cfg)) playChime("purr", 0.38);
        } else if (effect === "confetti") {
          setBurst(true);
          window.setTimeout(() => setBurst(false), 1750);
          playOriginal("hop");
          if (!isDndActive(cfg)) playChime(cfg.chime !== "silent" ? cfg.chime : "hero", 0.42);
        } else if (SIGNATURE_MOTIONS.has(effect as SignatureMotion)) {
          playSignature(effect as SignatureMotion);
          if (!isDndActive(cfg)) playChime(cfg.chime !== "silent" ? cfg.chime : "tink", 0.36);
        } else if (ORIGINAL_MOTIONS.has(effect as Effect)) {
          playOriginal(effect as Effect);
          if (!isDndActive(cfg)) playChime(cfg.chime !== "silent" ? cfg.chime : "tink", 0.36);
        } else {
          playOriginal("hop");
          if (!isDndActive(cfg)) playChime("tink", 0.36);
        }
        if (!isDndActive(cfg)) {
          showCard({
            id: crypto.randomUUID(),
            text: caption || `Прислал реакцию: ${effect}`,
            style: "praise",
            filename: null,
            speakOverride: false,
            senderName: fromName,
            fromPeer: true,
          });
        }
      },
      onCard: (fromName, title, text, style, speak) => {
        const cfg = settingsRef.current;
        if (isDndActive(cfg)) return;
        if (!cfg.visible) void setMascotVisible(true);
        if (style === "important") {
          setBurst(true);
          window.setTimeout(() => setBurst(false), 1750);
        }
        playOriginal("hop");
        playChime(cfg.chime !== "silent" ? cfg.chime : style === "important" ? "hero" : "glass", 0.42);
        showCard({
          id: crypto.randomUUID(),
          text: title ? `${title}\n${text}` : text,
          style,
          filename: null,
          speakOverride: speak,
          senderName: fromName,
          fromPeer: true,
        });
      },
      onChat: (fromName, text) => {
        const cfg = settingsRef.current;
        if (isDndActive(cfg)) return;
        if (!cfg.visible) void setMascotVisible(true);
        playOriginal("hop");
        playChime(cfg.chime !== "silent" ? cfg.chime : "tink", 0.4);
        showCard({
          id: crypto.randomUUID(),
          text,
          style: "praise",
          filename: null,
          speakOverride: false,
          senderName: fromName,
          fromPeer: true,
        });
      },
      onPeerTyping: (_fromName, active) => {
        if (active && settingsRef.current.visible) {
          playOriginal("typing");
        }
      },
    });
    petLinkHostRef.current = host;
    return () => {
      host.destroy();
      petLinkHostRef.current = null;
    };
  }, [playOriginal, playSignature, showCard]);

  useEffect(() => {
    petLinkHostRef.current?.applyConfig({
      enabled: settings.petLinkEnabled,
      serverUrl: settings.petLinkServerUrl,
      roomCode: settings.petLinkRoomCode,
      e2ee: settings.petLinkE2ee,
      name: settings.companionName || "Dots",
      skin: settings.skin,
      eyeColor: settings.eyeColor,
    });
  }, [
    settings.petLinkEnabled,
    settings.petLinkServerUrl,
    settings.petLinkRoomCode,
    settings.petLinkE2ee,
    settings.companionName,
    settings.skin,
    settings.eyeColor,
  ]);

  // Bootstrap & Event Listeners
  useEffect(() => {
    let active = true;
    const unlisteners: Array<() => void> = [];

    const reloadSettings = async () => {
      try {
        const boot = await getBootstrap();
        if (!active) return;
        setSettings(boot.settings);
        setMascotPos(boot.mascotPos);
      } catch {
        // Standalone browser preview fallback
      }
    };

    getBootstrap()
      .then(async (boot) => {
        if (!active) return;
        setSettings(boot.settings);
        setMascotPos(boot.mascotPos);
        const pending = await drainPendingCommands();
        if (pending.length) {
          const ids: string[] = [];
          for (const item of pending) {
            ids.push(item.command.id);
            await executeCommand(item.command, item.sourceDir);
          }
          await markSeenIds(ids);
        }
      })
      .catch(() => {});

    Promise.all([
      listenInboxCommands(async (items) => {
        const ids: string[] = [];
        for (const item of items) {
          ids.push(item.command.id);
          await executeCommand(item.command, item.sourceDir);
        }
        await markSeenIds(ids);
      }),
      listenMascotPos((pos) => {
        setMascotPos(pos);
      }),
      listenSettingsUpdated(() => {
        void reloadSettings();
      }),
      listenCursor((c) => {
        setHoveringFace(c.insideFace);
        if (c.active) {
          const dx = c.localX - c.mascotX;
          const dy = c.localY - c.mascotY;
          if (c.everywhere || settingsRef.current.gazeEverywhere) {
            const scale = Math.max(140, settingsRef.current.size * 2.2);
            gazeTargetRef.current = {
              x: Math.tanh(dx / scale),
              y: Math.tanh(dy / scale),
            };
          } else {
            const norm = Math.max(48, settingsRef.current.size * 0.75);
            const radius = 170 + settingsRef.current.size * 2.5;
            const inner = radius * 0.5;
            const falloff =
              c.dist <= inner ? 1 : Math.max(0, 1 - (c.dist - inner) / (radius - inner));
            gazeTargetRef.current = {
              x: Math.max(-1, Math.min(1, dx / norm)) * falloff,
              y: Math.max(-1, Math.min(1, dy / norm)) * falloff,
            };
          }
        } else {
          gazeTargetRef.current = { x: 0, y: 0 };
        }

        const nearPet = c.dist <= Math.max(settingsRef.current.size * 0.9, 68);
        if (
          petDetectorRef.current.feed(
            nearPet ? { x: c.localX, y: c.localY } : null,
            nearPet ? { x: c.mascotX, y: c.mascotY } : null,
            performance.now() / 1000
          )
        ) {
          setPetHearts(true);
          window.setTimeout(() => setPetHearts(false), 1550);
          if (!originalClipRef.current && !signatureClipRef.current) {
            if (!playOriginal("eye_smile")) playOriginal("hop");
          }
          if (!isDndActive(settingsRef.current)) playChime("purr", 0.22);
        }
      }),
      listenAction((action) => {
        const type = action.type as string | undefined;
        if (type === "toggleQuickTimer") {
          setQtInputOpen((prev) => {
            const next = !prev;
            void setInputFocusable(next);
            return next;
          });
        } else if (type === "pomodoroToggle") {
          if (pomodoroRef.current.phase !== "idle") stopPomodoro();
          else startPomodoro();
        } else if (type === "pomodoroPause") {
          setPomodoro((p) => (p.phase !== "idle" ? { ...p, paused: !p.paused } : p));
        } else if (type === "pomodoroSkip") {
          advancePomodoroPhase();
        } else if (type === "stopWorking") {
          stopWorking();
        } else if (type === "reopenHistory") {
          const idx = Number(action.index ?? 0);
          const snap = settingsRef.current.cardHistory[idx];
          if (snap) {
            showCard({
              id: snap.id,
              text: snap.text,
              style: snap.style,
              filename: snap.filename ?? null,
              recordHistory: false,
            });
          }
        } else if (type === "animate" && typeof action.effect === "string") {
          const eff = action.effect as Effect;
          void executeCommand({
            id: crypto.randomUUID(),
            kind: eff,
            expiresAt: Date.now() / 1000 + 30,
          });
        }
      }),
    ])
      .then((fns) => {
        if (active) unlisteners.push(...fns);
        else fns.forEach((f) => f());
      })
      .catch(() => {});

    return () => {
      active = false;
      unlisteners.forEach((f) => f());
    };
  }, [
    advancePomodoroPhase,
    executeCommand,
    playOriginal,
    showCard,
    startPomodoro,
    stopPomodoro,
    stopWorking,
  ]);

  // Close QuickTimerInput when window loses focus
  useEffect(() => {
    if (!qtInputOpen) return;
    const onBlur = () => {
      setQtInputOpen(false);
      void setInputFocusable(false);
    };
    window.addEventListener("blur", onBlur);
    return () => window.removeEventListener("blur", onBlur);
  }, [qtInputOpen]);

  // Blinking & ambient idle micro-motions
  useEffect(() => {
    let blinkTimer = 0;
    let unblinkTimer = 0;
    const scheduleBlink = () => {
      const wait = 3400 + Math.random() * 3200;
      blinkTimer = window.setTimeout(() => {
        if (
          settingsRef.current.visible &&
          !originalClipRef.current &&
          !signatureClipRef.current
        ) {
          blinkRef.current = true;
          unblinkTimer = window.setTimeout(() => {
            blinkRef.current = false;
            scheduleBlink();
          }, 115);
        } else {
          scheduleBlink();
        }
      }, wait);
    };
    scheduleBlink();

    let idleTimer = 0;
    const scheduleIdle = () => {
      const wait = 20000 + Math.random() * 16000;
      idleTimer = window.setTimeout(() => {
        if (
          settingsRef.current.visible &&
          !isWorkingRef.current &&
          !originalClipRef.current &&
          !signatureClipRef.current
        ) {
          if (Math.random() < 0.1) {
            playSignature("doze");
          } else {
            const picks: Effect[] = ["double_blink", "tilt", "eye_smile", "nod"];
            playOriginal(picks[Math.floor(Math.random() * picks.length)]);
          }
        }
        scheduleIdle();
      }, wait);
    };
    scheduleIdle();

    return () => {
      window.clearTimeout(blinkTimer);
      window.clearTimeout(unblinkTimer);
      window.clearTimeout(idleTimer);
    };
  }, [playOriginal, playSignature]);

  // 60fps Pose Animator updating poseRef
  useEffect(() => {
    let raf = 0;
    const tick = (nowMs: number) => {
      const cfg = settingsRef.current;
      const effectiveEye: BotEyeColor = nightVisor ? "amber" : cfg.eyeColor;
      const visorLabel =
        timerAlertLabel ?? (lowBattery ? "LOW" : null);
      const ringAlert = Boolean(timerAlertLabel || lowBattery);

      // Smooth gaze interpolation
      gazeCurrentRef.current.x +=
        (gazeTargetRef.current.x - gazeCurrentRef.current.x) * 0.25;
      gazeCurrentRef.current.y +=
        (gazeTargetRef.current.y - gazeCurrentRef.current.y) * 0.25;

      // Ambient breath/float/sway
      const tSec = nowMs / 1000;
      const floatDy = Math.sin((tSec / 2.35) * Math.PI) * 0.014;
      const swayRoll = Math.sin((tSec / 3.15) * Math.PI) * 1.1;
      const breathScale = 1 + Math.sin((tSec / 1.8) * Math.PI) * 0.01;

      const sig = signatureClipRef.current;
      const orig = originalClipRef.current;

      if (sig) {
        const elapsed = (nowMs - sig.startMs) / 1000;
        const normT = Math.min(1, Math.max(0, elapsed / (sig.durationMs / 1000)));
        if (normT >= 1) {
          signatureClipRef.current = null;
          setActiveSigMotion(null);
        } else {
          const p = sampleSignatureMotion(sig.motion, normT);
          poseRef.current = {
            ...p,
            skin: cfg.skin,
            eyeColor: effectiveEye,
            visorLabel,
            ringAlert,
            scaleZ: (p.scaleX + p.scaleY) * 0.5,
            workingGlow: isWorkingRef.current ? 1 : 0,
            nightDim: nightVisor,
          };
          raf = requestAnimationFrame(tick);
          return;
        }
      }

      if (orig) {
        const elapsed = (nowMs - orig.startMs) / 1000;
        const normT = Math.min(1, Math.max(0, elapsed / (orig.durationMs / 1000)));
        if (normT >= 1) {
          originalClipRef.current = null;
        } else {
          const p = sampleOriginalMotion(orig.kind, normT);
          poseRef.current = {
            ...p,
            skin: cfg.skin,
            eyeColor: effectiveEye,
            visorLabel,
            ringAlert,
            scaleZ: (p.scaleX + p.scaleY) * 0.5,
            workingGlow: isWorkingRef.current ? 1 : 0,
            nightDim: nightVisor,
          };
          raf = requestAnimationFrame(tick);
          return;
        }
      }

      const lx = gazeCurrentRef.current.x;
      const ly = gazeCurrentRef.current.y;
      const hoverScale = !dragging && hoveringFace ? 1.02 : 1.0;
      const popScale = burst ? 1.03 : 1.0;
      const bounceX = landingBounce ? 1.06 : 1.0;
      const bounceY = landingBounce ? 0.93 : 1.0;

      poseRef.current = {
        mood: petHearts
          ? { type: "happy", amount: 1 }
          : lowBattery
          ? { type: "sleepy", amount: 0.72 }
          : {
              type: "neutral",
              blink: blinkRef.current ? 1 : 0,
              lookX: lx,
              lookY: ly,
              sly: hoveringFace ? 0.85 : 0.35,
            },
        skin: cfg.skin,
        eyeColor: effectiveEye,
        prop: { type: "none" },
        visorLabel,
        ringAlert,
        yaw: lx * 18,
        pitch: ly * 11 + (lowBattery ? 8 : 0),
        roll: swayRoll + dragTilt,
        scaleX: (1 / breathScale) * hoverScale * popScale * bounceX,
        scaleY: breathScale * hoverScale * popScale * bounceY,
        scaleZ: hoverScale * popScale,
        dx: 0,
        dy: floatDy + (!dragging && hoveringFace ? -0.02 : 0),
        workingGlow: isWorkingRef.current ? 1 : 0,
        nightDim: nightVisor,
        earL: 0,
        earR: 0,
        armL: 0,
        armR: 0,
      };
      raf = requestAnimationFrame(tick);
    };

    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [burst, dragTilt, dragging, hoveringFace, landingBounce, lowBattery, nightVisor, petHearts, timerAlertLabel]);

  // Drag tilt computation from mascotPos changes while dragging
  useEffect(() => {
    if (!dragging) return;
    const now = performance.now();
    const dt = Math.max(0.008, (now - dragMotionRef.current.lastT) / 1000);
    const vx = (mascotPos.x - dragMotionRef.current.lastX) / dt;
    dragMotionRef.current.lastX = mascotPos.x;
    dragMotionRef.current.lastT = now;
    const targetTilt = Math.max(-16, Math.min(16, vx * 0.022));
    setDragTilt((prev) => prev + (targetTilt - prev) * 0.4);
  }, [dragging, mascotPos.x]);

  // Click / Drag / ContextMenu on Mascot
  const handleFacePointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (e.button === 2) return;
    if (e.button !== 0) return;
    e.preventDefault();
    (e.currentTarget as HTMLDivElement).setPointerCapture(e.pointerId);
    setDragging(true);
    dragDistanceRef.current = 0;
    dragStartPosRef.current = { x: e.clientX, y: e.clientY };
    dragMotionRef.current = { lastX: mascotPos.x, lastT: performance.now(), tilt: 0 };
    void beginDrag();
  };

  const handleFacePointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!dragging || !dragStartPosRef.current) return;
    dragDistanceRef.current = Math.max(
      dragDistanceRef.current,
      Math.hypot(e.clientX - dragStartPosRef.current.x, e.clientY - dragStartPosRef.current.y)
    );
  };

  const finishFaceDrag = () => {
    if (!dragging) return;
    setDragging(false);
    void endDrag();
    if (dragTiltDecayRef.current) window.clearTimeout(dragTiltDecayRef.current);
    setDragTilt(0);
    if (dragDistanceRef.current > 4) {
      setLandingBounce(true);
      window.setTimeout(() => setLandingBounce(false), 160);
      return;
    }
    // Click vs Double-click
    if (clickTimerRef.current) {
      window.clearTimeout(clickTimerRef.current);
      clickTimerRef.current = null;
      if (settingsRef.current.dotsEnabled) {
        void openChat();
      } else if (settingsRef.current.petLinkEnabled) {
        void openPetChat();
      }
    } else {
      clickTimerRef.current = window.setTimeout(() => {
        clickTimerRef.current = null;
        if (originalClipRef.current || signatureClipRef.current || burst) return;
        const pool: Effect[] = [
          "wink",
          "wave",
          "hop",
          "bow",
          "eye_smile",
          "pirouette",
          "tilt",
          "nod",
          "skillet",
          "comet",
          "heart",
          "music",
          "coffee",
        ];
        const candidates = pool.filter((x) => x !== lastClickReactionRef.current);
        const chosen = candidates[Math.floor(Math.random() * candidates.length)] ?? "wink";
        lastClickReactionRef.current = chosen;
        if (SIGNATURE_MOTIONS.has(chosen as SignatureMotion)) {
          playSignature(chosen as SignatureMotion);
        } else {
          playOriginal(chosen);
        }
      }, 240);
    }
  };

  // Dynamic placement inside 380x620 window
  const size = settings.size;
  const cardWidth = Math.min(284, WIN_W - 18);
  const qtInputWidth = Math.min(264, WIN_W - 18);

  const faceTop = mascotPos.y - size * 0.5;
  const faceBottom = mascotPos.y + size * 0.5;
  const showCardAbove = faceTop >= 180 || faceTop >= WIN_H - faceBottom;
  const bubbleLeft = Math.min(Math.max(8, mascotPos.x - 38), WIN_W - cardWidth - 8);
  const bubbleTailX = Math.min(Math.max(24, mascotPos.x - bubbleLeft), cardWidth - 24);

  const qtInputLeft = Math.min(Math.max(8, mascotPos.x - 38), WIN_W - qtInputWidth - 8);
  const qtInputTailX = Math.min(Math.max(24, mascotPos.x - qtInputLeft), qtInputWidth - 24);

  const pomVisible = pomodoro.phase !== "idle" && settings.pomodoro.showTimer;
  const qtVisible = qt.active || qt.finished;
  const hudBelow = WIN_H - faceBottom >= 96;

  // Report hit rects to Rust for transparent click-through
  const syncHitRects = useCallback(() => {
    const rects: HitRect[] = [];
    const pushEl = (id: string, el: HTMLElement | null) => {
      if (!el) return;
      const r = el.getBoundingClientRect();
      if (r.width > 1 && r.height > 1) {
        rects.push({ id, x: r.left, y: r.top, width: r.width, height: r.height });
      }
    };
    pushEl("face", faceRef.current);
    if (activeCard) pushEl("card", cardRef.current);
    if (qtInputOpen) pushEl("qtInput", qtInputRef.current);
    if (pomVisible) pushEl("pomHud", pomHudRef.current);
    if (qtVisible) pushEl("qtHud", qtHudRef.current);
    void setHitRects(rects);
  }, [activeCard, pomVisible, qtInputOpen, qtVisible]);

  useEffect(() => {
    const raf = requestAnimationFrame(syncHitRects);
    const ro = new ResizeObserver(syncHitRects);
    [faceRef.current, cardRef.current, qtInputRef.current, pomHudRef.current, qtHudRef.current]
      .filter((n): n is HTMLDivElement => Boolean(n))
      .forEach((n) => ro.observe(n));
    return () => {
      cancelAnimationFrame(raf);
      ro.disconnect();
    };
  }, [syncHitRects, mascotPos, size, activeCard, qtInputOpen, pomVisible, qtVisible, isWorking]);

  const activeSpeechTarget = useMemo(() => {
    if (!activeCard) return false;
    return speakingText === activeCard.text.trim();
  }, [activeCard, speakingText]);

  if (!settings.visible) {
    return null;
  }

  return (
    <div className="overlay-root">
      {/* Mascot Hitbox + 3D Canvas */}
      <div
        ref={faceRef}
        className="mascot-anchor"
        style={{
          left: mascotPos.x - size / 2,
          top: mascotPos.y - size / 2,
          width: size,
          height: size,
          cursor: dragging ? "grabbing" : "grab",
        }}
        onPointerDown={handleFacePointerDown}
        onPointerMove={handleFacePointerMove}
        onPointerUp={finishFaceDrag}
        onPointerCancel={finishFaceDrag}
        onContextMenu={(e) => {
          e.preventDefault();
          void showContextMenu();
        }}
      >
        <div className="mascot-canvas-center">
          <Bot3DCanvas size={size} poseRef={poseRef} />
        </div>
        <ConfettiOverlay size={size} active={burst} />
        <PetHeartsOverlay size={size} active={petHearts} />
        <Signature2DOverlay motion={activeSigMotion} size={size} />

        {settings.dotsEnabled && isWorking && (
          <div className="working-badge">
            <span className="working-dot" />
            <span className="working-label">{workingStatus ?? "В работе"}</span>
          </div>
        )}
      </div>

      {/* Speech Bubble Card OR Quick Timer Input */}
      {qtInputOpen ? (
        <div
          className="floating-slot"
          style={{
            left: qtInputLeft,
            ...(showCardAbove
              ? { bottom: WIN_H - faceTop + 4 }
              : { top: faceBottom + 6 }),
          }}
        >
          <QuickTimerInputBubble
            boxRef={qtInputRef}
            eyeColor={nightVisor ? "amber" : settings.eyeColor}
            width={qtInputWidth}
            tailX={qtInputTailX}
            tailPointsDown={showCardAbove}
            onStart={(secs, lbl) => {
              setQtInputOpen(false);
              void setInputFocusable(false);
              startQuickTimer(secs, lbl);
            }}
            onClose={() => {
              setQtInputOpen(false);
              void setInputFocusable(false);
            }}
          />
        </div>
      ) : (
        activeCard && (
          <div
            className="floating-slot"
            style={{
              left: bubbleLeft,
              ...(showCardAbove
                ? { bottom: WIN_H - faceTop + 4 }
                : { top: faceBottom + 6 }),
            }}
          >
            <NotificationCard
              cardRef={cardRef}
              card={activeCard}
              companionName={settings.companionName || "Dots"}
              eyeColor={nightVisor ? "amber" : settings.eyeColor}
              width={cardWidth}
              tailX={bubbleTailX}
              tailPointsDown={showCardAbove}
              isSpeakingThis={activeSpeechTarget}
              canSpeak={settings.voiceEnabled}
              allowChatAction={settings.dotsEnabled}
              onSpeak={() => {
                void voiceTTS.speak(activeCard.text, settings, { automatic: false });
              }}
              onCopy={() => {
                void navigator.clipboard?.writeText(activeCard.text);
              }}
              onDismiss={() => setActiveCard(null)}
              onReplyPeer={() => {
                setActiveCard(null);
                void openPetChat();
              }}
              onQuickReplyPeer={(replyText) => {
                void petLinkHostRef.current?.sendChat(replyText);
                void setInputFocusable(false);
                setActiveCard(null);
              }}
              onQuickReplyFocus={(focused) => {
                void setInputFocusable(focused);
              }}
              onResultAction={() => {
                const fn = activeCard.filename;
                setActiveCard(null);
                if (fn) {
                  void revealResultFile(fn).then((found) => {
                    if (!found) {
                      showCard({
                        id: crypto.randomUUID(),
                        text: `Файл не найден в Загрузках: ${fn}`,
                        style: "reminder",
                        filename: null,
                        recordHistory: false,
                      });
                    }
                  });
                } else {
                  void openChat();
                }
              }}
            />
          </div>
        )
      )}

      {/* Pomodoro + QuickTimer HUD Capsules */}
      {(pomVisible || qtVisible) && (
        <div
          className="hud-stack"
          style={{
            left: Math.min(Math.max(8, mascotPos.x - 110), WIN_W - 220),
            ...(hudBelow
              ? { top: faceBottom + (isWorking ? 26 : 6) }
              : { bottom: WIN_H - faceTop + (activeCard || qtInputOpen ? 148 : 8) }),
          }}
        >
          {pomVisible && (
            <PomodoroHUD
              hudRef={pomHudRef}
              phase={pomodoro.phase}
              paused={pomodoro.paused}
              remainingSeconds={pomodoro.remainingSeconds}
              currentPeriod={pomodoro.currentPeriod}
              config={settings.pomodoro}
              phaseAlertActive={pomodoro.phaseAlertActive}
              eyeColor={nightVisor ? "amber" : settings.eyeColor}
              onTogglePause={() =>
                setPomodoro((p) => (p.phase !== "idle" ? { ...p, paused: !p.paused } : p))
              }
              onStop={stopPomodoro}
              onDismissAlert={() => {
                setPomodoro((p) => ({ ...p, phaseAlertActive: false }));
                clearTimerAlert();
              }}
            />
          )}
          {qtVisible && (
            <QuickTimerHUD
              hudRef={qtHudRef}
              active={qt.active}
              finished={qt.finished}
              paused={qt.paused}
              remainingSeconds={qt.remainingSeconds}
              totalSeconds={qt.totalSeconds}
              label={qt.label}
              eyeColor={nightVisor ? "amber" : settings.eyeColor}
              onTogglePause={toggleQuickTimerPause}
              onStop={stopQuickTimer}
            />
          )}
        </div>
      )}

      {/* Subtle quick-open helper button only in non-Tauri browser preview */}
      {!("__TAURI_INTERNALS__" in window) && (
        <button
          type="button"
          className="preview-cc-btn"
          onClick={() => void openControlCenter()}
        >
          Панель управления
        </button>
      )}
    </div>
  );
};
