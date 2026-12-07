import * as THREE from "three";
import { RoundedBoxGeometry } from "three/examples/jsm/geometries/RoundedBoxGeometry.js";
import type { CustomAccessoryStyle, CustomBodyShape, CustomEarStyle } from "./customPets";

export interface BotBodyMetrics {
  shellScale: [number, number, number];
  topY: number;
  sideX: number;
  frontZ: number;
  backAccentZ: number;
  visorY: number;
  visorZOffset: number;
  visorScale: number;
  topRingPos: [number, number, number];
  armX: number;
  armY: number;
  earAnchorX: number;
  earAnchorY: number;
  earAnchorZ: number;
  headphoneX: number;
  headphoneY: number;
  headphoneTopY: number;
}

export function getBodyMetrics(shape: CustomBodyShape): BotBodyMetrics {
  switch (shape) {
    case "round":
      return {
        shellScale: [1.08, 0.86, 0.88],
        topY: 0.846,
        sideX: 0.886,
        frontZ: 0.722,
        backAccentZ: -0.715,
        visorY: 0.12,
        visorZOffset: 0.032,
        visorScale: 1.02,
        topRingPos: [0, 0.755, 0.31],
        armX: 0.875,
        armY: -0.06,
        earAnchorX: 0.45,
        earAnchorY: 0.62,
        earAnchorZ: -0.02,
        headphoneX: 0.85,
        headphoneY: 0.18,
        headphoneTopY: 0.892,
      };
    case "tall":
      return {
        shellScale: [0.94, 1.08, 0.84],
        topY: 1.057,
        sideX: 0.771,
        frontZ: 0.689,
        backAccentZ: -0.685,
        visorY: 0.24,
        visorZOffset: 0.032,
        visorScale: 0.95,
        topRingPos: [0, 0.945, 0.31],
        armX: 0.765,
        armY: -0.06,
        earAnchorX: 0.39,
        earAnchorY: 0.75,
        earAnchorZ: -0.02,
        headphoneX: 0.745,
        headphoneY: 0.28,
        headphoneTopY: 1.102,
      };
    case "chibi":
      return {
        shellScale: [1.12, 0.8, 0.86],
        topY: 0.788,
        sideX: 0.918,
        frontZ: 0.705,
        backAccentZ: -0.7,
        visorY: 0.1,
        visorZOffset: 0.026,
        visorScale: 1.06,
        topRingPos: [0, 0.705, 0.305],
        armX: 0.905,
        armY: -0.08,
        earAnchorX: 0.47,
        earAnchorY: 0.57,
        earAnchorZ: -0.02,
        headphoneX: 0.88,
        headphoneY: 0.16,
        headphoneTopY: 0.835,
      };
    case "pearl":
      return {
        shellScale: [1.02, 0.96, 0.92],
        topY: 0.787,
        sideX: 0.836,
        frontZ: 0.754,
        backAccentZ: -0.745,
        visorY: 0.08,
        visorZOffset: 0.045,
        visorScale: 1.0,
        topRingPos: [0, 0.72, 0.29],
        armX: 0.81,
        armY: -0.04,
        earAnchorX: 0.42,
        earAnchorY: 0.56,
        earAnchorZ: -0.02,
        headphoneX: 0.81,
        headphoneY: 0.16,
        headphoneTopY: 0.84,
      };
    case "classic":
    default:
      return {
        shellScale: [1.04, 0.94, 0.86],
        topY: 0.922,
        sideX: 0.853,
        frontZ: 0.705,
        backAccentZ: -0.7,
        visorY: 0.16,
        visorZOffset: 0.0,
        visorScale: 1.0,
        topRingPos: [0, 0.82, 0.32],
        armX: 0.84,
        armY: -0.04,
        earAnchorX: 0.42,
        earAnchorY: 0.68,
        earAnchorZ: -0.02,
        headphoneX: 0.82,
        headphoneY: 0.22,
        headphoneTopY: 0.968,
      };
  }
}

export interface Bot3DMaterialSet {
  ceramic: THREE.MeshPhysicalMaterial;
  titanium: THREE.MeshStandardMaterial;
  accent: THREE.MeshPhysicalMaterial;
  cushion: THREE.MeshStandardMaterial;
  emissiveAccent: THREE.MeshStandardMaterial;
}

