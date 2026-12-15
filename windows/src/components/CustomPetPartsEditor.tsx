import React, { useEffect, useState } from "react";
import type {
  CustomPartAnim,
  CustomPartAttach,
  CustomPartShape,
  CustomPetPart,
} from "../lib/customPets";
import { useUiLanguage } from "../lib/i18n";
import { HdrWarningBadge, useHdrConfirm } from "./HdrWarningBadge";

interface CustomPetPartsEditorProps {
  parts: CustomPetPart[];
  onChange: (next: CustomPetPart[]) => void;
}

const MAX_PARTS = 24;

const SHAPE_OPTIONS: { value: CustomPartShape; label: string }[] = [
  { value: "sphere", label: "Сфера" },
  { value: "capsule", label: "Капсула" },
  { value: "cylinder", label: "Цилиндр" },
  { value: "cone", label: "Конус" },
  { value: "torus", label: "Кольцо" },
  { value: "box", label: "Куб" },
  { value: "star", label: "Звезда" },
  { value: "heart", label: "Сердце" },
  { value: "crescent", label: "Полумесяц" },
];

const ATTACH_OPTIONS: { value: CustomPartAttach; label: string }[] = [
  { value: "head", label: "Голова" },
  { value: "body", label: "Корпус" },
  { value: "back", label: "Спина" },
  { value: "leftArm", label: "Левая рука" },
  { value: "rightArm", label: "Правая рука" },
  { value: "orbit", label: "Орбита" },
];

const ANIM_OPTIONS: { value: CustomPartAnim; label: string }[] = [
  { value: "none", label: "Без анимации" },
  { value: "float", label: "Парение" },
  { value: "sway", label: "Качание" },
  { value: "spin", label: "Вращение" },
  { value: "pulse", label: "Пульсация" },
];

const PART_PRESETS: { label: string; part: CustomPetPart }[] = [
  {
    label: "+ Звезда (орбита)",
    part: {
      shape: "star",
      attach: "orbit",
      pos: [1.15, 0.22, 0],
      rot: [0, 0, 0],
      scale: [0.24, 0.24, 0.24],
      color: "#ffe28a",
      emissive: true,
      anim: "pulse",
    },
  },
  {
    label: "+ Парные бантики",
    part: {
      shape: "heart",
      attach: "head",
      pos: [0.58, -0.14, 0.12],
      rot: [0, 0, 0],
      scale: [0.22, 0.22, 0.22],
      color: "#ff78b8",
      mirror: true,
      anim: "sway",
    },
  },
  {
    label: "+ Хвостик",
    part: {
      shape: "capsule",
      attach: "back",
      pos: [0, -0.35, -0.22],
      rot: [0.95, 0, 0],
      scale: [0.22, 0.55, 0.22],
      color: "#e6d4ff",
      anim: "sway",
    },
  },
  {
    label: "+ Сердечко",
    part: {
      shape: "heart",
      attach: "orbit",
      pos: [-1.12, 0.35, 0],
      rot: [0, 0, 0],
      scale: [0.24, 0.24, 0.24],
      color: "#ff6ea8",
      emissive: true,
      anim: "float",
    },
  },
  {
    label: "+ Кольцо",
    part: {
      shape: "torus",
      attach: "head",
      pos: [0, 0.32, 0],
      rot: [1.57, 0, 0],
      scale: [0.78, 0.78, 0.78],
      color: "#9ee6ff",
      emissive: true,
      anim: "float",
    },
  },
  {
    label: "+ Сфера",
    part: {
      shape: "sphere",
      attach: "body",
      pos: [0.95, 0.1, 0],
      rot: [0, 0, 0],
      scale: [0.22, 0.22, 0.22],
      color: "#c9a8ff",
      mirror: true,
    },
  },
];

const SHAPE_LABELS: Record<CustomPartShape, string> = Object.fromEntries(
  SHAPE_OPTIONS.map((o) => [o.value, o.label])
) as Record<CustomPartShape, string>;

const ATTACH_LABELS: Record<CustomPartAttach, string> = Object.fromEntries(
  ATTACH_OPTIONS.map((o) => [o.value, o.label])
) as Record<CustomPartAttach, string>;

function radToDeg(rad: number): number {
  const normalized = Math.abs(rad) > 6.3 ? rad : (rad * 180) / Math.PI;
  return Math.max(-180, Math.min(180, Math.round(normalized)));
}

function degToRad(deg: number): number {
  return Number(((deg * Math.PI) / 180).toFixed(3));
}

