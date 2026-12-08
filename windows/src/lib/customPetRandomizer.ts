import type {
  CustomAccessoryStyle,
  CustomArmStyle,
  CustomBodyShape,
  CustomEarStyle,
  CustomEyeStyle,
  CustomForeheadStyle,
  CustomOutfitPin,
  CustomOutfitStyle,
  CustomPartShape,
  CustomPetForehead,
  CustomPetOutfit,
  CustomPetPart,
  CustomPetSpec,
} from "./customPets";
import { isEnglishUi } from "./i18n";

interface Palette {
  body: string;
  trim: string;
  eye: string;
  glow: string;
  accent: string;
  isDark: boolean;
}

type Archetype = "celestial" | "cyber" | "plush" | "magic" | "retro" | "nature" | "imp" | "glass";

const ARCHETYPES: Archetype[] = ["celestial", "cyber", "plush", "magic", "retro", "nature", "imp", "glass"];

const PALETTES: Palette[] = [
  // Dark / Cyber / Space
  { body: "#151828", trim: "#5ef2d6", eye: "#9efae6", glow: "#2de0c2", accent: "#a8ffe8", isDark: true },
  { body: "#1b1429", trim: "#c77dff", eye: "#e5c2ff", glow: "#9d4edd", accent: "#ff99e5", isDark: true },
  { body: "#141a24", trim: "#ffb703", eye: "#ffe082", glow: "#fb8500", accent: "#fff1c1", isDark: true },
  { body: "#191c22", trim: "#ff4d94", eye: "#ff8cc6", glow: "#ff1f7a", accent: "#ffd1e6", isDark: true },
  { body: "#101c1a", trim: "#6bff95", eye: "#c4ffd4", glow: "#2ee66b", accent: "#98ffba", isDark: true },
  { body: "#121a2e", trim: "#4cc9f0", eye: "#a8ecff", glow: "#00b4d8", accent: "#d9f7ff", isDark: true },
  { body: "#22131c", trim: "#ff5c77", eye: "#ffa6b6", glow: "#e63956", accent: "#ffd6dd", isDark: true },
  { body: "#16161d", trim: "#e6c07b", eye: "#fff0c4", glow: "#d4a24c", accent: "#f8e4b5", isDark: true },
  { body: "#132226", trim: "#38e8ff", eye: "#bdf7ff", glow: "#00c8e6", accent: "#ff7be5", isDark: true },
  // Light / Pastel / Pearl / Cozy
  { body: "#f7eef5", trim: "#ff7597", eye: "#ff5c8a", glow: "#ff336d", accent: "#ffc2d4", isDark: false },
  { body: "#ebf3ec", trim: "#4ec986", eye: "#2fb872", glow: "#1fa660", accent: "#b8f2cf", isDark: false },
  { body: "#f4f0fc", trim: "#b388eb", eye: "#9b6bff", glow: "#7c4dff", accent: "#e2d4ff", isDark: false },
  { body: "#fdf3ea", trim: "#ff926b", eye: "#ff7043", glow: "#ff5226", accent: "#ffd4c2", isDark: false },
  { body: "#eef6fc", trim: "#56b4ff", eye: "#3399ff", glow: "#1a7fff", accent: "#bfe3ff", isDark: false },
  { body: "#faf6e8", trim: "#f5b841", eye: "#e6991e", glow: "#d98200", accent: "#ffe8a3", isDark: false },
  { body: "#f7f4f9", trim: "#e091b3", eye: "#cc6b99", glow: "#b84d80", accent: "#d4b8ff", isDark: false },
  { body: "#eef8f8", trim: "#45d3c9", eye: "#20bfb4", glow: "#0fa399", accent: "#c4f7f2", isDark: false },
  { body: "#2b2438", trim: "#f4a8d4", eye: "#ffd1eb", glow: "#e879b9", accent: "#c8b6ff", isDark: true },
];

let lastArchetypeIdx = -1;
let lastPaletteIdx = -1;

const pick = <T,>(arr: T[]): T => arr[Math.floor(Math.random() * arr.length)];
const rand = (min: number, max: number) => Math.round((min + Math.random() * (max - min)) * 100) / 100;
const chance = (pct: number) => Math.random() * 100 < pct;

