import React, { useEffect, useRef, useState } from "react";
import {
  CUSTOM_PET_PRESETS,
  getEffectiveAccessories,
  parseCustomPetFromText,
  type CustomAccessoryStyle,
  type CustomArmStyle,
  type CustomBodyShape,
  type CustomEarStyle,
  type CustomEyeStyle,
  type CustomForeheadStyle,
  type CustomOutfitPin,
  type CustomOutfitStyle,
  type CustomPetSpec,
} from "../lib/customPets";
import { generateRandomCustomPet } from "../lib/customPetRandomizer";
import { useUiLanguage } from "../lib/i18n";
import { Bot3DCanvas } from "./Bot3DCanvas";
import { CustomPetPartsEditor } from "./CustomPetPartsEditor";
import { HdrWarningBadge, useHdrConfirm } from "./HdrWarningBadge";
import { SwitchRow } from "./SwitchRow";
import type { Bot3DPose, VisorMood } from "../types/companion";

type StudioTab = "form" | "material" | "eyes" | "parts";
type PreviewMoodId = "neutral" | "happy" | "wink" | "heart" | "sleepy";

interface PetStudioModalProps {
  initialPet: CustomPetSpec | null;
  existingIds: Set<string>;
  onSave: (spec: CustomPetSpec) => void;
  onClose: () => void;
}

const STUDIO_TABS: { id: StudioTab; ru: string; en: string }[] = [
  { id: "form", ru: "Силуэт", en: "Silhouette" },
  { id: "material", ru: "Материал", en: "Material" },
  { id: "eyes", ru: "Глаза", en: "Eyes" },
  { id: "parts", ru: "Детали", en: "Parts" },
];

const BODY_SHAPES: { id: CustomBodyShape; ru: string; en: string }[] = [
  { id: "classic", ru: "Обычный", en: "Classic" },
  { id: "round", ru: "Шар", en: "Round" },
  { id: "tall", ru: "Вытянутый", en: "Tall" },
  { id: "chibi", ru: "Чиби", en: "Chibi" },
  { id: "pearl", ru: "Жемчуг", en: "Pearl" },
];

const EAR_STYLES: { id: CustomEarStyle; ru: string; en: string }[] = [
  { id: "classic", ru: "Обычные", en: "Classic" },
  { id: "cat", ru: "Кошачьи", en: "Cat" },
  { id: "bunny", ru: "Кроличьи", en: "Bunny" },
  { id: "fox", ru: "Лисьи", en: "Fox" },
  { id: "bear", ru: "Мишка", en: "Bear" },
  { id: "antenna", ru: "Антенны", en: "Antenna" },
  { id: "headphones", ru: "Наушники", en: "Headphones" },
  { id: "horns", ru: "Рожки", en: "Horns" },
  { id: "none", ru: "Без ушек", en: "No ears" },
];

const INNER_COLOR_EARS = new Set<CustomEarStyle>(["cat", "bunny", "fox", "bear"]);

const FOREHEAD_STYLES: { id: CustomForeheadStyle; ru: string; en: string }[] = [
  { id: "none", ru: "Нет", en: "None" },
  { id: "crescent", ru: "Полумесяц", en: "Crescent" },
  { id: "star", ru: "Звезда", en: "Star" },
  { id: "gem", ru: "Кристалл", en: "Gem" },
  { id: "heart", ru: "Сердечко", en: "Heart" },
];

const OUTFIT_STYLES: { id: CustomOutfitStyle; ru: string; en: string }[] = [
  { id: "none", ru: "Нет", en: "None" },
  { id: "chiffon_scarf", ru: "Шифоновый шарф", en: "Chiffon scarf" },
  { id: "bow_tie", ru: "Бабочка", en: "Bow tie" },
  { id: "collar", ru: "Ошейник", en: "Collar" },
  { id: "brooch", ru: "Брошь", en: "Brooch" },
];

const OUTFIT_PINS: { id: CustomOutfitPin; ru: string; en: string }[] = [
  { id: "none", ru: "Нет", en: "None" },
  { id: "star", ru: "Звезда", en: "Star" },
  { id: "heart", ru: "Сердце", en: "Heart" },
  { id: "moon", ru: "Луна", en: "Moon" },
];

const ARM_STYLES: { id: CustomArmStyle; ru: string; en: string }[] = [
  { id: "classic", ru: "Классика", en: "Classic" },
  { id: "glow_pods", ru: "Свето-поды", en: "Glow pods" },
  { id: "paws", ru: "Лапки", en: "Paws" },
];

