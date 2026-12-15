mod ai_brain;
mod clean_mode;
mod mcp_client;
mod pet_extras;
mod protocol;
mod screenshot_clipboard;
mod settings;
mod tray;
mod updater;
mod win_monitors;
mod window_ctrl;

use crate::protocol::{
    contained_download_file, ensure_runtime_dir, primary_runtime_dir, start_inbox_watcher,
    write_atomic_json, DisplayedReceipt, IncomingInboxItem, PomodoroStateSnapshot,
};
use crate::settings::{save_settings, AppSettings, CardSnapshot};
use crate::tray::{build_companion_menu, handle_menu_action, refresh_tray, setup_tray};
use crate::window_ctrl::{
    detect_edge_dock, open_control_center, open_control_center_tab, open_pet_chat_window,
    open_pet_shelf_window, raise_main_above_topmost, set_main_visible, start_cursor_tracker,
    sync_main_window_position, AppState, HitRect, MascotLocalPos, PomodoroTraySummary,
    TrayCustomPet,
};
use serde::Serialize;
use std::path::PathBuf;
use tauri::{AppHandle, Emitter, Manager, State};
use tauri_plugin_autostart::{MacosLauncher, ManagerExt};
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut, ShortcutState};
use tauri_plugin_opener::OpenerExt;

const HOTKEYS: &[&str] = &[
    "ctrl+alt+a",
    "ctrl+alt+h",
    "ctrl+alt+t",
    "ctrl+alt+k",
    "ctrl+alt+space",
    "ctrl+alt+e",
    "ctrl+alt+v",
];

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct BootstrapPayload {
    settings: AppSettings,
    mascot_pos: MascotLocalPos,
    runtime_dir: String,
    autostart_enabled: bool,
}

fn sync_hotkeys(app: &AppHandle, enabled: bool) {
    let gs = app.global_shortcut();
    for raw in HOTKEYS {
        if let Ok(sc) = raw.parse::<Shortcut>() {
            let _ = gs.unregister(sc);
        }
    }
    if enabled {
        for raw in HOTKEYS {
            if let Ok(sc) = raw.parse::<Shortcut>() {
                let _ = gs.register(sc);
            }
        }
    }
}

#[tauri::command]
fn sync_custom_pets_tray(
    app: AppHandle,
    state: State<'_, AppState>,
    pets: Vec<TrayCustomPet>,
    active_id: Option<String>,
) -> Result<(), String> {
    if let Ok(mut inner) = state.inner.lock() {
        inner.custom_pets = pets;
        inner.active_custom_pet_id = active_id;
    }
    refresh_tray(&app, &state.inner);
    Ok(())
}

#[tauri::command]
fn get_bootstrap(app: AppHandle, state: State<'_, AppState>) -> Result<BootstrapPayload, String> {
    let mut inner = state.inner.lock().map_err(|_| "lock poisoned".to_string())?;
    let pos = sync_main_window_position(&app, &mut inner);
    let autostart_enabled = app.autolaunch().is_enabled().unwrap_or(false);
    Ok(BootstrapPayload {
        settings: inner.settings.clone(),
        mascot_pos: pos,
        runtime_dir: inner.runtime_dir.to_string_lossy().into_owned(),
        autostart_enabled,
    })
}

#[tauri::command]
fn drain_pending_commands(state: State<'_, AppState>) -> Vec<IncomingInboxItem> {
    state
        .frontend_ready
        .store(true, std::sync::atomic::Ordering::SeqCst);
    state
        .pending_commands
        .lock()
        .map(|mut q| std::mem::take(&mut *q))
        .unwrap_or_default()
}

