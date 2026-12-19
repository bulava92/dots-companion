import {
  aiCliAsk,
  aiCliFetchModels,
  aiDetectCliBinaries,
  aiDetectExternalKeys,
  aiEmitCommands,
  aiHttpRequest,
  aiHttpTranscribe,
  aiReadConfig,
  aiWriteConfig,
  isTauriEnv,
  type AIFileAttachmentPayload,
  type DetectedProviderKey,
} from "./tauri";
import { getUiLanguage } from "./i18n";
import {
  buildMCPToolExposure,
  executeMCPTool,
  sanitizeSchemaForGemini,
  type AIMCPToolExposure,
} from "./aiMcp";
import {
  streamClaudeMessages,
  streamGeminiGenerate,
  streamOpenAIChat,
  streamOpenAIResponses,
  type StreamMediaItem,
} from "./aiStreaming";
import {
  executePowerTool,
  isFullComputerAccess,
  isPowerToolName,
  maxToolStepsForMode,
  POWER_SYSTEM_PROMPT_FRAGMENT,
  POWER_TOOLS,
  type AIComputerAccessMode,
} from "./powerTools";

export type { AIComputerAccessMode };

export type AIProviderKind =
  | "deepseek"
  | "openai"
  | "gemini"
  | "claude"
  | "custom"
  | "agy_cli"
  | "claude_cli"
  | "codex_cli";
export type AITaskRole = "quickAsk" | "vision" | "clipboard" | "deep";
export type AISTTProvider = "browser" | "openai" | "deepseek";

export interface AIProviderSettings {
  apiKey: string;
  baseURL: string;
  fetchedModels: string[];
}

export interface AIRouteBinding {
  provider: AIProviderKind;
  model: string;
}

export interface AIBrainConfig {
  providers: Record<string, AIProviderSettings>;
  defaultRoute: AIRouteBinding;
  taskRoutes: Partial<Record<AITaskRole, AIRouteBinding>>;
  sttProvider: AISTTProvider;
  sttLocale: string;
  autoSpeakReplies: boolean;
  autoSpeakVoiceQueries: boolean;
  smartDropAutoAnalyze: boolean;
  computerAccessMode?: AIComputerAccessMode;
  customSystemPrompt: string;
  agentHooksEnabled: boolean;
}

export interface AIProviderMeta {
  id: AIProviderKind;
  title: string;
  shortName: string;
  accent: string;
  defaultBaseURL: string;
  builtInModels: string[];
  defaultFastModel: string;
  defaultDeepModel: string;
  requiresAPIKey: boolean;
  isCLI?: boolean;
  cliBinaryName?: string;
}

export const AI_PROVIDERS: AIProviderMeta[] = [
  {
    id: "deepseek",
    title: "DeepSeek",
    shortName: "DeepSeek",
    accent: "#4d8fff",
    defaultBaseURL: "https://api.deepseek.com/v1",
    builtInModels: ["deepseek-flash", "deepseek-v4-pro"],
    defaultFastModel: "deepseek-flash",
    defaultDeepModel: "deepseek-v4-pro",
    requiresAPIKey: true,
  },
  {
    id: "openai",
    title: "OpenAI (GPT)",
    shortName: "GPT",
    accent: "#29c79e",
    defaultBaseURL: "https://api.openai.com/v1",
    builtInModels: ["gpt-6-luna", "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra"],
    defaultFastModel: "gpt-6-luna",
    defaultDeepModel: "gpt-6.2-astra",
    requiresAPIKey: true,
  },
  {
    id: "gemini",
    title: "Google Gemini",
    shortName: "Gemini",
    accent: "#8a73ff",
    defaultBaseURL: "https://generativelanguage.googleapis.com/v1beta",
    builtInModels: ["gemini-3.8-flash", "gemini-3.5-flash-lite", "gemini-4-neon", "gemini-3.1-pro-preview"],
    defaultFastModel: "gemini-3.8-flash",
    defaultDeepModel: "gemini-4-neon",
    requiresAPIKey: true,
  },
  {
    id: "claude",
    title: "Anthropic Claude",
    shortName: "Claude",
    accent: "#e68752",
    defaultBaseURL: "https://api.anthropic.com/v1",
    builtInModels: ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5", "claude-fable-5-2"],
    defaultFastModel: "claude-haiku-5-5",
    defaultDeepModel: "claude-opus-5-5",
    requiresAPIKey: true,
  },
  {
    id: "custom",
    title: "Свой API / Ollama",
    shortName: "Custom",
    accent: "#9aa5b8",
    defaultBaseURL: "http://127.0.0.1:11434/v1",
    builtInModels: ["llama3.3", "qwen2.5:14b", "deepseek-r1:14b"],
    defaultFastModel: "llama3.3",
    defaultDeepModel: "llama3.3",
    requiresAPIKey: false,
  },
  {
    id: "agy_cli",
    title: "Antigravity CLI (agy)",
    shortName: "AGY CLI",
    accent: "#5cc7ff",
    defaultBaseURL: "",
    builtInModels: [
      "gemini-4-neon-medium",
      "gemini-4-neon-high",
      "gemini-4-neon-xhigh",
      "gemini-4-hydrogen-medium",
      "gemini-4-carbon-high",
      "claude-sonnet-5-5-medium",
      "claude-opus-5-5-medium",
      "claude-opus-5-5-high",
    ],
    defaultFastModel: "gemini-4-hydrogen-medium",
    defaultDeepModel: "gemini-4-neon-high",
    requiresAPIKey: false,
    isCLI: true,
    cliBinaryName: "agy",
  },
  {
    id: "claude_cli",
    title: "Claude Code CLI",
    shortName: "Claude CLI",
    accent: "#f29961",
    defaultBaseURL: "",
    builtInModels: ["sonnet", "opus", "haiku", "claude-sonnet-5-5", "claude-opus-5-5", "claude-haiku-5-5", "claude-fable-5-2"],
    defaultFastModel: "sonnet",
    defaultDeepModel: "claude-opus-5-5",
    requiresAPIKey: false,
    isCLI: true,
    cliBinaryName: "claude",
  },
  {
    id: "codex_cli",
    title: "Codex CLI",
    shortName: "Codex CLI",
    accent: "#40d9a8",
    defaultBaseURL: "",
    builtInModels: ["default", "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra", "gpt-6-luna"],
    defaultFastModel: "gpt-6.2-sol",
    defaultDeepModel: "gpt-6.2-astra",
    requiresAPIKey: false,
    isCLI: true,
    cliBinaryName: "codex",
  },
];

