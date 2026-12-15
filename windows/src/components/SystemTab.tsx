import React, { useEffect, useState } from "react";
import { useUiLanguage } from "../lib/i18n";
import type { useAppUpdater } from "../lib/updater";
import type { AppSettings, ChatOpenMode } from "../types/companion";
import { SwitchRow } from "./SwitchRow";
import { UpdateSystemRow } from "./UpdateBanner";

interface Props {
  settings: AppSettings;
  runtimeDir: string;
  autostartOn: boolean;
  onToggleAutostart: (enabled: boolean) => void;
  patchSettings: (patch: Partial<AppSettings>) => Promise<void>;
  onOpenDiagnostics: () => void;
  updater: ReturnType<typeof useAppUpdater>;
}

export const SystemTab: React.FC<Props> = ({
  settings,
  runtimeDir,
  autostartOn,
  onToggleAutostart,
  patchSettings,
  onOpenDiagnostics,
  updater,
}) => {
  const { t } = useUiLanguage();
  const [chatDraft, setChatDraft] = useState(settings.chatUrl || "https://chatgpt.com/");
  const [chatAppDraft, setChatAppDraft] = useState(settings.chatAppPath || "");

  useEffect(() => {
    setChatDraft(settings.chatUrl || "https://chatgpt.com/");
  }, [settings.chatUrl]);

  useEffect(() => {
    setChatAppDraft(settings.chatAppPath || "");
  }, [settings.chatAppPath]);

  return (
    <div className="cc-page">
      <header className="cc-page-header">
        <div>
          <h1 className="cc-h1">{t("Система")}</h1>
          <p className="cc-subtitle">
            {t("Модули, скриншоты, сеть, автозапуск, диагностика и обновления")}
          </p>
        </div>
      </header>

      <section className="cc-card">
        <div className="cc-card-head">
          <div>
            <h2 className="cc-card-title">{t("Модули и интеграции")}</h2>
            <p className="cc-card-sub">
              {t("Отключи Dots / MCP, чтобы питомец работал полностью автономно")}
            </p>
          </div>
        </div>
        <div className="cc-switch-stack">
          <SwitchRow
            title={t("Интеграция Dots / MCP (inbox и чат)")}
            checked={settings.dotsEnabled}
            onChange={(v) => void patchSettings({ dotsEnabled: v })}
          />
          {settings.dotsEnabled && (
            <div className="cc-sub-panel">
              <div className="cc-row-between">
                <span className="cc-field-label">{t("Открывать чат через")}</span>
                <div className="cc-segmented">
                  {(
                    [
                      ["app", t("Приложение")],
                      ["browser", t("Сайт (браузер)")],
                    ] as [ChatOpenMode, string][]
                  ).map(([mode, label]) => (
                    <button
                      key={mode}
                      type="button"
                      className={`cc-seg-btn ${settings.chatOpenMode === mode ? "is-active" : ""}`}
                      onClick={() => void patchSettings({ chatOpenMode: mode })}
                    >
                      {label}
                    </button>
                  ))}
                </div>
              </div>

              <div className="cc-field-group">
                <span className="cc-field-label">{t("URL чата")}</span>
                <input
                  className="cc-input"
                  value={chatDraft}
                  onChange={(e) => setChatDraft(e.target.value)}
                  onBlur={() =>
                    void patchSettings({ chatUrl: chatDraft.trim() || "https://chatgpt.com/" })
                  }
                />
              </div>

              {settings.chatOpenMode === "app" && (
                <div className="cc-field-group">
                  <span className="cc-field-label">
                    {t("Путь к приложению (опционально — автопоиск ChatGPT/Codex)")}
                  </span>
                  <input
                    className="cc-input"
                    placeholder="C:\\Users\\...\\ChatGPT.exe"
                    value={chatAppDraft}
                    onChange={(e) => setChatAppDraft(e.target.value)}
                    onBlur={() => void patchSettings({ chatAppPath: chatAppDraft.trim() })}
                  />
                </div>
              )}

              <div className="cc-field-group">
                <span className="cc-field-label">{t("Папка протокола MCP")}</span>
                <code className="cc-code">{runtimeDir || "%APPDATA%\\dots-companion"}</code>
              </div>
            </div>
          )}

          <div className="cc-divider" />

          <SwitchRow
            title={t("Связь питомцев (Pet Link / Мини-чат)")}
            checked={settings.petLinkEnabled}
            onChange={(v) => void patchSettings({ petLinkEnabled: v })}
          />
        </div>
      </section>

      <section className="cc-card">
        <h2 className="cc-card-title">{t("Скриншоты и сеть")}</h2>
        <div className="cc-switch-stack">
          <SwitchRow
            title={t("Скриншоты сразу в буфер обмена")}
            subtitle={t(
              "Автоматически копировать новые скриншоты из Pictures\\Screenshots в буфер (для Win+PrtSc и др.)"
            )}
            checked={settings.screenshotToClipboard ?? false}
            onChange={(v) => void patchSettings({ screenshotToClipboard: v })}
          />
          {settings.screenshotToClipboard && (
            <div className="cc-sub-panel">
              <SwitchRow
                title={t("Удалять файл скриншота после копирования")}
                subtitle={t("Убирать сохранённый файл с диска, как только картинка попала в буфер")}
                checked={settings.screenshotDeleteOriginal ?? false}
                onChange={(v) => void patchSettings({ screenshotDeleteOriginal: v })}
              />
            </div>
          )}
          <SwitchRow
            title={t("Мониторинг сети и VPN")}
            subtitle={t("Предупреждает карточкой при обрыве интернета или VPN-туннеля")}
            checked={settings.healthMonitorEnabled ?? true}
            onChange={(v) => void patchSettings({ healthMonitorEnabled: v })}
          />
        </div>
      </section>

      <section className="cc-card">
        <h2 className="cc-card-title">{t("Windows, диагностика и обновления")}</h2>
        <div className="cc-switch-stack">
          <SwitchRow
            title={t("Запускать при входе в Windows")}
            checked={autostartOn}
            onChange={onToggleAutostart}
          />
        </div>
        <div className="cc-divider" />
        <div className="cc-row-between" style={{ marginBottom: 8 }}>
          <span className="cc-field-label">{t("Диагностика приложения", "App diagnostics")}</span>
          <button type="button" className="cc-pill-btn" onClick={onOpenDiagnostics}>
            {t("Открыть отчёт", "Open report")}
          </button>
        </div>
        <UpdateSystemRow
          currentVersion={updater.currentVersion}
          state={updater.state}
          onCheck={() => void updater.checkForUpdates(true)}
          onInstall={(rel) => void updater.installUpdate(rel)}
        />
      </section>
    </div>
  );
};
