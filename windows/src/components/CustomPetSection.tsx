import React, { useEffect, useRef, useState } from "react";
import {
  CUSTOM_PET_PRESETS,
  deleteCustomPet,
  getAiPetPrompt,
  importCustomPetFromText,
  loadCustomPets,
  saveCustomPet,
  selectCustomPet,
  subscribeCustomPets,
  type CustomPetSpec,
} from "../lib/customPets";
import { useUiLanguage } from "../lib/i18n";
import { Bot3DCanvas } from "./Bot3DCanvas";
import type { Bot3DPose } from "../types/companion";

interface CustomPetSectionProps {
  activeCustomId: string | null;
}

const FINISH_PRESETS = [
  { title: "Керамика", metal: 0.06, rough: 0.44, opacity: 1.0 },
  { title: "Металл", metal: 0.78, rough: 0.24, opacity: 1.0 },
  { title: "Глянец", metal: 0.18, rough: 0.14, opacity: 1.0 },
  { title: "Стекло", metal: 0.14, rough: 0.16, opacity: 0.56 },
];

const CAMERA_ANGLES: [number, string][] = [
  [0, "Спереди"],
  [22, "¾"],
  [88, "Сбоку"],
  [180, "Сзади"],
];

export const CustomPetSection: React.FC<CustomPetSectionProps> = ({ activeCustomId }) => {
  const { t } = useUiLanguage();
  const [customPets, setCustomPets] = useState<CustomPetSpec[]>(() => loadCustomPets());
  const [promptCopied, setPromptCopied] = useState(false);
  const [petImportMsg, setPetImportMsg] = useState<string | null>(null);
  const [studioDraft, setStudioDraft] = useState<CustomPetSpec | null>(null);
  const [editingExistingId, setEditingExistingId] = useState<string | null>(null);
  const [yaw, setYaw] = useState(22);
  const [pitch, setPitch] = useState(-5);
  const dragRef = useRef<{ x: number; y: number; yaw: number; pitch: number } | null>(null);

  const previewPoseRef = useRef<Bot3DPose>({
    mood: { type: "neutral", blink: 0, lookX: 0.1, lookY: -0.04, sly: 0.25 },
    skin: "obsidian",
    eyeColor: "ice",
    prop: { type: "none" },
    visorLabel: null,
    ringAlert: false,
    yaw: 22,
    pitch: -5,
    roll: 0,
    scaleX: 1,
    scaleY: 1,
    scaleZ: 1,
    dx: 0,
    dy: 0,
    workingGlow: 0,
    nightDim: false,
    earL: 0,
    earR: 0,
    armL: 0,
    armR: 0,
  });

  previewPoseRef.current.yaw = yaw;
  previewPoseRef.current.pitch = pitch;

  useEffect(() => {
    return subscribeCustomPets(() => {
      setCustomPets(loadCustomPets());
    });
  }, []);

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
          onClick={() => {
            setYaw(22);
            setPitch(-5);
            const active = customPets.find((p) => p.id === activeCustomId) ?? null;
            setEditingExistingId(active?.id ?? null);
            setStudioDraft(active ?? { ...CUSTOM_PET_PRESETS[0], id: `${CUSTOM_PET_PRESETS[0].id}-${Math.floor(100 + Math.random() * 900)}` });
          }}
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

      {studioDraft && (
        <div className="cc-sub-panel" style={{ marginTop: 12 }}>
          <div className="cc-row-between" style={{ flexWrap: "wrap", gap: 6 }}>
            <strong style={{ fontSize: 12.5 }}>{t("3D-студия питомца")}</strong>
            <div style={{ display: "flex", flexWrap: "wrap", gap: 5 }}>
              {CUSTOM_PET_PRESETS.map((pr) => (
                <button
                  key={pr.id}
                  type="button"
                  className="cc-pill-btn"
                  onClick={() =>
                    setStudioDraft({
                      ...pr,
                      name: t(pr.name),
                      id: editingExistingId ?? `${pr.id}-${Math.floor(100 + Math.random() * 900)}`,
                    })
                  }
                >
                  {t(pr.name)}
                </button>
              ))}
            </div>
          </div>

          {/* Interactive 360° 3D Turntable Preview */}
          <div
            style={{
              display: "flex",
              flexDirection: "column",
              alignItems: "center",
              padding: "10px 8px 8px",
              marginTop: 8,
              borderRadius: 14,
              background: `radial-gradient(circle at 50% 45%, ${studioDraft.visor.eyeGlow}33, #0e1019 72%)`,
              border: "1px solid rgba(255,255,255,0.08)",
              cursor: "grab",
              userSelect: "none",
            }}
            onPointerDown={(e) => {
              (e.currentTarget as HTMLDivElement).setPointerCapture(e.pointerId);
              dragRef.current = { x: e.clientX, y: e.clientY, yaw, pitch };
            }}
            onPointerMove={(e) => {
              if (!dragRef.current) return;
              const dx = e.clientX - dragRef.current.x;
              const dy = e.clientY - dragRef.current.y;
              setYaw(dragRef.current.yaw + dx * 0.9);
              setPitch(Math.max(-25, Math.min(25, dragRef.current.pitch + dy * 0.25)));
            }}
            onPointerUp={() => {
              dragRef.current = null;
            }}
          >
            <Bot3DCanvas size={120} poseRef={previewPoseRef} customPetOverride={studioDraft} />
            <div style={{ display: "flex", gap: 5, marginTop: 4 }}>
              {CAMERA_ANGLES.map(([deg, label]) => (
                <button
                  key={deg}
                  type="button"
                  className="cc-pill-btn"
                  style={{ fontSize: 10.5, padding: "2px 8px" }}
                  onClick={(e) => {
                    e.stopPropagation();
                    setYaw(deg);
                    setPitch(deg === 22 ? -5 : 0);
                  }}
                >
                  {t(label)}
                </button>
              ))}
            </div>
          </div>

          <div className="cc-inline-field" style={{ marginTop: 10 }}>
            <input
              className="cc-input"
              value={studioDraft.name}
              onChange={(e) => setStudioDraft({ ...studioDraft, name: e.target.value })}
              placeholder={t("Название питомца")}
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
              <option value="classic">{t("Корпус: Обычный")}</option>
              <option value="round">{t("Корпус: Шар")}</option>
              <option value="tall">{t("Корпус: Вытянутый")}</option>
              <option value="chibi">{t("Корпус: Чиби")}</option>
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
              <option value="classic">{t("Ушки: Обычные")}</option>
              <option value="cat">{t("Ушки: Кошачьи")}</option>
              <option value="bunny">{t("Ушки: Кроличьи")}</option>
              <option value="fox">{t("Ушки: Лисьи")}</option>
              <option value="bear">{t("Ушки: Мишка")}</option>
              <option value="antenna">{t("Ушки: Антенны")}</option>
              <option value="headphones">{t("Наушники")}</option>
              <option value="horns">{t("Рожки")}</option>
              <option value="none">{t("Без ушек")}</option>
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
              <option value="none">{t("Аксессуар: Нет")}</option>
              <option value="halo">{t("Аксессуар: Нимб")}</option>
              <option value="crown">{t("Аксессуар: Корона")}</option>
              <option value="bow">{t("Аксессуар: Бантик")}</option>
              <option value="glasses">{t("Аксессуар: Очки")}</option>
              <option value="sprout">{t("Аксессуар: Росток")}</option>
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
              <option value="led">{t("Глаза: LED")}</option>
              <option value="cat">{t("Глаза: Кошачьи")}</option>
              <option value="dots">{t("Глаза: Точки")}</option>
              <option value="star">{t("Глаза: Звёзды")}</option>
            </select>
            <label className="cc-field-label" style={{ minWidth: 110 }}>
              {t(`Размер ${studioDraft.ears.scale.toFixed(2)}×`, `Size ${studioDraft.ears.scale.toFixed(2)}×`)}
              <input
                type="range"
                min={0.7}
                max={1.5}
                step={0.05}
                value={studioDraft.ears.scale}
                onChange={(e) =>
                  setStudioDraft({
                    ...studioDraft,
                    ears: { ...studioDraft.ears, scale: Number(e.target.value) },
                  })
                }
              />
            </label>
          </div>
          <div className="cc-row-between" style={{ flexWrap: "wrap", gap: 6 }}>
            <div style={{ display: "flex", gap: 5 }}>
              {FINISH_PRESETS.map((fin) => (
                <button
                  key={fin.title}
                  type="button"
                  className="cc-pill-btn"
                  style={{ fontSize: 11 }}
                  onClick={() =>
                    setStudioDraft({
                      ...studioDraft,
                      body: {
                        ...studioDraft.body,
                        metalness: fin.metal,
                        roughness: fin.rough,
                        opacity: fin.opacity,
                      },
                    })
                  }
                >
                  {t(fin.title)}
                </button>
              ))}
            </div>
            <label className="cc-field-label">
              <input
                type="checkbox"
                checked={studioDraft.visor.blush}
                onChange={(e) =>
                  setStudioDraft({ ...studioDraft, visor: { ...studioDraft.visor, blush: e.target.checked } })
                }
              />{" "}
              {t("Румянец")}
            </label>
          </div>
          <div className="cc-row-between" style={{ gap: 10, flexWrap: "wrap" }}>
            <label className="cc-field-label" style={{ flex: 1, minWidth: 110 }}>
              {t(`Металл ${Math.round(studioDraft.body.metalness * 100)}%`, `Metal ${Math.round(studioDraft.body.metalness * 100)}%`)}
              <input
                type="range"
                min={0}
                max={1}
                step={0.02}
                value={studioDraft.body.metalness}
                onChange={(e) =>
                  setStudioDraft({
                    ...studioDraft,
                    body: { ...studioDraft.body, metalness: Number(e.target.value) },
                  })
                }
              />
            </label>
            <label className="cc-field-label" style={{ flex: 1, minWidth: 110 }}>
              {t(`Матовость ${Math.round(studioDraft.body.roughness * 100)}%`, `Roughness ${Math.round(studioDraft.body.roughness * 100)}%`)}
              <input
                type="range"
                min={0.1}
                max={0.95}
                step={0.02}
                value={studioDraft.body.roughness}
                onChange={(e) =>
                  setStudioDraft({
                    ...studioDraft,
                    body: { ...studioDraft.body, roughness: Number(e.target.value) },
                  })
                }
              />
            </label>
            <label className="cc-field-label" style={{ flex: 1, minWidth: 110 }}>
              {t(`Плотность ${Math.round(studioDraft.body.opacity * 100)}%`, `Opacity ${Math.round(studioDraft.body.opacity * 100)}%`)}
              <input
                type="range"
                min={0.45}
                max={1}
                step={0.02}
                value={studioDraft.body.opacity}
                onChange={(e) =>
                  setStudioDraft({
                    ...studioDraft,
                    body: { ...studioDraft.body, opacity: Number(e.target.value) },
                  })
                }
              />
            </label>
          </div>
          <div className="cc-row-between" style={{ flexWrap: "wrap", gap: 8 }}>
            <label className="cc-field-label">
              {t("Корпус")}{" "}
              <input
                type="color"
                value={studioDraft.body.color}
                onChange={(e) =>
                  setStudioDraft({ ...studioDraft, body: { ...studioDraft.body, color: e.target.value } })
                }
              />
            </label>
            <label className="cc-field-label">
              {t("Акцент")}{" "}
              <input
                type="color"
                value={studioDraft.body.trimColor}
                onChange={(e) =>
                  setStudioDraft({ ...studioDraft, body: { ...studioDraft.body, trimColor: e.target.value } })
                }
              />
            </label>
            <label className="cc-field-label">
              {t("Глаза")}{" "}
              <input
                type="color"
                value={studioDraft.visor.eyeColor}
                onChange={(e) =>
                  setStudioDraft({
                    ...studioDraft,
                    visor: { ...studioDraft.visor, eyeColor: e.target.value },
                  })
                }
              />
            </label>
            <label className="cc-field-label">
              {t("Свечение")}{" "}
              <input
                type="color"
                value={studioDraft.visor.eyeGlow}
                onChange={(e) =>
                  setStudioDraft({
                    ...studioDraft,
                    visor: { ...studioDraft.visor, eyeGlow: e.target.value },
                  })
                }
              />
            </label>
          </div>
          <div className="cc-row-between">
            <button
              type="button"
              className="cc-pill-btn"
              onClick={() => {
                setStudioDraft(null);
                setEditingExistingId(null);
              }}
            >
              {t("Отмена")}
            </button>
            <button
              type="button"
              className="cc-cta-primary"
              onClick={() => {
                const toSave =
                  !editingExistingId && customPets.some((p) => p.id === studioDraft.id)
                    ? { ...studioDraft, id: `${studioDraft.id}-${Math.floor(100 + Math.random() * 900)}` }
                    : studioDraft;
                saveCustomPet(toSave, true);
                setStudioDraft(null);
                setEditingExistingId(null);
              }}
            >
              {t("Сохранить и применить")}
            </button>
          </div>
        </div>
      )}
    </section>
  );
};
