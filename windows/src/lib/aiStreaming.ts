import { aiHttpStream, listenAiStreamChunk } from "./tauri";
import { sanitizeSchemaForGemini } from "./aiMcp";

export interface StreamToolDef {
  name: string;
  description: string;
  parameters: Record<string, unknown>;
}

export interface StreamMediaItem {
  mimeType: string;
  base64Data: string;
}

export interface StreamChatTurn {
  role: "user" | "assistant";
  text: string;
}

export interface StreamReply {
  text: string;
  toolSummaries: string[];
}

export type StreamToolExecutor = (
  name: string,
  args: Record<string, unknown>
) => Promise<{ output: string; summary: string }>;

export interface StreamCallbacks {
  onStatus?: (s: string) => void;
  onDelta?: (delta: string) => void;
  onStreamReset?: () => void;
}

function makeReqId(): string {
  return typeof crypto !== "undefined" && crypto.randomUUID
    ? crypto.randomUUID()
    : `stream-${Date.now()}-${Math.random().toString(16).slice(2)}`;
}

async function runSseRequest(params: {
  url: string;
  headers: Record<string, string>;
  payload: unknown;
  onEvent: (eventName: string, data: string) => void;
}): Promise<{ fallbackJson: any | null }> {
  const requestId = makeReqId();
  let pendingLine = "";
  let currentEvent = "";
  let dataLines: string[] = [];
  let sawSseData = false;
  let rawBody = "";
  let streamError: string | null = null;

  const dispatchIfPending = () => {
    if (dataLines.length === 0) return;
    const joined = dataLines.join("\n");
    const ev = currentEvent;
    currentEvent = "";
    dataLines = [];
    try {
      params.onEvent(ev, joined);
    } catch (err) {
      streamError = err instanceof Error ? err.message : String(err);
    }
  };

  const processLine = (rawLine: string) => {
    const line = rawLine.endsWith("\r") ? rawLine.slice(0, -1) : rawLine;
    if (!sawSseData && rawBody.length < 512_000) {
      rawBody += `${line}\n`;
    }
    if (line === "") {
      dispatchIfPending();
      return;
    }
    if (line.startsWith(":")) {
      return;
    }
    if (line.startsWith("event:")) {
      currentEvent = line.slice(6).trim();
      return;
    }
    if (line.startsWith("data:")) {
      sawSseData = true;
      const val = line.slice(5);
      dataLines.push(val.startsWith(" ") ? val.slice(1) : val);
      return;
    }
  };

  const feedText = (chunkText: string) => {
    const combined = pendingLine + chunkText;
    const lines = combined.split("\n");
    pendingLine = lines.pop() ?? "";
    for (const ln of lines) {
      processLine(ln);
    }
  };

  let settled = false;
  let resolveDone!: () => void;
  let rejectDone!: (err: Error) => void;
  const donePromise = new Promise<void>((resolve, reject) => {
    resolveDone = resolve;
    rejectDone = reject;
  });

  const unlisten = await listenAiStreamChunk((chunk) => {
    if (chunk.requestId !== requestId || settled) return;
    if (chunk.data) {
      feedText(chunk.data);
    }
    if (chunk.done) {
      if (pendingLine) {
        processLine(pendingLine);
        pendingLine = "";
      }
      dispatchIfPending();
      settled = true;
      if (chunk.error) {
        rejectDone(new Error(chunk.error));
      } else if (streamError) {
        rejectDone(new Error(streamError));
      } else {
        resolveDone();
      }
    }
  });

  try {
    await aiHttpStream({
      requestId,
      url: params.url,
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Accept: "text/event-stream",
        ...params.headers,
      },
      body: JSON.stringify(params.payload),
    });
    await donePromise;
  } finally {
    unlisten();
  }

  if (!sawSseData) {
    const trimmed = rawBody.trim();
    if (trimmed.startsWith("{") || trimmed.startsWith("[")) {
      try {
        return { fallbackJson: JSON.parse(trimmed) };
      } catch {
        // ignore invalid json
      }
    }
  }
  return { fallbackJson: null };
}

// MARK: - 1. OpenAI Responses API (/v1/responses)

