import {
  mcpHttpRpc,
  mcpReadCache,
  mcpReadServers,
  mcpStdioRpc,
  mcpStdioRunningIds,
  mcpStdioStop,
  mcpStdioStopAll,
  mcpWriteCache,
  mcpWriteServers,
} from "./tauri";
import { t } from "./i18n";

export type AIMCPTransport = "http" | "stdio";
export type AIMCPToolMode = "auto" | "direct" | "compact";

export interface AIMCPServerConfig {
  id: string;
  name: string;
  enabled: boolean;
  transport: AIMCPTransport;
  url: string;
  bearerToken: string;
  headers: Record<string, string>;
  command: string;
  args: string[];
  env: Record<string, string>;
  workingDirectory: string;
  selectedToolsOnly: boolean;
  enabledTools: string[];
  disabledTools: string[];
  toolMode: AIMCPToolMode;
}

export interface AIMCPToolRecord {
  name: string;
  description: string;
  inputSchema: Record<string, unknown>;
}

export interface AIMCPServerCache {
  tools: AIMCPToolRecord[];
  instructions: string;
  serverInfoName: string;
  serverInfoVersion: string;
  fetchedAt: number;
}

export interface MCPToolDefinition {
  name: string;
  description: string;
  parameters: Record<string, unknown>;
}

export interface AIMCPToolExposure {
  definitions: MCPToolDefinition[];
  directLookup: Record<string, { serverId: string; toolName: string }>;
  compactServerIds: string[];
  systemPromptFragment: string;
  servers: AIMCPServerConfig[];
  caches: Record<string, AIMCPServerCache>;
}

export const AUTO_COMPACT_THRESHOLD = 25;
export const GLOBAL_DIRECT_TOOL_CAP = 80;
const MCP_PROTOCOL_VERSION = "2025-11-25";

const httpSessionIds = new Map<string, string>();
const httpInitialized = new Set<string>();

function makeUuid(): string {
  return typeof crypto !== "undefined" && crypto.randomUUID
    ? crypto.randomUUID().toLowerCase()
    : `mcp-${Date.now()}-${Math.random().toString(16).slice(2, 10)}`;
}

export function createBlankMcpServer(transport: AIMCPTransport = "http"): AIMCPServerConfig {
  return {
    id: makeUuid(),
    name: "",
    enabled: true,
    transport,
    url: "",
    bearerToken: "",
    headers: {},
    command: "",
    args: [],
    env: {},
    workingDirectory: "",
    selectedToolsOnly: false,
    enabledTools: [],
    disabledTools: [],
    toolMode: "auto",
  };
}

export function serverDisplayName(s: AIMCPServerConfig): string {
  const trimmed = s.name.trim();
  if (trimmed) return trimmed;
  if (s.transport === "http") {
    try {
      return new URL(s.url).host || s.url || "MCP HTTP";
    } catch {
      return s.url || "MCP HTTP";
    }
  }
  return s.command.trim() || "MCP Stdio";
}

export function serverEndpointSummary(s: AIMCPServerConfig): string {
  if (s.transport === "http") return s.url.trim();
  return [s.command, ...s.args].filter(Boolean).join(" ");
}

export function isToolEnabledForServer(s: AIMCPServerConfig, toolName: string): boolean {
  if (s.selectedToolsOnly) {
    return s.enabledTools.includes(toolName);
  }
  return !s.disabledTools.includes(toolName);
}

export function enabledToolsForServer(
  s: AIMCPServerConfig,
  caches: Record<string, AIMCPServerCache>
): AIMCPToolRecord[] {
  const all = caches[s.id]?.tools ?? [];
  return all.filter((tool) => isToolEnabledForServer(s, tool.name));
}

export function isEffectiveCompact(
  s: AIMCPServerConfig,
  caches: Record<string, AIMCPServerCache>
): boolean {
  if (s.toolMode === "direct") return false;
  if (s.toolMode === "compact") return true;
  return enabledToolsForServer(s, caches).length > AUTO_COMPACT_THRESHOLD;
}

export function toggleServerTool(s: AIMCPServerConfig, toolName: string, enabled: boolean): AIMCPServerConfig {
  if (s.selectedToolsOnly) {
    const set = new Set(s.enabledTools);
    if (enabled) set.add(toolName);
    else set.delete(toolName);
    return { ...s, enabledTools: Array.from(set).sort() };
  }
  const disabled = new Set(s.disabledTools);
  if (enabled) disabled.delete(toolName);
  else disabled.add(toolName);
  return { ...s, disabledTools: Array.from(disabled).sort() };
}