export const AI_TASK_ROLES: { id: AITaskRole; title: string; subtitle: string }[] = [
  {
    id: "quickAsk",
    title: "Быстрый запрос и действия",
    subtitle: "Спроси Пикси, голос и вызов инструментов (таймеры, Помодоро, Полка)",
  },
  {
    id: "vision",
    title: "Файлы, картинки и скрины",
    subtitle: "Умный дроп на питомца и кнопка ✨ в Полке",
  },
  {
    id: "clipboard",
    title: "Текст и буфер обмена",
    subtitle: "Хоткей Ctrl+Alt+E: объяснить, перевести или набросать ответ",
  },
  {
    id: "deep",
    title: "Сложные задачи («Глубже»)",
    subtitle: "Когда включён тумблер «Глубже» в окне запроса",
  },
];

export function getProviderMeta(kind: AIProviderKind): AIProviderMeta {
  return AI_PROVIDERS.find((p) => p.id === kind) ?? AI_PROVIDERS[0];
}

export function defaultAIBrainConfig(): AIBrainConfig {
  return {
    providers: {},
    defaultRoute: { provider: "deepseek", model: "deepseek-flash" },
    taskRoutes: {},
    sttProvider: "browser",
    sttLocale: "ru-RU",
    autoSpeakReplies: false,
    autoSpeakVoiceQueries: true,
    smartDropAutoAnalyze: false,
    computerAccessMode: "restricted",
    customSystemPrompt: "",
    agentHooksEnabled: true,
  };
}

export async function loadAIBrainConfig(): Promise<{
  config: AIBrainConfig;
  externalKeys: Record<string, DetectedProviderKey>;
  cliBinaries: Record<string, string>;
}> {
  const [raw, externalKeys, cliBinaries] = await Promise.all([
    aiReadConfig(),
    aiDetectExternalKeys(),
    aiDetectCliBinaries(),
  ]);
  const base = defaultAIBrainConfig();
  if (raw) {
    try {
      const parsed = JSON.parse(raw) as Partial<AIBrainConfig>;
      return {
        config: {
          ...base,
          ...parsed,
          providers: parsed.providers ?? {},
          taskRoutes: parsed.taskRoutes ?? {},
          defaultRoute: parsed.defaultRoute ?? base.defaultRoute,
        },
        externalKeys,
        cliBinaries,
      };
    } catch {
      // fall through
    }
  }
  for (const kind of ["deepseek", "gemini", "openai", "claude", "agy_cli", "codex_cli", "claude_cli"] as AIProviderKind[]) {
    const meta = getProviderMeta(kind);
    if ((meta.isCLI && cliBinaries[kind]) || (!meta.isCLI && externalKeys[kind]?.key)) {
      base.defaultRoute = { provider: kind, model: meta.defaultFastModel };
      break;
    }
  }
  return { config: base, externalKeys, cliBinaries };
}

export async function saveAIBrainConfig(config: AIBrainConfig): Promise<void> {
  await aiWriteConfig(JSON.stringify(config, null, 2));
}

export function resolveProviderKey(
  config: AIBrainConfig,
  externalKeys: Record<string, DetectedProviderKey>,
  provider: AIProviderKind
): { key: string | null; source: string | null } {
  const stored = config.providers[provider]?.apiKey?.trim();
  if (stored) return { key: stored, source: "stored" };
  const ext = externalKeys[provider];
  if (ext?.key) return { key: ext.key, source: ext.source };
  return { key: null, source: null };
}

export function effectiveBaseURL(config: AIBrainConfig, provider: AIProviderKind): string {
  const custom = config.providers[provider]?.baseURL?.trim();
  const raw = custom || getProviderMeta(provider).defaultBaseURL;
  return raw.endsWith("/") ? raw.slice(0, -1) : raw;
}

export function availableModelsFor(config: AIBrainConfig, provider: AIProviderKind): string[] {
  const meta = getProviderMeta(provider);
  const fetched = config.providers[provider]?.fetchedModels ?? [];
  return Array.from(new Set([...meta.builtInModels, ...fetched].map((m) => m.trim()).filter(Boolean)));
}

