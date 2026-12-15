import { invoke } from "@tauri-apps/api/core";
import { isEnglishUi, t } from "./i18n";
import { listDiskPets, readUserKv, writeUserKv } from "./tauri";

export type CustomBodyShape = "classic" | "round" | "tall" | "chibi" | "pearl";
export type CustomEarStyle = "classic" | "cat" | "bunny" | "fox" | "bear" | "antenna" | "headphones" | "horns" | "none";
export type CustomAccessoryStyle = "none" | "halo" | "crown" | "bow" | "glasses" | "sprout" | "tiara" | "wings";
export type CustomEyeStyle = "led" | "cat" | "dots" | "star";
export type CustomForeheadStyle = "none" | "crescent" | "star" | "gem" | "heart";
export type CustomOutfitStyle = "none" | "chiffon_scarf" | "bow_tie" | "collar" | "brooch";
export type CustomOutfitPin = "none" | "star" | "heart" | "moon";
export type CustomArmStyle = "classic" | "glow_pods" | "paws";
export type CustomPartShape =
  | "sphere"
  | "capsule"
  | "cylinder"
  | "cone"
  | "torus"
  | "box"
  | "star"
  | "heart"
  | "crescent";
export type CustomPartAttach = "head" | "body" | "leftArm" | "rightArm" | "back" | "orbit";
export type CustomPartAnim = "none" | "float" | "sway" | "spin" | "pulse";

export interface CustomPetForehead {
  style: CustomForeheadStyle;
  color?: string;
  glow?: boolean;
}

export interface CustomPetOutfit {
  style: CustomOutfitStyle;
  color?: string;
  accentColor?: string;
  opacity?: number;
  pin?: CustomOutfitPin;
}

export interface CustomPetArms {
  style: CustomArmStyle;
}

export interface CustomPetPart {
  shape: CustomPartShape;
  attach?: CustomPartAttach;
  pos?: [number, number, number];
  rot?: [number, number, number];
  scale?: [number, number, number];
  color?: string;
  metalness?: number;
  roughness?: number;
  opacity?: number;
  emissive?: boolean;
  hdrGlow?: boolean;
  mirror?: boolean;
  anim?: CustomPartAnim;
}

export interface CustomPetSpec {
  id: string;
  name: string;
  accessory?: CustomAccessoryStyle;
  accessories?: CustomAccessoryStyle[];
  body: {
    shape: CustomBodyShape;
    color: string;
    trimColor: string;
    metalness: number;
    roughness: number;
    opacity: number;
    iridescence?: number;
    clearcoat?: number;
    sheen?: number;
    sheenColor?: string;
  };
  ears: {
    style: CustomEarStyle;
    scale: number;
    innerColor?: string;
  };
  visor: {
    eyeColor: string;
    eyeGlow: string;
    eyeStyle?: CustomEyeStyle;
    blush: boolean;
    hdrGlow?: boolean;
    hdrIntensity?: number;
  };
  forehead?: CustomPetForehead;
  outfit?: CustomPetOutfit;
  arms?: CustomPetArms;
  parts?: CustomPetPart[];
}

const VALID_SHAPES: CustomBodyShape[] = ["classic", "round", "tall", "chibi", "pearl"];
const VALID_EARS: CustomEarStyle[] = ["classic", "cat", "bunny", "fox", "bear", "antenna", "headphones", "horns", "none"];
const VALID_ACCESSORIES: CustomAccessoryStyle[] = ["none", "halo", "crown", "bow", "glasses", "sprout", "tiara", "wings"];
const VALID_EYE_STYLES: CustomEyeStyle[] = ["led", "cat", "dots", "star"];
const VALID_FOREHEAD_STYLES: CustomForeheadStyle[] = ["none", "crescent", "star", "gem", "heart"];
const VALID_OUTFIT_STYLES: CustomOutfitStyle[] = ["none", "chiffon_scarf", "bow_tie", "collar", "brooch"];
const VALID_OUTFIT_PINS: CustomOutfitPin[] = ["none", "star", "heart", "moon"];
const VALID_ARM_STYLES: CustomArmStyle[] = ["classic", "glow_pods", "paws"];
const VALID_PART_SHAPES: CustomPartShape[] = [
  "sphere",
  "capsule",
  "cylinder",
  "cone",
  "torus",
  "box",
  "star",
  "heart",
  "crescent",
];
const VALID_PART_ATTACH: CustomPartAttach[] = ["head", "body", "leftArm", "rightArm", "back", "orbit"];
const VALID_PART_ANIM: CustomPartAnim[] = ["none", "float", "sway", "spin", "pulse"];
const HEX_COLOR_RE = /^#[0-9a-fA-F]{6}$/;

