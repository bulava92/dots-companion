import React, { useEffect, useMemo, useRef } from "react";
import * as THREE from "three";
import {
  EYE_COLORS,
  type Bot3DPose,
  type BotEyeColor,
  type BotSkin,
  type SignatureMotion,
  type VisorMood,
} from "../types/companion";
import {
  customPetSignature,
  getActiveCustomPet,
  subscribeCustomPets,
  type CustomAccessoryStyle,
  type CustomBodyShape,
  type CustomEarStyle,
  type CustomEyeStyle,
  type CustomPetSpec,
} from "../lib/customPets";
import {
  buildCustomAccessory,
  buildCustomEars,
  getBodyMetrics,
  type Bot3DMaterialSet,
  type BotBodyMetrics,
} from "../lib/bot3dCustomParts";

interface Bot3DCanvasProps {
  size: number;
  poseRef: React.MutableRefObject<Bot3DPose>;
  customPetOverride?: CustomPetSpec | null;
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

function drawRoundedRectPath(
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
  customVisor?: { eyeColor: string; eyeGlow: string; eyeStyle?: CustomEyeStyle; blush: boolean } | null
) {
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
    ctx.shadowBlur = nightDim ? 8 : 16;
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
    ctx.shadowBlur = nightDim ? 8 : 14;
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
    ctx.shadowBlur = 14;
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
    ctx.shadowBlur = 15;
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
      const cols = ["#61f5d1", "#66d9ff", "#ccadff", "#ff70c2", "#61f5d1"];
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
      const sweep = Math.sin(mood.t * 2 * Math.PI * 1.4);
      drawPill(lx + sweep * 18, ey, pw * 0.9, ph * 0.58, cyan, cyan);
      drawPill(rx + sweep * 18, ey, pw * 0.9, ph * 0.58, cyan, cyan);
      ctx.save();
      ctx.shadowColor = cyan;
      ctx.shadowBlur = 12;
      ctx.fillStyle = "rgba(115, 242, 255, 0.55)";
      ctx.fillRect(w / 2 + sweep * 80 - 3, 24, 6, 144);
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

export const Bot3DCanvas: React.FC<Bot3DCanvasProps> = ({ size, poseRef, customPetOverride }) => {
  const hostRef = useRef<HTMLDivElement | null>(null);
  const rendererRef = useRef<THREE.WebGLRenderer | null>(null);
  const customOverrideRef = useRef<CustomPetSpec | null | undefined>(customPetOverride);
  customOverrideRef.current = customPetOverride;

  useEffect(() => {
    const host = hostRef.current;
    if (!host) return;

    const renderer = new THREE.WebGLRenderer({
      alpha: true,
      antialias: true,
      powerPreference: "high-performance",
      premultipliedAlpha: true,
    });
    renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2.5));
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

    const visorCanvas = document.createElement("canvas");
    visorCanvas.width = 512;
    visorCanvas.height = 384;
    const visorCtx = visorCanvas.getContext("2d")!;
    const visorTex = new THREE.CanvasTexture(visorCanvas);
    visorTex.colorSpace = THREE.SRGBColorSpace;
    visorTex.minFilter = THREE.LinearMipmapLinearFilter;
    visorTex.magFilter = THREE.LinearFilter;
    visorTex.anisotropy = Math.min(8, renderer.capabilities.getMaxAnisotropy());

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

    // Main sculpted shell
    const shell = new THREE.Mesh(new THREE.CapsuleGeometry(0.82, 0.28, 32, 64), ceramicMat);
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
    let currentMetrics: BotBodyMetrics = getBodyMetrics("classic");

    const rebuildEars = (style: CustomEarStyle, scale: number) => {
      appliedEarStyle = style;
      appliedEarScale = scale;
      buildCustomEars(style, scale, currentMetrics, leftEarPivot, rightEarPivot, headbandGroup, materialSet);
    };
    rebuildEars("classic", 1.0);

    const accessoryGroup = new THREE.Group();
    rig.add(accessoryGroup);
    let appliedAccessory: CustomAccessoryStyle = "none";

    const rebuildAccessory = (style: CustomAccessoryStyle) => {
      appliedAccessory = style;
      buildCustomAccessory(style, currentMetrics, accessoryGroup, materialSet);
    };

    // Side titanium pod-arms
    const leftArmPivot = new THREE.Group();
    const rightArmPivot = new THREE.Group();
    for (const side of [-1, 1]) {
      const pivot = side < 0 ? leftArmPivot : rightArmPivot;
      pivot.position.set(side * 0.84, -0.04, 0);

      const podRim = new THREE.Mesh(new THREE.CapsuleGeometry(0.16, 0.28, 16, 28), titaniumMat);
      podRim.scale.set(0.4, 1.0, 0.82);
      podRim.position.set(0, -0.14, 0);
      podRim.rotation.z = side * 0.08;

      const podCap = new THREE.Mesh(new THREE.CapsuleGeometry(0.14, 0.24, 16, 24), ceramicMat);
      podCap.scale.set(0.38, 0.94, 0.78);
      podCap.position.set(side * 0.022, -0.14, 0);
      podCap.rotation.z = side * 0.08;

      pivot.add(podRim, podCap);
      rig.add(pivot);
    }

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
        applyBodyMetrics(getBodyMetrics("classic"));
        if (appliedEarStyle !== "classic" || appliedEarScale !== 1.0) rebuildEars("classic", 1.0);
        if (appliedAccessory !== "none") rebuildAccessory("none");
        if (appliedSkin) applySkin(appliedSkin);
        return;
      }
      const shapeChanged = appliedBodyShape !== spec.body.shape;
      appliedBodyShape = spec.body.shape;
      applyBodyMetrics(getBodyMetrics(spec.body.shape));

      ceramicMat.color.set(spec.body.color);
      ceramicMat.roughness = spec.body.roughness;
      ceramicMat.metalness = spec.body.metalness;
      ceramicMat.clearcoat = spec.body.opacity < 0.9 ? 0.92 : spec.body.roughness < 0.25 ? 0.75 : 0.28;
      ceramicMat.clearcoatRoughness = spec.body.opacity < 0.9 ? 0.06 : 0.24;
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

      if (shapeChanged || appliedEarStyle !== spec.ears.style || appliedEarScale !== spec.ears.scale) {
        rebuildEars(spec.ears.style, spec.ears.scale);
      }
      const nextAcc = spec.accessory ?? "none";
      if (shapeChanged || appliedAccessory !== nextAcc) rebuildAccessory(nextAcc);
    };