export async function streamOpenAIResponses(params: {
  model: string;
  baseURL: string;
  apiKey: string;
  systemPrompt: string;
  history: StreamChatTurn[];
  userText: string;
  media: StreamMediaItem[];
  tools: StreamToolDef[];
  executeTool: StreamToolExecutor;
  callbacks: StreamCallbacks;
  maxSteps?: number;
}): Promise<StreamReply> {
  const userParts: any[] = [{ type: "input_text", text: params.userText }];
  for (const img of params.media) {
    if (img.mimeType.startsWith("image/")) {
      userParts.push({
        type: "input_image",
        image_url: `data:${img.mimeType};base64,${img.base64Data}`,
      });
    }
  }

  let nextInput: any[] = [
    ...params.history.map((h) => ({ role: h.role, content: h.text })),
    { role: "user", content: userParts },
  ];
  let previousResponseId: string | undefined;
  const respTools = params.tools.map((t) => ({
    type: "function",
    name: t.name,
    description: t.description,
    parameters: t.parameters,
  }));
  const toolSummaries: string[] = [];

  const maxSteps = params.maxSteps ?? 8;
  for (let step = 0; step < maxSteps; step++) {
    const body: any = {
      model: params.model,
      instructions: params.systemPrompt,
      input: nextInput,
      stream: true,
    };
    if (previousResponseId) body.previous_response_id = previousResponseId;
    if (respTools.length) body.tools = respTools;

    let stepText = "";
    let responseId = previousResponseId;
    const fnCallMap = new Map<string, { call_id: string; name: string; arguments: string }>();
    const indexToKey = new Map<number, string>();
    let completedOutput: any[] | null = null;

    const { fallbackJson } = await runSseRequest({
      url: `${params.baseURL}/responses`,
      headers: { Authorization: `Bearer ${params.apiKey}` },
      payload: body,
      onEvent: (eventName, data) => {
        if (!data || data === "[DONE]") return;
        let payload: any;
        try {
          payload = JSON.parse(data);
        } catch {
          return;
        }
        const evType: string = payload.type || eventName || "";
        if (evType === "error" || evType === "response.failed") {
          const msg =
            payload.error?.message ||
            payload.response?.error?.message ||
            "OpenAI stream error";
          throw new Error(msg);
        }
        if (payload.response?.id) {
          responseId = payload.response.id;
        }
        if (evType === "response.output_text.delta" && typeof payload.delta === "string") {
          stepText += payload.delta;
          params.callbacks.onDelta?.(payload.delta);
          return;
        }
        if (evType === "response.output_item.added" && payload.item?.type === "function_call") {
          const item = payload.item;
          const key = String((item.id || item.call_id) ?? payload.output_index ?? fnCallMap.size);
          fnCallMap.set(key, {
            call_id: String(item.call_id || item.id || ""),
            name: String(item.name || ""),
            arguments: typeof item.arguments === "string" ? item.arguments : "",
          });
          if (typeof payload.output_index === "number") {
            indexToKey.set(payload.output_index, key);
          }
          return;
        }
        if (evType === "response.function_call_arguments.delta") {
          const key =
            (payload.item_id ? String(payload.item_id) : undefined) ??
            (typeof payload.output_index === "number" ? indexToKey.get(payload.output_index) : undefined);
          const entry = key ? fnCallMap.get(key) : undefined;
          if (entry && typeof payload.delta === "string") {
            entry.arguments += payload.delta;
          }
          return;
        }
        if (evType === "response.function_call_arguments.done") {
          const key =
            (payload.item_id ? String(payload.item_id) : undefined) ??
            (typeof payload.output_index === "number" ? indexToKey.get(payload.output_index) : undefined);
          const entry = key ? fnCallMap.get(key) : undefined;
          if (entry && typeof payload.arguments === "string") {
            entry.arguments = payload.arguments;
          }
          return;
        }
        if (evType === "response.output_item.done" && payload.item?.type === "function_call") {
          const item = payload.item;
          const key = String((item.id || item.call_id) ?? payload.output_index ?? fnCallMap.size);
          fnCallMap.set(key, {
            call_id: String(item.call_id || item.id || ""),
            name: String(item.name || ""),
            arguments: typeof item.arguments === "string" ? item.arguments : "",
          });
          return;
        }
        if (evType === "response.completed" && Array.isArray(payload.response?.output)) {
          completedOutput = payload.response.output;
        }
      },
    });

    if (fallbackJson) {
      responseId = fallbackJson.id || responseId;
      completedOutput = Array.isArray(fallbackJson.output) ? fallbackJson.output : null;
    }

    previousResponseId = responseId;

    let fnCalls = Array.from(fnCallMap.values()).filter((fc) => fc.name);
    if (completedOutput) {
      const outputFnCalls = completedOutput
        .filter((x) => x.type === "function_call")
        .map((x) => ({
          call_id: String(x.call_id || x.id || ""),
          name: String(x.name || ""),
          arguments: typeof x.arguments === "string" ? x.arguments : "{}",
        }));
      if (outputFnCalls.length > 0) {
        fnCalls = outputFnCalls;
      }
      if (!stepText) {
        const texts: string[] = [];
        for (const item of completedOutput) {
          if (item.type === "message") {
            for (const p of item.content ?? []) {
              if (typeof p.text === "string" && p.text) texts.push(p.text);
            }
          }
        }
        stepText = texts.join("\n");
        if (stepText) params.callbacks.onDelta?.(stepText);
      }
    }

    if (!fnCalls.length || step === maxSteps - 1) {
      const final = stepText.trim() || toolSummaries.join(" · ");
      if (!final) throw new Error("Модель вернула пустой ответ.");
      return { text: final, toolSummaries };
    }

    params.callbacks.onStreamReset?.();
    const callOutputs: any[] = [];
    for (const fc of fnCalls) {
      let args: Record<string, unknown> = {};
      try {
        args = JSON.parse(fc.arguments || "{}");
      } catch {
        args = {};
      }
      params.callbacks.onStatus?.(`Выполняю: ${fc.name}…`);
      const res = await params.executeTool(fc.name, args);
      toolSummaries.push(res.summary);
      callOutputs.push({ type: "function_call_output", call_id: fc.call_id, output: res.output });
    }
    nextInput = callOutputs;
  }

  throw new Error("Модель вернула пустой ответ.");
}