export function setServerToolsBatch(
  s: AIMCPServerConfig,
  names: string[],
  enabled: boolean,
  allToolNames: string[]
): AIMCPServerConfig {
  if (s.selectedToolsOnly) {
    const set = new Set(s.enabledTools);
    for (const n of names) {
      if (enabled) set.add(n);
      else set.delete(n);
    }
    return { ...s, enabledTools: Array.from(set).sort() };
  }
  const disabled = new Set(s.disabledTools);
  for (const n of names) {
    if (enabled) disabled.delete(n);
    else disabled.add(n);
  }
  if (allToolNames.length > 0 && disabled.size >= allToolNames.length) {
    return { ...s, selectedToolsOnly: true, enabledTools: [], disabledTools: [] };
  }
  return { ...s, disabledTools: Array.from(disabled).sort() };
}

// MARK: - Persistence (same schema as macOS)

export async function loadMcpState(): Promise<{
  servers: AIMCPServerConfig[];
  caches: Record<string, AIMCPServerCache>;
}> {
  const [rawServers, rawCache] = await Promise.all([mcpReadServers(), mcpReadCache()]);
  let servers: AIMCPServerConfig[] = [];
  if (rawServers) {
    try {
      const parsed = JSON.parse(rawServers);
      if (Array.isArray(parsed)) {
        servers = parsed.map((item) => ({ ...createBlankMcpServer(), ...item }));
      }
    } catch {
      servers = [];
    }
  }
  let caches: Record<string, AIMCPServerCache> = {};
  if (rawCache) {
    try {
      const parsed = JSON.parse(rawCache);
      if (parsed && typeof parsed === "object") {
        caches = parsed as Record<string, AIMCPServerCache>;
      }
    } catch {
      caches = {};
    }
  }
  return { servers, caches };
}

export async function saveMcpServers(servers: AIMCPServerConfig[]): Promise<void> {
  await mcpWriteServers(JSON.stringify(servers, null, 2));
}

export async function saveMcpCaches(caches: Record<string, AIMCPServerCache>): Promise<void> {
  await mcpWriteCache(JSON.stringify(caches, null, 2));
}

// MARK: - JSON Importer (Claude / Cursor / Antigravity / VS Code)

export function parseMcpImportJson(rawText: string): AIMCPServerConfig[] {
  const trimmed = rawText.trim();
  if (!trimmed) throw new Error(t("Вставь JSON с настройками MCP"));
  const root = JSON.parse(trimmed);
  if (!root || typeof root !== "object" || Array.isArray(root)) {
    throw new Error(t("Ожидается JSON-объект"));
  }
  const rec = root as Record<string, unknown>;
  const mapObj =
    (rec.mcpServers && typeof rec.mcpServers === "object" ? (rec.mcpServers as Record<string, unknown>) : null) ??
    (rec.servers && typeof rec.servers === "object" ? (rec.servers as Record<string, unknown>) : null);

  if (mapObj) {
    const out = parseServerMap(mapObj);
    if (!out.length) throw new Error(t("Не найдено ни одного MCP-сервера в JSON"));
    return out;
  }
  if (rec.url || rec.serverUrl || rec.httpUrl || rec.endpoint || rec.command) {
    const one = parseSingleServer(String(rec.name ?? ""), rec);
    if (one) return [one];
  }
  const fallback = parseServerMap(rec);
  if (!fallback.length) throw new Error(t("Не найдено ни одного MCP-сервера в JSON"));
  return fallback;
}

function parseServerMap(mapObj: Record<string, unknown>): AIMCPServerConfig[] {
  const out: AIMCPServerConfig[] = [];
  for (const key of Object.keys(mapObj).sort()) {
    const val = mapObj[key];
    if (!val || typeof val !== "object" || Array.isArray(val)) continue;
    const one = parseSingleServer(key, val as Record<string, unknown>);
    if (one) out.push(one);
  }
  return out;
}