export function resolvedRouteFor(config: AIBrainConfig, role: AITaskRole): AIRouteBinding {
  const override = config.taskRoutes[role];
  if (override && override.model.trim()) return override;
  if (role === "deep") {
    const p = config.defaultRoute.provider;
    return { provider: p, model: getProviderMeta(p).defaultDeepModel };
  }
  return config.defaultRoute;
}

export async function fetchProviderModels(
  provider: AIProviderKind,
  baseURL: string,
  apiKey: string | null
): Promise<string[]> {
  if (getProviderMeta(provider).isCLI) {
    const fetched = await aiCliFetchModels(provider, baseURL || null);
    return fetched.length > 0 ? fetched : getProviderMeta(provider).builtInModels;
  }
  const base = baseURL.endsWith("/") ? baseURL.slice(0, -1) : baseURL;

  if (provider === "claude") {
    if (!apiKey) throw new Error("Не задан API-ключ для Anthropic Claude.");
    const res = await aiHttpRequest({
      url: `${base}/models`,
      method: "GET",
      headers: { "x-api-key": apiKey, "anthropic-version": "2023-06-01" },
    });
    if (res.status < 200 || res.status >= 300) throw new Error(`HTTP ${res.status}: ${res.body.slice(0, 220)}`);
    const json = JSON.parse(res.body);
    return (json.data ?? []).map((x: { id?: string }) => x.id).filter(Boolean);
  }

  if (provider === "gemini") {
    if (!apiKey) throw new Error("Не задан API-ключ для Google Gemini.");
    const res = await aiHttpRequest({
      url: `${base}/models?key=${encodeURIComponent(apiKey)}`,
      method: "GET",
      headers: {},
    });
    if (res.status < 200 || res.status >= 300) throw new Error(`HTTP ${res.status}: ${res.body.slice(0, 220)}`);
    const json = JSON.parse(res.body);
    const skip = ["tts", "image", "embedding", "transcribe", "robotics", "computer-use", "aqa", "nano-banana"];
    return (json.models ?? [])
      .filter((m: { supportedGenerationMethods?: string[]; name?: string }) => {
        const name = (m.name ?? "").replace(/^models\//, "");
        const low = name.toLowerCase();
        return (
          (m.supportedGenerationMethods ?? []).includes("generateContent") &&
          low.includes("gemini") &&
          !skip.some((s) => low.includes(s))
        );
      })
      .map((m: { name: string }) => m.name.replace(/^models\//, ""));
  }

  const headers: Record<string, string> = {};
  if (apiKey) headers.Authorization = `Bearer ${apiKey}`;
  const res = await aiHttpRequest({ url: `${base}/models`, method: "GET", headers });
  if (res.status < 200 || res.status >= 300) throw new Error(`HTTP ${res.status}: ${res.body.slice(0, 220)}`);
  const json = JSON.parse(res.body);
  let ids: string[] = (json.data ?? []).map((x: { id?: string }) => x.id).filter(Boolean);
  if (provider === "openai") {
    const skip = ["embedding", "tts", "whisper", "transcribe", "realtime", "audio", "image", "moderation", "dall-e", "sora", "babbage", "davinci", "live-"];
    ids = ids.filter((id) => !skip.some((s) => id.toLowerCase().includes(s)));
  }
  return ids.sort();
}

// MARK: - Pixie Tools (Windows)

interface ToolDef {
  name: string;
  description: string;
  parameters: Record<string, unknown>;
}

const PIXIE_TOOLS: ToolDef[] = [
  {
    name: "pixie_quick_timer",
    description:
      "Manage multiple concurrent countdown timers on Dots Companion (up to 6). Use action=start to add a new timer alongside existing ones, list to inspect active timers, or pause/resume/cancel (optionally targeting a specific timer by label or all=true).",
    parameters: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["start", "pause", "resume", "cancel", "list"] },
        seconds: { type: "integer", description: "Duration in seconds (5..86400)" },
        label: { type: "string", description: "Optional short timer label (for start, or substring filter for pause/resume/cancel)" },
        all: { type: "boolean", description: "Optional true to pause/resume/cancel all active timers" },
      },
      required: ["action"],
    },
  },
  {
    name: "pixie_pomodoro",
    description: "Control the Pomodoro focus timer.",
    parameters: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["start", "pause", "resume", "stop", "skip"] },
        work_minutes: { type: "integer" },
        break_minutes: { type: "integer" },
      },
      required: ["action"],
    },
  },
  {
    name: "pixie_dnd",
    description: "Enable or disable Do Not Disturb mode on Dots Companion.",
    parameters: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["on", "off"] },
        minutes: { type: "integer", description: "Optional minutes (0 = until disabled)" },
      },
      required: ["action"],
    },
  },
  {
    name: "pixie_animate",
    description: "Play a 3D mascot emotion or animation.",
    parameters: {
      type: "object",
      properties: {
        effect: {
          type: "string",
          enum: ["wink", "confetti", "hearts", "party", "hop", "nod", "spin", "dance", "stretch", "sleep", "hug"],
        },
      },
      required: ["effect"],
    },
  },
  {
    name: "pixie_shelf_save",
    description: "Save a text note or URL into Dots Companion Pocket (Shelf).",
    parameters: {
      type: "object",
      properties: {
        text: { type: "string" },
        url: { type: "string" },
      },
    },
  },
  {
    name: "pixie_speak",
    description: "Speak a short phrase aloud via Dots Companion TTS.",
    parameters: {
      type: "object",
      properties: {
        text: { type: "string" },
      },
      required: ["text"],
    },
  },
];