function pickPaletteIndex(preferDark: boolean | null): number {
  const indices = PALETTES.map((_, i) => i).filter((i) => {
    if (i === lastPaletteIdx) return false;
    if (preferDark !== null && PALETTES[i].isDark !== preferDark) return false;
    return true;
  });
  return indices.length > 0 ? pick(indices) : Math.floor(Math.random() * PALETTES.length);
}

function buildBody(archetype: Archetype, pal: Palette): CustomPetSpec["body"] {
  const shapes: Record<Archetype, CustomBodyShape[]> = {
    celestial: ["pearl", "classic", "round"],
    cyber: ["classic", "tall"],
    plush: ["chibi", "round", "classic"],
    magic: ["pearl", "chibi", "classic"],
    retro: ["classic", "tall", "chibi"],
    nature: ["chibi", "round"],
    imp: ["classic", "chibi", "tall"],
    glass: ["pearl", "round", "chibi"],
  };
  const shape = pick(shapes[archetype]);
  switch (archetype) {
    case "celestial":
      return {
        shape,
        color: pal.body,
        trimColor: pal.trim,
        metalness: rand(0.14, 0.36),
        roughness: rand(0.16, 0.28),
        opacity: chance(33) ? rand(0.78, 0.9) : 1,
        iridescence: rand(0.55, 0.9),
        clearcoat: rand(0.55, 0.85),
        sheen: rand(0.2, 0.45),
        sheenColor: pal.accent,
      };
    case "cyber":
      return {
        shape,
        color: pal.body,
        trimColor: pal.trim,
        metalness: rand(0.52, 0.82),
        roughness: rand(0.14, 0.28),
        opacity: 1,
        iridescence: chance(33) ? rand(0.25, 0.55) : 0,
        clearcoat: rand(0.4, 0.75),
      };
    case "plush":
      return {
        shape,
        color: pal.body,
        trimColor: pal.trim,
        metalness: rand(0.02, 0.1),
        roughness: rand(0.44, 0.64),
        opacity: 1,
        sheen: rand(0.42, 0.72),
        sheenColor: pal.accent,
      };
    case "magic":
      return {
        shape,
        color: pal.body,
        trimColor: pal.trim,
        metalness: rand(0.1, 0.3),
        roughness: rand(0.14, 0.28),
        opacity: chance(50) ? rand(0.72, 0.88) : 1,
        iridescence: rand(0.6, 0.95),
        clearcoat: rand(0.5, 0.85),
        sheen: rand(0.25, 0.5),
        sheenColor: pal.accent,
      };
    case "retro":
      return {
        shape,
        color: pal.body,
        trimColor: pal.trim,
        metalness: rand(0.25, 0.55),
        roughness: rand(0.18, 0.34),
        opacity: 1,
        clearcoat: rand(0.45, 0.75),
      };
    case "nature":
      return {
        shape,
        color: pal.body,
        trimColor: pal.trim,
        metalness: rand(0.03, 0.12),
        roughness: rand(0.36, 0.54),
        opacity: 1,
        iridescence: chance(33) ? rand(0.2, 0.4) : 0,
        clearcoat: rand(0.15, 0.35),
        sheen: rand(0.25, 0.5),
        sheenColor: pal.accent,
      };
    case "imp":
      return {
        shape,
        color: pal.body,
        trimColor: pal.trim,
        metalness: rand(0.38, 0.72),
        roughness: rand(0.14, 0.3),
        opacity: 1,
        iridescence: chance(50) ? rand(0.35, 0.65) : 0,
        clearcoat: rand(0.45, 0.8),
      };
    case "glass":
      return {
        shape,
        color: pal.body,
        trimColor: pal.trim,
        metalness: rand(0.04, 0.16),
        roughness: rand(0.1, 0.2),
        opacity: rand(0.62, 0.82),
        iridescence: rand(0.72, 0.98),
        clearcoat: rand(0.75, 0.98),
        sheen: rand(0.35, 0.6),
        sheenColor: pal.accent,
      };
  }
}