function parseSingleServer(name: string, dict: Record<string, unknown>): AIMCPServerConfig | null {
  const rawUrl = String(dict.url ?? dict.serverUrl ?? dict.httpUrl ?? dict.endpoint ?? "").trim();
  const rawCmd = String(dict.command ?? "").trim();
  const base = createBlankMcpServer(rawUrl ? "http" : "stdio");
  base.name = name.trim();
  base.enabled = dict.disabled === true ? false : dict.enabled !== false;

  if (rawUrl) {
    base.transport = "http";
    base.url = rawUrl;
    const headers: Record<string, string> = {};
    if (dict.headers && typeof dict.headers === "object" && !Array.isArray(dict.headers)) {
      for (const [k, v] of Object.entries(dict.headers as Record<string, unknown>)) {
        const val = String(v ?? "");
        if (k.toLowerCase() === "authorization" && val.toLowerCase().startsWith("bearer ")) {
          base.bearerToken = val.slice(7).trim();
        } else {
          headers[k] = val;
        }
      }
    }
    if (typeof dict.bearerToken === "string" && dict.bearerToken.trim()) {
      base.bearerToken = dict.bearerToken.trim();
    } else if (typeof dict.token === "string" && dict.token.trim()) {
      base.bearerToken = dict.token.trim();
    }
    base.headers = headers;
    return base;
  }

  if (rawCmd) {
    base.transport = "stdio";
    base.command = rawCmd;
    if (Array.isArray(dict.args)) {
      base.args = dict.args.map((a) => String(a));
    }
    if (dict.env && typeof dict.env === "object" && !Array.isArray(dict.env)) {
      const env: Record<string, string> = {};
      for (const [k, v] of Object.entries(dict.env as Record<string, unknown>)) {
        env[k] = String(v ?? "");
      }
      base.env = env;
    }
    base.workingDirectory = String(dict.cwd ?? dict.workingDirectory ?? "").trim();
    return base;
  }

  return null;
}

// MARK: - Transports (HTTP + Stdio)

export function resetHttpSession(serverId: string): void {
  httpSessionIds.delete(serverId);
  httpInitialized.delete(serverId);
}

function buildHttpHeaders(
  server: AIMCPServerConfig,
  method: string,
  toolName: string | null,
  includeSession: boolean
): Record<string, string> {
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
    Accept: "application/json, text/event-stream",
    "MCP-Protocol-Version": MCP_PROTOCOL_VERSION,
    "Mcp-Method": method,
  };
  if (toolName) headers["Mcp-Name"] = toolName;
  let hasAuth = false;
  for (const [k, v] of Object.entries(server.headers)) {
    const key = k.trim();
    if (!key) continue;
    if (key.toLowerCase() === "authorization") hasAuth = true;
    headers[key] = v;
  }
  const tok = server.bearerToken.trim();
  if (!hasAuth && tok) {
    headers.Authorization = `Bearer ${tok}`;
  }
  if (includeSession) {
    const sid = httpSessionIds.get(server.id);
    if (sid) headers["Mcp-Session-Id"] = sid;
  }
  return headers;
}

function parseSseJsonRpc(raw: string, expectedId: number): Record<string, unknown> {
  let lastCandidate: Record<string, unknown> | null = null;
  let dataLines: string[] = [];

  const flush = (): Record<string, unknown> | null => {
    if (!dataLines.length) return null;
    const payload = dataLines.join("\n");
    dataLines = [];
    try {
      const obj = JSON.parse(payload) as Record<string, unknown>;
      if (obj.id === expectedId) return obj;
      if ("result" in obj || "error" in obj) lastCandidate = obj;
    } catch {
      // ignore non-json event
    }
    return null;
  };

  for (const line of raw.split(/\r?\n/)) {
    if (!line) {
      const matched = flush();
      if (matched) return matched;
      continue;
    }
    if (line.startsWith("data:")) {
      const val = line.slice(5).trim();
      if (val !== "[DONE]") dataLines.push(val);
    }
  }
  const tail = flush();
  if (tail) return tail;
  if (lastCandidate) return lastCandidate;
  throw new Error("No JSON-RPC event in SSE stream");
}