function clampNum(val: unknown, min: number, max: number, fallback: number): number {
  const n = Number(val);
  if (!Number.isFinite(n)) return fallback;
  return Math.max(min, Math.min(max, n));
}

function optionalClamp(val: unknown, min: number, max: number): number | undefined {
  if (val === undefined || val === null || val === "") return undefined;
  const n = Number(val);
  if (!Number.isFinite(n)) return undefined;
  return Math.max(min, Math.min(max, n));
}

function optionalHex(val: unknown): string | undefined {
  return typeof val === "string" && HEX_COLOR_RE.test(val) ? val : undefined;
}

function clampVec3(
  raw: unknown,
  min: number,
  max: number,
  fallback: [number, number, number]
): [number, number, number] | undefined {
  if (!Array.isArray(raw) || raw.length < 3) return undefined;
  return [
    clampNum(raw[0], min, max, fallback[0]),
    clampNum(raw[1], min, max, fallback[1]),
    clampNum(raw[2], min, max, fallback[2]),
  ];
}

function normalizeAngle(val: unknown): number {
  const n = Number(val);
  if (!Number.isFinite(n)) return 0;
  const rad = Math.abs(n) > 6.3 ? (n * Math.PI) / 180 : n;
  return Math.max(-Math.PI * 2, Math.min(Math.PI * 2, rad));
}

function normalizeRotVec3(raw: unknown): [number, number, number] | undefined {
  if (!Array.isArray(raw) || raw.length < 3) return undefined;
  return [normalizeAngle(raw[0]), normalizeAngle(raw[1]), normalizeAngle(raw[2])];
}

export function getEffectiveAccessories(spec: CustomPetSpec | null | undefined): CustomAccessoryStyle[] {
  if (!spec) return [];
  const out: CustomAccessoryStyle[] = [];
  const push = (val: unknown) => {
    if (
      typeof val === "string" &&
      val !== "none" &&
      VALID_ACCESSORIES.includes(val as CustomAccessoryStyle) &&
      !out.includes(val as CustomAccessoryStyle)
    ) {
      out.push(val as CustomAccessoryStyle);
    }
  };
  push(spec.accessory);
  if (Array.isArray(spec.accessories)) {
    for (const item of spec.accessories) push(item);
  }
  return out;
}