function buildEars(archetype: Archetype, pal: Palette): CustomPetSpec["ears"] {
  const pools: Record<Archetype, CustomEarStyle[]> = {
    celestial: ["cat", "fox", "bunny", "classic"],
    cyber: ["headphones", "antenna", "cat", "fox"],
    plush: ["cat", "bunny", "fox", "bear"],
    magic: ["fox", "cat", "bunny"],
    retro: ["antenna", "headphones", "classic"],
    nature: ["bear", "bunny", "classic", "cat"],
    imp: ["horns", "cat", "fox"],
    glass: ["bunny", "cat", "classic", "none"],
  };
  const style = pick(pools[archetype]);
  const scale = style === "headphones" ? rand(0.96, 1.08) : rand(0.94, 1.22);
  const ears: CustomPetSpec["ears"] = { style, scale };
  if (["cat", "bunny", "fox", "bear"].includes(style)) {
    ears.innerColor = pal.accent;
  }
  return ears;
}

function buildVisor(archetype: Archetype, pal: Palette): CustomPetSpec["visor"] {
  const eyePools: Record<Archetype, CustomEyeStyle[]> = {
    celestial: ["star", "led", "dots"],
    magic: ["star", "led", "dots"],
    glass: ["star", "led", "dots"],
    cyber: ["led", "dots"],
    retro: ["led", "dots"],
    plush: ["dots", "cat", "star"],
    nature: ["dots", "cat", "star"],
    imp: ["cat", "led", "star"],
  };
  const blush =
    archetype === "plush" || archetype === "nature"
      ? true
      : archetype === "cyber" || archetype === "retro"
        ? chance(25)
        : archetype === "imp"
          ? chance(33)
          : chance(66);
  return {
    eyeColor: pal.eye,
    eyeGlow: pal.glow,
    eyeStyle: pick(eyePools[archetype]),
    blush,
  };
}

function buildArms(archetype: Archetype): { style: CustomArmStyle } {
  if (["cyber", "celestial", "magic", "glass"].includes(archetype)) {
    return { style: chance(66) ? "glow_pods" : "classic" };
  }
  if (archetype === "plush" || archetype === "nature") {
    return { style: chance(66) ? "paws" : "classic" };
  }
  if (archetype === "retro") {
    return { style: pick(["classic", "glow_pods"]) };
  }
  return { style: pick(["paws", "glow_pods", "classic"]) };
}

function buildAccessories(archetype: Archetype, ears: CustomEarStyle): CustomAccessoryStyle[] {
  const pools: Record<Archetype, CustomAccessoryStyle[]> = {
    celestial: ["halo", "tiara", "wings", "none"],
    cyber: ["glasses", "none", "none"],
    plush: ["bow", "crown", "none"],
    magic: ["tiara", "crown", "wings", "halo"],
    retro: ["glasses", "none"],
    nature: ["sprout", "bow", "none"],
    imp: ["wings", "crown", "none"],
    glass: ["halo", "wings", "tiara", "none"],
  };
  const first = pick(pools[archetype]);
  const res: CustomAccessoryStyle[] = first === "none" ? [] : [first];
  if (res.length === 1 && chance(33)) {
    if (first !== "wings" && ["celestial", "magic", "glass"].includes(archetype)) {
      res.push("wings");
    } else if (first !== "glasses" && ["retro", "plush"].includes(archetype) && ears !== "headphones") {
      res.push("glasses");
    }
  }
  return res;
}

function buildForehead(archetype: Archetype, pal: Palette): CustomPetForehead | undefined {
  const cfg: Record<Archetype, { pct: number; pool: CustomForeheadStyle[] }> = {
    celestial: { pct: 75, pool: ["crescent", "star"] },
    magic: { pct: 70, pool: ["gem", "star", "crescent"] },
    glass: { pct: 60, pool: ["gem", "heart", "star"] },
    plush: { pct: 45, pool: ["heart", "star"] },
    imp: { pct: 50, pool: ["gem", "crescent"] },
    nature: { pct: 35, pool: ["heart", "gem"] },
    cyber: { pct: 25, pool: ["gem", "star"] },
    retro: { pct: 25, pool: ["gem", "star"] },
  };
  if (!chance(cfg[archetype].pct)) return undefined;
  return {
    style: pick(cfg[archetype].pool),
    color: chance(50) ? pal.trim : pal.accent,
    glow: ["celestial", "magic", "cyber", "glass"].includes(archetype) || chance(50),
  };
}