    let lastVisorKey = "";
    let rafId = 0;
    let lastRenderAt = 0;
    let prevYaw = 0;
    let prevPitch = 0;
    let prevRoll = 0;
    let prevDx = 0;

    const renderFrame = (now = performance.now()) => {
      rafId = 0;
      if (document.hidden) return;
      const pose = poseRef.current;
      const isIdle =
        pose.mood.type === "neutral" &&
        pose.prop.type === "none" &&
        Math.abs(pose.yaw - prevYaw) < 0.05 &&
        Math.abs(pose.pitch - prevPitch) < 0.05 &&
        Math.abs(pose.roll - prevRoll) < 0.15 &&
        Math.abs(pose.dx - prevDx) < 0.002;
      if (isIdle && now - lastRenderAt < 32) {
        rafId = requestAnimationFrame(renderFrame);
        return;
      }
      lastRenderAt = now;
      prevYaw = pose.yaw;
      prevPitch = pose.pitch;
      prevRoll = pose.roll;
      prevDx = pose.dx;
      const effectiveCustom =
        customOverrideRef.current !== undefined ? customOverrideRef.current : activeCustomPet;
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
        eyePlane.position.set(
          pose.mood.lookX * 0.118,
          eyeBaseY - pose.mood.lookY * 0.078,
          eyeBaseZ + 0.004
        );
        eyePlane.rotation.set(pose.mood.lookY * 0.05, pose.mood.lookX * 0.08, 0);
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
      const moodKey =
        pose.mood.type === "neutral"
          ? `n:${Math.round(pose.mood.blink * 10)}:${Math.round(pose.mood.sly * 4)}`
          : JSON.stringify(pose.mood);
      const customVisorSig = effectiveCustom
        ? `${effectiveCustom.visor.eyeColor}|${effectiveCustom.visor.eyeGlow}|${effectiveCustom.visor.eyeStyle ?? "led"}|${effectiveCustom.visor.blush ? 1 : 0}`
        : "";
      const visorKey = `${moodKey}|${pose.eyeColor}|${pose.visorLabel ?? ""}|${pose.nightDim ? 1 : 0}|${customVisorSig}`;
      if (visorKey !== lastVisorKey) {
        const quantizedMood: VisorMood =
          pose.mood.type === "neutral"
            ? {
                type: "neutral",
                blink: Math.round(pose.mood.blink * 10) / 10,
                lookX: 0,
                lookY: 0,
                sly: Math.round(pose.mood.sly * 4) / 4,
              }
            : pose.mood;
        drawVisorCanvas(
          visorCtx,
          quantizedMood,
          pose.eyeColor,
          pose.visorLabel,
          pose.nightDim,
          effectiveCustom?.visor ?? null
        );
        visorTex.needsUpdate = true;
        lastVisorKey = visorKey;
      }

      if (pose.ringAlert) {
        amberMat.color.setRGB(1.0, 0.24, 0.2);
        amberMat.emissive.setRGB(1.0, 0.18, 0.15);
        amberMat.emissiveIntensity = pose.nightDim ? 1.4 : 2.6;
      } else {
        amberMat.color.setRGB(1.0, 0.74, 0.22);
        amberMat.emissive.setRGB(1.0, 0.64, 0.14);
        amberMat.emissiveIntensity = (1.4 + pose.workingGlow * 2.4) * (pose.nightDim ? 0.45 : 1.0);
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

      renderer.render(scene, camera);
      rafId = requestAnimationFrame(renderFrame);
    };

    const initSide = Math.max(128, Math.round(size * 1.52));
    renderer.setSize(initSide, initSide, false);
    renderer.domElement.style.width = `${initSide}px`;
    renderer.domElement.style.height = `${initSide}px`;

    const onVisibilityChange = () => {
      if (!document.hidden && rafId === 0) {
        rafId = requestAnimationFrame(renderFrame);
      }
    };
    document.addEventListener("visibilitychange", onVisibilityChange);

    rafId = requestAnimationFrame(renderFrame);

    return () => {
      document.removeEventListener("visibilitychange", onVisibilityChange);
      unsubCustom();
      if (rafId) cancelAnimationFrame(rafId);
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
      envTex.dispose();
      visorTex.dispose();
      renderer.dispose();
      if (renderer.domElement.parentNode === host) {
        host.removeChild(renderer.domElement);
      }
    };
  }, [poseRef]);

  useEffect(() => {
    const r = rendererRef.current;
    if (!r) return;
    const side = Math.max(128, Math.round(size * 1.52));
    r.setSize(side, side, false);
    r.domElement.style.width = `${side}px`;
    r.domElement.style.height = `${side}px`;
  }, [size]);

  const canvasSide = Math.max(128, Math.round(size * 1.52));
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

