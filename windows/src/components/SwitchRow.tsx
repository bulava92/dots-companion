import React from "react";

export interface SwitchRowProps {
  title: string;
  titleAddon?: React.ReactNode;
  subtitle?: string;
  checked: boolean;
  onChange: (next: boolean) => void;
  indent?: boolean;
}

export const SwitchRow: React.FC<SwitchRowProps> = ({
  title,
  titleAddon,
  subtitle,
  checked,
  onChange,
  indent = false,
}) => (
  <div
    className={`cc-switch-row ${indent ? "is-indented" : ""} ${subtitle ? "has-sub" : ""}`}
    role="switch"
    aria-checked={checked}
    tabIndex={0}
    onClick={() => onChange(!checked)}
    onKeyDown={(e) => {
      if (e.key === " " || e.key === "Enter") {
        e.preventDefault();
        onChange(!checked);
      }
    }}
  >
    <div className="cc-switch-text">
      <span className="cc-switch-label cc-switch-label-row">
        <span>{title}</span>
        {titleAddon}
      </span>
      {subtitle && <span className="cc-switch-sub">{subtitle}</span>}
    </div>
    <span className={`cc-switch ${checked ? "is-on" : ""}`}>
      <span className="cc-switch-thumb" />
    </span>
  </div>
);
