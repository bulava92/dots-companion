import React, { useEffect, useState } from "react";
import {
  createBlankMcpServer,
  enabledToolsForServer,
  isEffectiveCompact,
  isToolEnabledForServer,
  mcpStdioRunningIds,
  mcpStdioStop,
  mcpStdioStopAll,
  parseMcpImportJson,
  refreshMcpServerCatalog,
  resetHttpSession,
  saveMcpCaches,
  saveMcpServers,
  serverDisplayName,
  serverEndpointSummary,
  setServerToolsBatch,
  toggleServerTool,
  type AIMCPServerCache,
  type AIMCPServerConfig,
  type AIMCPToolMode,
  type AIMCPTransport,
} from "../lib/aiMcp";
import { t } from "../lib/i18n";
import "../styles/mcp.css";

interface AIMCPTabViewProps {
  servers: AIMCPServerConfig[];
  caches: Record<string, AIMCPServerCache>;
  isCLIProvider: boolean;
  onServersChange: (next: AIMCPServerConfig[]) => void;
  onCachesChange: (next: Record<string, AIMCPServerCache>) => void;
  onRunningIdsChange?: (ids: string[]) => void;
  onBackToChat: () => void;
}

type TabScreen = "list" | "editor" | "import";

function parseKeyValueLines(raw: string, sep: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const line of raw.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    const idx = trimmed.indexOf(sep);
    if (idx <= 0) continue;
    const k = trimmed.slice(0, idx).trim();
    const v = trimmed.slice(idx + 1).trim();
    if (k) out[k] = v;
  }
  return out;
}

function splitShellArgs(raw: string): string[] {
  const args: string[] = [];
  let cur = "";
  let quote: string | null = null;
  let escaped = false;
  for (const ch of raw) {
    if (escaped) {
      cur += ch;
      escaped = false;
      continue;
    }
    if (ch === "\\" && quote !== "'") {
      escaped = true;
      continue;
    }
    if (quote) {
      if (ch === quote) quote = null;
      else cur += ch;
    } else if (ch === '"' || ch === "'") {
      quote = ch;
    } else if (/\s/.test(ch)) {
      if (cur) {
        args.push(cur);
        cur = "";
      }
    } else {
      cur += ch;
    }
  }
  if (cur) args.push(cur);
  return args;
}

