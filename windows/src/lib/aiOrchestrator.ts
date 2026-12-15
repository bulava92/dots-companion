import {
  AI_PROVIDERS,
  askAIBrain,
  availableModelsFor,
  getProviderMeta,
  resolvedRouteFor,
  resolveProviderKey,
  type AIBrainConfig,
  type AIBrainReply,
  type AIChatTurn,
  type AIImageInput,
  type AIProviderKind,
  type AIRouteBinding,
} from "./aiBrain";
import type { AIFileAttachmentPayload, DetectedProviderKey } from "./tauri";
import { t } from "./i18n";

export type AIOrchestratorStepStatus = "queued" | "running" | "done" | "failed";

export interface AIOrchestratorStep {
  id: string;
  role: string;
  targetRequested: string;
  route: AIRouteBinding;
  routeLabel: string;
  status: AIOrchestratorStepStatus;
  output: string;
  error?: string;
  durationMs?: number;
}

export interface AIOrchestratorResult {
  reply: AIBrainReply;
  planSummary: string;
  steps: AIOrchestratorStep[];
  orchestratorRoute: AIRouteBinding;
}

interface WorkerCatalogEntry {
  alias: string;
  route: AIRouteBinding;
  capabilities: string;
  supportsVision: boolean;
}

function supportsVision(provider: AIProviderKind, model: string): boolean {
  const m = model.toLowerCase();
  if (
    provider === "gemini" ||
    provider === "openai" ||
    provider === "claude" ||
    provider === "agy_cli" ||
    provider === "codex_cli" ||
    provider === "claude_cli"
  ) {
    return true;
  }
  return m.includes("vision") || m.includes("vl") || m.includes("llava") || m.includes("pixtral");
}

function isProviderReady(
  config: AIBrainConfig,
  externalKeys: Record<string, DetectedProviderKey>,
  cliBinaries: Record<string, string>,
  provider: AIProviderKind
): boolean {
  const meta = getProviderMeta(provider);
  if (meta.isCLI) {
    return Boolean(config.providers[provider]?.baseURL?.trim() || cliBinaries[provider]);
  }
  return !meta.requiresAPIKey || Boolean(resolveProviderKey(config, externalKeys, provider).key);
}

function pickFastModel(models: string[], provider: AIProviderKind): string {
  const hints = ["flash", "lite", "mini", "luna", "haiku", "hydrogen"];
  const hit = models.find((id) => hints.some((h) => id.toLowerCase().includes(h)));
  return hit || getProviderMeta(provider).defaultFastModel;
}

function pickDeepModel(models: string[], provider: AIProviderKind): string {
  const hints = ["opus", "astra", "sol", "neon", "v4-pro", "pro", "sonnet", "reasoner"];
  const hit = models.find((id) => hints.some((h) => id.toLowerCase().includes(h)));
  return hit || getProviderMeta(provider).defaultDeepModel;
}

function describeCapabilities(
  provider: AIProviderKind,
  model: string,
  slotNote?: string
): { text: string; vision: boolean } {
  const m = model.toLowerCase();
  const vision = supportsVision(provider, model);
  const tags: string[] = [];

  if (["flash", "lite", "mini", "luna", "haiku", "hydrogen"].some((h) => m.includes(h))) {
    tags.push("fast & low-cost: translation, summaries, extraction, drafts");
  } else if (["opus", "astra", "sol", "neon", "v4-pro", "pro", "reasoner", "sonnet"].some((h) => m.includes(h))) {
    tags.push("strong reasoning, code, architecture, verification");
  } else {
    tags.push("general assistant");
  }

  if (provider === "codex_cli") tags.push("coding specialist CLI");
  else if (provider === "claude_cli") tags.push("Claude Code CLI");
  else if (provider === "agy_cli") tags.push("AGY CLI");
  if (vision) tags.push("supports images/PDF");
  if (slotNote) tags.push(slotNote);

  return { text: tags.join("; "), vision };
}

