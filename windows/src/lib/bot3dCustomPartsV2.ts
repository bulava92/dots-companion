import * as THREE from "three";
import { RoundedBoxGeometry } from "three/examples/jsm/geometries/RoundedBoxGeometry.js";
import type {
  CustomAccessoryStyle,
  CustomArmStyle,
  CustomOutfitPin,
  CustomPartAnim,
  CustomPartAttach,
  CustomPartShape,
  CustomPetForehead,
  CustomPetOutfit,
  CustomPetPart,
} from "./customPets";
import {
  addTubeSegment,
  appendV1Accessory,
  disposeGroupChildren,
  ownMat,
  type Bot3DMaterialSet,
  type BotBodyMetrics,
} from "./bot3dCustomParts";

export interface AnimatedCustomPart {
  obj: THREE.Object3D;
  anim: CustomPartAnim;
  basePos: THREE.Vector3;
  baseRot: THREE.Euler;
  baseScale: THREE.Vector3;
  phase: number;
  swayDir?: number;
}

export interface CustomPartAnchors {
  head: THREE.Group;
  body: THREE.Group;
  leftArm: THREE.Group;
  rightArm: THREE.Group;
  back: THREE.Group;
  orbit: THREE.Group;
}

// ---------------------------------------------------------------------------
// Shared 2D -> 3D extruded shape helpers
// ---------------------------------------------------------------------------

function makeCrescentShape(outerR = 0.118, tipAngleDeg = 56, innerOffset = 0.056): THREE.Shape {
  const shape = new THREE.Shape();
  const a = (tipAngleDeg * Math.PI) / 180;
  const tipX = outerR * Math.cos(a);
  const tipY = outerR * Math.sin(a);
  const r2 = Math.hypot(tipX - innerOffset, tipY);
  const b = Math.atan2(tipY, tipX - innerOffset);
  shape.absarc(0, 0, outerR, a, Math.PI * 2 - a, false);
  shape.absarc(innerOffset, 0, r2, Math.PI * 2 - b, b, true);
  return shape;
}

function makeStarShape(outerR = 0.064, innerR = 0.027): THREE.Shape {
  const shape = new THREE.Shape();
  for (let i = 0; i < 10; i++) {
    const ang = (i * Math.PI) / 5 + Math.PI / 2;
    const rad = i % 2 === 0 ? outerR : innerR;
    const sx = Math.cos(ang) * rad;
    const sy = Math.sin(ang) * rad;
    if (i === 0) shape.moveTo(sx, sy);
    else shape.lineTo(sx, sy);
  }
  shape.closePath();
  return shape;
}

function makeHeartShape(size = 0.08): THREE.Shape {
  const s = new THREE.Shape();
  s.moveTo(0, -size * 0.85);
  s.bezierCurveTo(-size * 0.9, -size * 0.3, -size * 1.15, size * 0.42, -size * 0.55, size * 0.82);
  s.bezierCurveTo(-size * 0.2, size * 1.02, 0, size * 0.72, 0, size * 0.45);
  s.bezierCurveTo(0, size * 0.72, size * 0.2, size * 1.02, size * 0.55, size * 0.82);
  s.bezierCurveTo(size * 1.15, size * 0.42, size * 0.9, -size * 0.3, 0, -size * 0.85);
  return s;
}

function makePetalShape(w: number, len: number): THREE.Shape {
  const s = new THREE.Shape();
  s.moveTo(0, 0);
  s.bezierCurveTo(w, -len * 0.2, w * 1.1, -len * 0.62, w * 0.15, -len);
  s.bezierCurveTo(-w * 0.85, -len * 0.68, -w * 0.7, -len * 0.22, 0, 0);
  return s;
}

function conformGeometryToForehead(
  geo: THREE.BufferGeometry,
  metrics: BotBodyMetrics,
  isPearl: boolean,
  centerTheta = 0.68
) {
  const pos = geo.attributes.position;
  const rx = 0.82 * metrics.shellScale[0];
  const ry = 0.82 * metrics.shellScale[1];
  const rz = 0.82 * metrics.shellScale[2];
  const centerY = isPearl ? 0 : 0.02 + 0.14 * metrics.shellScale[1];

  for (let i = 0; i < pos.count; i++) {
    const lx = pos.getX(i);
    const ly = pos.getY(i);
    const lz = pos.getZ(i);
    const phi = lx / rx;
    const theta = centerTheta - ly / ry;
    const sinT = Math.sin(theta);
    const cosT = Math.cos(theta);
    const nx = sinT * Math.sin(phi);
    const ny = cosT;
    const nz = sinT * Math.cos(phi);
    const lift = Math.max(-0.004, lz + 0.008);
    pos.setXYZ(i, (rx + lift) * nx, centerY + (ry + lift) * ny, (rz + lift) * nz);
  }
  pos.needsUpdate = true;
  geo.computeVertexNormals();
}

// ---------------------------------------------------------------------------
// 1. Forehead Emblems (crescent, star, gem, heart)
// ---------------------------------------------------------------------------

