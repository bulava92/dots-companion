import React, { useEffect, useMemo, useRef, useState } from "react";
import {
  customPetSignature,
  saveCustomPet,
  type CustomPetSpec,
} from "../lib/customPets";
import { copyCustomPetJson } from "../lib/customPetShare";
import { useUiLanguage } from "../lib/i18n";
import type { Bot3DPose } from "../types/companion";
import { Bot3DCanvas } from "./Bot3DCanvas";
import "../styles/custom-pet-share.css";

const thumbCache = new Map<string, string>();
const thumbListeners = new Set<() => void>();

function notifyThumbListeners() {
  thumbListeners.forEach((fn) => fn());
}

function setCachedThumb(sig: string, dataUrl: string) {
  thumbCache.set(sig, dataUrl);
  if (thumbCache.size > 48) {
    const first = thumbCache.keys().next().value;
    if (first) thumbCache.delete(first);
  }
  notifyThumbListeners();
}

export function useCustomPetThumb(pet: CustomPetSpec): string | null {
  const sig = customPetSignature(pet);
  const [, setTick] = useState(0);

  useEffect(() => {
    const cb = () => setTick((n) => n + 1);
    thumbListeners.add(cb);
    return () => {
      thumbListeners.delete(cb);
    };
  }, []);

  return thumbCache.get(sig) ?? null;
}

export const CustomPetThumbBatcher: React.FC<{ pets: CustomPetSpec[] }> = ({ pets }) => {
  const [, setTick] = useState(0);
  const capturedSigRef = useRef<string>("");

  useEffect(() => {
    const cb = () => setTick((n) => n + 1);
    thumbListeners.add(cb);
    return () => {
      thumbListeners.delete(cb);
    };
  }, []);

  const nextPet = useMemo(() => {
    for (const p of pets) {
      if (!thumbCache.has(customPetSignature(p))) return p;
    }
    return null;
  }, [pets, thumbCache.size]);

  const poseRef = useRef<Bot3DPose>({
    mood: { type: "neutral", blink: 0, lookX: 0.12, lookY: -0.04, sly: 0.3 },
    skin: "obsidian",
    eyeColor: "ice",
    prop: { type: "none" },
    visorLabel: null,
    ringAlert: false,
    yaw: 16,
    pitch: -5,
    roll: 0,
    scaleX: 1,
    scaleY: 1,
    scaleZ: 1,
    dx: 0,
    dy: 0,
    workingGlow: 0,
    nightDim: false,
    earL: 0,
    earR: 0,
    armL: 0,
    armR: 0,
    hdrGlow: false,
  });

  if (!nextPet) return null;
  const targetSig = customPetSignature(nextPet);

  return (
    <div className="cps-thumb-offscreen" aria-hidden="true">
      <Bot3DCanvas
        size={96}
        poseRef={poseRef}
        customPetOverride={nextPet}
        onFrameRendered={(canvas) => {
          if (capturedSigRef.current === targetSig || thumbCache.has(targetSig)) return;
          capturedSigRef.current = targetSig;
          try {
            const url = canvas.toDataURL("image/png");
            if (url && url.length > 64) {
              setCachedThumb(targetSig, url);
            }
          } catch {
            // ignore tainted canvas
          }
        }}
      />
    </div>
  );
};

export const CustomPetThumb: React.FC<{ pet: CustomPetSpec; size?: number }> = ({ pet, size = 38 }) => {
  const src = useCustomPetThumb(pet);
  const radius = Math.round(size * 0.28);

  return (
    <span
      className="cps-thumb-wrap"
      style={{
        width: size,
        height: size,
        borderRadius: radius,
        borderColor: `${pet.visor.eyeColor}55`,
        background: `radial-gradient(circle, ${pet.visor.eyeColor}38 0%, rgba(10,12,20,0.62) 78%)`,
      }}
    >
      {src ? (
        <img className="cps-thumb-img" src={src} alt={pet.name} />
      ) : (
        <span
          className="cps-thumb-fallback"
          style={{
            background: pet.body.color,
            border: `2px solid ${pet.body.trimColor}`,
          }}
        />
      )}
    </span>
  );
};

export const SharedPetChatCard: React.FC<{ pet: CustomPetSpec; isOut?: boolean }> = ({ pet, isOut = false }) => {
  const { t } = useUiLanguage();
  const [justApplied, setJustApplied] = useState(false);
  const [copied, setCopied] = useState(false);

  return (
    <div className="cps-chat-skin-card">
      <CustomPetThumbBatcher pets={[pet]} />
      <CustomPetThumb pet={pet} size={46} />
      <div className="cps-chat-skin-meta">
        <div>
          <div className="cps-chat-skin-name">{pet.name}</div>
          <div className="cps-chat-skin-tag">{t("Скин Пикси", "Pixie Skin")}</div>
        </div>
        {!isOut && (
          <div className="cps-chat-skin-btns">
            <button
              type="button"
              className="cps-chat-skin-apply"
              onClick={() => {
                saveCustomPet(pet, true);
                setJustApplied(true);
                window.setTimeout(() => setJustApplied(false), 1600);
              }}
            >
              {justApplied ? `✓ ${t("Применить", "Apply")}` : t("Применить", "Apply")}
            </button>
            <button
              type="button"
              className={`cps-card-icon-btn ${copied ? "is-ok" : ""}`}
              title={t("Скопировать JSON скина", "Copy Skin JSON")}
              onClick={() => {
                void copyCustomPetJson(pet).then((ok) => {
                  if (!ok) return;
                  setCopied(true);
                  window.setTimeout(() => setCopied(false), 1600);
                });
              }}
            >
              {copied ? "✓" : "⧉"}
            </button>
          </div>
        )}
      </div>
    </div>
  );
};