export function buildWorkerCatalog(
  config: AIBrainConfig,
  externalKeys: Record<string, DetectedProviderKey>,
  cliBinaries: Record<string, string>
) {
  const fastRoute = resolvedRouteFor(config, "quickAsk");
  const visionRoute = resolvedRouteFor(config, "vision");
  const deepRoute = resolvedRouteFor(config, "deep");

  const entries: WorkerCatalogEntry[] = [];
  const seen = new Set<string>();
  const rKey = (r: AIRouteBinding) => `${r.provider}::${r.model}`;

  const addSlot = (alias: string, route: AIRouteBinding, note: string) => {
    if (!isProviderReady(config, externalKeys, cliBinaries, route.provider)) return;
    const caps = describeCapabilities(route.provider, route.model, note);
    entries.push({ alias, route, capabilities: caps.text, supportsVision: caps.vision });
    seen.add(rKey(route));
  };

  addSlot("fast", fastRoute, "configured for quick/cheap tasks");
  addSlot("vision", visionRoute, "configured for images/PDF");
  addSlot("deep", deepRoute, "configured for deep reasoning/code");

  for (const meta of AI_PROVIDERS) {
    if (!isProviderReady(config, externalKeys, cliBinaries, meta.id)) continue;
    const models = availableModelsFor(config, meta.id);
    const picks: string[] = [];
    const f = pickFastModel(models, meta.id);
    if (f) picks.push(f);
    const d = pickDeepModel(models, meta.id);
    if (d && !picks.includes(d)) picks.push(d);
    if (picks.length === 0 && models[0]) picks.push(models[0]);

    for (const m of picks.slice(0, 2)) {
      const route: AIRouteBinding = { provider: meta.id, model: m };
      if (seen.has(rKey(route))) continue;
      seen.add(rKey(route));
      const caps = describeCapabilities(meta.id, m);
      entries.push({
        alias: `${meta.id}:${m}`,
        route,
        capabilities: caps.text,
        supportsVision: caps.vision,
      });
    }
  }

  const names: string[] = [];
  for (const e of entries) {
    const s = getProviderMeta(e.route.provider).shortName;
    if (!names.includes(s)) names.push(s);
  }
  const shortSummary = names.slice(0, 4).join(", ") || getProviderMeta(fastRoute.provider).shortName;

  const promptTable =
    entries.length > 0
      ? entries.map((e) => `- ${e.alias} -> ${e.route.provider}:${e.route.model} (${e.capabilities})`).join("\n")
      : `- fast -> ${fastRoute.provider}:${fastRoute.model}`;

  const matchExact = (raw: string): AIRouteBinding | null => {
    const idx = raw.indexOf(":");
    if (idx <= 0) return null;
    const pStr = raw.slice(0, idx).trim().toLowerCase();
    const mStr = raw.slice(idx + 1).trim();
    if (!mStr) return null;
    const found = AI_PROVIDERS.find(
      (p) => p.id.toLowerCase() === pStr || p.shortName.toLowerCase() === pStr
    );
    if (!found || !isProviderReady(config, externalKeys, cliBinaries, found.id)) return null;
    return { provider: found.id, model: mStr };
  };

  const resolve = (target: string, needsVision: boolean): AIRouteBinding => {
    const clean = (target || "").trim();
    const lower = clean.toLowerCase();
    if (needsVision) {
      const exact = matchExact(clean);
      if (exact && supportsVision(exact.provider, exact.model)) return exact;
      const vis = entries.find((e) => e.supportsVision);
      return vis ? vis.route : visionRoute;
    }
    if (!lower || lower === "fast" || lower === "quick" || lower === "cheap") return fastRoute;
    if (lower === "vision" || lower === "image" || lower === "pdf") return visionRoute;
    if (lower === "deep" || lower === "reasoning" || lower === "code" || lower === "strong") return deepRoute;

    const exact = matchExact(clean);
    if (exact) return exact;
    const byEntry = entries.find(
      (e) =>
        e.alias.toLowerCase() === lower ||
        `${e.route.provider}:${e.route.model}`.toLowerCase() === lower ||
        e.route.model.toLowerCase() === lower
    );
    return byEntry ? byEntry.route : fastRoute;
  };

  return { entries, shortSummary, promptTable, resolve };
}