function makeId(): string {
  return typeof crypto !== "undefined" && crypto.randomUUID
    ? crypto.randomUUID()
    : `ai-${Date.now()}-${Math.random().toString(16).slice(2)}`;
}

async function executePixieTool(
  name: string,
  args: Record<string, unknown>
): Promise<{ output: string; summary: string }> {
  const now = Date.now() / 1000;
  const exp = now + 20;

  switch (name) {
    case "pixie_quick_timer": {
      const action = String(args.action ?? "start").toLowerCase();
      if (action === "list" || action === "status") {
        let items: unknown[] = [];
        try {
          const raw = localStorage.getItem("dots.quickTimers.v1");
          const parsed = raw ? JSON.parse(raw) : [];
          if (Array.isArray(parsed)) items = parsed;
        } catch {
          items = [];
        }
        return {
          output: JSON.stringify({ ok: true, count: items.length, timers: items }),
          summary: `Таймеры: ${items.length}`,
        };
      }
      const seconds = Math.max(5, Math.min(86400, Number(args.seconds ?? 60) || 60));
      const label = typeof args.label === "string" ? args.label : undefined;
      const all = Boolean(args.all);
      await aiEmitCommands([
        {
          id: makeId(),
          kind: "timer",
          expiresAt: exp,
          timer: { action, seconds: action === "start" ? seconds : undefined, label, all },
        },
      ]);
      const desc =
        action === "start"
          ? `Таймер ${seconds >= 60 ? `${Math.round(seconds / 60)}м` : `${seconds}с`}${label ? ` (${label})` : ""}`
          : all && (action === "cancel" || action === "stop")
          ? "Все таймеры отменены"
          : `Таймер: ${action}`;
      return { output: JSON.stringify({ ok: true, action, seconds }), summary: desc };
    }
    case "pixie_pomodoro": {
      const action = String(args.action ?? "start").toLowerCase();
      await aiEmitCommands([
        {
          id: makeId(),
          kind: "pomodoro",
          expiresAt: exp,
          pomodoro: {
            action,
            workMinutes: typeof args.work_minutes === "number" ? args.work_minutes : undefined,
            breakMinutes: typeof args.break_minutes === "number" ? args.break_minutes : undefined,
          },
        },
      ]);
      return { output: JSON.stringify({ ok: true, action }), summary: `Помодоро (${action})` };
    }
    case "pixie_dnd": {
      const action = String(args.action ?? "on").toLowerCase();
      const minutes = typeof args.minutes === "number" ? args.minutes : undefined;
      await aiEmitCommands([{ id: makeId(), kind: "dnd", expiresAt: exp, dnd: { action, minutes } }]);
      return {
        output: JSON.stringify({ ok: true, action, minutes }),
        summary: action === "off" ? "Не беспокоить выкл" : minutes ? `Не беспокоить (${minutes}м)` : "Не беспокоить вкл",
      };
    }
    case "pixie_animate": {
      const effect = String(args.effect ?? "wink").toLowerCase();
      await aiEmitCommands([{ id: makeId(), kind: effect, expiresAt: exp }]);
      return { output: JSON.stringify({ ok: true, effect }), summary: `Эмоция: ${effect}` };
    }
    case "pixie_shelf_save": {
      const text = typeof args.text === "string" ? args.text : undefined;
      const url = typeof args.url === "string" ? args.url : undefined;
      await aiEmitCommands([{ id: makeId(), kind: "shelfAdd", expiresAt: exp, shelf: { text, url } }]);
      return { output: JSON.stringify({ ok: true }), summary: "Сохранено в Полку" };
    }
    case "pixie_speak": {
      const text = String(args.text ?? "").trim();
      if (text) {
        await aiEmitCommands([{ id: makeId(), kind: "speak", text, expiresAt: exp }]);
      }
      return { output: JSON.stringify({ ok: true }), summary: "Озвучено" };
    }
    default:
      return { output: JSON.stringify({ ok: false, error: "unknown tool" }), summary: name };
  }
}

export interface AIChatTurn {
  role: "user" | "assistant";
  text: string;
}

export interface AIImageInput {
  mimeType: string;
  base64Data: string;
  filename?: string;
}

export interface AIBrainReply {
  text: string;
  route: AIRouteBinding;
  toolSummaries: string[];
}

function normalizeHistory(raw?: AIChatTurn[]): AIChatTurn[] {
  if (!raw?.length) return [];
  const out: AIChatTurn[] = [];
  for (const item of raw.slice(-16)) {
    const text = item.text.trim();
    if (!text) continue;
    const clipped = text.slice(0, 4000);
    const role: "user" | "assistant" = item.role === "assistant" ? "assistant" : "user";
    if (!out.length && role === "assistant") continue;
    const prev = out[out.length - 1];
    if (prev && prev.role === role) {
      prev.text = `${prev.text}\n\n${clipped}`;
    } else {
      out.push({ role, text: clipped });
    }
  }
  return out;
}

