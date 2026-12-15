use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use uuid::Uuid;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct PomodoroConfig {
    pub work_minutes: u32,
    pub break_minutes: u32,
    pub long_break_minutes: u32,
    pub periods: u32,
    pub show_timer: bool,
    pub work_sound: String,
    pub break_sound: String,
}

impl Default for PomodoroConfig {
    fn default() -> Self {
        Self {
            work_minutes: 25,
            break_minutes: 5,
            long_break_minutes: 15,
            periods: 4,
            show_timer: true,
            work_sound: "tink".to_string(),
            break_sound: "glass".to_string(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct CardSnapshot {
    pub id: String,
    pub text: String,
    pub style: String,
    pub filename: Option<String>,
    pub at: f64,
    #[serde(default)]
    pub sender_name: Option<String>,
    #[serde(default)]
    pub reaction_effect: Option<String>,
    #[serde(default)]
    pub from_peer: Option<bool>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct AppSettings {
    pub companion_name: String,
    pub skin: String,
    pub eye_color: String,
    #[serde(default)]
    pub hdr_glow: bool,
    #[serde(default = "default_hdr_intensity")]
    pub hdr_intensity: f64,
    pub size: f64,
    pub visible: bool,
    pub chime: String,
    pub hot_keys_enabled: bool,
    #[serde(default)]
    pub custom_hotkeys: HashMap<String, Option<String>>,
    pub gaze_tracking: bool,
    pub gaze_everywhere: bool,
    pub night_visor_enabled: bool,
    pub battery_reactions: bool,
    pub dnd_until: f64,
    pub quiet_calls: bool,
    pub dots_enabled: bool,
    pub chat_open_mode: String,
    pub chat_app_path: String,
    pub chat_url: String,
    pub pet_link_enabled: bool,
    pub pet_link_server_url: String,
    pub pet_link_room_code: String,
    pub pet_link_e2ee: bool,
    pub pet_link_display_name: String,
    pub pet_link_download_dir: String,
    pub click_to_mute_mic: bool,
    pub edge_dock_enabled: bool,
    pub cursor_shake_summon: bool,
    pub screenshot_to_clipboard: bool,
    pub screenshot_delete_original: bool,
    pub auto_dock_on_calls: bool,
    pub hide_on_fullscreen_video: bool,
    pub music_reaction_enabled: bool,
    pub health_monitor_enabled: bool,
    pub pomodoro_auto_dnd: bool,
    pub voice_enabled: bool,
    pub auto_speak_cards: bool,
    pub voice_provider: String,
    pub voice_name: String,
    pub voice_model: String,
    pub api_key_openai: String,
    pub api_key_gemini: String,
    #[serde(default)]
    pub api_key_elevenlabs: String,
    #[serde(default)]
    pub api_key_deepseek: String,
    pub mascot_x: Option<f64>,
    pub mascot_y: Option<f64>,
    pub pomodoro: PomodoroConfig,
    pub card_history: Vec<CardSnapshot>,
    pub seen_command_ids: Vec<String>,
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            companion_name: "Dots".to_string(),
            skin: "obsidian".to_string(),
            eye_color: "ice".to_string(),
            hdr_glow: false,
            hdr_intensity: default_hdr_intensity(),
            size: 96.0,
            visible: true,
            chime: "tink".to_string(),
            hot_keys_enabled: true,
            custom_hotkeys: HashMap::new(),
            gaze_tracking: true,
            gaze_everywhere: false,
            night_visor_enabled: true,
            battery_reactions: true,
            dnd_until: 0.0,
            quiet_calls: true,
            dots_enabled: true,
            chat_open_mode: "browser".to_string(),
            chat_app_path: String::new(),
            chat_url: "https://chatgpt.com/".to_string(),
            pet_link_enabled: false,
            pet_link_server_url: "ws://127.0.0.1:8787".to_string(),
            pet_link_room_code: String::new(),
            pet_link_e2ee: true,
            pet_link_display_name: String::new(),
            pet_link_download_dir: String::new(),
            click_to_mute_mic: true,
            edge_dock_enabled: true,
            cursor_shake_summon: true,
            screenshot_to_clipboard: false,
            screenshot_delete_original: false,
            auto_dock_on_calls: true,
            hide_on_fullscreen_video: true,
            music_reaction_enabled: true,
            health_monitor_enabled: true,
            pomodoro_auto_dnd: false,
            voice_enabled: true,
            auto_speak_cards: false,
            voice_provider: "local".to_string(),
            voice_name: String::new(),
            voice_model: "gpt-4o-mini-tts".to_string(),
            api_key_openai: String::new(),
            api_key_gemini: String::new(),
            api_key_elevenlabs: String::new(),
            api_key_deepseek: String::new(),
            mascot_x: None,
            mascot_y: None,
            pomodoro: PomodoroConfig::default(),
            card_history: Vec::new(),
            seen_command_ids: Vec::new(),
        }
    }
}

impl AppSettings {
    pub fn display_name(&self) -> &str {
        let trimmed = self.companion_name.trim();
        if trimmed.is_empty() {
            "Dots"
        } else {
            trimmed
        }
    }

    pub fn is_dnd_active(&self, now_secs: f64) -> bool {
        self.dnd_until < 0.0 || self.dnd_until > now_secs
    }

    pub fn record_card(&mut self, snap: CardSnapshot) {
        if let Some(first) = self.card_history.first_mut() {
            if first.text == snap.text
                && first.style == snap.style
                && first.filename == snap.filename
            {
                *first = snap;
                return;
            }
        }
        self.card_history.insert(0, snap);
        if self.card_history.len() > 10 {
            self.card_history.truncate(10);
        }
    }

    pub fn mark_command_seen(&mut self, id: &str) -> bool {
        let norm = id.to_ascii_lowercase();
        if self.seen_command_ids.iter().any(|s| s == &norm) {
            return false;
        }
        self.seen_command_ids.push(norm);
        if self.seen_command_ids.len() > 256 {
            let drain = self.seen_command_ids.len() - 256;
            self.seen_command_ids.drain(0..drain);
        }
        true
    }
}

pub fn settings_path(runtime_dir: &Path) -> PathBuf {
    runtime_dir.join("companion-settings.json")
}

pub fn load_settings(runtime_dir: &Path) -> AppSettings {
    let path = settings_path(runtime_dir);
    let Ok(bytes) = fs::read(&path) else {
        return AppSettings::default();
    };
    serde_json::from_slice(&bytes).unwrap_or_default()
}

fn default_hdr_intensity() -> f64 {
    1.0
}

pub fn save_settings(runtime_dir: &Path, settings: &AppSettings) {
    if fs::create_dir_all(runtime_dir).is_err() {
        return;
    }
    let path = settings_path(runtime_dir);
    let tmp = runtime_dir.join(format!(".companion-settings-{}.tmp", Uuid::new_v4()));
    let Ok(json) = serde_json::to_vec_pretty(settings) else {
        return;
    };
    if fs::write(&tmp, json).is_ok() {
        for attempt in 0..4 {
            match fs::rename(&tmp, &path) {
                Ok(_) => return,
                Err(_) if attempt < 3 => std::thread::sleep(std::time::Duration::from_millis(12)),
                Err(_) => {
                    let _ = fs::remove_file(&tmp);
                    return;
                }
            }
        }
    }
}
