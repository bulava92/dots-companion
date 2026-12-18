import { invoke } from "@tauri-apps/api/core";
import { listen, UnlistenFn } from "@tauri-apps/api/event";
import type {
  AppSettings,
  BootstrapPayload,
  CardSnapshot,
  CursorTelemetry,
  DisplayedReceipt,
  HitRect,
  IncomingInboxItem,
  MascotLocalPos,
  PomodoroStateSnapshot,
} from "../types/companion";

export const isTauriEnv = (): boolean =>
  typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;

export async function getBootstrap(): Promise<BootstrapPayload> {
  return invoke<BootstrapPayload>("get_bootstrap");
}

export async function drainPendingCommands(): Promise<IncomingInboxItem[]> {
  if (!isTauriEnv()) return [];
  return invoke<IncomingInboxItem[]>("drain_pending_commands");
}

export async function updateSettings(settings: AppSettings): Promise<AppSettings> {
  return invoke<AppSettings>("update_settings", { settings });
}

export async function setHotkeyRecording(recording: boolean): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("set_hotkey_recording", { recording }).catch(() => {});
}

export async function setHitRects(rects: HitRect[]): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("set_hit_rects", { rects });
}

export async function beginDrag(): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("begin_drag");
}

export async function endDrag(): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("end_drag");
}

export async function setInputFocusable(focusable: boolean): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("set_input_focusable", { focusable });
}

export async function setMascotVisible(visible: boolean): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("set_mascot_visible", { visible });
}

export async function showContextMenu(): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("show_context_menu");
}

export async function openControlCenter(): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("open_control");
}

export async function openControlTab(tab: string): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("open_control_tab", { tab });
}

export async function openPetChat(): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("open_pet_chat");
}

export async function openChat(): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("open_chat");
}

export async function revealResultFile(filename: string): Promise<boolean> {
  if (!isTauriEnv()) return false;
  return invoke<boolean>("reveal_result_file", { filename });
}

export async function recordCardHistory(snapshot: CardSnapshot): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("record_card_history", { snapshot });
}

export async function writeDisplayedReceipt(receipt: DisplayedReceipt): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("write_displayed_receipt", { receipt });
}

export async function syncRuntimeStatus(payload: {
  pomodoroSnapshot: PomodoroStateSnapshot;
  pomodoroShortLabel: string;
  pomodoroFormatted: string;
  quickTimerActive: boolean;
  quickTimerFormatted: string;
  isWorking: boolean;
  workingStatus: string | null;
}): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("sync_runtime_status", payload);
}

export async function setAutostart(enabled: boolean): Promise<boolean> {
  if (!isTauriEnv()) return enabled;
  return invoke<boolean>("set_autostart", { enabled });
}

export async function readUserKv(key: string): Promise<string | null> {
  if (!isTauriEnv()) return null;
  try {
    return await invoke<string | null>("read_user_kv", { key });
  } catch {
    return null;
  }
}

export async function writeUserKv(key: string, value: string): Promise<void> {
  if (!isTauriEnv()) return;
  try {
    await invoke("write_user_kv", { key, value });
  } catch {
    // non-fatal
  }
}

export async function listDiskPets(): Promise<string[]> {
  if (!isTauriEnv()) return [];
  try {
    return await invoke<string[]>("list_disk_pets");
  } catch {
    return [];
  }
}

export async function startCleanMode(seconds = 30): Promise<boolean> {
  if (!isTauriEnv()) return false;
  try {
    return await invoke<boolean>("start_clean_mode", { seconds });
  } catch {
    return false;
  }
}

export async function triggerAction(action: Record<string, unknown>): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("trigger_action", { action });
}

export async function markSeenIds(ids: string[]): Promise<void> {
  if (!isTauriEnv() || ids.length === 0) return;
  await invoke("mark_seen_ids", { ids });
}

export function listenInboxCommands(
  handler: (items: IncomingInboxItem[]) => void
): Promise<UnlistenFn> {
  return listen<IncomingInboxItem[]>("companion://inbox-commands", (e) => handler(e.payload));
}

export function listenMascotPos(handler: (pos: MascotLocalPos) => void): Promise<UnlistenFn> {
  return listen<MascotLocalPos>("companion://mascot-pos", (e) => handler(e.payload));
}

export function listenCursor(handler: (c: CursorTelemetry) => void): Promise<UnlistenFn> {
  return listen<CursorTelemetry>("companion://cursor", (e) => handler(e.payload));
}

