import React, { useEffect, useState } from "react";
import { setWindowAlwaysOnTop } from "../lib/tauri";
import { t } from "../lib/i18n";

interface WindowPinButtonProps {
  storageKey: string;
  accent?: string;
  compact?: boolean;
}

export const WindowPinButton: React.FC<WindowPinButtonProps> = ({
  storageKey,
  accent,
  compact = false,
}) => {
  const [pinned, setPinned] = useState<boolean>(() => {
    try {
      return localStorage.getItem(storageKey) === "1";
    } catch {
      return false;
    }
  });

  useEffect(() => {
    void setWindowAlwaysOnTop(pinned);
  }, [pinned]);

  const toggle = () => {
    const next = !pinned;
    setPinned(next);
    try {
      localStorage.setItem(storageKey, next ? "1" : "0");
    } catch {
      // ignore storage errors
    }
    void setWindowAlwaysOnTop(next);
  };

  const activeColor = accent || "var(--cc-accent, #bde0ff)";

  return (
    <button
      type="button"
      className="pc-icon-btn"
      title={pinned ? t("Открепить окно") : t("Поверх всех окон")}
      onClick={toggle}
      style={{
        width: compact ? 24 : 26,
        height: compact ? 24 : 26,
        borderRadius: 999,
        display: "inline-flex",
        alignItems: "center",
        justifyContent: "center",
        border: `1px solid ${pinned ? activeColor : "rgba(255,255,255,0.14)"}`,
        background: pinned ? "rgba(189,224,255,0.18)" : "rgba(255,255,255,0.06)",
        color: pinned ? activeColor : "rgba(255,255,255,0.72)",
        cursor: "pointer",
        flexShrink: 0,
      }}
    >
      <svg width="12" height="12" viewBox="0 0 24 24" fill={pinned ? "currentColor" : "none"} stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
        <path d="M12 17v5" />
        <path d="M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z" />
      </svg>
    </button>
  );
};