#[tauri::command]
fn update_settings(
    app: AppHandle,
    state: State<'_, AppState>,
    settings: AppSettings,
) -> Result<AppSettings, String> {
    let prev_hotkeys: bool;
    let prev_visible: bool;
    let prev_dots: bool;
    let next_hotkeys: bool;
    let next_visible: bool;
    let next_dots: bool;
    let saved_out: AppSettings;
    {
        let mut inner = state.inner.lock().map_err(|_| "lock poisoned".to_string())?;
        prev_hotkeys = inner.settings.hot_keys_enabled;
        prev_visible = inner.settings.visible;
        prev_dots = inner.settings.dots_enabled;

        let mut merged = settings;
        if merged.seen_command_ids.is_empty() && !inner.settings.seen_command_ids.is_empty() {
            merged.seen_command_ids = inner.settings.seen_command_ids.clone();
        }
        if merged.mascot_x.is_none() {
            merged.mascot_x = inner.settings.mascot_x;
        }
        if merged.mascot_y.is_none() {
            merged.mascot_y = inner.settings.mascot_y;
        }

        next_hotkeys = merged.hot_keys_enabled;
        next_visible = merged.visible;
        next_dots = merged.dots_enabled;
        if !next_dots {
            inner.is_working = false;
            inner.working_status = None;
        }
        inner.settings = merged.clone();
        save_settings(&inner.runtime_dir, &inner.settings);
        let pos = sync_main_window_position(&app, &mut inner);
        let _ = app.emit("companion://mascot-pos", pos);
        saved_out = inner.settings.clone();
    }

    if prev_dots != next_dots {
        state
            .dots_enabled
            .store(next_dots, std::sync::atomic::Ordering::SeqCst);
        if !next_dots {
            let _ = app.emit("companion://action", serde_json::json!({ "type": "stopWorking" }));
        }
    }
    if prev_hotkeys != next_hotkeys {
        sync_hotkeys(&app, next_hotkeys);
    }
    if prev_visible != next_visible {
        set_main_visible(&app, &state.inner, next_visible);
    }

    let _ = app.emit("companion://settings-updated", ());
    refresh_tray(&app, &state.inner);
    Ok(saved_out)
}

#[tauri::command]
fn set_hit_rects(state: State<'_, AppState>, rects: Vec<HitRect>) -> Result<(), String> {
    let mut inner = state.inner.lock().map_err(|_| "lock poisoned".to_string())?;
    inner.hit_rects = rects;
    Ok(())
}

#[tauri::command]
fn begin_drag(app: AppHandle, state: State<'_, AppState>) -> Result<(), String> {
    let win = app
        .get_webview_window("main")
        .ok_or_else(|| "main window missing".to_string())?;
    let cursor = win.cursor_position().map_err(|e| e.to_string())?;
    let mut inner = state.inner.lock().map_err(|_| "lock poisoned".to_string())?;
    let (cx, cy) = inner.mascot_phys.unwrap_or((cursor.x, cursor.y));
    inner.dragging = true;
    inner.drag_offset_phys = (cursor.x - cx, cursor.y - cy);
    inner.last_ignore_cursor = Some(false);
    let _ = win.set_ignore_cursor_events(false);
    Ok(())
}

#[tauri::command]
fn end_drag(app: AppHandle, state: State<'_, AppState>) -> Result<(), String> {
    let edge_out: Option<String>;
    let mut emit_pos = None;
    {
        let mut inner = state.inner.lock().map_err(|_| "lock poisoned".to_string())?;
        inner.dragging = false;
        edge_out = detect_edge_dock(&app, &inner);
        inner.docked_edge = edge_out.clone();
        inner.tucked = false;
        if edge_out.is_none() {
            emit_pos = Some(sync_main_window_position(&app, &mut inner));
        }
        if let Some((cx, cy)) = inner.mascot_phys {
            inner.settings.mascot_x = Some(cx);
            inner.settings.mascot_y = Some(cy);
            save_settings(&inner.runtime_dir, &inner.settings);
        }
    }
    if let Some(local) = emit_pos {
        let _ = app.emit("companion://mascot-pos", local);
    }
    let _ = app.emit("companion://edge-state", serde_json::json!({ "edge": edge_out, "tucked": false }));
    Ok(())
}

#[tauri::command]
fn start_clean_mode(app: AppHandle, seconds: Option<u32>) -> bool {
    clean_mode::start_clean_mode(app, seconds.unwrap_or(30))
}

#[tauri::command]
fn set_window_always_on_top(
    app: AppHandle,
    window: tauri::WebviewWindow,
    pinned: bool,
) -> Result<(), String> {
    window.set_always_on_top(pinned).map_err(|e| e.to_string())?;
    if pinned {
        raise_main_above_topmost(&app);
    }
    Ok(())
}

