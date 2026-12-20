use crate::protocol::IncomingInboxItem;
use crate::settings::{load_settings, save_settings, AppSettings};
use serde::{Deserialize, Serialize};
use std::path::PathBuf;
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter, LogicalSize, Manager, PhysicalPosition, WebviewUrl, WebviewWindowBuilder};
use tauri_plugin_global_shortcut::{GlobalShortcutExt, Shortcut};

pub const MAIN_WIN_W: f64 = 380.0;
pub const MAIN_WIN_H: f64 = 620.0;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HitRect {
    pub id: String,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Debug, Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MascotLocalPos {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CursorTelemetry {
    pub local_x: f64,
    pub local_y: f64,
    pub mascot_x: f64,
    pub mascot_y: f64,
    pub dist: f64,
    pub inside_face: bool,
    pub active: bool,
    pub everywhere: bool,
}

#[derive(Debug, Clone, Default)]
pub struct PomodoroTraySummary {
    pub active: bool,
    pub paused: bool,
    pub short_label: String,
    pub formatted_time: String,
    pub current_period: u32,
    pub total_periods: u32,
}

#[derive(Debug, Clone, Deserialize)]
pub struct TrayCustomPet {
    pub id: String,
    pub name: String,
}

pub struct InnerState {
    pub runtime_dir: PathBuf,
    pub settings: AppSettings,
    pub hit_rects: Vec<HitRect>,
    pub mascot_phys: Option<(f64, f64)>,
    pub mascot_local: MascotLocalPos,
    pub win_origin_phys: (f64, f64),
    pub scale_factor: f64,
    pub last_win_size_scale: Option<f64>,
    pub dragging: bool,
    pub drag_offset_phys: (f64, f64),
    pub drag_samples: Vec<(f64, f64, Instant)>,
    pub fling: Option<crate::fling::FlingState>,
    pub last_ignore_cursor: Option<bool>,
    pub pomodoro: PomodoroTraySummary,
    pub quick_timer_active: bool,
    pub quick_timer_formatted: String,
    pub is_working: bool,
    pub working_status: Option<String>,
    pub docked_edge: Option<String>,
    pub tucked: bool,
    pub custom_pets: Vec<TrayCustomPet>,
    pub active_custom_pet_id: Option<String>,
}

pub struct AppState {
    pub inner: Arc<Mutex<InnerState>>,
    pub seen_ids: Arc<Mutex<Vec<String>>>,
    pub pending_commands: Arc<Mutex<Vec<IncomingInboxItem>>>,
    pub frontend_ready: Arc<AtomicBool>,
    pub dots_enabled: Arc<AtomicBool>,
}

impl AppState {
    pub fn new(runtime_dir: PathBuf) -> Self {
        let settings = load_settings(&runtime_dir);
        let dots_on = settings.dots_enabled;
        let seen = settings.seen_command_ids.clone();
        let mascot_phys = match (settings.mascot_x, settings.mascot_y) {
            (Some(x), Some(y)) => Some((x, y)),
            _ => None,
        };
        Self {
            inner: Arc::new(Mutex::new(InnerState {
                runtime_dir,
                settings,
                hit_rects: Vec::new(),
                mascot_phys,
                mascot_local: MascotLocalPos {
                    x: MAIN_WIN_W * 0.5,
                    y: MAIN_WIN_H * 0.5,
                },
                win_origin_phys: (0.0, 0.0),
                scale_factor: 1.0,
                last_win_size_scale: None,
                dragging: false,
                drag_offset_phys: (0.0, 0.0),
                drag_samples: Vec::new(),
                fling: None,
                last_ignore_cursor: None,
                pomodoro: PomodoroTraySummary::default(),
                quick_timer_active: false,
                quick_timer_formatted: String::new(),
                is_working: false,
                working_status: None,
                docked_edge: None,
                tucked: false,
                custom_pets: Vec::new(),
                active_custom_pet_id: None,
            })),
            seen_ids: Arc::new(Mutex::new(seen)),
            pending_commands: Arc::new(Mutex::new(Vec::new())),
            frontend_ready: Arc::new(AtomicBool::new(false)),
            dots_enabled: Arc::new(AtomicBool::new(dots_on)),
        }
    }
}

pub fn detect_edge_dock(app: &AppHandle, state: &InnerState) -> Option<String> {
    if !state.settings.edge_dock_enabled {
        return None;
    }
    let (cx, cy) = state.mascot_phys?;
    let win = app.get_webview_window("main")?;
    let monitor = win
        .monitor_from_point(cx, cy)
        .ok()
        .flatten()
        .or_else(|| win.current_monitor().ok().flatten())?;
    let work = monitor.work_area();
    let sf = monitor.scale_factor().max(0.5);
    let half = state.settings.size * 0.5 * sf;
    // Dock only when more than 10% of the companion is dragged past a screen edge.
    let threshold = state.settings.size * 0.10 * sf;

    let left = work.position.x as f64;
    let right = (work.position.x + work.size.width as i32) as f64;
    let top = work.position.y as f64;
    let bottom = (work.position.y + work.size.height as i32) as f64;

    let overflows = [
        ("left", left - (cx - half)),
        ("right", (cx + half) - right),
        ("top", top - (cy - half)),
        ("bottom", (cy + half) - bottom),
    ];
    overflows
        .into_iter()
        .filter(|(_, over)| *over > threshold)
        .max_by(|a, b| a.1.partial_cmp(&b.1).unwrap_or(std::cmp::Ordering::Equal))
        .map(|(edge, _)| edge.to_string())
}

pub fn sync_main_window_position(app: &AppHandle, state: &mut InnerState) -> MascotLocalPos {
    let Some(win) = app.get_webview_window("main") else {
        return state.mascot_local;
    };

    let target_point = state.mascot_phys.unwrap_or((100.0, 100.0));
    let monitor = if state.mascot_phys.is_some() {
        win.monitor_from_point(target_point.0, target_point.1)
            .ok()
            .flatten()
            .or_else(|| app.primary_monitor().ok().flatten())
    } else {
        app.primary_monitor()
            .ok()
            .flatten()
            .or_else(|| win.current_monitor().ok().flatten())
    };

    let Some(mon) = monitor else {
        return state.mascot_local;
    };

    let work = mon.work_area();
    let scale = mon.scale_factor().max(0.5);
    let wx = work.position.x as f64;
    let wy = work.position.y as f64;
    let ww = work.size.width as f64;
    let wh = work.size.height as f64;

    let (raw_cx, raw_cy) = state.mascot_phys.unwrap_or((
        wx + ww - 108.0 * scale,
        wy + wh - 106.0 * scale,
    ));

    let margin = if state.dragging {
        // Allow dragging past screen edges (>10% overflow triggers edge dock on release)
        (state.settings.size * 0.05) * scale
    } else {
        (state.settings.size * 0.5 + 6.0) * scale
    };
    let max_cx = (wx + ww - margin).max(wx + margin);
    let max_cy = (wy + wh - margin).max(wy + margin);
    let cx = raw_cx.clamp(wx + margin, max_cx);
    let cy = raw_cy.clamp(wy + margin, max_cy);
    state.mascot_phys = Some((cx, cy));

    let win_pw = MAIN_WIN_W * scale;
    let win_ph = MAIN_WIN_H * scale;
    let max_win_x = (wx + ww - win_pw).max(wx);
    let max_win_y = (wy + wh - win_ph).max(wy);
    let win_x = (cx - win_pw * 0.5).clamp(wx, max_win_x);
    let win_y = (cy - win_ph * 0.5).clamp(wy, max_win_y);

    if state.last_win_size_scale != Some(scale) {
        let _ = win.set_size(LogicalSize::new(MAIN_WIN_W, MAIN_WIN_H));
        state.last_win_size_scale = Some(scale);
    }
    let _ = win.set_position(PhysicalPosition::new(win_x.round() as i32, win_y.round() as i32));

    state.win_origin_phys = (win_x, win_y);
    state.scale_factor = scale;

    let local = MascotLocalPos {
        x: ((cx - win_x) / scale).clamp(24.0, MAIN_WIN_W - 24.0),
        y: ((cy - win_y) / scale).clamp(24.0, MAIN_WIN_H - 24.0),
    };
    state.mascot_local = local;
    local
}

pub fn set_main_visible(app: &AppHandle, inner: &Arc<Mutex<InnerState>>, visible: bool) {
    let mut should_save = None;
    if let Ok(mut st) = inner.lock() {
        st.settings.visible = visible;
        if visible {
            let local = sync_main_window_position(app, &mut st);
            let _ = app.emit("companion://mascot-pos", local);
        }
        should_save = Some((st.runtime_dir.clone(), st.settings.clone()));
    }
    if let Some((dir, cfg)) = should_save {
        save_settings(&dir, &cfg);
    }
    if let Some(win) = app.get_webview_window("main") {
        if visible {
            let _ = win.show();
        } else {
            let _ = win.set_ignore_cursor_events(true);
            let _ = win.hide();
        }
    }
    let _ = app.emit("companion://settings-updated", ());
}

#[cfg(windows)]
fn apply_native_dark_titlebar(win: &tauri::WebviewWindow, caption_rgb: (u8, u8, u8)) {
    use std::ffi::c_void;
    use std::mem::size_of;
    use windows::Win32::Foundation::HWND;
    use windows::Win32::Graphics::Dwm::{
        DwmSetWindowAttribute, DWMWA_CAPTION_COLOR, DWMWA_USE_IMMERSIVE_DARK_MODE,
    };

    let Ok(raw_hwnd) = win.hwnd() else {
        return;
    };
    let is_light = matches!(win.theme(), Ok(tauri::Theme::Light));
    let hwnd = HWND(raw_hwnd.0 as *mut c_void);
    let dark_mode: i32 = if is_light { 0 } else { 1 };
    let (r, g, b) = if is_light { (244, 246, 250) } else { caption_rgb };
    let caption_color: u32 = (r as u32) | ((g as u32) << 8) | ((b as u32) << 16);

    unsafe {
        let _ = DwmSetWindowAttribute(
            hwnd,
            DWMWA_USE_IMMERSIVE_DARK_MODE,
            (&dark_mode as *const i32).cast::<c_void>(),
            size_of::<i32>() as u32,
        );
        let _ = DwmSetWindowAttribute(
            hwnd,
            DWMWA_CAPTION_COLOR,
            (&caption_color as *const u32).cast::<c_void>(),
            size_of::<u32>() as u32,
        );
    }
}

#[cfg(not(windows))]
fn apply_native_dark_titlebar(_win: &tauri::WebviewWindow, _caption_rgb: (u8, u8, u8)) {}

#[cfg(windows)]
pub fn raise_main_above_topmost(app: &AppHandle) {
    use std::ffi::c_void;
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::WindowsAndMessaging::{
        SetWindowPos, HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE,
    };

    let Some(main) = app.get_webview_window("main") else {
        return;
    };
    if !main.is_visible().unwrap_or(false) {
        return;
    }
    let Ok(raw_hwnd) = main.hwnd() else {
        return;
    };
    let hwnd = HWND(raw_hwnd.0 as *mut c_void);
    unsafe {
        let _ = SetWindowPos(
            hwnd,
            Some(HWND_TOPMOST),
            0,
            0,
            0,
            0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
        );
    }
}

#[cfg(not(windows))]
pub fn raise_main_above_topmost(_app: &AppHandle) {}

pub fn open_control_center(app: &AppHandle) {
    open_control_center_tab(app, None);
}

pub fn open_control_center_tab(app: &AppHandle, tab: Option<&str>) {
    if let Some(t) = tab {
        let _ = app.emit("companion://select-tab", t.to_string());
    }
    if let Some(win) = app.get_webview_window("control") {
        let _ = win.unminimize();
        let _ = win.show();
        let _ = win.set_focus();
        return;
    }

    let handle = app.clone();
    let initial_tab = tab.map(|s| s.to_string());
    tauri::async_runtime::spawn(async move {
        if let Some(win) = handle.get_webview_window("control") {
            let _ = win.unminimize();
            let _ = win.show();
            let _ = win.set_focus();
            if let Some(ref t) = initial_tab {
                let _ = handle.emit("companion://select-tab", t.clone());
            }
            return;
        }
        let url_str = match initial_tab {
            Some(ref t) if !t.is_empty() => format!("index.html?view=control&tab={t}"),
            _ => "index.html?view=control".to_string(),
        };
        if let Ok(win) = WebviewWindowBuilder::new(
            &handle,
            "control",
            WebviewUrl::App(url_str.into()),
        )
        .title("Dots Companion")
        .inner_size(860.0, 620.0)
        .min_inner_size(760.0, 540.0)
        .max_inner_size(1140.0, 860.0)
        .center()
        .resizable(true)
        .decorations(true)
        .theme(Some(tauri::Theme::Dark))
        .background_color(tauri::window::Color(16, 18, 24, 255))
        .visible(false)
        .on_page_load(|window, payload| {
            if matches!(payload.event(), tauri::webview::PageLoadEvent::Finished) {
                let _ = window.show();
                let _ = window.set_focus();
            }
        })
        .build()
        {
            apply_native_dark_titlebar(&win, (21, 20, 23));
            let win_clone = win.clone();
            let app_clone = handle.clone();
            win.on_window_event(move |event| {
                if let tauri::WindowEvent::Focused(true) = event {
                    if win_clone.is_always_on_top().unwrap_or(false) {
                        raise_main_above_topmost(&app_clone);
                    }
                }
            });
        }
    });
}

pub fn open_pet_chat_window(app: &AppHandle) {
    if let Some(win) = app.get_webview_window("petchat") {
        let _ = win.unminimize();
        let _ = win.show();
        let _ = win.set_focus();
        return;
    }

    let handle = app.clone();
    tauri::async_runtime::spawn(async move {
        if let Some(win) = handle.get_webview_window("petchat") {
            let _ = win.unminimize();
            let _ = win.show();
            let _ = win.set_focus();
            return;
        }
        if let Ok(win) = WebviewWindowBuilder::new(
            &handle,
            "petchat",
            WebviewUrl::App("index.html?view=petchat".into()),
        )
        .title("Мини-чат питомцев — Dots Companion")
        .inner_size(420.0, 580.0)
        .min_inner_size(370.0, 480.0)
        .max_inner_size(620.0, 920.0)
        .center()
        .resizable(true)
        .decorations(true)
        .theme(Some(tauri::Theme::Dark))
        .background_color(tauri::window::Color(16, 18, 24, 255))
        .visible(false)
        .on_page_load(|window, payload| {
            if matches!(payload.event(), tauri::webview::PageLoadEvent::Finished) {
                let _ = window.show();
                let _ = window.set_focus();
            }
        })
        .build()
        {
            apply_native_dark_titlebar(&win, (22, 21, 23));
            let win_clone = win.clone();
            let app_clone = handle.clone();
            win.on_window_event(move |event| {
                if let tauri::WindowEvent::Focused(true) = event {
                    if win_clone.is_always_on_top().unwrap_or(false) {
                        raise_main_above_topmost(&app_clone);
                    }
                }
            });
        }
    });
}

pub fn open_pet_shelf_window(app: &AppHandle) {
    if let Some(win) = app.get_webview_window("shelf") {
        let _ = win.unminimize();
        let _ = win.show();
        let _ = win.set_focus();
        return;
    }

    let handle = app.clone();
    tauri::async_runtime::spawn(async move {
        if let Some(win) = handle.get_webview_window("shelf") {
            let _ = win.unminimize();
            let _ = win.show();
            let _ = win.set_focus();
            return;
        }
        if let Ok(win) = WebviewWindowBuilder::new(
            &handle,
            "shelf",
            WebviewUrl::App("index.html?view=shelf".into()),
        )
        .title("Кармашек — Dots Companion")
        .inner_size(430.0, 500.0)
        .min_inner_size(390.0, 380.0)
        .max_inner_size(640.0, 840.0)
        .center()
        .resizable(true)
        .decorations(true)
        .theme(Some(tauri::Theme::Dark))
        .background_color(tauri::window::Color(16, 18, 24, 255))
        .visible(false)
        .on_page_load(|window, payload| {
            if matches!(payload.event(), tauri::webview::PageLoadEvent::Finished) {
                let _ = window.show();
                let _ = window.set_focus();
            }
        })
        .build()
        {
            apply_native_dark_titlebar(&win, (22, 21, 23));
            let win_clone = win.clone();
            let app_clone = handle.clone();
            win.on_window_event(move |event| {
                if let tauri::WindowEvent::Focused(true) = event {
                    if win_clone.is_always_on_top().unwrap_or(false) {
                        raise_main_above_topmost(&app_clone);
                    }
                }
            });
        }
    });
}

fn ai_ask_pos_path() -> std::path::PathBuf {
    crate::protocol::primary_runtime_dir().join("aiask-pos.json")
}

fn load_ai_ask_pos() -> Option<(i32, i32)> {
    let raw = std::fs::read_to_string(ai_ask_pos_path()).ok()?;
    let val: serde_json::Value = serde_json::from_str(&raw).ok()?;
    let x = val.get("x")?.as_i64()? as i32;
    let y = val.get("y")?.as_i64()? as i32;
    Some((x, y))
}

fn save_ai_ask_pos(x: i32, y: i32) {
    if x < -10000 || y < -10000 {
        return;
    }
    let payload = serde_json::json!({ "x": x, "y": y });
    if let Ok(text) = serde_json::to_string(&payload) {
        let _ = std::fs::write(ai_ask_pos_path(), text);
    }
}

pub fn open_ai_ask_window(app: &AppHandle, payload: crate::ai_brain::AIAskLaunchPayload) {
    crate::ai_brain::set_pending_ai_ask(payload.clone());
    if let Some(win) = app.get_webview_window("aiask") {
        let _ = win.unminimize();
        let _ = win.show();
        let _ = win.set_focus();
        let _ = app.emit("ai-ask://open", &payload);
        return;
    }

    let handle = app.clone();
    tauri::async_runtime::spawn(async move {
        if let Some(win) = handle.get_webview_window("aiask") {
            let _ = win.unminimize();
            let _ = win.show();
            let _ = win.set_focus();
            let _ = handle.emit("ai-ask://open", &payload);
            return;
        }
        if let Ok(win) = WebviewWindowBuilder::new(
            &handle,
            "aiask",
            WebviewUrl::App("index.html?view=aiask".into()),
        )
        .title("Спроси Пикси — Dots Companion")
        .inner_size(640.0, 540.0)
        .min_inner_size(540.0, 320.0)
        .max_inner_size(820.0, 860.0)
        .center()
        .always_on_top(false)
        .resizable(true)
        .decorations(true)
        .theme(Some(tauri::Theme::Dark))
        .background_color(tauri::window::Color(16, 18, 24, 255))
        .visible(false)
        .on_page_load(|window, payload| {
            if matches!(payload.event(), tauri::webview::PageLoadEvent::Finished) {
                let _ = window.show();
                let _ = window.set_focus();
            }
        })
        .build()
        {
            apply_native_dark_titlebar(&win, (22, 21, 23));
            if let Some((sx, sy)) = load_ai_ask_pos() {
                let on_screen = win
                    .available_monitors()
                    .ok()
                    .map(|mons| {
                        mons.iter().any(|m| {
                            let pos = m.position();
                            let sz = m.size();
                            sx + 120 >= pos.x
                                && sx + 120 <= pos.x + sz.width as i32
                                && sy + 60 >= pos.y
                                && sy + 60 <= pos.y + sz.height as i32
                        })
                    })
                    .unwrap_or(false);
                if on_screen {
                    let _ = win.set_position(tauri::PhysicalPosition::new(sx, sy));
                }
            }
            let app_clone = handle.clone();
            win.on_window_event(move |event| match event {
                tauri::WindowEvent::Focused(true) => {
                    raise_main_above_topmost(&app_clone);
                }
                tauri::WindowEvent::Moved(pos) => {
                    save_ai_ask_pos(pos.x, pos.y);
                }
                tauri::WindowEvent::Destroyed => {
                    crate::mcp_client::stop_all_stdio_sessions();
                }
                _ => {}
            });
        }
    });
}

struct ShakeDetector {
    last_x: Option<f64>,
    last_y: Option<f64>,
    last_dir: i8,
    leg_start_x: f64,
    leg_start_y: f64,
    reversals: Vec<Instant>,
    last_trigger: Option<Instant>,
}

impl ShakeDetector {
    fn new() -> Self {
        Self {
            last_x: None,
            last_y: None,
            last_dir: 0,
            leg_start_x: 0.0,
            leg_start_y: 0.0,
            reversals: Vec::new(),
            last_trigger: None,
        }
    }

    fn feed(&mut self, x: f64, y: f64, scale: f64) -> bool {
        let now = Instant::now();
        if let Some(prev) = self.last_trigger {
            if now.duration_since(prev) < Duration::from_millis(2400) {
                self.last_x = Some(x);
                self.last_y = Some(y);
                return false;
            }
        }
        let (Some(px), Some(py)) = (self.last_x, self.last_y) else {
            self.last_x = Some(x);
            self.last_y = Some(y);
            self.leg_start_x = x;
            self.leg_start_y = y;
            return false;
        };
        self.last_x = Some(x);
        self.last_y = Some(y);

        let step_dx = x - px;
        let step_dy = y - py;
        let s = scale.max(1.0);
        if step_dx.abs() < 4.0 * s {
            return false;
        }
        let dir: i8 = if step_dx > 0.0 { 1 } else { -1 };
        if self.last_dir == 0 {
            self.last_dir = dir;
            self.leg_start_x = px;
            self.leg_start_y = py;
            return false;
        }
        if dir != self.last_dir {
            let leg_dx = (px - self.leg_start_x).abs();
            let leg_dy = (py - self.leg_start_y).abs();
            if leg_dx >= 46.0 * s
                && leg_dy <= (leg_dx * 1.35).max(90.0 * s)
                && step_dy.abs() <= step_dx.abs() * 2.2
            {
                self.reversals.push(now);
                self.reversals
                    .retain(|t| now.duration_since(*t) <= Duration::from_millis(650));
                if self.reversals.len() >= 4 {
                    self.reversals.clear();
                    self.last_dir = 0;
                    self.last_trigger = Some(now);
                    return true;
                }
            }
            self.last_dir = dir;
            self.leg_start_x = px;
            self.leg_start_y = py;
        }
        false
    }
}

fn summon_main_to_cursor(app: &AppHandle, inner: &Arc<Mutex<InnerState>>, cursor_x: f64, cursor_y: f64) {
    let Some(win) = app.get_webview_window("main") else {
        return;
    };
    let mon = win
        .monitor_from_point(cursor_x, cursor_y)
        .ok()
        .flatten()
        .or_else(|| app.primary_monitor().ok().flatten());
    let scale = mon.as_ref().map(|m| m.scale_factor().max(1.0)).unwrap_or(1.0);
    let offset_x = 64.0 * scale;
    let target_x = if let Some(ref m) = mon {
        let w = m.work_area();
        let right = (w.position.x + w.size.width as i32) as f64;
        if cursor_x + offset_x + 56.0 * scale > right {
            cursor_x - offset_x
        } else {
            cursor_x + offset_x
        }
    } else {
        cursor_x + offset_x
    };
    let target_y = cursor_y - 12.0 * scale;

    let was_hidden = inner
        .lock()
        .map(|s| !s.settings.visible)
        .unwrap_or(false);

    if let Ok(mut st) = inner.lock() {
        st.docked_edge = None;
        st.tucked = false;
        st.mascot_phys = Some((target_x, target_y));
        st.settings.mascot_x = Some(target_x);
        st.settings.mascot_y = Some(target_y);
        let pos = sync_main_window_position(app, &mut st);
        save_settings(&st.runtime_dir, &st.settings);
        let _ = app.emit("companion://mascot-pos", pos);
        let _ = app.emit(
            "companion://edge-state",
            serde_json::json!({ "edge": serde_json::Value::Null, "tucked": false }),
        );
    }

    if was_hidden {
        set_main_visible(app, inner, true);
    } else {
        raise_main_above_topmost(app);
    }

    let now = crate::protocol::unix_now();
    let _ = crate::ai_brain::ai_emit_commands(serde_json::json!([
        { "id": uuid::Uuid::new_v4().to_string(), "kind": "hop", "expiresAt": now + 10.0 }
    ]));
}

pub fn start_cursor_tracker(app: AppHandle, inner: Arc<Mutex<InnerState>>) {
    std::thread::spawn(move || {
        let mut was_near_gaze = false;
        let mut was_inside_face = false;
        let mut was_everywhere = false;
        let mut last_emit = Instant::now();
        let mut last_cursor_phys: Option<(f64, f64)> = None;
        let mut last_moved_at = Instant::now();
        let mut shake = ShakeDetector::new();

        loop {
            let handle = app.clone();
            let state = inner.clone();
            let (finished, wait) = std::sync::mpsc::sync_channel(1);
            // Tauri window getters wait for the UI thread when called across threads.
            // Run the entire tick on that thread before taking the shared state lock.
            let mut shake_moved = shake;
            if app
                .run_on_main_thread(move || {
                    let delay = track_cursor(
                        &handle,
                        &state,
                        &mut was_near_gaze,
                        &mut was_inside_face,
                        &mut was_everywhere,
                        &mut last_emit,
                        &mut last_cursor_phys,
                        &mut last_moved_at,
                        &mut shake_moved,
                    );
                    let _ = finished.send((
                        delay,
                        was_near_gaze,
                        was_inside_face,
                        was_everywhere,
                        last_emit,
                        last_cursor_phys,
                        last_moved_at,
                        shake_moved,
                    ));
                })
                .is_err()
            {
                break;
            }
            let Ok((delay, near, inside, everywhere, emitted, prev_cursor, prev_moved, next_shake)) =
                wait.recv()
            else {
                break;
            };
            was_near_gaze = near;
            was_inside_face = inside;
            was_everywhere = everywhere;
            last_emit = emitted;
            last_cursor_phys = prev_cursor;
            last_moved_at = prev_moved;
            shake = next_shake;
            std::thread::sleep(Duration::from_millis(delay));
        }
    });
}

#[allow(clippy::too_many_arguments)]
fn track_cursor(
    app: &AppHandle,
    inner: &Arc<Mutex<InnerState>>,
    was_near_gaze: &mut bool,
    was_inside_face: &mut bool,
    was_everywhere: &mut bool,
    last_emit: &mut Instant,
    last_cursor_phys: &mut Option<(f64, f64)>,
    last_moved_at: &mut Instant,
    shake: &mut ShakeDetector,
) -> u64 {
    let (is_visible, is_dragging, mascot_size, gaze_on, gaze_everywhere, shake_summon) = {
        match inner.try_lock() {
            Ok(st) => (
                st.settings.visible,
                st.dragging,
                st.settings.size,
                st.settings.gaze_tracking,
                st.settings.gaze_everywhere,
                st.settings.cursor_shake_summon,
            ),
            Err(_) => return 16,
        }
    };

    if !is_visible {
        if *was_inside_face {
            if let Ok(sc) = "ctrl+v".parse::<Shortcut>() {
                let _ = app.global_shortcut().unregister(sc);
            }
        }
        *was_near_gaze = false;
        *was_inside_face = false;
        if shake_summon {
            if let Some(win) = app.get_webview_window("main") {
                if let Ok(cursor) = win.cursor_position() {
                    let scale = win.scale_factor().unwrap_or(1.0);
                    if shake.feed(cursor.x, cursor.y, scale) {
                        summon_main_to_cursor(app, inner, cursor.x, cursor.y);
                        return 40;
                    }
                    let moved = match *last_cursor_phys {
                        Some((px, py)) => (cursor.x - px).hypot(cursor.y - py) > 1.0,
                        None => true,
                    };
                    if moved {
                        *last_cursor_phys = Some((cursor.x, cursor.y));
                        *last_moved_at = Instant::now();
                    }
                    return if last_moved_at.elapsed() < Duration::from_millis(600) { 36 } else { 180 };
                }
            }
        }
        return 120;
    }

    let Some(win) = app.get_webview_window("main") else {
        return 150;
    };

    let Ok(cursor) = win.cursor_position() else {
        return 60;
    };

    if shake_summon && !is_dragging {
        let scale = win.scale_factor().unwrap_or(1.0);
        if shake.feed(cursor.x, cursor.y, scale) {
            summon_main_to_cursor(app, inner, cursor.x, cursor.y);
        }
    }

    let moved = match *last_cursor_phys {
        Some((px, py)) => (cursor.x - px).hypot(cursor.y - py) > 0.75,
        None => true,
    };
    if moved {
        *last_cursor_phys = Some((cursor.x, cursor.y));
        *last_moved_at = Instant::now();
    }
    let recently_moved = last_moved_at.elapsed() < Duration::from_millis(650);

    // Query window geometry outside the mutex lock to avoid AB-BA deadlocks with Tauri commands.
    let outer_pos = if !is_dragging {
        win.outer_position().ok().map(|p| (p.x as f64, p.y as f64))
    } else {
        None
    };
    let scale_fac = if !is_dragging {
        win.scale_factor().ok().filter(|sf| *sf > 0.4)
    } else {
        None
    };

    let mut emit_pos: Option<MascotLocalPos> = None;
    let mut emit_bounce: Option<crate::fling::FlingBounceEvent> = None;
    let mut emit_cursor: Option<CursorTelemetry> = None;
    let mut emit_edge: Option<(Option<String>, bool)> = None;
    let mut set_ignore: Option<bool> = None;
    let mut ctrl_v_toggle: Option<bool> = None;
    let mut sleep_ms = 40;

    if let Ok(mut st) = inner.try_lock() {
        if is_dragging {
            let nx = cursor.x - st.drag_offset_phys.0;
            let ny = cursor.y - st.drag_offset_phys.1;
            st.mascot_phys = Some((nx, ny));
            crate::fling::record_drag_sample(&mut st.drag_samples, nx, ny);
            let local = sync_main_window_position(app, &mut st);
            emit_pos = Some(local);
            if st.last_ignore_cursor != Some(false) {
                st.last_ignore_cursor = Some(false);
                set_ignore = Some(false);
            }
            sleep_ms = 16;
        } else if st.fling.is_some() {
            let (local, bounce) = crate::fling::step_fling(app, &mut st);
            emit_pos = local;
            emit_bounce = bounce;
            if st.last_ignore_cursor != Some(false) {
                st.last_ignore_cursor = Some(false);
                set_ignore = Some(false);
            }
            sleep_ms = 8;
        } else {
            if let Some(outer) = outer_pos {
                st.win_origin_phys = outer;
            }
            if let Some(sf) = scale_fac {
                st.scale_factor = sf;
            }

            let lx = (cursor.x - st.win_origin_phys.0) / st.scale_factor;
            let ly = (cursor.y - st.win_origin_phys.1) / st.scale_factor;

            let mut inside_face = false;
            let mut hit_any = false;
            for r in &st.hit_rects {
                if r.id == "face" {
                    let cx = r.x + r.width * 0.5;
                    let cy = r.y + r.height * 0.5;
                    let rx = (r.width * 0.48).max(18.0);
                    let ry = (r.height * 0.48).max(18.0);
                    let nx = (lx - cx) / rx;
                    let ny = (ly - cy) / ry;
                    if nx * nx + ny * ny <= 1.0 {
                        hit_any = true;
                        inside_face = true;
                    }
                } else {
                    let pad = 2.0;
                    if lx >= r.x - pad
                        && lx <= r.x + r.width + pad
                        && ly >= r.y - pad
                        && ly <= r.y + r.height + pad
                    {
                        hit_any = true;
                    }
                }
            }

            let ignore = !hit_any;
            if st.last_ignore_cursor != Some(ignore) {
                st.last_ignore_cursor = Some(ignore);
                set_ignore = Some(ignore);
            }

            let dx = lx - st.mascot_local.x;
            let dy = ly - st.mascot_local.y;
            let dist = dx.hypot(dy);
            let gaze_radius = 170.0 + mascot_size * 2.5;
            let pointer_active = last_moved_at.elapsed() < Duration::from_millis(2600);
            let active = gaze_on && (gaze_everywhere || dist <= gaze_radius) && pointer_active;
            let state_changed = active != *was_near_gaze
                || inside_face != *was_inside_face
                || (gaze_on && gaze_everywhere != *was_everywhere);

            let should_emit = if gaze_on && gaze_everywhere {
                recently_moved || state_changed || hit_any
            } else {
                active || state_changed || hit_any
            };

            if should_emit {
                let min_interval = if gaze_everywhere && dist > gaze_radius {
                    Duration::from_millis(24)
                } else {
                    Duration::from_millis(20)
                };
                if last_emit.elapsed() >= min_interval || state_changed {
                    emit_cursor = Some(CursorTelemetry {
                        local_x: lx,
                        local_y: ly,
                        mascot_x: st.mascot_local.x,
                        mascot_y: st.mascot_local.y,
                        dist,
                        inside_face,
                        active,
                        everywhere: gaze_everywhere,
                    });
                    *last_emit = Instant::now();
                }
                sleep_ms = if recently_moved || hit_any || state_changed {
                    20
                } else {
                    64
                };
            } else if gaze_on && gaze_everywhere {
                sleep_ms = 64;
            }
            if let Some(ref edge) = st.docked_edge.clone() {
                if !st.tucked && !inside_face && dist > mascot_size * 0.92 {
                    st.tucked = true;
                    emit_edge = Some((Some(edge.clone()), true));
                } else if st.tucked && (inside_face || dist <= mascot_size * 0.72) {
                    st.tucked = false;
                    emit_edge = Some((Some(edge.clone()), false));
                }
            }
            if inside_face != *was_inside_face {
                ctrl_v_toggle = Some(inside_face && !is_dragging);
            }
            *was_near_gaze = active;
            *was_inside_face = inside_face;
            *was_everywhere = gaze_everywhere;
        }
    } else {
        return 16;
    }

    if let Some(enable_ctrl_v) = ctrl_v_toggle {
        if let Ok(sc) = "ctrl+v".parse::<Shortcut>() {
            if enable_ctrl_v {
                let _ = app.global_shortcut().register(sc);
            } else {
                let _ = app.global_shortcut().unregister(sc);
            }
        }
    }

    if let Some(ignore) = set_ignore {
        let _ = win.set_ignore_cursor_events(ignore);
    }
    if let Some(pos) = emit_pos {
        let _ = app.emit("companion://mascot-pos", pos);
    }
    if let Some(bounce) = emit_bounce {
        let _ = app.emit("companion://fling-bounce", bounce);
    }
    if let Some(telemetry) = emit_cursor {
        let _ = app.emit("companion://cursor", telemetry);
    }
    if let Some((edge, tucked)) = emit_edge {
        let _ = app.emit("companion://edge-state", serde_json::json!({ "edge": edge, "tucked": tucked }));
    }

    sleep_ms
}
