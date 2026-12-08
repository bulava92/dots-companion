import React, { useEffect, useState } from "react";
import {
  deleteCustomPet,
  getAiPetPrompt,
  importCustomPetFromText,
  loadCustomPets,
  selectCustomPet,
  subscribeCustomPets,
  type CustomPetSpec,
} from "../lib/customPets";
import { useUiLanguage } from "../lib/i18n";

interface CustomPetSectionProps {
  activeCustomId: string | null;
  onOpenStudio: (pet: CustomPetSpec | null) => void;
}

export const CustomPetSection: React.FC<CustomPetSectionProps> = ({
  activeCustomId,
  onOpenStudio,
}) => {
  const { t } = useUiLanguage();
  const [customPets, setCustomPets] = useState<CustomPetSpec[]>(() => loadCustomPets());
  const [promptCopied, setPromptCopied] = useState(false);
  const [petImportMsg, setPetImportMsg] = useState<string | null>(null);

  useEffect(() => {
    return subscribeCustomPets(() => {
      setCustomPets(loadCustomPets());
    });
  }, []);

  const activePet = customPets.find((p) => p.id === activeCustomId) ?? null;

  return (
    <section className="cc-card">
      <div className="cc-card-head">
        <div>
          <h2 className="cc-card-title">{t("Конструктор и свои питомцы")}</h2>
          <p className="cc-card-sub">
            {t("Создай питомца вручную с 3D-превью или вставь JSON из ChatGPT / Claude / Gemini по подписке")}
          </p>
        </div>
      </div>

      <div className="cc-inline-actions" style={{ marginBottom: 10 }}>
        <button
          type="button"
          className="cc-pill-btn is-accent"
          onClick={() => onOpenStudio(activePet)}
        >
          {t("Конструктор")}
        </button>
        <button
          type="button"
          className="cc-pill-btn"
          onClick={() => {
            void navigator.clipboard?.writeText(getAiPetPrompt());
            setPromptCopied(true);
            window.setTimeout(() => setPromptCopied(false), 2000);
          }}
        >
          {promptCopied ? t("Промпт скопирован!") : t("Промпт для ИИ")}
        </button>
        <button
          type="button"
          className="cc-pill-btn"
          onClick={() => {
            void navigator.clipboard?.readText().then((txt) => {
              const imported = importCustomPetFromText(txt || "");
              setPetImportMsg(
                imported
                  ? t(`Применён питомец «${imported.name}»`, `Applied pet "${imported.name}"`)
                  : t("В буфере не найден валидный pet.json")
              );
            });
          }}
        >
          {t("Вставить из буфера")}
        </button>
        {activeCustomId && (
          <button
            type="button"
            className="cc-link-btn"
            onClick={() => selectCustomPet(null)}
          >
            {t("Сбросить на базовый")}
          </button>
        )}
      </div>

      {petImportMsg && <div className="cc-muted" style={{ marginBottom: 8 }}>{petImportMsg}</div>}

      {customPets.length > 0 ? (
        <div className="cc-grid-2">
          {customPets.map((pet) => (
            <div
              key={pet.id}
              className={`cc-skin-btn ${activeCustomId === pet.id ? "is-selected" : ""}`}
              onClick={() => selectCustomPet(pet.id)}
            >
              <span
                className="cc-skin-orb"
                style={{
                  background: pet.body.color,
                  border: `2px solid ${pet.body.trimColor}`,
                }}
              />
              <span className="cc-skin-name">{pet.name}</span>
              <button
                type="button"
                className="cc-link-btn"
                title={t("Редактировать", "Edit")}
                aria-label={t("Редактировать", "Edit")}
                onClick={(e) => {
                  e.stopPropagation();
                  onOpenStudio(pet);
                }}
              >
                ✎
              </button>
              <button
                type="button"
                className="cc-link-btn"
                title={t("Удалить", "Delete")}
                aria-label={t("Удалить", "Delete")}
                onClick={(e) => {
                  e.stopPropagation();
                  deleteCustomPet(pet.id);
                }}
              >
                ✕
              </button>
            </div>
          ))}
        </div>
      ) : (
        <div className="cc-muted">
          {t("Пока нет сохранённых питомцев — открой «Конструктор» или вставь JSON из ИИ.")}
        </div>
      )}
    </section>
  );
};