export function buildCustomForehead(
  forehead: CustomPetForehead | undefined,
  metrics: BotBodyMetrics,
  isPearl: boolean,
  parent: THREE.Group
) {
  disposeGroupChildren(parent);
  if (!forehead || forehead.style === "none") return;

  const col = forehead.color || "#f0f3fa";
  const mat = ownMat(
    forehead.glow
      ? new THREE.MeshStandardMaterial({
          color: col,
          emissive: new THREE.Color(col),
          emissiveIntensity: 1.65,
          roughness: 0.2,
          toneMapped: false,
        })
      : new THREE.MeshStandardMaterial({
          color: col,
          emissive: new THREE.Color(0x52566e),
          emissiveIntensity: 0.38,
          roughness: 0.2,
          metalness: 0.78,
          envMapIntensity: 1.8,
        })
  );

  if (forehead.style === "crescent") {
    const geo = new THREE.ExtrudeGeometry(makeCrescentShape(0.118, 56, 0.056), {
      depth: 0.014,
      bevelEnabled: true,
      bevelThickness: 0.009,
      bevelSize: 0.008,
      bevelSegments: 4,
      curveSegments: 36,
    });
    geo.center();
    geo.rotateZ(Math.PI / 2);
    conformGeometryToForehead(geo, metrics, isPearl, 0.68);
    parent.add(new THREE.Mesh(geo, mat));
  } else if (forehead.style === "star") {
    const geo = new THREE.ExtrudeGeometry(makeStarShape(0.095, 0.04), {
      depth: 0.014,
      bevelEnabled: true,
      bevelThickness: 0.008,
      bevelSize: 0.006,
      bevelSegments: 3,
    });
    geo.center();
    conformGeometryToForehead(geo, metrics, isPearl, 0.68);
    parent.add(new THREE.Mesh(geo, mat));
  } else if (forehead.style === "heart") {
    const geo = new THREE.ExtrudeGeometry(makeHeartShape(0.085), {
      depth: 0.014,
      bevelEnabled: true,
      bevelThickness: 0.008,
      bevelSize: 0.006,
      bevelSegments: 3,
      curveSegments: 24,
    });
    geo.center();
    conformGeometryToForehead(geo, metrics, isPearl, 0.68);
    parent.add(new THREE.Mesh(geo, mat));
  } else if (forehead.style === "gem") {
    const rx = 0.82 * metrics.shellScale[0];
    const ry = 0.82 * metrics.shellScale[1];
    const rz = 0.82 * metrics.shellScale[2];
    const centerY = isPearl ? 0 : 0.02 + 0.14 * metrics.shellScale[1];
    const theta = 0.68;
    const py = centerY + ry * Math.cos(theta);
    const pz = rz * Math.sin(theta);

    const gemGroup = new THREE.Group();
    gemGroup.position.set(0, py, pz);
    gemGroup.rotation.x = -(Math.PI / 2 - theta);

    const bezelMat = ownMat(
      new THREE.MeshStandardMaterial({
        color: 0xe6eaf5,
        roughness: 0.2,
        metalness: 0.85,
      })
    );
    const bezel = new THREE.Mesh(new THREE.TorusGeometry(0.068, 0.014, 12, 28), bezelMat);
    bezel.scale.set(0.86, 1.15, 0.7);
    bezel.position.set(0, 0, 0.008);
    gemGroup.add(bezel);

    const jewel = new THREE.Mesh(new THREE.OctahedronGeometry(0.066, 0), mat);
    jewel.scale.set(0.82, 1.15, 0.48);
    jewel.position.set(0, 0, 0.02);
    gemGroup.add(jewel);

    void rx;
    parent.add(gemGroup);
  }
}

// ---------------------------------------------------------------------------
// 2. Outfits (chiffon_scarf, bow_tie, collar, brooch)
// ---------------------------------------------------------------------------

function buildOutfitPinMesh(pin: CustomOutfitPin | undefined, mat: THREE.Material, scale = 1.0): THREE.Mesh | null {
  if (!pin || pin === "none") return null;
  let geo: THREE.BufferGeometry;
  if (pin === "star") {
    geo = new THREE.ExtrudeGeometry(makeStarShape(0.064 * scale, 0.027 * scale), {
      depth: 0.018 * scale,
      bevelEnabled: true,
      bevelThickness: 0.008 * scale,
      bevelSize: 0.006 * scale,
      bevelSegments: 3,
    });
  } else if (pin === "heart") {
    geo = new THREE.ExtrudeGeometry(makeHeartShape(0.056 * scale), {
      depth: 0.016 * scale,
      bevelEnabled: true,
      bevelThickness: 0.007 * scale,
      bevelSize: 0.005 * scale,
      bevelSegments: 3,
      curveSegments: 20,
    });
  } else {
    geo = new THREE.ExtrudeGeometry(makeCrescentShape(0.062 * scale, 56, 0.03 * scale), {
      depth: 0.016 * scale,
      bevelEnabled: true,
      bevelThickness: 0.007 * scale,
      bevelSize: 0.005 * scale,
      bevelSegments: 3,
      curveSegments: 28,
    });
    geo.rotateZ(Math.PI / 2);
  }
  geo.center();
  return new THREE.Mesh(geo, mat);
}