function clonePart(part: CustomPetPart): CustomPetPart {
  return {
    ...part,
    pos: part.pos ? [part.pos[0], part.pos[1], part.pos[2]] : undefined,
    rot: part.rot ? [part.rot[0], part.rot[1], part.rot[2]] : undefined,
    scale: part.scale ? [part.scale[0], part.scale[1], part.scale[2]] : undefined,
  };
}

export const CustomPetPartsEditor: React.FC<CustomPetPartsEditorProps> = ({ parts, onChange }) => {
  const { t } = useUiLanguage();
  const { confirmHdrEnable, hdrConfirmDialog } = useHdrConfirm();
  const [selectedIndex, setSelectedIndex] = useState<number | null>(parts.length > 0 ? 0 : null);

  useEffect(() => {
    if (parts.length === 0) {
      if (selectedIndex !== null) setSelectedIndex(null);
    } else if (selectedIndex !== null && selectedIndex >= parts.length) {
      setSelectedIndex(parts.length - 1);
    }
  }, [parts.length, selectedIndex]);

  const selectedPart =
    selectedIndex !== null && selectedIndex >= 0 && selectedIndex < parts.length
      ? parts[selectedIndex]
      : null;

  const updateSelected = (patch: Partial<CustomPetPart>) => {
    if (selectedIndex === null || !selectedPart) return;
    const next = parts.map((p, idx) => (idx === selectedIndex ? { ...p, ...patch } : p));
    onChange(next);
  };

  const addPreset = (preset: CustomPetPart) => {
    if (parts.length >= MAX_PARTS) return;
    const next = [...parts, clonePart(preset)];
    onChange(next);
    setSelectedIndex(next.length - 1);
  };

  const duplicatePart = (idx: number) => {
    if (parts.length >= MAX_PARTS) return;
    const copy = clonePart(parts[idx]);
    const next = [...parts.slice(0, idx + 1), copy, ...parts.slice(idx + 1)];
    onChange(next);
    setSelectedIndex(idx + 1);
  };

  const removePart = (idx: number) => {
    const next = parts.filter((_, i) => i !== idx);
    onChange(next);
    if (next.length === 0) {
      setSelectedIndex(null);
    } else if (selectedIndex === idx) {
      setSelectedIndex(Math.min(idx, next.length - 1));
    } else if (selectedIndex !== null && selectedIndex > idx) {
      setSelectedIndex(selectedIndex - 1);
    }
  };

  const pos = selectedPart?.pos ?? [0, 0, 0];
  const rot = selectedPart?.rot ?? [0, 0, 0];
  const scl = selectedPart?.scale ?? [0.22, 0.22, 0.22];
  const uniformScale = Number(((scl[0] + scl[1] + scl[2]) / 3).toFixed(2));

  const setAxis = (key: "pos" | "scale", axis: 0 | 1 | 2, val: number) => {
    const base: [number, number, number] =
      key === "pos" ? [pos[0], pos[1], pos[2]] : [scl[0], scl[1], scl[2]];
    base[axis] = val;
    if (key === "pos") updateSelected({ pos: base });
    else updateSelected({ scale: base });
  };

  const setRotDeg = (axis: 0 | 1 | 2, deg: number) => {
    const nextRot: [number, number, number] = [rot[0], rot[1], rot[2]];
    nextRot[axis] = degToRad(deg);
    updateSelected({ rot: nextRot });
  };

  return (
    <div className="cps-parts-panel">
      <div className="cps-parts-head">
        <span className="cps-parts-title">{t("3D-детали")}</span>
        <span className="cps-parts-count">
          {parts.length} / {MAX_PARTS}
        </span>
      </div>

      {parts.length < MAX_PARTS && (
        <div className="cps-parts-presets">
          {PART_PRESETS.map((preset) => (
            <button
              key={preset.label}
              type="button"
              className="cps-preset-btn"
              onClick={() => addPreset(preset.part)}
            >
              {t(preset.label)}
            </button>
          ))}
        </div>
      )}

      {parts.length > 0 ? (
        <div className="cps-parts-list">
          {parts.map((part, idx) => {
            const isSel = idx === selectedIndex;
            const attachKey: CustomPartAttach = part.attach ?? "body";
            return (
              <div
                key={idx}
                className={`cps-part-row ${isSel ? "is-selected" : ""}`}
                onClick={() => setSelectedIndex(isSel ? null : idx)}
              >
                <span className="cps-part-idx">#{idx + 1}</span>
                <span
                  className="cps-part-swatch"
                  style={{ backgroundColor: part.color ?? "#ffffff" }}
                />
                <span className="cps-part-label">{t(SHAPE_LABELS[part.shape] ?? part.shape)}</span>
                <span className="cps-part-meta">{t(ATTACH_LABELS[attachKey] ?? attachKey)}</span>
                {part.mirror && (
                  <span className="cps-part-mirror" title={t("Зеркальная пара")}>
                    ⇄
                  </span>
                )}
                <div className="cps-part-actions">
                  <button
                    type="button"
                    className="cps-part-icon-btn"
                    title={t("Дублировать")}
                    disabled={parts.length >= MAX_PARTS}
                    onClick={(e) => {
                      e.stopPropagation();
                      duplicatePart(idx);
                    }}
                  >
                    ⧉
                  </button>
                  <button
                    type="button"
                    className="cps-part-icon-btn is-danger"
                    title={t("Удалить")}
                    onClick={(e) => {
                      e.stopPropagation();
                      removePart(idx);
                    }}
                  >
                    ✕
                  </button>
                </div>
              </div>
            );
          })}
        </div>
      ) : (
        <div className="cps-parts-empty">
          {t("Нет 3D-деталей — добавь пресет выше или вставь JSON из ИИ.")}
        </div>
      )}

      {selectedPart && selectedIndex !== null && (
        <div className="cps-inspector">
          <div className="cps-insp-row">
            <label className="cps-insp-field">
              <span className="cps-insp-label">{t("Форма")}</span>
              <select
                className="cc-select"
                value={selectedPart.shape}
                onChange={(e) => updateSelected({ shape: e.target.value as CustomPartShape })}
              >
                {SHAPE_OPTIONS.map((opt) => (
                  <option key={opt.value} value={opt.value}>
                    {t(opt.label)}
                  </option>
                ))}
              </select>
            </label>
            <label className="cps-insp-field">
              <span className="cps-insp-label">{t("Крепление")}</span>
              <select
                className="cc-select"
                value={selectedPart.attach ?? "body"}
                onChange={(e) => updateSelected({ attach: e.target.value as CustomPartAttach })}
              >
                {ATTACH_OPTIONS.map((opt) => (
                  <option key={opt.value} value={opt.value}>
                    {t(opt.label)}
                  </option>
                ))}
              </select>
            </label>
            <label className="cps-insp-field">
              <span className="cps-insp-label">{t("Анимация")}</span>
              <select
                className="cc-select"
                value={selectedPart.anim ?? "none"}
                onChange={(e) => updateSelected({ anim: e.target.value as CustomPartAnim })}
              >
                {ANIM_OPTIONS.map((opt) => (
                  <option key={opt.value} value={opt.value}>
                    {t(opt.label)}
                  </option>
                ))}
              </select>
            </label>
          </div>

          <div className="cps-insp-toggles">
            <label className="cps-insp-check">
              <input
                type="checkbox"
                checked={Boolean(selectedPart.mirror)}
                onChange={(e) => updateSelected({ mirror: e.target.checked ? true : undefined })}
              />
              <span>⇄ {t("Зеркальная пара")}</span>
            </label>
            <label className="cps-insp-check">
              <input
                type="checkbox"
                checked={Boolean(selectedPart.emissive)}
                onChange={(e) =>
                  updateSelected({
                    emissive: e.target.checked,
                    ...(e.target.checked ? {} : { hdrGlow: undefined }),
                  })
                }
              />
              <span>{t("Светится")}</span>
            </label>
            <span className="cps-insp-check">
              <label className="cps-insp-check">
                <input
                  type="checkbox"
                  checked={Boolean(selectedPart.hdrGlow)}
                  onChange={(e) => {
                    if (e.target.checked) {
                      confirmHdrEnable(() =>
                        updateSelected({ hdrGlow: true, emissive: true })
                      );
                    } else {
                      updateSelected({ hdrGlow: undefined });
                    }
                  }}
                />
                <span>HDR</span>
              </label>
              <HdrWarningBadge compact />
            </span>
            <label className="cps-insp-color">
              <span>{t("Цвет")}</span>
              <input
                type="color"
                value={selectedPart.color ?? "#ffffff"}
                onChange={(e) => updateSelected({ color: e.target.value })}
              />
            </label>
          </div>

          <div className="cps-insp-section">
            <span className="cps-insp-section-title">{t("Позиция")}</span>
            <div className="cps-insp-grid-3">
              {(["X", "Y", "Z"] as const).map((axis, i) => (
                <label key={axis} className="cps-insp-slider">
                  <span className="cps-insp-slider-head">
                    <span>{axis}</span>
                    <span className="cps-insp-val">{pos[i].toFixed(2)}</span>
                  </span>
                  <input
                    type="range"
                    min={-1.5}
                    max={1.5}
                    step={0.02}
                    value={pos[i]}
                    onChange={(e) => setAxis("pos", i as 0 | 1 | 2, Number(e.target.value))}
                  />
                </label>
              ))}
            </div>
          </div>

          <div className="cps-insp-section">
            <div className="cps-insp-section-head">
              <span className="cps-insp-section-title">{t("Масштаб")}</span>
              <label className="cps-insp-uniform">
                <span>{t("Общий")}</span>
                <input
                  type="range"
                  min={0.04}
                  max={1.5}
                  step={0.02}
                  value={uniformScale}
                  onChange={(e) => {
                    const v = Number(e.target.value);
                    updateSelected({ scale: [v, v, v] });
                  }}
                />
                <span className="cps-insp-val">{uniformScale.toFixed(2)}</span>
              </label>
            </div>
            <div className="cps-insp-grid-3">
              {(["X", "Y", "Z"] as const).map((axis, i) => (
                <label key={axis} className="cps-insp-slider">
                  <span className="cps-insp-slider-head">
                    <span>{axis}</span>
                    <span className="cps-insp-val">{scl[i].toFixed(2)}</span>
                  </span>
                  <input
                    type="range"
                    min={0.04}
                    max={1.5}
                    step={0.02}
                    value={scl[i]}
                    onChange={(e) => setAxis("scale", i as 0 | 1 | 2, Number(e.target.value))}
                  />
                </label>
              ))}
            </div>
          </div>

          <div className="cps-insp-section">
            <span className="cps-insp-section-title">{t("Поворот (°)")}</span>
            <div className="cps-insp-grid-3">
              {(["X", "Y", "Z"] as const).map((axis, i) => {
                const deg = radToDeg(rot[i]);
                return (
                  <label key={axis} className="cps-insp-slider">
                    <span className="cps-insp-slider-head">
                      <span>{axis}</span>
                      <span className="cps-insp-val">{deg}°</span>
                    </span>
                    <input
                      type="range"
                      min={-180}
                      max={180}
                      step={1}
                      value={deg}
                      onChange={(e) => setRotDeg(i as 0 | 1 | 2, Number(e.target.value))}
                    />
                  </label>
                );
              })}
            </div>
          </div>

          <div className="cps-insp-grid-3">
            <label className="cps-insp-slider">
              <span className="cps-insp-slider-head">
                <span>{t("Прозрачность")}</span>
                <span className="cps-insp-val">{Math.round((selectedPart.opacity ?? 1) * 100)}%</span>
              </span>
              <input
                type="range"
                min={0.15}
                max={1}
                step={0.05}
                value={selectedPart.opacity ?? 1}
                onChange={(e) => updateSelected({ opacity: Number(e.target.value) })}
              />
            </label>
            {!selectedPart.emissive && !selectedPart.hdrGlow && (
              <>
                <label className="cps-insp-slider">
                  <span className="cps-insp-slider-head">
                    <span>{t("Металличность")}</span>
                    <span className="cps-insp-val">
                      {Math.round((selectedPart.metalness ?? 0.2) * 100)}%
                    </span>
                  </span>
                  <input
                    type="range"
                    min={0}
                    max={1}
                    step={0.05}
                    value={selectedPart.metalness ?? 0.2}
                    onChange={(e) => updateSelected({ metalness: Number(e.target.value) })}
                  />
                </label>
                <label className="cps-insp-slider">
                  <span className="cps-insp-slider-head">
                    <span>{t("Шероховатость")}</span>
                    <span className="cps-insp-val">
                      {Math.round((selectedPart.roughness ?? 0.35) * 100)}%
                    </span>
                  </span>
                  <input
                    type="range"
                    min={0.05}
                    max={1}
                    step={0.05}
                    value={selectedPart.roughness ?? 0.35}
                    onChange={(e) => updateSelected({ roughness: Number(e.target.value) })}
                  />
                </label>
              </>
            )}
          </div>
        </div>
      )}
      {hdrConfirmDialog}
    </div>
  );
};
