import type { Bot3DProp, Effect, SignatureMotion, VisorMood } from "../types/companion";

export const ORIGINAL_MOTIONS = new Set<Effect>([
  "wink",
  "inspect",
  "typing",
  "painting",
  "thinking",
  "wave",
  "nod",
  "hop",
  "bow",
  "double_blink",
  "tilt",
  "eye_smile",
  "pirouette",
  "backflip",
]);

export const SIGNATURE_MOTIONS = new Set<SignatureMotion>([
  "skillet",
  "comet",
  "doze",
  "heart",
  "music",
  "coffee",
]);

export function getOriginalDuration(kind: Effect): number {
  switch (kind) {
    case "wink":
    case "nod":
    case "hop":
      return 0.95;
    case "double_blink":
      return 0.85;
    case "bow":
    case "pirouette":
      return 1.15;
    case "backflip":
      return 1.05;
    case "eye_smile":
    case "tilt":
    case "wave":
      return 1.45;
    case "inspect":
    case "typing":
    case "painting":
    case "thinking":
      return 2.1;
    default:
      return 1.2;
  }
}

export function getSignatureDuration(motion: SignatureMotion): number {
  switch (motion) {
    case "skillet":
      return 2.5;
    case "comet":
      return 2.35;
    case "doze":
      return 3.1;
    case "heart":
      return 2.2;
    case "music":
      return 2.6;
    case "coffee":
      return 2.7;
  }
}

export interface SampledPose {
  mood: VisorMood;
  prop: Bot3DProp;
  yaw: number;
  pitch: number;
  roll: number;
  scaleX: number;
  scaleY: number;
  dx: number;
  dy: number;
  earL: number;
  earR: number;
  armL: number;
  armR: number;
}

const neutralMood = (blink = 0, lookX = 0, lookY = 0, sly = 0): VisorMood => ({
  type: "neutral",
  blink,
  lookX,
  lookY,
  sly,
});