const UP = new THREE.Vector3(0, 1, 0);

export function alignYAxis(obj: THREE.Object3D, dx: number, dy: number, dz: number) {
  const v = new THREE.Vector3(dx, dy, dz);
  const len = v.length();
  if (len < 0.0001) return;
  v.divideScalar(len);
  obj.quaternion.setFromUnitVectors(UP, v);
}

export function addTubeSegment(
  p0: THREE.Vector3,
  p1: THREE.Vector3,
  radius: number,
  scaleZ: number,
  material: THREE.Material,
  parent: THREE.Group
) {
  const dir = new THREE.Vector3().subVectors(p1, p0);
  const dist = dir.length();
  if (dist < 0.0005) return;
  const mesh = new THREE.Mesh(new THREE.CapsuleGeometry(radius, dist, 10, 20), material);
  mesh.position.addVectors(p0, p1).multiplyScalar(0.5);
  alignYAxis(mesh, dir.x, dir.y, dir.z);
  if (scaleZ !== 1) mesh.scale.set(1, 1, scaleZ);
  parent.add(mesh);
}

export function disposeGroupChildren(group: THREE.Group) {
  const disposedMats = new Set<THREE.Material>();
  while (group.children.length > 0) {
    const child = group.children[0];
    group.remove(child);
    child.traverse((obj) => {
      const mesh = obj as THREE.Mesh;
      if (mesh.geometry) {
        mesh.geometry.dispose();
      }
      if (mesh.material) {
        const mats = Array.isArray(mesh.material) ? mesh.material : [mesh.material];
        for (const m of mats) {
          if (m.userData?.ownedMaterial && !disposedMats.has(m)) {
            disposedMats.add(m);
            m.dispose();
          }
        }
      }
    });
  }
}

export function ownMat<T extends THREE.Material>(mat: T): T {
  mat.userData = { ...(mat.userData || {}), ownedMaterial: true };
  return mat;
}