interface PlanPayload {
  direct?: boolean;
  plan?: string;
  subtasks?: Array<{
    role?: string;
    target?: string;
    instruction?: string;
    input?: string;
    include_attachment?: boolean;
  }>;
}

function parsePlan(raw: string): PlanPayload | null {
  let candidate = raw.trim();
  const fenced = candidate.match(/```(?:json)?\s*([\s\S]*?)```/i);
  if (fenced) candidate = fenced[1].trim();
  const s = candidate.indexOf("{");
  const e = candidate.lastIndexOf("}");
  if (s >= 0 && e > s) candidate = candidate.slice(s, e + 1);
  try {
    return JSON.parse(candidate) as PlanPayload;
  } catch {
    return null;
  }
}

export async function runAIOrchestrator(params: {
  config: AIBrainConfig;
  externalKeys: Record<string, DetectedProviderKey>;
  cliBinaries: Record<string, string>;
  prompt: string;
  routeOverride?: AIRouteBinding | null;
  attachment?: AIFileAttachmentPayload | null;
  images?: AIImageInput[];
  history?: AIChatTurn[];
  enableTools?: boolean;
  onStatus?: (status: string) => void;
  onStepsUpdate?: (steps: AIOrchestratorStep[]) => void;
  onDelta?: (delta: string) => void;
  onStreamReset?: () => void;
}): Promise<AIOrchestratorResult> {
  const catalog = buildWorkerCatalog(params.config, params.externalKeys, params.cliBinaries);
  const orchestratorRoute = params.routeOverride ?? resolvedRouteFor(params.config, "deep");
  const orchMeta = getProviderMeta(orchestratorRoute.provider);

  params.onStatus?.(`${t("Оркестратор")} (${orchMeta.shortName}) ${t("планирует подзадачи…")}`);

  const plannerExtra = [
    "You are the Orchestrator for Dots Companion. Decide whether the user's request benefits from delegating 2 to 5 independent subtasks to the most suitable connected models, OR whether it is trivial/single-step and should be answered directly.",
    "",
    "Available worker targets:",
    catalog.promptTable,
    "",
    "Rules:",
    '- Pick the BEST-FIT target for each subtask (fast/cheap for translation, summaries, extraction; vision for images/PDF; deep/code for coding, math, architecture).',
    '- Never split trivial 1-step requests (timer, greeting, 1-line factual question) — return {"direct": true}.',
    "- Output ONLY compact JSON (no prose outside JSON):",
    '  {"direct": true}',
    "  OR",
    '  {"direct": false, "plan": "1-sentence plan", "subtasks": [{"role": "Short role", "target": "fast|vision|deep|provider:model", "instruction": "Clear self-contained task", "input": "Relevant text slice if any", "include_attachment": false}]}',
    "- Max 5 subtasks.",
  ].join("\n");

  const planReply = await askAIBrain({
    config: params.config,
    externalKeys: params.externalKeys,
    prompt: params.prompt,
    role: "deep",
    routeOverride: orchestratorRoute,
    attachment: params.attachment ?? null,
    images: params.images,
    history: params.history,
    enableTools: false,
    systemPromptExtra: plannerExtra,
  });

  const plan = parsePlan(planReply.text);
  if (!plan || plan.direct === true || !Array.isArray(plan.subtasks) || plan.subtasks.length === 0) {
    params.onStatus?.(`${orchMeta.shortName} ${t("отвечает напрямую…")}`);
    const directReply = await askAIBrain({
      config: params.config,
      externalKeys: params.externalKeys,
      prompt: params.prompt,
      role: "deep",
      routeOverride: orchestratorRoute,
      attachment: params.attachment ?? null,
      images: params.images,
      history: params.history,
      enableTools: params.enableTools,
      onStatus: params.onStatus,
      onDelta: params.onDelta,
      onStreamReset: params.onStreamReset,
    });
    return {
      reply: directReply,
      planSummary: t("Задача решена напрямую без делегирования"),
      steps: [],
      orchestratorRoute,
    };
  }

  const hasMedia = Boolean(params.attachment || (params.images && params.images.length > 0));
  const bounded = plan.subtasks.slice(0, 5);
  const steps: AIOrchestratorStep[] = bounded.map((st, idx) => {
    const reqTarget = st.target || "fast";
    const needsVis = Boolean(st.include_attachment && hasMedia);
    const route = catalog.resolve(reqTarget, needsVis);
    return {
      id: `worker-${Date.now()}-${idx}`,
      role: st.role?.trim() || `${t("Воркер")} ${idx + 1}`,
      targetRequested: reqTarget,
      route,
      routeLabel: `${getProviderMeta(route.provider).shortName} · ${route.model}`,
      status: "running",
      output: "",
    };
  });
  params.onStepsUpdate?.([...steps]);

  const total = steps.length;
  let done = 0;
  params.onStatus?.(`${t("Воркеры")}: 0/${total}…`);

  await Promise.all(
    bounded.map(async (st, idx) => {
      const step = steps[idx];
      const t0 = performance.now();
      let workerPrompt = (st.instruction || "").trim();
      if (st.input?.trim()) workerPrompt += `\n\nINPUT:\n${st.input.trim()}`;
      if (!workerPrompt) workerPrompt = params.prompt;
      try {
        const res = await askAIBrain({
          config: params.config,
          externalKeys: params.externalKeys,
          prompt: workerPrompt,
          role: "quickAsk",
          routeOverride: step.route,
          attachment: st.include_attachment ? (params.attachment ?? null) : null,
          images: st.include_attachment ? params.images : undefined,
          enableTools: false,
          systemPromptExtra: `You are a focused specialist worker assigned the role '${step.role}'. Return only the crisp, accurate result for your subtask without filler.`,
        });
        steps[idx] = { ...step, status: "done", output: res.text, durationMs: Math.round(performance.now() - t0) };
      } catch (err) {
        steps[idx] = {
          ...step,
          status: "failed",
          error: err instanceof Error ? err.message : String(err),
          durationMs: Math.round(performance.now() - t0),
        };
      }
      done += 1;
      params.onStepsUpdate?.([...steps]);
      params.onStatus?.(`${t("Воркеры")}: ${done}/${total}…`);
    })
  );

  params.onStatus?.(`${t("Оркестратор")} (${orchMeta.shortName}) ${t("собирает итог…")}`);

  const bundle = steps
    .map((st, i) =>
      st.status === "done"
        ? `### Subtask ${i + 1}: ${st.role} [${st.routeLabel}]\n${st.output}`
        : `### Subtask ${i + 1}: ${st.role} [${st.routeLabel}] — FAILED: ${st.error || "error"}`
    )
    .join("\n\n");

  const synthesisPrompt = [
    "ORIGINAL USER REQUEST:",
    params.prompt,
    "",
    "WORKER RESULTS:",
    bundle,
    "",
    "Synthesize a single, crisp, high-quality final answer for the user in their language. Verify and reconcile worker outputs (fill gaps if any worker failed). Use Dots Companion tools if the user asked for actions.",
  ].join("\n");

  const finalReply = await askAIBrain({
    config: params.config,
    externalKeys: params.externalKeys,
    prompt: synthesisPrompt,
    role: "deep",
    routeOverride: orchestratorRoute,
    attachment: null,
    history: params.history,
    enableTools: params.enableTools,
    onStatus: params.onStatus,
    onDelta: params.onDelta,
    onStreamReset: params.onStreamReset,
  });

  return {
    reply: finalReply,
    planSummary: plan.plan?.trim() || "",
    steps: [...steps],
    orchestratorRoute,
  };
}