export function sampleOriginalMotion(kind: Effect, t: number): SampledPose {
  const fade = Math.min(1, t * 7, (1 - t) * 7);
  const base: SampledPose = {
    mood: neutralMood(0, 0, 0, 0.35),
    prop: { type: "none" },
    yaw: 0,
    pitch: 0,
    roll: 0,
    scaleX: 1,
    scaleY: 1,
    dx: 0,
    dy: 0,
    earL: 0,
    earR: 0,
    armL: 0,
    armR: 0,
  };

  switch (kind) {
    case "wink": {
      const w = Math.sin(t * Math.PI);
      return {
        ...base,
        mood: { type: "wink", amount: w },
        yaw: 12 * w,
        pitch: -4 * w,
        roll: 8 * w,
        scaleX: 1 + 0.02 * w,
        scaleY: 1 - 0.02 * w,
        dy: -0.02 * w,
      };
    }
    case "double_blink": {
      const b1 = Math.exp(-Math.pow((t - 0.24) / 0.065, 2));
      const b2 = Math.exp(-Math.pow((t - 0.56) / 0.065, 2));
      const b = Math.min(1, Math.max(b1, b2));
      return {
        ...base,
        mood: neutralMood(b, 0, 0, 0),
        pitch: 4 * b,
        scaleY: 1 - 0.02 * b,
      };
    }
    case "eye_smile": {
      const a = Math.sin(t * Math.PI);
      return {
        ...base,
        mood: { type: "happy", amount: a },
        yaw: 10 * Math.sin(t * 2 * Math.PI) * fade,
        pitch: -5 * a,
        roll: -4 * Math.sin(t * 2 * Math.PI) * fade,
        scaleX: 1 + 0.03 * a,
        scaleY: 1 - 0.02 * a,
        dy: -0.03 * a,
      };
    }
    case "tilt": {
      const a = Math.sin(t * Math.PI);
      return {
        ...base,
        mood: neutralMood(0, 0.65 * a, -0.15 * a, 0.45 * a),
        yaw: 18 * a,
        roll: -14 * a,
        earL: 0.42 * a,
        earR: -0.28 * a,
        armL: 0.32 * a,
        armR: -0.15 * a,
      };
    }
    case "nod": {
      const n = Math.abs(Math.sin(t * 2 * Math.PI)) * fade;
      return {
        ...base,
        mood: neutralMood(0, 0, 0.35 * n, 0.2 * fade),
        pitch: 18 * n,
        scaleX: 1 + 0.02 * n,
        scaleY: 1 - 0.04 * n,
        dy: 0.02 * n,
        earL: -0.22 * n,
        earR: -0.22 * n,
      };
    }
    case "wave": {
      const rock = Math.sin(t * 3 * Math.PI) * fade;
      const waveHand = (0.85 + 0.45 * Math.sin(t * 6 * Math.PI)) * fade;
      return {
        ...base,
        mood: { type: "happy", amount: fade },
        yaw: 20 * rock,
        roll: -11 * rock,
        dx: 0.02 * rock,
        dy: -0.025 * Math.abs(rock),
        earL: 0.2 * fade,
        earR: 0.45 * fade,
        armL: 0.15 * fade,
        armR: waveHand,
      };
    }
    case "hop": {
      if (t < 0.18) {
        const q = Math.sin((t / 0.18) * Math.PI);
        return {
          ...base,
          mood: neutralMood(0, 0, 0.2 * q, 0),
          pitch: 8 * q,
          scaleX: 1 + 0.11 * q,
          scaleY: 1 - 0.12 * q,
          earL: -0.35 * q,
          earR: -0.35 * q,
          armL: -0.25 * q,
          armR: -0.25 * q,
        };
      }
      if (t < 0.74) {
        const q = (t - 0.18) / 0.56;
        const arc = Math.sin(q * Math.PI);
        return {
          ...base,
          mood: { type: "happy", amount: arc },
          pitch: -10 * arc,
          scaleX: 1 - 0.07 * arc,
          scaleY: 1 + 0.09 * arc,
          dy: -0.22 * arc,
          earL: 0.55 * arc,
          earR: 0.55 * arc,
          armL: 0.85 * arc,
          armR: 0.85 * arc,
        };
      }
      const q = Math.sin(((t - 0.74) / 0.26) * Math.PI);
      return {
        ...base,
        mood: { type: "happy", amount: 1 - (t - 0.74) / 0.26 },
        pitch: 6 * q,
        scaleX: 1 + 0.1 * q,
        scaleY: 1 - 0.1 * q,
        earL: -0.2 * q,
        earR: -0.2 * q,
        armL: 0.25 * q,
        armR: 0.25 * q,
      };
    }
    case "bow": {
      const b = Math.sin(t * Math.PI);
      return {
        ...base,
        mood: { type: "happy", amount: b },
        pitch: 28 * b,
        scaleX: 1 + 0.03 * b,
        scaleY: 1 - 0.05 * b,
        dy: 0.04 * b,
        earL: -0.3 * b,
        earR: -0.3 * b,
        armL: -0.35 * b,
        armR: -0.35 * b,
      };
    }
    case "pirouette": {
      const eased = t * t * (3 - 2 * t);
      const arc = Math.sin(t * Math.PI);
      return {
        ...base,
        mood: { type: "happy", amount: arc },
        yaw: 360 * eased,
        pitch: -6 * arc,
        scaleX: 1 - 0.03 * arc,
        scaleY: 1 + 0.04 * arc,
        dy: -0.14 * arc,
        earL: 0.35 * arc,
        earR: 0.35 * arc,
        armL: 0.9 * arc,
        armR: 0.9 * arc,
      };
    }
    case "backflip": {
      const arc = Math.sin(t * Math.PI);
      const flip = t < 0.15 ? 0 : Math.min(1, (t - 0.15) / 0.68);
      const eased = flip * flip * (3 - 2 * flip);
      return {
        ...base,
        mood: { type: "happy", amount: arc },
        pitch: -360 * eased,
        scaleX: 1 - 0.04 * arc,
        scaleY: 1 + 0.05 * arc,
        dy: -0.18 * arc,
        earL: 0.45 * arc,
        earR: 0.45 * arc,
        armL: 0.8 * arc,
        armR: 0.8 * arc,
      };
    }
    case "typing": {
      const sf = fade * fade * (3 - 2 * fade);
      const bob = (0.5 - 0.5 * Math.cos(t * 6 * Math.PI)) * sf;
      return {
        ...base,
        mood: { type: "scan", t },
        yaw: 6 * Math.sin(t * 2 * Math.PI) * sf,
        pitch: 6 * sf + 2.2 * bob,
        scaleY: 1 - 0.012 * bob,
      };
    }
    case "thinking": {
      const a = Math.sin(t * Math.PI);
      return {
        ...base,
        mood: { type: "thinking", t: t * 2.1 },
        yaw: 20 * a,
        pitch: -12 * a,
        roll: 7 * a,
      };
    }
    case "inspect": {
      const lean = Math.sin(t * Math.PI);
      return {
        ...base,
        mood: { type: "scan", t },
        yaw: 16 * Math.sin(t * 2 * Math.PI) * fade,
        pitch: 8 * lean,
        scaleX: 1 + 0.05 * lean,
        scaleY: 1 + 0.05 * lean,
      };
    }
    case "painting": {
      const sw = Math.sin(t * 3 * Math.PI) * fade;
      return {
        ...base,
        mood: { type: "rainbow", t: t * 1.5 },
        yaw: 16 * sw,
        roll: -8 * sw,
      };
    }
    default:
      return { ...base, mood: { type: "happy", amount: fade } };
  }
}

