import React from "react";
import type { AppSettings } from "../types/companion";

interface Props {
  settings: AppSettings;
  patchSettings: (patch: Partial<AppSettings>) => Promise<void>;
}

const MiniSwitch: React.FC<{
  title: string;
  subtitle: string;
  checked: boolean;
  onChange: (v: boolean) => void;
}> = ({ title, subtitle, checked, onChange }) => (
  <label
    style={{
      display: "flex",
      alignItems: "center",
      justifyContent: "space-between",
      gap: 12,
      padding: "6px 0",
      cursor: "pointer",
    }}
  >
    <div>
      <div style={{ fontSize: 12.5, fontWeight: 500, color: "#fff" }}>{title}</div>
      <div style={{ fontSize: 11, color: "rgba(255,255,255,0.52)", marginTop: 1 }}>{subtitle}</div>
    </div>
    <input
      type="checkbox"
      checked={checked}
      onChange={(e) => onChange(e.target.checked)}
      style={{ width: 16, height: 16, accentColor: "var(--cc-accent)" }}
    />
  </label>
);

export const SmartFeaturesCard: React.FC<Props> = ({ settings, patchSettings }) => (
  <section className="cc-card">
    <h2 className="cc-card-title">Умные реакции и парковка</h2>
    <p className="cc-card-sub">Края экрана, музыка, сеть/VPN и фокус-автоматизация</p>
    <div style={{ display: "flex", flexDirection: "column", gap: 4, marginTop: 8 }}>
      <MiniSwitch
        title="Парковка к краям экрана (4-Edge Docking)"
        subtitle="Перетащи к краю — спрячется, выглядывая краешком; наведи курсор — вернётся"
        checked={settings.edgeDockEnabled ?? true}
        onChange={(v) => void patchSettings({ edgeDockEnabled: v })}
      />
      <MiniSwitch
        title="Авто-парковка во время звонка"
        subtitle="Прячется к краю экрана при активном микрофоне, возвращается после звонка"
        checked={settings.autoDockOnCalls ?? true}
        onChange={(v) => void patchSettings({ autoDockOnCalls: v })}
      />
      <MiniSwitch
        title="Реакция на музыку (SMTC)"
        subtitle="Надевает наушники и качается в такт при воспроизведении музыки на ПК"
        checked={settings.musicReactionEnabled ?? true}
        onChange={(v) => void patchSettings({ musicReactionEnabled: v })}
      />
      <MiniSwitch
        title="Мониторинг сети и VPN"
        subtitle="Предупреждает карточкой при обрыве интернета или VPN-туннеля"
        checked={settings.healthMonitorEnabled ?? true}
        onChange={(v) => void patchSettings({ healthMonitorEnabled: v })}
      />
      <MiniSwitch
        title="Авто-DND во время работы Помодоро"
        subtitle="Включает «Не беспокоить» на фокус-сессию и снимает на перерыве"
        checked={settings.pomodoroAutoDnd ?? false}
        onChange={(v) => void patchSettings({ pomodoroAutoDnd: v })}
      />
    </div>
  </section>
);