export function buildCustomOutfit(
  outfit: CustomPetOutfit | undefined,
  metrics: BotBodyMetrics,
  isPearl: boolean,
  parent: THREE.Group
) {
  disposeGroupChildren(parent);
  if (!outfit || outfit.style === "none") return;

  const primaryCol = outfit.color || "#c299e6";
  const accentCol = outfit.accentColor || "#f0f3fa";
  const opacity = outfit.opacity ?? 0.82;
  const sx = metrics.shellScale[0] / 1.02;
  const sy = metrics.shellScale[1] / 0.96;
  const sz = metrics.shellScale[2] / 0.92;

  const accentMat = ownMat(
    new THREE.MeshStandardMaterial({
      color: accentCol,
      emissive: new THREE.Color(0x52566e),
      emissiveIntensity: 0.34,
      roughness: 0.2,
      metalness: 0.78,
      envMapIntensity: 1.8,
    })
  );

  if (outfit.style === "chiffon_scarf") {
    const sheenCol = new THREE.Color(primaryCol).lerp(new THREE.Color(0xffffff), 0.55);
    const scarfMat = ownMat(
      new THREE.MeshPhysicalMaterial({
        color: primaryCol,
        roughness: 0.34,
        metalness: 0.02,
        sheen: 1.0,
        sheenColor: sheenCol,
        sheenRoughness: 0.3,
        clearcoat: 0.15,
        transparent: opacity < 0.99,
        opacity,
        side: THREE.DoubleSide,
      })
    );

    const scarfBand = new THREE.Mesh(new THREE.TorusGeometry(0.745, 0.058, 16, 72), scarfMat);
    scarfBand.scale.set(1.01 * sx, 0.93 * sz, 0.72);
    scarfBand.rotation.set(Math.PI / 2 + 0.19, -0.04, 0.06);
    scarfBand.position.set(0, -0.35 * sy, 0.01);
    parent.add(scarfBand);

    const tailGeoMain = new THREE.ExtrudeGeometry(makePetalShape(0.11, 0.34), {
      depth: 0.012,
      bevelEnabled: true,
      bevelThickness: 0.006,
      bevelSize: 0.005,
      bevelSegments: 3,
      curveSegments: 22,
    });
    tailGeoMain.translate(0, 0, -0.006);

    const tailGeoShort = new THREE.ExtrudeGeometry(makePetalShape(0.09, 0.27), {
      depth: 0.012,
      bevelEnabled: true,
      bevelThickness: 0.006,
      bevelSize: 0.005,
      bevelSegments: 3,
      curveSegments: 22,
    });
    tailGeoShort.translate(0, 0, -0.006);

    const knot = new THREE.Group();
    knot.position.set(0.27 * sx, -0.44 * sy, 0.65 * sz);
    knot.rotation.set(0.24, 0.34, 0.06);

    const tailLeft = new THREE.Mesh(tailGeoShort, scarfMat);
    tailLeft.position.set(-0.02, -0.01, 0.01);
    tailLeft.rotation.set(0.1, -0.1, -0.48);

    const tailCenter = new THREE.Mesh(tailGeoMain, scarfMat);
    tailCenter.position.set(0.01, -0.02, -0.005);
    tailCenter.rotation.set(0.06, 0.08, -0.12);

    const tailRight = new THREE.Mesh(tailGeoShort.clone(), scarfMat);
    tailRight.position.set(0.03, -0.01, 0.015);
    tailRight.rotation.set(0.12, 0.16, 0.36);

    knot.add(tailLeft, tailCenter, tailRight);

    const pinMesh = buildOutfitPinMesh(outfit.pin ?? "star", accentMat, 1.0);
    if (pinMesh) {
      pinMesh.position.set(0, 0.005, 0.038);
      knot.add(pinMesh);
    }
    parent.add(knot);
  } else if (outfit.style === "bow_tie") {
    const fabricMat = ownMat(
      new THREE.MeshPhysicalMaterial({
        color: primaryCol,
        roughness: 0.42,
        metalness: 0.05,
        sheen: 0.7,
        sheenColor: new THREE.Color(primaryCol).lerp(new THREE.Color(0xffffff), 0.4),
        transparent: opacity < 0.99,
        opacity,
      })
    );
    const root = new THREE.Group();
    root.position.set(0, -0.36 * sy, metrics.frontZ * 0.92);
    root.rotation.set(0.26, 0, 0);

    for (const side of [-1, 1]) {
      const wing = new THREE.Mesh(new THREE.SphereGeometry(0.115, 24, 18), fabricMat);
      wing.scale.set(1.38, 0.78, 0.42);
      wing.position.set(side * 0.13, 0, 0);
      wing.rotation.set(0, -side * 0.18, side * 0.1);
      root.add(wing);
    }
    const knot = new THREE.Mesh(new RoundedBoxGeometry(0.09, 0.085, 0.075, 3, 0.03), fabricMat);
    knot.position.set(0, 0, 0.015);
    root.add(knot);

    const pinMesh = buildOutfitPinMesh(outfit.pin, accentMat, 0.8);
    if (pinMesh) {
      pinMesh.position.set(0, 0, 0.058);
      root.add(pinMesh);
    }
    parent.add(root);
  } else if (outfit.style === "collar") {
    const collarMat = ownMat(
      new THREE.MeshPhysicalMaterial({
        color: primaryCol,
        roughness: 0.36,
        metalness: 0.12,
        clearcoat: 0.35,
        transparent: opacity < 0.99,
        opacity,
      })
    );
    const collarY = -0.34 * sy;
    const yLocal = (collarY - (isPearl ? 0 : 0.02)) / Math.max(0.2, metrics.shellScale[1]);
    const capDy = Math.max(0, Math.abs(yLocal) - (isPearl ? 0 : 0.14));
    const sliceFactor = Math.sqrt(Math.max(0.25, 1.0 - (capDy / 0.82) * (capDy / 0.82)));
    const bodyX = metrics.sideX * sliceFactor;
    const bodyZ = metrics.frontZ * sliceFactor;
    const ringR = bodyX + 0.012;
    const band = new THREE.Mesh(new THREE.TorusGeometry(ringR, 0.048, 16, 64), collarMat);
    band.scale.set(1.0, (bodyZ + 0.012) / Math.max(0.1, ringR), 0.78);
    band.rotation.set(Math.PI / 2 + 0.16, 0, 0);
    band.position.set(0, collarY, 0);
    parent.add(band);

    const charmRoot = new THREE.Group();
    charmRoot.position.set(0, -0.45 * sy, bodyZ + 0.032);
    charmRoot.rotation.set(0.22, 0, 0);
    const pinMesh = buildOutfitPinMesh(outfit.pin, accentMat, 1.05);
    if (pinMesh) {
      charmRoot.add(pinMesh);
    } else {
      const bell = new THREE.Mesh(new THREE.SphereGeometry(0.058, 22, 18), accentMat);
      charmRoot.add(bell);
    }
    parent.add(charmRoot);
  } else if (outfit.style === "brooch") {
    const gemMat = ownMat(
      new THREE.MeshPhysicalMaterial({
        color: primaryCol,
        roughness: 0.12,
        metalness: 0.1,
        clearcoat: 1.0,
        transparent: opacity < 0.99,
        opacity,
      })
    );
    const root = new THREE.Group();
    root.position.set(0, -0.36 * sy, metrics.frontZ * 0.94);
    root.rotation.set(0.28, 0, 0);

    const rim = new THREE.Mesh(new THREE.TorusGeometry(0.095, 0.018, 14, 36), accentMat);
    rim.scale.set(1.0, 1.18, 0.7);
    root.add(rim);

    const cabochon = new THREE.Mesh(new THREE.SphereGeometry(0.088, 24, 18), gemMat);
    cabochon.scale.set(0.95, 1.12, 0.42);
    cabochon.position.set(0, 0, 0.008);
    root.add(cabochon);

    const pinMesh = buildOutfitPinMesh(outfit.pin, accentMat, 0.72);
    if (pinMesh) {
      pinMesh.position.set(0, 0, 0.044);
      root.add(pinMesh);
    }
    parent.add(root);
  }
}