export function listenAction(
  handler: (action: Record<string, unknown>) => void
): Promise<UnlistenFn> {
  return listen<Record<string, unknown>>("companion://action", (e) => handler(e.payload));
}

export function listenSettingsUpdated(handler: () => void): Promise<UnlistenFn> {
  return listen("companion://settings-updated", () => handler());
}

export function listenSelectTab(handler: (tab: string) => void): Promise<UnlistenFn> {
  return listen<string>("companion://select-tab", (e) => handler(e.payload));
}

export function listenPomodoroUpdated(
  handler: (snap: PomodoroStateSnapshot) => void
): Promise<UnlistenFn> {
  return listen<PomodoroStateSnapshot>("companion://pomodoro-updated", (e) =>
    handler(e.payload)
  );
}

export async function openPetShelf(): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("open_pet_shelf");
}

export interface LanPeerInfo {
  peerId: string;
  name: string;
  platform: string;
  addr: string;
  port: number;
}

export interface LanLocalInfo {
  port: number;
  addrs: string[];
}

export async function lanStart(roomTag: string, peerId: string, displayName: string): Promise<LanLocalInfo | null> {
  if (!isTauriEnv()) return null;
  try {
    return await invoke<LanLocalInfo>("lan_start", { roomTag, peerId, displayName });
  } catch {
    return null;
  }
}

export async function lanStop(): Promise<void> {
  if (!isTauriEnv()) return;
  try {
    await invoke("lan_stop");
  } catch {
    // non-fatal
  }
}

export async function lanProbeCandidates(
  peerId: string,
  name: string,
  platform: string,
  addrs: string[],
  port: number
): Promise<void> {
  if (!isTauriEnv() || !peerId || port <= 0 || addrs.length === 0) return;
  try {
    await invoke("lan_probe_candidates", { peerId, name, platform, addrs, port });
  } catch {
    // non-fatal
  }
}

export async function lanPruneHinted(onlinePeerIds: string[]): Promise<void> {
  if (!isTauriEnv()) return;
  try {
    await invoke("lan_prune_hinted", { onlinePeerIds });
  } catch {
    // non-fatal
  }
}

export async function lanSend(toPeerId: string, envelopeJson: string): Promise<boolean> {
  if (!isTauriEnv()) return false;
  try {
    return await invoke<boolean>("lan_send", { toPeerId, envelopeJson });
  } catch {
    return false;
  }
}

export function listenLanPeers(handler: (peers: LanPeerInfo[]) => void): Promise<UnlistenFn> {
  return listen<LanPeerInfo[]>("petlink://lan-peers", (e) => handler(e.payload));
}

export function listenLanIncoming(handler: (envelopeJson: string) => void): Promise<UnlistenFn> {
  return listen<string>("petlink://lan-incoming", (e) => handler(e.payload));
}

export interface PreparedFilePayload {
  fileName: string;
  fileSize: number;
  base64: string;
  isDirectory: boolean;
}

export async function prepareFileForTransfer(
  path: string,
  maxBytes: number
): Promise<PreparedFilePayload> {
  return invoke<PreparedFilePayload>("prepare_file_for_transfer", { path, maxBytes });
}

export async function saveReceivedFile(
  fileName: string,
  base64: string,
  downloadDir?: string | null
): Promise<string | null> {
  if (!isTauriEnv()) return null;
  try {
    return await invoke<string>("save_received_file", {
      fileName,
      base64,
      downloadDir: downloadDir || null,
    });
  } catch {
    return null;
  }
}

export async function getDefaultDownloadDir(): Promise<string> {
  if (!isTauriEnv()) return "";
  try {
    return await invoke<string>("get_default_download_dir");
  } catch {
    return "";
  }
}

export async function pickDownloadFolder(initialDir?: string | null): Promise<string | null> {
  if (!isTauriEnv()) return null;
  try {
    return await invoke<string | null>("pick_download_folder", {
      initialDir: initialDir || null,
    });
  } catch {
    return null;
  }
}

export interface StreamOpenInfo {
  streamId: string;
  fileName: string;
  fileSize: number;
  isDirectory: boolean;
}

export async function streamOpenRead(path: string): Promise<StreamOpenInfo> {
  return invoke<StreamOpenInfo>("stream_open_read", { path });
}

export async function streamReadChunk(streamId: string, chunkSize: number): Promise<string | null> {
  return invoke<string | null>("stream_read_chunk", { streamId, chunkSize });
}

export async function streamCloseRead(streamId: string): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("stream_close_read", { streamId }).catch(() => {});
}