function buildOutfit(archetype: Archetype, pal: Palette): CustomPetOutfit | undefined {
  const cfg: Record<Archetype, { pct: number; pool: CustomOutfitStyle[] }> = {
    plush: { pct: 70, pool: ["chiffon_scarf", "bow_tie", "collar"] },
    magic: { pct: 60, pool: ["chiffon_scarf", "brooch", "collar"] },
    celestial: { pct: 60, pool: ["chiffon_scarf", "brooch", "collar"] },
    glass: { pct: 55, pool: ["chiffon_scarf", "brooch"] },
    imp: { pct: 55, pool: ["collar", "brooch", "bow_tie"] },
    nature: { pct: 50, pool: ["chiffon_scarf", "collar"] },
    retro: { pct: 40, pool: ["bow_tie", "collar"] },
    cyber: { pct: 25, pool: ["collar", "brooch"] },
  };
  if (!chance(cfg[archetype].pct)) return undefined;
  const style = pick(cfg[archetype].pool);
  const pin = pick<CustomOutfitPin>(["star", "heart", "moon", "none"]);
  return {
    style,
    color: pal.trim,
    accentColor: pal.accent,
    opacity: style === "chiffon_scarf" ? rand(0.68, 0.88) : 0.94,
    pin,
  };
}

function saturnRingParts(pal: Palette): CustomPetPart[] {
  return [
    {
      shape: "torus",
      attach: "orbit",
      pos: [0, 0.08, 0],
      rot: [0.34, 0, 0.26],
      scale: [1.18, 1.18, 0.24],
      color: pal.trim,
      metalness: 0.3,
      roughness: 0.2,
      opacity: 0.72,
      emissive: true,
      anim: "spin",
    },
  ];
}

function orbitSparklesParts(pal: Palette, shape: CustomPartShape): CustomPetPart[] {
  return [
    {
      shape,
      attach: "orbit",
      pos: [1.08, 0.28, 0],
      rot: [0, 0, 0.12],
      scale: [0.16, 0.16, 0.16],
      color: pal.eye,
      metalness: 0.15,
      roughness: 0.2,
      opacity: 0.92,
      emissive: true,
      anim: "float",
    },
    {
      shape: "sphere",
      attach: "orbit",
      pos: [-1.04, -0.14, 0.18],
      rot: [0, 0, 0],
      scale: [0.11, 0.11, 0.11],
      color: pal.accent,
      metalness: 0.1,
      roughness: 0.2,
      opacity: 0.88,
      emissive: true,
      anim: "pulse",
    },
  ];
}

function plushTailParts(pal: Palette, fluffyBall: boolean): CustomPetPart[] {
  if (fluffyBall) {
    return [
      {
        shape: "sphere",
        attach: "back",
        pos: [0, -0.34, -0.14],
        rot: [0, 0, 0],
        scale: [0.28, 0.28, 0.28],
        color: pal.accent,
        metalness: 0.04,
        roughness: 0.58,
        opacity: 1,
        anim: "sway",
      },
    ];
  }
  return [
    {
      shape: "capsule",
      attach: "back",
      pos: [0, -0.28, -0.2],
      rot: [0.78, 0, 0.22],
      scale: [0.16, 0.48, 0.16],
      color: pal.body,
      metalness: 0.08,
      roughness: 0.45,
      opacity: 1,
      anim: "sway",
    },
    {
      shape: "sphere",
      attach: "back",
      pos: [0.06, -0.06, -0.4],
      rot: [0, 0, 0],
      scale: [0.17, 0.17, 0.17],
      color: pal.trim,
      metalness: 0.12,
      roughness: 0.35,
      opacity: 1,
      anim: "sway",
    },
  ];
}

function cyberJetpackParts(pal: Palette): CustomPetPart[] {
  return [
    {
      shape: "capsule",
      attach: "back",
      pos: [0.23, -0.04, -0.12],
      rot: [0.12, 0, 0.08],
      scale: [0.18, 0.42, 0.18],
      color: pal.body,
      metalness: 0.72,
      roughness: 0.22,
      opacity: 1,
      mirror: true,
    },
    {
      shape: "cone",
      attach: "back",
      pos: [0.25, -0.34, -0.15],
      rot: [3.14, 0, 0.08],
      scale: [0.13, 0.24, 0.13],
      color: pal.eye,
      metalness: 0.1,
      roughness: 0.2,
      opacity: 0.88,
      emissive: true,
      anim: "pulse",
      mirror: true,
    },
  ];
}