// ---------------------------------------------------------------------------
// 3. Arms (classic, glow_pods, paws)
// ---------------------------------------------------------------------------

export function buildCustomArms(
  style: CustomArmStyle,
  leftArmMeshGroup: THREE.Group,
  rightArmMeshGroup: THREE.Group,
  mats: Bot3DMaterialSet
) {
  disposeGroupChildren(leftArmMeshGroup);
  disposeGroupChildren(rightArmMeshGroup);

  const seamMat =
    style === "glow_pods"
      ? ownMat(new THREE.MeshStandardMaterial({ color: 0x262232, roughness: 0.42, metalness: 0.35 }))
      : null;

  for (const side of [-1, 1]) {
    const group = side < 0 ? leftArmMeshGroup : rightArmMeshGroup;

    if (style === "glow_pods") {
      const seam = new THREE.Mesh(new THREE.TorusGeometry(0.22, 0.014, 10, 36), seamMat!);
      seam.rotation.y = Math.PI / 2;
      seam.scale.set(1.15, 1.05, 1);
      seam.position.set(-side * 0.01, -0.01, 0);

      const pod = new THREE.Mesh(new THREE.SphereGeometry(0.22, 32, 24), mats.ceramic);
      pod.scale.set(0.58, 1.08, 1.04);
      pod.position.set(side * 0.03, -0.01, 0);

      const stripCurve = new THREE.CatmullRomCurve3([
        new THREE.Vector3(side * 0.135, 0.12, 0.06),
        new THREE.Vector3(side * 0.16, -0.01, 0.075),
        new THREE.Vector3(side * 0.135, -0.14, 0.06),
      ]);
      const strip = new THREE.Mesh(
        new THREE.TubeGeometry(stripCurve, 18, 0.016, 10, false),
        mats.emissiveAccent
      );

      group.add(seam, pod, strip);
    } else if (style === "paws") {
      const paw = new THREE.Mesh(new THREE.CapsuleGeometry(0.12, 0.16, 14, 24), mats.ceramic);
      paw.scale.set(0.86, 1.0, 0.88);
      paw.position.set(side * 0.02, -0.1, 0.04);
      paw.rotation.set(-0.2, 0, side * 0.18);
      group.add(paw);

      const pad = new THREE.Mesh(new THREE.SphereGeometry(0.055, 16, 12), mats.accent);
      pad.scale.set(1.0, 0.88, 0.38);
      pad.position.set(side * 0.04, -0.16, 0.125);
      group.add(pad);

      for (const [bx, by] of [
        [-0.042, -0.095],
        [0, -0.08],
        [0.042, -0.095],
      ]) {
        const bean = new THREE.Mesh(new THREE.SphereGeometry(0.022, 12, 10), mats.accent);
        bean.scale.set(1.0, 1.0, 0.5);
        bean.position.set(side * 0.04 + bx, by, 0.13);
        group.add(bean);
      }
    } else {
      // classic
      const podRim = new THREE.Mesh(new THREE.CapsuleGeometry(0.16, 0.28, 16, 28), mats.titanium);
      podRim.scale.set(0.4, 1.0, 0.82);
      podRim.position.set(0, -0.14, 0);
      podRim.rotation.z = side * 0.08;

      const podCap = new THREE.Mesh(new THREE.CapsuleGeometry(0.14, 0.24, 16, 24), mats.ceramic);
      podCap.scale.set(0.38, 0.94, 0.78);
      podCap.position.set(side * 0.022, -0.14, 0);
      podCap.rotation.z = side * 0.08;

      group.add(podRim, podCap);
    }
  }
}

