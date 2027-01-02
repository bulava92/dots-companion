import React, { useEffect, useRef, useState } from "react";
import * as THREE from "three";
import {
  EYE_COLORS,
  type Bot3DPose,
  type BotEyeColor,
  type BotSkin,
  type VisorMood,
} from "../types/companion";
import {
  customPetSignature,
  getActiveCustomPet,
  getEffectiveAccessories,
  subscribeCustomPets,
  type CustomArmStyle,
  type CustomBodyShape,
  type CustomEarStyle,
  type CustomEyeStyle,
  type CustomPetSpec,
} from "../lib/customPets";
import {
  buildCustomEars,
  getBodyMetrics,
  type Bot3DMaterialSet,
  type BotBodyMetrics,
} from "../lib/bot3dCustomParts";
import {
  animateCustomParts,
  buildCustomAccessories,
  buildCustomArms,
  buildCustomForehead,
  buildCustomOutfit,
  buildCustomParts,
  type AnimatedCustomPart,
  type CustomPartAnchors,
} from "../lib/bot3dCustomPartsV2";

interface Bot3DCanvasProps {
  size: number;
  poseRef: React.MutableRefObject<Bot3DPose>;
  customPetOverride?: CustomPetSpec | null;
  onFrameRendered?: (canvas: HTMLCanvasElement) => void;
}

function createStudioEnvTexture(renderer: THREE.WebGLRenderer): THREE.Texture {
  const w = 512;
  const h = 256;
  const canvas = document.createElement("canvas");
  canvas.width = w;
  canvas.height = h;
  const ctx = canvas.getContext("2d")!;

  const grad = ctx.createLinearGradient(0, 0, 0, h);
  grad.addColorStop(0, "#23293a");
  grad.addColorStop(0.55, "#11141e");
  grad.addColorStop(1, "#080a10");
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, w, h);

  const softEllipse = (cx: number, cy: number, rx: number, ry: number, inner: string, outer: string) => {
    ctx.save();
    ctx.translate(cx, cy);
    ctx.scale(1, ry / rx);
    const rg = ctx.createRadialGradient(0, 0, rx * 0.1, 0, 0, rx);
    rg.addColorStop(0, inner);
    rg.addColorStop(0.55, inner);
    rg.addColorStop(1, outer);
    ctx.fillStyle = rg;
    ctx.beginPath();
    ctx.arc(0, 0, rx, 0, Math.PI * 2);
    ctx.fill();
    ctx.restore();
  };

  // Soft overhead key softbox (left-top, matching macOS SceneKit)
  softEllipse(148, 64, 96, 36, "rgba(248, 250, 255, 0.94)", "rgba(248, 250, 255, 0)");

  // Cool titanium rim strip (right-upper)
  softEllipse(388, 86, 88, 28, "rgba(182, 218, 255, 0.88)", "rgba(182, 218, 255, 0)");

  // Subtle top specular streak for visor dome highlight
  softEllipse(256, 36, 130, 18, "rgba(225, 238, 255, 0.52)", "rgba(225, 238, 255, 0)");

  // Soft violet-lavender lower bounce
  softEllipse(256, 218, 128, 30, "rgba(138, 122, 198, 0.34)", "rgba(138, 122, 198, 0)");

  const src = new THREE.CanvasTexture(canvas);
  src.mapping = THREE.EquirectangularReflectionMapping;
  src.colorSpace = THREE.SRGBColorSpace;
  const pmrem = new THREE.PMREMGenerator(renderer);
  const rt = pmrem.fromEquirectangular(src);
  src.dispose();
  pmrem.dispose();
  return rt.texture;
}

export function drawRoundedRectPath(
  ctx: CanvasRenderingContext2D,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number
) {
  const cr = Math.min(r, w / 2, h / 2);
  ctx.beginPath();
  ctx.moveTo(x + cr, y);
  ctx.lineTo(x + w - cr, y);
  ctx.quadraticCurveTo(x + w, y, x + w, y + cr);
  ctx.lineTo(x + w, y + h - cr);
  ctx.quadraticCurveTo(x + w, y + h, x + w - cr, y + h);
  ctx.lineTo(x + cr, y + h);
  ctx.quadraticCurveTo(x, y + h, x, y + h - cr);
  ctx.lineTo(x, y + cr);
  ctx.quadraticCurveTo(x, y, x + cr, y);
  ctx.closePath();
}