function crystalWingFinParts(pal: Palette): CustomPetPart[] {
  return [
    {
      shape: "capsule",
      attach: "back",
      pos: [0.46, 0.18, -0.12],
      rot: [0.16, -0.28, -0.58],
      scale: [0.12, 0.56, 0.07],
      color: pal.trim,
      metalness: 0.2,
      roughness: 0.16,
      opacity: 0.82,
      emissive: true,
      anim: "sway",
      mirror: true,
    },
    {
      shape: "capsule",
      attach: "back",
      pos: [0.38, -0.12, -0.14],
      rot: [0.14, -0.22, -0.95],
      scale: [0.1, 0.4, 0.06],
      color: pal.accent,
      metalness: 0.18,
      roughness: 0.18,
      opacity: 0.78,
      emissive: true,
      anim: "sway",
      mirror: true,
    },
  ];
}

function miniBackpackParts(pal: Palette): CustomPetPart[] {
  return [
    {
      shape: "box",
      attach: "back",
      pos: [0, -0.08, -0.14],
      rot: [0.06, 0, 0],
      scale: [0.56, 0.52, 0.24],
      color: pal.trim,
      metalness: 0.25,
      roughness: 0.36,
      opacity: 1,
    },
    {
      shape: "box",
      attach: "back",
      pos: [0, 0.04, -0.27],
      rot: [0.06, 0, 0],
      scale: [0.34, 0.12, 0.06],
      color: pal.eye,
      metalness: 0.15,
      roughness: 0.2,
      opacity: 0.95,
      emissive: true,
      anim: "pulse",
    },
  ];
}

function impWingAndTailParts(pal: Palette): CustomPetPart[] {
  return [
    {
      shape: "cone",
      attach: "back",
      pos: [0.46, 0.16, -0.12],
      rot: [0.15, -0.25, -0.78],
      scale: [0.22, 0.56, 0.08],
      color: pal.trim,
      metalness: 0.42,
      roughness: 0.24,
      opacity: 0.96,
      anim: "sway",
      mirror: true,
    },
    {
      shape: "capsule",
      attach: "back",
      pos: [0, -0.34, -0.22],
      rot: [0.92, 0, 0.16],
      scale: [0.09, 0.44, 0.09],
      color: pal.body,
      metalness: 0.4,
      roughness: 0.26,
      opacity: 1,
      anim: "sway",
    },
    {
      shape: "heart",
      attach: "back",
      pos: [0.08, -0.12, -0.44],
      rot: [0.25, 0, 0.15],
      scale: [0.16, 0.16, 0.1],
      color: pal.trim,
      metalness: 0.2,
      roughness: 0.2,
      opacity: 0.95,
      emissive: true,
      anim: "pulse",
    },
  ];
}

function floatingCrownGemPart(pal: Palette, shape: CustomPartShape): CustomPetPart {
  return {
    shape,
    attach: "head",
    pos: [0, 0.34, -0.04],
    rot: [0, 0, 0],
    scale: [0.22, 0.22, 0.14],
    color: pal.eye,
    metalness: 0.2,
    roughness: 0.16,
    opacity: 0.92,
    emissive: true,
    anim: "float",
  };
}

function shoulderOrbsParts(pal: Palette, shape: CustomPartShape): CustomPetPart[] {
  return [
    {
      shape,
      attach: "body",
      pos: [1.04, 0.48, -0.1],
      rot: [0.2, 0.3, 0.1],
      scale: [0.14, 0.14, 0.14],
      color: pal.eye,
      metalness: 0.2,
      roughness: 0.18,
      opacity: 0.9,
      emissive: true,
      anim: "float",
      mirror: true,
    },
  ];
}