function buildHeadphones(scale: number, metrics: BotBodyMetrics, parent: THREE.Group, mats: Bot3DMaterialSet) {
  const cupScale = 0.88 + 0.16 * Math.max(0.7, Math.min(1.5, scale));
  const cupX = metrics.headphoneX;
  const cupY = metrics.headphoneY;
  const bandZ = -0.02;
  const archRx = cupX + 0.072 * cupScale;
  const archRy = metrics.headphoneTopY - cupY + 0.02 * (cupScale - 1);

  // 1. Elliptical metallic headband arch
  const steps = 26;
  let prevPt: THREE.Vector3 | null = null;
  for (let i = 0; i <= steps; i++) {
    const t = i / steps;
    const ang = -0.02 + t * (Math.PI + 0.04);
    const pt = new THREE.Vector3(Math.cos(ang) * archRx, cupY + Math.sin(ang) * archRy, bandZ);
    if (prevPt) addTubeSegment(prevPt, pt, 0.028, 2.15, mats.titanium, parent);
    prevPt = pt;
  }

  // 2. Soft dark-matte top cushion pad along upper arch underside
  const padSteps = 12;
  let prevPad: THREE.Vector3 | null = null;
  for (let i = 0; i <= padSteps; i++) {
    const t = i / padSteps;
    const ang = Math.PI * (0.24 + 0.52 * t);
    const pt = new THREE.Vector3(Math.cos(ang) * (archRx - 0.03), cupY + Math.sin(ang) * (archRy - 0.028), bandZ);
    if (prevPad) addTubeSegment(prevPad, pt, 0.031, 1.95, mats.cushion, parent);
    prevPad = pt;
  }

  // 3. Sculpted Over-Ear Cups (Left & Right)
  // Note: Three.js TorusGeometry lies in XY plane (hole along Z), so rotateY(Math.PI/2) puts hole along X!
  for (const side of [-1, 1]) {
    const cupRoot = new THREE.Group();
    cupRoot.position.set(side * cupX, cupY, bandZ);
    cupRoot.rotation.set(0, 0, side * 0.1);
    cupRoot.scale.setScalar(cupScale);

    // Swivel yoke & hinge cap
    const yoke = new THREE.Mesh(new THREE.CylinderGeometry(0.024, 0.024, 0.14, 16), mats.titanium);
    yoke.position.set(side * 0.072, 0.2, 0);
    yoke.rotation.z = -side * 0.06;
    cupRoot.add(yoke);

    const hinge = new THREE.Mesh(new THREE.SphereGeometry(0.034, 16, 14), mats.titanium);
    hinge.position.set(side * 0.076, 0.26, 0);
    cupRoot.add(hinge);

    // Plush ear cushion
    const cushion = new THREE.Mesh(new THREE.TorusGeometry(0.16, 0.06, 18, 36), mats.cushion);
    cushion.rotation.y = Math.PI / 2;
    cushion.scale.set(1.0, 1.14, 0.88);
    cushion.position.set(side * 0.015, 0, 0);
    cupRoot.add(cushion);

    // Sculpted outer earcup shell
    const housing = new THREE.Mesh(new THREE.SphereGeometry(0.212, 32, 24), mats.ceramic);
    housing.scale.set(0.48, 1.14, 0.98);
    housing.position.set(side * 0.08, 0, 0);
    cupRoot.add(housing);

    // Brushed metallic outer bezel ring
    const rim = new THREE.Mesh(new THREE.TorusGeometry(0.184, 0.022, 14, 36), mats.titanium);
    rim.rotation.y = Math.PI / 2;
    rim.scale.set(0.96, 1.12, 1.0);
    rim.position.set(side * 0.136, 0, 0);
    cupRoot.add(rim);

    // Matte dark acoustic face disc
    const disc = new THREE.Mesh(new THREE.CylinderGeometry(0.164, 0.164, 0.022, 32), mats.cushion);
    disc.rotation.z = Math.PI / 2;
    disc.scale.set(1.1, 1.0, 0.94);
    disc.position.set(side * 0.145, 0, 0);
    cupRoot.add(disc);

    // Glowing neon LED accent ring
    const ledRing = new THREE.Mesh(new THREE.TorusGeometry(0.116, 0.015, 14, 36), mats.emissiveAccent);
    ledRing.rotation.y = Math.PI / 2;
    ledRing.scale.set(0.94, 1.1, 1.0);
    ledRing.position.set(side * 0.16, 0, 0);
    cupRoot.add(ledRing);

    // Center metallic medallion
    const badge = new THREE.Mesh(new THREE.CylinderGeometry(0.048, 0.048, 0.018, 20), mats.titanium);
    badge.rotation.z = Math.PI / 2;
    badge.position.set(side * 0.158, 0, 0);
    cupRoot.add(badge);

    parent.add(cupRoot);
  }
}