async function executeTool(
  name: string,
  args: Record<string, unknown>,
  mcpExposure: AIMCPToolExposure | null,
  accessMode: AIComputerAccessMode
): Promise<{ output: string; summary: string }> {
  if (isPowerToolName(name)) {
    return executePowerTool(name, args, accessMode);
  }
  const isPixie = PIXIE_TOOLS.some((t) => t.name === name);
  if (!isPixie && mcpExposure) {
    const mcpRes = await executeMCPTool(name, args, mcpExposure);
    if (mcpRes) return mcpRes;
  }
  return executePixieTool(name, args);
}

export async function askAIBrain(params: {
  config: AIBrainConfig;
  externalKeys: Record<string, DetectedProviderKey>;
  prompt: string;
  role: AITaskRole;
  routeOverride?: AIRouteBinding | null;
  attachment?: AIFileAttachmentPayload | null;
  images?: AIImageInput[];
  history?: AIChatTurn[];
  enableTools?: boolean;
  systemPromptExtra?: string;
  onStatus?: (status: string) => void;
  onDelta?: (delta: string) => void;
  onStreamReset?: () => void;
}): Promise<AIBrainReply> {
  const route = params.routeOverride ?? resolvedRouteFor(params.config, params.role);
  const provider = route.provider;
  const meta = getProviderMeta(provider);
  const baseURL = effectiveBaseURL(params.config, provider);
  const { key: apiKey } = resolveProviderKey(params.config, params.externalKeys, provider);

  if (meta.requiresAPIKey && !apiKey) {
    throw new Error(`Не задан API-ключ для ${meta.title}. Открой Панель управления → Нейросети.`);
  }

  const accessMode: AIComputerAccessMode = params.config.computerAccessMode ?? "restricted";
  const maxSteps = maxToolStepsForMode(accessMode);

  let tools: ToolDef[] = params.enableTools === false ? [] : [...PIXIE_TOOLS];
  if (params.enableTools !== false && isFullComputerAccess(accessMode)) {
    tools = [...tools, ...POWER_TOOLS];
  }
  let mcpExposure: AIMCPToolExposure | null = null;
  if (params.enableTools !== false && !meta.isCLI) {
    mcpExposure = await buildMCPToolExposure(new Set(tools.map((t) => t.name)));
    if (mcpExposure.definitions.length > 0) {
      tools = [...tools, ...mcpExposure.definitions];
    }
  }

  const lang = getUiLanguage() === "en" ? "English" : "Russian";
  const sysParts = [
    "You are Pixie (Dots Companion), a concise, warm, capable desktop companion living on the user's desktop.",
    `Reply in ${lang} unless the user writes in another language. When writing in Russian, speak in the first-person feminine (e.g. проверила, создала, отметила). Keep answers crisp and directly readable (1-5 short lines unless detail is requested).`,
    `Current local time: ${new Date().toISOString()}.`,
  ];
  if (tools.length > 0) {
    sysParts.push(
      "Use available tools whenever the user asks to set timers, Pomodoro, Do Not Disturb, animations, save to Pocket, or speak aloud. Confirm briefly after executing a tool."
    );
    if (isFullComputerAccess(accessMode)) {
      sysParts.push(POWER_SYSTEM_PROMPT_FRAGMENT);
    }
  }
  if (mcpExposure?.systemPromptFragment) {
    sysParts.push(mcpExposure.systemPromptFragment);
  }
  if (params.config.customSystemPrompt.trim()) {
    sysParts.push(params.config.customSystemPrompt.trim());
  }
  if (params.systemPromptExtra?.trim()) {
    sysParts.push(params.systemPromptExtra.trim());
  }
  const systemPrompt = sysParts.join("\n");

  let userText = params.prompt;
  if (params.attachment?.extractedText) {
    userText += `\n\n[${params.attachment.filename}]\n${params.attachment.extractedText}`;
  }
  const history = normalizeHistory(params.history);

  const media: StreamMediaItem[] = [];
  if (
    params.attachment?.base64Data &&
    (params.attachment.mimeType.startsWith("image/") ||
      params.attachment.mimeType === "application/pdf")
  ) {
    media.push({
      mimeType: params.attachment.mimeType,
      base64Data: params.attachment.base64Data,
    });
  }
  if (params.images?.length) {
    for (const img of params.images) {
      if (img?.base64Data && img.mimeType.startsWith("image/")) {
        media.push({ mimeType: img.mimeType, base64Data: img.base64Data });
      }
    }
  }

  if (meta.isCLI) {
    const promptParts = [`SYSTEM INSTRUCTIONS:\n${systemPrompt}`];
    if (tools.length > 0) {
      const toolLines = tools.map((t) => `- ${t.name}: ${t.description}`).join("\n");
      promptParts.push(
        `If the user asks to perform one of these Dots Companion actions, append a JSON block at the very end wrapped in \`\`\`pixie-actions ... \`\`\` as an array of {"name":"...","arguments":{...}} objects:\n${toolLines}`
      );
    }
    if (history.length > 0) {
      const transcript = history
        .map((h) => `${h.role === "assistant" ? "Assistant" : "User"}: ${h.text}`)
        .join("\n");
      promptParts.push(`CONVERSATION HISTORY:\n${transcript}`);
    }
    promptParts.push(`USER REQUEST:\n${userText}`);
    const customPath = params.config.providers[provider]?.baseURL?.trim() || null;
    const firstImg = media.find((m) => m.mimeType.startsWith("image/"));
    const raw = await aiCliAsk({
      provider,
      model: route.model,
      prompt: promptParts.join("\n\n"),
      imageBase64: firstImg ? firstImg.base64Data : null,
      customPath,
    });
    if (!raw.trim()) throw new Error("Модель вернула пустой ответ.");
    const match = raw.match(/```pixie-actions\s*([\s\S]*?)```/);
    const toolSummaries: string[] = [];
    let cleaned = raw;
    if (match) {
      cleaned = raw.replace(match[0], "").trim();
      try {
        const items = JSON.parse(match[1].trim());
        if (Array.isArray(items)) {
          for (const item of items) {
            if (item?.name) {
              params.onStatus?.(`Выполняю: ${item.name}…`);
              const res = await executeTool(String(item.name), item.arguments ?? {}, mcpExposure, accessMode);
              toolSummaries.push(res.summary);
            }
          }
        }
      } catch {
        // ignore malformed action block
      }
    }
    return { text: cleaned || toolSummaries.join(" · "), route, toolSummaries };
  }

  const useStreaming = Boolean(params.onDelta && isTauriEnv());
  if (useStreaming) {
    const exec = (name: string, args: Record<string, unknown>) =>
      executeTool(name, args, mcpExposure, accessMode);
    const callbacks = {
      onStatus: params.onStatus,
      onDelta: params.onDelta,
      onStreamReset: params.onStreamReset,
    };
    if (provider === "openai") {
      const r = await streamOpenAIResponses({
        model: route.model,
        baseURL,
        apiKey: apiKey!,
        systemPrompt,
        history,
        userText,
        media,
        tools,
        executeTool: exec,
        callbacks,
        maxSteps,
      });
      return { ...r, route };
    }
    if (provider === "claude") {
      const r = await streamClaudeMessages({
        model: route.model,
        baseURL,
        apiKey: apiKey!,
        systemPrompt,
        history,
        userText,
        media,
        tools,
        executeTool: exec,
        callbacks,
        maxSteps,
      });
      return { ...r, route };
    }
    if (provider === "gemini") {
      const r = await streamGeminiGenerate({
        model: route.model,
        baseURL,
        apiKey: apiKey!,
        systemPrompt,
        history,
        userText,
        media,
        tools,
        executeTool: exec,
        callbacks,
        maxSteps,
      });
      return { ...r, route };
    }
    const r = await streamOpenAIChat({
      model: route.model,
      baseURL,
      apiKey,
      systemPrompt,
      history,
      userText,
      media,
      tools,
      executeTool: exec,
      callbacks,
      maxSteps,
    });
    return { ...r, route };
  }

  if (provider === "openai") {
    return runOpenAIResponses(route, baseURL, apiKey!, systemPrompt, history, userText, media, tools, mcpExposure, accessMode, maxSteps, params.onStatus);
  }
  if (provider === "claude") {
    return runClaudeMessages(route, baseURL, apiKey!, systemPrompt, history, userText, media, tools, mcpExposure, accessMode, maxSteps, params.onStatus);
  }
  if (provider === "gemini") {
    return runGeminiGenerate(route, baseURL, apiKey!, systemPrompt, history, userText, media, tools, mcpExposure, accessMode, maxSteps, params.onStatus);
  }
  return runOpenAIChat(route, baseURL, apiKey, systemPrompt, history, userText, media, tools, mcpExposure, accessMode, maxSteps, params.onStatus);
}