#[tauri::command]
fn set_edge_dock_state(
    app: AppHandle,
    state: State<'_, AppState>,
    edge: Option<String>,
    tucked: bool,
) -> Result<(), String> {
    {
        let mut inner = state.inner.lock().map_err(|_| "lock poisoned".to_string())?;
        inner.docked_edge = edge.clone();
        inner.tucked = tucked;
    }
    let _ = app.emit("companion://edge-state", serde_json::json!({ "edge": edge, "tucked": tucked }));
    Ok(())
}

#[tauri::command]
fn set_input_focusable(app: AppHandle, focusable: bool) -> Result<(), String> {
    if let Some(win) = app.get_webview_window("main") {
        win.set_focusable(focusable).map_err(|e| e.to_string())?;
        if focusable {
            let _ = win.set_focus();
        }
    }
    Ok(())
}

#[tauri::command]
fn set_mascot_visible(app: AppHandle, state: State<'_, AppState>, visible: bool) {
    set_main_visible(&app, &state.inner, visible);
    refresh_tray(&app, &state.inner);
}

#[tauri::command]
fn show_context_menu(app: AppHandle, state: State<'_, AppState>) -> Result<(), String> {
    let win = app
        .get_webview_window("main")
        .ok_or_else(|| "main window missing".to_string())?;
    let menu = {
        let inner = state.inner.lock().map_err(|_| "lock poisoned".to_string())?;
        build_companion_menu(&app, &inner).map_err(|e| e.to_string())?
    };
    win.popup_menu(&menu).map_err(|e| e.to_string())
}

#[tauri::command]
fn open_control(app: AppHandle) {
    open_control_center(&app);
}

#[tauri::command]
fn open_control_tab(app: AppHandle, tab: String) {
    let clean = tab.trim();
    open_control_center_tab(&app, if clean.is_empty() { None } else { Some(clean) });
}

#[tauri::command]
fn open_pet_chat(app: AppHandle) {
    open_pet_chat_window(&app);
}

#[tauri::command]
fn open_pet_shelf(app: AppHandle) {
    open_pet_shelf_window(&app);
}

#[tauri::command]
fn open_ai_ask(app: AppHandle, payload: ai_brain::AIAskLaunchPayload) {
    window_ctrl::open_ai_ask_window(&app, payload);
}

pub fn open_chat_with_settings(app: &AppHandle, settings: &AppSettings) -> Result<(), String> {
    if !settings.dots_enabled {
        return Ok(());
    }
    let clean = settings.chat_url.trim();
    if !(clean.starts_with("https://") || clean.starts_with("http://")) {
        return Err("Chat URL must start with http:// or https://".into());
    }

    if settings.chat_open_mode == "app" {
        let custom = settings.chat_app_path.trim();
        if !custom.is_empty() {
            if std::process::Command::new(custom).arg(clean).spawn().is_ok() {
                return Ok(());
            }
            if app.opener().open_url(clean, Some(custom)).is_ok() {
                return Ok(());
            }
        }

        #[cfg(target_os = "windows")]
        {
            if let Ok(local_app) = std::env::var("LOCALAPPDATA") {
                let candidates = [
                    PathBuf::from(&local_app).join("Programs").join("Codex").join("Codex.exe"),
                    PathBuf::from(&local_app).join("Programs").join("ChatGPT").join("ChatGPT.exe"),
                    PathBuf::from(&local_app).join("Microsoft").join("WindowsApps").join("ChatGPT.exe"),
                ];
                for exe in candidates {
                    if exe.is_file() && std::process::Command::new(&exe).arg(clean).spawn().is_ok() {
                        return Ok(());
                    }
                }
            }
        }
    }

    app.opener()
        .open_url(clean, None::<&str>)
        .map_err(|e| e.to_string())
}

#[tauri::command]
fn open_chat(app: AppHandle, state: State<'_, AppState>) -> Result<(), String> {
    let settings = state
        .inner
        .lock()
        .map(|s| s.settings.clone())
        .map_err(|_| "lock poisoned".to_string())?;
    open_chat_with_settings(&app, &settings)
}

#[tauri::command]
fn reveal_result_file(app: AppHandle, filename: String) -> Result<bool, String> {
    let dl = app.path().download_dir().map_err(|e| e.to_string())?;
    let Some(file_path) = contained_download_file(&filename, &dl) else {
        return Ok(false);
    };
    app.opener()
        .reveal_item_in_dir(file_path)
        .map_err(|e| e.to_string())?;
    Ok(true)
}

