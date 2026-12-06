import React, { useEffect, useState } from "react";
import {
  AI_PET_PROMPT,
  CUSTOM_PET_PRESETS,
  deleteCustomPet,
  importCustomPetFromText,
  loadCustomPets,
  saveCustomPet,
  selectCustomPet,
  subscribeCustomPets,
  type CustomPetSpec,
} from "../lib/customPets";

interface CustomPetSectionProps {
  activeCustomId: string | null;
}

export const CustomPetSection: React.FC<CustomPetSectionProps> = ({ activeCustomId }) => {
  const [customPets, setCustomPets] = useState<CustomPetSpec[]>(() => loadCustomPets());
  const [promptCopied, setPromptCopied] = useState(false);
  const [petImportMsg, setPetImportMsg] = useState<string | null>(null);
  const [studioDraft, setStudioDraft] = useState<CustomPetSpec | null>(null);

  useEffect(() => {
    return subscribeCustomPets(() => {
      setCustomPets(loadCustomPets());
    });
  }, []);

  return (
    <section className="cc-card">
      <div className="cc-card-head">
        <div>
          <h2 className="cc-card-title">Конструктор и свои питомцы</h2>
          <p className="cc-card-sub">
            Создай питомца вручную или вставь JSON из ChatGPT / Claude / Gemini по подписке
          </p>
        </div>
      </div>
      <div className="cc-inline-actions" style={{ marginBottom: 10 }}>
        <button
          type="button"
          className="cc-pill-btn is-accent"
          onClick={() =>
            setStudioDraft(
              customPets.find((p) => p.id === activeCustomId) ?? CUSTOM_PET_PRESETS[0]
            )
          }
        >
          Конструктор
        </button>
        <button
          type="button"
          className="cc-pill-btn"
          onClick={() => {
            void navigator.clipboard?.writeText(AI_PET_PROMPT);
            setPromptCopied(true);
            window.setTimeout(() => setPromptCopied(false), 2000);
          }}
        >
          {promptCopied ? "Промпт скопирован!" : "Промпт для ИИ"}
        </button>
        <button
          type="button"
          className="cc-pill-btn"
          onClick={() => {
            void navigator.clipboard?.readText().then((txt) => {
              const imported = importCustomPetFromText(txt || "");
              setPetImportMsg(
                imported
                  ? `Применён питомец «${imported.name}»`
                  : "В буфере не найден валидный pet.json"
              );
            });
          }}
        >
          Вставить из буфера
        </button>
        {activeCustomId && (
          <button
            type="button"
            className="cc-link-btn"
            onClick={() => selectCustomPet(null)}
          >
            Сбросить на базовый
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
          Пока нет сохранённых питомцев — открой «Конструктор» или вставь JSON из ИИ.
        </div>
      )}

      {studioDraft && (
        <div className="cc-sub-panel" style={{ marginTop: 12 }}>
          <div className="cc-row-between">
            <strong style={{ fontSize: 12.5 }}>Редактор питомца</strong>
            <div style={{ display: "flex", gap: 6 }}>
              {CUSTOM_PET_PRESETS.map((pr) => (
                <button
                  key={pr.id}
                  type="button"
                  className="cc-pill-btn"
                  onClick={() => setStudioDraft(pr)}
                >
                  {pr.name}
                </button>
              ))}
            </div>
          </div>
          <div className="cc-inline-field">
            <input
              className="cc-input"
              value={studioDraft.name}
              onChange={(e) => setStudioDraft({ ...studioDraft, name: e.target.value })}
              placeholder="Название питомца"
            />
            <select
              className="cc-select"
              value={studioDraft.body.shape}
              onChange={(e) =>
                setStudioDraft({
                  ...studioDraft,
                  body: { ...studioDraft.body, shape: e.target.value as CustomPetSpec["body"]["shape"] },
                })
              }
            >
              <option value="classic">Обычный</option>
              <option value="round">Шар</option>
              <option value="tall">Вытянутый</option>
              <option value="chibi">Чиби</option>
            </select>
            <select
              className="cc-select"
              value={studioDraft.ears.style}
              onChange={(e) =>
                setStudioDraft({
                  ...studioDraft,
                  ears: { ...studioDraft.ears, style: e.target.value as CustomPetSpec["ears"]["style"] },
                })
              }
            >
              <option value="classic">Ушки: Обычные</option>
              <option value="cat">Ушки: Кошачьи</option>
              <option value="bunny">Ушки: Кроличьи</option>
              <option value="fox">Ушки: Лисьи</option>
              <option value="antenna">Ушки: Антенны</option>
              <option value="headphones">Наушники</option>
              <option value="horns">Рожки</option>
              <option value="none">Без ушек</option>
            </select>
          </div>
          <div className="cc-inline-field">
            <select
              className="cc-select"
              value={studioDraft.accessory ?? "none"}
              onChange={(e) =>
                setStudioDraft({
                  ...studioDraft,
                  accessory: e.target.value as NonNullable<CustomPetSpec["accessory"]>,
                })
              }
            >
              <option value="none">Аксессуар: Нет</option>
              <option value="halo">Аксессуар: Нимб</option>
              <option value="crown">Аксессуар: Корона</option>
              <option value="bow">Аксессуар: Бантик</option>
            </select>
            <select
              className="cc-select"
              value={studioDraft.visor.eyeStyle ?? "led"}
              onChange={(e) =>
                setStudioDraft({
                  ...studioDraft,
                  visor: {
                    ...studioDraft.visor,
                    eyeStyle: e.target.value as NonNullable<CustomPetSpec["visor"]["eyeStyle"]>,
                  },
                })
              }
            >
              <option value="led">Глаза: LED</option>
              <option value="cat">Глаза: Кошачьи</option>
              <option value="dots">Глаза: Точки</option>
              <option value="star">Глаза: Звёзды</option>
            </select>
          </div>
          <div className="cc-row-between">
            <label className="cc-field-label">
              Корпус{" "}
              <input
                type="color"
                value={studioDraft.body.color}
                onChange={(e) =>
                  setStudioDraft({ ...studioDraft, body: { ...studioDraft.body, color: e.target.value } })
                }
              />
            </label>
            <label className="cc-field-label">
              Акцент{" "}
              <input
                type="color"
                value={studioDraft.body.trimColor}
                onChange={(e) =>
                  setStudioDraft({ ...studioDraft, body: { ...studioDraft.body, trimColor: e.target.value } })
                }
              />
            </label>
            <label className="cc-field-label">
              Глаза{" "}
              <input
                type="color"
                value={studioDraft.visor.eyeColor}
                onChange={(e) =>
                  setStudioDraft({
                    ...studioDraft,
                    visor: { ...studioDraft.visor, eyeColor: e.target.value, eyeGlow: e.target.value },
                  })
                }
              />
            </label>
            <label className="cc-field-label">
              <input
                type="checkbox"
                checked={studioDraft.visor.blush}
                onChange={(e) =>
                  setStudioDraft({ ...studioDraft, visor: { ...studioDraft.visor, blush: e.target.checked } })
                }
              />{" "}
              Румянец
            </label>
          </div>
          <div className="cc-row-between">
            <button type="button" className="cc-pill-btn" onClick={() => setStudioDraft(null)}>
              Отмена
            </button>
            <button
              type="button"
              className="cc-cta-primary"
              onClick={() => {
                saveCustomPet(studioDraft, true);
                setStudioDraft(null);
              }}
            >
              Сохранить и применить
            </button>
          </div>
        </div>
      )}
    </section>
  );
};