export const CUSTOM_PET_PRESETS: CustomPetSpec[] = [
  {
    id: "moon-princess",
    name: "Лунная принцесса",
    accessory: "none",
    body: {
      shape: "pearl",
      color: "#f7f4fc",
      trimColor: "#f0f3fa",
      metalness: 0.04,
      roughness: 0.26,
      opacity: 1,
      iridescence: 0.88,
      clearcoat: 0.75,
      sheen: 0.45,
      sheenColor: "#e6d4ff",
    },
    ears: { style: "cat", scale: 1.08, innerColor: "#b192cc" },
    visor: { eyeColor: "#e6c2ff", eyeGlow: "#b870ff", eyeStyle: "led", blush: true },
    forehead: { style: "crescent", color: "#f0f3fa", glow: false },
    outfit: { style: "chiffon_scarf", color: "#c299e6", accentColor: "#f0f3fa", opacity: 0.82, pin: "star" },
    arms: { style: "glow_pods" },
  },
  {
    id: "cyber-cat",
    name: "Кибер-котик",
    accessory: "none",
    body: { shape: "round", color: "#191726", trimColor: "#ff4fd8", metalness: 0.35, roughness: 0.28, opacity: 1 },
    ears: { style: "cat", scale: 1.15 },
    visor: { eyeColor: "#ff85eb", eyeGlow: "#ff2ec4", eyeStyle: "cat", blush: true },
  },
  {
    id: "sakura-bunny",
    name: "Сакура-кролик",
    accessory: "bow",
    body: { shape: "chibi", color: "#f2dfe8", trimColor: "#ff8ab8", metalness: 0.08, roughness: 0.42, opacity: 1 },
    ears: { style: "bunny", scale: 1.2 },
    visor: { eyeColor: "#ff9ed0", eyeGlow: "#ff5ca8", eyeStyle: "dots", blush: true },
  },
  {
    id: "ice-fox",
    name: "Ледяной лис",
    accessory: "halo",
    body: { shape: "classic", color: "#121b2b", trimColor: "#6be5ff", metalness: 0.3, roughness: 0.26, opacity: 1 },
    ears: { style: "fox", scale: 1.22 },
    visor: { eyeColor: "#9ef6ff", eyeGlow: "#38d9ff", eyeStyle: "cat", blush: false },
  },
  {
    id: "neon-dj",
    name: "Неон-DJ",
    accessory: "none",
    body: { shape: "classic", color: "#111622", trimColor: "#42f5c5", metalness: 0.55, roughness: 0.22, opacity: 1 },
    ears: { style: "headphones", scale: 1.05 },
    visor: { eyeColor: "#75ffe0", eyeGlow: "#1be8b8", eyeStyle: "led", blush: false },
  },
  {
    id: "royal-bot",
    name: "Золотой король",
    accessory: "crown",
    body: { shape: "tall", color: "#221b16", trimColor: "#f7c459", metalness: 0.72, roughness: 0.24, opacity: 1 },
    ears: { style: "antenna", scale: 1.05 },
    visor: { eyeColor: "#ffe08a", eyeGlow: "#ffaa22", eyeStyle: "star", blush: false },
  },
  {
    id: "imp-glass",
    name: "Дымчатый бесёнок",
    accessory: "none",
    body: { shape: "round", color: "#1d1424", trimColor: "#ff5c7c", metalness: 0.18, roughness: 0.16, opacity: 0.58 },
    ears: { style: "horns", scale: 1.15 },
    visor: { eyeColor: "#ff829b", eyeGlow: "#ff3366", eyeStyle: "cat", blush: true },
  },
  {
    id: "matcha-bear",
    name: "Матча-мишка",
    accessory: "sprout",
    body: { shape: "chibi", color: "#e8efe6", trimColor: "#54c98b", metalness: 0.06, roughness: 0.44, opacity: 1 },
    ears: { style: "bear", scale: 1.1 },
    visor: { eyeColor: "#7ef5b8", eyeGlow: "#2ed687", eyeStyle: "dots", blush: true },
  },
  {
    id: "cyber-nerd",
    name: "Индиго-хакер",
    accessory: "glasses",
    body: { shape: "classic", color: "#141422", trimColor: "#9d7aff", metalness: 0.45, roughness: 0.24, opacity: 1 },
    ears: { style: "headphones", scale: 1.05 },
    visor: { eyeColor: "#cbb8ff", eyeGlow: "#8c5eff", eyeStyle: "led", blush: false },
  },
];