#[tauri::command]
fn record_card_history(
    app: AppHandle,
    state: State<'_, AppState>,
    snapshot: CardSnapshot,
) -> Result<(), String> {
    {
        let mut inner = state.inner.lock().map_err(|_| "lock poisoned".to_string())?;
        inner.settings.record_card(snapshot);
        save_settings(&inner.runtime_dir, &inner.settings);
    }
    let _ = app.emit("companion://settings-updated", ());
    refresh_tray(&app, &state.inner);
    Ok(())
}

#[tauri::command]
fn write_displayed_receipt(
    state: State<'_, AppState>,
    receipt: DisplayedReceipt,
) -> Result<(), String> {
    let runtime_dir = state
        .inner
        .lock()
        .map_err(|_| "lock poisoned".to_string())?
        .runtime_dir
        .clone();
    let target_dir = receipt
        .source_dir
        .as_deref()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or(runtime_dir);
    let clean = DisplayedReceipt {
        source_dir: None,
        ..receipt
    };
    write_atomic_json(&target_dir, "companion-displayed.json", &clean);
    Ok(())
}

#[tauri::command]
#[allow(clippy::too_many_arguments)]
fn sync_runtime_status(
    app: AppHandle,
    state: State<'_, AppState>,
    pomodoro_snapshot: PomodoroStateSnapshot,
    pomodoro_short_label: String,
    pomodoro_formatted: String,
    quick_timer_active: bool,
    quick_timer_formatted: String,
    is_working: bool,
    working_status: Option<String>,
) -> Result<(), String> {
    let runtime_dir = {
        let mut inner = state.inner.lock().map_err(|_| "lock poisoned".to_string())?;
        inner.pomodoro = PomodoroTraySummary {
            active: pomodoro_snapshot.phase != "idle",
            paused: pomodoro_snapshot.paused,
            short_label: pomodoro_short_label,
            formatted_time: pomodoro_formatted,
            current_period: pomodoro_snapshot.current_period,
            total_periods: pomodoro_snapshot.total_periods,
        };
        inner.quick_timer_active = quick_timer_active;
        inner.quick_timer_formatted = quick_timer_formatted;
        inner.is_working = is_working;
        inner.working_status = working_status;
        inner.runtime_dir.clone()
    };
    write_atomic_json(&runtime_dir, "companion-pomodoro.json", &pomodoro_snapshot);
    let _ = app.emit("companion://pomodoro-updated", &pomodoro_snapshot);
    refresh_tray(&app, &state.inner);
    Ok(())
}

static KV_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
static KV_TMP_SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);

fn sanitize_kv_key(key: &str) -> Option<String> {
    let trimmed = key.trim();
    if trimmed.is_empty() || trimmed.len() > 64 {
        return None;
    }
    if trimmed
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_' || c == '.')
    {
        Some(format!("kv-{trimmed}.json"))
    } else {
        None
    }
}

#[tauri::command]
fn read_user_kv(state: State<'_, AppState>, key: String) -> Result<Option<String>, String> {
    let filename = sanitize_kv_key(&key).ok_or_else(|| "invalid kv key".to_string())?;
    let runtime_dir = state
        .inner
        .lock()
        .map_err(|_| "lock poisoned".to_string())?
        .runtime_dir
        .clone();
    let _kv_guard = KV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let path = runtime_dir.join(filename);
    match std::fs::read_to_string(&path) {
        Ok(text) => Ok(Some(text)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.to_string()),
    }
}

#[tauri::command]
fn write_user_kv(state: State<'_, AppState>, key: String, value: String) -> Result<(), String> {
    let filename = sanitize_kv_key(&key).ok_or_else(|| "invalid kv key".to_string())?;
    let runtime_dir = state
        .inner
        .lock()
        .map_err(|_| "lock poisoned".to_string())?
        .runtime_dir
        .clone();
    let _kv_guard = KV_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let _ = std::fs::create_dir_all(&runtime_dir);
    let seq = KV_TMP_SEQ.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    let tmp = runtime_dir.join(format!("{filename}.{}.{seq}.tmp", std::process::id()));
    let target = runtime_dir.join(filename);
    std::fs::write(&tmp, value.as_bytes()).map_err(|e| e.to_string())?;
    if std::fs::rename(&tmp, &target).is_err() {
        // Windows rename fails if target exists; replace under KV_LOCK with fallback write
        let _ = std::fs::remove_file(&target);
        if let Err(err) = std::fs::rename(&tmp, &target) {
            let _ = std::fs::write(&target, value.as_bytes());
            let _ = std::fs::remove_file(&tmp);
            if !target.exists() {
                return Err(err.to_string());
            }
        }
    }
    Ok(())
}