export async function streamOpenWrite(
  transferId: string,
  fileName: string,
  downloadDir?: string | null
): Promise<void> {
  await invoke("stream_open_write", {
    transferId,
    fileName,
    downloadDir: downloadDir || null,
  });
}

export async function streamWriteChunk(transferId: string, base64: string): Promise<number> {
  return invoke<number>("stream_write_chunk", { transferId, base64 });
}

export async function streamFinishWrite(transferId: string): Promise<string> {
  return invoke<string>("stream_finish_write", { transferId });
}

export async function openPathInExplorer(path: string, reveal: boolean): Promise<boolean> {
  if (!isTauriEnv()) return false;
  try {
    return await invoke<boolean>("open_path_in_explorer", { path, reveal });
  } catch {
    return false;
  }
}

export async function ocrImageBase64(base64: string): Promise<string | null> {
  if (!isTauriEnv()) return null;
  try {
    const res = await invoke<string | null>("ocr_image_base64", { base64 });
    return res && res.trim() ? res.trim() : null;
  } catch {
    return null;
  }
}

export interface SystemMicState {
  inUse: boolean;
  muted: boolean;
}

export async function toggleSystemMicMute(): Promise<boolean> {
  if (!isTauriEnv()) return false;
  try {
    return await invoke<boolean>("toggle_system_mic_mute");
  } catch {
    return false;
  }
}

export async function getSystemMicState(): Promise<SystemMicState> {
  if (!isTauriEnv()) return { inUse: false, muted: false };
  try {
    return await invoke<SystemMicState>("get_system_mic_state");
  } catch {
    return { inUse: false, muted: false };
  }
}

export async function getSystemMediaPlaying(): Promise<boolean> {
  if (!isTauriEnv()) return false;
  try {
    return await invoke<boolean>("get_system_media_playing");
  } catch {
    return false;
  }
}

export interface SystemHealthState {
  networkOnline: boolean;
  vpnActive: boolean;
}

export async function getSystemHealth(): Promise<SystemHealthState> {
  if (!isTauriEnv()) return { networkOnline: true, vpnActive: false };
  try {
    return await invoke<SystemHealthState>("get_system_health");
  } catch {
    return { networkOnline: true, vpnActive: false };
  }
}

export interface EdgeDockState {
  edge: "left" | "right" | "top" | "bottom" | null;
  tucked: boolean;
}

export async function setEdgeDockState(edge: EdgeDockState["edge"], tucked: boolean): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("set_edge_dock_state", { edge, tucked }).catch(() => {});
}

export async function setWindowAlwaysOnTop(pinned: boolean): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("set_window_always_on_top", { pinned }).catch(() => {});
}

export interface FilePreviewData {
  kind: "image" | "text" | "binary";
  mime: string;
  content: string | null;
  size: number;
  truncated: boolean;
}

export async function readFilePreview(path: string): Promise<FilePreviewData | null> {
  if (!isTauriEnv()) return null;
  try {
    return await invoke<FilePreviewData | null>("read_file_preview", { path });
  } catch {
    return null;
  }
}

export function listenEdgeState(handler: (st: EdgeDockState) => void): Promise<UnlistenFn> {
  return listen<EdgeDockState>("companion://edge-state", (e) => handler(e.payload));
}

// MARK: - AI Brain Tauri Commands

export interface AIAskLaunchPayload {
  mode: "plain" | "voice" | "clipboard" | "shelf";
  text?: string | null;
  sourceLabel?: string | null;
  shelfItemJson?: string | null;
}

export interface DetectedProviderKey {
  key: string;
  source: string;
}

export interface AIHttpResponse {
  status: number;
  body: string;
}

export interface AIStreamChunkEvent {
  requestId: string;
  data: string;
  done: boolean;
  error: string | null;
}

export interface AIFileAttachmentPayload {
  filename: string;
  mimeType: string;
  base64Data: string | null;
  extractedText: string | null;
}

export interface AIHooksStatus {
  scriptInstalled: boolean;
  scriptPath: string;
  claudeInstalled: boolean;
  codexInstalled: boolean;
  codexHasForeignNotify: boolean;
  universalCliSnippet: string;
}

export async function openAiAsk(payload: AIAskLaunchPayload): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("open_ai_ask", { payload });
}

export async function aiTakePendingAsk(): Promise<AIAskLaunchPayload | null> {
  if (!isTauriEnv()) return null;
  return invoke<AIAskLaunchPayload | null>("ai_take_pending_ask").catch(() => null);
}

