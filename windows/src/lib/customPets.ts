import { isEnglishUi, t } from "./i18n";

export type CustomBodyShape = "classic" | "round" | "tall" | "chibi";
export type CustomEarStyle = "classic" | "cat" | "bunny" | "fox" | "bear" | "antenna" | "headphones" | "horns" | "none";
export type CustomAccessoryStyle = "none" | "halo" | "crown" | "bow" | "glasses" | "sprout";
export type CustomEyeStyle = "led" | "cat" | "dots" | "star";

export interface CustomPetSpec {
  id: string;
  name: string;
  accessory?: CustomAccessoryStyle;
  body: {
    shape: CustomBodyShape;
    color: string;
    trimColor: string;
    metalness: number;
    roughness: number;
    opacity: number;
  };
  ears: {
    style: CustomEarStyle;
    scale: number;
  };
  visor: {
    eyeColor: string;
    eyeGlow: string;
    eyeStyle?: CustomEyeStyle;
    blush: boolean;
  };
}

export const CUSTOM_PET_PRESETS: CustomPetSpec[] = [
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

export const AI_PET_PROMPT = `Сгенерируй скин питомца для Dots Companion строго в формате JSON (без лишнего текста, только JSON-объект) по этой схеме:
{
  "id": "latin-slug-id",
  "name": "Красивое название на русском",
  "accessory": "none | halo | crown | bow | glasses | sprout",
  "body": {
    "shape": "classic | round | tall | chibi",
    "color": "#RRGGBB",
    "trimColor": "#RRGGBB",
    "metalness": 0.0..1.0,
    "roughness": 0.1..0.9,
    "opacity": 0.45..1.0
  },
  "ears": {
    "style": "classic | cat | bunny | fox | bear | antenna | headphones | horns | none",
    "scale": 0.7..1.5
  },
  "visor": {
    "eyeColor": "#RRGGBB",
    "eyeGlow": "#RRGGBB",
    "eyeStyle": "led | cat | dots | star",
    "blush": true | false
  }
}
Опиши образ питомца ниже:`;

const AI_PET_PROMPT_EN = `Generate a pet skin for Dots Companion strictly as a JSON object (no extra text, only the JSON object) following this schema:
{
  "id": "latin-slug-id",
  "name": "Nice pet name",
  "accessory": "none | halo | crown | bow | glasses | sprout",
  "body": {
    "shape": "classic | round | tall | chibi",
    "color": "#RRGGBB",
    "trimColor": "#RRGGBB",
    "metalness": 0.0..1.0,
    "roughness": 0.1..0.9,
    "opacity": 0.45..1.0
  },
  "ears": {
    "style": "classic | cat | bunny | fox | bear | antenna | headphones | horns | none",
    "scale": 0.7..1.5
  },
  "visor": {
    "eyeColor": "#RRGGBB",
    "eyeGlow": "#RRGGBB",
    "eyeStyle": "led | cat | dots | star",
    "blush": true | false
  }
}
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

function notifyAll() {
  ensureChannel();
  syncChannel?.postMessage({ type: "changed", at: Date.now() });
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

export function selectCustomPet(id: string | null): void {
  try {
    if (id) localStorage.setItem(ACTIVE_KEY, id);
    else localStorage.removeItem(ACTIVE_KEY);
  } catch {
    // ignore
  }
  notifyAll();
}

export function saveCustomPet(raw: CustomPetSpec, activate = true): CustomPetSpec {
  const cleanId =
    (raw.id || raw.name || "pet")
      .toLowerCase()
      .replace(/[^a-z0-9_-]+/g, "-")
      .replace(/^-+|-+$/g, "")
      .slice(0, 36) || `pet-${Date.now()}`;
  const spec: CustomPetSpec = {
    id: cleanId,
    name: (raw.name || t("Мой питомец")).trim().slice(0, 40),
    accessory: ["none", "halo", "crown", "bow", "glasses", "sprout"].includes(raw.accessory || "")
      ? (raw.accessory as CustomAccessoryStyle)
      : "none",
    body: {
      shape: ["classic", "round", "tall", "chibi"].includes(raw.body?.shape) ? raw.body.shape : "classic",
      color: /^#[0-9a-fA-F]{6}$/.test(raw.body?.color || "") ? raw.body.color : "#1a1826",
      trimColor: /^#[0-9a-fA-F]{6}$/.test(raw.body?.trimColor || "") ? raw.body.trimColor : "#ff4fd8",
      metalness: Math.max(0, Math.min(1, Number(raw.body?.metalness ?? 0.25))),
      roughness: Math.max(0.08, Math.min(1, Number(raw.body?.roughness ?? 0.35))),
      opacity: Math.max(0.4, Math.min(1, Number(raw.body?.opacity ?? 1))),
    },
    ears: {
      style: ["classic", "cat", "bunny", "fox", "bear", "antenna", "headphones", "horns", "none"].includes(raw.ears?.style)
        ? raw.ears.style
        : "cat",
      scale: Math.max(0.65, Math.min(1.55, Number(raw.ears?.scale ?? 1.05))),
    },
    visor: {
      eyeColor: /^#[0-9a-fA-F]{6}$/.test(raw.visor?.eyeColor || "") ? raw.visor.eyeColor : "#ff7be5",
      eyeGlow: /^#[0-9a-fA-F]{6}$/.test(raw.visor?.eyeGlow || "") ? raw.visor.eyeGlow : "#ff2ec4",
      eyeStyle: ["led", "cat", "dots", "star"].includes(raw.visor?.eyeStyle || "")
        ? (raw.visor.eyeStyle as CustomEyeStyle)
        : "led",
      blush: Boolean(raw.visor?.blush),
    },
  };

  const list = loadCustomPets();
  const idx = list.findIndex((p) => p.id === spec.id);
  if (idx >= 0) list[idx] = spec;
  else list.push(spec);
  list.sort((a, b) => a.name.localeCompare(b.name, "ru"));
  try {
    localStorage.setItem(LIST_KEY, JSON.stringify(list));
  } catch {
    // ignore
  }
  if (activate) selectCustomPet(spec.id);
  else notifyAll();
  return spec;
}

export function deleteCustomPet(id: string): void {
  const next = loadCustomPets().filter((p) => p.id !== id);
  try {
    localStorage.setItem(LIST_KEY, JSON.stringify(next));
  } catch {
    // ignore
  }
  if (getActiveCustomPetId() === id) selectCustomPet(null);
  else notifyAll();
}

export function importCustomPetFromText(raw: string): CustomPetSpec | null {
  const s = raw.indexOf("{");
  const e = raw.lastIndexOf("}");
  if (s < 0 || e <= s) return null;
  try {
    const parsed = JSON.parse(raw.slice(s, e + 1)) as CustomPetSpec;
    if (!parsed || typeof parsed !== "object") return null;
    return saveCustomPet(parsed, true);
  } catch {
    return null;
  }
}

export function customPetSignature(spec: CustomPetSpec | null): string {
  if (!spec) return "";
  return `${spec.id}|${spec.accessory ?? "none"}|${spec.body.shape}|${spec.body.color}|${spec.body.trimColor}|${Math.round(
    spec.body.metalness * 100
  )}|${Math.round(spec.body.roughness * 100)}|${Math.round(spec.body.opacity * 100)}|${spec.ears.style}|${Math.round(
    spec.ears.scale * 100
  )}|${spec.visor.eyeColor}|${spec.visor.eyeGlow}|${spec.visor.eyeStyle ?? "led"}|${spec.visor.blush}`;
}
