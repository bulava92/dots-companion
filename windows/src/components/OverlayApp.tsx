import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  CLICK_REACTION_POOL,
  DEFAULT_SETTINGS,
  MascotAnchor,
  OverlayFloatingSlot,
  OverlayHudStack,
  PreviewControlCenterButton,
  WIN_H,
  WIN_W,
  computeOverlayLayout,
  isDndActive,
  isNightHour,
  type ActiveOriginalClip,
  type ActiveSignatureClip,
  type PomodoroState,
} from "./OverlayWidgets";
import {
  ORIGINAL_MOTIONS,
  SIGNATURE_MOTIONS,
  createOverlaySprings,
  getOriginalDuration,
  getSignatureDuration,
  sampleOriginalMotion,
  sampleSignatureMotion,
  stepOverlaySprings,
} from "../lib/animations";
import { playChime, voiceTTS } from "../lib/audio";
import { saveCustomPet, selectCustomPet, syncCustomPetsToTray, syncDiskPetsFromRuntimeDir } from "../lib/customPets";
import { generateRandomCustomPet } from "../lib/customPetRandomizer";
import { addShelfText, addShelfUrl } from "../lib/petShelf";
import { t } from "../lib/i18n";
import { useDictation } from "../lib/dictation";
import { useOverlayDropAndPaste, useOverlayPetLinkHost } from "./OverlayDropAndMute";
import { CleanModeHud } from "./CleanModeHud";
import { notifyBot3DPoseDirty } from "./Bot3DCanvas";
import { PetGestureDetector } from "../lib/petDetector";
import { useCardQueue } from "../lib/cardQueue";
import { handleNotificationCardClick, pickNextClickReaction, runPetGesture, usePetGestureTracker } from "../lib/gestures";
import { useSmartMonitors } from "../lib/smartMonitors";
import {
  beginDrag,
  drainPendingCommands,
  endDrag,
  getBootstrap,
  getSystemMicState,
  listenAction,
  listenCursor,
  listenInboxCommands,
  listenMascotPos,
  listenSettingsUpdated,
  markSeenIds,
  openChat,
  openControlCenter,
  openPetChat,
  openPetShelf,
  revealResultFile,
  setHitRects,
  setInputFocusable,
  setMascotVisible,
  showContextMenu,
  startCleanMode,
  syncRuntimeStatus,
  toggleSystemMicMute,
  updateSettings,
  writeDisplayedReceipt,
} from "../lib/tauri";
import {
  addQuickTimerItem,
  formatClock,
  loadPersistedQuickTimers,
  orderQuickTimers,
  setQuickTimersPaused,
  stopQuickTimerItem,
  stopQuickTimersMatching,
  tickQuickTimers,
  toggleQuickTimerItemPause,
  type QuickTimerItem,
} from "../lib/timers";
import {
  EYE_COLORS,
  type AppSettings,
  type Bot3DPose,
  type BotEyeColor,
  type Command,
  Effect,
  HitRect,
  MascotLocalPos,
  PomodoroPhase,
  SignatureMotion,
} from "../types/companion";