export function buildCustomEars(
  style: CustomEarStyle,
  scale: number,
  metrics: BotBodyMetrics,
  leftPivot: THREE.Group,
  rightPivot: THREE.Group,
  headbandGroup: THREE.Group,
  mats: Bot3DMaterialSet,
  innerColor?: string
) {
  disposeGroupChildren(leftPivot);
  disposeGroupChildren(rightPivot);
  disposeGroupChildren(headbandGroup);

  const s = Math.max(0.7, Math.min(1.5, scale));
  if (style === "headphones") {
    buildHeadphones(s, metrics, headbandGroup, mats);
    return;
  }

  const earInnerMat: THREE.Material = innerColor
    ? ownMat(
        new THREE.MeshPhysicalMaterial({
          color: innerColor,
          roughness: 0.5,
          metalness: 0.04,
          sheen: 0.65,
          sheenColor: new THREE.Color(0xebd9ff),
          sheenRoughness: 0.4,
        })
      )
    : mats.accent;

  for (const side of [-1, 1]) {
    const pivot = side < 0 ? leftPivot : rightPivot;
    pivot.position.set(side * metrics.earAnchorX, metrics.earAnchorY, metrics.earAnchorZ);
    pivot.scale.setScalar(s);

    if (style === "none") continue;

    if (style === "classic") {
      const ear = new THREE.Mesh(new RoundedBoxGeometry(0.4, 0.34, 0.28, 4, 0.1), mats.ceramic);
      ear.position.set(side * 0.04, 0.1, 0);
      ear.rotation.set(-0.1, side * 0.2, -side * 0.34);
      pivot.add(ear);
    } else if (style === "cat") {
      const root = new THREE.Group();
      root.position.set(side * 0.05, 0.02, 0.01);
      root.rotation.set(-0.07, side * 0.2, -side * 0.36);

      const outer = new THREE.Mesh(new THREE.CylinderGeometry(0.044, 0.215, 0.42, 32), mats.ceramic);
      outer.scale.set(1.06, 1.0, 0.46);
      outer.position.set(0, 0.18, 0);
      root.add(outer);

      const tipCap = new THREE.Mesh(new THREE.SphereGeometry(0.045, 20, 16), mats.ceramic);
      tipCap.scale.set(1.06, 0.92, 0.46);
      tipCap.position.set(0, 0.39, 0);
      root.add(tipCap);

      const inner = new THREE.Mesh(new THREE.CylinderGeometry(0.024, 0.135, 0.27, 28), earInnerMat);
      inner.scale.set(0.95, 1.0, 0.28);
      inner.position.set(0, 0.145, 0.048);
      root.add(inner);

      const innerTip = new THREE.Mesh(new THREE.SphereGeometry(0.024, 16, 12), earInnerMat);
      innerTip.scale.set(0.95, 0.9, 0.28);
      innerTip.position.set(0, 0.28, 0.044);
      root.add(innerTip);

      pivot.add(root);
    } else if (style === "bunny") {
      const base = new THREE.Group();
      base.position.set(side * 0.02, 0.04, -0.02);
      const tiltZ = side > 0 ? -0.26 : 0.13;
      const tiltX = side > 0 ? 0.12 : -0.06;
      base.rotation.set(tiltX, side * 0.14, tiltZ);

      const ear = new THREE.Mesh(new THREE.CapsuleGeometry(0.124, 0.47, 16, 28), mats.ceramic);
      ear.scale.set(1.02, 1.0, 0.44);
      ear.position.set(0, 0.31, 0);
      base.add(ear);

      const inner = new THREE.Mesh(new THREE.CapsuleGeometry(0.068, 0.4, 14, 24), earInnerMat);
      inner.scale.set(0.96, 1.0, 0.22);
      inner.position.set(0, 0.29, 0.043);
      base.add(inner);

      pivot.add(base);
    } else if (style === "fox") {
      const root = new THREE.Group();
      root.position.set(side * 0.05, 0.01, -0.02);
      root.rotation.set(-0.08, side * 0.18, -side * 0.46);

      const lower = new THREE.Mesh(new THREE.CylinderGeometry(0.09, 0.235, 0.36, 32), mats.ceramic);
      lower.scale.set(1.1, 1.0, 0.4);
      lower.position.set(0, 0.16, 0);
      root.add(lower);

      const tip = new THREE.Mesh(new THREE.CylinderGeometry(0.024, 0.092, 0.21, 28), mats.titanium);
      tip.scale.set(1.1, 1.0, 0.4);
      tip.position.set(0, 0.44, 0);
      root.add(tip);

      const tipBall = new THREE.Mesh(new THREE.SphereGeometry(0.024, 16, 14), mats.titanium);
      tipBall.scale.set(1.1, 1.0, 0.4);
      tipBall.position.set(0, 0.545, 0);
      root.add(tipBall);

      const inner = new THREE.Mesh(new THREE.CylinderGeometry(0.02, 0.125, 0.27, 24), earInnerMat);
      inner.scale.set(0.92, 1.0, 0.24);
      inner.position.set(0, 0.145, 0.048);
      root.add(inner);

      pivot.add(root);
    } else if (style === "bear") {
      const root = new THREE.Group();
      root.position.set(side * 0.07, 0.11, -0.02);
      root.rotation.set(-0.08, side * 0.18, -side * 0.32);

      const outer = new THREE.Mesh(new THREE.SphereGeometry(0.215, 28, 22), mats.ceramic);
      outer.scale.set(1.06, 0.96, 0.48);
      root.add(outer);

      const inner = new THREE.Mesh(new THREE.SphereGeometry(0.132, 22, 18), earInnerMat);
      inner.scale.set(1.0, 0.92, 0.3);
      inner.position.set(0, -0.01, 0.068);
      root.add(inner);

      pivot.add(root);
    } else if (style === "antenna") {
      const root = new THREE.Group();
      root.position.set(side * 0.02, 0.02, -0.01);
      root.rotation.set(0.05, 0, -side * 0.24);

      const socket = new THREE.Mesh(new THREE.CylinderGeometry(0.072, 0.072, 0.065, 24), mats.titanium);
      socket.position.set(0, 0.02, 0);
      root.add(socket);

      const mast = new THREE.Mesh(new THREE.CylinderGeometry(0.014, 0.028, 0.4, 20), mats.titanium);
      mast.position.set(0, 0.22, 0);
      root.add(mast);

      for (const ry of [0.15, 0.25]) {
        const collar = new THREE.Mesh(new THREE.TorusGeometry(0.03, 0.008, 12, 20), mats.accent);
        collar.rotation.x = Math.PI / 2;
        collar.position.set(0, ry, 0);
        root.add(collar);
      }

      const orb = new THREE.Mesh(new THREE.SphereGeometry(0.07, 22, 18), mats.emissiveAccent);
      orb.position.set(0, 0.435, 0);
      root.add(orb);

      const orbit = new THREE.Mesh(new THREE.TorusGeometry(0.105, 0.011, 12, 28), mats.titanium);
      orbit.rotation.set(Math.PI / 2 + 0.38, 0, side * 0.35);
      orbit.position.set(0, 0.435, 0);
      root.add(orbit);

      pivot.add(root);
    } else if (style === "horns") {
      const root = new THREE.Group();
      root.position.set(side * 0.04, 0.02, 0.04);
      root.rotation.set(0.1, side * 0.14, 0);

      const cuff = new THREE.Mesh(new THREE.TorusGeometry(0.105, 0.022, 14, 24), mats.titanium);
      cuff.rotation.set(Math.PI / 2 + 0.08, 0, -side * 0.52);
      cuff.position.set(side * 0.02, 0.04, 0);
      root.add(cuff);

      const pts: [THREE.Vector3, number][] = [
        [new THREE.Vector3(0, 0.01, 0), 0.102],
        [new THREE.Vector3(side * 0.11, 0.1, 0.02), 0.082],
        [new THREE.Vector3(side * 0.19, 0.21, 0.03), 0.058],
        [new THREE.Vector3(side * 0.21, 0.34, 0.02), 0.034],
        [new THREE.Vector3(side * 0.165, 0.44, 0.01), 0.012],
      ];
      for (let i = 0; i < pts.length - 1; i++) {
        const [p0, r0] = pts[i];
        const [p1, r1] = pts[i + 1];
        const dir = new THREE.Vector3().subVectors(p1, p0);
        const dist = dir.length();
        const seg = new THREE.Mesh(new THREE.CylinderGeometry(r1, r0, dist, 24), mats.accent);
        seg.position.addVectors(p0, p1).multiplyScalar(0.5);
        alignYAxis(seg, dir.x, dir.y, dir.z);
        root.add(seg);

        const joint = new THREE.Mesh(new THREE.SphereGeometry(r1, 16, 14), mats.accent);
        joint.position.copy(p1);
        root.add(joint);
      }
      pivot.add(root);
    }
  }
}