function antennaBulbParts(pal: Palette): CustomPetPart[] {
  return [
    {
      shape: "cylinder",
      attach: "head",
      pos: [0, 0.16, -0.06],
      rot: [0, 0, 0],
      scale: [0.04, 0.28, 0.04],
      color: pal.trim,
      metalness: 0.65,
      roughness: 0.22,
      opacity: 1,
    },
    {
      shape: "sphere",
      attach: "head",
      pos: [0, 0.32, -0.06],
      rot: [0, 0, 0],
      scale: [0.12, 0.12, 0.12],
      color: pal.eye,
      metalness: 0.1,
      roughness: 0.16,
      opacity: 0.95,
      emissive: true,
      anim: "pulse",
    },
  ];
}

function buildParts(
  archetype: Archetype,
  pal: Palette,
  ears: CustomEarStyle,
  accessories: CustomAccessoryStyle[]
): CustomPetPart[] {
  const hasHeadAcc = accessories.some((a) => ["crown", "tiara", "halo", "sprout", "bow"].includes(a));
  const hasWingsAcc = accessories.includes("wings");
  const parts: CustomPetPart[] = [];

  switch (archetype) {
    case "celestial":
      parts.push(...(chance(50) ? saturnRingParts(pal) : orbitSparklesParts(pal, chance(50) ? "star" : "crescent")));
      if (!hasHeadAcc && chance(50)) parts.push(floatingCrownGemPart(pal, "crescent"));
      break;
    case "cyber":
      if (!hasWingsAcc) parts.push(...(chance(50) ? cyberJetpackParts(pal) : crystalWingFinParts(pal)));
      else parts.push(...shoulderOrbsParts(pal, "sphere"));
      if (chance(50)) parts.push(...saturnRingParts(pal));
      break;
    case "plush":
      if (!hasWingsAcc) parts.push(...plushTailParts(pal, ears === "bunny" || ears === "bear"));
      if (chance(50)) parts.push(...orbitSparklesParts(pal, "heart"));
      break;
    case "magic":
      if (!hasWingsAcc && chance(50)) parts.push(...crystalWingFinParts(pal));
      parts.push(...orbitSparklesParts(pal, pick(["star", "crescent", "heart"])));
      if (!hasHeadAcc && chance(50)) parts.push(floatingCrownGemPart(pal, "star"));
      break;
    case "retro":
      if (!hasWingsAcc) parts.push(...miniBackpackParts(pal));
      if (!hasHeadAcc && ears !== "antenna" && chance(50)) parts.push(...antennaBulbParts(pal));
      else if (chance(50)) parts.push(...shoulderOrbsParts(pal, "box"));
      break;
    case "nature":
      parts.push(...orbitSparklesParts(pal, "sphere"));
      if (!hasWingsAcc && chance(50)) parts.push(...plushTailParts(pal, true));
      break;
    case "imp":
      if (!hasWingsAcc) parts.push(...impWingAndTailParts(pal));
      else parts.push(...plushTailParts(pal, false));
      if (chance(50)) parts.push(...shoulderOrbsParts(pal, "star"));
      break;
    case "glass":
      if (chance(50)) parts.push(...saturnRingParts(pal));
      parts.push(...orbitSparklesParts(pal, chance(50) ? "star" : "heart"));
      break;
  }

  return parts.slice(0, 8);
}