function joinShellArgs(args: string[]): string {
  return args
    .map((a) => (/[\s"']/.test(a) ? `"${a.replace(/"/g, '\\"')}"` : a))
    .join(" ");
}

export const AIMCPTabView: React.FC<AIMCPTabViewProps> = ({
  servers,
  caches,
  isCLIProvider,
  onServersChange,
  onCachesChange,
  onRunningIdsChange,
  onBackToChat,
}) => {
  const [screen, setScreen] = useState<TabScreen>("list");
  const [expandedId, setExpandedId] = useState<string | null>(null);
  const [searchByServer, setSearchByServer] = useState<Record<string, string>>({});
  const [refreshingIds, setRefreshingIds] = useState<Record<string, boolean>>({});
  const [errorsByServer, setErrorsByServer] = useState<Record<string, string>>({});
  const [runningIds, setRunningIds] = useState<string[]>([]);

  // Editor state
  const [editId, setEditId] = useState<string | null>(null);
  const [editName, setEditName] = useState("");
  const [editTransport, setEditTransport] = useState<AIMCPTransport>("http");
  const [editUrl, setEditUrl] = useState("");
  const [editBearer, setEditBearer] = useState("");
  const [editHeaders, setEditHeaders] = useState("");
  const [editCommand, setEditCommand] = useState("");
  const [editArgs, setEditArgs] = useState("");
  const [editEnv, setEditEnv] = useState("");
  const [editWorkDir, setEditWorkDir] = useState("");
  const [editMode, setEditMode] = useState<AIMCPToolMode>("auto");
  const [editEnabled, setEditEnabled] = useState(true);
  const [formError, setFormError] = useState("");

  // Import state
  const [importText, setImportText] = useState("");
  const [importError, setImportError] = useState("");

  const syncRunning = async () => {
    const ids = await mcpStdioRunningIds();
    setRunningIds(ids);
    onRunningIdsChange?.(ids);
  };

  useEffect(() => {
    void syncRunning();
  }, []);

  const persistServers = (next: AIMCPServerConfig[]) => {
    onServersChange(next);
    void saveMcpServers(next);
  };

  const refreshServer = async (server: AIMCPServerConfig, currentCaches: Record<string, AIMCPServerCache>) => {
    setRefreshingIds((prev) => ({ ...prev, [server.id]: true }));
    setErrorsByServer((prev) => {
      const next = { ...prev };
      delete next[server.id];
      return next;
    });
    try {
      const cat = await refreshMcpServerCatalog(server);
      const nextCaches = { ...currentCaches, [server.id]: cat };
      onCachesChange(nextCaches);
      await saveMcpCaches(nextCaches);
    } catch (err) {
      setErrorsByServer((prev) => ({
        ...prev,
        [server.id]: err instanceof Error ? err.message : String(err),
      }));
    } finally {
      setRefreshingIds((prev) => ({ ...prev, [server.id]: false }));
      await syncRunning();
    }
  };

  const openEditor = (server: AIMCPServerConfig | null) => {
    setFormError("");
    if (server) {
      setEditId(server.id);
      setEditName(server.name);
      setEditTransport(server.transport);
      setEditUrl(server.url);
      setEditBearer(server.bearerToken);
      setEditHeaders(
        Object.keys(server.headers)
          .sort()
          .map((k) => `${k}: ${server.headers[k]}`)
          .join("\n")
      );
      setEditCommand(server.command);
      setEditArgs(joinShellArgs(server.args));
      setEditEnv(
        Object.keys(server.env)
          .sort()
          .map((k) => `${k}=${server.env[k]}`)
          .join("\n")
      );
      setEditWorkDir(server.workingDirectory);
      setEditMode(server.toolMode);
      setEditEnabled(server.enabled);
    } else {
      setEditId(null);
      setEditName("");
      setEditTransport("http");
      setEditUrl("");
      setEditBearer("");
      setEditHeaders("");
      setEditCommand("");
      setEditArgs("");
      setEditEnv("");
      setEditWorkDir("");
      setEditMode("auto");
      setEditEnabled(true);
    }
    setScreen("editor");
  };

  const handleSaveEditor = () => {
    setFormError("");
    if (editTransport === "http") {
      if (!/^https?:\/\/\S+/i.test(editUrl.trim())) {
        setFormError(t("Укажи корректный http:// или https:// URL"));
        return;
      }
    } else if (!editCommand.trim()) {
      setFormError(t("Укажи команду для запуска (например npx, uvx или node)"));
      return;
    }

    const existing = editId ? servers.find((s) => s.id === editId) : undefined;
    const base = existing ? { ...existing } : createBlankMcpServer(editTransport);
    const updated: AIMCPServerConfig = {
      ...base,
      name: editName.trim(),
      transport: editTransport,
      url: editUrl.trim(),
      bearerToken: editBearer.trim(),
      headers: parseKeyValueLines(editHeaders, ":"),
      command: editCommand.trim(),
      args: splitShellArgs(editArgs),
      env: parseKeyValueLines(editEnv, "="),
      workingDirectory: editWorkDir.trim(),
      toolMode: editMode,
      enabled: editEnabled,
    };

    if (existing?.transport === "stdio") {
      void mcpStdioStop(updated.id);
    } else if (existing?.transport === "http") {
      resetHttpSession(updated.id);
    }

    const nextServers = existing
      ? servers.map((s) => (s.id === updated.id ? updated : s))
      : [...servers, updated];
    persistServers(nextServers);
    setExpandedId(updated.id);
    setScreen("list");
    void refreshServer(updated, caches);
  };

  const handleImport = () => {
    setImportError("");
    try {
      const incoming = parseMcpImportJson(importText);
      const next = [...servers];
      const importedList: AIMCPServerConfig[] = [];
      for (const item of incoming) {
        const idx = next.findIndex(
          (s) => serverDisplayName(s).toLowerCase() === serverDisplayName(item).toLowerCase()
        );
        if (idx >= 0) {
          const merged: AIMCPServerConfig = {
            ...item,
            id: next[idx].id,
            selectedToolsOnly: next[idx].selectedToolsOnly,
            enabledTools: next[idx].enabledTools,
            disabledTools: next[idx].disabledTools,
            toolMode: next[idx].toolMode,
          };
          next[idx] = merged;
          importedList.push(merged);
        } else {
          next.push(item);
          importedList.push(item);
        }
      }
      persistServers(next);
      setScreen("list");
      if (importedList[0]) setExpandedId(importedList[0].id);
      let workingCaches = caches;
      void (async () => {
        for (const srv of importedList) {
          if (!srv.enabled) continue;
          try {
            const cat = await refreshMcpServerCatalog(srv);
            workingCaches = { ...workingCaches, [srv.id]: cat };
            onCachesChange(workingCaches);
            await saveMcpCaches(workingCaches);
          } catch (err) {
            setErrorsByServer((prev) => ({
              ...prev,
              [srv.id]: err instanceof Error ? err.message : String(err),
            }));
          }
        }
        await syncRunning();
      })();
    } catch (err) {
      setImportError(err instanceof Error ? err.message : String(err));
    }
  };

  const handleToggleServer = (server: AIMCPServerConfig) => {
    const nextEnabled = !server.enabled;
    if (!nextEnabled && server.transport === "stdio") {
      void mcpStdioStop(server.id).then(syncRunning);
    }
    persistServers(servers.map((s) => (s.id === server.id ? { ...s, enabled: nextEnabled } : s)));
  };

  const handleDeleteServer = (server: AIMCPServerConfig) => {
    if (server.transport === "stdio") {
      void mcpStdioStop(server.id).then(syncRunning);
    } else {
      resetHttpSession(server.id);
    }
    if (expandedId === server.id) setExpandedId(null);
    persistServers(servers.filter((s) => s.id !== server.id));
    const nextCaches = { ...caches };
    delete nextCaches[server.id];
    onCachesChange(nextCaches);
    void saveMcpCaches(nextCaches);
  };

  const mutateServer = (id: string, fn: (s: AIMCPServerConfig) => AIMCPServerConfig) => {
    persistServers(servers.map((s) => (s.id === id ? fn(s) : s)));
  };

  if (screen === "editor") {
    return (
      <div className="mcp-tab">
        <div className="mcp-head">
          <button type="button" className="aiask-chip" onClick={() => setScreen("list")}>
            ← {t("Назад")}
          </button>
          <span className="mcp-title">{editId ? t("Редактировать MCP") : t("Новый MCP-сервер")}</span>
        </div>

        <div className="mcp-scroll">
          <div className="mcp-form">
            <div className="mcp-field-row">
              <div className="mcp-field" style={{ flex: 1 }}>
                <span className="mcp-field-label">{t("Название")}</span>
                <input
                  className="mcp-input"
                  value={editName}
                  placeholder="SHD Global / github / local"
                  onChange={(e) => setEditName(e.target.value)}
                />
              </div>
              <div className="mcp-field">
                <span className="mcp-field-label">{t("Транспорт")}</span>
                <div className="mcp-seg">
                  <button
                    type="button"
                    className={`mcp-seg-btn ${editTransport === "http" ? "is-active" : ""}`}
                    onClick={() => setEditTransport("http")}
                  >
                    HTTP
                  </button>
                  <button
                    type="button"
                    className={`mcp-seg-btn ${editTransport === "stdio" ? "is-active" : ""}`}
                    onClick={() => setEditTransport("stdio")}
                  >
                    Stdio
                  </button>
                </div>
              </div>
            </div>

            {editTransport === "http" ? (
              <>
                <div className="mcp-field">
                  <span className="mcp-field-label">URL (Streamable HTTP)</span>
                  <input
                    className="mcp-input is-mono"
                    value={editUrl}
                    placeholder="https://tun.shd.guru/mcp"
                    onChange={(e) => setEditUrl(e.target.value)}
                  />
                </div>
                <div className="mcp-field">
                  <span className="mcp-field-label">{t("Bearer-токен (необязательно)")}</span>
                  <input
                    className="mcp-input is-mono"
                    type="password"
                    value={editBearer}
                    placeholder="sk-… / token"
                    onChange={(e) => setEditBearer(e.target.value)}
                  />
                </div>
                <div className="mcp-field">
                  <span className="mcp-field-label">{t("Доп. заголовки (по одному: Key: Value)")}</span>
                  <textarea
                    className="mcp-textarea"
                    rows={2}
                    value={editHeaders}
                    onChange={(e) => setEditHeaders(e.target.value)}
                  />
                </div>
              </>
            ) : (
              <>
                <div className="mcp-field">
                  <span className="mcp-field-label">{t("Команда")}</span>
                  <input
                    className="mcp-input is-mono"
                    value={editCommand}
                    placeholder="npx / uvx / node / python"
                    onChange={(e) => setEditCommand(e.target.value)}
                  />
                </div>
                <div className="mcp-field">
                  <span className="mcp-field-label">{t("Аргументы (через пробел или в кавычках)")}</span>
                  <input
                    className="mcp-input is-mono"
                    value={editArgs}
                    placeholder="-y @modelcontextprotocol/server-filesystem C:\\Docs"
                    onChange={(e) => setEditArgs(e.target.value)}
                  />
                </div>
                <div className="mcp-field">
                  <span className="mcp-field-label">{t("Переменные окружения (KEY=VALUE по строкам)")}</span>
                  <textarea
                    className="mcp-textarea"
                    rows={2}
                    value={editEnv}
                    onChange={(e) => setEditEnv(e.target.value)}
                  />
                </div>
                <div className="mcp-field">
                  <span className="mcp-field-label">{t("Рабочая папка (необязательно)")}</span>
                  <input
                    className="mcp-input is-mono"
                    value={editWorkDir}
                    placeholder="C:\\Projects"
                    onChange={(e) => setEditWorkDir(e.target.value)}
                  />
                </div>
              </>
            )}

            <div className="mcp-drawer-bar">
              <span className="mcp-field-label">{t("Передача тулов модели:")}</span>
              <select
                className="aiask-select"
                value={editMode}
                onChange={(e) => setEditMode(e.target.value as AIMCPToolMode)}
              >
                <option value="auto">{t("Авто (≤ 25 напрямую)")}</option>
                <option value="direct">{t("Напрямую")}</option>
                <option value="compact">{t("Компактно (поиск)")}</option>
              </select>
            </div>
          </div>
        </div>

        {formError && <div className="mcp-err">{formError}</div>}

        <div className="mcp-form-footer">
          <button type="button" className="aiask-chip" onClick={() => setScreen("list")}>
            {t("Отмена")}
          </button>
          <button type="button" className="aiask-chip is-active-mint" onClick={handleSaveEditor}>
            ✓ {t("Сохранить и загрузить тулы")}
          </button>
        </div>
      </div>
    );
  }

  if (screen === "import") {
    return (
      <div className="mcp-tab">
        <div className="mcp-head">
          <button type="button" className="aiask-chip" onClick={() => setScreen("list")}>
            ← {t("Назад")}
          </button>
          <span className="mcp-title">{t("Импорт JSON (mcpServers)")}</span>
        </div>

        <div className="mcp-empty-desc">
          {t("Вставь блок mcpServers из Claude Desktop, Cursor, Antigravity или конфиг одного сервера:")}
        </div>

        <textarea
          className="mcp-textarea"
          style={{ flex: 1, minHeight: 160 }}
          value={importText}
          placeholder={`{\n  "mcpServers": {\n    "shd": {\n      "url": "https://tun.shd.guru/mcp",\n      "headers": { "Authorization": "Bearer ..." }\n    }\n  }\n}`}
          onChange={(e) => setImportText(e.target.value)}
        />

        {importError && <div className="mcp-err">{importError}</div>}

        <div className="mcp-form-footer">
          <button type="button" className="aiask-chip" onClick={() => setScreen("list")}>
            {t("Отмена")}
          </button>
          <button type="button" className="aiask-chip is-active-cyan" onClick={handleImport}>
            {t("Импортировать")}
          </button>
        </div>
      </div>
    );
  }

  return (
    <div className="mcp-tab">
      <div className="mcp-head">
        <button type="button" className="aiask-chip" onClick={onBackToChat}>
          ← {t("К чату")}
        </button>
        <span className="mcp-title">{t("MCP-серверы")}</span>
        {runningIds.length > 0 && (
          <button
            type="button"
            className="aiask-chip is-active-orange"
            onClick={() => void mcpStdioStopAll().then(syncRunning)}
          >
            ■ {t("Стоп")} ({runningIds.length})
          </button>
        )}
        <button
          type="button"
          className="aiask-chip"
          onClick={() => {
            setImportText("");
            setImportError("");
            setScreen("import");
          }}
        >
          {"{}"} {t("Импорт JSON")}
        </button>
        <button type="button" className="aiask-chip is-active-mint" onClick={() => openEditor(null)}>
          + {t("Добавить")}
        </button>
      </div>

      <div className="mcp-scroll">
        {servers.length === 0 ? (
          <div className="mcp-empty">
            <div className="mcp-empty-title">{t("Пока нет подключённых MCP-серверов")}</div>
            <div className="mcp-empty-desc">
              {t(
                "Подключи любой HTTP (Streamable HTTP) или локальный Stdio MCP-сервер вручную, либо вставь JSON из Claude / Cursor / Antigravity. В простое ничего не запускается и не тратит память."
              )}
            </div>
          </div>
        ) : (
          servers.map((server) => {
            const cache = caches[server.id];
            const allTools = cache?.tools ?? [];
            const activeTools = enabledToolsForServer(server, caches);
            const isExpanded = expandedId === server.id;
            const isRefreshing = Boolean(refreshingIds[server.id]);
            const isRunning = runningIds.includes(server.id);
            const err = errorsByServer[server.id];
            const isCompact = isEffectiveCompact(server, caches);
            const q = (searchByServer[server.id] ?? "").trim().toLowerCase();
            const filtered = q
              ? allTools.filter(
                  (tr) => tr.name.toLowerCase().includes(q) || tr.description.toLowerCase().includes(q)
                )
              : allTools;
            const allNames = allTools.map((tr) => tr.name);

            return (
              <div key={server.id} className={`mcp-card ${server.enabled ? "" : "is-disabled"}`}>
                <div className="mcp-card-top">
                  <span className={`mcp-icon-badge ${server.transport === "http" ? "is-http" : "is-stdio"}`}>
                    {server.transport === "http" ? "🌐" : ">_"}
                  </span>

                  <div className="mcp-card-meta">
                    <div className="mcp-card-title-row">
                      <span className="mcp-card-name">{serverDisplayName(server)}</span>
                      <span className="mcp-pill">{server.transport === "http" ? "HTTP" : "Stdio"}</span>
                      {allTools.length > 0 && (
                        <span className={`mcp-pill ${activeTools.length > 0 ? "is-mint" : ""}`}>
                          {activeTools.length === allTools.length
                            ? `${allTools.length}`
                            : `${activeTools.length}/${allTools.length}`}
                        </span>
                      )}
                      {isCompact && allTools.length > 0 && (
                        <span className="mcp-pill is-cyan">{t("Поиск")}</span>
                      )}
                      {isRunning && (
                        <span className="mcp-pill is-green">
                          <span className="mcp-dot is-green" />
                          {t("Запущен")}
                        </span>
                      )}
                    </div>
                    <div className="mcp-endpoint">{serverEndpointSummary(server)}</div>
                  </div>

                  <div className="mcp-card-actions">
                    {isRunning && (
                      <button
                        type="button"
                        className="aiask-icon-btn"
                        title={t("Остановить процесс")}
                        onClick={() => void mcpStdioStop(server.id).then(syncRunning)}
                      >
                        ■
                      </button>
                    )}
                    <button
                      type="button"
                      className="aiask-icon-btn"
                      disabled={isRefreshing}
                      title={t("Обновить список инструментов")}
                      onClick={() => void refreshServer(server, caches)}
                    >
                      {isRefreshing ? "…" : "↻"}
                    </button>
                    <button
                      type="button"
                      className="aiask-icon-btn"
                      title={t("Редактировать")}
                      onClick={() => openEditor(server)}
                    >
                      ✎
                    </button>
                    <button
                      type="button"
                      className="aiask-icon-btn"
                      title={t("Удалить")}
                      onClick={() => handleDeleteServer(server)}
                    >
                      ✕
                    </button>
                    <button
                      type="button"
                      className={`mcp-switch ${server.enabled ? "is-on" : ""}`}
                      aria-label={server.enabled ? t("Выключить") : t("Включить")}
                      onClick={() => handleToggleServer(server)}
                    />
                  </div>
                </div>

                {err && <div className="mcp-err">{err}</div>}

                <div className="mcp-disclosure">
                  <button
                    type="button"
                    className="mcp-disclosure-btn"
                    onClick={() => setExpandedId(isExpanded ? null : server.id)}
                  >
                    {isExpanded ? "▾" : "▸"}{" "}
                    {allTools.length > 0
                      ? `${t("Инструменты")} (${activeTools.length} / ${allTools.length})`
                      : t("Инструменты не загружены — нажми ↻")}
                  </button>
                  {cache?.instructions && (
                    <span className="mcp-pill">{t("Есть инструкции")}</span>
                  )}
                </div>

                {isExpanded && (
                  <div className="mcp-drawer">
                    <div className="mcp-drawer-bar">
                      <span className="mcp-field-label">{t("Режим:")}</span>
                      <select
                        className="aiask-select"
                        value={server.toolMode}
                        onChange={(e) =>
                          mutateServer(server.id, (s) => ({
                            ...s,
                            toolMode: e.target.value as AIMCPToolMode,
                          }))
                        }
                      >
                        <option value="auto">{t("Авто (≤ 25 напрямую)")}</option>
                        <option value="direct">{t("Напрямую")}</option>
                        <option value="compact">{t("Компактно (поиск)")}</option>
                      </select>

                      <div style={{ marginLeft: "auto", display: "flex", gap: 5 }}>
                        {!q ? (
                          <>
                            <button
                              type="button"
                              className="aiask-chip"
                              onClick={() =>
                                mutateServer(server.id, (s) => ({
                                  ...s,
                                  selectedToolsOnly: false,
                                  enabledTools: [],
                                  disabledTools: [],
                                }))
                              }
                            >
                              {t("Все")}
                            </button>
                            <button
                              type="button"
                              className="aiask-chip"
                              onClick={() =>
                                mutateServer(server.id, (s) => ({
                                  ...s,
                                  selectedToolsOnly: true,
                                  enabledTools: [],
                                  disabledTools: [],
                                }))
                              }
                            >
                              {t("Снять все")}
                            </button>
                          </>
                        ) : (
                          <>
                            <button
                              type="button"
                              className="aiask-chip"
                              onClick={() =>
                                mutateServer(server.id, (s) =>
                                  setServerToolsBatch(
                                    s,
                                    filtered.map((tr) => tr.name),
                                    true,
                                    allNames
                                  )
                                )
                              }
                            >
                              {t("Выбрать найденные")}
                            </button>
                            <button
                              type="button"
                              className="aiask-chip"
                              onClick={() =>
                                mutateServer(server.id, (s) =>
                                  setServerToolsBatch(
                                    s,
                                    filtered.map((tr) => tr.name),
                                    false,
                                    allNames
                                  )
                                )
                              }
                            >
                              {t("Снять найденные")}
                            </button>
                          </>
                        )}
                      </div>
                    </div>

                    {allTools.length === 0 ? (
                      <div className="mcp-drawer-bar">
                        <span className="mcp-empty-desc">{t("Список инструментов пока пуст.")}</span>
                        <button
                          type="button"
                          className="aiask-chip"
                          onClick={() => void refreshServer(server, caches)}
                        >
                          ↻ {t("Загрузить тулы")}
                        </button>
                      </div>
                    ) : (
                      <>
                        <input
                          className="mcp-search"
                          value={searchByServer[server.id] ?? ""}
                          placeholder={t("Поиск по названию или описанию…")}
                          onChange={(e) =>
                            setSearchByServer((prev) => ({ ...prev, [server.id]: e.target.value }))
                          }
                        />
                        <div className="mcp-tool-list">
                          {filtered.map((tool) => {
                            const checked = isToolEnabledForServer(server, tool.name);
                            return (
                              <label key={tool.name} className="mcp-tool-row">
                                <input
                                  type="checkbox"
                                  checked={checked}
                                  onChange={() =>
                                    mutateServer(server.id, (s) => toggleServerTool(s, tool.name, !checked))
                                  }
                                />
                                <span className="mcp-tool-info">
                                  <span className="mcp-tool-name">{tool.name}</span>
                                  {tool.description && (
                                    <span className="mcp-tool-desc">{tool.description}</span>
                                  )}
                                </span>
                              </label>
                            );
                          })}
                        </div>
                      </>
                    )}
                  </div>
                )}
              </div>
            );
          })
        )}

        {isCLIProvider && (
          <div className="mcp-notice">
            {t(
              "Сейчас выбрана локальная CLI-модель — она использует свой собственный MCP-конфиг. Серверы выше работают с API-провайдерами (DeepSeek, OpenAI, Gemini, Claude, Ollama)."
            )}
          </div>
        )}
      </div>
    </div>
  );
};

// MARK: - Safe Inline Markdown Renderer (bold, italic, inline code, links)

const INLINE_MD_RE = /(`[^`\n]+`|\*\*[^*\n]+\*\*|\*[^*\n]+\*|\[([^\]\n]+)\]\((https?:\/\/[^\s)]+)\))/g;

export const AIMarkdownText: React.FC<{ text: string }> = ({ text }) => {
  const nodes: React.ReactNode[] = [];
  let lastIdx = 0;
  let match: RegExpExecArray | null;
  INLINE_MD_RE.lastIndex = 0;
  let key = 0;

  while ((match = INLINE_MD_RE.exec(text)) !== null) {
    if (match.index > lastIdx) {
      nodes.push(text.slice(lastIdx, match.index));
    }
    const token = match[0];
    if (token.startsWith("`") && token.endsWith("`")) {
      nodes.push(
        <code key={key++} className="aiask-md-code">
          {token.slice(1, -1)}
        </code>
      );
    } else if (token.startsWith("**") && token.endsWith("**")) {
      nodes.push(<strong key={key++}>{token.slice(2, -2)}</strong>);
    } else if (token.startsWith("*") && token.endsWith("*")) {
      nodes.push(<em key={key++}>{token.slice(1, -1)}</em>);
    } else if (match[2] && match[3]) {
      nodes.push(
        <a key={key++} className="aiask-md-link" href={match[3]} target="_blank" rel="noreferrer">
          {match[2]}
        </a>
      );
    } else {
      nodes.push(token);
    }
    lastIdx = match.index + token.length;
  }

  if (lastIdx < text.length) {
    nodes.push(text.slice(lastIdx));
  }

  return <div className="aiask-msg-text">{nodes}</div>;
};