function expressionWeight(motion: SignatureMotion, t: number): number {
  const dur = getSignatureDuration(motion);
  const ranges: Record<SignatureMotion, [number, number]> = {
    skillet: [0.66, 0.94],
    comet: [0.68, 0.94],
    doze: [0.14, 0.73],
    heart: [0.06, 0.52],
    music: [0.1, 0.88],
    coffee: [0.44, 0.7],
  };
  const [from, to] = ranges[motion];
  const fade = 0.09 / dur;
  const rise = Math.min(1, Math.max(0, (t - from) / fade));
  const fall = Math.min(1, Math.max(0, (to - t) / fade));
  const w = Math.min(rise, fall);
  return w * w * (3 - 2 * w);
}

export function sampleSignatureMotion(motion: SignatureMotion, t: number): SampledPose {
  const dur = getSignatureDuration(motion);
  const amount = Math.min(1, t * 8, (1 - t) * 7);
  const w = expressionWeight(motion, t);

  let angle = 0;
  let rise = 0;
  let scale = 1;
  let yaw = 0;
  let pitch = 0;
  let earL = 0;
  let earR = 0;
  let armL = 0;
  let armR = 0;
  let mood: VisorMood = neutralMood(0, 0, 0, 0.35);
  let prop: Bot3DProp = { type: "none" };

  switch (motion) {
    case "skillet": {
      angle = -8 * Math.sin(2 * Math.PI * t) * amount;
      rise = 0.055 * Math.sin(2 * Math.PI * t) * amount;
      scale = 1 + amount * 0.025;
      yaw = 12 * amount;
      pitch = -8 * Math.sin(2 * Math.PI * t) * amount;
      const toss = Math.exp(-Math.pow((t - 0.34) / 0.1, 2));
      const caught = Math.exp(-Math.pow((t - 0.72) / 0.1, 2));
      earL = (0.42 * toss + 0.5 * caught) * amount;
      earR = (0.48 * toss + 0.55 * caught) * amount;
      armL = (0.22 + 0.38 * toss) * amount;
      armR = (0.36 + 0.95 * toss + 0.42 * caught) * amount;
      mood = w > 0.15 ? { type: "happy", amount: w } : neutralMood(0, 0, 0, 0.35);
      prop = { type: "skillet", t, amount };
      break;
    }
    case "comet": {
      angle = 10 * Math.sin(2 * Math.PI * t) * amount;
      rise = -0.065 * Math.sin(Math.PI * t);
      scale = 1 + amount * 0.032;
      yaw = 18 * Math.cos((t * 1.05 + 0.065) * 2 * Math.PI) * amount;
      pitch = -10 * amount;
      const a = (t * 1.15 + 0.08) * 2 * Math.PI;
      earL = (0.2 + 0.3 * Math.cos(a)) * amount;
      earR = (0.2 - 0.3 * Math.cos(a)) * amount;
      armL = (0.46 + 0.36 * Math.sin(a)) * amount;
      armR = (0.46 - 0.36 * Math.sin(a)) * amount;
      mood = w > 0.15 ? { type: "happy", amount: w } : neutralMood(0, 0, 0, 0.35);
      prop = { type: "comet", t, amount };
      break;
    }
    case "doze": {
      angle = (19 * Math.sin(Math.PI * t) - 9 * Math.exp(-Math.pow((t - 0.76) / 0.07, 2))) * amount;
      rise = 0.12 * Math.sin(Math.PI * t) * amount;
      scale = 1 - amount * 0.075;
      yaw = 8 * amount;
      pitch = 22 * amount;
      const startle = Math.exp(-Math.pow((t - 0.76) / 0.07, 2));
      const drowsy = -0.32 * amount + 0.95 * startle;
      earL = drowsy;
      earR = drowsy;
      armL = -0.22 * amount + 0.85 * startle;
      armR = -0.22 * amount + 0.85 * startle;
      mood = { type: "sleepy", amount: w };
      break;
    }
    case "heart": {
      angle = (-11 * Math.sin(Math.PI * t) + 4 * Math.sin(3 * Math.PI * t)) * amount;
      rise = -0.055 * Math.sin(Math.PI * t) * amount;
      scale = 1 + 0.045 * Math.sin(Math.PI * t) * amount;
      yaw = 14 * Math.sin(Math.PI * t) * amount;
      pitch = -8 * Math.sin(Math.PI * t) * amount;
      const kiss = Math.sin(Math.PI * t) * amount;
      earL = 0.22 * kiss;
      earR = 0.42 * kiss;
      armL = 0.25 * kiss;
      armR = 0.98 * kiss;
      mood = w > 0.15 ? { type: "heart", amount: w } : neutralMood(0, 0, 0, 0.35);
      break;
    }
    case "music": {
      const beat = Math.sin(6 * Math.PI * t);
      angle = 9.5 * Math.sin(3 * Math.PI * t) * amount;
      rise = -0.05 * Math.abs(beat) * amount;
      scale = 1 + 0.032 * Math.abs(beat) * amount;
      yaw = 16 * Math.sin(3 * Math.PI * t) * amount;
      pitch = -6 * Math.abs(beat) * amount;
      const bAmt = beat * amount;
      earL = 0.18 * bAmt;
      earR = -0.18 * bAmt;
      armL = 0.25 * amount + 0.22 * bAmt;
      armR = 0.25 * amount - 0.22 * bAmt;
      mood = { type: "music", t: t * dur };
      break;
    }
    case "coffee": {
      angle = 5.5 * Math.sin(2 * Math.PI * t) * amount;
      rise = 0.03 * Math.sin(2 * Math.PI * t) * amount;
      scale = 1 + 0.018 * Math.sin(Math.PI * t) * amount;
      yaw = 14 * amount;
      pitch = 4 * Math.sin(2 * Math.PI * t) * amount;
      const sip = Math.exp(-Math.pow((t - 0.54) / 0.16, 2));
      earL = 0.28 * sip * amount;
      earR = 0.32 * sip * amount;
      armL = 0.12 * amount;
      armR = (0.48 + 0.58 * sip) * amount;
      mood = w > 0.15 ? { type: "happy", amount: w } : neutralMood(0, 0, 0, 0.35);
      prop = { type: "coffee", t, amount };
      break;
    }
  }

  return {
    mood,
    prop,
    yaw,
    pitch,
    roll: -angle,
    scaleX: 1 + (1 - scale) * 0.4,
    scaleY: scale,
    dx: 0,
    dy: rise,
    earL,
    earR,
    armL,
    armR,
  };
}