const ACCESSORY_CHIPS: { id: CustomAccessoryStyle; ru: string; en: string }[] = [
  { id: "halo", ru: "Нимб", en: "Halo" },
  { id: "crown", ru: "Корона", en: "Crown" },
  { id: "tiara", ru: "Тиара", en: "Tiara" },
  { id: "bow", ru: "Бантик", en: "Bow" },
  { id: "glasses", ru: "Очки", en: "Glasses" },
  { id: "sprout", ru: "Росток", en: "Sprout" },
  { id: "wings", ru: "Крылья", en: "Wings" },
];

const EYE_STYLES: { id: CustomEyeStyle; ru: string; en: string }[] = [
  { id: "led", ru: "LED", en: "LED" },
  { id: "cat", ru: "Кошачьи", en: "Cat" },
  { id: "dots", ru: "Точки", en: "Dots" },
  { id: "star", ru: "Звёзды", en: "Stars" },
];

const COLOR_SWATCHES = [
  { ru: "Кибер", en: "Cyber", body: "#191726", trim: "#ff4fd8", eye: "#ff85eb", glow: "#ff2ec4" },
  { ru: "Сакура", en: "Sakura", body: "#f2dfe8", trim: "#ff8ab8", eye: "#ff9ed0", glow: "#ff5ca8" },
  { ru: "Лёд", en: "Ice", body: "#121b2b", trim: "#6be5ff", eye: "#9ef6ff", glow: "#38d9ff" },
  { ru: "Мята", en: "Mint", body: "#11191d", trim: "#42f5c5", eye: "#75ffe0", glow: "#1be8b8" },
  { ru: "Золото", en: "Gold", body: "#221b16", trim: "#f7c459", eye: "#ffe08a", glow: "#ffaa22" },
  { ru: "Индиго", en: "Indigo", body: "#181529", trim: "#9d7aff", eye: "#c8b3ff", glow: "#7b4dff" },
];

const FINISH_PRESETS = [
  { title: "Перламутр", en: "Pearl", metal: 0.04, rough: 0.26, opacity: 1.0, iridescence: 0.88, clearcoat: 0.75, sheen: 0.45, sheenColor: "#e6d4ff" },
  { title: "Керамика", en: "Ceramic", metal: 0.06, rough: 0.44, opacity: 1.0, iridescence: 0, clearcoat: 0.28, sheen: 0 },
  { title: "Металл", en: "Metal", metal: 0.78, rough: 0.24, opacity: 1.0, iridescence: 0, clearcoat: 0.4, sheen: 0 },
  { title: "Глянец", en: "Gloss", metal: 0.18, rough: 0.14, opacity: 1.0, iridescence: 0, clearcoat: 0.85, sheen: 0 },
  { title: "Стекло", en: "Glass", metal: 0.14, rough: 0.16, opacity: 0.56, iridescence: 0, clearcoat: 0.92, sheen: 0 },
];

const CAMERA_ANGLES: [number, string, string][] = [
  [0, "Спереди", "Front"],
  [22, "¾", "¾"],
  [88, "Сбоку", "Side"],
  [180, "Сзади", "Back"],
];

const PREVIEW_MOODS: { id: PreviewMoodId; ru: string; en: string; mood: VisorMood }[] = [
  { id: "neutral", ru: "Обычный", en: "Normal", mood: { type: "neutral", blink: 0, lookX: 0.1, lookY: -0.04, sly: 0.25 } },
  { id: "happy", ru: "Радость", en: "Happy", mood: { type: "happy", amount: 1 } },
  { id: "wink", ru: "Подмиг", en: "Wink", mood: { type: "wink", amount: 1 } },
  { id: "heart", ru: "Сердца", en: "Hearts", mood: { type: "heart", amount: 1 } },
  { id: "sleepy", ru: "Сон", en: "Sleep", mood: { type: "sleepy", amount: 1 } },
];

