import React from "react";
import type { AppSettings } from "../types/companion";
import { SwitchRow } from "./SwitchRow";

interface Props {
  settings: AppSettings;
  patchSettings: (patch: Partial<AppSettings>) => Promise<void>;
}

export const SmartFeaturesCard: React.FC<Props> = ({ settings, patchSettings }) => (
  <section className="cc-card">
    <h2 className="cc-card-title">Умные реакции и парковка</h2>
    <p className="cc-card-sub">Края экрана, музыка, сеть/VPN и фокус-автоматизация</p>
    <div className="cc-switch-stack" style={{ marginTop: 10 }}>
      <SwitchRow
        title="Парковка к краям экрана (4-Edge Docking)"
        subtitle="Перетащи к краю — спрячется, выглядывая краешком; наведи курсор — вернётся"
        checked={settings.edgeDockEnabled ?? true}
        onChange={(v) => void patchSettings({ edgeDockEnabled: v })}
      />
      <SwitchRow
        title="Авто-парковка во время звонка"
        subtitle="Прячется к краю экрана при активном микрофоне, возвращается после звонка"
        checked={settings.autoDockOnCalls ?? true}
        onChange={(v) => void patchSettings({ autoDockOnCalls: v })}
      />
      <SwitchRow
        title="Реакция на музыку (SMTC)"
        subtitle="Надевает наушники и качается в такт при воспроизведении музыки на ПК"
        checked={settings.musicReactionEnabled ?? true}
        onChange={(v) => void patchSettings({ musicReactionEnabled: v })}
      />
      <SwitchRow
        title="Мониторинг сети и VPN"
        subtitle="Предупреждает карточкой при обрыве интернета или VPN-туннеля"
        checked={settings.healthMonitorEnabled ?? true}
        onChange={(v) => void patchSettings({ healthMonitorEnabled: v })}
      />
      <SwitchRow
        title="Авто-DND во время работы Помодоро"
        subtitle="Включает «Не беспокоить» на фокус-сессию и снимает на перерыве"
        checked={settings.pomodoroAutoDnd ?? false}
        onChange={(v) => void patchSettings({ pomodoroAutoDnd: v })}
      />
    </div>
  </section>
);