// ---------------------------------------------------------------------------
// 4. Multi-Accessories + V2 Accessories (tiara, wings)
// ---------------------------------------------------------------------------

function appendTiaraAccessory(metrics: BotBodyMetrics, parent: THREE.Group, mats: Bot3DMaterialSet) {
  const root = new THREE.Group();
  root.position.set(0, metrics.topY - 0.04, 0.18);
  root.rotation.set(-0.24, 0, 0);

  const silverMat = ownMat(
    new THREE.MeshStandardMaterial({
      color: 0xf4f6ff,
      roughness: 0.16,
      metalness: 0.9,
      envMapIntensity: 1.7,
    })
  );

  // Curved diadem arch
  const steps = 16;
  let prev: THREE.Vector3 | null = null;
  for (let i = 0; i <= steps; i++) {
    const t = i / steps;
    const ang = -0.92 + t * 1.84;
    const pt = new THREE.Vector3(Math.sin(ang) * 0.34, Math.cos(ang) * 0.04, Math.cos(ang) * 0.12 - 0.1);
    if (prev) addTubeSegment(prev, pt, 0.015, 1, silverMat, root);
    prev = pt;
  }

  // Delicate peaks
  const peaks: [number, number][] = [
    [0, 0.145],
    [-0.12, 0.098],
    [0.12, 0.098],
    [-0.22, 0.062],
    [0.22, 0.062],
  ];
  for (const [px, ph] of peaks) {
    const zCurve = Math.cos(px * 2.4) * 0.12 - 0.1;
    const spire = new THREE.Mesh(new THREE.ConeGeometry(0.022, ph, 14), silverMat);
    spire.position.set(px, 0.03 + ph * 0.5, zCurve);
    spire.rotation.z = -px * 0.45;
    root.add(spire);

    const tip = new THREE.Mesh(new THREE.SphereGeometry(0.016, 12, 10), silverMat);
    tip.position.set(px * 1.06, 0.03 + ph, zCurve);
    root.add(tip);
  }

  // Glowing center gem
  const gem = new THREE.Mesh(new THREE.OctahedronGeometry(0.044, 0), mats.emissiveAccent);
  gem.scale.set(0.8, 1.25, 0.55);
  gem.position.set(0, 0.088, 0.035);
  root.add(gem);

  parent.add(root);
}

function appendWingsAccessory(metrics: BotBodyMetrics, parent: THREE.Group, mats: Bot3DMaterialSet) {
  const root = new THREE.Group();
  root.position.set(0, 0.04, metrics.backAccentZ - 0.02);

  const wingMat = ownMat(
    new THREE.MeshPhysicalMaterial({
      color: 0xf7f2ff,
      roughness: 0.22,
      metalness: 0.06,
      clearcoat: 0.6,
      iridescence: 0.72,
      sheen: 0.85,
      sheenColor: new THREE.Color(0xe6d4ff),
      transparent: true,
      opacity: 0.88,
      side: THREE.DoubleSide,
    })
  );

  for (const side of [-1, 1]) {
    const wingSide = new THREE.Group();
    wingSide.position.set(side * 0.22, 0.04, 0);
    wingSide.rotation.set(0.08, -side * 0.42, -side * 0.12);

    const feathers: { x: number; y: number; sx: number; sy: number; rz: number }[] = [
      { x: 0.24, y: 0.18, sx: 1.5, sy: 0.48, rz: 0.46 },
      { x: 0.28, y: 0.02, sx: 1.32, sy: 0.42, rz: 0.18 },
      { x: 0.22, y: -0.14, sx: 1.02, sy: 0.36, rz: -0.12 },
    ];
    for (const f of feathers) {
      const feather = new THREE.Mesh(new THREE.SphereGeometry(0.18, 22, 16), wingMat);
      feather.scale.set(f.sx, f.sy, 0.18);
      feather.position.set(side * f.x, f.y, -0.02);
      feather.rotation.z = side * f.rz;
      wingSide.add(feather);
    }

    const accentVein = new THREE.Mesh(new THREE.CapsuleGeometry(0.012, 0.28, 8, 12), mats.emissiveAccent);
    accentVein.position.set(side * 0.18, 0.12, 0.01);
    accentVein.rotation.z = side * (Math.PI / 2 - 0.45);
    wingSide.add(accentVein);

    root.add(wingSide);
  }

  parent.add(root);
}