async function rawHttpRpc(
  server: AIMCPServerConfig,
  id: number,
  method: string,
  params: Record<string, unknown>,
  toolName: string | null,
  includeSession: boolean
): Promise<{ json: Record<string, unknown>; sessionId: string | null }> {
  const url = server.url.trim();
  if (!/^https?:\/\//i.test(url)) {
    throw new Error(`${t("Некорректный URL")}: ${url}`);
  }
  const resp = await mcpHttpRpc({
    url,
    headers: buildHttpHeaders(server, method, toolName, includeSession),
    body: JSON.stringify({ jsonrpc: "2.0", id, method, params }),
  });
  if (resp.status < 200 || resp.status >= 300) {
    const snippet = resp.body.slice(0, 180).trim();
    throw new Error(snippet ? `HTTP ${resp.status}: ${snippet}` : `HTTP ${resp.status}`);
  }
  let parsed: Record<string, unknown>;
  if (resp.contentType.toLowerCase().includes("text/event-stream")) {
    parsed = parseSseJsonRpc(resp.body, id);
  } else {
    try {
      parsed = JSON.parse(resp.body) as Record<string, unknown>;
    } catch {
      parsed = parseSseJsonRpc(resp.body, id);
    }
  }
  return { json: parsed, sessionId: resp.sessionId };
}

async function ensureHttpInitialized(
  server: AIMCPServerConfig,
  force: boolean
): Promise<{ instructions: string; serverName: string; serverVersion: string }> {
  if (!force && httpInitialized.has(server.id)) {
    return { instructions: "", serverName: "", serverVersion: "" };
  }
  let instructions = "";
  let serverName = "";
  let serverVersion = "";

  try {
    const { json, sessionId } = await rawHttpRpc(
      server,
      1,
      "initialize",
      {
        protocolVersion: MCP_PROTOCOL_VERSION,
        capabilities: {},
        clientInfo: { name: "dots-companion", version: "1.0" },
      },
      null,
      false
    );
    if (sessionId) httpSessionIds.set(server.id, sessionId);
    const res = json.result as Record<string, unknown> | undefined;
    if (res) {
      instructions = typeof res.instructions === "string" ? res.instructions : "";
      const info = res.serverInfo as Record<string, unknown> | undefined;
      serverName = typeof info?.name === "string" ? info.name : "";
      serverVersion = typeof info?.version === "string" ? info.version : "";
    }
    if (sessionId) {
      await mcpHttpRpc({
        url: server.url.trim(),
        headers: buildHttpHeaders(server, "notifications/initialized", null, true),
        body: JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized", params: {} }),
      }).catch(() => {});
    }
    httpInitialized.add(server.id);
  } catch {
    try {
      const { json } = await rawHttpRpc(server, 1, "server/discover", {}, null, false);
      const res = json.result as Record<string, unknown> | undefined;
      if (res) {
        instructions = typeof res.instructions === "string" ? res.instructions : "";
        const info = res.serverInfo as Record<string, unknown> | undefined;
        serverName = typeof info?.name === "string" ? info.name : "";
        serverVersion = typeof info?.version === "string" ? info.version : "";
      }
      httpInitialized.add(server.id);
    } catch {
      if (force) httpInitialized.add(server.id);
    }
  }
  return { instructions, serverName, serverVersion };
}

async function httpRpcCall(
  server: AIMCPServerConfig,
  method: string,
  params: Record<string, unknown>,
  toolName: string | null
): Promise<Record<string, unknown>> {
  const reqId = Math.floor(2 + Math.random() * 900_000);
  const { json, sessionId } = await rawHttpRpc(server, reqId, method, params, toolName, true);
  if (sessionId) httpSessionIds.set(server.id, sessionId);
  if (json.error && typeof json.error === "object") {
    const err = json.error as Record<string, unknown>;
    throw new Error(`MCP ${err.code ?? -32603}: ${err.message ?? "Unknown MCP error"}`);
  }
  if (!json.result || typeof json.result !== "object") {
    throw new Error(t("Неожиданный формат ответа MCP"));
  }
  return json.result as Record<string, unknown>;
}

function parseRawTools(rawTools: unknown): AIMCPToolRecord[] {
  if (!Array.isArray(rawTools)) return [];
  const out: AIMCPToolRecord[] = [];
  for (const item of rawTools) {
    if (!item || typeof item !== "object") continue;
    const rec = item as Record<string, unknown>;
    const name = typeof rec.name === "string" ? rec.name : "";
    if (!name) continue;
    const description = typeof rec.description === "string" ? rec.description : "";
    const schema =
      (rec.inputSchema && typeof rec.inputSchema === "object" ? (rec.inputSchema as Record<string, unknown>) : null) ??
      (rec.parameters && typeof rec.parameters === "object" ? (rec.parameters as Record<string, unknown>) : null) ??
      { type: "object", properties: {} };
    out.push({ name, description, inputSchema: normalizeInputSchema(schema) });
  }
  return out;
}