// MARK: - 2. OpenAI-compatible Chat Completions (DeepSeek / Custom / Ollama)

export async function streamOpenAIChat(params: {
  model: string;
  baseURL: string;
  apiKey: string | null;
  systemPrompt: string;
  history: StreamChatTurn[];
  userText: string;
  media: StreamMediaItem[];
  tools: StreamToolDef[];
  executeTool: StreamToolExecutor;
  callbacks: StreamCallbacks;
  maxSteps?: number;
}): Promise<StreamReply> {
  const imageItems = params.media.filter((m) => m.mimeType.startsWith("image/"));
  const userContent =
    imageItems.length > 0
      ? [
          { type: "text", text: params.userText },
          ...imageItems.map((img) => ({
            type: "image_url",
            image_url: { url: `data:${img.mimeType};base64,${img.base64Data}` },
          })),
        ]
      : params.userText;

  const messages: any[] = [
    { role: "system", content: params.systemPrompt },
    ...params.history.map((h) => ({ role: h.role, content: h.text })),
    { role: "user", content: userContent },
  ];
  const openAITools = params.tools.map((t) => ({
    type: "function",
    function: { name: t.name, description: t.description, parameters: t.parameters },
  }));
  const headers: Record<string, string> = {};
  if (params.apiKey) headers.Authorization = `Bearer ${params.apiKey}`;
  const toolSummaries: string[] = [];

  const maxSteps = params.maxSteps ?? 8;
  for (let step = 0; step < maxSteps; step++) {
    const body: any = { model: params.model, messages, stream: true };
    if (openAITools.length) {
      body.tools = openAITools;
      body.tool_choice = "auto";
    }

    let stepText = "";
    const toolMap = new Map<
      number,
      { id: string; type: "function"; function: { name: string; arguments: string } }
    >();

    const { fallbackJson } = await runSseRequest({
      url: `${params.baseURL}/chat/completions`,
      headers,
      payload: body,
      onEvent: (_eventName, data) => {
        if (!data || data === "[DONE]") return;
        let payload: any;
        try {
          payload = JSON.parse(data);
        } catch {
          return;
        }
        if (payload.error) {
          throw new Error(payload.error.message || JSON.stringify(payload.error));
        }
        const choice = payload.choices?.[0];
        const delta = choice?.delta;
        if (!delta) return;
        if (typeof delta.content === "string" && delta.content) {
          stepText += delta.content;
          params.callbacks.onDelta?.(delta.content);
        }
        if (Array.isArray(delta.tool_calls)) {
          for (const tc of delta.tool_calls) {
            const idx = typeof tc.index === "number" ? tc.index : toolMap.size;
            let entry = toolMap.get(idx);
            if (!entry) {
              entry = {
                id: typeof tc.id === "string" && tc.id ? tc.id : `call_${step}_${idx}`,
                type: "function",
                function: { name: "", arguments: "" },
              };
              toolMap.set(idx, entry);
            }
            if (typeof tc.id === "string" && tc.id) entry.id = tc.id;
            if (typeof tc.function?.name === "string") entry.function.name += tc.function.name;
            if (typeof tc.function?.arguments === "string") {
              entry.function.arguments += tc.function.arguments;
            }
          }
        }
      },
    });

    if (fallbackJson) {
      const msg = fallbackJson.choices?.[0]?.message;
      if (msg) {
        if (typeof msg.content === "string" && msg.content) {
          stepText = msg.content;
          params.callbacks.onDelta?.(stepText);
        }
        if (Array.isArray(msg.tool_calls)) {
          msg.tool_calls.forEach((tc: any, idx: number) => {
            toolMap.set(idx, {
              id: tc.id || `call_${step}_${idx}`,
              type: "function",
              function: {
                name: tc.function?.name || "",
                arguments: tc.function?.arguments || "{}",
              },
            });
          });
        }
      }
    }

    const calls = Array.from(toolMap.entries())
      .sort((a, b) => a[0] - b[0])
      .map(([, v]) => v)
      .filter((tc) => tc.function.name);

    if (!calls.length || step === maxSteps - 1) {
      const final = stepText.trim() || toolSummaries.join(" · ");
      if (!final) throw new Error("Модель вернула пустой ответ.");
      return { text: final, toolSummaries };
    }

    params.callbacks.onStreamReset?.();
    messages.push({ role: "assistant", content: stepText || null, tool_calls: calls });
    for (const tc of calls) {
      let args: Record<string, unknown> = {};
      try {
        args = JSON.parse(tc.function.arguments || "{}");
      } catch {
        args = {};
      }
      const name = tc.function.name;
      params.callbacks.onStatus?.(`Выполняю: ${name}…`);
      const res = await params.executeTool(name, args);
      toolSummaries.push(res.summary);
      messages.push({ role: "tool", tool_call_id: tc.id, content: res.output });
    }
  }

  throw new Error("Модель вернула пустой ответ.");
}

