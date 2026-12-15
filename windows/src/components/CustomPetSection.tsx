import React, { useEffect, useState } from "react";
import { createPortal } from "react-dom";
import {
  deleteCustomPet,
  getAiPetPrompt,
  importCustomPetFromText,
  loadCustomPets,
  selectCustomPet,
  subscribeCustomPets,
  type CustomPetSpec,
} from "../lib/customPets";
import { copyCustomPetJson } from "../lib/customPetShare";
import { useUiLanguage } from "../lib/i18n";
import { CustomPetThumb, CustomPetThumbBatcher } from "./CustomPetThumb";
import "../styles/custom-pet-share.css";

export interface ShareableRoomInfo {
  id: string;
  name: string;
}

interface CustomPetSectionProps {
  activeCustomId: string | null;
  connectedRooms?: ShareableRoomInfo[];
  onShareToRoom?: (pet: CustomPetSpec, room: ShareableRoomInfo) => void;
  onOpenStudio: (pet: CustomPetSpec | null) => void;
}

export const CustomPetSection: React.FC<CustomPetSectionProps> = ({
  activeCustomId,
  connectedRooms = [],
  onShareToRoom,
  onOpenStudio,
}) => {
  const { t } = useUiLanguage();
  const [customPets, setCustomPets] = useState<CustomPetSpec[]>(() => loadCustomPets());
  const [promptCopied, setPromptCopied] = useState(false);
  const [petImportMsg, setPetImportMsg] = useState<string | null>(null);
  const [sharedPetId, setSharedPetId] = useState<string | null>(null);
  const [shareMenu, setShareMenu] = useState<{ pet: CustomPetSpec; left: number; top: number } | null>(null);

  useEffect(() => {
    return subscribeCustomPets(() => {
      setCustomPets(loadCustomPets());
    });
  }, []);

  useEffect(() => {
    if (!shareMenu) return;
    const close = () => setShareMenu(null);
    window.addEventListener("click", close);
    window.addEventListener("scroll", close, true);
    window.addEventListener("blur", close);
    return () => {
      window.removeEventListener("click", close);
      window.removeEventListener("scroll", close, true);
      window.removeEventListener("blur", close);
    };
  }, [shareMenu]);

  const activePet = customPets.find((p) => p.id === activeCustomId) ?? null;

  const flashShared = (petId: string) => {
    setSharedPetId(petId);
    window.setTimeout(() => {
      setSharedPetId((cur) => (cur === petId ? null : cur));
    }, 1500);
  };

  const handleCopyPet = (pet: CustomPetSpec) => {
    void copyCustomPetJson(pet).then((ok) => {
      if (!ok) return;
      flashShared(pet.id);
    });
  };

  const handleShareClick = (e: React.MouseEvent<HTMLButtonElement>, pet: CustomPetSpec) => {
    e.stopPropagation();
    if (connectedRooms.length > 0 && onShareToRoom) {
      const rect = e.currentTarget.getBoundingClientRect();
      const menuW = 204;
      const left = Math.min(
        Math.max(10, rect.right - menuW),
        Math.max(10, window.innerWidth - menuW - 10)
      );
      const top = Math.min(rect.bottom + 6, Math.max(10, window.innerHeight - 130));
      setShareMenu((cur) => (cur?.pet.id === pet.id ? null : { pet, left, top }));
    } else {
      handleCopyPet(pet);
    }
  };

  return (
    <section className="cc-card">
      <CustomPetThumbBatcher pets={customPets} />

      <div className="cc-card-head">
        <div>
          <h2 className="cc-card-title">{t("Конструктор и свои питомцы")}</h2>
          <p className="cc-card-sub">
            {t("Создай питомца вручную с 3D-превью или вставь JSON из ChatGPT / Claude / Gemini по подписке")}
          </p>
        </div>
      </div>

      <div className="cc-inline-actions" style={{ marginBottom: 10 }}>
        <button
          type="button"
          className="cc-pill-btn is-accent"
          onClick={() => onOpenStudio(activePet)}
        >
          {t("Конструктор")}
        </button>
        <button
          type="button"
          className="cc-pill-btn"
          onClick={() => {
            void navigator.clipboard?.writeText(getAiPetPrompt());
            setPromptCopied(true);
            window.setTimeout(() => setPromptCopied(false), 2000);
          }}
        >
          {promptCopied ? t("Промпт скопирован!") : t("Промпт для ИИ")}
        </button>
        <button
          type="button"
          className="cc-pill-btn"
          onClick={() => {
            void navigator.clipboard?.readText().then((txt) => {
              const imported = importCustomPetFromText(txt || "");
              setPetImportMsg(
                imported
                  ? t(`Применён питомец «${imported.name}»`, `Applied pet "${imported.name}"`)
                  : t("В буфере не найден валидный pet.json")
              );
            });
          }}
        >
          {t("Вставить из буфера")}
        </button>
        {activeCustomId && (
          <button
            type="button"
            className="cc-link-btn"
            onClick={() => selectCustomPet(null)}
          >
            {t("Сбросить на базовый")}
          </button>
        )}
      </div>

      {petImportMsg && <div className="cc-muted" style={{ marginBottom: 8 }}>{petImportMsg}</div>}

      {customPets.length > 0 ? (
        <div className="cc-grid-2">
          {customPets.map((pet) => {
            const isShared = sharedPetId === pet.id;
            return (
              <div
                key={pet.id}
                className={`cps-pet-card ${activeCustomId === pet.id ? "is-selected" : ""}`}
                onClick={() => selectCustomPet(pet.id)}
              >
                <CustomPetThumb pet={pet} size={38} />
                <span className="cps-pet-card-name">{pet.name}</span>
                <span className="cps-pet-card-actions">
                  <button
                    type="button"
                    className={`cps-card-icon-btn ${isShared ? "is-ok" : ""}`}
                    title={
                      connectedRooms.length > 0
                        ? t("Поделиться в комнате или скопировать скин")
                        : t("Скопировать скин (JSON) для отправки")
                    }
                    aria-label={t("Поделиться", "Share")}
                    onClick={(e) => handleShareClick(e, pet)}
                  >
                    {isShared ? "✓" : "↗"}
                  </button>
                  <button
                    type="button"
                    className="cps-card-icon-btn"
                    title={t("Редактировать", "Edit")}
                    aria-label={t("Редактировать", "Edit")}
                    onClick={(e) => {
                      e.stopPropagation();
                      onOpenStudio(pet);
                    }}
                  >
                    ✎
                  </button>
                  <button
                    type="button"
                    className="cps-card-icon-btn is-danger"
                    title={t("Удалить", "Delete")}
                    aria-label={t("Удалить", "Delete")}
                    onClick={(e) => {
                      e.stopPropagation();
                      deleteCustomPet(pet.id);
                    }}
                  >
                    ✕
                  </button>
                </span>
              </div>
            );
          })}
        </div>
      ) : (
        <div className="cc-muted">
          {t("Пока нет сохранённых питомцев — открой «Конструктор» или вставь JSON из ИИ.")}
        </div>
      )}

      {shareMenu &&
        typeof document !== "undefined" &&
        createPortal(
          <div
            className="cps-share-menu"
            style={{ left: shareMenu.left, top: shareMenu.top }}
            onClick={(e) => e.stopPropagation()}
          >
            {connectedRooms.map((room) => (
              <button
                key={room.id}
                type="button"
                className="cps-share-menu-item"
                onClick={() => {
                  const targetPet = shareMenu.pet;
                  setShareMenu(null);
                  onShareToRoom?.(targetPet, room);
                  flashShared(targetPet.id);
                }}
              >
                <span>➤</span>
                <span>{t(`Отправить в «${room.name}»`, `Send to "${room.name}"`)}</span>
              </button>
            ))}
            <div className="cps-share-menu-sep" />
            <button
              type="button"
              className="cps-share-menu-item"
              onClick={() => {
                const targetPet = shareMenu.pet;
                setShareMenu(null);
                handleCopyPet(targetPet);
              }}
            >
              <span>⧉</span>
              <span>{t("Скопировать JSON скина", "Copy Skin JSON")}</span>
            </button>
          </div>,
          document.body
        )}
    </section>
  );
};