function hash01(i: number, k: number): number {
  const v = Math.sin(i * 12.9898 + k * 78.233) * 43758.5453;
  return v - Math.floor(v);
}

function smoothstep(a: number, b: number, x: number): number {
  const t = Math.min(1, Math.max(0, (x - a) / (b - a)));
  return t * t * (3 - 2 * t);
}

export const ConfettiOverlay: React.FC<{ size: number; active: boolean }> = ({ size, active }) => {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);

  useEffect(() => {
    if (!active) return;
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    const k = Math.min(1, Math.max(0.56, size / 96));
    const colors = ["#b87aff", "#5ce8c6", "#ffda47", "#ff6ea6", "#ff9e44", "#5cdbff", "#ccb0fa"];
    const start = performance.now();
    let raf = 0;

    const draw = (now: number) => {
      const T = (now - start) / 1000;
      const t = T / 1.75;
      ctx.clearRect(0, 0, 240, 240);
      if (t >= 1) return;

      const cx = 120;
      const cy = 120;
      if (T < 0.32) {
        const q = T / 0.32;
        ctx.save();
        ctx.globalAlpha = (1 - q) * 0.55;
        ctx.strokeStyle = "#dbc7ff";
        ctx.lineWidth = Math.max(0.8, 2.2 * (1 - q));
        const r = (10 + 34 * (1 - Math.pow(1 - q, 3))) * k;
        ctx.beginPath();
        ctx.arc(cx, cy, r, 0, Math.PI * 2);
        ctx.stroke();
        ctx.restore();
      }

      const drag = 2.3;
      const gravity = 78 * k;
      const decay = (1 - Math.exp(-drag * T)) / drag;
      for (let i = 0; i < 34; i++) {
        const r1 = hash01(i, 1);
        const r2 = hash01(i, 2);
        const r3 = hash01(i, 3);
        const r4 = hash01(i, 4);
        const a = -Math.PI / 2 + (r1 - 0.5) * Math.PI * 1.3;
        const speed = (92 + 78 * r2) * k;
        const vx = Math.cos(a) * speed;
        const vy = Math.sin(a) * speed - 26 * k;
        const x = cx + vx * decay + Math.sin(T * (4 + 3 * r3) + r4 * 6) * 3 * k * T;
        const y = cy + vy * decay + 0.5 * gravity * T * T;
        const alpha = Math.min(1, T * 14) * (1 - smoothstep(0.62, 1, t + r4 * 0.08));
        if (alpha <= 0.01) continue;

        ctx.save();
        ctx.globalAlpha = alpha;
        ctx.translate(x, y);
        ctx.rotate(((r3 * 360 + T * (r4 > 0.5 ? 420 : -360)) * Math.PI) / 180);
        ctx.scale(Math.max(0.18, Math.abs(Math.cos(T * (5 + 5 * r2) + r1 * 3))), 1);
        const color = colors[i % colors.length];
        ctx.fillStyle = color;

        if (i % 5 === 0) {
          const d = 4.6 * k;
          ctx.beginPath();
          ctx.arc(0, 0, d / 2, 0, Math.PI * 2);
          ctx.fill();
        } else if (i % 5 === 1) {
          const s = 5 * k;
          ctx.fillStyle = "#ffdf4d";
          ctx.beginPath();
          ctx.moveTo(0, -s);
          ctx.lineTo(s * 0.28, -s * 0.28);
          ctx.lineTo(s, 0);
          ctx.lineTo(s * 0.28, s * 0.28);
          ctx.lineTo(0, s);
          ctx.lineTo(-s * 0.28, s * 0.28);
          ctx.lineTo(-s, 0);
          ctx.lineTo(-s * 0.28, -s * 0.28);
          ctx.closePath();
          ctx.fill();
        } else {
          const w = (i % 3 === 0 ? 3.2 : 4.0) * k;
          const h = (i % 3 === 0 ? 9.0 : 7.0) * k;
          drawRoundedRectPath(ctx, -w / 2, -h / 2, w, h, 1.2 * k);
          ctx.fill();
        }
        ctx.restore();
      }
      raf = requestAnimationFrame(draw);
    };

    raf = requestAnimationFrame(draw);
    return () => cancelAnimationFrame(raf);
  }, [active, size]);

  if (!active) return null;
  return (
    <canvas
      ref={canvasRef}
      width={240}
      height={240}
      style={{
        position: "absolute",
        left: "50%",
        top: "50%",
        transform: `translate(-50%, calc(-50% - ${size * 0.12}px))`,
        pointerEvents: "none",
      }}
    />
  );
};