export function appendV1Accessory(
  style: CustomAccessoryStyle,
  metrics: BotBodyMetrics,
  parent: THREE.Group,
  mats: Bot3DMaterialSet
) {
  const topY = metrics.topY;

  if (style === "none") return;

  if (style === "halo") {
    const haloRoot = new THREE.Group();
    haloRoot.position.set(0, topY + 0.24, -0.02);
    haloRoot.rotation.set(-0.14, 0, 0);

    const coreMat = ownMat(
      new THREE.MeshStandardMaterial({
        color: 0xffeb8f,
        emissive: 0xffd65c,
        emissiveIntensity: 1.65,
        roughness: 0.2,
      })
    );
    const core = new THREE.Mesh(new THREE.TorusGeometry(0.38, 0.022, 16, 56), coreMat);
    core.rotation.x = Math.PI / 2;
    haloRoot.add(core);

    const auraMat = ownMat(
      new THREE.MeshBasicMaterial({
        color: 0xffdc6b,
        transparent: true,
        opacity: 0.24,
        depthWrite: false,
      })
    );
    const aura = new THREE.Mesh(new THREE.TorusGeometry(0.38, 0.044, 14, 48), auraMat);
    aura.rotation.x = Math.PI / 2;
    haloRoot.add(aura);

    parent.add(haloRoot);
  } else if (style === "crown") {
    const crownRoot = new THREE.Group();
    crownRoot.position.set(0, topY - 0.01, 0.02);
    crownRoot.rotation.set(0.08, 0, 0);

    const goldMat = ownMat(new THREE.MeshStandardMaterial({ color: 0xffd147, metalness: 0.9, roughness: 0.18 }));
    const velvetMat = ownMat(new THREE.MeshStandardMaterial({ color: 0x75142e, metalness: 0.04, roughness: 0.82 }));

    const band = new THREE.Mesh(new THREE.CylinderGeometry(0.245, 0.205, 0.125, 40), goldMat);
    band.position.set(0, 0.062, 0);
    crownRoot.add(band);

    const botRim = new THREE.Mesh(new THREE.TorusGeometry(0.208, 0.022, 14, 40), goldMat);
    botRim.rotation.x = Math.PI / 2;
    botRim.position.set(0, 0.01, 0);
    crownRoot.add(botRim);

    const topRim = new THREE.Mesh(new THREE.TorusGeometry(0.242, 0.016, 14, 40), goldMat);
    topRim.rotation.x = Math.PI / 2;
    topRim.position.set(0, 0.124, 0);
    crownRoot.add(topRim);

    const cap = new THREE.Mesh(new THREE.SphereGeometry(0.2, 24, 16), velvetMat);
    cap.scale.set(1.0, 0.52, 1.0);
    cap.position.set(0, 0.11, 0);
    crownRoot.add(cap);

    for (let i = 0; i < 5; i++) {
      const ang = (i * Math.PI * 2) / 5;
      const sx = Math.sin(ang) * 0.232;
      const sz = Math.cos(ang) * 0.232;
      const isFront = i === 0;
      const h = isFront ? 0.165 : 0.135;

      const prong = new THREE.Mesh(new THREE.CylinderGeometry(0.012, 0.056, h, 16), goldMat);
      prong.position.set(sx, 0.12 + h * 0.45, sz);
      prong.rotation.set(Math.cos(ang) * 0.16, 0, -Math.sin(ang) * 0.16);
      crownRoot.add(prong);

      const pearl = new THREE.Mesh(new THREE.SphereGeometry(isFront ? 0.03 : 0.024, 16, 14), goldMat);
      pearl.position.set(sx * 1.07, 0.12 + h * 0.94, sz * 1.07);
      crownRoot.add(pearl);
    }

    for (const deg of [-38, 0, 38]) {
      const rad = (deg * Math.PI) / 180;
      const gem = new THREE.Mesh(new THREE.SphereGeometry(deg === 0 ? 0.028 : 0.022, 16, 14), mats.emissiveAccent);
      gem.position.set(Math.sin(rad) * 0.228, 0.065, Math.cos(rad) * 0.228);
      gem.scale.set(1, 1.15, 0.65);
      crownRoot.add(gem);
    }

    parent.add(crownRoot);
  } else if (style === "bow") {
    const bowRoot = new THREE.Group();
    bowRoot.position.set(0, topY + 0.005, 0.21);
    bowRoot.rotation.set(-0.22, 0, 0);
    bowRoot.scale.setScalar(1.16);

    for (const side of [-1, 1]) {
      const loop = new THREE.Mesh(new THREE.SphereGeometry(0.145, 28, 22), mats.accent);
      loop.scale.set(1.34, 0.9, 0.56);
      loop.position.set(side * 0.175, 0.04, 0);
      loop.rotation.set(0.06, -side * 0.22, side * 0.22);
      bowRoot.add(loop);

      const fold = new THREE.Mesh(new THREE.CapsuleGeometry(0.018, 0.074, 8, 14), mats.accent);
      fold.position.set(side * 0.095, 0.032, 0.066);
      fold.rotation.z = Math.PI / 2 + side * 0.2;
      bowRoot.add(fold);

      const tail = new THREE.Mesh(new THREE.CapsuleGeometry(0.048, 0.134, 10, 18), mats.accent);
      tail.scale.set(1.05, 1.0, 0.34);
      tail.position.set(side * 0.105, -0.085, -0.02);
      tail.rotation.set(-0.18, 0, side * 0.42);
      bowRoot.add(tail);
    }

    const knot = new THREE.Mesh(new RoundedBoxGeometry(0.12, 0.12, 0.11, 4, 0.044), mats.accent);
    knot.position.set(0, 0.028, 0.022);
    bowRoot.add(knot);

    parent.add(bowRoot);
  } else if (style === "glasses") {
    const gRoot = new THREE.Group();
    const vz = metrics.frontZ + 0.145 + metrics.visorZOffset;
    gRoot.position.set(0, metrics.visorY + 0.008, vz);
    gRoot.scale.setScalar(metrics.visorScale);

    const lensMat = ownMat(
      new THREE.MeshPhysicalMaterial({
        color: 0xb8e0ff,
        roughness: 0.04,
        metalness: 0.12,
        clearcoat: 1.0,
        transparent: true,
        opacity: 0.18,
        depthWrite: false,
      })
    );

    for (const side of [-1, 1]) {
      const frame = new THREE.Mesh(new THREE.TorusGeometry(0.185, 0.019, 14, 40), mats.titanium);
      frame.position.set(side * 0.235, 0, 0);
      frame.rotation.y = side * 0.14;
      gRoot.add(frame);

      const lens = new THREE.Mesh(new THREE.CylinderGeometry(0.175, 0.175, 0.008, 32), lensMat);
      lens.position.set(side * 0.235, 0, 0);
      lens.rotation.set(Math.PI / 2, 0, -side * 0.14);
      lens.renderOrder = 25;
      gRoot.add(lens);

      addTubeSegment(
        new THREE.Vector3(side * 0.415, 0.015, -0.02),
        new THREE.Vector3(side * 0.67, 0.03, -0.34),
        0.014,
        1,
        mats.titanium,
        gRoot
      );
    }

    const bridge = new THREE.Mesh(new THREE.CapsuleGeometry(0.015, 0.09, 8, 12), mats.titanium);
    bridge.position.set(0, 0.025, 0.02);
    bridge.rotation.z = Math.PI / 2;
    gRoot.add(bridge);

    parent.add(gRoot);
  } else if (style === "sprout") {
    const sRoot = new THREE.Group();
    sRoot.position.set(0, topY - 0.01, 0.02);

    const leafMat = ownMat(
      new THREE.MeshPhysicalMaterial({
        color: 0x57db75,
        roughness: 0.32,
        metalness: 0.06,
        clearcoat: 0.45,
      })
    );
    const stemMat = ownMat(new THREE.MeshStandardMaterial({ color: 0x3db35c, roughness: 0.42 }));

    addTubeSegment(new THREE.Vector3(0, 0, 0), new THREE.Vector3(0.015, 0.13, 0.01), 0.02, 1, stemMat, sRoot);
    addTubeSegment(new THREE.Vector3(0.015, 0.13, 0.01), new THREE.Vector3(0, 0.24, 0), 0.017, 1, stemMat, sRoot);

    for (const side of [-1, 1]) {
      const leaf = new THREE.Mesh(new THREE.SphereGeometry(0.115, 22, 18), leafMat);
      leaf.scale.set(1.55, 0.62, 0.26);
      leaf.position.set(side * 0.145, 0.275, 0.01);
      leaf.rotation.set(0.12, side * 0.18, side * 0.38);
      sRoot.add(leaf);
    }

    const bud = new THREE.Mesh(new THREE.SphereGeometry(0.03, 16, 14), mats.emissiveAccent);
    bud.position.set(0, 0.265, 0.015);
    sRoot.add(bud);

    parent.add(sRoot);
  }
}
