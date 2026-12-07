import React from "react";
import {
  PET_GESTURE_OPTIONS,
  usePetGestures,
  type PetGestureAction,
  type PetGestureTrigger,
} from "../lib/gestures";
import { useUiLanguage } from "../lib/i18n";
import { SwitchRow } from "./SwitchRow";

const GESTURE_ROWS: ReadonlyArray<{ key: PetGestureTrigger; label: string }> = [
  { key: "singleClick", label: "1 клик" },
  { key: "doubleClick", label: "2 клика" },
  { key: "tripleClick", label: "3 клика" },
  { key: "longPress", label: "Удерживание" },
];

export const PetGesturesCard: React.FC = () => {
  const { t } = useUiLanguage();
  const { prefs, updatePrefs } = usePetGestures();

  return (
    <section className="cc-card">
      <h2 className="cc-card-title">{t("Действия по клику")}</h2>
      <p className="cc-card-sub">
        {t("Назначь действия на клики, удержание и нажатие по карточке")}
      </p>
      <div className="cc-gesture-list">
        {GESTURE_ROWS.map((row) => (
          <div key={row.key} className="cc-row-between cc-gesture-row">
            <span className="cc-gesture-label">{t(row.label)}</span>
            <select
              className="cc-select cc-gesture-select"
              value={prefs[row.key]}
              onChange={(e) =>
                updatePrefs({ [row.key]: e.target.value as PetGestureAction })
              }
            >
              {PET_GESTURE_OPTIONS.map((opt) => (
                <option key={opt.action} value={opt.action}>
                  {t(opt.label)}
                </option>
              ))}
            </select>
          </div>
        ))}
      </div>
      <div className="cc-gesture-switch">
        <SwitchRow
          title={t("Клик по карточке открывает чат")}
          checked={prefs.cardClickOpensChat}
          onChange={(v) => updatePrefs({ cardClickOpensChat: v })}
        />
      </div>
    </section>
  );
};
