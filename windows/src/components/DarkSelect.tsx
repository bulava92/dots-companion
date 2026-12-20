import React, { useEffect, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { IconCheck, IconChevronDown } from "./Icons";

export interface DarkSelectOption {
  value: string;
  label: string;
  shortLabel?: string;
  icon?: React.ReactNode;
  dotColor?: string;
  badge?: string;
  disabled?: boolean;
}

export interface DarkSelectGroup {
  label: string;
  options: DarkSelectOption[];
}

interface DarkSelectProps {
  value: string;
  onChange: (value: string) => void;
  options?: DarkSelectOption[];
  groups?: DarkSelectGroup[];
  placeholder?: string;
  title?: string;
  className?: string;
  menuAlign?: "left" | "right";
  menuMinWidth?: number;
  disabled?: boolean;
  displayLabel?: string;
  triggerIcon?: React.ReactNode;
  triggerDotColor?: string;
}

export const DarkSelect: React.FC<DarkSelectProps> = ({
  value,
  onChange,
  options,
  groups,
  placeholder = "",
  title,
  className = "",
  menuAlign = "left",
  menuMinWidth = 148,
  disabled = false,
  displayLabel,
  triggerIcon,
  triggerDotColor,
}) => {
  const [open, setOpen] = useState(false);
  const triggerRef = useRef<HTMLButtonElement | null>(null);
  const menuRef = useRef<HTMLDivElement | null>(null);
  const [pos, setPos] = useState<{ left: number; top: number; minWidth: number; maxHeight: number }>({
    left: 0,
    top: 0,
    minWidth: menuMinWidth,
    maxHeight: 280,
  });

  const flatOptions: DarkSelectOption[] = [
    ...(options ?? []),
    ...(groups ? groups.flatMap((g) => g.options) : []),
  ];
  const selected = flatOptions.find((o) => o.value === value);

  const updatePos = () => {
    const btn = triggerRef.current;
    if (!btn) return;
    const rect = btn.getBoundingClientRect();
    const mw = Math.max(menuMinWidth, Math.round(rect.width));
    const estW = Math.min(280, Math.max(mw, menuRef.current?.offsetWidth ?? mw));
    let left = menuAlign === "right" ? rect.right - estW : rect.left;
    left = Math.max(8, Math.min(left, window.innerWidth - estW - 8));
    const spaceBelow = window.innerHeight - rect.bottom - 10;
    const spaceAbove = rect.top - 10;
    const openAbove = spaceBelow < 160 && spaceAbove > spaceBelow;
    const maxHeight = Math.max(120, Math.min(300, openAbove ? spaceAbove : spaceBelow));
    const menuH = Math.min(maxHeight, menuRef.current?.offsetHeight ?? 200);
    const top = openAbove ? Math.max(8, rect.top - menuH - 6) : Math.min(window.innerHeight - 40, rect.bottom + 6);
    setPos({ left, top, minWidth: mw, maxHeight });
  };

  useLayoutEffect(() => {
    if (!open) return;
    updatePos();
    const raf = requestAnimationFrame(updatePos);
    return () => cancelAnimationFrame(raf);
  }, [open, menuAlign, menuMinWidth]);

  useEffect(() => {
    if (!open) return;
    const onDown = (e: MouseEvent) => {
      const target = e.target as Node | null;
      if (triggerRef.current?.contains(target) || menuRef.current?.contains(target)) return;
      setOpen(false);
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") {
        e.stopPropagation();
        setOpen(false);
        triggerRef.current?.focus();
      }
    };
    const onClose = () => setOpen(false);
    window.addEventListener("mousedown", onDown, true);
    window.addEventListener("keydown", onKey, true);
    window.addEventListener("resize", onClose);
    window.addEventListener("blur", onClose);
    return () => {
      window.removeEventListener("mousedown", onDown, true);
      window.removeEventListener("keydown", onKey, true);
      window.removeEventListener("resize", onClose);
      window.removeEventListener("blur", onClose);
    };
  }, [open]);

  const effectiveIcon = triggerIcon ?? selected?.icon;
  const effectiveDot = triggerDotColor ?? selected?.dotColor;
  const effectiveLabel = displayLabel ?? selected?.shortLabel ?? selected?.label ?? placeholder;

  const renderOption = (opt: DarkSelectOption) => {
    const active = opt.value === value;
    return (
      <button
        key={opt.value}
        type="button"
        role="option"
        aria-selected={active}
        disabled={opt.disabled}
        className={`win-select-option ${active ? "is-selected" : ""}`}
        onClick={() => {
          if (opt.disabled) return;
          onChange(opt.value);
          setOpen(false);
        }}
      >
        <span className="win-select-option-main">
          {opt.dotColor && (
            <span className="win-select-dot" style={{ backgroundColor: opt.dotColor }} />
          )}
          {opt.icon && <span className="win-select-icon">{opt.icon}</span>}
          <span className="win-select-option-label">{opt.label}</span>
        </span>
        <span className="win-select-option-right">
          {opt.badge && <span className="win-select-badge">{opt.badge}</span>}
          {active && <IconCheck size={11} />}
        </span>
      </button>
    );
  };

  return (
    <>
      <button
        ref={triggerRef}
        type="button"
        className={`win-select-trigger ${open ? "is-open" : ""} ${className}`}
        title={title}
        disabled={disabled}
        aria-haspopup="listbox"
        aria-expanded={open}
        onClick={(e) => {
          e.stopPropagation();
          if (disabled) return;
          setOpen((v) => !v);
        }}
      >
        {effectiveDot && (
          <span className="win-select-dot" style={{ backgroundColor: effectiveDot }} />
        )}
        {effectiveIcon && <span className="win-select-icon">{effectiveIcon}</span>}
        <span className="win-select-label">{effectiveLabel}</span>
        <span className={`win-select-chevron ${open ? "is-open" : ""}`}>
          <IconChevronDown size={11} />
        </span>
      </button>

      {open &&
        createPortal(
          <div
            ref={menuRef}
            role="listbox"
            className="win-select-menu"
            style={{
              left: pos.left,
              top: pos.top,
              minWidth: pos.minWidth,
              maxHeight: pos.maxHeight,
            }}
          >
            {options && options.map(renderOption)}
            {groups &&
              groups.map((grp) => (
                <div key={grp.label} className="win-select-group">
                  <div className="win-select-group-label">{grp.label}</div>
                  {grp.options.map(renderOption)}
                </div>
              ))}
          </div>,
          document.body
        )}
    </>
  );
};