export function buildCustomAccessories(
  styles: CustomAccessoryStyle[],
  metrics: BotBodyMetrics,
  parent: THREE.Group,
  mats: Bot3DMaterialSet
) {
  disposeGroupChildren(parent);
  for (const style of styles) {
    if (style === "none") continue;
    if (style === "tiara") {
      appendTiaraAccessory(metrics, parent, mats);
    } else if (style === "wings") {
      appendWingsAccessory(metrics, parent, mats);
    } else {
      appendV1Accessory(style, metrics, parent, mats);
    }
  }
}

// ---------------------------------------------------------------------------
// 5. Freeform 3D parts[] builder & animator
// ---------------------------------------------------------------------------

function makeInflatedBalloonGeometry(
  rawContour: [number, number][],
  centerX: number,
  centerY: number,
  halfThickness: number,
  puffExponent: number,
  rings = 11
): THREE.BufferGeometry {
  let area = 0;
  for (let i = 0; i < rawContour.length; i++) {
    const [px, py] = rawContour[i];
    const [qx, qy] = rawContour[(i + 1) % rawContour.length];
    area += px * qy - qx * py;
  }
  const contour = area < 0 ? [...rawContour].reverse() : rawContour;
  const n = contour.length;

  const pos: number[] = [];
  pos.push(centerX, centerY, halfThickness); // front pole = 0

  for (let k = 1; k <= rings; k++) {
    const phi = (k / rings) * (Math.PI * 0.5);
    const r = Math.sin(phi);
    const z = k === rings ? 0 : halfThickness * Math.pow(Math.max(0, Math.cos(phi)), puffExponent);
    for (let i = 0; i < n; i++) {
      const [px, py] = contour[i];
      pos.push(centerX + (px - centerX) * r, centerY + (py - centerY) * r, z);
    }
  }
  const eqRingStart = 1 + (rings - 1) * n;
  const backRingsStart = pos.length / 3;

  for (let k = rings - 1; k >= 1; k--) {
    const phi = (k / rings) * (Math.PI * 0.5);
    const r = Math.sin(phi);
    const z = -halfThickness * Math.pow(Math.max(0, Math.cos(phi)), puffExponent);
    for (let i = 0; i < n; i++) {
      const [px, py] = contour[i];
      pos.push(centerX + (px - centerX) * r, centerY + (py - centerY) * r, z);
    }
  }
  const backPole = pos.length / 3;
  pos.push(centerX, centerY, -halfThickness);

  const idx: number[] = [];
  for (let i = 0; i < n; i++) {
    const j = (i + 1) % n;
    idx.push(0, 1 + i, 1 + j);
  }
  for (let k = 0; k < rings - 1; k++) {
    const r0 = 1 + k * n;
    const r1 = 1 + (k + 1) * n;
    for (let i = 0; i < n; i++) {
      const j = (i + 1) % n;
      idx.push(r0 + i, r1 + i, r1 + j, r0 + i, r1 + j, r0 + j);
    }
  }
  for (let step = 0; step < rings - 1; step++) {
    const r0 = step === 0 ? eqRingStart : backRingsStart + (step - 1) * n;
    const r1 = backRingsStart + step * n;
    for (let i = 0; i < n; i++) {
      const j = (i + 1) % n;
      idx.push(r0 + i, r1 + i, r1 + j, r0 + i, r1 + j, r0 + j);
    }
  }
  const lastBackRing = backRingsStart + (rings - 2) * n;
  for (let i = 0; i < n; i++) {
    const j = (i + 1) % n;
    idx.push(backPole, lastBackRing + j, lastBackRing + i);
  }

  const geo = new THREE.BufferGeometry();
  geo.setAttribute("position", new THREE.Float32BufferAttribute(pos, 3));
  geo.setIndex(idx);
  geo.computeVertexNormals();
  return geo;
}

function makePuffyHeartGeometry(size: number): THREE.BufferGeometry {
  const steps = 64;
  const s = size / 16;
  const contour: [number, number][] = [];
  for (let i = 0; i < steps; i++) {
    const t = (i * 2 * Math.PI) / steps;
    const sinT = Math.sin(t);
    const x = 16 * sinT * sinT * sinT * s;
    const y = (13 * Math.cos(t) - 5 * Math.cos(2 * t) - 2 * Math.cos(3 * t) - Math.cos(4 * t) + 2.4) * s;
    contour.push([x, y]);
  }
  return makeInflatedBalloonGeometry(contour, 0, size * 0.08, size * 0.44, 0.8, 12);
}