function drawVisorCanvas(
  ctx: CanvasRenderingContext2D,
  mood: VisorMood,
  eyeColor: BotEyeColor,
  label: string | null,
  nightDim: boolean,
  customVisor?: {
    eyeColor: string;
    eyeGlow: string;
    eyeStyle?: CustomEyeStyle;
    blush: boolean;
    hdrGlow?: boolean;
    hdrIntensity?: number;
  } | null,
  hdrGlow: boolean | number = false
) {
  const glowBoost = typeof hdrGlow === "number" ? hdrGlow : hdrGlow ? 1.0 : 0;
  const w = 256;
  const h = 192;
  ctx.save();
  ctx.setTransform(2, 0, 0, 2, 0, 0);
  ctx.clearRect(0, 0, w, h);

  const palette = EYE_COLORS.find((e) => e.id === eyeColor) ?? EYE_COLORS[0];
  const eyeCol = nightDim ? "#eb803d" : customVisor?.eyeColor || palette.primary;
  const glowCol = nightDim ? "rgba(235, 128, 61, 0.75)" : customVisor?.eyeGlow || palette.glow;
  const eyeStyle = customVisor?.eyeStyle ?? "led";

  const drawPill = (
    cx: number,
    cy: number,
    pw: number,
    ph: number,
    color = eyeCol,
    glow = glowCol,
    topCut = 0
  ) => {
    const ah = Math.max(5, ph);
    const rx = cx - pw / 2;
    const ry = cy - ah / 2 + topCut;
    const rh = Math.max(5, ah - topCut);
    const midY = ry + rh / 2;
    ctx.save();
    ctx.shadowColor = glow;
    ctx.shadowBlur = nightDim ? 8 : (glowBoost > 0 ? Math.round(22 + glowBoost * 10) : 16);
    ctx.fillStyle = color;
    if (ah > 14 && eyeStyle === "dots") {
      const d = Math.min(pw * 1.12, rh * 0.94);
      const r = d / 2;
      ctx.beginPath();
      ctx.arc(cx, midY, r, 0, Math.PI * 2);
      ctx.fill();
      // Kawaii dual specular catchlights
      ctx.shadowBlur = 0;
      ctx.fillStyle = "rgba(255,255,255,0.9)";
      ctx.beginPath();
      ctx.arc(cx - d * 0.18, midY - d * 0.2, d * 0.14, 0, Math.PI * 2);
      ctx.fill();
      ctx.fillStyle = "rgba(255,255,255,0.55)";
      ctx.beginPath();
      ctx.arc(cx + d * 0.23, midY + d * 0.23, d * 0.07, 0, Math.PI * 2);
      ctx.fill();
    } else if (ah > 14 && eyeStyle === "cat") {
      const side = cx < w * 0.5 ? -1 : 1;
      ctx.translate(cx, midY);
      ctx.rotate(side * 0.22);
      const ex = pw * 0.72;
      const ey = rh * 0.54;
      ctx.beginPath();
      ctx.moveTo(-ex * 0.95, ey * 0.18);
      ctx.bezierCurveTo(-ex * 0.35, -ey * 1.12, ex * 0.48, -ey * 1.08, ex * 1.12, -ey * 0.26);
      ctx.bezierCurveTo(ex * 0.52, ey * 0.88, -ex * 0.35, ey * 0.82, -ex * 0.95, ey * 0.18);
      ctx.closePath();
      ctx.fill();
      // Crisp dark vertical feline slit pupil + catchlight sparkle
      ctx.shadowBlur = 0;
      ctx.fillStyle = "rgba(10,10,18,0.86)";
      const sw = ex * 0.28;
      const sh = ey * 1.08;
      ctx.beginPath();
      ctx.moveTo(0, -sh * 0.52);
      ctx.quadraticCurveTo(sw, 0, 0, sh * 0.52);
      ctx.quadraticCurveTo(-sw, 0, 0, -sh * 0.52);
      ctx.closePath();
      ctx.fill();
      ctx.fillStyle = "rgba(255,255,255,0.92)";
      ctx.beginPath();
      ctx.ellipse(-ex * 0.24, -ey * 0.28, ex * 0.14, ey * 0.16, 0, 0, Math.PI * 2);
      ctx.fill();
    } else if (ah > 14 && eyeStyle === "star") {
      const r = Math.min(pw * 1.15, rh * 0.88) * 0.64;
      ctx.translate(cx, midY);
      ctx.beginPath();
      ctx.moveTo(0, -r);
      ctx.quadraticCurveTo(r * 0.2, -r * 0.2, r, 0);
      ctx.quadraticCurveTo(r * 0.2, r * 0.2, 0, r);
      ctx.quadraticCurveTo(-r * 0.2, r * 0.2, -r, 0);
      ctx.quadraticCurveTo(-r * 0.2, -r * 0.2, 0, -r);
      ctx.closePath();
      ctx.fill();
      ctx.shadowBlur = 0;
      ctx.fillStyle = "rgba(255,255,255,0.85)";
      ctx.beginPath();
      ctx.arc(0, 0, r * 0.17, 0, Math.PI * 2);
      ctx.fill();
      ctx.beginPath();
      ctx.arc(r * 0.73, -r * 0.67, r * 0.11, 0, Math.PI * 2);
      ctx.fill();
    } else {
      const cr = Math.min(pw, rh) * 0.48;
      drawRoundedRectPath(ctx, rx, ry, pw, rh, cr);
      ctx.fill();
      if (ah > 22) {
        ctx.shadowBlur = 0;
        ctx.fillStyle = "rgba(255,255,255,0.28)";
        const hw = pw * 0.34;
        const hh = rh * 0.36;
        drawRoundedRectPath(ctx, rx + pw * 0.2, ry + rh * 0.12, hw, hh, Math.min(hw, hh) * 0.48);
        ctx.fill();
      }
    }
    ctx.restore();
  };

  const drawHappyArc = (cx: number, cy: number, aw: number, ah: number) => {
    ctx.save();
    ctx.shadowColor = nightDim ? glowCol : "#94f5ea";
    ctx.shadowBlur = nightDim ? 8 : (glowBoost > 0 ? Math.round(20 + glowBoost * 8) : 14);
    ctx.strokeStyle = eyeCol;
    ctx.lineWidth = 11;
    ctx.lineCap = "round";
    ctx.beginPath();
    ctx.moveTo(cx - aw * 0.52, cy + ah * 0.16);
    ctx.quadraticCurveTo(cx, cy - ah * 0.72, cx + aw * 0.52, cy + ah * 0.16);
    ctx.stroke();
    ctx.restore();
  };

  const drawWinkChevron = (cx: number, cy: number, aw: number, ah: number) => {
    ctx.save();
    ctx.shadowColor = glowCol;
    ctx.shadowBlur = nightDim ? 8 : (glowBoost > 0 ? Math.round(20 + glowBoost * 8) : 14);
    ctx.strokeStyle = eyeCol;
    ctx.lineWidth = 10;
    ctx.lineCap = "round";
    ctx.lineJoin = "round";
    ctx.beginPath();
    ctx.moveTo(cx - aw * 0.46, cy - ah * 0.32);
    ctx.quadraticCurveTo(cx + aw * 0.12, cy - ah * 0.14, cx + aw * 0.42, cy);
    ctx.quadraticCurveTo(cx + aw * 0.12, cy + ah * 0.14, cx - aw * 0.46, cy + ah * 0.32);
    ctx.stroke();
    ctx.restore();
  };

  const drawHeart = (cx: number, cy: number, r: number, color: string) => {
    ctx.save();
    ctx.shadowColor = color;
    ctx.shadowBlur = nightDim ? 8 : (glowBoost > 0 ? Math.round(22 + glowBoost * 8) : 15);
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.moveTo(cx, cy + r * 0.85);
    ctx.bezierCurveTo(cx - r * 0.85, cy + r * 0.45, cx - r, cy + r * 0.15, cx - r, cy - r * 0.15);
    ctx.bezierCurveTo(cx - r, cy - r * 0.85, cx - r * 0.15, cy - r * 0.85, cx, cy - r * 0.32);
    ctx.bezierCurveTo(cx + r * 0.15, cy - r * 0.85, cx + r, cy - r * 0.85, cx + r, cy - r * 0.15);
    ctx.bezierCurveTo(cx + r, cy + r * 0.15, cx + r * 0.85, cy + r * 0.45, cx, cy + r * 0.85);
    ctx.closePath();
    ctx.fill();
    ctx.restore();
  };

  const lx = 86;
  const rx = 170;
  const ey = 96;
  const pw = 34;
  const ph = 60;

  switch (mood.type) {
    case "neutral": {
      const dx = mood.lookX * 20;
      const dy = mood.lookY * 14;
      const open = Math.max(0.08, 1.0 - mood.blink * 0.92);
      drawPill(lx + dx, ey + dy, pw, ph * open);
      drawPill(rx + dx, ey + dy + mood.sly * 3, pw, ph * open, eyeCol, glowCol, mood.sly * ph * 0.24 * open);
      break;
    }
    case "wink": {
      const f = mood.amount;
      drawPill(lx, ey, pw * (1 + 0.06 * f), ph * (1 + 0.06 * f));
      if (f > 0.35) {
        drawWinkChevron(rx, ey, pw * 1.2, ph * 0.72);
      } else {
        drawPill(rx, ey, pw, ph * Math.max(0.14, 1 - f * 2.4));
      }
      break;
    }
    case "happy": {
      const f = mood.amount;
      if (f > 0.25) {
        drawHappyArc(lx, ey, pw * 1.4, ph * 0.78 * f);
        drawHappyArc(rx, ey, pw * 1.4, ph * 0.78 * f);
      } else {
        drawPill(lx, ey, pw, ph * (1 - f * 2.2));
        drawPill(rx, ey, pw, ph * (1 - f * 2.2));
      }
      break;
    }
    case "sleepy": {
      const f = mood.amount;
      const open = Math.max(0.1, 1.0 - f * 0.9);
      const dim = `rgba(214, 224, 255, ${(1.0 - f * 0.35).toFixed(2)})`;
      drawPill(lx, ey + f * 10, pw * (1 + 0.16 * f), ph * open, dim);
      drawPill(rx, ey + f * 10, pw * (1 + 0.16 * f), ph * open, dim);
      break;
    }
    case "heart": {
      const f = mood.amount;
      const alpha = Math.max(0.3, f);
      const pink = `rgba(255, 122, 194, ${alpha.toFixed(2)})`;
      const r = 24 + 5 * Math.sin(f * Math.PI);
      drawHeart(lx, ey, r, pink);
      drawHeart(rx, ey, r, pink);
      break;
    }
    case "music": {
      const t = mood.t;
      const bars = 5;
      const totalW = 152;
      const barW = totalW / (bars * 2 - 1);
      const startX = w / 2 - totalW / 2;
      const cols = ["#24f5bd", "#29c7ff", "#a361ff", "#ff3dad", "#24f5bd"];
      for (let i = 0; i < bars; i++) {
        const wave = 0.24 + 0.76 * Math.abs(Math.sin(t * 7.5 + i * 0.95));
        const bh = 74 * wave;
        const bx = startX + i * barW * 2;
        ctx.save();
        ctx.shadowColor = cols[i];
        ctx.shadowBlur = 12;
        ctx.fillStyle = cols[i];
        drawRoundedRectPath(ctx, bx, ey + 34 - bh, barW, bh, barW / 2);
        ctx.fill();
        ctx.restore();
      }
      break;
    }
    case "scan": {
      const cyan = "#73f2ff";
      const sweep = Math.sin(mood.t * 2 * Math.PI);
      drawPill(lx + sweep * 14, ey, pw * 0.9, ph * 0.62, cyan, cyan);
      drawPill(rx + sweep * 14, ey, pw * 0.9, ph * 0.62, cyan, cyan);
      ctx.save();
      ctx.shadowColor = cyan;
      ctx.shadowBlur = 14;
      ctx.fillStyle = "rgba(115, 242, 255, 0.44)";
      drawRoundedRectPath(ctx, w / 2 + sweep * 74 - 2, 28, 4, 136, 2);
      ctx.fill();
      ctx.restore();
      break;
    }
    case "thinking": {
      drawPill(lx + 16, ey - 14, pw * 0.92, ph * 0.88);
      drawPill(rx + 16, ey - 14, pw * 0.92, ph * 0.88, eyeCol, glowCol, ph * 0.16);
      for (let i = 0; i < 3; i++) {
        const pulse = 0.28 + 0.72 * Math.max(0, Math.sin(mood.t * 6.0 - i * 1.1));
        ctx.save();
        ctx.fillStyle = `rgba(199, 184, 255, ${pulse.toFixed(2)})`;
        ctx.beginPath();
        ctx.arc(98 + i * 30, 152, 7, 0, Math.PI * 2);
        ctx.fill();
        ctx.restore();
      }
      break;
    }
    case "rainbow": {
      const h1 = ((mood.t % 1) + 1) % 1;
      const h2 = ((mood.t + 0.28) % 1 + 1) % 1;
      const c1 = `hsl(${Math.round(h1 * 360)}, 85%, 72%)`;
      const c2 = `hsl(${Math.round(h2 * 360)}, 85%, 72%)`;
      drawPill(lx, ey, pw, ph * 0.95, c1, c1);
      drawPill(rx, ey, pw, ph * 0.95, c2, c2);
      break;
    }
  }

  if (customVisor?.blush) {
    for (const bx of [56, w - 56]) {
      ctx.save();
      ctx.translate(bx, 128);
      ctx.scale(1.55, 0.78);
      const rg = ctx.createRadialGradient(0, 0, 0, 0, 0, 17);
      rg.addColorStop(0, "rgba(255, 112, 184, 0.58)");
      rg.addColorStop(0.55, "rgba(255, 112, 184, 0.18)");
      rg.addColorStop(1, "rgba(255, 112, 184, 0)");
      ctx.fillStyle = rg;
      ctx.beginPath();
      ctx.arc(0, 0, 17, 0, Math.PI * 2);
      ctx.fill();
      ctx.restore();
    }
  }

  if (label) {
    const isAlert = label === "MIC" || label === "LOW" || label === "MUTE" || label === "TIME!";
    ctx.save();
    ctx.font = "700 26px ui-monospace, 'Cascadia Mono', Consolas, monospace";
    ctx.textAlign = "center";
    ctx.textBaseline = "bottom";
    ctx.shadowColor = isAlert ? "rgba(255, 65, 55, 0.85)" : glowCol;
    ctx.shadowBlur = 8;
    ctx.fillStyle = isAlert ? "#ff6b5c" : eyeCol;
    ctx.fillText(label, w / 2, h - 14);
    ctx.restore();
  }
  ctx.restore();
}