async function postJsonOrThrow(url: string, headers: Record<string, string>, payload: unknown): Promise<any> {
  const res = await aiHttpRequest({
    url,
    method: "POST",
    headers: { "Content-Type": "application/json", ...headers },
    body: JSON.stringify(payload),
  });
  if (res.status < 200 || res.status >= 300) {
    throw new Error(`HTTP ${res.status}: ${res.body.slice(0, 260)}`);
  }
  return JSON.parse(res.body);
}

async function runOpenAIResponses(
  route: AIRouteBinding,
  baseURL: string,
  apiKey: string,
  systemPrompt: string,
  history: AIChatTurn[],
  userText: string,
  media: StreamMediaItem[],
  tools: ToolDef[],
  mcpExposure: AIMCPToolExposure | null,
  accessMode: AIComputerAccessMode,
  maxSteps: number,
  onStatus?: (s: string) => void
): Promise<AIBrainReply> {
  const userParts: any[] = [{ type: "input_text", text: userText }];
  for (const img of media) {
    if (img.mimeType.startsWith("image/")) {
      userParts.push({ type: "input_image", image_url: `data:${img.mimeType};base64,${img.base64Data}` });
    }
  }
  let nextInput: any[] = [
    ...history.map((h) => ({ role: h.role, content: h.text })),
    { role: "user", content: userParts },
  ];
  let previousResponseId: string | undefined;
  const respTools = tools.map((t) => ({ type: "function", name: t.name, description: t.description, parameters: t.parameters }));
  const toolSummaries: string[] = [];

  for (let step = 0; step < maxSteps; step++) {
    const body: any = { model: route.model, instructions: systemPrompt, input: nextInput };
    if (previousResponseId) body.previous_response_id = previousResponseId;
    if (respTools.length) body.tools = respTools;

    const json = await postJsonOrThrow(`${baseURL}/responses`, { Authorization: `Bearer ${apiKey}` }, body);
    previousResponseId = json.id;
    const output: any[] = json.output ?? [];
    const fnCalls = output.filter((x) => x.type === "function_call");
    const texts: string[] = [];
    for (const item of output) {
      if (item.type === "message") {
        for (const p of item.content ?? []) {
          if (typeof p.text === "string" && p.text) texts.push(p.text);
        }
      }
    }
    if (!fnCalls.length || step === maxSteps - 1) {
      const final = texts.join("\n").trim() || toolSummaries.join(" · ");
      if (!final) throw new Error("Модель вернула пустой ответ.");
      return { text: final, route, toolSummaries };
    }
    const callOutputs: any[] = [];
    for (const fc of fnCalls) {
      let args: Record<string, unknown> = {};
      try {
        args = JSON.parse(fc.arguments || "{}");
      } catch {
        args = {};
      }
      onStatus?.(`Выполняю: ${fc.name}…`);
      const res = await executeTool(fc.name, args, mcpExposure, accessMode);
      toolSummaries.push(res.summary);
      callOutputs.push({ type: "function_call_output", call_id: fc.call_id, output: res.output });
    }
    nextInput = callOutputs;
  }
  throw new Error("Модель вернула пустой ответ.");
}