export interface SpringState {
  v: number;
  vel: number;
}

export interface OverlaySprings {
  hoverScale: SpringState;
  hoverDy: SpringState;
  sly: SpringState;
  dragTilt: SpringState;
  bounceX: SpringState;
  bounceY: SpringState;
  popScale: SpringState;
}

export function createOverlaySprings(): OverlaySprings {
  return {
    hoverScale: { v: 1, vel: 0 },
    hoverDy: { v: 0, vel: 0 },
    sly: { v: 0.35, vel: 0 },
    dragTilt: { v: 0, vel: 0 },
    bounceX: { v: 1, vel: 0 },
    bounceY: { v: 1, vel: 0 },
    popScale: { v: 1, vel: 0 },
  };
}

export function stepSpring(s: SpringState, target: number, dt: number, response: number, damping: number): number {
  const clampedDt = Math.min(0.04, Math.max(0.001, dt));
  const omega = (2 * Math.PI) / response;
  const acc = omega * omega * (target - s.v) - 2 * damping * omega * s.vel;
  s.vel += acc * clampedDt;
  s.v += s.vel * clampedDt;
  return s.v;
}

export function stepOverlaySprings(
  s: OverlaySprings,
  dt: number,
  targets: {
    hovered: boolean;
    dropTargeted: boolean;
    dragging: boolean;
    dragTiltTarget: number;
    landingBounce: boolean;
    burst: boolean;
  }
) {
  const targetScale = targets.dropTargeted ? 1.09 : !targets.dragging && targets.hovered ? 1.025 : targets.dragging ? 1.03 : 1.0;
  const targetDy = targets.dropTargeted ? -0.055 : !targets.dragging && targets.hovered ? -0.028 : targets.dragging ? -0.035 : 0;
  const targetSly = targets.hovered || targets.dropTargeted ? 0.92 : 0.35;
  const targetBx = targets.landingBounce ? 1.06 : 1.0;
  const targetBy = targets.landingBounce ? 0.93 : 1.0;
  const targetPop = targets.burst ? 1.035 : 1.0;

  return {
    hoverScale: stepSpring(s.hoverScale, targetScale, dt, 0.3, 0.72),
    hoverDy: stepSpring(s.hoverDy, targetDy, dt, 0.3, 0.72),
    sly: stepSpring(s.sly, targetSly, dt, 0.28, 0.78),
    dragTilt: stepSpring(s.dragTilt, targets.dragTiltTarget, dt, 0.2, 0.62),
    bounceX: stepSpring(s.bounceX, targetBx, dt, 0.32, 0.46),
    bounceY: stepSpring(s.bounceY, targetBy, dt, 0.32, 0.46),
    popScale: stepSpring(s.popScale, targetPop, dt, 0.36, 0.55),
  };
}