export async function refreshMcpServerCatalog(server: AIMCPServerConfig): Promise<AIMCPServerCache> {
  if (server.transport === "http") {
    resetHttpSession(server.id);
    const meta = await ensureHttpInitialized(server, true);
    const allTools: AIMCPToolRecord[] = [];
    let cursor: string | null = null;
    for (let page = 0; page < 30; page++) {
      const params: Record<string, unknown> = cursor ? { cursor } : {};
      const res = await httpRpcCall(server, "tools/list", params, null);
      allTools.push(...parseRawTools(res.tools));
      const next = typeof res.nextCursor === "string" && res.nextCursor ? res.nextCursor : null;
      if (next && next !== cursor) cursor = next;
      else break;
    }
    return {
      tools: allTools,
      instructions: meta.instructions,
      serverInfoName: meta.serverName,
      serverInfoVersion: meta.serverVersion,
      fetchedAt: Date.now() / 1000,
    };
  }

  const allTools: AIMCPToolRecord[] = [];
  let cursor: string | null = null;
  let instructions = "";
  let serverInfoName = "";
  let serverInfoVersion = "";

  for (let page = 0; page < 30; page++) {
    const resp = await mcpStdioRpc({
      spec: {
        serverId: server.id,
        command: server.command,
        args: server.args,
        env: server.env,
        workingDirectory: server.workingDirectory,
      },
      method: "tools/list",
      params: cursor ? { cursor } : {},
    });
    if (resp.instructions) instructions = resp.instructions;
    if (resp.serverInfoName) serverInfoName = resp.serverInfoName;
    if (resp.serverInfoVersion) serverInfoVersion = resp.serverInfoVersion;
    allTools.push(...parseRawTools(resp.result.tools));
    const next = typeof resp.result.nextCursor === "string" && resp.result.nextCursor ? resp.result.nextCursor : null;
    if (next && next !== cursor) cursor = next;
    else break;
  }

  if (!server.enabled) {
    await mcpStdioStop(server.id);
  }

  return {
    tools: allTools,
    instructions,
    serverInfoName,
    serverInfoVersion,
    fetchedAt: Date.now() / 1000,
  };
}

function formatMcpToolResult(result: Record<string, unknown>): string {
  const isError = result.isError === true;
  const chunks: string[] = [];
  if (Array.isArray(result.content)) {
    for (const item of result.content) {
      if (!item || typeof item !== "object") continue;
      const rec = item as Record<string, unknown>;
      const kind = String(rec.type ?? "text");
      if (kind === "text" && typeof rec.text === "string" && rec.text) {
        chunks.push(rec.text);
      } else if (kind === "resource" && rec.resource && typeof rec.resource === "object") {
        const resObj = rec.resource as Record<string, unknown>;
        if (typeof resObj.text === "string" && resObj.text) chunks.push(resObj.text);
        else if (typeof resObj.uri === "string") chunks.push(`[resource: ${resObj.uri}]`);
      } else if (kind === "image") {
        chunks.push(`[image: ${String(rec.mimeType ?? "image")}]`);
      } else {
        chunks.push(JSON.stringify(rec));
      }
    }
  } else if (result.structuredContent !== undefined) {
    chunks.push(JSON.stringify(result.structuredContent));
  } else {
    chunks.push(JSON.stringify(result));
  }
  const body = chunks.join("\n").trim();
  const clipped = body.length > 12_000 ? `${body.slice(0, 12_000)}\n…(truncated)` : body;
  if (isError) {
    return clipped ? `ERROR: ${clipped}` : JSON.stringify({ ok: false, error: "mcp_tool_error" });
  }
  return clipped || JSON.stringify({ ok: true });
}

async function callMcpToolOnServer(
  server: AIMCPServerConfig,
  toolName: string,
  args: Record<string, unknown>
): Promise<string> {
  if (server.transport === "http") {
    await ensureHttpInitialized(server, false).catch(() => {});
    try {
      const res = await httpRpcCall(server, "tools/call", { name: toolName, arguments: args }, toolName);
      return formatMcpToolResult(res);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      if (msg.startsWith("HTTP 400") || msg.startsWith("HTTP 404")) {
        resetHttpSession(server.id);
        await ensureHttpInitialized(server, true).catch(() => {});
        const res = await httpRpcCall(server, "tools/call", { name: toolName, arguments: args }, toolName);
        return formatMcpToolResult(res);
      }
      throw err;
    }
  }

  const resp = await mcpStdioRpc({
    spec: {
      serverId: server.id,
      command: server.command,
      args: server.args,
      env: server.env,
      workingDirectory: server.workingDirectory,
    },
    method: "tools/call",
    params: { name: toolName, arguments: args },
  });
  return formatMcpToolResult(resp.result);
}

