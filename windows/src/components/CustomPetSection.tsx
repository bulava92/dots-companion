import React, { useEffect, useRef, useState } from "react";
import {
  CUSTOM_PET_PRESETS,
  deleteCustomPet,
  getAiPetPrompt,
  getEffectiveAccessories,
  importCustomPetFromText,
  loadCustomPets,
  parseCustomPetFromText,
  saveCustomPet,
  selectCustomPet,
  subscribeCustomPets,
  type CustomAccessoryStyle,
  type CustomArmStyle,
  type CustomForeheadStyle,
  type CustomOutfitPin,
  type CustomOutfitStyle,
  type CustomPetSpec,
} from "../lib/customPets";
import { useUiLanguage } from "../lib/i18n";
import { generateRandomCustomPet } from "../lib/customPetRandomizer";
import { Bot3DCanvas } from "./Bot3DCanvas";
import { CustomPetPartsEditor } from "./CustomPetPartsEditor";
import type { Bot3DPose, VisorMood } from "../types/companion";

interface CustomPetSectionProps {
  activeCustomId: string | null;
}

const FINISH_PRESETS: {
  title: string;
  metal: number;
  rough: number;
  opacity: number;
  iridescence: number;
  clearcoat?: number;
  sheen: number;
  sheenColor?: string;
}[] = [
  { title: "Керамика", metal: 0.06, rough: 0.44, opacity: 1.0, iridescence: 0, clearcoat: 0.28, sheen: 0 },
  {
    title: "Перламутр",
    metal: 0.04,
    rough: 0.26,
    opacity: 1.0,
    iridescence: 0.88,
    clearcoat: 0.75,
    sheen: 0.45,
    sheenColor: "#e6d4ff",
  },
  { title: "Металл", metal: 0.78, rough: 0.24, opacity: 1.0, iridescence: 0, clearcoat: 0.4, sheen: 0 },
  { title: "Глянец", metal: 0.18, rough: 0.14, opacity: 1.0, iridescence: 0, clearcoat: 0.85, sheen: 0 },
  { title: "Стекло", metal: 0.14, rough: 0.16, opacity: 0.56, iridescence: 0, clearcoat: 0.92, sheen: 0 },
];

const ACCESSORY_CHIPS: { id: CustomAccessoryStyle; label: string }[] = [
  { id: "halo", label: "Нимб" },
  { id: "crown", label: "Корона" },
  { id: "tiara", label: "Тиара" },
  { id: "bow", label: "Бантик" },
  { id: "glasses", label: "Очки" },
  { id: "sprout", label: "Росток" },
  { id: "wings", label: "Крылья" },
];

const INNER_COLOR_EARS = new Set(["cat", "bunny", "fox", "bear"]);

const CAMERA_ANGLES: [number, string][] = [
  [0, "Спереди"],
  [22, "¾"],
  [88, "Сбоку"],
  [180, "Сзади"],
];

type PreviewMoodId = "neutral" | "happy" | "wink" | "heart" | "sleepy";

const PREVIEW_MOODS: { id: PreviewMoodId; label: string; mood: VisorMood }[] = [
  {
    id: "neutral",
    label: "Обычный",
    mood: { type: "neutral", blink: 0, lookX: 0.1, lookY: -0.04, sly: 0.25 },
  },
  { id: "happy", label: "Радость", mood: { type: "happy", amount: 1 } },
  { id: "wink", label: "Подмиг", mood: { type: "wink", amount: 1 } },
  { id: "heart", label: "Сердца", mood: { type: "heart", amount: 1 } },
  { id: "sleepy", label: "Сон", mood: { type: "sleepy", amount: 1 } },
];

