import React from "react";
import type { AppSettings } from "../types/companion";
import { useUiLanguage } from "../lib/i18n";
import { SwitchRow } from "./SwitchRow";

interface Props {
  settings: AppSettings;
  patchSettings: (patch: Partial<AppSettings>) => Promise<void>;
}

export const SmartFeaturesCard: React.FC<Props> = ({ settings, patchSettings }) => {
  const { t } = useUiLanguage();
  return (
    <section className="cc-card">
      <h2 className="cc-card-title">{t("Умные реакции и парковка")}</h2>
      <p className="cc-card-sub">{t("Края экрана, музыка, сеть/VPN и фокус-автоматизация")}</p>
      <div className="cc-switch-stack" style={{ marginTop: 10 }}>
        <SwitchRow
          title={t("Парковка к краям экрана (4-Edge Docking)")}
          subtitle={t("Перетащи к краю — спрячется, выглядывая краешком; наведи курсор — вернётся")}
          checked={settings.edgeDockEnabled ?? true}
          onChange={(v) => void patchSettings({ edgeDockEnabled: v })}
        />
        <SwitchRow
          title={t("Позвать Пикси встряхиванием курсора")}
          subtitle={t("Быстро помаши мышкой влево-вправо — Пикси прилетит к курсору, даже если была спрятана")}
          checked={settings.cursorShakeSummon ?? true}
          onChange={(v) => void patchSettings({ cursorShakeSummon: v })}
        />
        <SwitchRow
          title={t("Скриншоты сразу в буфер обмена")}
          subtitle={t("Автоматически копировать новые скриншоты из Pictures\\Screenshots в буфер (для Win+PrtSc и др.)")}
          checked={settings.screenshotToClipboard ?? false}
          onChange={(v) => void patchSettings({ screenshotToClipboard: v })}
        />
        {settings.screenshotToClipboard && (
          <div className="cc-sub-panel">
            <SwitchRow
              title={t("Удалять файл скриншота после копирования")}
              subtitle={t("Убирать сохранённый файл с диска, как только картинка попала в буфер")}
              checked={settings.screenshotDeleteOriginal ?? false}
              onChange={(v) => void patchSettings({ screenshotDeleteOriginal: v })}
            />
          </div>
        )}
        <SwitchRow
          title={t("Авто-парковка во время звонка")}
          subtitle={t("Прячется к краю экрана при активном микрофоне, возвращается после звонка")}
          checked={settings.autoDockOnCalls ?? true}
          onChange={(v) => void patchSettings({ autoDockOnCalls: v })}
        />
        <SwitchRow
          title={t("Прятаться при полноэкранном видео")}
          subtitle={t("Полностью скрывается в полноэкранном плеере или браузере со звуком и возвращается при выходе")}
          checked={settings.hideOnFullscreenVideo ?? true}
          onChange={(v) => void patchSettings({ hideOnFullscreenVideo: v })}
        />
        <SwitchRow
          title={t("Реакция на музыку (SMTC)")}
          subtitle={t("Надевает наушники и качается в такт при воспроизведении музыки на ПК")}
          checked={settings.musicReactionEnabled ?? true}
          onChange={(v) => void patchSettings({ musicReactionEnabled: v })}
        />
        <SwitchRow
          title={t("Мониторинг сети и VPN")}
          subtitle={t("Предупреждает карточкой при обрыве интернета или VPN-туннеля")}
          checked={settings.healthMonitorEnabled ?? true}
          onChange={(v) => void patchSettings({ healthMonitorEnabled: v })}
        />
        <SwitchRow
          title={t("Авто-DND во время работы Помодоро")}
          subtitle={t("Включает «Не беспокоить» на фокус-сессию и снимает на перерыве")}
          checked={settings.pomodoroAutoDnd ?? false}
          onChange={(v) => void patchSettings({ pomodoroAutoDnd: v })}
        />
      </div>
    </section>
  );
};