async function runOpenAIChat(
  route: AIRouteBinding,
  baseURL: string,
  apiKey: string | null,
  systemPrompt: string,
  history: AIChatTurn[],
  userText: string,
  media: StreamMediaItem[],
  tools: ToolDef[],
  mcpExposure: AIMCPToolExposure | null,
  accessMode: AIComputerAccessMode,
  maxSteps: number,
  onStatus?: (s: string) => void
): Promise<AIBrainReply> {
  const imageItems = media.filter((m) => m.mimeType.startsWith("image/"));
  const userContent =
    imageItems.length > 0
      ? [
          { type: "text", text: userText },
          ...imageItems.map((img) => ({
            type: "image_url",
            image_url: { url: `data:${img.mimeType};base64,${img.base64Data}` },
          })),
        ]
      : userText;

  const messages: any[] = [
    { role: "system", content: systemPrompt },
    ...history.map((h) => ({ role: h.role, content: h.text })),
    { role: "user", content: userContent },
  ];
  const openAITools = tools.map((t) => ({
    type: "function",
    function: { name: t.name, description: t.description, parameters: t.parameters },
  }));
  const headers: Record<string, string> = {};
  if (apiKey) headers.Authorization = `Bearer ${apiKey}`;
  const toolSummaries: string[] = [];

  for (let step = 0; step < maxSteps; step++) {
    const body: any = { model: route.model, messages };
    if (openAITools.length) {
      body.tools = openAITools;
      body.tool_choice = "auto";
    }
    const json = await postJsonOrThrow(`${baseURL}/chat/completions`, headers, body);
    const msg = json.choices?.[0]?.message;
    if (!msg) throw new Error("Некорректный ответ API.");
    const text = typeof msg.content === "string" ? msg.content : "";
    const calls: any[] = msg.tool_calls ?? [];
    if (!calls.length || step === maxSteps - 1) {
      const final = text.trim() || toolSummaries.join(" · ");
      if (!final) throw new Error("Модель вернула пустой ответ.");
      return { text: final, route, toolSummaries };
    }
    messages.push(msg);
    for (const tc of calls) {
      let args: Record<string, unknown> = {};
      try {
        args = JSON.parse(tc.function?.arguments || "{}");
      } catch {
        args = {};
      }
      const name = tc.function?.name || "";
      onStatus?.(`Выполняю: ${name}…`);
      const res = await executeTool(name, args, mcpExposure, accessMode);
      toolSummaries.push(res.summary);
      messages.push({ role: "tool", tool_call_id: tc.id, content: res.output });
    }
  }
  throw new Error("Модель вернула пустой ответ.");
}

async function runClaudeMessages(
  route: AIRouteBinding,
  baseURL: string,
  apiKey: string,
  systemPrompt: string,
  history: AIChatTurn[],
  userText: string,
  media: StreamMediaItem[],
  tools: ToolDef[],
  mcpExposure: AIMCPToolExposure | null,
  accessMode: AIComputerAccessMode,
  maxSteps: number,
  onStatus?: (s: string) => void
): Promise<AIBrainReply> {
  const userBlocks: any[] = [];
  for (const img of media) {
    if (img.mimeType.startsWith("image/")) {
      userBlocks.push({
        type: "image",
        source: { type: "base64", media_type: img.mimeType, data: img.base64Data },
      });
    }
  }
  userBlocks.push({ type: "text", text: userText });
  const messages: any[] = history.map((h) => ({ role: h.role, content: [{ type: "text", text: h.text }] }));
  if (messages.length > 0 && messages[messages.length - 1].role === "user") {
    messages[messages.length - 1].content.push(...userBlocks);
  } else {
    messages.push({ role: "user", content: userBlocks });
  }
  const claudeTools = tools.map((t) => ({ name: t.name, description: t.description, input_schema: t.parameters }));
  const headers = { "x-api-key": apiKey, "anthropic-version": "2023-06-01" };
  const toolSummaries: string[] = [];

  for (let step = 0; step < maxSteps; step++) {
    const body: any = { model: route.model, max_tokens: 1200, system: systemPrompt, messages };
    if (claudeTools.length) body.tools = claudeTools;
    const json = await postJsonOrThrow(`${baseURL}/messages`, headers, body);
    const blocks: any[] = json.content ?? [];
    const textParts = blocks.filter((b) => b.type === "text").map((b) => b.text);
    const toolUses = blocks.filter((b) => b.type === "tool_use");
    if (!toolUses.length || step === maxSteps - 1) {
      const final = textParts.join("\n").trim() || toolSummaries.join(" · ");
      if (!final) throw new Error("Модель вернула пустой ответ.");
      return { text: final, route, toolSummaries };
    }
    messages.push({ role: "assistant", content: blocks });
    const results: any[] = [];
    for (const tu of toolUses) {
      onStatus?.(`Выполняю: ${tu.name}…`);
      const res = await executeTool(tu.name, tu.input ?? {}, mcpExposure, accessMode);
      toolSummaries.push(res.summary);
      results.push({ type: "tool_result", tool_use_id: tu.id, content: res.output });
    }
    messages.push({ role: "user", content: results });
  }
  throw new Error("Модель вернула пустой ответ.");
}