export const CustomPetSection: React.FC<CustomPetSectionProps> = ({ activeCustomId }) => {
  const { t } = useUiLanguage();
  const [customPets, setCustomPets] = useState<CustomPetSpec[]>(() => loadCustomPets());
  const [promptCopied, setPromptCopied] = useState(false);
  const [petImportMsg, setPetImportMsg] = useState<string | null>(null);
  const [studioJsonMsg, setStudioJsonMsg] = useState<{ text: string; isError?: boolean } | null>(null);
  const [studioDraft, setStudioDraft] = useState<CustomPetSpec | null>(null);
  const [editingExistingId, setEditingExistingId] = useState<string | null>(null);
  const [yaw, setYaw] = useState(22);
  const [pitch, setPitch] = useState(-5);
  const [previewMoodId, setPreviewMoodId] = useState<PreviewMoodId>("neutral");
  const dragRef = useRef<{ x: number; y: number; yaw: number; pitch: number } | null>(null);
  const jsonMsgTimerRef = useRef<number | null>(null);

  const flashStudioJsonMsg = (text: string, isError = false) => {
    setStudioJsonMsg({ text, isError });
    if (jsonMsgTimerRef.current !== null) window.clearTimeout(jsonMsgTimerRef.current);
    jsonMsgTimerRef.current = window.setTimeout(() => {
      setStudioJsonMsg(null);
      jsonMsgTimerRef.current = null;
    }, 2400);
  };

  useEffect(() => {
    return () => {
      if (jsonMsgTimerRef.current !== null) window.clearTimeout(jsonMsgTimerRef.current);
    };
  }, []);

  const previewPoseRef = useRef<Bot3DPose>({
    mood: PREVIEW_MOODS[0].mood,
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
  const activePreviewMood = PREVIEW_MOODS.find((m) => m.id === previewMoodId) ?? PREVIEW_MOODS[0];
  previewPoseRef.current.mood = activePreviewMood.mood;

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
            setPreviewMoodId("neutral");
            setStudioJsonMsg(null);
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
              <button
                type="button"
                className="cc-pill-btn is-active"
                onClick={() => setStudioDraft(generateRandomCustomPet(editingExistingId))}
              >
                🎲 {t("Случайный")}
              </button>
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
            className="cps-preview-stage"
            style={{ "--cps-glow": studioDraft.visor.eyeGlow } as React.CSSProperties}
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
            <Bot3DCanvas size={220} poseRef={previewPoseRef} customPetOverride={studioDraft} />
            <div className="cps-preview-controls">
              {CAMERA_ANGLES.map(([deg, label]) => (
                <button
                  key={deg}
                  type="button"
                  className="cc-pill-btn cps-preview-pill"
                  onPointerDown={(e) => e.stopPropagation()}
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
            <div className="cps-preview-controls">
              {PREVIEW_MOODS.map((m) => (
                <button
                  key={m.id}
                  type="button"
                  className={`cc-pill-btn cps-preview-pill ${previewMoodId === m.id ? "is-accent" : ""}`}
                  onPointerDown={(e) => e.stopPropagation()}
                  onClick={(e) => {
                    e.stopPropagation();
                    setPreviewMoodId(m.id);
                    previewPoseRef.current.mood = m.mood;
                  }}
                >
                  {t(m.label)}
                </button>
              ))}
            </div>
          </div>

          <div className="cps-studio-json-bar">
            <button
              type="button"
              className="cc-pill-btn cps-preview-pill"
              onClick={() => {
                void navigator.clipboard
                  ?.writeText(JSON.stringify(studioDraft, null, 2))
                  .then(() => flashStudioJsonMsg(t("JSON скопирован!")))
                  .catch(() => flashStudioJsonMsg(t("Некорректный JSON"), true));
              }}
            >
              {t("Скопировать JSON")}
            </button>
            <button
              type="button"
              className="cc-pill-btn cps-preview-pill"
              onClick={() => {
                void navigator.clipboard
                  ?.readText()
                  .then((txt) => {
                    const parsed = parseCustomPetFromText(txt || "");
                    if (!parsed) {
                      flashStudioJsonMsg(t("Некорректный JSON"), true);
                      return;
                    }
                    setStudioDraft(parsed);
                    if (editingExistingId && parsed.id !== editingExistingId) {
                      setEditingExistingId(null);
                    }
                    flashStudioJsonMsg(t("JSON вставлен!"));
                  })
                  .catch(() => flashStudioJsonMsg(t("Некорректный JSON"), true));
              }}
            >
              {t("Вставить JSON")}
            </button>
            {studioJsonMsg && (
              <span className={`cps-studio-json-msg ${studioJsonMsg.isError ? "is-error" : ""}`}>
                {studioJsonMsg.text}
              </span>
            )}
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
              <option value="pearl">{t("Корпус: Жемчуг")}</option>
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
            <select
              className="cc-select"
              value={studioDraft.arms?.style ?? "classic"}
              onChange={(e) =>
                setStudioDraft({
                  ...studioDraft,
                  arms: { style: e.target.value as CustomArmStyle },
                })
              }
            >
              <option value="classic">{t("Ручки: Классика")}</option>
              <option value="glow_pods">{t("Ручки: Свето-поды")}</option>
              <option value="paws">{t("Ручки: Лапки")}</option>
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
          {/* Multi-accessory toggle chips */}
          <div className="cc-row-between" style={{ flexWrap: "wrap", gap: 5, marginTop: 6 }}>
            <span className="cc-field-label" style={{ marginRight: 2 }}>{t("Аксессуары")}:</span>
            <div style={{ display: "flex", flexWrap: "wrap", gap: 4, flex: 1 }}>
              {ACCESSORY_CHIPS.map((chip) => {
                const activeList = getEffectiveAccessories(studioDraft);
                const isOn = activeList.includes(chip.id);
                return (
                  <button
                    key={chip.id}
                    type="button"
                    className={`cc-pill-btn ${isOn ? "is-accent" : ""}`}
                    style={{ fontSize: 10.5, padding: "2px 8px" }}
                    onClick={() => {
                      const next = isOn ? activeList.filter((a) => a !== chip.id) : [...activeList, chip.id];
                      setStudioDraft({
                        ...studioDraft,
                        accessory: next[0] ?? "none",
                        accessories: next.length > 0 ? next : undefined,
                      });
                    }}
                  >
                    {t(chip.label)}
                  </button>
                );
              })}
            </div>
          </div>
          {/* Forehead & Outfit controls */}
          <div className="cc-inline-field" style={{ marginTop: 6 }}>
            <select
              className="cc-select"
              value={studioDraft.forehead?.style ?? "none"}
              onChange={(e) => {
                const style = e.target.value as CustomForeheadStyle;
                setStudioDraft({
                  ...studioDraft,
                  forehead:
                    style === "none"
                      ? undefined
                      : {
                          style,
                          color: studioDraft.forehead?.color ?? "#f0f3fa",
                          glow: studioDraft.forehead?.glow ?? false,
                        },
                });
              }}
            >
              <option value="none">{t("Лоб: Нет")}</option>
              <option value="crescent">{t("Лоб: Полумесяц")}</option>
              <option value="star">{t("Лоб: Звезда")}</option>
              <option value="gem">{t("Лоб: Кристалл")}</option>
              <option value="heart">{t("Лоб: Сердечко")}</option>
            </select>
            {studioDraft.forehead && studioDraft.forehead.style !== "none" && (
              <>
                <label className="cc-field-label">
                  <input
                    type="color"
                    value={studioDraft.forehead.color ?? "#f0f3fa"}
                    onChange={(e) =>
                      setStudioDraft({
                        ...studioDraft,
                        forehead: { ...studioDraft.forehead!, color: e.target.value },
                      })
                    }
                  />
                </label>
                <label className="cc-field-label">
                  <input
                    type="checkbox"
                    checked={Boolean(studioDraft.forehead.glow)}
                    onChange={(e) =>
                      setStudioDraft({
                        ...studioDraft,
                        forehead: { ...studioDraft.forehead!, glow: e.target.checked },
                      })
                    }
                  />{" "}
                  {t("Светится")}
                </label>
              </>
            )}
          </div>
          <div className="cc-inline-field" style={{ marginTop: 6 }}>
            <select
              className="cc-select"
              value={studioDraft.outfit?.style ?? "none"}
              onChange={(e) => {
                const style = e.target.value as CustomOutfitStyle;
                setStudioDraft({
                  ...studioDraft,
                  outfit:
                    style === "none"
                      ? undefined
                      : {
                          style,
                          color: studioDraft.outfit?.color ?? "#c299e6",
                          accentColor: studioDraft.outfit?.accentColor ?? "#f0f3fa",
                          opacity: studioDraft.outfit?.opacity ?? 0.82,
                          pin: studioDraft.outfit?.pin ?? "star",
                        },
                });
              }}
            >
              <option value="none">{t("Наряд: Нет")}</option>
              <option value="chiffon_scarf">{t("Наряд: Шифоновый шарф")}</option>
              <option value="bow_tie">{t("Наряд: Бабочка")}</option>
              <option value="collar">{t("Наряд: Ошейник")}</option>
              <option value="brooch">{t("Наряд: Брошь")}</option>
            </select>
            {studioDraft.outfit && studioDraft.outfit.style !== "none" && (
              <>
                <label className="cc-field-label">
                  <input
                    type="color"
                    value={studioDraft.outfit.color ?? "#c299e6"}
                    onChange={(e) =>
                      setStudioDraft({
                        ...studioDraft,
                        outfit: { ...studioDraft.outfit!, color: e.target.value },
                      })
                    }
                  />
                </label>
                <select
                  className="cc-select"
                  value={studioDraft.outfit.pin ?? "none"}
                  onChange={(e) =>
                    setStudioDraft({
                      ...studioDraft,
                      outfit: { ...studioDraft.outfit!, pin: e.target.value as CustomOutfitPin },
                    })
                  }
                >
                  <option value="none">{t("Брошка: Нет")}</option>
                  <option value="star">{t("Брошка: Звезда")}</option>
                  <option value="heart">{t("Брошка: Сердце")}</option>
                  <option value="moon">{t("Брошка: Луна")}</option>
                </select>
              </>
            )}
          </div>
          <CustomPetPartsEditor
            parts={studioDraft.parts ?? []}
            onChange={(nextParts) =>
              setStudioDraft({
                ...studioDraft,
                parts: nextParts.length > 0 ? nextParts : undefined,
              })
            }
          />
          <div className="cc-row-between" style={{ flexWrap: "wrap", gap: 6, marginTop: 6 }}>
            <div style={{ display: "flex", flexWrap: "wrap", gap: 5 }}>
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
                        iridescence: fin.iridescence,
                        clearcoat: fin.clearcoat,
                        sheen: fin.sheen,
                        sheenColor: fin.sheenColor,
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
          <div className="cc-row-between" style={{ gap: 10, flexWrap: "wrap" }}>
            <label className="cc-field-label" style={{ flex: 1, minWidth: 110 }}>
              {t(
                `Перелив ${Math.round((studioDraft.body.iridescence ?? 0) * 100)}%`,
                `Iridescence ${Math.round((studioDraft.body.iridescence ?? 0) * 100)}%`
              )}
              <input
                type="range"
                min={0}
                max={1}
                step={0.02}
                value={studioDraft.body.iridescence ?? 0}
                onChange={(e) =>
                  setStudioDraft({
                    ...studioDraft,
                    body: { ...studioDraft.body, iridescence: Number(e.target.value) },
                  })
                }
              />
            </label>
            <label className="cc-field-label" style={{ flex: 1, minWidth: 110 }}>
              {t(
                `Лак ${Math.round((studioDraft.body.clearcoat ?? 0.28) * 100)}%`,
                `Clearcoat ${Math.round((studioDraft.body.clearcoat ?? 0.28) * 100)}%`
              )}
              <input
                type="range"
                min={0}
                max={1}
                step={0.02}
                value={studioDraft.body.clearcoat ?? 0.28}
                onChange={(e) =>
                  setStudioDraft({
                    ...studioDraft,
                    body: { ...studioDraft.body, clearcoat: Number(e.target.value) },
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
            {INNER_COLOR_EARS.has(studioDraft.ears.style) && (
              <label className="cc-field-label">
                {t("Внутри ушек")}{" "}
                <input
                  type="color"
                  value={studioDraft.ears.innerColor ?? studioDraft.body.trimColor}
                  onChange={(e) =>
                    setStudioDraft({
                      ...studioDraft,
                      ears: { ...studioDraft.ears, innerColor: e.target.value },
                    })
                  }
                />
              </label>
            )}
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