export const AI_PET_PROMPT = `Сгенерируй скин питомца для Dots Companion строго в формате JSON (без лишнего текста, только JSON-объект) по этой схеме v2:
{
  "id": "latin-slug-id",
  "name": "Красивое название на русском",
  "accessory": "none | halo | crown | bow | glasses | sprout | tiara | wings",
  "accessories": ["tiara", "wings"],
  "body": {
    "shape": "classic | round | tall | chibi | pearl",
    "color": "#RRGGBB",
    "trimColor": "#RRGGBB",
    "metalness": 0.0..1.0,
    "roughness": 0.1..0.9,
    "opacity": 0.45..1.0,
    "iridescence": 0.0..1.0,
    "clearcoat": 0.0..1.0,
    "sheen": 0.0..1.0,
    "sheenColor": "#RRGGBB"
  },
  "ears": {
    "style": "classic | cat | bunny | fox | bear | antenna | headphones | horns | none",
    "scale": 0.7..1.5,
    "innerColor": "#RRGGBB"
  },
  "visor": {
    "eyeColor": "#RRGGBB",
    "eyeGlow": "#RRGGBB",
    "eyeStyle": "led | cat | dots | star",
    "blush": true | false
  },
  "forehead": {
    "style": "none | crescent | star | gem | heart",
    "color": "#RRGGBB",
    "glow": false
  },
  "outfit": {
    "style": "none | chiffon_scarf | bow_tie | collar | brooch",
    "color": "#RRGGBB",
    "accentColor": "#RRGGBB",
    "opacity": 0.3..1.0,
    "pin": "none | star | heart | moon"
  },
  "arms": {
    "style": "classic | glow_pods | paws"
  },
  "parts": [
    {
      "shape": "sphere | capsule | cylinder | cone | torus | box | star | heart | crescent",
      "attach": "head | body | leftArm | rightArm | back | orbit",
      "pos": [0.58, -0.14, 0.12],
      "rot": [0, 0, 0],
      "scale": [0.22, 0.22, 0.22],
      "color": "#RRGGBB",
      "metalness": 0.2,
      "roughness": 0.3,
      "opacity": 1.0,
      "emissive": false,
      "mirror": false,
      "anim": "none | float | sway | spin | pulse"
    }
  ]
}
Система координат и якоря для parts (до 24 деталей):
- Оси: +X вправо, +Y вверх, +Z вперёд (к зрителю). rot в РАДИАНАХ (0.78 ≈ 45°, 1.57 ≈ 90°, 3.14 ≈ 180°).
- Габариты корпуса: X ∈ [-0.85, +0.85], Y ∈ [-0.94, +0.96], Z ∈ [-0.70, +0.70].
- Якоря (attach):
  • head — макушка (0, ~0.92, 0): шляпы, ленты, рожки, пучки волос (Y: -0.2..+0.4, |X|: 0.35..0.75).
  • body — центр корпуса (0, 0, 0): акценты по бокам (|X| >= 0.85) и на груди/животе (Y <= -0.25).
  • back — центр спины (0, 0.06, -0.70): хвосты, рюкзаки, плащи, крылья (Z <= 0, например [0, -0.35, -0.25] для хвоста).
  • leftArm / rightArm — плечи рук на X ≈ ±0.84: предметы в руке, браслеты (pos рядом с [0, -0.2, 0.15]).
  • orbit — вращающееся кольцо вокруг (0, 0, 0): парящие звёзды/луны/сердца на радиусе 1.05..1.35 (например [1.15, 0.25, 0]).
- НЕ перекрывай визор/лицо: избегай деталей в пространстве body при Z > 0.55, |X| < 0.56, Y ∈ [-0.15, +0.48].
- Для симметричных пар (серьги, пучки, бантики, крылья, рога) ставь "mirror": true — опиши только сторону +X (или leftArm), движок сам отзеркалит пару.
Примеры parts:
- Парные пучки: {"shape":"sphere","attach":"head","pos":[0.56,-0.12,0.08],"scale":[0.24,0.24,0.24],"color":"#ff8ec6","mirror":true,"anim":"sway"}
- Хвостик сзади: {"shape":"capsule","attach":"back","pos":[0,-0.35,-0.25],"rot":[0.95,0,0],"scale":[0.22,0.55,0.22],"color":"#e9d6ff","anim":"sway"}
- Орбитальная звезда: {"shape":"star","attach":"orbit","pos":[1.15,0.25,0],"scale":[0.24,0.24,0.24],"color":"#ffe28a","emissive":true,"anim":"pulse"}
Поля accessories, forehead, outfit, arms, parts и перламутровые параметры body опциональны.
Опиши образ питомца ниже:`;

