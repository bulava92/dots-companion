import React from "react";
import { UiLanguage, useUiLanguage } from "../lib/i18n";

const OPTIONS: { id: UiLanguage; label: string }[] = [
  { id: "auto", label: "Auto" },
  { id: "ru", label: "Русский" },
  { id: "en", label: "English" },
];

export const LanguagePicker: React.FC = () => {
  const { language, setLanguage, t } = useUiLanguage();

  return (
    <div className="cc-row-between">
      <span className="cc-field-label">{t("Язык интерфейса")}</span>
      <div className="cc-segmented" role="group" aria-label={t("Язык интерфейса")}>
        {OPTIONS.map((opt) => (
          <button
            key={opt.id}
            type="button"
            className={`cc-seg-btn ${language === opt.id ? "is-active" : ""}`}
            onClick={() => setLanguage(opt.id)}
          >
            {opt.label}
          </button>
        ))}
      </div>
    </div>
  );
};
