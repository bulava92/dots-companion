use crate::settings::AppSettings;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use tauri::{AppHandle, Emitter};
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut};

pub struct HotkeyDef {
    pub key: &'static str,
    pub default_combo: Option<&'static str>,
    pub action: &'static str,
}

pub const HOTKEY_DEFS: &[HotkeyDef] = &[
    HotkeyDef {
        key: "openChat",
        default_combo: Some("ctrl+alt+a"),
        action: "open_chat",
    },
    HotkeyDef {
        key: "toggleVisibility",
        default_combo: Some("ctrl+alt+h"),
        action: "toggle_visibility",
    },
    HotkeyDef {
        key: "toggleMicMute",
        default_combo: Some("ctrl+alt+m"),
        action: "toggle_mic_mute",
    },
    HotkeyDef {
        key: "quickTimer",
        default_combo: Some("ctrl+alt+t"),
        action: "quick_timer",
    },
    HotkeyDef {
        key: "aiQuickAsk",
        default_combo: Some("ctrl+alt+space"),
        action: "open_ai_ask",
    },
    HotkeyDef {
        key: "aiExplainSelection",
        default_combo: Some("ctrl+alt+e"),
        action: "open_ai_clipboard",
    },
    HotkeyDef {
        key: "aiVoiceInput",
        default_combo: Some("ctrl+alt+v"),
        action: "open_ai_voice",
    },
    HotkeyDef {
        key: "voiceDictation",
        default_combo: Some("ctrl+alt+d"),
        action: "toggle_dictation",
    },
    HotkeyDef {
        key: "openControl",
        default_combo: Some("ctrl+alt+k"),
        action: "open_control",
    },
    HotkeyDef {
        key: "pinClipboard",
        default_combo: None,
        action: "pin_clipboard_shelf",
    },
];

static REGISTERED: Mutex<Vec<(Shortcut, &'static str)>> = Mutex::new(Vec::new());
static RECORDING: AtomicBool = AtomicBool::new(false);

pub fn effective_combo(settings: &AppSettings, key: &str) -> Option<String> {
    if let Some(override_opt) = settings.custom_hotkeys.get(key) {
        return match override_opt {
            None => None,
            Some(raw) => {
                let trimmed = raw.trim();
                if trimmed.is_empty() {
                    None
                } else {
                    Some(trimmed.to_ascii_lowercase())
                }
            }
        };
    }
    HOTKEY_DEFS
        .iter()
        .find(|def| def.key == key)
        .and_then(|def| def.default_combo)
        .map(|s| s.to_string())
}

pub fn format_hotkey_display(raw: &str) -> String {
    raw.split('+')
        .map(|part| part.trim())
        .filter(|part| !part.is_empty())
        .map(|part| match part.to_ascii_lowercase().as_str() {
            "ctrl" | "control" => "Ctrl".to_string(),
            "alt" => "Alt".to_string(),
            "shift" => "Shift".to_string(),
            "super" | "meta" | "cmd" | "command" | "win" => "Win".to_string(),
            "space" => "Space".to_string(),
            "enter" => "Enter".to_string(),
            "tab" => "Tab".to_string(),
            "backspace" => "Backspace".to_string(),
            "delete" => "Del".to_string(),
            "insert" => "Ins".to_string(),
            "home" => "Home".to_string(),
            "end" => "End".to_string(),
            "pageup" => "PgUp".to_string(),
            "pagedown" => "PgDn".to_string(),
            "up" | "arrowup" => "↑".to_string(),
            "down" | "arrowdown" => "↓".to_string(),
            "left" | "arrowleft" => "←".to_string(),
            "right" | "arrowright" => "→".to_string(),
            "minus" => "-".to_string(),
            "equal" => "=".to_string(),
            "bracketleft" => "[".to_string(),
            "bracketright" => "]".to_string(),
            "backslash" => "\\".to_string(),
            "semicolon" => ";".to_string(),
            "quote" => "'".to_string(),
            "backquote" => "`".to_string(),
            "comma" => ",".to_string(),
            "period" => ".".to_string(),
            "slash" => "/".to_string(),
            other => other.to_ascii_uppercase(),
        })
        .collect::<Vec<_>>()
        .join("+")
}

pub fn menu_label_with_hotkey(base: &str, settings: &AppSettings, key: &str) -> String {
    if !settings.hot_keys_enabled {
        return base.to_string();
    }
    match effective_combo(settings, key) {
        Some(combo) => {
            let formatted = format_hotkey_display(&combo);
            if formatted.is_empty() {
                base.to_string()
            } else {
                format!("{base} ({formatted})")
            }
        }
        None => base.to_string(),
    }
}

pub fn unregister_all_managed(app: &AppHandle) {
    let previous = REGISTERED
        .lock()
        .map(|mut guard| std::mem::take(&mut *guard))
        .unwrap_or_default();
    let gs = app.global_shortcut();
    for (sc, _) in previous {
        let _ = gs.unregister(sc);
    }
}

pub fn sync_hotkeys(app: &AppHandle, settings: &AppSettings) {
    unregister_all_managed(app);
    if !settings.hot_keys_enabled || RECORDING.load(Ordering::SeqCst) {
        return;
    }

    let gs = app.global_shortcut();
    let mut next_registered: Vec<(Shortcut, &'static str)> = Vec::new();

    for def in HOTKEY_DEFS {
        let Some(raw) = effective_combo(settings, def.key) else {
            continue;
        };
        let Ok(sc) = raw.parse::<Shortcut>() else {
            continue;
        };
        // Never hijack Ctrl+V which is dynamically managed for hoverPaste in window_ctrl.rs
        if sc.matches(Modifiers::CONTROL, Code::KeyV) {
            continue;
        }
        if next_registered.iter().any(|(existing, _)| *existing == sc) {
            continue;
        }
        if gs.register(sc).is_ok() {
            next_registered.push((sc, def.action));
        }
    }

    if let Ok(mut guard) = REGISTERED.lock() {
        *guard = next_registered;
    }
}

pub fn set_recording(app: &AppHandle, settings: &AppSettings, recording: bool) {
    RECORDING.store(recording, Ordering::SeqCst);
    if recording {
        unregister_all_managed(app);
    } else {
        sync_hotkeys(app, settings);
    }
}

pub fn handle_shortcut(app: &AppHandle, shortcut: &Shortcut) {
    if RECORDING.load(Ordering::SeqCst) {
        return;
    }
    let matched_action = REGISTERED
        .lock()
        .ok()
        .and_then(|list| list.iter().find(|(sc, _)| sc == shortcut).map(|(_, act)| *act));
    if let Some(action_id) = matched_action {
        crate::tray::handle_menu_action(app, action_id);
        return;
    }
    if shortcut.matches(Modifiers::CONTROL, Code::KeyV) {
        let _ = app.emit(
            "companion://action",
            serde_json::json!({ "type": "hoverPaste" }),
        );
    }
}
