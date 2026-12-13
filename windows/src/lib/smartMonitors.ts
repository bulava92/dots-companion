import { useEffect, useRef, useState } from "react";
import {
  EdgeDockState,
  getFullscreenVideoActive,
  getSystemHealth,
  getSystemMediaPlaying,
  getSystemMicState,
  isTauriEnv,
  listenEdgeState,
  setEdgeDockState,
  setFullscreenVideoHidden,
  updateSettings,
} from "./tauri";
import type { AppSettings, CardStyle, PomodoroPhase, SignatureMotion } from "../types/companion";
import { t } from "./i18n";

export function useSmartMonitors(params: {
  settings: AppSettings;
  settingsRef: React.RefObject<AppSettings>;
  pomodoroPhase: PomodoroPhase;
  onMusicPlay: (motion: SignatureMotion) => void;
  onAlertCard: (text: string, style: CardStyle) => void;
  onSettingsPatched: (next: AppSettings) => void;
}) {
  const { settings, settingsRef, pomodoroPhase } = params;
  const cbRef = useRef(params);
  cbRef.current = params;
  const [edgeState, setEdgeState] = useState<EdgeDockState>({ edge: null, tucked: false });
  const autoDndOwnedRef = useRef(false);
  const autoDockedForCallRef = useRef(false);
  const hiddenForFullscreenRef = useRef(false);
  const wasPlayingMusicRef = useRef(false);
  const prevNetRef = useRef<boolean | null>(null);
  const prevVpnRef = useRef<boolean | null>(null);

  // 1. 4-Edge Docking listener
  useEffect(() => {
    if (!isTauriEnv()) return;
    let unlisten: (() => void) | null = null;
    void listenEdgeState((st) => setEdgeState(st))
      .then((fn) => {
        unlisten = fn;
      })
      .catch(() => {});
    return () => {
      if (unlisten) unlisten();
    };
  }, []);

  // Reset edge dock if user disables it in settings
  useEffect(() => {
    if (settings.edgeDockEnabled === false && edgeState.edge) {
      setEdgeState({ edge: null, tucked: false });
      void setEdgeDockState(null, false);
    }
  }, [settings.edgeDockEnabled, edgeState.edge]);

  // 2. Auto-DND during Pomodoro focus work session
  useEffect(() => {
    const cfg = settingsRef.current;
    if (!cfg) return;
    if (pomodoroPhase === "work" && cfg.pomodoroAutoDnd) {
      const manuallyDnd = cfg.dndUntil < 0 || cfg.dndUntil > Date.now() / 1000;
      if (!manuallyDnd && !autoDndOwnedRef.current) {
        autoDndOwnedRef.current = true;
        const next: AppSettings = { ...cfg, dndUntil: -1 };
        cbRef.current.onSettingsPatched(next);
        void updateSettings(next).catch(() => {});
      }
    } else if (autoDndOwnedRef.current) {
      autoDndOwnedRef.current = false;
      const next: AppSettings = { ...cfg, dndUntil: 0 };
      cbRef.current.onSettingsPatched(next);
      void updateSettings(next).catch(() => {});
    }
  }, [pomodoroPhase, settings.pomodoroAutoDnd, settingsRef]);

  // 3. Auto-Dock on active microphone / call
  useEffect(() => {
    if (!isTauriEnv() || !(settings.autoDockOnCalls ?? true)) {
      if (autoDockedForCallRef.current) {
        autoDockedForCallRef.current = false;
        void setEdgeDockState(null, false);
      }
      return;
    }
    const tick = async () => {
      const st = await getSystemMicState();
      if (st.inUse && !autoDockedForCallRef.current) {
        autoDockedForCallRef.current = true;
        void setEdgeDockState("right", true);
      } else if (!st.inUse && autoDockedForCallRef.current) {
        autoDockedForCallRef.current = false;
        void setEdgeDockState(null, false);
      }
    };
    const id = window.setInterval(() => void tick(), 6500);
    return () => window.clearInterval(id);
  }, [settings.autoDockOnCalls]);

  // 3b. Auto-Hide during fullscreen video (media players & browsers with audio)
  useEffect(() => {
    if (!isTauriEnv() || !(settings.hideOnFullscreenVideo ?? true)) {
      if (hiddenForFullscreenRef.current) {
        hiddenForFullscreenRef.current = false;
        if (settingsRef.current?.visible) void setFullscreenVideoHidden(false);
      }
      return;
    }
    const tick = async () => {
      if (!settingsRef.current?.visible) return;
      const active = await getFullscreenVideoActive();
      if (active && !hiddenForFullscreenRef.current) {
        hiddenForFullscreenRef.current = true;
        void setFullscreenVideoHidden(true);
      } else if (!active && hiddenForFullscreenRef.current) {
        hiddenForFullscreenRef.current = false;
        if (settingsRef.current?.visible) void setFullscreenVideoHidden(false);
      }
    };
    const id = window.setInterval(() => void tick(), 2000);
    return () => window.clearInterval(id);
  }, [settings.hideOnFullscreenVideo, settingsRef]);

  // 4. Music Reaction (Windows SMTC)
  useEffect(() => {
    if (!isTauriEnv() || !(settings.musicReactionEnabled ?? true)) {
      wasPlayingMusicRef.current = false;
      return;
    }
    const tick = async () => {
      const playing = await getSystemMediaPlaying();
      if (playing && !wasPlayingMusicRef.current && settingsRef.current?.visible) {
        cbRef.current.onMusicPlay("music");
      }
      wasPlayingMusicRef.current = playing;
    };
    const id = window.setInterval(() => void tick(), 7500);
    return () => window.clearInterval(id);
  }, [settings.musicReactionEnabled, settingsRef]);

  // 5. Network & VPN Health Monitor
  useEffect(() => {
    if (!isTauriEnv() || !(settings.healthMonitorEnabled ?? true)) {
      prevNetRef.current = null;
      prevVpnRef.current = null;
      return;
    }
    const tick = async () => {
      const st = await getSystemHealth();
      if (prevNetRef.current !== null && st.networkOnline !== prevNetRef.current) {
        cbRef.current.onAlertCard(
          st.networkOnline ? t("Интернет восстановлен") : t("Пропало подключение к интернету"),
          st.networkOnline ? "praise" : "important"
        );
      }
      if (prevVpnRef.current === true && !st.vpnActive) {
        cbRef.current.onAlertCard(t("VPN-туннель отключился"), "important");
      }
      prevNetRef.current = st.networkOnline;
      prevVpnRef.current = st.vpnActive;
    };
    void tick();
    const id = window.setInterval(() => void tick(), 12000);
    return () => window.clearInterval(id);
  }, [settings.healthMonitorEnabled]);

  return edgeState;
}