function generateName(archetype: Archetype): string {
  const en = isEnglishUi();
  const map: Record<Archetype, { p: string[]; n: string[] }> = {
    celestial: en
      ? { p: ["Lunar", "Astral", "Nova", "Solar", "Orbit", "Starlight"], n: ["Pixie", "Fox", "Spirit", "Spark", "Sprite", "Dream"] }
      : { p: ["Лунный", "Звёздный", "Астрал", "Нова", "Космо", "Небесный"], n: ["Пикси", "Лис", "Лучик", "Дух", "Огонёк", "Кот"] },
    cyber: en
      ? { p: ["Neon", "Cyber", "Pulse", "Chrome", "Volt", "Synth"], n: ["Bot", "Unit", "Cat", "Vex", "Byte", "Runner"] }
      : { p: ["Неон", "Кибер", "Вольт", "Хром", "Пульс", "Синт"], n: ["Бот", "Байт", "Кот", "Дрон", "Спарк", "Пиксель"] },
    plush: en
      ? { p: ["Mochi", "Sakura", "Velvet", "Peach", "Berry", "Cloud"], n: ["Bunny", "Kitty", "Bear", "Puff", "Fox", "Chibi"] }
      : { p: ["Моти", "Сакура", "Зефир", "Персик", "Облачко", "Плюш"], n: ["Зайка", "Котик", "Мишка", "Лисёнок", "Пушик", "Чиби"] },
    magic: en
      ? { p: ["Crystal", "Mystic", "Prism", "Aether", "Velvet", "Opal"], n: ["Fae", "Wisp", "Fox", "Muse", "Charm", "Pixie"] }
      : { p: ["Кристал", "Мистик", "Призма", "Эфир", "Опал", "Магик"], n: ["Фея", "Пикси", "Лис", "Искра", "Светляк", "Талисман"] },
    retro: en
      ? { p: ["Pixel", "Arcade", "Turbo", "Bit", "Lo-Fi", "Hyper"], n: ["Buddy", "Bot", "Droid", "Chip", "Cube", "Kid"] }
      : { p: ["Пиксель", "Аркад", "Турбо", "Ретро", "8-Бит", "Гипер"], n: ["Бот", "Дроид", "Чип", "Дружок", "Кубик", "Гик"] },
    nature: en
      ? { p: ["Matcha", "Mint", "Moss", "Dew", "Clover", "Meadow"], n: ["Sprout", "Bear", "Bunny", "Leaf", "Bean", "Sprite"] }
      : { p: ["Матча", "Мятный", "Клевер", "Росинка", "Эко", "Лесной"], n: ["Росток", "Мишка", "Зайка", "Листик", "Светляк", "Пикси"] },
    imp: en
      ? { p: ["Shadow", "Ruby", "Vortex", "Ember", "Obsidian", "Velvet"], n: ["Imp", "Neko", "Fang", "Spark", "Rebel", "Fox"] }
      : { p: ["Теневой", "Рубин", "Искра", "Обсидиан", "Рок", "Ночной"], n: ["Чертёнок", "Кот", "Лис", "Панк", "Бунтарь", "Бесёнок"] },
    glass: en
      ? { p: ["Pearl", "Frost", "Aurora", "Halo", "Quartz", "Mist"], n: ["Angel", "Drop", "Pixie", "Glow", "Cloud", "Muse"] }
      : { p: ["Жемчуг", "Аврора", "Кварц", "Хрусталь", "Иней", "Дымка"], n: ["Ангел", "Пикси", "Блик", "Лучик", "Капля", "Мечта"] },
  };
  return `${pick(map[archetype].p)} ${pick(map[archetype].n)}`;
}

export function generateRandomCustomPet(keepId?: string | null): CustomPetSpec {
  let archIdx = Math.floor(Math.random() * ARCHETYPES.length);
  if (archIdx === lastArchetypeIdx) {
    archIdx = (archIdx + 1 + Math.floor(Math.random() * (ARCHETYPES.length - 1))) % ARCHETYPES.length;
  }
  lastArchetypeIdx = archIdx;
  const archetype = ARCHETYPES[archIdx];

  const preferDark =
    archetype === "cyber" || archetype === "imp"
      ? true
      : archetype === "plush" || archetype === "nature" || archetype === "glass"
        ? false
        : null;
  const palIdx = pickPaletteIndex(preferDark);
  lastPaletteIdx = palIdx;
  const pal = PALETTES[palIdx];

  const ears = buildEars(archetype, pal);
  const accessories = buildAccessories(archetype, ears.style);
  const parts = buildParts(archetype, pal, ears.style, accessories);

  const spec: CustomPetSpec = {
    id: keepId || `custom-${Math.floor(1000 + Math.random() * 9000)}`,
    name: generateName(archetype),
    body: buildBody(archetype, pal),
    ears,
    visor: buildVisor(archetype, pal),
    accessory: accessories[0] ?? "none",
    arms: buildArms(archetype),
  };
  if (accessories.length > 1) spec.accessories = accessories.slice(1);
  const forehead = buildForehead(archetype, pal);
  if (forehead) spec.forehead = forehead;
  const outfit = buildOutfit(archetype, pal);
  if (outfit) spec.outfit = outfit;
  if (parts.length > 0) spec.parts = parts;
  return spec;
}
