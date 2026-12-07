import React, { useEffect, useState } from "react";
import { listen } from "@tauri-apps/api/event";
import { isTauriEnv } from "../lib/tauri";
import { useUiLanguage } from "../lib/i18n";

interface CleanModeTick {
  active: boolean;
  remaining: number;
  total: number;
}

export const CleanModeHud: React.FC = () => {
  const { t } = useUiLanguage();
  const [tick, setTick] = useState<CleanModeTick | null>(null);

  useEffect(() => {
    if (!isTauriEnv()) return;
    let active = true;
    let unlisten: (() => void) | null = null;

    listen<CleanModeTick>("clean-mode-tick", (ev) => {
      if (!active) return;
      const payload = ev.payload;
      if (!payload || !payload.active) {
        setTick(null);
      } else {
        setTick(payload);
      }
    })
      .then((fn) => {
        if (active) unlisten = fn;
        else fn();
      })
      .catch(() => {});

    return () => {
      active = false;
      unlisten?.();
    };
  }, []);

  if (!tick || !tick.active) return null;

  const total = Math.max(1, tick.total);
  const remaining = Math.max(0, Math.min(total, tick.remaining));

  return (
    <div className="clean-mode-hud" role="status" aria-live="polite">
      <div className="clean-mode-hud-top">
        <span className="clean-mode-hud-icon" aria-hidden="true">
          🧼
        </span>
        <div className="clean-mode-hud-copy">
          <div className="clean-mode-hud-title">
            {t("Режим протирки", "Clean Mode")}
          </div>
          <div className="clean-mode-hud-sub">
            {t("Клавиатура и трекпад заблокированы", "Keyboard & trackpad locked")}
          </div>
        </div>
        <span className="clean-mode-hud-timer">
          {remaining}
          {t("с", "s")}
        </span>
      </div>
      <progress
        className="clean-mode-hud-progress"
        value={remaining}
        max={total}
      />
    </div>
  );
};