export const PetHeartsOverlay: React.FC<{ size: number; active: boolean }> = ({ size, active }) => {
  const items = useMemo(
    () => [
      { sym: "♥", color: "#ff72aa", dx: -22, lift: 40, scale: 0.92, sway: 5, delay: 0 },
      { sym: "✦", color: "#ffd84d", dx: 4, lift: 50, scale: 0.86, sway: -4, delay: 70 },
      { sym: "♥", color: "#cca6ff", dx: 22, lift: 36, scale: 0.84, sway: 6, delay: 120 },
      { sym: "♥", color: "#ff85c7", dx: -9, lift: 54, scale: 0.74, sway: -5, delay: 200 },
      { sym: "✦", color: "#61f0d1", dx: 15, lift: 44, scale: 0.78, sway: 4, delay: 260 },
      { sym: "♥", color: "#ff72aa", dx: 2, lift: 58, scale: 0.66, sway: -3, delay: 330 },
    ],
    []
  );
  if (!active) return null;
  const k = Math.min(1, Math.max(0.56, size / 96));

  return (
    <div
      style={{
        position: "absolute",
        left: "50%",
        top: "50%",
        width: 1,
        height: 1,
        transform: `translate(-50%, calc(-50% - ${size * 0.22}px))`,
        pointerEvents: "none",
      }}
    >
      {items.map((item, idx) => (
        <span
          key={idx}
          className="pet-heart-particle"
          style={
            {
              color: item.color,
              fontSize: `${15 * item.scale * k}px`,
              animationDelay: `${item.delay}ms`,
              "--dx": `${item.dx * k}px`,
              "--lift": `${-item.lift * k}px`,
              "--sway": `${item.sway * k}px`,
            } as React.CSSProperties
          }
        >
          {item.sym}
        </span>
      ))}
    </div>
  );
};