// MARK: - 3. Anthropic Claude Messages (/v1/messages)

export async function streamClaudeMessages(params: {
  model: string;
  baseURL: string;
  apiKey: string;
  systemPrompt: string;
  history: StreamChatTurn[];
  userText: string;
  media: StreamMediaItem[];
  tools: StreamToolDef[];
  executeTool: StreamToolExecutor;
  callbacks: StreamCallbacks;
  maxSteps?: number;
}): Promise<StreamReply> {
  const userBlocks: any[] = [];
  for (const img of params.media) {
    if (img.mimeType.startsWith("image/")) {
      userBlocks.push({
        type: "image",
        source: { type: "base64", media_type: img.mimeType, data: img.base64Data },
      });
    }
  }
  userBlocks.push({ type: "text", text: params.userText });

  const messages: any[] = params.history.map((h) => ({
    role: h.role,
    content: [{ type: "text", text: h.text }],
  }));
  if (messages.length > 0 && messages[messages.length - 1].role === "user") {
    messages[messages.length - 1].content.push(...userBlocks);
  } else {
    messages.push({ role: "user", content: userBlocks });
  }

  const claudeTools = params.tools.map((t) => ({
    name: t.name,
    description: t.description,
    input_schema: t.parameters,
  }));
  const headers = { "x-api-key": params.apiKey, "anthropic-version": "2023-06-01" };
  const toolSummaries: string[] = [];

  const maxSteps = params.maxSteps ?? 8;
  for (let step = 0; step < maxSteps; step++) {
    const body: any = {
      model: params.model,
      max_tokens: 1200,
      system: params.systemPrompt,
      messages,
      stream: true,
    };
    if (claudeTools.length) body.tools = claudeTools;

    let stepText = "";
    type BlockAcc =
      | { type: "text"; text: string }
      | { type: "tool_use"; id: string; name: string; inputJson: string; input: Record<string, unknown> };
    const blockMap = new Map<number, BlockAcc>();

    const { fallbackJson } = await runSseRequest({
      url: `${params.baseURL}/messages`,
      headers,
      payload: body,
      onEvent: (eventName, data) => {
        if (!data || data === "[DONE]") return;
        let payload: any;
        try {
          payload = JSON.parse(data);
        } catch {
          return;
        }
        const evType: string = payload.type || eventName || "";
        if (evType === "error") {
          throw new Error(payload.error?.message || "Claude stream error");
        }
        if (evType === "content_block_start") {
          const idx = typeof payload.index === "number" ? payload.index : blockMap.size;
          const cb = payload.content_block;
          if (cb?.type === "text") {
            const initial = typeof cb.text === "string" ? cb.text : "";
            blockMap.set(idx, { type: "text", text: initial });
            if (initial) {
              stepText += initial;
              params.callbacks.onDelta?.(initial);
            }
          } else if (cb?.type === "tool_use") {
            blockMap.set(idx, {
              type: "tool_use",
              id: String(cb.id || `toolu_${step}_${idx}`),
              name: String(cb.name || ""),
              inputJson: "",
              input: cb.input && typeof cb.input === "object" ? cb.input : {},
            });
          }
          return;
        }
        if (evType === "content_block_delta") {
          const idx = typeof payload.index === "number" ? payload.index : 0;
          const delta = payload.delta;
          const acc = blockMap.get(idx);
          if (delta?.type === "text_delta" && typeof delta.text === "string") {
            if (acc && acc.type === "text") acc.text += delta.text;
            stepText += delta.text;
            params.callbacks.onDelta?.(delta.text);
          } else if (
            delta?.type === "input_json_delta" &&
            typeof delta.partial_json === "string" &&
            acc &&
            acc.type === "tool_use"
          ) {
            acc.inputJson += delta.partial_json;
          }
          return;
        }
        if (evType === "content_block_stop") {
          const idx = typeof payload.index === "number" ? payload.index : -1;
          const acc = blockMap.get(idx);
          if (acc && acc.type === "tool_use" && acc.inputJson.trim()) {
            try {
              acc.input = JSON.parse(acc.inputJson);
            } catch {
              acc.input = {};
            }
          }
        }
      },
    });

    if (fallbackJson && Array.isArray(fallbackJson.content)) {
      fallbackJson.content.forEach((b: any, idx: number) => {
        if (b.type === "text" && typeof b.text === "string") {
          blockMap.set(idx, { type: "text", text: b.text });
          stepText += b.text;
          params.callbacks.onDelta?.(b.text);
        } else if (b.type === "tool_use") {
          blockMap.set(idx, {
            type: "tool_use",
            id: b.id,
            name: b.name,
            inputJson: "",
            input: b.input ?? {},
          });
        }
      });
    }

    const ordered = Array.from(blockMap.entries())
      .sort((a, b) => a[0] - b[0])
      .map(([, v]) => v);
    const blocks = ordered.map((b) =>
      b.type === "tool_use"
        ? { type: "tool_use", id: b.id, name: b.name, input: b.input }
        : { type: "text", text: b.text }
    );
    const toolUses = ordered.filter(
      (b): b is Extract<BlockAcc, { type: "tool_use" }> => b.type === "tool_use" && Boolean(b.name)
    );

    if (!toolUses.length || step === maxSteps - 1) {
      const final = stepText.trim() || toolSummaries.join(" · ");
      if (!final) throw new Error("Модель вернула пустой ответ.");
      return { text: final, toolSummaries };
    }

    params.callbacks.onStreamReset?.();
    messages.push({ role: "assistant", content: blocks });
    const results: any[] = [];
    for (const tu of toolUses) {
      params.callbacks.onStatus?.(`Выполняю: ${tu.name}…`);
      const res = await params.executeTool(tu.name, tu.input ?? {});
      toolSummaries.push(res.summary);
      results.push({ type: "tool_result", tool_use_id: tu.id, content: res.output });
    }
    messages.push({ role: "user", content: results });
  }

  throw new Error("Модель вернула пустой ответ.");
}

