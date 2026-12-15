import React from "react";
import { useUiLanguage } from "../lib/i18n";
import type { AppSettings } from "../types/companion";
import { HotKeysSection } from "./HotKeysSection";
import { PetGesturesCard } from "./PetGesturesCard";
import { SwitchRow } from "./SwitchRow";

interface Props {
  settings: AppSettings;
  patchSettings: (patch: Partial<AppSettings>) => Promise<void>;
}

export const BehaviorTab: React.FC<Props> = ({ settings, patchSettings }) => {
  const { t } = useUiLanguage();

  return (
    <div className="cc-page">
      <header className="cc-page-header">
        <div>
          <h1 className="cc-h1">{t("Поведение")}</h1>
          <p className="cc-subtitle">
            {t("Слежение за курсором, жесты, парковка, реакции и горячие клавиши")}
          </p>
        </div>
      </header>

      <section className="cc-card">
        <h2 className="cc-card-title">{t("Умное поведение")}</h2>
        <div className="cc-switch-stack">
          <SwitchRow
            title={t("Слежение за курсором")}
            checked={settings.gazeTracking}
            onChange={(v) => void patchSettings({ gazeTracking: v })}
          />
          {settings.gazeTracking && (
            <div className="cc-sub-panel">
              <SwitchRow
                title={t("Следить по всему экрану")}
                checked={settings.gazeEverywhere}
                onChange={(v) => void patchSettings({ gazeEverywhere: v })}
              />
            </div>
          )}
          <SwitchRow
            title={t("Ночной режим визора (23:00–07:00)")}
            checked={settings.nightVisorEnabled}
            onChange={(v) => void patchSettings({ nightVisorEnabled: v })}
          />
          <SwitchRow
            title={t("Реакции на низкий заряд батареи (≤ 15%)")}
            checked={settings.batteryReactions}
            onChange={(v) => void patchSettings({ batteryReactions: v })}
          />
        </div>
      </section>

      <PetGesturesCard />

      <section className="cc-card">
        <h2 className="cc-card-title">{t("Парковка и умные реакции")}</h2>
        <p className="cc-card-sub">
          {t("Края экрана, вызов курсором, видео, музыка и авто-DND")}
        </p>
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
            title={t("Авто-DND во время работы Помодоро")}
            subtitle={t("Включает «Не беспокоить» на фокус-сессию и снимает на перерыве")}
            checked={settings.pomodoroAutoDnd ?? false}
            onChange={(v) => void patchSettings({ pomodoroAutoDnd: v })}
          />
        </div>
      </section>

      <HotKeysSection settings={settings} patchSettings={patchSettings} />
    </div>
  );
};