function makePuffyStarGeometry(outerR: number, innerR: number): THREE.BufferGeometry {
  const points = 5;
  const totalCorners = points * 2;
  const subPerEdge = 7;
  let contour: [number, number][] = [];
  for (let i = 0; i < totalCorners; i++) {
    const r0 = i % 2 === 0 ? outerR : innerR;
    const r1 = (i + 1) % 2 === 0 ? outerR : innerR;
    const a0 = Math.PI * 0.5 + (i * Math.PI) / points;
    const a1 = Math.PI * 0.5 + ((i + 1) * Math.PI) / points;
    const x0 = Math.cos(a0) * r0, y0 = Math.sin(a0) * r0;
    const x1 = Math.cos(a1) * r1, y1 = Math.sin(a1) * r1;
    for (let s = 0; s < subPerEdge; s++) {
      const u = s / subPerEdge;
      contour.push([x0 + (x1 - x0) * u, y0 + (y1 - y0) * u]);
    }
  }
  for (let pass = 0; pass < 3; pass++) {
    const n = contour.length;
    contour = contour.map((pt, i) => {
      const prev = contour[(i + n - 1) % n];
      const next = contour[(i + 1) % n];
      return [
        prev[0] * 0.22 + pt[0] * 0.56 + next[0] * 0.22,
        prev[1] * 0.22 + pt[1] * 0.56 + next[1] * 0.22,
      ];
    });
  }
  return makeInflatedBalloonGeometry(contour, 0, 0, outerR * 0.46, 0.78, 11);
}

function makePuffyCrescentGeometry(radius: number): THREE.BufferGeometry {
  const slices = 44;
  const segs = 22;
  const maxAng = 0.76 * Math.PI;
  const innerCenterX = radius * 0.36;
  const topOutX = -Math.cos(maxAng) * radius;
  const topOutY = Math.sin(maxAng) * radius;
  const botOutX = -Math.cos(-maxAng) * radius;
  const botOutY = Math.sin(-maxAng) * radius;
  const innerR = Math.hypot(topOutX - innerCenterX, topOutY);
  const gammaTop = Math.atan2(topOutY, topOutX - innerCenterX);
  const gammaBot = 2 * Math.PI - gammaTop;
  const shiftX = radius * 0.22;

  const pos: number[] = [];
  pos.push(botOutX + shiftX, botOutY, 0); // 0 = bottom tip
  for (let i = 1; i < slices; i++) {
    const u = i / slices;
    const ang = -maxAng + 2 * maxAng * u;
    const ox = -Math.cos(ang) * radius, oy = Math.sin(ang) * radius;
    const gamma = gammaBot + (gammaTop - gammaBot) * u;
    const ix = innerCenterX + Math.cos(gamma) * innerR, iy = Math.sin(gamma) * innerR;
    const cx = (ox + ix) * 0.5, cy = (oy + iy) * 0.5;
    const wx = (ox - ix) * 0.5, wy = (oy - iy) * 0.5;
    const zAmp = Math.hypot(wx, wy) * 0.94;
    for (let k = 0; k < segs; k++) {
      const beta = (k * 2 * Math.PI) / segs;
      const cb = Math.cos(beta), sb = Math.sin(beta);
      pos.push(cx + wx * cb + shiftX, cy + wy * cb, sb * zAmp);
    }
  }
  const topTip = pos.length / 3;
  pos.push(topOutX + shiftX, topOutY, 0);

  const idx: number[] = [];
  for (let k = 0; k < segs; k++) {
    const kn = (k + 1) % segs;
    idx.push(0, 1 + kn, 1 + k);
  }
  for (let i = 0; i < slices - 2; i++) {
    const r0 = 1 + i * segs;
    const r1 = 1 + (i + 1) * segs;
    for (let k = 0; k < segs; k++) {
      const kn = (k + 1) % segs;
      idx.push(r0 + k, r0 + kn, r1 + kn, r0 + k, r1 + kn, r1 + k);
    }
  }
  const lastRing = 1 + (slices - 2) * segs;
  for (let k = 0; k < segs; k++) {
    const kn = (k + 1) % segs;
    idx.push(topTip, lastRing + k, lastRing + kn);
  }

  const geo = new THREE.BufferGeometry();
  geo.setAttribute("position", new THREE.Float32BufferAttribute(pos, 3));
  geo.setIndex(idx);
  geo.computeVertexNormals();
  return geo;
}

function createPartGeometry(shape: CustomPartShape): THREE.BufferGeometry {
  switch (shape) {
    case "sphere":
      return new THREE.SphereGeometry(0.5, 24, 18);
    case "capsule":
      return new THREE.CapsuleGeometry(0.32, 0.56, 12, 20);
    case "cylinder":
      return new THREE.CylinderGeometry(0.42, 0.42, 1.0, 24);
    case "cone":
      return new THREE.ConeGeometry(0.46, 1.0, 24);
    case "torus":
      return new THREE.TorusGeometry(0.42, 0.14, 14, 32);
    case "box":
      return new RoundedBoxGeometry(0.88, 0.88, 0.88, 3, 0.12);
    case "star":
      return makePuffyStarGeometry(0.5, 0.24);
    case "heart":
      return makePuffyHeartGeometry(0.48);
    case "crescent":
      return makePuffyCrescentGeometry(0.5);
  }
}

