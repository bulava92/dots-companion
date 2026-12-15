import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  eventToCanonicalHotkey,
  findHotkeyConflict,
  formatHotkeyDisplay,
  hasCustomHotkeys,
  HOTKEY_ACTIONS,
  resolveHotkey,
  type HotkeyActionId,
} from "../lib/hotkeys";
import { useUiLanguage } from "../lib/i18n";
import { setHotkeyRecording } from "../lib/tauri";
import type { AppSettings } from "../types/companion";
import { SwitchRow } from "./SwitchRow";

interface Props {
  settings: AppSettings;
  patchSettings: (patch: Partial<AppSettings>) => Promise<void>;
}

export const HotKeysSection: React.FC<Props> = ({ settings, patchSettings }) => {
  const { t } = useUiLanguage();
  const [expanded, setExpanded] = useState(false);
  const [recordingId, setRecordingId] = useState<HotkeyActionId | null>(null);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const recordingRef = useRef<HotkeyActionId | null>(null);
  recordingRef.current = recordingId;

  const visibleActions = useMemo(
    () => HOTKEY_ACTIONS.filter((a) => !a.requiresDots || settings.dotsEnabled),
    [settings.dotsEnabled]
  );

  const activeCount = useMemo(
    () => visibleActions.filter((a) => resolveHotkey(settings, a.id) !== null).length,
    [visibleActions, settings]
  );

  const isCustomized = useMemo(() => hasCustomHotkeys(settings), [settings]);

  const stopRecording = useCallback(() => {
    if (recordingRef.current !== null) {
      recordingRef.current = null;
      setRecordingId(null);
      void setHotkeyRecording(false);
    }
  }, []);

  const startRecording = useCallback((id: HotkeyActionId) => {
    setErrorMsg(null);
    if (recordingRef.current === id) {
      stopRecording();
      return;
    }
    const alreadyRecording = recordingRef.current !== null;
    recordingRef.current = id;
    setRecordingId(id);
    if (!alreadyRecording) {
      void setHotkeyRecording(true);
    }
  }, [stopRecording]);

  useEffect(() => {
    if (!expanded) {
      stopRecording();
      setErrorMsg(null);
    }
  }, [expanded, stopRecording]);

  useEffect(() => {
    return () => {
      if (recordingRef.current !== null) {
        recordingRef.current = null;
        void setHotkeyRecording(false);
      }
    };
  }, []);

  const commitHotkey = useCallback(
    async (id: HotkeyActionId, nextCombo: string | null) => {
      const def = HOTKEY_ACTIONS.find((a) => a.id === id);
      const nextMap: Record<string, string | null> = { ...(settings.customHotkeys ?? {}) };
      if (def && nextCombo === def.defaultCombo) {
        delete nextMap[id];
      } else {
        nextMap[id] = nextCombo;
      }
      await patchSettings({ customHotkeys: nextMap });
    },
    [patchSettings, settings.customHotkeys]
  );

  useEffect(() => {
    if (!recordingId) return;

    const onKeyDown = (e: KeyboardEvent) => {
      e.preventDefault();
      e.stopPropagation();

      const parsed = eventToCanonicalHotkey(e);
      if (parsed.kind === "ignore") return;
      if (parsed.kind === "cancel") {
        setErrorMsg(null);
        stopRecording();
        return;
      }
      if (parsed.kind === "error") {
        if (parsed.reason === "needModifier") {
          setErrorMsg(t("Добавь Ctrl, Alt или Win (либо клавишу F1–F12)"));
        } else if (parsed.reason === "reserved") {
          setErrorMsg(t("Ctrl+V зарезервирован для вставки в кармашек"));
        } else {
          setErrorMsg(t("Эта клавиша не поддерживается для глобального хоткея"));
        }
        return;
      }

      const conflict = findHotkeyConflict(settings, recordingId, parsed.combo);
      if (conflict) {
        const pretty = formatHotkeyDisplay(parsed.combo);
        setErrorMsg(
          t(
            `${pretty} уже используется для «${t(conflict.label)}»`,
            `${pretty} is already used by "${t(conflict.label)}"`
          )
        );
        return;
      }

      const targetId = recordingId;
      setErrorMsg(null);
      stopRecording();
      void commitHotkey(targetId, parsed.combo);
    };

    const onBlur = () => {
      stopRecording();
    };

    window.addEventListener("keydown", onKeyDown, true);
    window.addEventListener("blur", onBlur);
    return () => {
      window.removeEventListener("keydown", onKeyDown, true);
      window.removeEventListener("blur", onBlur);
    };
  }, [commitHotkey, recordingId, settings, stopRecording, t]);

  const handleClear = (id: HotkeyActionId) => {
    if (recordingId === id) {
      stopRecording();
    }
    setErrorMsg(null);
    void commitHotkey(id, null);
  };

  const handleResetAll = () => {
    stopRecording();
    setErrorMsg(null);
    void patchSettings({ customHotkeys: {} });
  };

  return (
    <section className="cc-card">
      <div className="cc-switch-stack">
        <SwitchRow
          title={t("Глобальные горячие клавиши")}
          subtitle={t("Работают из любого окна Windows; можно переназначить под себя")}
          checked={settings.hotKeysEnabled}
          onChange={(v) => {
            if (!v) stopRecording();
            void patchSettings({ hotKeysEnabled: v });
          }}
        />
      </div>

      <button
        type="button"
        className={`cc-hotkey-toggle ${expanded ? "is-open" : ""}`}
        onClick={() => setExpanded((v) => !v)}
        aria-expanded={expanded}
      >
        <span className="cc-hotkey-toggle-label">
          <span className="cc-hotkey-chevron">{expanded ? "▾" : "▸"}</span>
          <span>{t("Настроить сочетания клавиш")}</span>
        </span>
        <span className="cc-hotkey-count">
          {activeCount}/{visibleActions.length}
        </span>
      </button>

      {expanded && (
        <div className={`cc-hotkey-panel ${!settings.hotKeysEnabled ? "is-disabled" : ""}`}>
          <div className="cc-hotkey-list">
            {visibleActions.map((action) => {
              const combo = resolveHotkey(settings, action.id);
              const isRecording = recordingId === action.id;
              return (
                <div key={action.id} className="cc-hotkey-row">
                  <span className="cc-hotkey-name">{t(action.label)}</span>
                  <div className="cc-hotkey-controls">
                    <button
                      type="button"
                      className={`cc-hotkey-recorder ${isRecording ? "is-recording" : ""} ${!combo && !isRecording ? "is-empty" : ""}`}
                      onClick={() => startRecording(action.id)}
                      title={
                        isRecording
                          ? t("Нажми новое сочетание или Esc для отмены")
                          : t("Нажми, чтобы переназначить")
                      }
                    >
                      {isRecording
                        ? t("Нажми клавиши…")
                        : combo
                        ? formatHotkeyDisplay(combo)
                        : t("Не назначено")}
                    </button>
                    {combo && (
                      <button
                        type="button"
                        className="cc-hotkey-clear"
                        title={t("Отключить сочетание")}
                        aria-label={t("Отключить сочетание")}
                        onClick={() => handleClear(action.id)}
                      >
                        ✕
                      </button>
                    )}
                  </div>
                </div>
              );
            })}
          </div>

          {errorMsg && <div className="cc-hotkey-error">{errorMsg}</div>}

          <div className="cc-hotkey-footer">
            <span className="cc-hotkey-hint">
              {recordingId
                ? t("Esc — отменить запись")
                : t("Кликни по сочетанию, чтобы перезаписать")}
            </span>
            <button
              type="button"
              className="cc-pill-btn"
              disabled={!isCustomized}
              onClick={handleResetAll}
            >
              {t("Сбросить по умолчанию")}
            </button>
          </div>
        </div>
      )}
    </section>
  );
};