#[tauri::command]
fn list_disk_pets(state: State<'_, AppState>) -> Result<Vec<String>, String> {
    let runtime_dir = state
        .inner
        .lock()
        .map_err(|_| "lock poisoned".to_string())?
        .runtime_dir
        .clone();
    let pets_dir = runtime_dir.join("pets");
    let Ok(entries) = std::fs::read_dir(&pets_dir) else {
        return Ok(Vec::new());
    };
    let mut out = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("json") {
            continue;
        }
        if let Ok(meta) = std::fs::metadata(&path) {
            if meta.len() > 262_144 {
                continue;
            }
        }
        if let Ok(raw) = std::fs::read_to_string(&path) {
            out.push(raw);
        }
    }
    Ok(out)
}

#[tauri::command]
fn set_autostart(app: AppHandle, state: State<'_, AppState>, enabled: bool) -> Result<bool, String> {
    let auto = app.autolaunch();
    if enabled {
        auto.enable().map_err(|e| e.to_string())?;
    } else {
        auto.disable().map_err(|e| e.to_string())?;
    }
    let active = auto.is_enabled().unwrap_or(enabled);
    refresh_tray(&app, &state.inner);
    let _ = app.emit("companion://settings-updated", ());
    Ok(active)
}

#[tauri::command]
fn trigger_action(app: AppHandle, state: State<'_, AppState>, action: serde_json::Value) {
    if let Some(t) = action.get("type").and_then(|v| v.as_str()) {
        if t == "animate" || t == "card" || t == "toggleQuickTimer" {
            set_main_visible(&app, &state.inner, true);
        }
    }
    let _ = app.emit("companion://action", action);
}

