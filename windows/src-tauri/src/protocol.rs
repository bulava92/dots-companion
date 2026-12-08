use notify::{Config, RecommendedWatcher, RecursiveMode, Watcher};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::mpsc::channel;
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Emitter};
use uuid::Uuid;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Effect {
    Card,
    Wink,
    Confetti,
    Show,
    Hide,
    Inspect,
    Typing,
    Painting,
    Thinking,
    Wave,
    Nod,
    Hop,
    Bow,
    DoubleBlink,
    Tilt,
    EyeSmile,
    Pirouette,
    Backflip,
    Skillet,
    Comet,
    Doze,
    Heart,
    Music,
    Coffee,
    Working,
    Idle,
    Pomodoro,
    Speak,
    Timer,
    Dnd,
    Magsafe,
    PetSelect,
    ShelfAdd,
    Petlink,
    CleanMode,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum CardStyle {
    Note,
    Praise,
    Reminder,
    Important,
    Result,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PomodoroCommand {
    pub action: Option<String>,
    pub work_minutes: Option<u32>,
    pub break_minutes: Option<u32>,
    pub long_break_minutes: Option<u32>,
    pub periods: Option<u32>,
    pub show_timer: Option<bool>,
    pub work_sound: Option<String>,
    pub break_sound: Option<String>,
}

impl PomodoroCommand {
    pub fn is_valid(&self) -> bool {
        if let Some(ref a) = self.action {
            if !matches!(
                a.as_str(),
                "start" | "stop" | "pause" | "resume" | "skip" | "config"
            ) {
                return false;
            }
        }
        if let Some(w) = self.work_minutes {
            if !(1..=180).contains(&w) {
                return false;
            }
        }
        if let Some(b) = self.break_minutes {
            if !(1..=60).contains(&b) {
                return false;
            }
        }
        if let Some(lb) = self.long_break_minutes {
            if !(1..=90).contains(&lb) {
                return false;
            }
        }
        if let Some(p) = self.periods {
            if !(1..=12).contains(&p) {
                return false;
            }
        }
        let valid_sound = |s: &str| {
            matches!(s, "silent" | "pop" | "tink" | "glass" | "purr" | "ping")
        };
        if let Some(ref ws) = self.work_sound {
            if !valid_sound(ws) {
                return false;
            }
        }
        if let Some(ref bs) = self.break_sound {
            if !valid_sound(bs) {
                return false;
            }
        }
        self.action.is_some()
            || self.work_minutes.is_some()
            || self.break_minutes.is_some()
            || self.long_break_minutes.is_some()
            || self.periods.is_some()
            || self.show_timer.is_some()
            || self.work_sound.is_some()
            || self.break_sound.is_some()
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct TimerCommand {
    pub action: String,
    pub seconds: Option<u32>,
    pub label: Option<String>,
}

impl TimerCommand {
    pub fn is_valid(&self) -> bool {
        if !matches!(self.action.as_str(), "start" | "stop" | "pause" | "resume") {
            return false;
        }
        if self.action == "start" {
            let Some(s) = self.seconds else {
                return false;
            };
            if !(5..=43200).contains(&s) {
                return false;
            }
            if let Some(ref l) = self.label {
                if l.chars().count() > 60 {
                    return false;
                }
            }
            true
        } else {
            self.seconds.is_none() && self.label.is_none()
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct DndCommand {
    pub action: String,
    pub minutes: Option<u32>,
}

impl DndCommand {
    pub fn is_valid(&self) -> bool {
        match self.action.as_str() {
            "off" => self.minutes.is_none(),
            "on" => self
                .minutes
                .map(|m| (1..=1440).contains(&m))
                .unwrap_or(true),
            _ => false,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct MagSafeCommand {
    pub mode: String,
    pub minutes: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PetSelectCommand {
    pub id: Option<String>,
    pub skin: Option<String>,
    pub eye_color: Option<String>,
    pub random: Option<bool>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ShelfAddCommand {
    pub text: Option<String>,
    pub url: Option<String>,
    pub title: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PetLinkCommand {
    pub action: String,
    pub text: Option<String>,
    pub effect: Option<String>,
    pub title: Option<String>,
    pub style: Option<String>,
    pub to_peer_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct CleanModeCommand {
    pub seconds: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Command {
    pub id: Uuid,
    pub kind: Effect,
    pub text: Option<String>,
    pub expires_at: f64,
    pub style: Option<CardStyle>,
    pub filename: Option<String>,
    pub pomodoro: Option<PomodoroCommand>,
    pub instructions: Option<String>,
    pub timer: Option<TimerCommand>,
    pub dnd: Option<DndCommand>,
    pub magsafe: Option<MagSafeCommand>,
    pub speak: Option<bool>,
    pub pet: Option<PetSelectCommand>,
    pub shelf: Option<ShelfAddCommand>,
    pub petlink: Option<PetLinkCommand>,
    pub clean_mode: Option<CleanModeCommand>,
}

pub fn valid_download_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 240
        && !name.starts_with('.')
        && !name.contains('/')
        && !name.contains('\\')
        && !name.contains(':')
        && !name.chars().any(|c| c.is_control())
}

impl Command {
    pub fn is_valid(&self, now_secs: f64) -> bool {
        let ttl = self.expires_at - now_secs;
        if ttl <= 0.0 || ttl > 120.0 {
            return false;
        }
        let no_modern = self.pet.is_none()
            && self.shelf.is_none()
            && self.petlink.is_none()
            && self.clean_mode.is_none();
        let no_ext = self.instructions.is_none()
            && self.timer.is_none()
            && self.dnd.is_none()
            && self.magsafe.is_none()
            && no_modern;

        match self.kind {
            Effect::Card => {
                let text_ok = self
                    .text
                    .as_ref()
                    .map(|t| !t.is_empty() && t.chars().count() <= 240)
                    .unwrap_or(false);
                let file_ok = self
                    .filename
                    .as_ref()
                    .map(|f| self.style == Some(CardStyle::Result) && valid_download_name(f))
                    .unwrap_or(true);
                text_ok && file_ok && self.pomodoro.is_none() && no_ext
            }
            Effect::Working => {
                let text_ok = self
                    .text
                    .as_ref()
                    .map(|t| !t.is_empty() && t.chars().count() <= 80)
                    .unwrap_or(true);
                text_ok
                    && self.style.is_none()
                    && self.filename.is_none()
                    && self.pomodoro.is_none()
                    && no_ext
                    && self.speak.is_none()
            }
            Effect::Pomodoro => {
                self.pomodoro
                    .as_ref()
                    .map(|p| p.is_valid())
                    .unwrap_or(false)
                    && self.text.is_none()
                    && self.style.is_none()
                    && self.filename.is_none()
                    && no_ext
                    && self.speak.is_none()
            }
            Effect::Speak => {
                let text_ok = self
                    .text
                    .as_ref()
                    .map(|t| !t.trim().is_empty() && t.chars().count() <= 400)
                    .unwrap_or(false);
                let instr_ok = self
                    .instructions
                    .as_ref()
                    .map(|s| s.chars().count() <= 240)
                    .unwrap_or(true);
                text_ok
                    && instr_ok
                    && self.style.is_none()
                    && self.filename.is_none()
                    && self.pomodoro.is_none()
                    && self.timer.is_none()
                    && self.dnd.is_none()
                    && self.magsafe.is_none()
                    && self.speak.is_none()
            }
            Effect::Timer => {
                self.timer.as_ref().map(|t| t.is_valid()).unwrap_or(false)
                    && self.text.is_none()
                    && self.style.is_none()
                    && self.filename.is_none()
                    && self.pomodoro.is_none()
                    && self.instructions.is_none()
                    && self.dnd.is_none()
                    && self.magsafe.is_none()
                    && self.speak.is_none()
            }
            Effect::Dnd => {
                self.dnd.as_ref().map(|d| d.is_valid()).unwrap_or(false)
                    && self.text.is_none()
                    && self.style.is_none()
                    && self.filename.is_none()
                    && self.pomodoro.is_none()
                    && self.instructions.is_none()
                    && self.timer.is_none()
                    && self.magsafe.is_none()
                    && self.speak.is_none()
            }
            Effect::Magsafe => true,
            Effect::PetSelect => {
                self.pet.as_ref().map(|p| {
                    p.id.is_some() || p.skin.is_some() || p.eye_color.is_some() || p.random.is_some()
                }).unwrap_or(false)
            }
            Effect::ShelfAdd => {
                self.shelf.as_ref().map(|s| {
                    let has_text = s.text.as_ref().map(|t| !t.trim().is_empty() && t.chars().count() <= 1000).unwrap_or(false);
                    let has_url = s.url.as_ref().map(|u| (u.starts_with("http://") || u.starts_with("https://")) && u.len() <= 1000).unwrap_or(false);
                    has_text || has_url
                }).unwrap_or(false)
            }
            Effect::Petlink => {
                self.petlink.as_ref().map(|pl| {
                    matches!(pl.action.as_str(), "message" | "reaction" | "card")
                }).unwrap_or(false)
            }
            Effect::CleanMode => {
                self.clean_mode.as_ref().and_then(|c| c.seconds).map(|s| (10..=120).contains(&s)).unwrap_or(true)
            }
            _ => {
                self.text.is_none()
                    && self.style.is_none()
                    && self.filename.is_none()
                    && self.pomodoro.is_none()
                    && no_ext
                    && self.speak.is_none()
            }
        }
    }
}

#[derive(Debug, Deserialize)]
struct Envelope {
    commands: Vec<Command>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DisplayedReceipt {
    pub id: String,
    pub kind: String,
    pub original: bool,
    pub working: bool,
    pub card_suppressed: bool,
    pub result_action: String,
    pub signature: Option<String>,
    pub at: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub source_dir: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PomodoroStateSnapshot {
    pub phase: String,
    pub running: bool,
    pub paused: bool,
    pub remaining_seconds: u32,
    pub ends_at: Option<f64>,
    pub current_period: u32,
    pub total_periods: u32,
    pub work_minutes: u32,
    pub break_minutes: u32,
    pub long_break_minutes: u32,
    pub show_timer: bool,
    pub work_sound: String,
    pub break_sound: String,
    pub updated_at: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct IncomingInboxItem {
    pub command: Command,
    pub source_dir: String,
}

pub fn unix_now() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

fn expand_tilde(raw: &str) -> PathBuf {
    if raw == "~" {
        return dirs::home_dir().unwrap_or_else(|| PathBuf::from(raw));
    }
    if let Some(rest) = raw.strip_prefix("~/").or_else(|| raw.strip_prefix("~\\")) {
        if let Some(home) = dirs::home_dir() {
            return home.join(rest);
        }
    }
    PathBuf::from(raw)
}

pub fn primary_runtime_dir() -> PathBuf {
    if let Ok(raw) = std::env::var("DOTS_COMPANION_RUNTIME_DIR") {
        let trimmed = raw.trim();
        if !trimmed.is_empty() {
            return expand_tilde(trimmed);
        }
    }
    if cfg!(windows) {
        if let Some(appdata) = std::env::var_os("APPDATA") {
            let p = PathBuf::from(appdata);
            if !p.as_os_str().is_empty() {
                return p.join("dots-companion");
            }
        }
        if let Some(data_dir) = dirs::data_dir() {
            return data_dir.join("dots-companion");
        }
    }
    dirs::home_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join(".config")
        .join("dots-companion")
}

pub fn inbox_paths(primary: &Path) -> Vec<PathBuf> {
    let mut dirs = vec![primary.to_path_buf()];
    if let Some(home) = dirs::home_dir() {
        dirs.push(home.join(".config").join("dots-companion"));
    }
    if let Some(data_dir) = dirs::data_dir() {
        dirs.push(data_dir.join("dots-companion"));
    }
    let mut out = Vec::new();
    for dir in dirs {
        let p = dir.join("companion-inbox.json");
        if !out.iter().any(|existing: &PathBuf| existing == &p) {
            out.push(p);
        }
    }
    out
}

pub fn ensure_runtime_dir(dir: &Path) {
    let _ = fs::create_dir_all(dir);
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct FileStamp {
    len: u64,
    modified: Option<SystemTime>,
}

fn read_inbox_if_changed(
    path: &Path,
    stamps: &mut HashMap<PathBuf, FileStamp>,
) -> Option<Vec<Command>> {
    let meta = fs::symlink_metadata(path).ok()?;
    if !meta.file_type().is_file() || meta.len() > 4096 {
        return None;
    }
    let stamp = FileStamp {
        len: meta.len(),
        modified: meta.modified().ok(),
    };
    if stamps.get(path) == Some(&stamp) {
        return None;
    }
    let bytes = fs::read(path).ok()?;
    if bytes.is_empty() || bytes.len() > 4096 {
        return None;
    }
    let env: Envelope = serde_json::from_slice(&bytes).ok()?;
    if env.commands.len() > 4 {
        return None;
    }
    stamps.insert(path.to_path_buf(), stamp);
    let now = unix_now();
    let valid: Vec<Command> = env
        .commands
        .into_iter()
        .filter(|c| c.is_valid(now))
        .collect();
    Some(valid)
}

pub fn write_atomic_json<T: Serialize>(dir: &Path, filename: &str, value: &T) {
    if !dir.exists() && fs::create_dir_all(dir).is_err() {
        return;
    }
    let target = dir.join(filename);
    let tmp = dir.join(format!(".{}-{}.tmp", filename, Uuid::new_v4()));
    let Ok(bytes) = serde_json::to_vec_pretty(value) else {
        return;
    };
    if fs::write(&tmp, bytes).is_ok() {
        for attempt in 0..4 {
            match fs::rename(&tmp, &target) {
                Ok(_) => return,
                Err(_) if attempt < 3 => std::thread::sleep(Duration::from_millis(12)),
                Err(_) => {
                    let _ = fs::remove_file(&tmp);
                    return;
                }
            }
        }
    }
}

pub fn contained_download_file(name: &str, downloads_dir: &Path) -> Option<PathBuf> {
    if !valid_download_name(name) {
        return None;
    }
    let base = fs::canonicalize(downloads_dir).ok()?;
    let candidate = base.join(name);
    let link_meta = fs::symlink_metadata(&candidate).ok()?;
    if link_meta.file_type().is_symlink() || !link_meta.file_type().is_file() {
        return None;
    }
    let resolved = fs::canonicalize(&candidate).ok()?;
    if resolved.parent() == Some(base.as_path()) {
        Some(resolved)
    } else {
        None
    }
}

pub fn start_inbox_watcher(
    app: AppHandle,
    primary_dir: PathBuf,
    seen_store: Arc<Mutex<Vec<String>>>,
    pending_store: Arc<Mutex<Vec<IncomingInboxItem>>>,
    frontend_ready: Arc<std::sync::atomic::AtomicBool>,
    dots_enabled: Arc<std::sync::atomic::AtomicBool>,
) {
    ensure_runtime_dir(&primary_dir);
    let paths = inbox_paths(&primary_dir);

    std::thread::spawn(move || {
        let mut stamps: HashMap<PathBuf, FileStamp> = HashMap::new();

        let mut scan_all = || {
            if !dots_enabled.load(std::sync::atomic::Ordering::SeqCst) {
                return;
            }
            for p in &paths {
                if let Some(cmds) = read_inbox_if_changed(p, &mut stamps) {
                    let source_dir = p
                        .parent()
                        .map(|d| d.to_string_lossy().into_owned())
                        .unwrap_or_default();
                    let mut fresh_items = Vec::new();
                    if let Ok(mut seen) = seen_store.lock() {
                        for cmd in cmds {
                            let id = cmd.id.to_string().to_ascii_lowercase();
                            if !seen.iter().any(|s| s == &id) {
                                seen.push(id);
                                if seen.len() > 256 {
                                    let drain = seen.len() - 256;
                                    seen.drain(0..drain);
                                }
                                fresh_items.push(IncomingInboxItem {
                                    command: cmd,
                                    source_dir: source_dir.clone(),
                                });
                            }
                        }
                    }
                    if !fresh_items.is_empty() {
                        if frontend_ready.load(std::sync::atomic::Ordering::SeqCst) {
                            let _ = app.emit("companion://inbox-commands", fresh_items);
                        } else if let Ok(mut pending) = pending_store.lock() {
                            pending.extend(fresh_items);
                        }
                    }
                }
            }
        };

        let mut watcher: Option<RecommendedWatcher> = None;
        let mut rx_opt: Option<std::sync::mpsc::Receiver<notify::Result<notify::Event>>> = None;
        let mut watched_dirs: Vec<PathBuf> = Vec::new();

        let attach_missing = |watcher: &mut Option<RecommendedWatcher>, watched: &mut Vec<PathBuf>| {
            let Some(w) = watcher.as_mut() else { return };
            for p in &paths {
                if let Some(parent) = p.parent() {
                    if parent.is_dir()
                        && !watched.iter().any(|d| d == parent)
                        && w.watch(parent, RecursiveMode::NonRecursive).is_ok()
                    {
                        watched.push(parent.to_path_buf());
                    }
                }
            }
        };

        loop {
            if !dots_enabled.load(std::sync::atomic::Ordering::SeqCst) {
                if watcher.is_some() {
                    watcher = None;
                    rx_opt = None;
                    watched_dirs.clear();
                }
                std::thread::sleep(Duration::from_millis(600));
                continue;
            }

            if watcher.is_none() {
                let (tx, rx) = channel();
                watcher = RecommendedWatcher::new(tx, Config::default()).ok();
                rx_opt = Some(rx);
                watched_dirs.clear();
                attach_missing(&mut watcher, &mut watched_dirs);
                scan_all();
            }

            if let Some(ref rx) = rx_opt {
                match rx.recv_timeout(Duration::from_millis(1200)) {
                    Ok(_event) => {
                        std::thread::sleep(Duration::from_millis(25));
                        while rx.try_recv().is_ok() {}
                        if dots_enabled.load(std::sync::atomic::Ordering::SeqCst) {
                            attach_missing(&mut watcher, &mut watched_dirs);
                            scan_all();
                        }
                    }
                    Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {
                        if dots_enabled.load(std::sync::atomic::Ordering::SeqCst) {
                            attach_missing(&mut watcher, &mut watched_dirs);
                            scan_all();
                        }
                    }
                    Err(std::sync::mpsc::RecvTimeoutError::Disconnected) => {
                        watcher = None;
                        rx_opt = None;
                        watched_dirs.clear();
                    }
                }
            } else {
                std::thread::sleep(Duration::from_millis(800));
                scan_all();
            }
        }
    });
}