export const PetStudioModal: React.FC<PetStudioModalProps> = ({
  initialPet,
  existingIds,
  onSave,
  onClose,
}) => {
  const { t } = useUiLanguage();
  const { confirmHdrEnable, hdrConfirmDialog } = useHdrConfirm();
  const base = initialPet ?? CUSTOM_PET_PRESETS[0];
  const isEditingExisting = Boolean(initialPet && existingIds.has(initialPet.id));
  const [editingExistingId, setEditingExistingId] = useState<string | null>(
    isEditingExisting ? base.id : null
  );
  const [draft, setDraft] = useState<CustomPetSpec>(() =>
    isEditingExisting
      ? structuredClone(base)
      : { ...structuredClone(base), id: `${base.id}-${Math.floor(100 + Math.random() * 900)}` }
  );
  const [activeTab, setActiveTab] = useState<StudioTab>("form");
  const [yaw, setYaw] = useState(22);
  const [pitch, setPitch] = useState(-5);
  const [previewMoodId, setPreviewMoodId] = useState<PreviewMoodId>("neutral");
  const [jsonMsg, setJsonMsg] = useState<{ text: string; isError?: boolean } | null>(null);
  const dragRef = useRef<{ x: number; y: number; yaw: number; pitch: number } | null>(null);
  const jsonTimerRef = useRef<number | null>(null);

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
  previewPoseRef.current.mood =
    (PREVIEW_MOODS.find((m) => m.id === previewMoodId) ?? PREVIEW_MOODS[0]).mood;

  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
    };
    window.addEventListener("keydown", onKeyDown);
    return () => {
      window.removeEventListener("keydown", onKeyDown);
      if (jsonTimerRef.current !== null) window.clearTimeout(jsonTimerRef.current);
    };
  }, [onClose]);

  const flashJsonMsg = (text: string, isError = false) => {
    setJsonMsg({ text, isError });
    if (jsonTimerRef.current !== null) window.clearTimeout(jsonTimerRef.current);
    jsonTimerRef.current = window.setTimeout(() => {
      setJsonMsg(null);
      jsonTimerRef.current = null;
    }, 2400);
  };

  const handleSave = () => {
    const toSave =
      !editingExistingId && existingIds.has(draft.id)
        ? { ...draft, id: `${draft.id}-${Math.floor(100 + Math.random() * 900)}` }
        : draft;
    onSave(toSave);
  };

  const activeAccessories = getEffectiveAccessories(draft);
  const partsCount = draft.parts?.length ?? 0;

  return (
    <div
      className="cps-modal-backdrop"
      role="dialog"
      aria-modal="true"
      aria-label={t("Студия питомца", "Pet Studio")}
      onClick={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
    >
      <div
        className="cps-modal"
        style={{ "--cps-glow": draft.visor.eyeGlow } as React.CSSProperties}
      >
        {/* Top bar */}
        <div className="cps-modal-head">
          <div className="cps-modal-title-wrap">
            <div className="cps-modal-title-row">
              <h2 className="cps-modal-title">{t("Студия питомца", "Pet Studio")}</h2>
              {partsCount > 0 && (
                <span className="cps-modal-badge">
                  {t(`3D-детали: ${partsCount}`, `3D parts: ${partsCount}`)}
                </span>
              )}
            </div>
            <p className="cps-modal-sub">
              {t("Потяни 3D-модель, чтобы покрутить со всех сторон", "Drag the 3D model to rotate")}
            </p>
          </div>
          <div className="cps-modal-head-actions">
            <button
              type="button"
              className="cc-pill-btn is-accent"
              onClick={() => setDraft(generateRandomCustomPet(editingExistingId))}
            >
              🎲 {t("Случайный")}
            </button>
            <button type="button" className="cc-pill-btn" onClick={onClose}>
              {t("Закрыть", "Close")}
            </button>
          </div>
        </div>

        {/* 2-column body */}
        <div className="cps-modal-body">
          {/* Left column: Turntable + Moods + Name + Presets */}
          <div className="cps-modal-left">
            <div
              className="cps-preview-stage cps-preview-stage--modal"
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
              onDoubleClick={() => {
                setYaw(22);
                setPitch(-5);
              }}
            >
              <Bot3DCanvas size={184} poseRef={previewPoseRef} customPetOverride={draft} />
              <div className="cps-preview-controls">
                {CAMERA_ANGLES.map(([deg, ru, en]) => {
                  const normYaw = ((yaw % 360) + 360) % 360;
                  const active = Math.abs(normYaw - deg) < 12;
                  return (
                    <button
                      key={deg}
                      type="button"
                      className={`cc-pill-btn cps-preview-pill ${active ? "is-accent" : ""}`}
                      onPointerDown={(e) => e.stopPropagation()}
                      onClick={(e) => {
                        e.stopPropagation();
                        setYaw(deg);
                        setPitch(deg === 22 ? -5 : 0);
                      }}
                    >
                      {t(ru, en)}
                    </button>
                  );
                })}
              </div>
            </div>

            <div className="cps-mood-bar">
              {PREVIEW_MOODS.map((m) => (
                <button
                  key={m.id}
                  type="button"
                  className={`cps-mood-btn ${previewMoodId === m.id ? "is-active" : ""}`}
                  onClick={() => {
                    setPreviewMoodId(m.id);
                    previewPoseRef.current.mood = m.mood;
                  }}
                >
                  {t(m.ru, m.en)}
                </button>
              ))}
            </div>

            <input
              className="cc-input"
              value={draft.name}
              onChange={(e) => setDraft({ ...draft, name: e.target.value })}
              placeholder={t("Название питомца")}
            />

            <div className="cps-presets-block">
              <div className="cps-section-mini-label">{t("Готовые образы", "Presets")}</div>
              <div className="cps-presets-grid">
                {CUSTOM_PET_PRESETS.map((pr) => (
                  <button
                    key={pr.id}
                    type="button"
                    className="cps-preset-chip"
                    onClick={() =>
                      setDraft({
                        ...structuredClone(pr),
                        name: t(pr.name),
                        id: editingExistingId ?? `${pr.id}-${Math.floor(100 + Math.random() * 900)}`,
                      })
                    }
                  >
                    <span
                      className="cps-preset-dot"
                      style={{
                        background: pr.body.color,
                        borderColor: pr.body.trimColor,
                      }}
                    />
                    <span className="cps-preset-name">{t(pr.name)}</span>
                  </button>
                ))}
              </div>
            </div>
          </div>

          {/* Right column: Tabbed controls */}
          <div className="cps-modal-right">
            <div className="cps-tabs-bar">
              <div className="cc-segmented">
                {STUDIO_TABS.map((tab) => (
                  <button
                    key={tab.id}
                    type="button"
                    className={`cc-seg-btn ${activeTab === tab.id ? "is-active" : ""}`}
                    onClick={() => setActiveTab(tab.id)}
                  >
                    {t(tab.ru, tab.en)}
                  </button>
                ))}
              </div>
            </div>

            <div className="cps-modal-scroll">
              {activeTab === "form" && (
                <div className="cps-tab-stack">
                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("Форма корпуса", "Body shape")}</div>
                    <div className="cps-pill-grid-3">
                      {BODY_SHAPES.map((sh) => (
                        <button
                          key={sh.id}
                          type="button"
                          className={`cc-pill-btn ${draft.body.shape === sh.id ? "is-accent" : ""}`}
                          onClick={() =>
                            setDraft({ ...draft, body: { ...draft.body, shape: sh.id } })
                          }
                        >
                          {t(sh.ru, sh.en)}
                        </button>
                      ))}
                    </div>
                  </div>

                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("Ушки и детали головы", "Ears & head")}</div>
                    <div className="cps-pill-grid-3">
                      {EAR_STYLES.map((st) => (
                        <button
                          key={st.id}
                          type="button"
                          className={`cc-pill-btn ${draft.ears.style === st.id ? "is-accent" : ""}`}
                          onClick={() =>
                            setDraft({ ...draft, ears: { ...draft.ears, style: st.id } })
                          }
                        >
                          {t(st.ru, st.en)}
                        </button>
                      ))}
                    </div>
                    {draft.ears.style !== "none" && (
                      <div className="cps-slider-row">
                        <span className="cps-slider-lbl">{t("Размер", "Size")}</span>
                        <input
                          type="range"
                          min={0.7}
                          max={1.5}
                          step={0.05}
                          value={draft.ears.scale}
                          onChange={(e) =>
                            setDraft({
                              ...draft,
                              ears: { ...draft.ears, scale: Number(e.target.value) },
                            })
                          }
                        />
                        <span className="cps-slider-val">{draft.ears.scale.toFixed(2)}×</span>
                      </div>
                    )}
                    {INNER_COLOR_EARS.has(draft.ears.style) && (
                      <div className="cps-inline-row">
                        <label className="cps-insp-check">
                          <input
                            type="checkbox"
                            checked={Boolean(draft.ears.innerColor)}
                            onChange={(e) =>
                              setDraft({
                                ...draft,
                                ears: {
                                  ...draft.ears,
                                  innerColor: e.target.checked ? draft.body.trimColor : undefined,
                                },
                              })
                            }
                          />
                          <span>{t("Цвет внутри ушек", "Inner ear color")}</span>
                        </label>
                        {draft.ears.innerColor && (
                          <input
                            type="color"
                            value={draft.ears.innerColor}
                            onChange={(e) =>
                              setDraft({
                                ...draft,
                                ears: { ...draft.ears, innerColor: e.target.value },
                              })
                            }
                          />
                        )}
                      </div>
                    )}
                  </div>

                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("Знак на лбу", "Forehead mark")}</div>
                    <div className="cps-pill-grid-3">
                      {FOREHEAD_STYLES.map((st) => {
                        const current = draft.forehead?.style ?? "none";
                        return (
                          <button
                            key={st.id}
                            type="button"
                            className={`cc-pill-btn ${current === st.id ? "is-accent" : ""}`}
                            onClick={() =>
                              setDraft({
                                ...draft,
                                forehead:
                                  st.id === "none"
                                    ? undefined
                                    : {
                                        style: st.id,
                                        color: draft.forehead?.color ?? "#f0f3fa",
                                        glow: draft.forehead?.glow ?? false,
                                      },
                              })
                            }
                          >
                            {t(st.ru, st.en)}
                          </button>
                        );
                      })}
                    </div>
                    {draft.forehead && draft.forehead.style !== "none" && (
                      <div className="cps-inline-row">
                        <label className="cps-color-label">
                          <span>{t("Цвет знака", "Mark color")}</span>
                          <input
                            type="color"
                            value={draft.forehead.color ?? "#f0f3fa"}
                            onChange={(e) =>
                              setDraft({
                                ...draft,
                                forehead: { ...draft.forehead!, color: e.target.value },
                              })
                            }
                          />
                        </label>
                        <label className="cps-insp-check">
                          <input
                            type="checkbox"
                            checked={Boolean(draft.forehead.glow)}
                            onChange={(e) =>
                              setDraft({
                                ...draft,
                                forehead: { ...draft.forehead!, glow: e.target.checked },
                              })
                            }
                          />
                          <span>{t("Светится", "Glow")}</span>
                        </label>
                      </div>
                    )}
                  </div>

                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("Наряд и шарф", "Outfit & scarf")}</div>
                    <div className="cps-pill-grid-3">
                      {OUTFIT_STYLES.map((st) => {
                        const current = draft.outfit?.style ?? "none";
                        return (
                          <button
                            key={st.id}
                            type="button"
                            className={`cc-pill-btn ${current === st.id ? "is-accent" : ""}`}
                            onClick={() =>
                              setDraft({
                                ...draft,
                                outfit:
                                  st.id === "none"
                                    ? undefined
                                    : {
                                        style: st.id,
                                        color: draft.outfit?.color ?? "#c299e6",
                                        accentColor: draft.outfit?.accentColor ?? "#f0f3fa",
                                        opacity: draft.outfit?.opacity ?? 0.85,
                                        pin: draft.outfit?.pin ?? "star",
                                      },
                              })
                            }
                          >
                            {t(st.ru, st.en)}
                          </button>
                        );
                      })}
                    </div>
                    {draft.outfit && draft.outfit.style !== "none" && (
                      <>
                        <div className="cps-inline-row">
                          <label className="cps-color-label">
                            <span>{t("Цвет ткани", "Fabric")}</span>
                            <input
                              type="color"
                              value={draft.outfit.color ?? "#c299e6"}
                              onChange={(e) =>
                                setDraft({
                                  ...draft,
                                  outfit: { ...draft.outfit!, color: e.target.value },
                                })
                              }
                            />
                          </label>
                          <label className="cps-color-label">
                            <span>{t("Декор / брошь", "Accent")}</span>
                            <input
                              type="color"
                              value={draft.outfit.accentColor ?? "#f0f3fa"}
                              onChange={(e) =>
                                setDraft({
                                  ...draft,
                                  outfit: { ...draft.outfit!, accentColor: e.target.value },
                                })
                              }
                            />
                          </label>
                        </div>
                        <div className="cps-slider-row">
                          <span className="cps-slider-lbl">{t("Плотность", "Opacity")}</span>
                          <input
                            type="range"
                            min={0.2}
                            max={1.0}
                            step={0.05}
                            value={draft.outfit.opacity ?? 0.85}
                            onChange={(e) =>
                              setDraft({
                                ...draft,
                                outfit: { ...draft.outfit!, opacity: Number(e.target.value) },
                              })
                            }
                          />
                          <span className="cps-slider-val">
                            {Math.round((draft.outfit.opacity ?? 0.85) * 100)}%
                          </span>
                        </div>
                        <div className="cps-section-mini-label">{t("Значок / пин", "Pin")}</div>
                        <div className="cps-pill-grid-4">
                          {OUTFIT_PINS.map((pin) => (
                            <button
                              key={pin.id}
                              type="button"
                              className={`cc-pill-btn ${(draft.outfit?.pin ?? "none") === pin.id ? "is-accent" : ""}`}
                              onClick={() =>
                                setDraft({
                                  ...draft,
                                  outfit: { ...draft.outfit!, pin: pin.id },
                                })
                              }
                            >
                              {t(pin.ru, pin.en)}
                            </button>
                          ))}
                        </div>
                      </>
                    )}
                  </div>

                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("Ручки", "Arms")}</div>
                    <div className="cps-pill-grid-3">
                      {ARM_STYLES.map((st) => (
                        <button
                          key={st.id}
                          type="button"
                          className={`cc-pill-btn ${(draft.arms?.style ?? "classic") === st.id ? "is-accent" : ""}`}
                          onClick={() => setDraft({ ...draft, arms: { style: st.id } })}
                        >
                          {t(st.ru, st.en)}
                        </button>
                      ))}
                    </div>
                  </div>

                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("Аксессуары", "Accessories")}</div>
                    <div className="cps-pill-grid-3">
                      {ACCESSORY_CHIPS.map((chip) => {
                        const isOn = activeAccessories.includes(chip.id);
                        return (
                          <button
                            key={chip.id}
                            type="button"
                            className={`cc-pill-btn ${isOn ? "is-accent" : ""}`}
                            onClick={() => {
                              const next = isOn
                                ? activeAccessories.filter((a) => a !== chip.id)
                                : [...activeAccessories, chip.id];
                              setDraft({
                                ...draft,
                                accessory: next[0] ?? "none",
                                accessories: next.length > 0 ? next : undefined,
                              });
                            }}
                          >
                            {t(chip.ru, chip.en)}
                          </button>
                        );
                      })}
                    </div>
                  </div>
                </div>
              )}

              {activeTab === "material" && (
                <div className="cps-tab-stack">
                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("Готовые палитры", "Color palettes")}</div>
                    <div className="cps-pill-grid-3">
                      {COLOR_SWATCHES.map((sw) => (
                        <button
                          key={sw.ru}
                          type="button"
                          className="cps-preset-chip"
                          onClick={() =>
                            setDraft({
                              ...draft,
                              body: { ...draft.body, color: sw.body, trimColor: sw.trim },
                              visor: { ...draft.visor, eyeColor: sw.eye, eyeGlow: sw.glow },
                            })
                          }
                        >
                          <span
                            className="cps-preset-dot"
                            style={{ background: sw.body, borderColor: sw.trim }}
                          />
                          <span className="cps-preset-name">{t(sw.ru, sw.en)}</span>
                        </button>
                      ))}
                    </div>
                  </div>

                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("Точные цвета", "Custom colors")}</div>
                    <div className="cps-color-grid-2">
                      <label className="cps-color-label">
                        <span>{t("Корпус", "Body")}</span>
                        <input
                          type="color"
                          value={draft.body.color}
                          onChange={(e) =>
                            setDraft({ ...draft, body: { ...draft.body, color: e.target.value } })
                          }
                        />
                      </label>
                      <label className="cps-color-label">
                        <span>{t("Акцент / ободок", "Trim")}</span>
                        <input
                          type="color"
                          value={draft.body.trimColor}
                          onChange={(e) =>
                            setDraft({ ...draft, body: { ...draft.body, trimColor: e.target.value } })
                          }
                        />
                      </label>
                      <label className="cps-color-label">
                        <span>{t("Глаза", "Eyes")}</span>
                        <input
                          type="color"
                          value={draft.visor.eyeColor}
                          onChange={(e) =>
                            setDraft({ ...draft, visor: { ...draft.visor, eyeColor: e.target.value } })
                          }
                        />
                      </label>
                      <label className="cps-color-label">
                        <span>{t("Свечение", "Glow")}</span>
                        <input
                          type="color"
                          value={draft.visor.eyeGlow}
                          onChange={(e) =>
                            setDraft({ ...draft, visor: { ...draft.visor, eyeGlow: e.target.value } })
                          }
                        />
                      </label>
                    </div>
                  </div>

                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("Фактура PBR", "PBR finish")}</div>
                    <div className="cps-pill-grid-3">
                      {FINISH_PRESETS.map((fin) => (
                        <button
                          key={fin.title}
                          type="button"
                          className="cc-pill-btn"
                          onClick={() =>
                            setDraft({
                              ...draft,
                              body: {
                                ...draft.body,
                                metalness: fin.metal,
                                roughness: fin.rough,
                                opacity: fin.opacity,
                                iridescence: fin.iridescence,
                                clearcoat: fin.clearcoat,
                                sheen: fin.sheen,
                                sheenColor: fin.sheenColor ?? draft.body.sheenColor,
                              },
                            })
                          }
                        >
                          {t(fin.title, fin.en)}
                        </button>
                      ))}
                    </div>

                    <div className="cps-slider-row">
                      <span className="cps-slider-lbl">{t("Металл", "Metal")}</span>
                      <input
                        type="range"
                        min={0}
                        max={1}
                        step={0.02}
                        value={draft.body.metalness}
                        onChange={(e) =>
                          setDraft({ ...draft, body: { ...draft.body, metalness: Number(e.target.value) } })
                        }
                      />
                      <span className="cps-slider-val">{Math.round(draft.body.metalness * 100)}%</span>
                    </div>
                    <div className="cps-slider-row">
                      <span className="cps-slider-lbl">{t("Матовость", "Roughness")}</span>
                      <input
                        type="range"
                        min={0.1}
                        max={0.95}
                        step={0.02}
                        value={draft.body.roughness}
                        onChange={(e) =>
                          setDraft({ ...draft, body: { ...draft.body, roughness: Number(e.target.value) } })
                        }
                      />
                      <span className="cps-slider-val">{Math.round(draft.body.roughness * 100)}%</span>
                    </div>
                    <div className="cps-slider-row">
                      <span className="cps-slider-lbl">{t("Плотность", "Opacity")}</span>
                      <input
                        type="range"
                        min={0.45}
                        max={1}
                        step={0.02}
                        value={draft.body.opacity}
                        onChange={(e) =>
                          setDraft({ ...draft, body: { ...draft.body, opacity: Number(e.target.value) } })
                        }
                      />
                      <span className="cps-slider-val">{Math.round(draft.body.opacity * 100)}%</span>
                    </div>
                    <div className="cps-slider-row">
                      <span className="cps-slider-lbl">{t("Перелив", "Iridescence")}</span>
                      <input
                        type="range"
                        min={0}
                        max={1}
                        step={0.02}
                        value={draft.body.iridescence ?? 0}
                        onChange={(e) =>
                          setDraft({
                            ...draft,
                            body: { ...draft.body, iridescence: Number(e.target.value) },
                          })
                        }
                      />
                      <span className="cps-slider-val">
                        {Math.round((draft.body.iridescence ?? 0) * 100)}%
                      </span>
                    </div>
                    <div className="cps-slider-row">
                      <span className="cps-slider-lbl">{t("Лак", "Clearcoat")}</span>
                      <input
                        type="range"
                        min={0}
                        max={1}
                        step={0.02}
                        value={draft.body.clearcoat ?? 0.28}
                        onChange={(e) =>
                          setDraft({
                            ...draft,
                            body: { ...draft.body, clearcoat: Number(e.target.value) },
                          })
                        }
                      />
                      <span className="cps-slider-val">
                        {Math.round((draft.body.clearcoat ?? 0.28) * 100)}%
                      </span>
                    </div>
                    <div className="cps-slider-row">
                      <span className="cps-slider-lbl">{t("Отлив", "Sheen")}</span>
                      <input
                        type="range"
                        min={0}
                        max={1}
                        step={0.02}
                        value={draft.body.sheen ?? 0}
                        onChange={(e) =>
                          setDraft({
                            ...draft,
                            body: { ...draft.body, sheen: Number(e.target.value) },
                          })
                        }
                      />
                      <span className="cps-slider-val">{Math.round((draft.body.sheen ?? 0) * 100)}%</span>
                    </div>
                    {((draft.body.sheen ?? 0) > 0.01 || (draft.body.iridescence ?? 0) > 0.01) && (
                      <div className="cps-inline-row">
                        <label className="cps-color-label">
                          <span>{t("Цвет отлива", "Sheen color")}</span>
                          <input
                            type="color"
                            value={draft.body.sheenColor ?? "#e6d4ff"}
                            onChange={(e) =>
                              setDraft({
                                ...draft,
                                body: { ...draft.body, sheenColor: e.target.value },
                              })
                            }
                          />
                        </label>
                      </div>
                    )}
                  </div>
                </div>
              )}

              {activeTab === "eyes" && (
                <div className="cps-tab-stack">
                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("Стиль глаз на визоре", "Visor eye style")}</div>
                    <div className="cps-pill-grid-2">
                      {EYE_STYLES.map((st) => (
                        <button
                          key={st.id}
                          type="button"
                          className={`cc-pill-btn ${(draft.visor.eyeStyle ?? "led") === st.id ? "is-accent" : ""}`}
                          onClick={() =>
                            setDraft({ ...draft, visor: { ...draft.visor, eyeStyle: st.id } })
                          }
                        >
                          {t(st.ru, st.en)}
                        </button>
                      ))}
                    </div>
                  </div>

                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("HDR-свечение глаз", "HDR Eye Glow")}</div>
                    <SwitchRow
                      title={t("HDR для глаз", "HDR Eyes")}
                      titleAddon={<HdrWarningBadge />}
                      subtitle={t(
                        "Яркое неоновое свечение визора даже при выключенном общем HDR",
                        "Vivid neon visor glow even when global HDR is off"
                      )}
                      checked={Boolean(draft.visor.hdrGlow)}
                      onChange={(v) => {
                        if (v) {
                          confirmHdrEnable(() =>
                            setDraft((prev) => ({
                              ...prev,
                              visor: {
                                ...prev.visor,
                                hdrGlow: true,
                                hdrIntensity: prev.visor.hdrIntensity ?? 1.2,
                              },
                            }))
                          );
                        } else {
                          setDraft((prev) => ({
                            ...prev,
                            visor: { ...prev.visor, hdrGlow: undefined },
                          }));
                        }
                      }}
                    />
                    {draft.visor.hdrGlow && (
                      <div className="cps-slider-row">
                        <span className="cps-slider-lbl">{t("Яркость HDR", "HDR Brightness")}</span>
                        <input
                          type="range"
                          min={0.5}
                          max={2.0}
                          step={0.05}
                          value={draft.visor.hdrIntensity ?? 1.2}
                          onChange={(e) =>
                            setDraft({
                              ...draft,
                              visor: { ...draft.visor, hdrIntensity: Number(e.target.value) },
                            })
                          }
                        />
                        <span className="cps-slider-val">
                          {Math.round((draft.visor.hdrIntensity ?? 1.2) * 100)}%
                        </span>
                      </div>
                    )}
                  </div>

                  <div className="cps-section-card">
                    <div className="cps-section-title">{t("Детали лица", "Face details")}</div>
                    <SwitchRow
                      title={t("Румянец на визоре", "Visor blush")}
                      subtitle={t("Мягкие розовые щёчки под глазами", "Soft pink cheeks under eyes")}
                      checked={draft.visor.blush}
                      onChange={(v) => setDraft({ ...draft, visor: { ...draft.visor, blush: v } })}
                    />
                  </div>
                </div>
              )}

              {activeTab === "parts" && (
                <CustomPetPartsEditor
                  parts={draft.parts ?? []}
                  onChange={(nextParts) =>
                    setDraft({
                      ...draft,
                      parts: nextParts.length > 0 ? nextParts : undefined,
                    })
                  }
                />
              )}
            </div>
          </div>
        </div>

        {/* Footer */}
        <div className="cps-modal-foot">
          <div className="cps-modal-foot-left">
            <button
              type="button"
              className="cc-pill-btn cps-preview-pill"
              onClick={() => {
                void navigator.clipboard
                  ?.writeText(JSON.stringify(draft, null, 2))
                  .then(() => flashJsonMsg(t("JSON скопирован!")))
                  .catch(() => flashJsonMsg(t("Некорректный JSON"), true));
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
                      flashJsonMsg(t("Некорректный JSON"), true);
                      return;
                    }
                    setDraft(parsed);
                    if (editingExistingId && parsed.id !== editingExistingId) {
                      setEditingExistingId(null);
                    }
                    flashJsonMsg(t("JSON вставлен!"));
                  })
                  .catch(() => flashJsonMsg(t("Некорректный JSON"), true));
              }}
            >
              {t("Вставить JSON")}
            </button>
            {jsonMsg && (
              <span className={`cps-studio-json-msg ${jsonMsg.isError ? "is-error" : ""}`}>
                {jsonMsg.text}
              </span>
            )}
          </div>
          <div className="cps-modal-foot-right">
            <button type="button" className="cc-pill-btn" onClick={onClose}>
              {t("Отмена")}
            </button>
            <button type="button" className="cc-cta-primary" onClick={handleSave}>
              {t("Сохранить и применить")}
            </button>
          </div>
        </div>
      </div>
      {hdrConfirmDialog}
    </div>
  );
};