#[tauri::command]
fn mark_seen_ids(state: State<'_, AppState>, ids: Vec<String>) {
    if let Ok(mut inner) = state.inner.lock() {
        let mut changed = false;
        for id in ids {
            if inner.settings.mark_command_seen(&id) {
                changed = true;
            }
        }
        if changed {
            save_settings(&inner.runtime_dir, &inner.settings);
        }
    }
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let runtime_dir = primary_runtime_dir();
    ensure_runtime_dir(&runtime_dir);
    let app_state = AppState::new(runtime_dir.clone());

    tauri::Builder::default()
        .manage(app_state)
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_autostart::init(
            MacosLauncher::LaunchAgent,
            None,
        ))
        .plugin(
            tauri_plugin_global_shortcut::Builder::new()
                .with_handler(|app, shortcut, event| {
                    if event.state != ShortcutState::Pressed {
                        return;
                    }
                    let mods = Modifiers::CONTROL | Modifiers::ALT;
                    if shortcut.matches(mods, Code::KeyA) {
                        handle_menu_action(app, "open_chat");
                    } else if shortcut.matches(mods, Code::KeyH) {
                        handle_menu_action(app, "toggle_visibility");
                    } else if shortcut.matches(mods, Code::KeyT) {
                        handle_menu_action(app, "quick_timer");
                    } else if shortcut.matches(mods, Code::KeyK) {
                        handle_menu_action(app, "open_control");
                    } else if shortcut.matches(mods, Code::Space) {
                        handle_menu_action(app, "open_ai_ask");
                    } else if shortcut.matches(mods, Code::KeyE) {
                        handle_menu_action(app, "open_ai_clipboard");
                    } else if shortcut.matches(mods, Code::KeyV) {
                        handle_menu_action(app, "open_ai_voice");
                    } else if shortcut.matches(Modifiers::CONTROL, Code::KeyV) {
                        let _ = app.emit("companion://action", serde_json::json!({ "type": "hoverPaste" }));
                    }
                })
                .build(),
        )
        .setup(move |app| {
            let handle = app.handle().clone();
            let state = app.state::<AppState>();

            setup_tray(&handle, &state.inner)?;

            let (hotkeys_on, visible) = {
                let mut inner = state
                    .inner
                    .lock()
                    .map_err(|_| tauri::Error::AssetNotFound("state lock".into()))?;
                let pos = sync_main_window_position(&handle, &mut inner);
                let _ = handle.emit("companion://mascot-pos", pos);
                (inner.settings.hot_keys_enabled, inner.settings.visible)
            };

            sync_hotkeys(&handle, hotkeys_on);

            if let Some(main_win) = handle.get_webview_window("main") {
                let _ = main_win.set_ignore_cursor_events(true);
                if visible {
                    let _ = main_win.show();
                } else {
                    let _ = main_win.hide();
                }
            }

            app.on_menu_event(|app_handle, event| {
                handle_menu_action(app_handle, event.id().as_ref());
            });

            start_inbox_watcher(
                handle.clone(),
                runtime_dir.clone(),
                state.seen_ids.clone(),
                state.pending_commands.clone(),
                state.frontend_ready.clone(),
                state.dots_enabled.clone(),
            );
            start_cursor_tracker(handle, state.inner.clone());
            screenshot_clipboard::start_screenshot_watcher(state.inner.clone());

            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            get_bootstrap,
            drain_pending_commands,
            update_settings,
            set_hit_rects,
            begin_drag,
            end_drag,
            set_input_focusable,
            set_mascot_visible,
            show_context_menu,
            open_control,
            open_control_tab,
            open_pet_chat,
            open_pet_shelf,
            open_ai_ask,
            open_chat,
            reveal_result_file,
            record_card_history,
            write_displayed_receipt,
            sync_runtime_status,
            sync_custom_pets_tray,
            set_autostart,
            trigger_action,
            mark_seen_ids,
            pet_extras::lan_start,
            pet_extras::lan_stop,
            pet_extras::lan_probe_candidates,
            pet_extras::lan_prune_hinted,
            pet_extras::lan_send,
            pet_extras::prepare_file_for_transfer,
            pet_extras::save_received_file,
            pet_extras::get_default_download_dir,
            pet_extras::pick_download_folder,
            pet_extras::stream_open_read,
            pet_extras::stream_read_chunk,
            pet_extras::stream_close_read,
            pet_extras::stream_open_write,
            pet_extras::stream_write_chunk,
            pet_extras::stream_finish_write,
            pet_extras::open_path_in_explorer,
            pet_extras::read_file_preview,
            pet_extras::ocr_image_base64,
            pet_extras::get_system_mic_state,
            pet_extras::toggle_system_mic_mute,
            pet_extras::get_system_media_playing,
            pet_extras::get_fullscreen_video_active,
            pet_extras::set_fullscreen_video_hidden,
            pet_extras::get_system_health,
            updater::get_update_platform,
            updater::download_and_install_update,
            set_edge_dock_state,
            set_window_always_on_top,
            start_clean_mode,
            read_user_kv,
            write_user_kv,
            list_disk_pets,
            ai_brain::ai_take_pending_ask,
            ai_brain::ai_read_config,
            ai_brain::ai_write_config,
            ai_brain::ai_detect_external_keys,
            ai_brain::ai_http_request,
            ai_brain::ai_http_transcribe,
            ai_brain::ai_read_clipboard_text,
            ai_brain::ai_read_file_attachment,
            ai_brain::ai_emit_commands,
            ai_brain::ai_detect_cli_binaries,
            ai_brain::ai_cli_fetch_models,
            ai_brain::ai_cli_ask,
            ai_brain::ai_hooks_status,
            ai_brain::ai_hooks_install_claude,
            ai_brain::ai_hooks_uninstall_claude,
            ai_brain::ai_hooks_install_codex,
            ai_brain::ai_hooks_uninstall_codex,
            ai_brain::ai_hooks_send_test,
            mcp_client::mcp_read_servers,
            mcp_client::mcp_write_servers,
            mcp_client::mcp_read_cache,
            mcp_client::mcp_write_cache,
            mcp_client::mcp_http_rpc,
            mcp_client::mcp_stdio_rpc,
            mcp_client::mcp_stdio_stop,
            mcp_client::mcp_stdio_stop_all,
            mcp_client::mcp_stdio_running_ids,
        ])
        .build(tauri::generate_context!())
        .expect("error while building Dots Companion")
        .run(|_app_handle, event| {
            if let tauri::RunEvent::Exit = event {
                mcp_client::stop_all_stdio_sessions();
            }
        });
}
