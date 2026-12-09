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

export async function lanStart(roomTag: string, peerId: string, displayName: string): Promise<void> {
  if (!isTauriEnv()) return;
  try {
    await invoke("lan_start", { roomTag, peerId, displayName });
  } catch {
    // non-fatal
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