export const OverlayApp: React.FC = () => {
  const [settings, setSettings] = useState<AppSettings>(DEFAULT_SETTINGS);
  const settingsRef = useRef<AppSettings>(DEFAULT_SETTINGS);
  settingsRef.current = settings;

  const [mascotPos, setMascotPos] = useState<MascotLocalPos>({ x: WIN_W / 2, y: WIN_H / 2 });
  const mascotPosRef = useRef(mascotPos);
  mascotPosRef.current = mascotPos;

  const {
    activeCard,
    isCardPaused,
    showCard,
    dismissCard,
    clearAllCards,
    setCardHovered,
    setQuickReplyFocused,
  } = useCardQueue(settingsRef);
  const [qtInputOpen, setQtInputOpen] = useState(false);
  const [timers, setTimers] = useState<QuickTimerItem[]>(() => loadPersistedQuickTimers());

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
  const liveFlagsRef = useRef({ burst: false, hoveringFace: false, dragging: false, landingBounce: false });
  liveFlagsRef.current = { burst, hoveringFace, dragging, landingBounce };
  const springsRef = useRef(createOverlaySprings());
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
  const dragMotionRef = useRef<{ lastScreenX: number; lastT: number; tilt: number }>({
    lastScreenX: 0,
    lastT: performance.now(),
    tilt: 0,
  });
  const dragDistanceRef = useRef(0);
  const dragStartPosRef = useRef<{ x: number; y: number } | null>(null);
  const alertTimerRef = useRef<number | null>(null);
  const pomAlertTimerRef = useRef<number | null>(null);
  const workingTimeoutRef = useRef<number | null>(null);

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

  const wakePoseLoopRef = useRef<(() => void) | null>(null);

  const playOriginal = useCallback((kind: Effect, ifIdle = false): boolean => {
    if (!ORIGINAL_MOTIONS.has(kind)) return false;
    if (ifIdle && (originalClipRef.current || signatureClipRef.current)) return false;
    const durationMs = getOriginalDuration(kind) * 1000;
    originalClipRef.current = { kind, startMs: performance.now(), durationMs };
    wakePoseLoopRef.current?.();
    return true;
  }, []);

  const playSignature = useCallback((motion: SignatureMotion) => {
    originalClipRef.current = null;
    const durationMs = getSignatureDuration(motion) * 1000;
    signatureClipRef.current = { motion, startMs: performance.now(), durationMs };
    setActiveSigMotion(motion);
    wakePoseLoopRef.current?.();
  }, []);

  // Quick Timer actions (multi-timer)
  const startQuickTimer = useCallback((seconds: number, label: string | null) => {
    setTimers((prev) => addQuickTimerItem(prev, seconds, label));
  }, []);

  const stopQuickTimerById = useCallback((id: string) => {
    setTimers((prev) => {
      const next = stopQuickTimerItem(prev, id);
      if (!next.some((x) => x.finished)) clearTimerAlert();
      return next;
    });
  }, [clearTimerAlert]);

  const toggleQuickTimerPauseById = useCallback((id: string) => {
    setTimers((prev) => toggleQuickTimerItemPause(prev, id));
  }, []);

  const hasTickingTimer = timers.some((x) => (!x.finished && !x.paused) || x.finished);

  // Quick Timer tick
  useEffect(() => {
    if (!hasTickingTimer) return;
    const id = window.setInterval(() => {
      setTimers((prev) => {
        const { next, newlyFinishedLabels } = tickQuickTimers(prev);
        if (!next.some((x) => x.finished) && prev.some((x) => x.finished)) {
          clearTimerAlert();
        }
        if (newlyFinishedLabels.length > 0) {
          window.setTimeout(() => {
            const cfg = settingsRef.current;
            if (!cfg.visible) void setMascotVisible(true);
            if (!isDndActive(cfg)) playChime(cfg.chime, 0.5);
            triggerTimerAlert("TIME!", 10.0);
            setBurst(true);
            window.setTimeout(() => setBurst(false), 1750);
            void playOriginal("hop");
            for (const finishedLabel of newlyFinishedLabels) {
              const msg =
                finishedLabel && finishedLabel.trim()
                  ? t(`Время вышло: ${finishedLabel.trim()}`, `Time's up: ${finishedLabel.trim()}`)
                  : t("Быстрый таймер завершён!");
              showCard({ id: crypto.randomUUID(), text: msg, style: "important", filename: null });
            }
          }, 0);
        }
        return next;
      });
    }, 1000);
    return () => window.clearInterval(id);
  }, [hasTickingTimer, clearTimerAlert, playOriginal, showCard, triggerTimerAlert]);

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
          text: t(`Перерыв окончен — период ${Math.min(cfg.pomodoro.periods, completedPeriod + 1)}/${cfg.pomodoro.periods}, поехали!`, `Break's over — period ${Math.min(cfg.pomodoro.periods, completedPeriod + 1)}/${cfg.pomodoro.periods}, let's go!`),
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
          text: t(`Период ${completedPeriod}/${cfg.pomodoro.periods} готов! Перерыв ${cfg.pomodoro.breakMinutes} мин.`, `Period ${completedPeriod}/${cfg.pomodoro.periods} done! Take a ${cfg.pomodoro.breakMinutes} min break.`),
          style: "praise",
          filename: null,
        });
      } else if (entered === "long_break") {
        if (!quiet) playChime(cfg.pomodoro.breakSound, 0.5);
        triggerTimerAlert("BREAK", 10.0);
        playSignature("coffee");
        showCard({
          id: crypto.randomUUID(),
          text: t(`Все ${cfg.pomodoro.periods} периода сделаны! Большой перерыв ${cfg.pomodoro.longBreakMinutes} мин.`, `All ${cfg.pomodoro.periods} periods complete! Long break: ${cfg.pomodoro.longBreakMinutes} min.`),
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
        ? t("Фокус")
        : pomodoro.phase === "break"
        ? t("Перерыв")
        : pomodoro.phase === "long_break"
        ? t("Отдых")
        : t("Помодоро");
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
      quickTimerActive: timers.length > 0,
      quickTimerFormatted: (() => {
        const primary = orderQuickTimers(timers)[0];
        if (!primary) return "00:00";
        return timers.length > 1
          ? `${timers.length} · ${formatClock(primary.remainingSeconds)}`
          : formatClock(primary.remainingSeconds);
      })(),
      isWorking,
      workingStatus,
    });
  }, [
    pomodoro.phase,
    pomodoro.paused,
    pomodoro.remainingSeconds,
    pomodoro.currentPeriod,
    settings.pomodoro,
    timers,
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
        } else if (cmd.timer.action === "stop" || cmd.timer.action === "cancel") {
          setTimers((prev) => {
            const next = stopQuickTimersMatching(prev, cmd.timer?.label, Boolean(cmd.timer?.all));
            if (!next.some((x) => x.finished)) clearTimerAlert();
            return next;
          });
        } else if (cmd.timer.action === "pause") {
          setTimers((prev) => setQuickTimersPaused(prev, true, cmd.timer?.label, Boolean(cmd.timer?.all)));
        } else if (cmd.timer.action === "resume") {
          setTimers((prev) => setQuickTimersPaused(prev, false, cmd.timer?.label, Boolean(cmd.timer?.all)));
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
        if (isDndActive(cfg)) clearAllCards();
      } else if (cmd.kind === "pomodoro" && cmd.pomodoro) {
        const p = cmd.pomodoro;
        const nextPom = {
          ...cfg.pomodoro,
          ...(p.workMinutes != null ? { workMinutes: p.workMinutes } : {}),
          ...(p.breakMinutes != null ? { breakMinutes: p.breakMinutes } : {}),
          ...(p.longBreakMinutes != null ? { longBreakMinutes: p.longBreakMinutes } : {}),
          ...(p.periods != null ? { periods: p.periods } : {}),
          ...(p.showTimer != null ? { showTimer: p.showTimer } : {}),
          ...(p.workSound != null ? { workSound: p.workSound } : {}),
          ...(p.breakSound != null ? { breakSound: p.breakSound } : {}),
        };
        const nextCfg = { ...cfg, pomodoro: nextPom };
        setSettings(nextCfg);
        cfg = await updateSettings(nextCfg);
        if (p.action === "start") startPomodoro(cfg);
        else if (p.action === "stop") stopPomodoro();
        else if (p.action === "pause") setPomodoro((s) => (s.phase !== "idle" ? { ...s, paused: true } : s));
        else if (p.action === "resume") setPomodoro((s) => (s.phase !== "idle" ? { ...s, paused: false } : s));
        else if (p.action === "skip") advancePomodoroPhase();
      } else if (cmd.kind === "pet_select" && cmd.pet) {
        const p = cmd.pet;
        if (p.random) {
          saveCustomPet(generateRandomCustomPet(null), true);
        } else if (typeof p.id === "string") {
          await syncDiskPetsFromRuntimeDir();
          selectCustomPet(p.id.trim() || null);
        }
        const patch: Partial<AppSettings> = {};
        if (p.skin === "obsidian" || p.skin === "ceramic" || p.skin === "copper" || p.skin === "smoked") patch.skin = p.skin;
        if (p.eyeColor && EYE_COLORS.some((e) => e.id === p.eyeColor)) patch.eyeColor = p.eyeColor as BotEyeColor;
        if (Object.keys(patch).length > 0) {
          const nextCfg = { ...cfg, ...patch };
          setSettings(nextCfg);
          cfg = await updateSettings(nextCfg);
        }
      } else if (cmd.kind === "shelf_add" && cmd.shelf) {
        if (cmd.shelf.url) addShelfUrl(cmd.shelf.url);
        else if (cmd.shelf.text) addShelfText(cmd.shelf.text);
      } else if (cmd.kind === "petlink" && cmd.petlink) {
        const host = petLinkHostRef.current;
        const pl = cmd.petlink;
        if (host) {
          if (pl.action === "message" && pl.text) void host.sendChat(pl.text, pl.toPeerId ?? null);
          else if (pl.action === "reaction") void host.sendReaction(pl.effect || "heart", pl.text ?? null, pl.toPeerId ?? null);
          else if (pl.action === "card" && pl.text) void host.sendCard(pl.title ?? null, pl.text, (pl.style as "note" | "praise" | "reminder" | "important" | "result") || "note", false, pl.toPeerId ?? null);
        }
      } else if (cmd.kind === "clean_mode") {
        void startCleanMode(cmd.cleanMode?.seconds ?? 30);
      } else if (cmd.kind === "card") {
        if (cmd.style === "result") stopWorking();
        if (isDndActive(cfg)) {
          suppressed = true;
          clearAllCards();
        } else {
          if (!cfg.visible) await setMascotVisible(true);
          showCard({
            id: cmd.id,
            text: cmd.text ?? "",
            style: cmd.style ?? "note",
            filename: cmd.filename ?? null,
            speakOverride: cmd.speak,
            tapTarget: "dots",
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
      clearTimerAlert,
      stopWorking,
    ]
  );

  // Pet Link WebSocket + LAN P2P Host
  const petLinkHostRef = useOverlayPetLinkHost({
    settings,
    settingsRef,
    playOriginal,
    playSignature,
    showCard,
    setBurst,
    setPetHearts,
  });

  const [micMuted, setMicMuted] = useState(false);
  const micMutedRef = useRef(false);
  micMutedRef.current = micMuted;

  const onDictationError = useCallback(
    (text: string) => showCard({ id: crypto.randomUUID(), text, style: "important", filename: null }),
    [showCard]
  );
  const dictation = useDictation(onDictationError);
  const toggleDictationRef = useRef(dictation.toggle);
  toggleDictationRef.current = dictation.toggle;

  const drop = useOverlayDropAndPaste({
    petLinkHostRef,
    hoveringFace,
    onReactionHop: () => playOriginal("hop"),
    onChime: (s) => { if (!isDndActive(settingsRef.current)) playChime(s, 0.35); },
    onCard: (text, style, tapTarget) => showCard({ id: crypto.randomUUID(), text, style, filename: null, speakOverride: false, tapTarget }),
  });

  const edgeDock = useSmartMonitors({
    settings,
    settingsRef,
    pomodoroPhase: pomodoro.phase,
    onMusicPlay: playSignature,
    onAlertCard: (text, style) => showCard({ id: crypto.randomUUID(), text, style, filename: null, speakOverride: false }),
    onSettingsPatched: setSettings,
  });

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
        syncCustomPetsToTray();
      } catch {
        // Standalone browser preview fallback
      }
    };

    getBootstrap()
      .then(async (boot) => {
        if (!active) return;
        setSettings(boot.settings);
        setMascotPos(boot.mascotPos);
        syncCustomPetsToTray();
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
        const prevHover = liveFlagsRef.current.hoveringFace;
        const prevGaze = gazeTargetRef.current;
        setHoveringFace(c.insideFace);
        if (liveFlagsRef.current.dragging) {
          const now = performance.now();
          const dt = Math.max(0.008, (now - dragMotionRef.current.lastT) / 1000);
          const vx = (c.localX - dragMotionRef.current.lastScreenX) / dt;
          dragMotionRef.current.lastScreenX = c.localX;
          dragMotionRef.current.lastT = now;
          const targetTilt = Math.max(-18, Math.min(18, vx * 0.022));
          dragMotionRef.current.tilt += (targetTilt - dragMotionRef.current.tilt) * 0.45;
        }
        let nextGaze = { x: 0, y: 0 };
        if (c.active) {
          const dx = c.localX - c.mascotX;
          const dy = c.localY - c.mascotY;
          if (c.everywhere || settingsRef.current.gazeEverywhere) {
            const depth = Math.max(220, settingsRef.current.size * 2.6);
            const denom = Math.hypot(c.dist, depth);
            nextGaze = {
              x: dx / denom,
              y: dy / denom,
            };
          } else {
            const radius = 170 + settingsRef.current.size * 2.5;
            const inner = radius * 0.5;
            const u = Math.max(0, Math.min(1, (c.dist - inner) / (radius - inner)));
            const falloff = 1 - u * u * (3 - 2 * u);
            const depth = Math.max(65, settingsRef.current.size * 0.85);
            const denom = Math.hypot(c.dist, depth);
            nextGaze = {
              x: (dx / denom) * falloff,
              y: (dy / denom) * falloff,
            };
          }
        }
        gazeTargetRef.current = nextGaze;
        if (
          liveFlagsRef.current.dragging ||
          c.insideFace !== prevHover ||
          Math.abs(nextGaze.x - prevGaze.x) > 0.003 ||
          Math.abs(nextGaze.y - prevGaze.y) > 0.003
        ) {
          wakePoseLoopRef.current?.();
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
            const lower = (snap.text || "").trim().toLowerCase();
            const inferredPeer =
              snap.fromPeer ??
              Boolean(
                snap.senderName ||
                  snap.reactionEffect ||
                  lower.startsWith("прислал ") ||
                  lower.startsWith("sent a ") ||
                  lower.startsWith("sent an ") ||
                  lower.includes("сохранён в загрузки") ||
                  lower.includes("saved to downloads")
              );
            showCard({
              id: snap.id,
              text: snap.text,
              style: snap.style,
              filename: snap.filename ?? null,
              senderName: snap.senderName ?? null,
              reactionEffect: snap.reactionEffect ?? null,
              fromPeer: inferredPeer,
              tapTarget: inferredPeer ? "miniChat" : undefined,
              recordHistory: false,
            });
          }
        } else if (type === "toggleDictation") {
          void toggleDictationRef.current();
        } else if (type === "toggleMicMute") {
          const muted = typeof action.muted === "boolean" ? action.muted : !micMutedRef.current;
          setMicMuted(muted);
          playOriginal(muted ? "nod" : "hop");
          if (!isDndActive(settingsRef.current)) playChime(muted ? "pop" : "tink", 0.32);
        } else if (type === "selectCustomPet") {
          selectCustomPet(typeof action.id === "string" ? action.id : null);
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
          wakePoseLoopRef.current?.();
          unblinkTimer = window.setTimeout(() => {
            blinkRef.current = false;
            wakePoseLoopRef.current?.();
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
    let idleTimer = 0;
    let lastFrameMs = 0;
    let idleEye = { x: 0, y: 0 };
    let idleGlancing = false;
    let idleNextSec = 0;
    let eyeCur = { x: 0, y: 0 };
    let wasSlowTick = false;
    const scheduleNext = (slow: boolean) => {
      if (slow) {
        if (!idleTimer) {
          idleTimer = window.setTimeout(() => {
            idleTimer = 0;
            if (!raf) raf = requestAnimationFrame(tick);
          }, 350);
        }
      } else {
        if (idleTimer) {
          window.clearTimeout(idleTimer);
          idleTimer = 0;
        }
        if (!raf) {
          raf = requestAnimationFrame(tick);
        }
      }
    };
    const wake = () => {
      if (idleTimer) {
        window.clearTimeout(idleTimer);
        idleTimer = 0;
      }
      if (!raf) {
        raf = requestAnimationFrame(tick);
      }
      notifyBot3DPoseDirty();
    };
    wakePoseLoopRef.current = wake;
    const idleSpots = [
      { x: -0.62, y: 0.05 }, { x: 0.62, y: 0.05 },
      { x: -0.46, y: -0.40 }, { x: 0.46, y: -0.40 },
      { x: -0.42, y: 0.34 }, { x: 0.42, y: 0.34 },
      { x: 0.10, y: -0.46 },
    ];
    const tick = (nowMs: number) => {
      raf = 0;
      const dt = lastFrameMs > 0 ? Math.min(0.1, Math.max(0.002, (nowMs - lastFrameMs) / 1000)) : 1 / 60;
      lastFrameMs = nowMs;
      const tSec = nowMs / 1000;
      const cfg = settingsRef.current;
      const effectiveEye: BotEyeColor = nightVisor ? "amber" : cfg.eyeColor;
      const visorLabel =
        timerAlertLabel ?? (lowBattery ? "LOW" : null);
      const ringAlert = Boolean(timerAlertLabel || lowBattery || micMutedRef.current);

      const pointerDriving = Math.hypot(gazeTargetRef.current.x, gazeTargetRef.current.y) > 0.004;
      let headTx = gazeTargetRef.current.x;
      let headTy = gazeTargetRef.current.y;
      let eyeTx = Math.max(-1, Math.min(1, headTx * 1.12));
      let eyeTy = Math.max(-1, Math.min(1, headTy * 1.12));

      if (pointerDriving) {
        idleEye = { x: 0, y: 0 };
        idleGlancing = false;
        idleNextSec = tSec + 8.0 + Math.random() * 7.0;
      } else {
        const isAnim = Boolean(originalClipRef.current || signatureClipRef.current || petHearts || lowBattery);
        if (!isAnim) {
          if (idleNextSec === 0) {
            idleNextSec = tSec + 6.0 + Math.random() * 6.0;
          } else if (tSec >= idleNextSec) {
            if (idleGlancing && Math.random() < 0.78) {
              idleEye = { x: 0, y: 0 };
              idleGlancing = false;
              idleNextSec = tSec + 10.0 + Math.random() * 8.0;
            } else {
              idleEye = idleSpots[Math.floor(Math.random() * idleSpots.length)] ?? { x: 0, y: 0 };
              idleGlancing = true;
              idleNextSec = tSec + 2.2 + Math.random() * 1.8;
            }
          }
        } else {
          idleEye = { x: 0, y: 0 };
          idleGlancing = false;
        }
        eyeTx = idleEye.x;
        eyeTy = idleEye.y;
        headTx = eyeTx * 0.24;
        headTy = eyeTy * 0.24;
      }

      // Frame-rate independent smooth gaze interpolation (head 13, eyes 24) with clean snap
      const headAlpha = 1 - Math.exp(-dt * 13.0);
      const eyeAlpha = 1 - Math.exp(-dt * 24.0);
      const nextHX = gazeCurrentRef.current.x + (headTx - gazeCurrentRef.current.x) * headAlpha;
      const nextHY = gazeCurrentRef.current.y + (headTy - gazeCurrentRef.current.y) * headAlpha;
      gazeCurrentRef.current.x = Math.abs(headTx - nextHX) < 0.008 ? headTx : nextHX;
      gazeCurrentRef.current.y = Math.abs(headTy - nextHY) < 0.008 ? headTy : nextHY;
      const nextEX = eyeCur.x + (eyeTx - eyeCur.x) * eyeAlpha;
      const nextEY = eyeCur.y + (eyeTy - eyeCur.y) * eyeAlpha;
      eyeCur.x = Math.abs(eyeTx - nextEX) < 0.008 ? eyeTx : nextEX;
      eyeCur.y = Math.abs(eyeTy - nextEY) < 0.008 ? eyeTy : nextEY;

      // Ambient breathing/float/sway runs via CSS GPU compositor (.mascot-canvas-center) so idle stays 0 WebGL FPS.
      const floatDy = 0;
      const swayRoll = 0;
      const breathScale = 1;

      const gazeAngles = (gx: number, gy: number) => {
        const r = Math.min(1, Math.hypot(gx, gy));
        const boost = 1 + 0.45 * r * r;
        return {
          yaw: gx * 18.5 * boost,
          pitch: gy * 11.5 * boost,
          roll: -gx * 3.5 * r,
        };
      };

      const applyClipPose = (p: ReturnType<typeof sampleOriginalMotion>, normT: number) => {
        const rawFade = Math.min(1, normT * 6, (1 - normT) * 6);
        const fade = rawFade * rawFade * (3 - 2 * rawFade);
        const baseMix = 1 - fade;
        const gx = gazeCurrentRef.current.x;
        const gy = gazeCurrentRef.current.y;
        const ga = gazeAngles(gx, gy);
        const blendedMood =
          p.mood.type === "neutral"
            ? { ...p.mood, lookX: p.mood.lookX * fade + gx * baseMix, lookY: p.mood.lookY * fade + gy * baseMix }
            : p.mood;
        poseRef.current = {
          ...p,
          mood: blendedMood,
          yaw: p.yaw + ga.yaw * baseMix,
          pitch: p.pitch + ga.pitch * baseMix,
          roll: p.roll + ga.roll * baseMix,
          skin: cfg.skin,
          eyeColor: effectiveEye,
          visorLabel,
          ringAlert,
          scaleZ: (p.scaleX + p.scaleY) * 0.5,
          workingGlow: isWorkingRef.current ? 1 : 0,
          nightDim: nightVisor,
          hdrGlow: !!cfg.hdrGlow,
          hdrIntensity: cfg.hdrIntensity ?? 1.0,
        };
        wasSlowTick = false;
        notifyBot3DPoseDirty();
        scheduleNext(false);
      };

      const sig = signatureClipRef.current;
      const orig = originalClipRef.current;

      if (sig) {
        const normT = Math.min(1, Math.max(0, (nowMs - sig.startMs) / sig.durationMs));
        if (normT >= 1) {
          signatureClipRef.current = null;
          setActiveSigMotion(null);
        } else {
          applyClipPose(sampleSignatureMotion(sig.motion, normT), normT);
          return;
        }
      }

      if (orig) {
        const normT = Math.min(1, Math.max(0, (nowMs - orig.startMs) / orig.durationMs));
        if (normT >= 1) {
          originalClipRef.current = null;
        } else {
          applyClipPose(sampleOriginalMotion(orig.kind, normT), normT);
          return;
        }
      }

      const lx = gazeCurrentRef.current.x;
      const ly = gazeCurrentRef.current.y;
      const eyeLeadX = eyeCur.x;
      const eyeLeadY = eyeCur.y;
      const ga = gazeAngles(lx, ly);

      if (Math.abs(dragMotionRef.current.tilt) > 0.04) {
        dragMotionRef.current.tilt *= Math.exp(-dt * (liveFlagsRef.current.dragging ? 7.5 : 14.0));
      } else {
        dragMotionRef.current.tilt = 0;
      }

      const sp = stepOverlaySprings(springsRef.current, dt, {
        hovered: liveFlagsRef.current.hoveringFace,
        dropTargeted: drop.dropTargeted,
        dragging: liveFlagsRef.current.dragging,
        dragTiltTarget: dragMotionRef.current.tilt,
        landingBounce: liveFlagsRef.current.landingBounce,
        burst: liveFlagsRef.current.burst,
      });

      poseRef.current = {
        mood: petHearts
          ? { type: "happy", amount: 1 }
          : lowBattery
          ? { type: "sleepy", amount: 0.72 }
          : {
              type: "neutral",
              blink: blinkRef.current ? 1 : 0,
              lookX: eyeLeadX,
              lookY: eyeLeadY,
              sly: sp.sly,
            },
        skin: cfg.skin,
        eyeColor: effectiveEye,
        prop: { type: "none" },
        visorLabel,
        ringAlert,
        yaw: ga.yaw,
        pitch: ga.pitch + (lowBattery ? 8 : 0),
        roll: swayRoll + sp.dragTilt + ga.roll,
        scaleX: (1 / breathScale) * sp.hoverScale * sp.popScale * sp.bounceX,
        scaleY: breathScale * sp.hoverScale * sp.popScale * sp.bounceY,
        scaleZ: sp.hoverScale * sp.popScale,
        dx: 0,
        dy: floatDy + sp.hoverDy,
        workingGlow: isWorkingRef.current ? 1 : 0,
        nightDim: nightVisor, hdrGlow: !!cfg.hdrGlow, hdrIntensity: cfg.hdrIntensity ?? 1.0,
        earL: 0,
        earR: 0,
        armL: 0,
        armR: 0,
      };
      const gazeSettled =
        Math.abs(headTx - lx) < 0.01 &&
        Math.abs(headTy - ly) < 0.01 &&
        Math.abs(eyeTx - eyeLeadX) < 0.01 &&
        Math.abs(eyeTy - eyeLeadY) < 0.01;
      const springsSettled =
        Math.abs(sp.hoverScale - 1) < 0.002 &&
        Math.abs(sp.popScale - 1) < 0.002 &&
        Math.abs(sp.bounceX - 1) < 0.002 &&
        Math.abs(sp.bounceY - 1) < 0.002 &&
        Math.abs(sp.hoverDy) < 0.002 &&
        Math.abs(sp.dragTilt) < 0.05 &&
        !liveFlagsRef.current.hoveringFace &&
        !drop.dropTargeted &&
        !liveFlagsRef.current.dragging &&
        !liveFlagsRef.current.landingBounce &&
        !liveFlagsRef.current.burst;
      const canSlowTick = gazeSettled && springsSettled && !blinkRef.current && !petHearts;
      if (!canSlowTick || !wasSlowTick) {
        notifyBot3DPoseDirty();
      }
      wasSlowTick = canSlowTick;
      scheduleNext(canSlowTick);
    };

    raf = requestAnimationFrame(tick);
    return () => {
      wakePoseLoopRef.current = null;
      if (raf) cancelAnimationFrame(raf);
      if (idleTimer) window.clearTimeout(idleTimer);
    };
  }, [drop.dropTargeted, lowBattery, nightVisor, petHearts, timerAlertLabel]);

  // Click / Drag / ContextMenu on Mascot
  const gestureTracker = usePetGestureTracker((trigger, action) => {
    void runPetGesture(trigger, action, {
      onLongPressStart: () => { setDragging(false); void endDrag(); },
      tryMuteMic: async () => {
        if (!(settingsRef.current.clickToMuteMic ?? true)) return false;
        const st = await getSystemMicState();
        if (!st.inUse && !st.muted && !micMutedRef.current) return false;
        const nextMuted = await toggleSystemMicMute();
        setMicMuted(nextMuted);
        playOriginal(nextMuted ? "nod" : "hop");
        if (!isDndActive(settingsRef.current)) playChime(nextMuted ? "pop" : "tink", 0.32);
        return true;
      },
      handlers: {
        reaction: () => {
          if (originalClipRef.current || signatureClipRef.current || burst) return;
          const chosen = pickNextClickReaction(CLICK_REACTION_POOL, lastClickReactionRef.current, "wink");
          lastClickReactionRef.current = chosen;
          if (SIGNATURE_MOTIONS.has(chosen as SignatureMotion)) playSignature(chosen as SignatureMotion);
          else playOriginal(chosen);
        },
        dotsChat: () => void openChat(),
        miniChat: () => void openPetChat(),
        settings: () => void openControlCenter(),
        shelf: () => void openPetShelf(),
        quickTimer: () => setQtInputOpen((p) => { const n = !p; void setInputFocusable(n); return n; }),
        pomodoro: () => (pomodoroRef.current.phase !== "idle" ? setPomodoro((p) => ({ ...p, paused: !p.paused })) : startPomodoro()),
      },
    });
  });

  const handleFacePointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (e.button !== 0) return;
    e.preventDefault();
    (e.currentTarget as HTMLDivElement).setPointerCapture(e.pointerId);
    setDragging(true);
    dragDistanceRef.current = 0;
    dragStartPosRef.current = { x: e.screenX, y: e.screenY };
    dragMotionRef.current = { lastScreenX: e.screenX, lastT: performance.now(), tilt: 0 };
    gestureTracker.onPointerDown(e.screenX, e.screenY);
    void beginDrag();
  };

  const handleFacePointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    if (!dragging || !dragStartPosRef.current) return;
    gestureTracker.onPointerMove(e.screenX, e.screenY);
    dragDistanceRef.current = Math.max(dragDistanceRef.current, Math.hypot(e.screenX - dragStartPosRef.current.x, e.screenY - dragStartPosRef.current.y));
    const now = performance.now();
    const dt = Math.max(0.008, (now - dragMotionRef.current.lastT) / 1000);
    const vx = (e.screenX - dragMotionRef.current.lastScreenX) / dt;
    dragMotionRef.current.lastScreenX = e.screenX;
    dragMotionRef.current.lastT = now;
    dragMotionRef.current.tilt += (Math.max(-16, Math.min(16, vx * 0.018)) - dragMotionRef.current.tilt) * 0.35;
  };

  const finishFaceDrag = () => {
    const wasDragging = dragging;
    if (wasDragging) { setDragging(false); void endDrag(); }
    if (gestureTracker.onPointerUp(!wasDragging || dragDistanceRef.current > 4) || !wasDragging) return;
    if (dragDistanceRef.current > 4) {
      springsRef.current.bounceX.vel += 0.65;
      springsRef.current.bounceY.vel -= 0.75;
      setLandingBounce(true);
      window.setTimeout(() => setLandingBounce(false), 140);
    }
  };

  // Dynamic placement inside 380x620 window
  const size = settings.size;
  const layout = computeOverlayLayout(mascotPos, size);
  const pomVisible = pomodoro.phase !== "idle" && settings.pomodoro.showTimer;
  const qtVisible = timers.length > 0;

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
    const ro = new ResizeObserver(syncHitRects);
    [faceRef.current, cardRef.current, qtInputRef.current, pomHudRef.current, qtHudRef.current]
      .filter((n): n is HTMLDivElement => Boolean(n))
      .forEach((n) => ro.observe(n));
    return () => ro.disconnect();
  }, [syncHitRects, size, activeCard, qtInputOpen, pomVisible, qtVisible, isWorking]);

  useEffect(() => {
    const raf = requestAnimationFrame(syncHitRects);
    return () => cancelAnimationFrame(raf);
  }, [syncHitRects, mascotPos, size, activeCard, qtInputOpen, pomVisible, qtVisible, isWorking]);

  const activeSpeechTarget = useMemo(() => {
    if (!activeCard) return false;
    return speakingText === activeCard.text.trim();
  }, [activeCard, speakingText]);

  const activeEyeColor: BotEyeColor = nightVisor ? "amber" : settings.eyeColor;
  const activeAccent = EYE_COLORS.find((e) => e.id === activeEyeColor)?.accent ?? "#bde0ff";

  return (
    <div className="overlay-root" style={settings.visible ? undefined : { display: "none" }}>
      <MascotAnchor
        faceRef={faceRef}
        mascotPos={mascotPos}
        size={size}
        dragging={dragging}
        poseRef={poseRef}
        burst={burst}
        petHearts={petHearts}
        activeSigMotion={activeSigMotion}
        micMuted={micMuted}
        dictation={dictation}
        dropTargeted={drop.dropTargeted}
        dropSendMode={drop.dropSendMode}
        dropBadgeText={drop.dropBadgeText}
        accent={activeAccent}
        edgeDock={edgeDock}
        dragHandlers={drop.dragHandlers}
        onPointerDown={handleFacePointerDown}
        onPointerMove={handleFacePointerMove}
        onPointerUp={finishFaceDrag}
        onPointerCancel={finishFaceDrag}
        onContextMenu={(e) => {
          e.preventDefault();
          void showContextMenu();
        }}
      />

      <OverlayFloatingSlot
        qtInputOpen={qtInputOpen}
        activeTimerCount={timers.length}
        activeCard={activeCard}
        layout={layout}
        belowHudOffset={
          !layout.showCardAbove && layout.hudBelow && (pomVisible || qtVisible)
            ? (isWorking ? 20 : 0) + (pomVisible ? 42 : 0) + (qtVisible ? 42 : 0) + (pomVisible && qtVisible ? 6 : 0)
            : 0
        }
        eyeColor={activeEyeColor}
        companionName={settings.companionName || "Dots"}
        activeSpeechTarget={activeSpeechTarget}
        canSpeak={settings.voiceEnabled}
        allowChatAction={settings.dotsEnabled}
        qtInputRef={qtInputRef}
        cardRef={cardRef}
        onStartQuickTimer={(secs, lbl) => {
          setQtInputOpen(false);
          void setInputFocusable(false);
          startQuickTimer(secs, lbl);
        }}
        onCloseQuickTimer={() => {
          setQtInputOpen(false);
          void setInputFocusable(false);
        }}
        onSpeak={() => {
          if (activeCard) {
            void voiceTTS.speak(activeCard.text, settings, { automatic: false });
          }
        }}
        onCopy={() => {
          if (activeCard) {
            void navigator.clipboard?.writeText(activeCard.text);
          }
        }}
        onDismissCard={dismissCard}
        isCardPaused={isCardPaused}
        onCardHoverChange={setCardHovered}
        onCardClick={() => handleNotificationCardClick(activeCard, settings.dotsEnabled, dismissCard, () => void openChat(), () => void openPetChat(), () => void openPetShelf())}
        onReplyPeer={() => {
          dismissCard();
          void openPetChat();
        }}
        onQuickReplyPeer={(replyText) => {
          const host = petLinkHostRef.current;
          const pid = activeCard?.senderPeerId || null;
          const targetId = pid && (activeCard?.senderIsDirect || (host?.getOtherPeersCount() ?? 0) > 1) ? pid : null;
          void host?.sendChat(replyText, targetId);
          void setInputFocusable(false);
          dismissCard();
        }}
        onQuickReplyFocus={(focused) => {
          void setInputFocusable(focused);
          setQuickReplyFocused(focused);
        }}
        onResultAction={() => {
          if (!activeCard) return;
          const fn = activeCard.filename;
          dismissCard();
          if (fn) {
            void revealResultFile(fn).then((found) => {
              if (!found) {
                showCard({
                  id: crypto.randomUUID(),
                  text: t(`Файл не найден в Загрузках: ${fn}`, `File not found in Downloads: ${fn}`),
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

      <OverlayHudStack
        pomVisible={pomVisible}
        qtVisible={qtVisible}
        pomodoro={pomodoro}
        timers={timers}
        pomodoroConfig={settings.pomodoro}
        eyeColor={activeEyeColor}
        layout={layout}
        isWorking={isWorking}
        hasFloatingBubble={Boolean(activeCard || qtInputOpen)}
        pomHudRef={pomHudRef}
        qtHudRef={qtHudRef}
        onTogglePomodoroPause={() =>
          setPomodoro((p) => (p.phase !== "idle" ? { ...p, paused: !p.paused } : p))
        }
        onStopPomodoro={stopPomodoro}
        onDismissPomodoroAlert={() => {
          setPomodoro((p) => ({ ...p, phaseAlertActive: false }));
          clearTimerAlert();
        }}
        onToggleQuickTimerPause={toggleQuickTimerPauseById}
        onStopQuickTimer={stopQuickTimerById}
      />

      <PreviewControlCenterButton onOpen={() => void openControlCenter()} />
      <CleanModeHud />
    </div>
  );
};
