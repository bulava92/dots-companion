import React, { useCallback, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { useUiLanguage } from "../lib/i18n";
import "../styles/hdr-warning.css";

interface HdrWarningBadgeProps {
  compact?: boolean;
}

const SHORT_WARNING_RU =
  "На OLED-экранах длительный статичный HDR может ускорять выгорание пикселей. Для Mini-LED и IPS безопасно — чуть выше расход батареи и яркость в темноте.";

const WarningTriangleSvg: React.FC<{ size: number }> = ({ size }) => (
  <svg width={size} height={size} viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
    <path d="M12 2.4c-.8 0-1.54.43-1.94 1.13L1.5 18.47A2.24 2.24 0 0 0 3.44 21.8h17.12a2.24 2.24 0 0 0 1.94-3.33L13.94 3.53A2.24 2.24 0 0 0 12 2.4zm0 6.1c.66 0 1.18.53 1.16 1.2l-.2 4.7a.96.96 0 0 1-1.92 0l-.2-4.7c-.02-.67.5-1.2 1.16-1.2zm0 8.5a1.25 1.25 0 1 1 0 2.5 1.25 1.25 0 0 1 0-2.5z" />
  </svg>
);

export const HdrWarningBadge: React.FC<HdrWarningBadgeProps> = ({ compact = false }) => {
  const { t } = useUiLanguage();
  const btnRef = useRef<HTMLSpanElement | null>(null);
  const timerRef = useRef<number | null>(null);
  const [pos, setPos] = useState<{ left: number; top: number; below: boolean } | null>(null);

  const cancelPending = useCallback(() => {
    if (timerRef.current !== null) {
      window.clearTimeout(timerRef.current);
      timerRef.current = null;
    }
  }, []);

  const openTooltip = useCallback(() => {
    cancelPending();
    timerRef.current = window.setTimeout(() => {
      const el = btnRef.current;
      if (!el) return;
      const rect = el.getBoundingClientRect();
      const cardW = 260;
      const cardH = 88;
      const margin = 10;
      const gap = 7;
      const left = Math.min(
        Math.max(margin, rect.left + rect.width / 2 - cardW / 2),
        Math.max(margin, window.innerWidth - cardW - margin)
      );
      const fitsAbove = rect.top - cardH - gap >= margin;
      const top = fitsAbove ? rect.top - gap : rect.bottom + gap;
      setPos({ left, top, below: !fitsAbove });
    }, 140);
  }, [cancelPending]);

  const closeTooltip = useCallback(() => {
    cancelPending();
    setPos(null);
  }, [cancelPending]);

  useEffect(() => {
    return () => cancelPending();
  }, [cancelPending]);

  useEffect(() => {
    if (!pos) return;
    const hide = () => setPos(null);
    window.addEventListener("scroll", hide, true);
    window.addEventListener("blur", hide);
    return () => {
      window.removeEventListener("scroll", hide, true);
      window.removeEventListener("blur", hide);
    };
  }, [pos]);

  const iconSize = compact ? 12 : 13;

  return (
    <>
      <span
        ref={btnRef}
        className={`hdr-warn-badge ${compact ? "is-compact" : ""}`}
        tabIndex={0}
        role="img"
        aria-label={t(SHORT_WARNING_RU)}
        onMouseEnter={openTooltip}
        onMouseLeave={closeTooltip}
        onFocus={openTooltip}
        onBlur={closeTooltip}
        onClick={(e) => {
          e.preventDefault();
          e.stopPropagation();
        }}
      >
        <WarningTriangleSvg size={iconSize} />
      </span>
      {pos &&
        typeof document !== "undefined" &&
        createPortal(
          <div
            className="hdr-warn-tooltip"
            style={{
              left: pos.left,
              top: pos.top,
              transform: pos.below ? "translateY(0)" : "translateY(-100%)",
            }}
          >
            {t(SHORT_WARNING_RU)}
          </div>,
          document.body
        )}
    </>
  );
};

interface HdrConfirmDialogProps {
  onConfirm: () => void;
  onCancel: () => void;
}

const HdrConfirmDialog: React.FC<HdrConfirmDialogProps> = ({ onConfirm, onCancel }) => {
  const { t } = useUiLanguage();

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") onCancel();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onCancel]);

  if (typeof document === "undefined") return null;

  return createPortal(
    <div
      className="hdr-confirm-backdrop"
      role="dialog"
      aria-modal="true"
      aria-label={t("Включить HDR-свечение?")}
      onClick={onCancel}
    >
      <div className="hdr-confirm-dialog" onClick={(e) => e.stopPropagation()}>
        <div className="hdr-confirm-head">
          <WarningTriangleSvg size={15} />
          <span>{t("Включить HDR-свечение?")}</span>
        </div>
        <div className="hdr-confirm-body">{t(SHORT_WARNING_RU)}</div>
        <div className="hdr-confirm-actions">
          <button type="button" className="hdr-confirm-btn" onClick={onCancel}>
            {t("Отмена")}
          </button>
          <button type="button" className="hdr-confirm-btn is-primary" onClick={onConfirm}>
            {t("ОК")}
          </button>
        </div>
      </div>
    </div>,
    document.body
  );
};

export function useHdrConfirm() {
  const [pendingAction, setPendingAction] = useState<(() => void) | null>(null);

  const confirmHdrEnable = useCallback((onConfirm: () => void) => {
    setPendingAction(() => onConfirm);
  }, []);

  const hdrConfirmDialog = pendingAction ? (
    <HdrConfirmDialog
      onCancel={() => setPendingAction(null)}
      onConfirm={() => {
        const fn = pendingAction;
        setPendingAction(null);
        fn();
      }}
    />
  ) : null;

  return { confirmHdrEnable, hdrConfirmDialog };
}