export function listenAiAskOpen(handler: (payload: AIAskLaunchPayload) => void): Promise<UnlistenFn> {
  return listen<AIAskLaunchPayload>("ai-ask://open", (e) => handler(e.payload));
}

export async function aiReadConfig(): Promise<string | null> {
  if (!isTauriEnv()) return null;
  return invoke<string | null>("ai_read_config").catch(() => null);
}

export async function aiWriteConfig(jsonText: string): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("ai_write_config", { jsonText });
}

export async function aiDetectExternalKeys(): Promise<Record<string, DetectedProviderKey>> {
  if (!isTauriEnv()) return {};
  return invoke<Record<string, DetectedProviderKey>>("ai_detect_external_keys").catch(() => ({}));
}

export async function aiHttpRequest(params: {
  url: string;
  method: "GET" | "POST";
  headers: Record<string, string>;
  body?: string | null;
}): Promise<AIHttpResponse> {
  return invoke<AIHttpResponse>("ai_http_request", {
    url: params.url,
    method: params.method,
    headers: params.headers,
    body: params.body ?? null,
  });
}

export async function aiHttpStream(params: {
  requestId: string;
  url: string;
  method: "GET" | "POST";
  headers: Record<string, string>;
  body?: string | null;
}): Promise<void> {
  await invoke("ai_http_stream", {
    requestId: params.requestId,
    url: params.url,
    method: params.method,
    headers: params.headers,
    body: params.body ?? null,
  });
}

export function listenAiStreamChunk(
  handler: (chunk: AIStreamChunkEvent) => void
): Promise<UnlistenFn> {
  return listen<AIStreamChunkEvent>("ai://stream-chunk", (e) => handler(e.payload));
}

export async function aiHttpTranscribe(params: {
  url: string;
  apiKey: string;
  model: string;
  language: string;
  audioBase64: string;
  filename: string;
}): Promise<AIHttpResponse> {
  return invoke<AIHttpResponse>("ai_http_transcribe", {
    url: params.url,
    apiKey: params.apiKey,
    model: params.model,
    language: params.language,
    audioBase64: params.audioBase64,
    filename: params.filename,
  });
}

export async function aiReadClipboardText(): Promise<string | null> {
  if (!isTauriEnv()) return null;
  return invoke<string | null>("ai_read_clipboard_text").catch(() => null);
}

export async function aiReadClipboardImage(): Promise<string | null> {
  if (!isTauriEnv()) return null;
  return invoke<string | null>("ai_read_clipboard_image").catch(() => null);
}

export async function aiReadFileAttachment(path: string): Promise<AIFileAttachmentPayload | null> {
  if (!isTauriEnv()) return null;
  return invoke<AIFileAttachmentPayload | null>("ai_read_file_attachment", { path }).catch(() => null);
}

export async function aiEmitCommands(commands: unknown[]): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("ai_emit_commands", { commands });
}

export async function getFullscreenVideoActive(): Promise<boolean> {
  if (!isTauriEnv()) return false;
  return invoke<boolean>("get_fullscreen_video_active").catch(() => false);
}

export async function setFullscreenVideoHidden(hidden: boolean): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("set_fullscreen_video_hidden", { hidden }).catch(() => {});
}

export async function aiDetectCliBinaries(): Promise<Record<string, string>> {
  if (!isTauriEnv()) return {};
  return invoke<Record<string, string>>("ai_detect_cli_binaries").catch(() => ({}));
}

export async function aiCliFetchModels(provider: string, customPath?: string | null): Promise<string[]> {
  return invoke<string[]>("ai_cli_fetch_models", { provider, customPath: customPath ?? null });
}

export async function aiCliAsk(params: {
  provider: string;
  model: string;
  prompt: string;
  imageBase64?: string | null;
  customPath?: string | null;
}): Promise<string> {
  return invoke<string>("ai_cli_ask", {
    provider: params.provider,
    model: params.model,
    prompt: params.prompt,
    imageBase64: params.imageBase64 ?? null,
    customPath: params.customPath ?? null,
  });
}

export async function aiHooksStatus(): Promise<AIHooksStatus | null> {
  if (!isTauriEnv()) return null;
  return invoke<AIHooksStatus>("ai_hooks_status").catch(() => null);
}

export async function aiHooksInstallClaude(): Promise<AIHooksStatus> {
  return invoke<AIHooksStatus>("ai_hooks_install_claude");
}

export async function aiHooksUninstallClaude(): Promise<AIHooksStatus> {
  return invoke<AIHooksStatus>("ai_hooks_uninstall_claude");
}