function normalizePartAngle(r: number): number {
  if (!Number.isFinite(r)) return 0;
  return Math.abs(r) > 6.3 ? (r * Math.PI) / 180 : r;
}

export function buildCustomParts(
  parts: CustomPetPart[] | undefined,
  metrics: BotBodyMetrics,
  anchors: CustomPartAnchors
): AnimatedCustomPart[] {
  disposeGroupChildren(anchors.head);
  disposeGroupChildren(anchors.body);
  disposeGroupChildren(anchors.leftArm);
  disposeGroupChildren(anchors.rightArm);
  disposeGroupChildren(anchors.back);
  disposeGroupChildren(anchors.orbit);

  anchors.head.position.set(0, metrics.topY, 0);
  anchors.body.position.set(0, 0, 0);
  anchors.back.position.set(0, 0.06, metrics.backAccentZ);
  anchors.orbit.position.set(0, 0, 0);

  if (!parts || parts.length === 0) return [];

  const animated: AnimatedCustomPart[] = [];
  const list = parts.slice(0, 24);

  list.forEach((part, idx) => {
    const geo = createPartGeometry(part.shape);
    const col = part.color || "#ffffff";
    const opacity = part.opacity ?? 1.0;
    const mat = ownMat(
      new THREE.MeshPhysicalMaterial({
        color: col,
        metalness: part.metalness ?? 0.2,
        roughness: part.roughness ?? (part.emissive || part.hdrGlow ? 0.22 : 0.35),
        clearcoat: part.emissive || part.hdrGlow ? 0.92 : 0.45,
        clearcoatRoughness: 0.08,
        emissive: part.emissive || part.hdrGlow ? new THREE.Color(col) : new THREE.Color(0x000000),
        emissiveIntensity: part.hdrGlow ? 1.35 : part.emissive ? 0.45 : 0,
        transparent: opacity < 0.99,
        opacity,
      })
    );

    const pos = part.pos ?? [0, 0, 0];
    const rawRot = part.rot ?? [0, 0, 0];
    const rx = normalizePartAngle(rawRot[0]);
    const ry = normalizePartAngle(rawRot[1]);
    const rz = normalizePartAngle(rawRot[2]);
    const scl = part.scale ?? [0.22, 0.22, 0.22];
    const attach: CustomPartAttach = part.attach ?? "body";
    const phase = idx * 0.85;

    const mesh = new THREE.Mesh(geo, mat);
    mesh.position.set(pos[0], pos[1], pos[2]);
    mesh.rotation.set(rx, ry, rz);
    mesh.scale.set(scl[0], scl[1], scl[2]);
    anchors[attach].add(mesh);

    if (part.anim && part.anim !== "none") {
      animated.push({
        obj: mesh,
        anim: part.anim,
        basePos: mesh.position.clone(),
        baseRot: mesh.rotation.clone(),
        baseScale: mesh.scale.clone(),
        phase,
        swayDir: 1,
      });
    }

    if (part.mirror === true) {
      const twinAttach: CustomPartAttach =
        attach === "leftArm" ? "rightArm" : attach === "rightArm" ? "leftArm" : attach;
      const twinMesh = new THREE.Mesh(geo.clone(), ownMat(mat.clone()));
      twinMesh.position.set(-pos[0], pos[1], pos[2]);
      twinMesh.rotation.set(rx, -ry, -rz);
      twinMesh.scale.set(scl[0], scl[1], scl[2]);
      anchors[twinAttach].add(twinMesh);

      if (part.anim && part.anim !== "none") {
        animated.push({
          obj: twinMesh,
          anim: part.anim,
          basePos: twinMesh.position.clone(),
          baseRot: twinMesh.rotation.clone(),
          baseScale: twinMesh.scale.clone(),
          phase,
          swayDir: -1,
        });
      }
    }
  });

  return animated;
}

export function animateCustomParts(animatedParts: AnimatedCustomPart[], timeSec: number) {
  for (const item of animatedParts) {
    const { obj, anim, basePos, baseRot, baseScale, phase } = item;
    if (anim === "float") {
      obj.position.y = basePos.y + Math.sin(timeSec * 2.2 + phase) * 0.055;
    } else if (anim === "sway") {
      const dir = item.swayDir ?? 1;
      obj.rotation.z = baseRot.z + Math.sin(timeSec * 2.0 + phase) * 0.16 * dir;
    } else if (anim === "spin") {
      obj.rotation.y = baseRot.y + timeSec * 1.4;
    } else if (anim === "pulse") {
      const f = 1 + Math.sin(timeSec * 3.0 + phase) * 0.12;
      obj.scale.set(baseScale.x * f, baseScale.y * f, baseScale.z * f);
    }
  }
}