const bot3DWakeListeners = new Set<() => void>();

export function notifyBot3DPoseDirty(): void {
  bot3DWakeListeners.forEach((fn) => fn());
}

function effectiveBotDpr(size: number): number {
  const raw = typeof window !== "undefined" ? window.devicePixelRatio || 1 : 1;
  return Math.min(raw, size >= 110 ? 1.5 : 2);
}

export const Bot3DCanvas: React.FC<Bot3DCanvasProps> = ({ size, poseRef, customPetOverride, onFrameRendered }) => {
  const hostRef = useRef<HTMLDivElement | null>(null);
  const rendererRef = useRef<THREE.WebGLRenderer | null>(null);
  const cameraRef = useRef<THREE.PerspectiveCamera | null>(null);
  const customOverrideRef = useRef<CustomPetSpec | null | undefined>(customPetOverride);
  customOverrideRef.current = customPetOverride;
  const onFrameRenderedRef = useRef(onFrameRendered);
  onFrameRenderedRef.current = onFrameRendered;
  const [contextKey, setContextKey] = useState(0);

  useEffect(() => {
    const host = hostRef.current;
    if (!host) return;

    const renderer = new THREE.WebGLRenderer({
      alpha: true,
      antialias: true,
      powerPreference: "default",
      premultipliedAlpha: true,
    });
    renderer.setPixelRatio(effectiveBotDpr(size));
    renderer.setClearColor(0x000000, 0);
    renderer.outputColorSpace = THREE.SRGBColorSpace;
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.0;
    rendererRef.current = renderer;
    host.appendChild(renderer.domElement);

    const scene = new THREE.Scene();
    const envTex = createStudioEnvTexture(renderer);
    scene.environment = envTex;
    scene.environmentIntensity = 0.88;

    const camera = new THREE.PerspectiveCamera(30, 1, 0.5, 22);
    camera.position.set(0, 0.08, 5.45);
    cameraRef.current = camera;

    // Calibrated studio lights matching macOS SceneKit (Bot3DEngine.swift)
    const keyLight = new THREE.DirectionalLight(0xfaf8ff, 1.35);
    keyLight.position.set(-2.6, 3.6, 3.8);
    scene.add(keyLight);

    const rimRight = new THREE.DirectionalLight(0xb8d8ff, 1.85);
    rimRight.position.set(3.4, 1.8, -2.6);
    scene.add(rimRight);

    const rimLeft = new THREE.DirectionalLight(0xc6d0ff, 1.15);
    rimLeft.position.set(-3.4, 1.5, -2.5);
    scene.add(rimLeft);

    const ambient = new THREE.AmbientLight(0x1f2433, 0.42);
    scene.add(ambient);

    // Physical PBR Materials
    const ceramicMat = new THREE.MeshPhysicalMaterial({
      color: 0x16171d,
      roughness: 0.62,
      metalness: 0.06,
      clearcoat: 0.22,
      clearcoatRoughness: 0.34,
      envMapIntensity: 1.05,
    });
    const titaniumMat = new THREE.MeshStandardMaterial({
      color: 0x575e6e,
      roughness: 0.32,
      metalness: 0.84,
      envMapIntensity: 1.35,
    });
    const accentMat = new THREE.MeshPhysicalMaterial({
      color: 0xff73c7,
      roughness: 0.34,
      metalness: 0.08,
      clearcoat: 0.35,
      clearcoatRoughness: 0.25,
      envMapIntensity: 1.0,
    });
    const cushionMat = new THREE.MeshStandardMaterial({
      color: 0x14171f,
      roughness: 0.86,
      metalness: 0.04,
      envMapIntensity: 0.45,
    });
    const emissiveAccentMat = new THREE.MeshStandardMaterial({
      color: 0xbfeaff,
      emissive: new THREE.Color(0x7ad1ff),
      emissiveIntensity: 1.65,
      roughness: 0.2,
    });
    const materialSet: Bot3DMaterialSet = {
      ceramic: ceramicMat,
      titanium: titaniumMat,
      accent: accentMat,
      cushion: cushionMat,
      emissiveAccent: emissiveAccentMat,
    };
    const darkScreenMat = new THREE.MeshStandardMaterial({
      color: 0x030407,
      roughness: 0.92,
      metalness: 0.0,
      envMapIntensity: 0.15,
    });
    // Additive specular glass dome — never muddies LED eyes, catches crisp studio highlights
    const glassDomeMat = new THREE.MeshPhysicalMaterial({
      color: 0x060a14,
      roughness: 0.04,
      metalness: 0.08,
      clearcoat: 1.0,
      clearcoatRoughness: 0.03,
      reflectivity: 1.0,
      envMapIntensity: 1.9,
      blending: THREE.AdditiveBlending,
      transparent: true,
      opacity: 0.5,
      depthWrite: false,
    });
    const amberMat = new THREE.MeshStandardMaterial({
      color: 0xffbd38,
      emissive: new THREE.Color(0xffa324),
      emissiveIntensity: 1.5,
      roughness: 0.25,
    });

    const makeVisorTexture = (canvas: HTMLCanvasElement) => {
      const tex = new THREE.CanvasTexture(canvas);
      tex.colorSpace = THREE.SRGBColorSpace;
      tex.generateMipmaps = false;
      tex.minFilter = THREE.LinearFilter;
      tex.magFilter = THREE.LinearFilter;
      tex.anisotropy = 1;
      return tex;
    };

    const visorCanvas = document.createElement("canvas");
    visorCanvas.width = 512;
    visorCanvas.height = 384;
    const visorCtx = visorCanvas.getContext("2d")!;
    const visorTex = makeVisorTexture(visorCanvas);
    const visorCache = new Map<string, THREE.CanvasTexture>();
    const MAX_VISOR_CACHE = 24;

    const visorEyeMat = new THREE.MeshBasicMaterial({
      map: visorTex,
      transparent: true,
      depthWrite: false,
      toneMapped: false,
    });

    const rig = new THREE.Group();
    rig.rotation.order = "YXZ";
    scene.add(rig);

    // Internal hardware core (visible for smoked translucent skin)
    const innerCore = new THREE.Group();
    const coreCyl = new THREE.Mesh(
      new THREE.CylinderGeometry(0.42, 0.42, 0.92, 32),
      titaniumMat
    );
    const coreRing = new THREE.Mesh(new THREE.TorusGeometry(0.48, 0.03, 16, 48), amberMat);
    coreRing.rotation.x = Math.PI / 2;
    coreRing.position.set(0, -0.18, 0);
    innerCore.add(coreCyl, coreRing);
    innerCore.visible = false;
    rig.add(innerCore);

    // Main sculpted shell (capsule for standard shapes, smooth sphere for pearl)
    const capsuleShellGeo = new THREE.CapsuleGeometry(0.82, 0.28, 32, 64);
    const pearlShellGeo = new THREE.SphereGeometry(0.82, 64, 48);
    const shell = new THREE.Mesh<THREE.BufferGeometry, THREE.MeshPhysicalMaterial>(
      capsuleShellGeo,
      ceramicMat
    );
    shell.scale.set(1.04, 0.94, 0.86);
    shell.position.set(0, 0.02, 0);
    rig.add(shell);

    // Cat-owl ear ridges + static headband mount (rebuilt dynamically for custom pets)
    const leftEarPivot = new THREE.Group();
    const rightEarPivot = new THREE.Group();
    const headbandGroup = new THREE.Group();
    rig.add(leftEarPivot, rightEarPivot, headbandGroup);

    let appliedBodyShape: CustomBodyShape = "classic";
    let appliedEarStyle: CustomEarStyle = "classic";
    let appliedEarScale = 1.0;
    let appliedEarInnerColor: string | undefined = undefined;
    let appliedHasGlasses = false;
    let currentMetrics: BotBodyMetrics = getBodyMetrics("classic");

    const rebuildEars = (style: CustomEarStyle, scale: number, innerColor?: string) => {
      appliedEarStyle = style;
      appliedEarScale = scale;
      appliedEarInnerColor = innerColor;
      buildCustomEars(
        style,
        scale,
        currentMetrics,
        leftEarPivot,
        rightEarPivot,
        headbandGroup,
        materialSet,
        innerColor
      );
    };
    rebuildEars("classic", 1.0);

    const accessoryGroup = new THREE.Group();
    const foreheadGroup = new THREE.Group();
    const outfitGroup = new THREE.Group();
    rig.add(accessoryGroup, foreheadGroup, outfitGroup);

    // Side arms (rebuilt dynamically for classic / glow_pods / paws)
    const leftArmPivot = new THREE.Group();
    const rightArmPivot = new THREE.Group();
    const leftArmMeshGroup = new THREE.Group();
    const rightArmMeshGroup = new THREE.Group();
    const partsLeftArmGroup = new THREE.Group();
    const partsRightArmGroup = new THREE.Group();
    leftArmPivot.position.set(-0.84, -0.04, 0);
    rightArmPivot.position.set(0.84, -0.04, 0);
    leftArmPivot.add(leftArmMeshGroup, partsLeftArmGroup);
    rightArmPivot.add(rightArmMeshGroup, partsRightArmGroup);
    rig.add(leftArmPivot, rightArmPivot);

    let appliedArmStyle: CustomArmStyle = "classic";
    buildCustomArms("classic", leftArmMeshGroup, rightArmMeshGroup, materialSet);

    const partsHeadGroup = new THREE.Group();
    const partsBodyGroup = new THREE.Group();
    const partsBackGroup = new THREE.Group();
    const partsOrbitGroup = new THREE.Group();
    rig.add(partsHeadGroup, partsBodyGroup, partsBackGroup, partsOrbitGroup);

    const customPartAnchors: CustomPartAnchors = {
      head: partsHeadGroup,
      body: partsBodyGroup,
      leftArm: partsLeftArmGroup,
      rightArm: partsRightArmGroup,
      back: partsBackGroup,
      orbit: partsOrbitGroup,
    };
    let animatedParts: AnimatedCustomPart[] = [];

    // Rear titanium spine accent
    const backAccent = new THREE.Mesh(new THREE.CapsuleGeometry(0.048, 0.38, 12, 20), titaniumMat);
    backAccent.scale.set(1.0, 1.0, 0.32);
    backAccent.position.set(0, 0.06, -0.7);
    rig.add(backAccent);

    // Top status ring
    const topRing = new THREE.Mesh(new THREE.TorusGeometry(0.068, 0.017, 16, 36), amberMat);
    topRing.position.set(0, 0.82, 0.32);
    topRing.rotation.x = Math.PI / 2 + 0.42;
    rig.add(topRing);

    // Flush titanium visor bezel (slightly angled to hug capsule curvature cleanly)
    const bezel = new THREE.Mesh(new THREE.TorusGeometry(0.64, 0.022, 20, 72), titaniumMat);
    bezel.scale.set(1.04, 0.82, 0.42);
    bezel.position.set(0, 0.16, 0.612);
    bezel.rotation.x = -0.09;
    rig.add(bezel);

    // Dark recessed visor backing (tilted with bezel so light ceramic never pokes through!)
    const backScreen = new THREE.Mesh(new THREE.SphereGeometry(0.67, 48, 36), darkScreenMat);
    backScreen.scale.set(0.98, 0.78, 0.25);
    backScreen.position.set(0, 0.16, 0.598);
    backScreen.rotation.x = -0.09;
    rig.add(backScreen);

    // Glowing LED eye plane
    const eyePlane = new THREE.Mesh(new THREE.PlaneGeometry(0.94, 0.7), visorEyeMat);
    eyePlane.position.set(0, 0.16, 0.778);
    eyePlane.renderOrder = 10;
    rig.add(eyePlane);

    // Smoked-glass curved dome
    const dome = new THREE.Mesh(new THREE.SphereGeometry(0.69, 48, 36), glassDomeMat);
    dome.scale.set(0.98, 0.79, 0.34);
    dome.position.set(0, 0.16, 0.618);
    dome.rotation.x = -0.09;
    dome.renderOrder = 20;
    rig.add(dome);

    // --- 3D Props ---
    // 1. Comet
    const cometRoot = new THREE.Group();
    const cometMat = new THREE.MeshBasicMaterial({ color: 0xffe56b, toneMapped: false });
    const cometHead = new THREE.Mesh(new THREE.SphereGeometry(0.085, 20, 16), cometMat);
    const cometLight = new THREE.PointLight(0xffd66b, 2.2, 3.2);
    cometHead.add(cometLight);
    cometRoot.add(cometHead);
    const cometTrail: { mesh: THREE.Mesh; mat: THREE.MeshBasicMaterial }[] = [];
    for (let i = 0; i < 10; i++) {
      const col = i % 2 === 0 ? 0xbd85ff : 0x61f0d1;
      const mat = new THREE.MeshBasicMaterial({
        color: col,
        transparent: true,
        opacity: 1,
        toneMapped: false,
      });
      const r = Math.max(0.018, 0.062 * (1 - i / 11));
      const m = new THREE.Mesh(new THREE.SphereGeometry(r, 12, 10), mat);
      cometTrail.push({ mesh: m, mat });
      cometRoot.add(m);
    }
    cometRoot.visible = false;
    scene.add(cometRoot);

    // 2. Coffee Mug
    const coffeeRoot = new THREE.Group();
    const coffeeMug = new THREE.Group();
    const mugMat = new THREE.MeshStandardMaterial({ color: 0xf0ebf7, roughness: 0.22, metalness: 0.05 });
    const espressoMat = new THREE.MeshStandardMaterial({ color: 0x381f12, roughness: 0.12 });
    const stripeMat = new THREE.MeshStandardMaterial({ color: 0xf07aad, roughness: 0.35 });
    coffeeMug.add(new THREE.Mesh(new THREE.CylinderGeometry(0.21, 0.21, 0.34, 28), mugMat));
    const espresso = new THREE.Mesh(new THREE.CylinderGeometry(0.185, 0.185, 0.02, 24), espressoMat);
    espresso.position.set(0, 0.165, 0);
    const handle = new THREE.Mesh(new THREE.TorusGeometry(0.105, 0.026, 12, 28), mugMat);
    handle.position.set(0.21, 0, 0);
    const band = new THREE.Mesh(new THREE.CylinderGeometry(0.214, 0.214, 0.055, 28), stripeMat);
    coffeeMug.add(espresso, handle, band);
    coffeeRoot.add(coffeeMug);
    const coffeeSteam: { mesh: THREE.Mesh; mat: THREE.MeshBasicMaterial }[] = [];
    for (let i = 0; i < 3; i++) {
      const mat = new THREE.MeshBasicMaterial({
        color: 0xffffff,
        transparent: true,
        opacity: 0.5,
        depthWrite: false,
      });
      const puff = new THREE.Mesh(new THREE.SphereGeometry(0.048, 12, 10), mat);
      coffeeSteam.push({ mesh: puff, mat });
      coffeeRoot.add(puff);
    }
    coffeeRoot.visible = false;
    scene.add(coffeeRoot);

    // 3. Skillet + Pancake
    const skilletRoot = new THREE.Group();
    const skilletPan = new THREE.Group();
    const panMat = new THREE.MeshStandardMaterial({ color: 0x2e2442, metalness: 0.72, roughness: 0.3 });
    const handleMat = new THREE.MeshStandardMaterial({ color: 0x8f57eb, roughness: 0.35 });
    const cakeMat = new THREE.MeshStandardMaterial({ color: 0xf5a838, roughness: 0.55 });
    skilletPan.add(new THREE.Mesh(new THREE.CylinderGeometry(0.27, 0.27, 0.07, 28), panMat));
    const panHandle = new THREE.Mesh(new THREE.CapsuleGeometry(0.032, 0.35, 10, 16), handleMat);
    panHandle.position.set(0.36, 0.02, 0);
    panHandle.rotation.z = Math.PI / 2 - 0.15;
    skilletPan.add(panHandle);
    const skilletCake = new THREE.Mesh(new THREE.CylinderGeometry(0.19, 0.19, 0.045, 24), cakeMat);
    skilletRoot.add(skilletPan, skilletCake);
    skilletRoot.visible = false;
    scene.add(skilletRoot);

    let appliedSkin: BotSkin | null = null;
    const applySkin = (skin: BotSkin) => {
      appliedSkin = skin;
      ceramicMat.iridescence = 0;
      ceramicMat.sheen = 0;
      ceramicMat.sheenColor.setRGB(0, 0, 0);
      ceramicMat.envMapIntensity = 1.05;
      switch (skin) {
        case "obsidian":
          ceramicMat.color.setRGB(0.085, 0.092, 0.115);
          ceramicMat.roughness = 0.62;
          ceramicMat.metalness = 0.06;
          ceramicMat.clearcoat = 0.22;
          ceramicMat.clearcoatRoughness = 0.34;
          ceramicMat.transparent = false;
          ceramicMat.opacity = 1.0;
          titaniumMat.color.setRGB(0.36, 0.39, 0.46);
          titaniumMat.metalness = 0.84;
          titaniumMat.roughness = 0.32;
          innerCore.visible = false;
          break;
        case "ceramic":
          ceramicMat.color.setRGB(0.88, 0.88, 0.86);
          ceramicMat.roughness = 0.46;
          ceramicMat.metalness = 0.02;
          ceramicMat.clearcoat = 0.35;
          ceramicMat.clearcoatRoughness = 0.22;
          ceramicMat.transparent = false;
          ceramicMat.opacity = 1.0;
          titaniumMat.color.setRGB(0.68, 0.71, 0.76);
          titaniumMat.metalness = 0.86;
          titaniumMat.roughness = 0.24;
          innerCore.visible = false;
          break;
        case "copper":
          ceramicMat.color.setRGB(0.13, 0.095, 0.085);
          ceramicMat.roughness = 0.56;
          ceramicMat.metalness = 0.14;
          ceramicMat.clearcoat = 0.25;
          ceramicMat.clearcoatRoughness = 0.3;
          ceramicMat.transparent = false;
          ceramicMat.opacity = 1.0;
          titaniumMat.color.setRGB(0.76, 0.45, 0.26);
          titaniumMat.metalness = 0.88;
          titaniumMat.roughness = 0.26;
          innerCore.visible = false;
          break;
        case "smoked":
          ceramicMat.color.setRGB(0.14, 0.16, 0.22);
          ceramicMat.roughness = 0.16;
          ceramicMat.metalness = 0.12;
          ceramicMat.clearcoat = 0.9;
          ceramicMat.clearcoatRoughness = 0.08;
          ceramicMat.transparent = true;
          ceramicMat.opacity = 0.54;
          titaniumMat.color.setRGB(0.56, 0.6, 0.68);
          titaniumMat.metalness = 0.85;
          titaniumMat.roughness = 0.26;
          innerCore.visible = true;
          break;
      }
      ceramicMat.needsUpdate = true;
    };

    let activeCustomPet: CustomPetSpec | null = getActiveCustomPet();
    let lastCustomSig = "";
    const unsubCustom = subscribeCustomPets(() => {
      activeCustomPet = getActiveCustomPet();
    });

    const applyBodyMetrics = (m: BotBodyMetrics) => {
      currentMetrics = m;
      shell.scale.set(m.shellScale[0], m.shellScale[1], m.shellScale[2]);
      const vs = m.visorScale;
      const vy = m.visorY;
      const vz = m.visorZOffset;
      bezel.position.set(0, vy, 0.612 + vz);
      bezel.scale.set(1.04 * vs, 0.82 * vs, 0.42);
      backScreen.position.set(0, vy, 0.598 + vz);
      backScreen.rotation.x = -0.09;
      backScreen.scale.set(0.98 * vs, 0.78 * vs, 0.25);
      eyePlane.scale.set(vs, vs, 1);
      dome.position.set(0, vy, 0.618 + vz);
      dome.rotation.x = -0.09;
      dome.scale.set(0.98 * vs, 0.79 * vs, 0.34);
      topRing.position.set(m.topRingPos[0], m.topRingPos[1], m.topRingPos[2]);
      backAccent.position.set(0, 0.06, m.backAccentZ);
    };

    const applyCustomPet = (spec: CustomPetSpec | null) => {
      const sig = customPetSignature(spec);
      if (sig === lastCustomSig) return;
      lastCustomSig = sig;
      if (!spec) {
        appliedBodyShape = "classic";
        shell.geometry = capsuleShellGeo;
        shell.position.set(0, 0.02, 0);
        topRing.visible = true;
        backAccent.visible = true;
        applyBodyMetrics(getBodyMetrics("classic"));
        if (appliedEarStyle !== "classic" || appliedEarScale !== 1.0 || appliedEarInnerColor !== undefined) {
          rebuildEars("classic", 1.0, undefined);
        }
        appliedHasGlasses = false;
        buildCustomAccessories([], currentMetrics, accessoryGroup, materialSet);
        buildCustomForehead(undefined, currentMetrics, false, foreheadGroup);
        buildCustomOutfit(undefined, currentMetrics, false, outfitGroup);
        if (appliedArmStyle !== "classic") {
          appliedArmStyle = "classic";
          buildCustomArms("classic", leftArmMeshGroup, rightArmMeshGroup, materialSet);
        }
        animatedParts = buildCustomParts(undefined, currentMetrics, customPartAnchors);
        if (appliedSkin) applySkin(appliedSkin);
        return;
      }
      const shapeChanged = appliedBodyShape !== spec.body.shape;
      appliedBodyShape = spec.body.shape;
      const isPearl = spec.body.shape === "pearl";
      shell.geometry = isPearl ? pearlShellGeo : capsuleShellGeo;
      shell.position.set(0, isPearl ? 0 : 0.02, 0);
      topRing.visible = !isPearl && (!spec.forehead || spec.forehead.style === "none");
      backAccent.visible = !isPearl;
      applyBodyMetrics(getBodyMetrics(spec.body.shape));

      const irid = spec.body.iridescence ?? 0;
      const sheenVal = spec.body.sheen ?? 0;
      ceramicMat.color.set(spec.body.color);
      ceramicMat.roughness = spec.body.roughness;
      ceramicMat.metalness = spec.body.metalness;
      ceramicMat.iridescence = irid;
      ceramicMat.iridescenceIOR = 1.32;
      ceramicMat.iridescenceThicknessRange = [180, 480];
      ceramicMat.clearcoat =
        spec.body.clearcoat !== undefined
          ? spec.body.clearcoat
          : spec.body.opacity < 0.9
            ? 0.92
            : spec.body.roughness < 0.25
              ? 0.75
              : 0.28;
      ceramicMat.clearcoatRoughness =
        spec.body.opacity < 0.9 ? 0.06 : spec.body.clearcoat !== undefined ? 0.16 : 0.24;
      ceramicMat.sheen = sheenVal;
      ceramicMat.sheenColor.set(spec.body.sheenColor || "#ffffff");
      ceramicMat.sheenRoughness = 0.4;
      ceramicMat.envMapIntensity = irid > 0.1 ? 1.18 : 1.05;
      ceramicMat.transparent = spec.body.opacity < 0.99;
      ceramicMat.opacity = spec.body.opacity;
      ceramicMat.needsUpdate = true;

      titaniumMat.color.set(spec.body.trimColor);
      titaniumMat.metalness = Math.max(0.42, Math.min(0.86, spec.body.metalness + 0.28));
      titaniumMat.roughness = Math.max(0.18, Math.min(0.36, spec.body.roughness));

      accentMat.color.set(spec.body.trimColor);
      accentMat.metalness = 0.08;
      accentMat.roughness = 0.34;

      emissiveAccentMat.color.set(spec.visor.eyeColor);
      emissiveAccentMat.emissive.set(spec.visor.eyeGlow || spec.visor.eyeColor);
      emissiveAccentMat.emissiveIntensity = 1.65;

      innerCore.visible = spec.body.opacity <= 0.85;

      if (
        shapeChanged ||
        appliedEarStyle !== spec.ears.style ||
        appliedEarScale !== spec.ears.scale ||
        appliedEarInnerColor !== spec.ears.innerColor
      ) {
        rebuildEars(spec.ears.style, spec.ears.scale, spec.ears.innerColor);
      }

      const accessories = getEffectiveAccessories(spec);
      appliedHasGlasses = accessories.includes("glasses");
      buildCustomAccessories(accessories, currentMetrics, accessoryGroup, materialSet);
      buildCustomForehead(spec.forehead, currentMetrics, isPearl, foreheadGroup);
      buildCustomOutfit(spec.outfit, currentMetrics, isPearl, outfitGroup);

      const nextArmStyle: CustomArmStyle = spec.arms?.style ?? "classic";
      if (appliedArmStyle !== nextArmStyle) {
        appliedArmStyle = nextArmStyle;
        buildCustomArms(nextArmStyle, leftArmMeshGroup, rightArmMeshGroup, materialSet);
      }

      animatedParts = buildCustomParts(spec.parts, currentMetrics, customPartAnchors);
    };

    let lastVisorKey = "";
    let lastHdrActive = -1;
    let rafId = 0;
    let idleTimerId = 0;
    let throttleTimerId = 0;
    let lastRenderMs = 0;
    let lastRenderedSig = "";
    let contextLost = false;

    const scheduleIdleCheck = (delayMs = 450) => {
      if (idleTimerId || throttleTimerId) return;
      idleTimerId = window.setTimeout(() => {
        idleTimerId = 0;
        if (!document.hidden && !contextLost && rafId === 0) {
          rafId = requestAnimationFrame(renderFrame);
        }
      }, delayMs);
    };

    const scheduleThrottled = (delayMs: number) => {
      if (throttleTimerId) return;
      if (idleTimerId) {
        window.clearTimeout(idleTimerId);
        idleTimerId = 0;
      }
      throttleTimerId = window.setTimeout(() => {
        throttleTimerId = 0;
        if (!document.hidden && !contextLost && rafId === 0) {
          rafId = requestAnimationFrame(renderFrame);
        }
      }, Math.max(12, Math.round(delayMs)));
    };

    const wakeNow = () => {
      if (document.hidden || contextLost) return;
      if (idleTimerId) {
        window.clearTimeout(idleTimerId);
        idleTimerId = 0;
      }
      if (rafId === 0 && throttleTimerId === 0) {
        rafId = requestAnimationFrame(renderFrame);
      }
    };
    bot3DWakeListeners.add(wakeNow);

    const moodSignature = (m: Bot3DPose["mood"]): string => {
      switch (m.type) {
        case "neutral":
          return `n:${Math.round(m.blink * 10)}:${Math.round(m.lookX * 100)}:${Math.round(m.lookY * 100)}:${Math.round(m.sly * 20)}`;
        case "wink":
        case "happy":
        case "sleepy":
        case "heart":
          return `${m.type}:${Math.round(m.amount * 20)}`;
        case "music":
        case "scan":
        case "thinking":
        case "rainbow":
          return `${m.type}:${Math.round(m.t * 30)}`;
      }
    };

    const renderFrame = (now = performance.now()) => {
      rafId = 0;
      if (document.hidden || contextLost) return;
      const pose = poseRef.current;
      const effectiveCustom =
        customOverrideRef.current !== undefined ? customOverrideRef.current : activeCustomPet;
      const customSig = effectiveCustom ? customPetSignature(effectiveCustom) : "";
      const propSig =
        pose.prop.type === "none"
          ? "0"
          : `${pose.prop.type}:${Math.round(pose.prop.t * 100)}:${Math.round(pose.prop.amount * 100)}`;
      const frameSig = `${renderer.domElement.width}|${pose.skin}|${pose.eyeColor}|${pose.visorLabel ?? ""}|${pose.ringAlert ? 1 : 0}|${pose.nightDim ? 1 : 0}|${pose.hdrGlow ? 1 : 0}|${Math.round((pose.hdrIntensity ?? 1) * 20)}|${customSig}|${moodSignature(pose.mood)}|${propSig}|${Math.round(pose.yaw * 20)}|${Math.round(pose.pitch * 20)}|${Math.round(pose.roll * 20)}|${Math.round(pose.dx * 500)}|${Math.round(pose.dy * 500)}|${Math.round(pose.scaleX * 500)}|${Math.round(pose.scaleY * 500)}|${Math.round(pose.earL * 50)}|${Math.round(pose.earR * 50)}|${Math.round(pose.armL * 50)}|${Math.round(pose.armR * 50)}|${Math.round(pose.workingGlow * 20)}`;

      const poseUnchanged = frameSig === lastRenderedSig;
      if (animatedParts.length === 0 && poseUnchanged) {
        scheduleIdleCheck(450);
        return;
      }
      const isIdleCustomAnim = animatedParts.length > 0 && poseUnchanged;
      const isPureGazeMove =
        !poseUnchanged &&
        animatedParts.length === 0 &&
        pose.mood.type === "neutral" &&
        pose.mood.blink === 0 &&
        pose.prop.type === "none" &&
        pose.dx === 0 &&
        pose.dy === 0 &&
        Math.abs(pose.scaleX - 1) < 0.002 &&
        Math.abs(pose.scaleY - 1) < 0.002;
      const minGapMs = isIdleCustomAnim ? 50 : isPureGazeMove ? 32 : 0;
      if (minGapMs > 0 && lastRenderMs > 0 && now - lastRenderMs < minGapMs) {
        scheduleThrottled(minGapMs - (now - lastRenderMs));
        return;
      }
      lastRenderedSig = frameSig;
      lastRenderMs = now;
      if (effectiveCustom) {
        applyCustomPet(effectiveCustom);
      } else {
        if (lastCustomSig !== "") applyCustomPet(null);
        if (appliedSkin !== pose.skin) {
          applySkin(pose.skin);
        }
      }

      rig.rotation.set(
        (pose.pitch * Math.PI) / 180,
        (pose.yaw * Math.PI) / 180,
        (pose.roll * Math.PI) / 180
      );
      rig.scale.set(pose.scaleX, pose.scaleY, pose.scaleZ);
      rig.position.set(pose.dx * 1.75, -pose.dy * 1.55, 0);

      const lift = Math.max(0, -pose.dy);
      const eyeBaseY = currentMetrics.visorY;
      const eyeBaseZ = 0.778 + currentMetrics.visorZOffset;
      if (pose.mood.type === "neutral" && !pose.visorLabel) {
        const vs = currentMetrics.visorScale;
        const cx = Math.max(-1, Math.min(1, pose.mood.lookX));
        const cy = Math.max(-1, Math.min(1, pose.mood.lookY));
        const xAmp = appliedHasGlasses ? 0.052 : 0.118;
        const yAmp = appliedHasGlasses ? 0.045 : 0.078;
        eyePlane.position.set(cx * xAmp * vs, eyeBaseY - cy * yAmp * vs, eyeBaseZ + 0.004);
        eyePlane.rotation.set(cy * 0.05, cx * 0.08, 0);
      } else {
        eyePlane.position.set(0, eyeBaseY, eyeBaseZ);
        eyePlane.rotation.set(0, 0, 0);
      }

      let eL = pose.earL;
      let eR = pose.earR;
      let aL = pose.armL;
      let aR = pose.armR;
      let aFwdL = pose.workingGlow * 0.22;
      let aFwdR = pose.workingGlow * 0.22;

      switch (pose.mood.type) {
        case "neutral": {
          const perk = -pose.mood.lookY * 0.18 - pose.mood.blink * 0.12;
          eL += perk - pose.mood.lookX * 0.16;
          eR += perk + pose.mood.lookX * 0.16;
          const sway = pose.roll * 0.015 + pose.yaw * 0.004;
          aL += Math.max(-0.25, Math.min(0.45, -sway + lift * 2.2));
          aR += Math.max(-0.25, Math.min(0.45, sway + lift * 2.2));
          aFwdL += pose.mood.lookX * 0.14;
          aFwdR -= pose.mood.lookX * 0.14;
          break;
        }
        case "wink": {
          const a = pose.mood.amount;
          eL += -0.45 * a;
          eR += 0.24 * a;
          aL += -0.1 * a;
          aR += 0.42 * a;
          aFwdR += 0.2 * a;
          break;
        }
        case "happy":
        case "heart": {
          const a = pose.mood.amount;
          eL += 0.36 * a;
          eR += 0.36 * a;
          aL += 0.62 * a + lift * 1.8;
          aR += 0.62 * a + lift * 1.8;
          aFwdL += 0.18 * a;
          aFwdR += 0.18 * a;
          break;
        }
        case "sleepy": {
          const a = pose.mood.amount;
          eL += -0.52 * a;
          eR += -0.52 * a;
          aL += -0.26 * a;
          aR += -0.26 * a;
          break;
        }
        case "music": {
          const beat = Math.sin(pose.mood.t * 2 * Math.PI);
          const bounce = Math.abs(Math.cos(pose.mood.t * 2 * Math.PI));
          const mAmp = Math.max(
            0,
            Math.min(1, (Math.abs(pose.yaw) + Math.abs(pose.roll) * 2 + Math.abs(pose.pitch) * 2) / 10)
          );
          eL += (0.14 + 0.3 * beat) * mAmp;
          eR += (0.14 - 0.3 * beat) * mAmp;
          aL += (0.38 + 0.28 * beat + 0.1 * bounce) * mAmp;
          aR += (0.38 - 0.28 * beat + 0.1 * bounce) * mAmp;
          aFwdL += 0.16 * beat * mAmp;
          aFwdR -= 0.16 * beat * mAmp;
          break;
        }
        case "scan": {
          const s = Math.sin(pose.mood.t * 2 * Math.PI);
          eL += 0.25 + 0.15 * s;
          eR += 0.25 - 0.15 * s;
          aL += 0.2;
          aR += 0.2;
          aFwdL += 0.26;
          aFwdR += 0.26;
          break;
        }
        case "thinking": {
          const s = Math.sin(pose.mood.t * 2 * Math.PI);
          eL += 0.32;
          eR += -0.18 + 0.12 * s;
          aL += 0.15 + 0.1 * s;
          aR += 0.3;
          aFwdR += 0.24;
          break;
        }
        case "rainbow": {
          const s = Math.sin(pose.mood.t * 2 * Math.PI);
          eL += 0.28 + 0.22 * s;
          eR += 0.28 - 0.22 * s;
          aL += 0.42 + 0.28 * s;
          aR += 0.42 - 0.28 * s;
          break;
        }
      }

      const clEL = Math.max(-0.8, Math.min(0.95, eL));
      const clER = Math.max(-0.8, Math.min(0.95, eR));
      const clAL = Math.max(0.0, Math.min(1.25, aL));
      const clAR = Math.max(0.0, Math.min(1.25, aR));

      leftEarPivot.rotation.set(-0.08 * clEL, 0.14 * clEL, -0.32 * clEL);
      rightEarPivot.rotation.set(-0.08 * clER, -0.14 * clER, 0.32 * clER);

      const armBaseX = currentMetrics.armX;
      const armBaseY = currentMetrics.armY - (appliedEarStyle === "headphones" ? 0.1 : 0);
      leftArmPivot.rotation.set(-aFwdL, 0.08 * clAL, -0.62 * clAL);
      rightArmPivot.rotation.set(-aFwdR, -0.08 * clAR, 0.62 * clAR);
      leftArmPivot.position.set(-armBaseX - clAL * 0.04, armBaseY + clAL * 0.06, aFwdL * 0.07);
      rightArmPivot.position.set(armBaseX + clAR * 0.04, armBaseY + clAR * 0.06, aFwdR * 0.07);

      // Update visor texture only when quantized mood/color/label changes
      let moodKey: string;
      let quantizedMood: VisorMood;
      if (pose.mood.type === "neutral") {
        const blink = Math.round(pose.mood.blink * 10) / 10;
        const sly = Math.round(pose.mood.sly * 4) / 4;
        moodKey = `n:${Math.round(blink * 10)}:${Math.round(sly * 4)}`;
        quantizedMood = { type: "neutral", blink, lookX: 0, lookY: 0, sly };
      } else if (pose.mood.type === "music") {
        const period = Math.PI / 7.5;
        const wrapped = ((pose.mood.t % period) + period) % period;
        const step = Math.round((wrapped / period) * 10) % 10;
        moodKey = `music:${step}`;
        quantizedMood = { type: "music", t: (step / 10) * period };
      } else if ("amount" in pose.mood) {
        moodKey = `${pose.mood.type}:${Math.round(pose.mood.amount * 12)}`;
        quantizedMood = pose.mood;
      } else {
        moodKey = `${pose.mood.type}:${Math.round(pose.mood.t * (pose.mood.type === "scan" ? 40 : 16))}`;
        quantizedMood = pose.mood;
      }
      const eyeHdrOn = Boolean(effectiveCustom?.visor.hdrGlow) && !pose.nightDim;
      const eyeHdrInt = eyeHdrOn
        ? Math.min(2.0, Math.max(0.5, effectiveCustom?.visor.hdrIntensity ?? 1.2))
        : 0;
      const hdrActive = !!pose.hdrGlow && !pose.nightDim;
      const hdrInt = Math.min(2.0, Math.max(0.5, pose.hdrIntensity ?? 1.0));
      const visorGlowBoost = eyeHdrOn
        ? Math.max(eyeHdrInt, hdrActive ? hdrInt : 0)
        : hdrActive
          ? hdrInt
          : 0;
      const customVisorSig = effectiveCustom
        ? `${effectiveCustom.visor.eyeColor}|${effectiveCustom.visor.eyeGlow}|${effectiveCustom.visor.eyeStyle ?? "led"}|${effectiveCustom.visor.blush ? 1 : 0}|${eyeHdrOn ? Math.round(eyeHdrInt * 20) : 0}`
        : "";
      const visorKey = `${moodKey}|${pose.eyeColor}|${pose.visorLabel ?? ""}|${pose.nightDim ? 1 : 0}|${Math.round(visorGlowBoost * 20)}|${customVisorSig}`;
      if (visorKey !== lastVisorKey) {
        const cacheable =
          !pose.visorLabel &&
          (quantizedMood.type === "neutral" || quantizedMood.type === "music");
        const cached = cacheable ? visorCache.get(visorKey) : undefined;
        if (cached) {
          visorCache.delete(visorKey);
          visorCache.set(visorKey, cached);
          visorEyeMat.map = cached;
        } else {
          const canvas = cacheable
            ? Object.assign(document.createElement("canvas"), { width: 512, height: 384 })
            : visorCanvas;
          drawVisorCanvas(
            cacheable ? canvas.getContext("2d")! : visorCtx,
            quantizedMood,
            pose.eyeColor,
            pose.visorLabel,
            pose.nightDim,
            effectiveCustom?.visor ?? null,
            visorGlowBoost
          );
          if (cacheable) {
            const tex = makeVisorTexture(canvas);
            visorCache.set(visorKey, tex);
            visorEyeMat.map = tex;
            if (visorCache.size > MAX_VISOR_CACHE) {
              const oldestKey = visorCache.keys().next().value;
              if (oldestKey !== undefined) {
                visorCache.get(oldestKey)?.dispose();
                visorCache.delete(oldestKey);
              }
            }
          } else {
            visorTex.needsUpdate = true;
            visorEyeMat.map = visorTex;
          }
        }
        lastVisorKey = visorKey;
      }

      const hdrState = (hdrActive ? Math.round(hdrInt * 20) : 0) * 1000 + (eyeHdrOn ? Math.round(eyeHdrInt * 20) : 0);
      if (hdrState !== lastHdrActive) {
        lastHdrActive = hdrState;
        const glCtx = renderer.getContext() as WebGL2RenderingContext & { drawingBufferColorSpace?: string };
        try {
          if ("drawingBufferColorSpace" in glCtx) {
            glCtx.drawingBufferColorSpace = hdrActive || eyeHdrOn ? "display-p3" : "srgb";
          }
        } catch {
          // ignore unsupported color space
        }
        renderer.toneMappingExposure = hdrActive ? 1.0 + 0.08 * hdrInt : 1.0;
        const lightBoost = 1.0 + 0.45 * hdrInt;
        keyLight.intensity = hdrActive ? 1.35 * lightBoost : 1.35;
        rimRight.intensity = hdrActive ? 1.85 * lightBoost : 1.85;
        rimLeft.intensity = hdrActive ? 1.15 * lightBoost : 1.15;
        const eyeScale = eyeHdrOn ? 1.30 + (eyeHdrInt - 0.5) * 0.42 : 1.0;
        const globalEyeScale = hdrActive ? 1.0 + 0.22 * hdrInt : 1.0;
        visorEyeMat.color.setScalar(Math.max(eyeScale, globalEyeScale));
        emissiveAccentMat.emissiveIntensity = hdrActive ? 1.65 + 1.35 * hdrInt : 1.65;
        renderer.domElement.style.filter = hdrActive
          ? `contrast(${(1.0 + 0.03 * hdrInt).toFixed(2)}) saturate(${(1.0 + 0.12 * hdrInt).toFixed(2)})`
          : "";
      }

      const hdrMul = hdrActive ? 1.0 + 0.75 * hdrInt : 1.0;
      if (pose.ringAlert) {
        amberMat.color.setRGB(1.0, 0.24, 0.2);
        amberMat.emissive.setRGB(1.0, 0.18, 0.15);
        amberMat.emissiveIntensity = (pose.nightDim ? 1.4 : 2.6) * hdrMul;
      } else {
        amberMat.color.setRGB(1.0, 0.74, 0.22);
        amberMat.emissive.setRGB(1.0, 0.64, 0.14);
        amberMat.emissiveIntensity = (1.4 + pose.workingGlow * 2.4) * (pose.nightDim ? 0.45 : 1.0) * hdrMul;
      }

      // 3D props
      cometRoot.visible = false;
      coffeeRoot.visible = false;
      skilletRoot.visible = false;

      if (pose.prop.type === "comet") {
        const { t, amount } = pose.prop;
        cometRoot.visible = true;
        const a = (t * 1.15 + 0.08) * 2 * Math.PI;
        cometHead.position.set(1.18 * Math.cos(a), 0.34 + 0.26 * Math.sin(a), 1.05 * Math.sin(a));
        cometLight.intensity = 2.0 * amount;
        cometTrail.forEach((item, i) => {
          const q = Math.max(0, t - (i + 1) * 0.018);
          const qa = (q * 1.15 + 0.08) * 2 * Math.PI;
          item.mesh.position.set(1.18 * Math.cos(qa), 0.34 + 0.26 * Math.sin(qa), 1.05 * Math.sin(qa));
          item.mat.opacity = amount * (1 - i / 11);
        });
      } else if (pose.prop.type === "coffee") {
        const { t, amount } = pose.prop;
        coffeeRoot.visible = true;
        const sip = Math.exp(-Math.pow((t - 0.55) / 0.13, 2));
        coffeeMug.position.set(0.86 - 0.14 * sip, -0.44 + 0.22 * sip, 0.52);
        coffeeMug.rotation.set(0.15, -0.35, 0.1 + 0.32 * sip);
        coffeeMug.scale.setScalar(amount);
        coffeeSteam.forEach((puff, s) => {
          const sq = (t * 1.4 + s * 0.33) % 1;
          puff.mesh.position.set(
            coffeeMug.position.x + (-0.06 + s * 0.06) + Math.sin(sq * Math.PI * 3) * 0.04,
            coffeeMug.position.y + 0.24 + sq * 0.42,
            coffeeMug.position.z
          );
          puff.mesh.scale.setScalar(0.6 + sq * 0.9);
          puff.mat.opacity = amount * Math.sin(Math.PI * sq) * 0.55;
        });
      } else if (pose.prop.type === "skillet") {
        const { t, amount } = pose.prop;
        skilletRoot.visible = true;
        const q = Math.min(1, Math.max(0, (t - 0.16) / 0.56));
        const liftCake = Math.sin(q * Math.PI);
        skilletPan.position.set(0.76, -0.46 + 0.08 * liftCake, 0.54);
        skilletPan.rotation.set(0.22, -0.25, -0.18 + 0.42 * liftCake);
        skilletPan.scale.setScalar(amount);
        skilletCake.position.set(0.76 - 0.12 * liftCake, -0.4 + 1.05 * liftCake, 0.54);
        skilletCake.rotation.set(q * 2 * Math.PI, 0.2, 0.25 * liftCake);
        skilletCake.scale.setScalar(amount);
      }

      if (animatedParts.length > 0) {
        animateCustomParts(animatedParts, now * 0.001);
      }

      renderer.render(scene, camera);
      onFrameRenderedRef.current?.(renderer.domElement);
      if (isIdleCustomAnim) {
        scheduleThrottled(50);
      } else if (isPureGazeMove) {
        scheduleThrottled(32);
      } else if (animatedParts.length > 0 || pose.mood.type !== "neutral" || pose.prop.type !== "none") {
        rafId = requestAnimationFrame(renderFrame);
      } else {
        // Check once more next frame in case motion continues; otherwise drops cleanly to idle sleep
        rafId = requestAnimationFrame(renderFrame);
      }
    };

    const initSide = Math.max(128, Math.round(size * 1.52));
    renderer.setSize(initSide, initSide, false);
    renderer.domElement.style.width = `${initSide}px`;
    renderer.domElement.style.height = `${initSide}px`;

    let recoverTimerId = 0;
    const onContextLost = (e: Event) => {
      e.preventDefault();
      contextLost = true;
      if (rafId) {
        cancelAnimationFrame(rafId);
        rafId = 0;
      }
      if (idleTimerId) {
        window.clearTimeout(idleTimerId);
        idleTimerId = 0;
      }
      if (throttleTimerId) {
        window.clearTimeout(throttleTimerId);
        throttleTimerId = 0;
      }
      if (!recoverTimerId) {
        recoverTimerId = window.setTimeout(() => {
          recoverTimerId = 0;
          setContextKey((k) => k + 1);
        }, 1500);
      }
    };
    const onContextRestored = () => {
      contextLost = false;
      if (recoverTimerId) {
        window.clearTimeout(recoverTimerId);
        recoverTimerId = 0;
      }
      setContextKey((k) => k + 1);
    };
    renderer.domElement.addEventListener("webglcontextlost", onContextLost, false);
    renderer.domElement.addEventListener("webglcontextrestored", onContextRestored, false);

    const onVisibilityChange = () => {
      if (!document.hidden && !contextLost) {
        wakeNow();
      }
    };
    document.addEventListener("visibilitychange", onVisibilityChange);

    rafId = requestAnimationFrame(renderFrame);

    return () => {
      renderer.domElement.removeEventListener("webglcontextlost", onContextLost, false);
      renderer.domElement.removeEventListener("webglcontextrestored", onContextRestored, false);
      document.removeEventListener("visibilitychange", onVisibilityChange);
      bot3DWakeListeners.delete(wakeNow);
      unsubCustom();
      if (rafId) cancelAnimationFrame(rafId);
      if (idleTimerId) window.clearTimeout(idleTimerId);
      if (throttleTimerId) window.clearTimeout(throttleTimerId);
      if (recoverTimerId) window.clearTimeout(recoverTimerId);
      rendererRef.current = null;
      scene.traverse((obj) => {
        const mesh = obj as THREE.Mesh;
        if (mesh.geometry) mesh.geometry.dispose();
        const mat = mesh.material;
        if (Array.isArray(mat)) {
          mat.forEach((m) => m.dispose());
        } else if (mat) {
          mat.dispose();
        }
      });
      capsuleShellGeo.dispose();
      pearlShellGeo.dispose();
      envTex.dispose();
      visorCache.forEach((tex) => tex.dispose());
      visorCache.clear();
      visorTex.dispose();
      renderer.dispose();
      if (renderer.domElement.parentNode === host) {
        host.removeChild(renderer.domElement);
      }
    };
  }, [poseRef, contextKey]);

  useEffect(() => {
    const r = rendererRef.current;
    if (!r) return;
    r.setPixelRatio(effectiveBotDpr(size));
    const side = Math.max(96, Math.round(size * 1.52));
    r.setSize(side, side, false);
    r.domElement.style.width = `${side}px`;
    r.domElement.style.height = `${side}px`;
    const cam = cameraRef.current;
    if (cam) {
      const ratio = side / Math.max(1, size);
      const baseHalfRad = (15 * Math.PI) / 180;
      cam.fov = (2 * Math.atan(Math.tan(baseHalfRad) * ratio) * 180) / Math.PI;
      cam.updateProjectionMatrix();
    }
    notifyBot3DPoseDirty();
  }, [size, contextKey]);

  const canvasSide = Math.max(96, Math.round(size * 1.52));
  return (
    <div
      ref={hostRef}
      style={{
        width: canvasSide,
        height: canvasSide,
        pointerEvents: "none",
        display: "flex",
        alignItems: "center",
        justifyContent: "center",
      }}
    />
  );
};

// --- Particle Overlays (Confetti, PetHearts, 2D Signature props: doze / heart / music) ---

export { ConfettiOverlay, PetHeartsOverlay, Signature2DOverlay } from "./Bot2DOverlays";