export async function aiHooksInstallCodex(): Promise<AIHooksStatus> {
  return invoke<AIHooksStatus>("ai_hooks_install_codex");
}

export async function aiHooksUninstallCodex(): Promise<AIHooksStatus> {
  return invoke<AIHooksStatus>("ai_hooks_uninstall_codex");
}

export async function aiHooksSendTest(): Promise<void> {
  await invoke("ai_hooks_send_test");
}

// MARK: - MCP Client Tauri IPC

export interface McpHttpResponse {
  status: number;
  contentType: string;
  sessionId: string | null;
  body: string;
}

export interface McpStdioSpec {
  serverId: string;
  command: string;
  args: string[];
  env: Record<string, string>;
  workingDirectory: string;
}

export interface McpStdioRpcResponse {
  result: Record<string, unknown>;
  instructions: string | null;
  serverInfoName: string | null;
  serverInfoVersion: string | null;
}

export async function mcpReadServers(): Promise<string | null> {
  if (!isTauriEnv()) return null;
  return invoke<string | null>("mcp_read_servers").catch(() => null);
}

export async function mcpWriteServers(jsonText: string): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("mcp_write_servers", { jsonText });
}

export async function mcpReadCache(): Promise<string | null> {
  if (!isTauriEnv()) return null;
  return invoke<string | null>("mcp_read_cache").catch(() => null);
}

export async function mcpWriteCache(jsonText: string): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("mcp_write_cache", { jsonText });
}

export async function mcpHttpRpc(params: {
  url: string;
  headers: Record<string, string>;
  body: string;
}): Promise<McpHttpResponse> {
  return invoke<McpHttpResponse>("mcp_http_rpc", {
    url: params.url,
    headers: params.headers,
    body: params.body,
  });
}

export async function mcpStdioRpc(params: {
  spec: McpStdioSpec;
  method: string;
  params: Record<string, unknown>;
}): Promise<McpStdioRpcResponse> {
  return invoke<McpStdioRpcResponse>("mcp_stdio_rpc", {
    spec: params.spec,
    method: params.method,
    params: params.params,
  });
}

export async function mcpStdioStop(serverId: string): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("mcp_stdio_stop", { serverId }).catch(() => {});
}

export async function mcpStdioStopAll(): Promise<void> {
  if (!isTauriEnv()) return;
  await invoke("mcp_stdio_stop_all").catch(() => {});
}

export async function mcpStdioRunningIds(): Promise<string[]> {
  if (!isTauriEnv()) return [];
  return invoke<string[]>("mcp_stdio_running_ids").catch(() => []);
}

export interface PowerShellResult {
  ok: boolean;
  exitCode: number;
  timedOut: boolean;
  stdout: string;
  stderr: string;
  truncated: boolean;
}

export interface PowerFileReadResult {
  ok: boolean;
  path: string;
  totalLines: number;
  truncated: boolean;
  content: string;
}

export interface PowerFileWriteResult {
  ok: boolean;
  path: string;
  bytesWritten: number;
  append: boolean;
}

export async function powerShell(params: {
  command: string;
  cwd?: string;
  timeoutSeconds?: number;
}): Promise<PowerShellResult> {
  return invoke<PowerShellResult>("power_shell", {
    command: params.command,
    cwd: params.cwd ?? null,
    timeoutSeconds: params.timeoutSeconds ?? null,
  });
}

export async function powerFileRead(params: {
  path: string;
  startLine?: number;
  endLine?: number;
}): Promise<PowerFileReadResult> {
  return invoke<PowerFileReadResult>("power_file_read", {
    path: params.path,
    startLine: params.startLine ?? null,
    endLine: params.endLine ?? null,
  });
}

export async function powerFileWrite(params: {
  path: string;
  content: string;
  append?: boolean;
}): Promise<PowerFileWriteResult> {
  return invoke<PowerFileWriteResult>("power_file_write", {
    path: params.path,
    content: params.content,
    append: params.append ?? false,
  });
}

export async function powerFileExists(path: string): Promise<boolean> {
  if (!isTauriEnv()) return false;
  return invoke<boolean>("power_file_exists", { path }).catch(() => false);
}

export async function powerOpen(target: string): Promise<PowerShellResult> {
  return invoke<PowerShellResult>("power_open", { target });
}

export async function powerScreenInfo(includeClipboard = true): Promise<string> {
  return invoke<string>("power_screen_info", { includeClipboard });
}