export const Signature2DOverlay: React.FC<{
  motion: SignatureMotion | null;
  size: number;
}> = ({ motion, size }) => {
  if (!motion || (motion !== "doze" && motion !== "heart" && motion !== "music")) {
    return null;
  }
  const k = Math.min(1, Math.max(0.65, size / 96));
  if (motion === "doze") {
    return (
      <div className="sig-2d-layer" style={{ pointerEvents: "none" }}>
        {[0, 1, 2].map((i) => (
          <span
            key={i}
            className="sig-zzz"
            style={{
              fontSize: `${(13 + i * 2) * k}px`,
              animationDelay: `${i * 380}ms`,
              color: i % 2 === 0 ? "#c9b0fa" : "#8fa8ff",
            }}
          >
            Z
          </span>
        ))}
      </div>
    );
  }
  if (motion === "heart") {
    return (
      <div className="sig-2d-layer" style={{ pointerEvents: "none" }}>
        {[0, 1, 2, 3].map((i) => (
          <span
            key={i}
            className="sig-kiss-heart"
            style={{
              fontSize: `${(14 + (i % 2) * 4) * k}px`,
              animationDelay: `${140 + i * 210}ms`,
              color: i % 2 === 0 ? "#ff72aa" : "#d1a6ff",
            }}
          >
            ♥
          </span>
        ))}
      </div>
    );
  }
  return (
    <div className="sig-2d-layer" style={{ pointerEvents: "none" }}>
      {["♪", "♫", "♪", "♬"].map((n, i) => (
        <span
          key={i}
          className="sig-music-note"
          style={{
            fontSize: `${15 * k}px`,
            animationDelay: `${i * 260}ms`,
            color: ["#61f5d1", "#c9b0fa", "#73f2ff", "#ff70c2"][i],
            ["--side" as string]: i % 2 === 0 ? "1" : "-1",
          }}
        >
          {n}
        </span>
      ))}
    </div>
  );
};