// MARK: - 4. Google Gemini (:streamGenerateContent?alt=sse)

export async function streamGeminiGenerate(params: {
  model: string;
  baseURL: string;
  apiKey: string;
  systemPrompt: string;
  history: StreamChatTurn[];
  userText: string;
  media: StreamMediaItem[];
  tools: StreamToolDef[];
  executeTool: StreamToolExecutor;
  callbacks: StreamCallbacks;
  maxSteps?: number;
}): Promise<StreamReply> {
  const userParts: any[] = [];
  for (const m of params.media) {
    if (m.mimeType.startsWith("image/") || m.mimeType === "application/pdf") {
      userParts.push({ inlineData: { mimeType: m.mimeType, data: m.base64Data } });
    }
  }
  userParts.push({ text: params.userText });

  const contents: any[] = params.history.map((h) => ({
    role: h.role === "assistant" ? "model" : "user",
    parts: [{ text: h.text }],
  }));
  if (contents.length > 0 && contents[contents.length - 1].role === "user") {
    contents[contents.length - 1].parts.push(...userParts);
  } else {
    contents.push({ role: "user", parts: userParts });
  }

  const url = `${params.baseURL}/models/${encodeURIComponent(params.model)}:streamGenerateContent?alt=sse&key=${encodeURIComponent(params.apiKey)}`;
  const geminiDecls = params.tools.map((t) => {
    const sanitized = sanitizeSchemaForGemini(t.parameters);
    const decl: Record<string, unknown> = { name: t.name, description: t.description };
    if (sanitized.properties) decl.parameters = sanitized;
    return decl;
  });
  const toolSummaries: string[] = [];

  const maxSteps = params.maxSteps ?? 8;
  for (let step = 0; step < maxSteps; step++) {
    const body: any = {
      systemInstruction: { parts: [{ text: params.systemPrompt }] },
      contents,
    };
    if (geminiDecls.length) body.tools = [{ functionDeclarations: geminiDecls }];

    let stepText = "";
    const modelParts: any[] = [];
    const fnCalls: Array<{ name: string; args?: Record<string, unknown> }> = [];

    const ingestCandidateParts = (parts: any[]) => {
      for (const p of parts) {
        modelParts.push(p);
        if (typeof p.text === "string" && p.text && !p.thought) {
          stepText += p.text;
          params.callbacks.onDelta?.(p.text);
        }
        if (p.functionCall?.name) {
          fnCalls.push(p.functionCall);
        }
      }
    };

    const { fallbackJson } = await runSseRequest({
      url,
      headers: {},
      payload: body,
      onEvent: (_eventName, data) => {
        if (!data || data === "[DONE]") return;
        let payload: any;
        try {
          payload = JSON.parse(data);
        } catch {
          return;
        }
        if (payload.error) {
          throw new Error(payload.error.message || "Gemini stream error");
        }
        const parts: any[] = payload.candidates?.[0]?.content?.parts ?? [];
        ingestCandidateParts(parts);
      },
    });

    if (fallbackJson) {
      const items = Array.isArray(fallbackJson) ? fallbackJson : [fallbackJson];
      for (const item of items) {
        const parts: any[] = item?.candidates?.[0]?.content?.parts ?? [];
        ingestCandidateParts(parts);
      }
    }

    if (!fnCalls.length || step === maxSteps - 1) {
      const final = stepText.trim() || toolSummaries.join(" · ");
      if (!final) throw new Error("Модель вернула пустой ответ.");
      return { text: final, toolSummaries };
    }

    params.callbacks.onStreamReset?.();
    contents.push({ role: "model", parts: modelParts });
    const responseParts: any[] = [];
    for (const fc of fnCalls) {
      params.callbacks.onStatus?.(`Выполняю: ${fc.name}…`);
      const res = await params.executeTool(fc.name, fc.args ?? {});
      toolSummaries.push(res.summary);
      responseParts.push({ functionResponse: { name: fc.name, response: { result: res.output } } });
    }
    contents.push({ role: "user", parts: responseParts });
  }

  throw new Error("Модель вернула пустой ответ.");
}
