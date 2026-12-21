export type GameSoundKind = "move" | "miss" | "hit" | "sunk" | "win" | "lose" | "draw";

let audioCtx: AudioContext | null = null;
let suspendTimer: number | null = null;

function scheduleSuspend(): void {
  if (typeof window === "undefined") return;
  if (suspendTimer !== null) window.clearTimeout(suspendTimer);
  suspendTimer = window.setTimeout(() => {
    suspendTimer = null;
    if (audioCtx && audioCtx.state === "running") {
      void audioCtx.suspend().catch(() => {});
    }
  }, 2500);
}

function getAudioContext(): AudioContext | null {
  try {
    if (!audioCtx) {
      const Ctor =
        window.AudioContext ||
        (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext;
      if (!Ctor) return null;
      audioCtx = new Ctor();
    }
    if (suspendTimer !== null) {
      window.clearTimeout(suspendTimer);
      suspendTimer = null;
    }
    if (audioCtx.state === "suspended") {
      void audioCtx.resume().catch(() => {});
    }
    return audioCtx;
  } catch {
    return null;
  }
}

function playTone(
  ctx: AudioContext,
  startFreq: number,
  endFreq: number,
  offsetSec: number,
  durSec: number,
  volume: number,
  type: OscillatorType = "sine"
) {
  const t = ctx.currentTime + offsetSec;
  const osc = ctx.createOscillator();
  const gain = ctx.createGain();
  osc.type = type;
  osc.frequency.setValueAtTime(startFreq, t);
  if (endFreq !== startFreq) {
    osc.frequency.exponentialRampToValueAtTime(Math.max(20, endFreq), t + durSec);
  }
  gain.gain.setValueAtTime(0.0001, t);
  gain.gain.linearRampToValueAtTime(volume, t + Math.min(0.012, durSec * 0.25));
  gain.gain.exponentialRampToValueAtTime(0.0001, t + durSec);
  osc.connect(gain);
  gain.connect(ctx.destination);
  osc.start(t);
  osc.stop(t + durSec + 0.02);
}

export function playGameSound(kind: GameSoundKind): void {
  try {
    const ctx = getAudioContext();
    if (!ctx) return;
    switch (kind) {
      case "move":
        playTone(ctx, 520, 360, 0, 0.055, 0.07, "triangle");
        break;
      case "miss":
        playTone(ctx, 420, 180, 0, 0.14, 0.08, "sine");
        break;
      case "hit":
        playTone(ctx, 280, 130, 0, 0.12, 0.13, "triangle");
        playTone(ctx, 660, 880, 0.01, 0.08, 0.06, "sine");
        break;
      case "sunk":
        playTone(ctx, 260, 85, 0, 0.2, 0.14, "triangle");
        playTone(ctx, 190, 65, 0.09, 0.24, 0.12, "triangle");
        break;
      case "win":
        playTone(ctx, 523.25, 523.25, 0, 0.14, 0.08, "sine");
        playTone(ctx, 659.25, 659.25, 0.07, 0.14, 0.08, "sine");
        playTone(ctx, 783.99, 783.99, 0.14, 0.16, 0.09, "sine");
        playTone(ctx, 1046.5, 1046.5, 0.21, 0.24, 0.09, "sine");
        break;
      case "lose":
        playTone(ctx, 349.23, 311.13, 0, 0.16, 0.08, "sine");
        playTone(ctx, 277.18, 220, 0.12, 0.24, 0.08, "sine");
        break;
      case "draw":
        playTone(ctx, 440, 440, 0, 0.11, 0.07, "sine");
        playTone(ctx, 523.25, 523.25, 0.09, 0.15, 0.07, "sine");
        break;
    }
    scheduleSuspend();
  } catch {
    // Ignore audio errors
  }
}