// MARK: - LLM Tool Exposure & Execution

function sanitizeIdentifier(raw: string): string {
  return raw.replace(/[^a-zA-Z0-9_-]/g, "_").replace(/^_+|_+$/g, "");
}

function shortHash(input: string): string {
  let h = 2166136261;
  for (let i = 0; i < input.length; i++) {
    h ^= input.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return (h >>> 0).toString(16).padStart(8, "0");
}

function allocateExposedName(rawTool: string, serverSlug: string, usedNames: Set<string>): string {
  const cleanRaw = sanitizeIdentifier(rawTool);
  if (cleanRaw && cleanRaw.length <= 64 && !usedNames.has(cleanRaw)) {
    usedNames.add(cleanRaw);
    return cleanRaw;
  }
  const slug = sanitizeIdentifier(serverSlug).slice(0, 18) || "srv";
  const base = `mcp_${slug}_${cleanRaw || "tool"}`;
  if (base.length <= 64 && !usedNames.has(base)) {
    usedNames.add(base);
    return base;
  }
  const finalName = `${base.slice(0, 55)}_${shortHash(`${serverSlug}::${rawTool}`)}`;
  usedNames.add(finalName);
  return finalName;
}

export async function buildMCPToolExposure(reservedNames: Set<string>): Promise<AIMCPToolExposure> {
  const { servers, caches } = await loadMcpState();
  const activeServers = servers.filter((s) => s.enabled);
  if (!activeServers.length) {
    return {
      definitions: [],
      directLookup: {},
      compactServerIds: [],
      systemPromptFragment: "",
      servers,
      caches,
    };
  }

  const definitions: MCPToolDefinition[] = [];
  const directLookup: Record<string, { serverId: string; toolName: string }> = {};
  const usedNames = new Set(reservedNames);
  usedNames.add("mcp_find_tools");
  usedNames.add("mcp_run_tool");

  const compactServerIds: string[] = [];
  const serverLines: string[] = [];
  const instructionBlocks: string[] = [];

  for (const server of activeServers) {
    const tools = enabledToolsForServer(server, caches);
    if (!tools.length) continue;
    const label = serverDisplayName(server);
    const useCompact =
      isEffectiveCompact(server, caches) || definitions.length + tools.length > GLOBAL_DIRECT_TOOL_CAP;

    if (useCompact) {
      compactServerIds.push(server.id);
      serverLines.push(`- ${label} (${tools.length} tools; discover with mcp_find_tools and execute with mcp_run_tool)`);
    } else {
      for (const tool of tools) {
        const exposed = allocateExposedName(tool.name, label, usedNames);
        directLookup[exposed] = { serverId: server.id, toolName: tool.name };
        const desc = tool.description.trim();
        definitions.push({
          name: exposed,
          description: desc ? `[${label}] ${desc.slice(0, 400)}` : `[${label}] ${tool.name}`,
          parameters: normalizeInputSchema(tool.inputSchema),
        });
      }
      serverLines.push(`- ${label} (${tools.length} direct tools)`);
    }

    const inst = caches[server.id]?.instructions?.trim();
    if (inst) {
      instructionBlocks.push(`[${label} MCP instructions]\n${inst.slice(0, 1200)}`);
    }
  }

  if (compactServerIds.length > 0) {
    definitions.push({
      name: "mcp_find_tools",
      description:
        "Search connected MCP servers for tools by keyword or intent. Returns exact server name, tool_name, description, and input_schema to pass into mcp_run_tool.",
      parameters: {
        type: "object",
        properties: {
          query: { type: "string", description: "Keywords describing the needed operation" },
          server: { type: "string", description: "Optional MCP server name filter" },
          limit: { type: "integer", description: "Max results (default 8, max 20)" },
        },
        required: ["query"],
      },
    });
    definitions.push({
      name: "mcp_run_tool",
      description: "Execute a tool on a connected MCP server discovered via mcp_find_tools.",
      parameters: {
        type: "object",
        properties: {
          server: { type: "string", description: "Exact MCP server name" },
          tool_name: { type: "string", description: "Exact MCP tool name" },
          arguments: { type: "object", description: "JSON arguments matching the tool's input_schema" },
        },
        required: ["server", "tool_name"],
      },
    });
  }

  const promptParts: string[] = [];
  if (serverLines.length) {
    promptParts.push(`Connected user MCP servers:\n${serverLines.join("\n")}`);
  }
  if (instructionBlocks.length) {
    promptParts.push(instructionBlocks.join("\n\n"));
  }

  return {
    definitions,
    directLookup,
    compactServerIds,
    systemPromptFragment: definitions.length ? promptParts.join("\n\n") : "",
    servers,
    caches,
  };
}

function searchCachedTools(
  exposure: AIMCPToolExposure,
  query: string,
  serverFilter: string,
  limit: number
): string {
  const tokens = query
    .toLowerCase()
    .split(/[^a-zа-яё0-9_-]+/i)
    .filter(Boolean);
  const needleServer = serverFilter.trim().toLowerCase();
  const matches: { score: number; serverName: string; tool: AIMCPToolRecord }[] = [];

  for (const server of exposure.servers) {
    if (!server.enabled) continue;
    const label = serverDisplayName(server);
    if (needleServer && !label.toLowerCase().includes(needleServer) && server.id.toLowerCase() !== needleServer) {
      continue;
    }
    for (const tool of enabledToolsForServer(server, exposure.caches)) {
      const nl = tool.name.toLowerCase();
      const dl = tool.description.toLowerCase();
      if (!tokens.length) {
        matches.push({ score: 1, serverName: label, tool });
        continue;
      }
      let score = 0;
      for (const tok of tokens) {
        if (nl === tok) score += 12;
        else if (nl.includes(tok)) score += 6;
        if (dl.includes(tok)) score += 2;
      }
      if (score > 0) matches.push({ score, serverName: label, tool });
    }
  }

  matches.sort((a, b) => (b.score !== a.score ? b.score - a.score : a.tool.name.localeCompare(b.tool.name)));
  const tools = matches.slice(0, limit).map((m) => ({
    server: m.serverName,
    tool_name: m.tool.name,
    description: m.tool.description.slice(0, 320),
    input_schema: normalizeInputSchema(m.tool.inputSchema),
  }));
  return JSON.stringify({ total_matches: matches.length, tools }).slice(0, 12_000);
}

export async function executeMCPTool(
  name: string,
  args: Record<string, unknown>,
  exposure: AIMCPToolExposure
): Promise<{ output: string; summary: string } | null> {
  if (name === "mcp_find_tools") {
    const query = String(args.query ?? "");
    const serverFilter = typeof args.server === "string" ? args.server : "";
    const limit = Math.max(1, Math.min(20, Number(args.limit ?? 8) || 8));
    return {
      output: searchCachedTools(exposure, query, serverFilter, limit),
      summary: `${t("MCP поиск")}: ${query}`,
    };
  }

  if (name === "mcp_run_tool") {
    const serverRef = String(args.server ?? "").trim().toLowerCase();
    const toolName = String(args.tool_name ?? "").trim();
    const toolArgs =
      args.arguments && typeof args.arguments === "object" && !Array.isArray(args.arguments)
        ? (args.arguments as Record<string, unknown>)
        : {};
    const enabled = exposure.servers.filter((s) => s.enabled);
    let target = enabled.find(
      (s) => s.id.toLowerCase() === serverRef || serverDisplayName(s).toLowerCase() === serverRef
    );
    if (!target && serverRef) {
      target = enabled.find((s) => serverDisplayName(s).toLowerCase().includes(serverRef));
    }
    if (!target) {
      target = enabled.find((s) => enabledToolsForServer(s, exposure.caches).some((tr) => tr.name === toolName));
    }
    if (!target) {
      return {
        output: JSON.stringify({ ok: false, error: "server_not_found", server: serverRef }),
        summary: `MCP: ${toolName}`,
      };
    }
    return invokeServerTool(target, toolName, toolArgs);
  }

  const direct = exposure.directLookup[name];
  if (direct) {
    const server = exposure.servers.find((s) => s.id === direct.serverId && s.enabled);
    if (server) {
      return invokeServerTool(server, direct.toolName, args);
    }
  }
  return null;
}

async function invokeServerTool(
  server: AIMCPServerConfig,
  toolName: string,
  args: Record<string, unknown>
): Promise<{ output: string; summary: string }> {
  const label = serverDisplayName(server);
  if (!isToolEnabledForServer(server, toolName)) {
    return { output: JSON.stringify({ ok: false, error: "tool_disabled" }), summary: `${label} · ${toolName}` };
  }
  try {
    const output = await callMcpToolOnServer(server, toolName, args);
    return { output, summary: `${label} · ${toolName}` };
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    return { output: JSON.stringify({ ok: false, error: msg }), summary: `${label} · ${toolName} !` };
  }
}

// MARK: - Schema Normalization & Gemini Sanitization

export function normalizeInputSchema(raw: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = { ...raw };
  if (typeof out.type !== "string") out.type = "object";
  if (out.type === "object" && (!out.properties || typeof out.properties !== "object")) {
    out.properties = {};
  }
  return out;
}

const GEMINI_DISALLOWED = new Set([
  "$schema",
  "$id",
  "$ref",
  "$defs",
  "definitions",
  "additionalProperties",
  "default",
  "title",
  "examples",
  "minLength",
  "maxLength",
  "minimum",
  "maximum",
  "exclusiveMinimum",
  "exclusiveMaximum",
  "multipleOf",
  "pattern",
  "format",
  "uniqueItems",
  "minItems",
  "maxItems",
  "minProperties",
  "maxProperties",
  "const",
  "propertyNames",
]);

export function sanitizeSchemaForGemini(schema: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(schema)) {
    if (GEMINI_DISALLOWED.has(k)) continue;
    if (k === "type") {
      if (Array.isArray(v)) {
        const nonNull = v.filter((x) => x !== "null");
        out.type = nonNull[0] ?? "string";
        if (v.includes("null")) out.nullable = true;
      } else {
        out.type = v;
      }
    } else if (k === "properties" && v && typeof v === "object" && !Array.isArray(v)) {
      const cleanProps: Record<string, unknown> = {};
      for (const [pk, pv] of Object.entries(v as Record<string, unknown>)) {
        if (pv && typeof pv === "object" && !Array.isArray(pv)) {
          cleanProps[pk] = sanitizeSchemaForGemini(pv as Record<string, unknown>);
        }
      }
      out.properties = cleanProps;
    } else if (k === "items" && v && typeof v === "object" && !Array.isArray(v)) {
      out.items = sanitizeSchemaForGemini(v as Record<string, unknown>);
    } else if ((k === "anyOf" || k === "oneOf" || k === "allOf") && Array.isArray(v)) {
      const variants = v.filter((x): x is Record<string, unknown> => Boolean(x && typeof x === "object"));
      const nonNull = variants.find((x) => x.type !== "null") ?? variants[0];
      if (nonNull) {
        for (const [sk, sv] of Object.entries(sanitizeSchemaForGemini(nonNull))) {
          if (out[sk] === undefined) out[sk] = sv;
        }
      }
      if (variants.some((x) => x.type === "null")) out.nullable = true;
    } else if (k === "enum" && Array.isArray(v)) {
      const strings = v.filter((x): x is string => typeof x === "string");
      if (strings.length) out.enum = strings;
    } else {
      out[k] = v;
    }
  }

  if (typeof schema.const === "string" && out.enum === undefined) {
    out.enum = [schema.const];
    if (out.type === undefined) out.type = "string";
  } else if (typeof schema.const === "boolean" && out.type === undefined) {
    out.type = "boolean";
    const desc = typeof out.description === "string" ? out.description : "";
    out.description = desc ? `${desc} Must be ${schema.const}.` : `Must be ${schema.const}.`;
  }

  if (out.type === undefined) {
    out.type = out.properties ? "object" : "string";
  }

  if (out.type === "object") {
    const props = (out.properties && typeof out.properties === "object" ? out.properties : {}) as Record<string, unknown>;
    if (Array.isArray(out.required)) {
      const valid = (out.required as unknown[]).filter((r): r is string => typeof r === "string" && r in props);
      if (valid.length) out.required = valid;
      else delete out.required;
    }
    if (Object.keys(props).length === 0) {
      delete out.properties;
    }
  }
  return out;
}

export { mcpStdioRunningIds, mcpStdioStop, mcpStdioStopAll };