async function runGeminiGenerate(
  route: AIRouteBinding,
  baseURL: string,
  apiKey: string,
  systemPrompt: string,
  history: AIChatTurn[],
  userText: string,
  media: StreamMediaItem[],
  tools: ToolDef[],
  mcpExposure: AIMCPToolExposure | null,
  accessMode: AIComputerAccessMode,
  maxSteps: number,
  onStatus?: (s: string) => void
): Promise<AIBrainReply> {
  const userParts: any[] = [];
  for (const item of media) {
    if (item.mimeType.startsWith("image/") || item.mimeType === "application/pdf") {
      userParts.push({ inlineData: { mimeType: item.mimeType, data: item.base64Data } });
    }
  }
  userParts.push({ text: userText });
  const contents: any[] = history.map((h) => ({
    role: h.role === "assistant" ? "model" : "user",
    parts: [{ text: h.text }],
  }));
  if (contents.length > 0 && contents[contents.length - 1].role === "user") {
    contents[contents.length - 1].parts.push(...userParts);
  } else {
    contents.push({ role: "user", parts: userParts });
  }
  const url = `${baseURL}/models/${encodeURIComponent(route.model)}:generateContent?key=${encodeURIComponent(apiKey)}`;
  const geminiDecls = tools.map((t) => {
    const sanitized = sanitizeSchemaForGemini(t.parameters);
    const decl: Record<string, unknown> = { name: t.name, description: t.description };
    if (sanitized.properties) decl.parameters = sanitized;
    return decl;
  });
  const toolSummaries: string[] = [];

  for (let step = 0; step < maxSteps; step++) {
    const body: any = {
      systemInstruction: { parts: [{ text: systemPrompt }] },
      contents,
    };
    if (geminiDecls.length) body.tools = [{ functionDeclarations: geminiDecls }];
    const json = await postJsonOrThrow(url, {}, body);
    const parts: any[] = json.candidates?.[0]?.content?.parts ?? [];
    const textParts = parts.filter((p) => typeof p.text === "string").map((p) => p.text);
    const fnCalls = parts.filter((p) => p.functionCall).map((p) => p.functionCall);
    if (!fnCalls.length || step === maxSteps - 1) {
      const final = textParts.join("\n").trim() || toolSummaries.join(" · ");
      if (!final) throw new Error("Модель вернула пустой ответ.");
      return { text: final, route, toolSummaries };
    }
    contents.push({ role: "model", parts });
    const responseParts: any[] = [];
    for (const fc of fnCalls) {
      onStatus?.(`Выполняю: ${fc.name}…`);
      const res = await executeTool(fc.name, fc.args ?? {}, mcpExposure, accessMode);
      toolSummaries.push(res.summary);
      responseParts.push({ functionResponse: { name: fc.name, response: { result: res.output } } });
    }
    contents.push({ role: "user", parts: responseParts });
  }
  throw new Error("Модель вернула пустой ответ.");
}

// MARK: - Cloud Audio Transcription (OpenAI / DeepSeek ASR)

export async function transcribeBlobWithCloud(params: {
  blob: Blob;
  config: AIBrainConfig;
  externalKeys: Record<string, DetectedProviderKey>;
}): Promise<string> {
  const provider: AIProviderKind = params.config.sttProvider === "deepseek" ? "deepseek" : "openai";
  const { key } = resolveProviderKey(params.config, params.externalKeys, provider);
  if (!key) {
    throw new Error(`Не задан API-ключ для ${getProviderMeta(provider).title} (распознавание речи).`);
  }
  const base = effectiveBaseURL(params.config, provider);
  const buf = await params.blob.arrayBuffer();
  const bytes = new Uint8Array(buf);
  let binary = "";
  for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
  const b64 = btoa(binary);
  const res = await aiHttpTranscribe({
    url: `${base}/audio/transcriptions`,
    apiKey: key,
    model: provider === "deepseek" ? "deepseek-asr" : "gpt-4o-mini-transcribe",
    language: params.config.sttLocale.slice(0, 2),
    audioBase64: b64,
    filename: "voice.webm",
  });
  if (res.status < 200 || res.status >= 300) {
    throw new Error(`HTTP ${res.status}: ${res.body.slice(0, 220)}`);
  }
  try {
    const json = JSON.parse(res.body);
    return String(json.text ?? "").trim();
  } catch {
    return res.body.trim();
  }
}
