import React, { useEffect, useState } from "react";
import {
  AI_PROVIDERS,
  AI_TASK_ROLES,
  availableModelsFor,
  defaultAIBrainConfig,
  effectiveBaseURL,
  fetchProviderModels,
  getProviderMeta,
  loadAIBrainConfig,
  resolvedRouteFor,
  resolveProviderKey,
  saveAIBrainConfig,
  type AIBrainConfig,
  type AIComputerAccessMode,
  type AIProviderKind,
  type AIRouteBinding,
  type AISTTProvider,
  type AITaskRole,
} from "../lib/aiBrain";
import {
  aiHooksInstallClaude,
  aiHooksInstallCodex,
  aiHooksSendTest,
  aiHooksStatus,
  aiHooksUninstallClaude,
  aiHooksUninstallCodex,
  aiReadClipboardText,
  openAiAsk,
  type AIHooksStatus,
  type DetectedProviderKey,
} from "../lib/tauri";
import { formatLiveHotkey } from "../lib/hotkeys";
import type { AppSettings } from "../types/companion";
import { SwitchRow } from "./SwitchRow";
import { t, useUiLanguage } from "../lib/i18n";

interface AIBrainTabProps {
  settings?: AppSettings | null;
}

export const AIBrainTab: React.FC<AIBrainTabProps> = ({ settings }) => {
  useUiLanguage();

  const askKey = formatLiveHotkey(settings, "aiQuickAsk");
  const voiceKey = formatLiveHotkey(settings, "aiVoiceInput");
  const clipKey = formatLiveHotkey(settings, "aiExplainSelection");

  const [config, setConfig] = useState<AIBrainConfig>(defaultAIBrainConfig);
  const [externalKeys, setExternalKeys] = useState<Record<string, DetectedProviderKey>>({});
  const [cliBinaries, setCliBinaries] = useState<Record<string, string>>({});
  const [selectedProvider, setSelectedProvider] = useState<AIProviderKind>("deepseek");
  const [apiKeyDraft, setApiKeyDraft] = useState("");
  const [baseURLDraft, setBaseURLDraft] = useState("");
  const [revealKey, setRevealKey] = useState(false);
  const [testing, setTesting] = useState(false);
  const [testMsg, setTestMsg] = useState("");
  const [testErr, setTestErr] = useState(false);

  const [hooks, setHooks] = useState<AIHooksStatus | null>(null);
  const [hookMsg, setHookMsg] = useState("");
  const [hookErr, setHookErr] = useState(false);
  const [copiedCli, setCopiedCli] = useState(false);

  useEffect(() => {
    void (async () => {
      const loaded = await loadAIBrainConfig();
      setConfig(loaded.config);
      setExternalKeys(loaded.externalKeys);
      setCliBinaries(loaded.cliBinaries);
      const s = loaded.config.providers.deepseek;
      setApiKeyDraft(s?.apiKey ?? "");
      setBaseURLDraft(s?.baseURL ?? "");
      const hs = await aiHooksStatus();
      setHooks(hs);
    })();
  }, []);

  const selectProvider = (provider: AIProviderKind) => {
    setSelectedProvider(provider);
    const s = config.providers[provider];
    setApiKeyDraft(s?.apiKey ?? "");
    setBaseURLDraft(s?.baseURL ?? "");
    setTestMsg("");
    setTestErr(false);
  };

  const commitConfig = async (next: AIBrainConfig) => {
    setConfig(next);
    await saveAIBrainConfig(next);
  };

  const saveProviderDraft = async (provider: AIProviderKind): Promise<AIBrainConfig> => {
    const prev = config.providers[provider] ?? { apiKey: "", baseURL: "", fetchedModels: [] };
    const next: AIBrainConfig = {
      ...config,
      providers: {
        ...config.providers,
        [provider]: {
          ...prev,
          apiKey: apiKeyDraft.trim(),
          baseURL: baseURLDraft.trim(),
        },
      },
    };
    await commitConfig(next);
    return next;
  };

  const handleTestProvider = async () => {
    setTesting(true);
    setTestMsg("");
    setTestErr(false);
    try {
      const nextCfg = await saveProviderDraft(selectedProvider);
      const base = effectiveBaseURL(nextCfg, selectedProvider);
      const { key } = resolveProviderKey(nextCfg, externalKeys, selectedProvider);
      const models = await fetchProviderModels(selectedProvider, base, key);
      const prev = nextCfg.providers[selectedProvider] ?? { apiKey: "", baseURL: "", fetchedModels: [] };
      await commitConfig({
        ...nextCfg,
        providers: {
          ...nextCfg.providers,
          [selectedProvider]: { ...prev, fetchedModels: models },
        },
      });
      setTestErr(false);
      setTestMsg(`${t("Подключено! Найдено моделей:")} ${models.length}`);
    } catch (err) {
      setTestErr(true);
      setTestMsg(err instanceof Error ? err.message : String(err));
    } finally {
      setTesting(false);
    }
  };

  const setDefaultRoute = (route: AIRouteBinding) => {
    void commitConfig({ ...config, defaultRoute: route });
  };

  const setTaskRoute = (role: AITaskRole, route: AIRouteBinding | null) => {
    const nextRoutes = { ...config.taskRoutes };
    if (route) nextRoutes[role] = route;
    else delete nextRoutes[role];
    void commitConfig({ ...config, taskRoutes: nextRoutes });
  };

  const isProviderReady = (p: AIProviderKind) => {
    const meta = getProviderMeta(p);
    if (meta.isCLI) {
      return Boolean(config.providers[p]?.baseURL?.trim() || cliBinaries[p]);
    }
    return !meta.requiresAPIKey || Boolean(resolveProviderKey(config, externalKeys, p).key);
  };

  const defaultReady = isProviderReady(config.defaultRoute.provider);

  const selectedMeta = getProviderMeta(selectedProvider);
  const selectedKeyInfo = resolveProviderKey(config, externalKeys, selectedProvider);

  const renderRouteControls = (binding: AIRouteBinding, onChange: (next: AIRouteBinding) => void) => {
    const models = availableModelsFor(config, binding.provider);
    return (
      <div className="ai-route-controls">
        <select
          className="cc-select ai-provider-select"
          value={binding.provider}
          onChange={(e) => {
            const nextProvider = e.target.value as AIProviderKind;
            onChange({ provider: nextProvider, model: getProviderMeta(nextProvider).defaultFastModel });
          }}
        >
          {AI_PROVIDERS.map((p) => (
            <option key={p.id} value={p.id}>
              {p.shortName}
            </option>
          ))}
        </select>

        <select
          className="cc-select ai-preset-select"
          value={models.includes(binding.model) ? binding.model : ""}
          onChange={(e) => {
            if (e.target.value) onChange({ ...binding, model: e.target.value });
          }}
        >
          <option value="">{t("Пресет")}</option>
          {models.map((m) => (
            <option key={m} value={m}>
              {m}
            </option>
          ))}
        </select>

        <input
          className="cc-input cc-mono ai-model-input"
          type="text"
          value={binding.model}
          placeholder={t("ID модели")}
          onChange={(e) => onChange({ ...binding, model: e.target.value })}
        />
      </div>
    );
  };

  return (
    <div className="cc-page">
      <header className="cc-page-header">
        <div>
          <h1 className="cc-h1">{t("Нейросети")}</h1>
          <p className="cc-subtitle">
            {t("DeepSeek, OpenAI, Gemini, Claude и локальные модели + голос, умный дроп и хуки")}
          </p>
        </div>
        <span className="cc-info-chip">
          <span className={`cc-chip-dot ${defaultReady ? "ai-dot-ok" : "ai-dot-warn"}`} />
          {defaultReady ? `${getProviderMeta(config.defaultRoute.provider).shortName}` : t("Настроить")}
        </span>
      </header>

      {/* 1. Quick Launch */}
      <section className="cc-card">
        <div className="cc-card-head">
          <div>
            <h2 className="cc-card-title">{t("Мозг Пикси (AI)")}</h2>
            <p className="cc-card-sub">
              {defaultReady
                ? `${getProviderMeta(config.defaultRoute.provider).title} · ${config.defaultRoute.model}`
                : t("Добавь API-ключ любого провайдера ниже или укажи локальный Ollama")}
            </p>
          </div>
        </div>
        <div className="cc-pill-row">
          <button
            type="button"
            className="cc-pill-btn is-accent"
            onClick={() => void openAiAsk({ mode: "plain" })}
          >
            ✨ {t("Спроси Пикси")}{askKey ? ` (${askKey})` : ""}
          </button>
          <button
            type="button"
            className="cc-pill-btn"
            onClick={() => void openAiAsk({ mode: "voice" })}
          >
            🎙 {t("Голосом")}{voiceKey ? ` (${voiceKey})` : ""}
          </button>
          <button
            type="button"
            className="cc-pill-btn"
            onClick={async () => {
              const clip = await aiReadClipboardText();
              await openAiAsk({ mode: "clipboard", text: clip, sourceLabel: t("Буфер обмена") });
            }}
          >
            📋 {t("Буфер")}{clipKey ? ` (${clipKey})` : ""}
          </button>
        </div>
      </section>

      {/* 2. Providers */}
      <section className="cc-card">
        <div className="cc-card-head">
          <div>
            <h2 className="cc-card-title">{t("Провайдеры (API и CLI-подписки)")}</h2>
            <p className="cc-card-sub">
              {t("API-ключи хранятся в %APPDATA%\\dots-companion\\ai-config.json, а AGY / Claude / Codex CLI работают по твоим подпискам без ключей")}
            </p>
          </div>
        </div>

        <div className="cc-pill-row ai-provider-tabs">
          {AI_PROVIDERS.filter((p) => !p.isCLI).map((p) => {
            const ready = isProviderReady(p.id);
            return (
              <button
                key={p.id}
                type="button"
                className={`cc-pill-btn ${selectedProvider === p.id ? "is-accent" : ""}`}
                onClick={() => selectProvider(p.id)}
              >
                <span className={`ai-tab-dot ${ready ? "is-ok" : ""}`} />
                {p.shortName}
              </button>
            );
          })}
        </div>
        <div className="cc-pill-row ai-provider-tabs">
          {AI_PROVIDERS.filter((p) => p.isCLI).map((p) => {
            const ready = isProviderReady(p.id);
            return (
              <button
                key={p.id}
                type="button"
                className={`cc-pill-btn ${selectedProvider === p.id ? "is-accent" : ""}`}
                onClick={() => selectProvider(p.id)}
              >
                <span className={`ai-tab-dot ${ready ? "is-ok" : ""}`} />
                {p.shortName}
              </button>
            );
          })}
        </div>

        {selectedMeta.isCLI ? (
          <div className="cc-switch-stack ai-provider-panel">
            <div className="cc-row-between">
              <strong>{selectedMeta.title}</strong>
              <span className={`ai-key-badge ${isProviderReady(selectedProvider) ? "is-ok" : ""}`}>
                {isProviderReady(selectedProvider) ? t("CLI найден") : t("CLI не найден")}
              </span>
            </div>

            <div className="cc-field-group">
              <span className="cc-field-label">{t("Путь")}</span>
              <input
                className="cc-input cc-mono"
                type="text"
                value={baseURLDraft}
                placeholder={cliBinaries[selectedProvider] || selectedMeta.cliBinaryName || ""}
                onChange={(e) => setBaseURLDraft(e.target.value)}
              />
            </div>

            <div className="cc-pill-row">
              <button
                type="button"
                className="cc-pill-btn is-accent"
                onClick={async () => {
                  await saveProviderDraft(selectedProvider);
                  setTestErr(false);
                  setTestMsg(t("Сохранено"));
                }}
              >
                {t("Сохранить")}
              </button>
              <button type="button" className="cc-pill-btn" disabled={testing} onClick={() => void handleTestProvider()}>
                {testing ? t("Проверяю…") : t("Проверить и обновить модели")}
              </button>
            </div>
            {testMsg && <div className={`ai-status-note ${testErr ? "is-err" : "is-ok"}`}>{testMsg}</div>}
          </div>
        ) : (
        <div className="cc-switch-stack ai-provider-panel">
          <div className="cc-row-between">
            <strong>{selectedMeta.title}</strong>
            <span className={`ai-key-badge ${selectedKeyInfo.key ? "is-ok" : ""}`}>
              {selectedKeyInfo.source === "stored"
                ? t("Ключ сохранён")
                : selectedKeyInfo.source
                  ? selectedKeyInfo.source
                  : t("Нет ключа")}
            </span>
          </div>

          <div className="cc-field-group">
            <span className="cc-field-label">API Key</span>
            <div className="cc-inline-field">
              <input
                className="cc-input cc-mono"
                type={revealKey ? "text" : "password"}
                value={apiKeyDraft}
                placeholder={t("API-ключ (оставь пустым для авто-поиска в ENV / ~/.config)")}
                onChange={(e) => setApiKeyDraft(e.target.value)}
              />
              <button type="button" className="cc-pill-btn" onClick={() => setRevealKey((v) => !v)}>
                {revealKey ? t("Скрыть") : t("Показать")}
              </button>
            </div>
          </div>

          <div className="cc-field-group">
            <span className="cc-field-label">Base URL</span>
            <input
              className="cc-input cc-mono"
              type="text"
              value={baseURLDraft}
              placeholder={selectedMeta.defaultBaseURL}
              onChange={(e) => setBaseURLDraft(e.target.value)}
            />
          </div>

          <div className="cc-pill-row">
            <button
              type="button"
              className="cc-pill-btn is-accent"
              onClick={async () => {
                await saveProviderDraft(selectedProvider);
                setTestErr(false);
                setTestMsg(t("Сохранено"));
              }}
            >
              {t("Сохранить")}
            </button>
            <button type="button" className="cc-pill-btn" disabled={testing} onClick={() => void handleTestProvider()}>
              {testing ? t("Проверяю…") : t("Проверить и обновить модели")}
            </button>
            {config.providers[selectedProvider]?.apiKey && (
              <button
                type="button"
                className="cc-pill-btn"
                onClick={async () => {
                  setApiKeyDraft("");
                  const prev = config.providers[selectedProvider] ?? { apiKey: "", baseURL: "", fetchedModels: [] };
                  await commitConfig({
                    ...config,
                    providers: { ...config.providers, [selectedProvider]: { ...prev, apiKey: "" } },
                  });
                }}
              >
                {t("Очистить ключ")}
              </button>
            )}
          </div>

          {testMsg && <div className={`ai-status-note ${testErr ? "is-err" : "is-ok"}`}>{testMsg}</div>}
        </div>
        )}
      </section>

      {/* 3. Model Routing */}
      <section className="cc-card">
        <div className="cc-card-head">
          <div>
            <h2 className="cc-card-title">{t("Какую модель для чего использовать")}</h2>
            <p className="cc-card-sub">
              {t("Задай основную модель и при желании назначь отдельные модели под быстрые команды, файлы, буфер и сложный режим")}
            </p>
          </div>
        </div>

        <div className="cc-switch-stack">
          <div className="ai-route-block">
            <div className="ai-route-title">{t("Модель по умолчанию")}</div>
            {renderRouteControls(config.defaultRoute, setDefaultRoute)}
          </div>

          {AI_TASK_ROLES.map((role) => {
            const override = config.taskRoutes[role.id];
            const auto = resolvedRouteFor(config, role.id);
            return (
              <div key={role.id} className="ai-route-block">
                <SwitchRow
                  title={t(role.title)}
                  subtitle={
                    role.id === "clipboard"
                      ? clipKey
                        ? t(
                            `Хоткей ${clipKey}: объяснить, перевести или набросать ответ`,
                            `Hotkey ${clipKey}: explain, translate, or draft a reply`
                          )
                        : t("Объяснить, перевести или набросать ответ по тексту из буфера")
                      : t(role.subtitle)
                  }
                  checked={Boolean(override)}
                  onChange={(on) => setTaskRoute(role.id, on ? auto : null)}
                />
                {override ? (
                  renderRouteControls(override, (next) => setTaskRoute(role.id, next))
                ) : (
                  <div className="ai-auto-hint">
                    {t("Авто")}: {getProviderMeta(auto.provider).shortName} · {auto.model}
                  </div>
                )}
              </div>
            );
          })}
        </div>
      </section>

      {/* 4. Voice & Smart Drop */}
      <section className="cc-card">
        <div className="cc-card-head">
          <div>
            <h2 className="cc-card-title">{t("Голос и Умный дроп")}</h2>
            <p className="cc-card-sub">
              {voiceKey
                ? t(
                    `Распознавание речи (${voiceKey}) и авто-разбор файлов, брошенных на питомца`,
                    `Speech recognition (${voiceKey}) and auto-analysis of files dropped on mascot`
                  )
                : t("Распознавание речи и авто-разбор файлов, брошенных на питомца")}
            </p>
          </div>
        </div>

        <div className="cc-switch-stack">
          <div className="cc-row-between">
            <span>{t("Распознавание речи (STT)")}</span>
            <select
              className="cc-select"
              value={config.sttProvider}
              onChange={(e) => void commitConfig({ ...config, sttProvider: e.target.value as AISTTProvider })}
            >
              <option value="browser">{t("Встроенное (Windows / Web Speech)")}</option>
              <option value="openai">OpenAI Transcribe</option>
              <option value="deepseek">DeepSeek ASR</option>
            </select>
          </div>

          <div className="cc-row-between">
            <span>{t("Язык распознавания")}</span>
            <select
              className="cc-select"
              value={config.sttLocale}
              onChange={(e) => void commitConfig({ ...config, sttLocale: e.target.value })}
            >
              <option value="ru-RU">Русский (ru-RU)</option>
              <option value="en-US">English (en-US)</option>
            </select>
          </div>

          <SwitchRow
            title={t("Озвучивать ответы на голосовые запросы")}
            checked={config.autoSpeakVoiceQueries}
            onChange={(v) => void commitConfig({ ...config, autoSpeakVoiceQueries: v })}
          />
          <SwitchRow
            title={t("Озвучивать вообще все ответы Пикси")}
            checked={config.autoSpeakReplies}
            onChange={(v) => void commitConfig({ ...config, autoSpeakReplies: v })}
          />
          <SwitchRow
            title={t("Авто-разбор при дропе файла на питомца")}
            subtitle={t("Если выключено — файлы тихо падают в Полку, а разобрать можно кнопкой ✨ или Alt-дропом")}
            checked={config.smartDropAutoAnalyze}
            onChange={(v) => void commitConfig({ ...config, smartDropAutoAnalyze: v })}
          />

          <div className="cc-row-between">
            <span>{t("Доступ к компьютеру", "Computer Access")}</span>
            <select
              className={`cc-select ${
                config.computerAccessMode === "unrestricted"
                  ? "is-access-unrestricted"
                  : config.computerAccessMode === "confirmDangerous"
                  ? "is-access-confirm"
                  : ""
              }`}
              value={config.computerAccessMode ?? "restricted"}
              onChange={(e) =>
                void commitConfig({
                  ...config,
                  computerAccessMode: e.target.value as AIComputerAccessMode,
                })
              }
            >
              <option value="restricted">{t("Ограниченный (встроенные + MCP)", "Restricted (Built-in + MCP)")}</option>
              <option value="confirmDangerous">{t("Полный (подтверждать опасное)", "Full (Confirm Sensitive)")}</option>
              <option value="unrestricted">{t("Без ограничений (всё сразу)", "Unrestricted (Run Everything)")}</option>
            </select>
          </div>
          {(config.computerAccessMode === "confirmDangerous" || config.computerAccessMode === "unrestricted") && (
            <div
              className={`ai-access-warning ${
                config.computerAccessMode === "unrestricted" ? "is-danger" : "is-warn"
              }`}
            >
              {config.computerAccessMode === "unrestricted"
                ? t(
                    "Пикси может выполнять любые PowerShell-команды, править файлы и запускать программы без подтверждений.",
                    "Pixie can run any PowerShell command, edit files, and launch apps without asking."
                  )
                : t(
                    "Доступны PowerShell, любые файлы, запуск программ и окна. Опасные команды (удаление, системные пути, реестр, ключи) спросят подтверждение.",
                    "PowerShell, any files, app launch, and windows are enabled. Sensitive actions (delete, system paths, registry, credentials) ask for approval."
                  )}
            </div>
          )}

          <div className="cc-field-group">
            <span className="cc-field-label">{t("Дополнительный промпт / стиль общения Пикси (необязательно)")}</span>
            <input
              className="cc-input"
              type="text"
              value={config.customSystemPrompt}
              placeholder={t("Например: отвечай максимально кратко, на ты, без воды")}
              onChange={(e) => void commitConfig({ ...config, customSystemPrompt: e.target.value })}
            />
          </div>
        </div>
      </section>

      {/* 5. Coding Agent Hooks */}
      <section className="cc-card">
        <div className="cc-card-head">
          <div>
            <h2 className="cc-card-title">{t("Хуки кодинг-агентов")}</h2>
            <p className="cc-card-sub">
              {t("Пикси подпрыгивает и показывает карточку, когда Claude Code, Codex или Antigravity закончили задачу или ждут ответа")}
            </p>
          </div>
        </div>

        <div className="cc-switch-stack">
          <SwitchRow
            title={t("Принимать уведомления от хуков агентов")}
            checked={config.agentHooksEnabled}
            onChange={(v) => void commitConfig({ ...config, agentHooksEnabled: v })}
          />

          <div className="cc-row-between">
            <div>
              <strong>Claude Code</strong>
              <div className="ai-auto-hint">~/.claude/settings.json (Stop + Notification)</div>
            </div>
            {hooks?.claudeInstalled ? (
              <button
                type="button"
                className="cc-pill-btn"
                onClick={async () => {
                  try {
                    setHooks(await aiHooksUninstallClaude());
                    setHookErr(false);
                    setHookMsg(t("Хуки Claude Code удалены."));
                  } catch (e) {
                    setHookErr(true);
                    setHookMsg(String(e));
                  }
                }}
              >
                {t("Удалить")}
              </button>
            ) : (
              <button
                type="button"
                className="cc-pill-btn is-accent"
                onClick={async () => {
                  try {
                    setHooks(await aiHooksInstallClaude());
                    setHookErr(false);
                    setHookMsg(t("Хуки Claude Code (Stop + Notification) установлены."));
                  } catch (e) {
                    setHookErr(true);
                    setHookMsg(String(e));
                  }
                }}
              >
                {t("Установить")}
              </button>
            )}
          </div>

          <div className="cc-row-between">
            <div>
              <strong>Codex CLI</strong>
              <div className="ai-auto-hint">
                {hooks?.codexHasForeignNotify
                  ? t("Есть другой notify — установится цепочкой без потери старого")
                  : "~/.codex/config.toml (notify)"}
              </div>
            </div>
            {hooks?.codexInstalled ? (
              <button
                type="button"
                className="cc-pill-btn"
                onClick={async () => {
                  try {
                    setHooks(await aiHooksUninstallCodex());
                    setHookErr(false);
                    setHookMsg(t("Хук Codex CLI удалён."));
                  } catch (e) {
                    setHookErr(true);
                    setHookMsg(String(e));
                  }
                }}
              >
                {t("Удалить")}
              </button>
            ) : (
              <button
                type="button"
                className="cc-pill-btn is-accent"
                onClick={async () => {
                  try {
                    setHooks(await aiHooksInstallCodex());
                    setHookErr(false);
                    setHookMsg(t("Хук Codex CLI установлен."));
                  } catch (e) {
                    setHookErr(true);
                    setHookMsg(String(e));
                  }
                }}
              >
                {t("Установить")}
              </button>
            )}
          </div>

          {hooks?.universalCliSnippet && (
            <div className="cc-field-group">
              <span className="cc-field-label">{t("Antigravity / Cursor / любые скрипты")}</span>
              <div className="cc-inline-field">
                <input className="cc-input cc-mono" type="text" readOnly value={hooks.universalCliSnippet} />
                <button
                  type="button"
                  className="cc-pill-btn"
                  onClick={async () => {
                    await navigator.clipboard.writeText(hooks.universalCliSnippet).catch(() => {});
                    setCopiedCli(true);
                    setTimeout(() => setCopiedCli(false), 1400);
                  }}
                >
                  {copiedCli ? t("Готово") : t("Копировать")}
                </button>
              </div>
            </div>
          )}

          <div className="cc-pill-row">
            <button
              type="button"
              className="cc-pill-btn"
              onClick={async () => {
                try {
                  await aiHooksSendTest();
                  setHookErr(false);
                  setHookMsg(t("Тестовое событие отправлено Пикси!"));
                } catch (e) {
                  setHookErr(true);
                  setHookMsg(String(e));
                }
              }}
            >
              🔔 {t("Проверить уведомление")}
            </button>
          </div>
          {hookMsg && <div className={`ai-status-note ${hookErr ? "is-err" : "is-ok"}`}>{hookMsg}</div>}
        </div>
      </section>
    </div>
  );
};