const AI_PET_PROMPT_EN = `Generate a pet skin for Dots Companion strictly as a JSON object (no extra text, only the JSON object) following this v2 schema:
{
  "id": "latin-slug-id",
  "name": "Nice pet name",
  "accessory": "none | halo | crown | bow | glasses | sprout | tiara | wings",
  "accessories": ["tiara", "wings"],
  "body": {
    "shape": "classic | round | tall | chibi | pearl",
    "color": "#RRGGBB",
    "trimColor": "#RRGGBB",
    "metalness": 0.0..1.0,
    "roughness": 0.1..0.9,
    "opacity": 0.45..1.0,
    "iridescence": 0.0..1.0,
    "clearcoat": 0.0..1.0,
    "sheen": 0.0..1.0,
    "sheenColor": "#RRGGBB"
  },
  "ears": {
    "style": "classic | cat | bunny | fox | bear | antenna | headphones | horns | none",
    "scale": 0.7..1.5,
    "innerColor": "#RRGGBB"
  },
  "visor": {
    "eyeColor": "#RRGGBB",
    "eyeGlow": "#RRGGBB",
    "eyeStyle": "led | cat | dots | star",
    "blush": true | false
  },
  "forehead": {
    "style": "none | crescent | star | gem | heart",
    "color": "#RRGGBB",
    "glow": false
  },
  "outfit": {
    "style": "none | chiffon_scarf | bow_tie | collar | brooch",
    "color": "#RRGGBB",
    "accentColor": "#RRGGBB",
    "opacity": 0.3..1.0,
    "pin": "none | star | heart | moon"
  },
  "arms": {
    "style": "classic | glow_pods | paws"
  },
  "parts": [
    {
      "shape": "sphere | capsule | cylinder | cone | torus | box | star | heart | crescent",
      "attach": "head | body | leftArm | rightArm | back | orbit",
      "pos": [0.58, -0.14, 0.12],
      "rot": [0, 0, 0],
      "scale": [0.22, 0.22, 0.22],
      "color": "#RRGGBB",
      "metalness": 0.2,
      "roughness": 0.3,
      "opacity": 1.0,
      "emissive": false,
      "mirror": false,
      "anim": "none | float | sway | spin | pulse"
    }
  ]
}
Coordinate system & anchor guide for parts (up to 24 custom parts):
- Axes: +X right, +Y up, +Z front (toward viewer). rot is in RADIANS (0.78 ≈ 45°, 1.57 ≈ 90°, 3.14 ≈ 180°).
- Body bounds: X ∈ [-0.85, +0.85], Y ∈ [-0.94, +0.96], Z ∈ [-0.70, +0.70].
- Anchors (attach):
  • head — top of head (0, ~0.92, 0): hats, ribbons, horns, hair buns (Y: -0.2..+0.4, |X|: 0.35..0.75).
  • body — body center (0, 0, 0): chest/side accents (|X| >= 0.85 for sides, Y <= -0.25 for chest/belly).
  • back — rear center (0, 0.06, -0.70): tails, backpacks, capes, wings (Z <= 0, e.g. [0, -0.35, -0.25] for a tail).
  • leftArm / rightArm — arm pivots at X ≈ ±0.84: held items, bracelets (pos near [0, -0.2, 0.15]).
  • orbit — continuously rotating ring around (0, 0, 0): floating stars/moons/hearts at radius 1.05..1.35 (e.g. [1.15, 0.25, 0]).
- DO NOT OCCLUDE visor/face zone: avoid placing parts in body space with Z > 0.55, |X| < 0.56, Y ∈ [-0.15, +0.48].
- Use "mirror": true for symmetrical pairs (earrings, hair buns, twin bows, wings, horns) — define only the +X side (or leftArm) and the engine mirrors the twin automatically.
Placement examples:
- Twin hair buns: {"shape":"sphere","attach":"head","pos":[0.56,-0.12,0.08],"scale":[0.24,0.24,0.24],"color":"#ff8ec6","mirror":true,"anim":"sway"}
- Rear tail: {"shape":"capsule","attach":"back","pos":[0,-0.35,-0.25],"rot":[0.95,0,0],"scale":[0.22,0.55,0.22],"color":"#e9d6ff","anim":"sway"}
- Orbiting star: {"shape":"star","attach":"orbit","pos":[1.15,0.25,0],"scale":[0.24,0.24,0.24],"color":"#ffe28a","emissive":true,"anim":"pulse"}
Fields accessories, forehead, outfit, arms, parts, and iridescent body parameters are optional.
Describe the pet look below:`;

export function getAiPetPrompt(): string {
  return isEnglishUi() ? AI_PET_PROMPT_EN : AI_PET_PROMPT;
}

const LIST_KEY = "dots-custom-pets-v1";
const ACTIVE_KEY = "dots-custom-pet-active";
const SYNC_CHANNEL = "dots-custom-pet-sync";

const listeners = new Set<() => void>();
let syncChannel: BroadcastChannel | null = null;

function ensureChannel() {
  if (!syncChannel && typeof BroadcastChannel !== "undefined") {
    syncChannel = new BroadcastChannel(SYNC_CHANNEL);
    syncChannel.onmessage = () => {
      listeners.forEach((fn) => fn());
    };
  }
}

export function syncCustomPetsToTray(): void {
  if (typeof window === "undefined" || !("__TAURI_INTERNALS__" in window)) return;
  const pets = loadCustomPets().map((p) => ({ id: p.id, name: p.name }));
  const activeId = getActiveCustomPetId();
  void invoke("sync_custom_pets_tray", { pets, activeId }).catch(() => {});
}

function notifyAll() {
  ensureChannel();
  syncChannel?.postMessage({ type: "changed", at: Date.now() });
  syncCustomPetsToTray();
  listeners.forEach((fn) => fn());
}

export function subscribeCustomPets(fn: () => void): () => void {
  ensureChannel();
  listeners.add(fn);
  return () => {
    listeners.delete(fn);
  };
}

