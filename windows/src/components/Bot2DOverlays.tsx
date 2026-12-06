import React, { useEffect, useMemo, useRef } from "react";
import type { SignatureMotion } from "../types/companion";
import { drawRoundedRectPath } from "./Bot3DCanvas";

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