export function loadCustomPets(): CustomPetSpec[] {
  try {
    const raw = localStorage.getItem(LIST_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? (parsed as CustomPetSpec[]) : [];
  } catch {
    return [];
  }
}

export function getActiveCustomPetId(): string | null {
  try {
    return localStorage.getItem(ACTIVE_KEY) || null;
  } catch {
    return null;
  }
}

export function getActiveCustomPet(): CustomPetSpec | null {
  const id = getActiveCustomPetId();
  if (!id) return null;
  return loadCustomPets().find((p) => p.id === id) ?? null;
}

let customPetsDirty = false;

export function selectCustomPet(id: string | null): void {
  customPetsDirty = true;
  try {
    if (id) localStorage.setItem(ACTIVE_KEY, id);
    else localStorage.removeItem(ACTIVE_KEY);
  } catch {
    // ignore
  }
  void writeUserKv("custom-pets-active", id ?? "");
  notifyAll();
}

function sanitizePart(item: unknown): CustomPetPart | null {
  if (!item || typeof item !== "object") return null;
  const p = item as Partial<CustomPetPart>;
  const shape = VALID_PART_SHAPES.includes(p.shape as CustomPartShape)
    ? (p.shape as CustomPartShape)
    : "sphere";
  const part: CustomPetPart = { shape };
  if (p.attach && VALID_PART_ATTACH.includes(p.attach)) part.attach = p.attach;
  const pos = clampVec3(p.pos, -2, 2, [0, 0, 0]);
  if (pos) part.pos = pos;
  const rot = normalizeRotVec3(p.rot);
  if (rot) part.rot = rot;
  const scale = clampVec3(p.scale, 0.02, 2.0, [0.2, 0.2, 0.2]);
  if (scale) part.scale = scale;
  const col = optionalHex(p.color);
  if (col) part.color = col;
  const met = optionalClamp(p.metalness, 0, 1);
  if (met !== undefined) part.metalness = met;
  const rgh = optionalClamp(p.roughness, 0.05, 1);
  if (rgh !== undefined) part.roughness = rgh;
  const op = optionalClamp(p.opacity, 0.1, 1.0);
  if (op !== undefined) part.opacity = op;
  if (typeof p.emissive === "boolean") part.emissive = p.emissive;
  if (p.mirror) part.mirror = true;
  if (p.anim && VALID_PART_ANIM.includes(p.anim)) part.anim = p.anim;
  return part;
}

function sanitizeParts(rawParts: unknown): CustomPetPart[] | undefined {
  if (!Array.isArray(rawParts) || rawParts.length === 0) return undefined;
  const result: CustomPetPart[] = [];
  for (const item of rawParts.slice(0, 24)) {
    const part = sanitizePart(item);
    if (part) result.push(part);
  }
  return result.length > 0 ? result : undefined;
}

export function sanitizeCustomPet(raw: CustomPetSpec): CustomPetSpec {
  const cleanId =
    (raw.id || raw.name || "pet")
      .toLowerCase()
      .replace(/[^a-z0-9_-]+/g, "-")
      .replace(/^-+|-+$/g, "")
      .slice(0, 36) || `pet-${Date.now()}`;

  const accessory: CustomAccessoryStyle = VALID_ACCESSORIES.includes(raw.accessory as CustomAccessoryStyle)
    ? (raw.accessory as CustomAccessoryStyle)
    : "none";

  const accessories = Array.isArray(raw.accessories)
    ? Array.from(
        new Set(
          raw.accessories.filter(
            (a): a is CustomAccessoryStyle => a !== "none" && VALID_ACCESSORIES.includes(a)
          )
        )
      )
    : undefined;

  const body: CustomPetSpec["body"] = {
    shape: VALID_SHAPES.includes(raw.body?.shape) ? raw.body.shape : "classic",
    color: optionalHex(raw.body?.color) ?? "#1a1826",
    trimColor: optionalHex(raw.body?.trimColor) ?? "#ff4fd8",
    metalness: clampNum(raw.body?.metalness, 0, 1, 0.25),
    roughness: clampNum(raw.body?.roughness, 0.08, 1, 0.35),
    opacity: clampNum(raw.body?.opacity, 0.4, 1, 1),
  };
  const iridescence = optionalClamp(raw.body?.iridescence, 0, 1);
  if (iridescence !== undefined) body.iridescence = iridescence;
  const clearcoat = optionalClamp(raw.body?.clearcoat, 0, 1);
  if (clearcoat !== undefined) body.clearcoat = clearcoat;
  const sheen = optionalClamp(raw.body?.sheen, 0, 1);
  if (sheen !== undefined) body.sheen = sheen;
  const sheenColor = optionalHex(raw.body?.sheenColor);
  if (sheenColor) body.sheenColor = sheenColor;

  const ears: CustomPetSpec["ears"] = {
    style: VALID_EARS.includes(raw.ears?.style) ? raw.ears.style : "cat",
    scale: clampNum(raw.ears?.scale, 0.65, 1.55, 1.05),
  };
  const earInner = optionalHex(raw.ears?.innerColor);
  if (earInner) ears.innerColor = earInner;

  const spec: CustomPetSpec = {
    id: cleanId,
    name: (raw.name || t("Мой питомец")).trim().slice(0, 40),
    accessory,
    body,
    ears,
    visor: {
      eyeColor: optionalHex(raw.visor?.eyeColor) ?? "#ff7be5",
      eyeGlow: optionalHex(raw.visor?.eyeGlow) ?? "#ff2ec4",
      eyeStyle: VALID_EYE_STYLES.includes(raw.visor?.eyeStyle as CustomEyeStyle)
        ? (raw.visor.eyeStyle as CustomEyeStyle)
        : "led",
      blush: Boolean(raw.visor?.blush),
      ...(raw.visor?.hdrGlow === true ? { hdrGlow: true } : {}),
      ...(optionalClamp(raw.visor?.hdrIntensity, 0.5, 2.0) !== undefined
        ? { hdrIntensity: optionalClamp(raw.visor?.hdrIntensity, 0.5, 2.0) }
        : {}),
    },
  };

  if (accessories && accessories.length > 0) {
    spec.accessories = accessories;
  }

  if (raw.forehead && typeof raw.forehead === "object") {
    const fStyle = VALID_FOREHEAD_STYLES.includes(raw.forehead.style) ? raw.forehead.style : "none";
    const fh: CustomPetForehead = { style: fStyle };
    const fCol = optionalHex(raw.forehead.color);
    if (fCol) fh.color = fCol;
    if (typeof raw.forehead.glow === "boolean") fh.glow = raw.forehead.glow;
    if (fStyle !== "none" || fCol || fh.glow) spec.forehead = fh;
  }

  if (raw.outfit && typeof raw.outfit === "object") {
    const oStyle = VALID_OUTFIT_STYLES.includes(raw.outfit.style) ? raw.outfit.style : "none";
    const out: CustomPetOutfit = { style: oStyle };
    const oCol = optionalHex(raw.outfit.color);
    if (oCol) out.color = oCol;
    const oAcc = optionalHex(raw.outfit.accentColor);
    if (oAcc) out.accentColor = oAcc;
    const oOp = optionalClamp(raw.outfit.opacity, 0.1, 1.0);
    if (oOp !== undefined) out.opacity = oOp;
    if (raw.outfit.pin && VALID_OUTFIT_PINS.includes(raw.outfit.pin)) out.pin = raw.outfit.pin;
    if (oStyle !== "none") spec.outfit = out;
  }

  if (raw.arms && typeof raw.arms === "object" && VALID_ARM_STYLES.includes(raw.arms.style)) {
    spec.arms = { style: raw.arms.style };
  }

  const parts = sanitizeParts(raw.parts);
  if (parts) spec.parts = parts;

  return spec;
}

export function saveCustomPet(raw: CustomPetSpec, activate = true): CustomPetSpec {
  customPetsDirty = true;
  const spec = sanitizeCustomPet(raw);

  const list = loadCustomPets();
  const idx = list.findIndex((p) => p.id === spec.id);
  if (idx >= 0) list[idx] = spec;
  else list.push(spec);
  list.sort((a, b) => a.name.localeCompare(b.name, "ru"));
  const serialized = JSON.stringify(list);
  try {
    localStorage.setItem(LIST_KEY, serialized);
  } catch {
    // ignore
  }
  void writeUserKv("custom-pets", serialized);
  if (activate) selectCustomPet(spec.id);
  else notifyAll();
  return spec;
}

export function deleteCustomPet(id: string): void {
  customPetsDirty = true;
  const next = loadCustomPets().filter((p) => p.id !== id);
  const serialized = JSON.stringify(next);
  try {
    localStorage.setItem(LIST_KEY, serialized);
  } catch {
    // ignore
  }
  void writeUserKv("custom-pets", serialized);
  if (getActiveCustomPetId() === id) selectCustomPet(null);
  else notifyAll();
}

export async function syncDiskPetsFromRuntimeDir(): Promise<CustomPetSpec[]> {
  const rawList = await listDiskPets();
  if (rawList.length === 0) return loadCustomPets();
  const existing = loadCustomPets();
  const byId = new Map<string, CustomPetSpec>(existing.map((p) => [p.id, p]));
  let changed = false;
  for (const raw of rawList) {
    const parsed = parseCustomPetFromText(raw);
    if (!parsed) continue;
    const prev = byId.get(parsed.id);
    if (!prev || JSON.stringify(prev) !== JSON.stringify(parsed)) {
      byId.set(parsed.id, parsed);
      changed = true;
    }
  }
  if (!changed) return existing;
  const merged = Array.from(byId.values()).sort((a, b) => a.name.localeCompare(b.name, "ru"));
  const serialized = JSON.stringify(merged);
  try {
    localStorage.setItem(LIST_KEY, serialized);
  } catch {
    // ignore
  }
  void writeUserKv("custom-pets", serialized);
  notifyAll();
  return merged;
}

if (typeof window !== "undefined") {
  void (async () => {
    try {
      const localList = localStorage.getItem(LIST_KEY);
      if (!localList || localList === "[]") {
        const disk = await readUserKv("custom-pets");
        const curLocal = localStorage.getItem(LIST_KEY);
        if (!customPetsDirty && (!curLocal || curLocal === "[]") && disk && disk !== "[]") {
          localStorage.setItem(LIST_KEY, disk);
          const diskActive = await readUserKv("custom-pets-active");
          if (!customPetsDirty && diskActive) localStorage.setItem(ACTIVE_KEY, diskActive);
          notifyAll();
        }
      } else {
        const disk = await readUserKv("custom-pets");
        if (!disk && !customPetsDirty) {
          void writeUserKv("custom-pets", localStorage.getItem(LIST_KEY) ?? localList);
          const localActive = localStorage.getItem(ACTIVE_KEY);
          if (localActive) void writeUserKv("custom-pets-active", localActive);
        }
      }
      await syncDiskPetsFromRuntimeDir();
    } catch {
      // ignore
    }
  })();
}

export function parseCustomPetFromText(raw: string): CustomPetSpec | null {
  const s = raw.indexOf("{");
  const e = raw.lastIndexOf("}");
  if (s < 0 || e <= s) return null;
  try {
    const parsed = JSON.parse(raw.slice(s, e + 1)) as Partial<CustomPetSpec>;
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return null;
    if (!parsed.body && !parsed.ears && !parsed.visor && !parsed.name && !parsed.parts) return null;
    return sanitizeCustomPet(parsed as CustomPetSpec);
  } catch {
    return null;
  }
}

export function importCustomPetFromText(raw: string): CustomPetSpec | null {
  const spec = parseCustomPetFromText(raw);
  if (!spec) return null;
  return saveCustomPet(spec, true);
}

export function customPetSignature(spec: CustomPetSpec | null): string {
  if (!spec) return "";
  const accs = getEffectiveAccessories(spec).join(",");
  const fh = spec.forehead ? `${spec.forehead.style}:${spec.forehead.color ?? ""}:${spec.forehead.glow ? 1 : 0}` : "";
  const out = spec.outfit
    ? `${spec.outfit.style}:${spec.outfit.color ?? ""}:${spec.outfit.accentColor ?? ""}:${Math.round(
        (spec.outfit.opacity ?? 1) * 100
      )}:${spec.outfit.pin ?? "none"}`
    : "";
  const arms = spec.arms?.style ?? "classic";
  const partsSig = spec.parts?.length
    ? spec.parts
        .map(
          (p) =>
            `${p.shape},${p.attach ?? "body"},${(p.pos ?? []).join("/")},${(p.rot ?? []).join("/")},${(
              p.scale ?? []
            ).join("/")},${p.color ?? ""},${p.metalness ?? ""},${p.roughness ?? ""},${p.opacity ?? ""},${
              p.emissive ? 1 : 0
            },${p.hdrGlow ? 1 : 0},${p.mirror ? 1 : 0},${p.anim ?? "none"}`
        )
        .join(";")
    : "";
  return [
    spec.id,
    accs,
    spec.body.shape,
    spec.body.color,
    spec.body.trimColor,
    Math.round(spec.body.metalness * 100),
    Math.round(spec.body.roughness * 100),
    Math.round(spec.body.opacity * 100),
    spec.body.iridescence !== undefined ? Math.round(spec.body.iridescence * 100) : "",
    spec.body.clearcoat !== undefined ? Math.round(spec.body.clearcoat * 100) : "",
    spec.body.sheen !== undefined ? Math.round(spec.body.sheen * 100) : "",
    spec.body.sheenColor ?? "",
    spec.ears.style,
    Math.round(spec.ears.scale * 100),
    spec.ears.innerColor ?? "",
    spec.visor.eyeColor,
    spec.visor.eyeGlow,
    spec.visor.eyeStyle ?? "led",
    spec.visor.blush ? 1 : 0,
    spec.visor.hdrGlow ? `1:${Math.round(clampNum(spec.visor.hdrIntensity, 0.5, 2.0, 1.2) * 100)}` : "0",
    fh,
    out,
    arms,
    partsSig,
  ].join("|");
}
