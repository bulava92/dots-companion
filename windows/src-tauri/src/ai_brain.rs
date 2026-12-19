use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::Mutex;
use uuid::Uuid;

use crate::protocol::{ensure_runtime_dir, primary_runtime_dir, write_atomic_json};

#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

static PENDING_AI_ASK: Mutex<Option<AIAskLaunchPayload>> = Mutex::new(None);

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AIAskLaunchPayload {
    pub mode: String, // "plain" | "voice" | "clipboard" | "shelf"
    pub text: Option<String>,
    pub source_label: Option<String>,
    pub shelf_item_json: Option<String>,
}

pub fn set_pending_ai_ask(payload: AIAskLaunchPayload) {
    if let Ok(mut guard) = PENDING_AI_ASK.lock() {
        *guard = Some(payload);
    }
}

#[tauri::command]
pub fn ai_take_pending_ask() -> Option<AIAskLaunchPayload> {
    PENDING_AI_ASK.lock().ok().and_then(|mut g| g.take())
}

fn new_bg_cmd(program: &str) -> Command {
    let mut cmd = Command::new(program);
    #[cfg(target_os = "windows")]
    {
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    cmd
}

fn curl_bin() -> &'static str {
    #[cfg(target_os = "windows")]
    {
        "curl.exe"
    }
    #[cfg(not(target_os = "windows"))]
    {
        "curl"
    }
}

#[cfg(target_os = "windows")]
fn read_windows_system_proxy(url: &str) -> Option<String> {
    let key = windows_registry::CURRENT_USER
        .open(r"Software\Microsoft\Windows\CurrentVersion\Internet Settings")
        .ok()?;
    let enabled = key.get_u32("ProxyEnable").unwrap_or(0);
    if enabled == 0 {
        return None;
    }
    let raw = key.get_string("ProxyServer").ok()?;
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let want_https = url.to_ascii_lowercase().starts_with("https://");
    let chosen = if trimmed.contains('=') {
        let mut http_p: Option<&str> = None;
        let mut https_p: Option<&str> = None;
        let mut socks_p: Option<&str> = None;
        for part in trimmed.split(';') {
            let Some((k, v)) = part.split_once('=') else {
                continue;
            };
            let v = v.trim();
            if v.is_empty() {
                continue;
            }
            match k.trim().to_ascii_lowercase().as_str() {
                "https" => https_p = Some(v),
                "http" => http_p = Some(v),
                "socks" => socks_p = Some(v),
                _ => {}
            }
        }
        if want_https {
            https_p
                .or(http_p)
                .map(|s| s.to_string())
                .or_else(|| socks_p.map(|s| if s.contains("://") { s.to_string() } else { format!("socks5h://{s}") }))
        } else {
            http_p
                .or(https_p)
                .map(|s| s.to_string())
                .or_else(|| socks_p.map(|s| if s.contains("://") { s.to_string() } else { format!("socks5h://{s}") }))
        }
    } else {
        Some(trimmed.to_string())
    }?;
    if chosen.contains("://") {
        Some(chosen)
    } else {
        Some(format!("http://{chosen}"))
    }
}

pub(crate) fn configure_curl_network(cmd: &mut Command, url: &str) {
    cmd.arg("--connect-timeout").arg("15");
    #[cfg(target_os = "windows")]
    {
        // Windows curl.exe uses Schannel: HTTP/2 + CRL revocation + broken IPv6 are
        // the main causes of `curl: (35) Recv failure: Connection was reset` & stalls.
        cmd.arg("--http1.1").arg("--ssl-no-revoke").arg("-4");
    }
    let lower = url.to_ascii_lowercase();
    let is_local = lower.contains("://127.0.0.1")
        || lower.contains("://localhost")
        || lower.contains("://[::1]");
    if is_local {
        cmd.arg("--noproxy").arg("*");
        return;
    }
    #[cfg(target_os = "windows")]
    {
        let has_env_proxy = ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"]
            .iter()
            .any(|k| std::env::var(k).map(|v| !v.trim().is_empty()).unwrap_or(false));
        if !has_env_proxy {
            if let Some(proxy) = read_windows_system_proxy(url) {
                cmd.arg("--proxy").arg(proxy);
            }
        }
    }
}

fn config_file_path() -> PathBuf {
    let dir = primary_runtime_dir();
    ensure_runtime_dir(&dir);
    dir.join("ai-config.json")
}

fn hooks_dir_path() -> PathBuf {
    let dir = primary_runtime_dir().join("hooks");
    let _ = fs::create_dir_all(&dir);
    dir
}

fn hook_py_path() -> PathBuf {
    hooks_dir_path().join("dots-agent-hook.py")
}

fn hook_exec_path() -> PathBuf {
    #[cfg(target_os = "windows")]
    {
        hooks_dir_path().join("dots-agent-hook.cmd")
    }
    #[cfg(not(target_os = "windows"))]
    {
        hook_py_path()
    }
}

fn codex_chain_py_path() -> PathBuf {
    hooks_dir_path().join("dots-codex-notify-chain.py")
}

fn codex_chain_exec_path() -> PathBuf {
    #[cfg(target_os = "windows")]
    {
        hooks_dir_path().join("dots-codex-notify-chain.cmd")
    }
    #[cfg(not(target_os = "windows"))]
    {
        codex_chain_py_path()
    }
}

fn codex_prev_backup_path() -> PathBuf {
    hooks_dir_path().join("codex-prev-notify.txt")
}

#[tauri::command]
pub fn ai_read_config() -> Option<String> {
    fs::read_to_string(config_file_path()).ok()
}

#[tauri::command]
pub fn ai_write_config(json_text: String) -> Result<(), String> {
    let path = config_file_path();
    let tmp = path.with_extension("json.tmp");
    fs::write(&tmp, json_text.as_bytes()).map_err(|e| e.to_string())?;
    fs::rename(&tmp, &path).map_err(|e| e.to_string())?;
    Ok(())
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DetectedProviderKey {
    pub key: String,
    pub source: String,
}

#[tauri::command]
pub fn ai_detect_external_keys() -> HashMap<String, DetectedProviderKey> {
    let mut out = HashMap::new();
    let specs: &[(&str, &[&str], &[&str])] = &[
        ("deepseek", &["DEEPSEEK_API_KEY"], &[".config/deepseek/config.json"]),
        ("openai", &["OPENAI_API_KEY"], &[".config/openai/config.json"]),
        ("gemini", &["GEMINI_API_KEY", "GOOGLE_API_KEY"], &[".config/gemini/config.json"]),
        (
            "claude",
            &["ANTHROPIC_API_KEY", "CLAUDE_API_KEY"],
            &[".config/anthropic/config.json", ".config/claude/config.json"],
        ),
        ("custom", &["CUSTOM_LLM_API_KEY", "OPENROUTER_API_KEY"], &[]),
    ];

    let home = dirs::home_dir();
    for (provider, env_vars, rel_paths) in specs {
        let mut found: Option<DetectedProviderKey> = None;

        if let Some(ref home_dir) = home {
            for rel in *rel_paths {
                let p = home_dir.join(rel);
                if let Ok(raw) = fs::read_to_string(&p) {
                    if let Ok(val) = serde_json::from_str::<Value>(&raw) {
                        for field in ["api_key", "apiKey", "key", "token"] {
                            if let Some(s) = val.get(field).and_then(|v| v.as_str()) {
                                let trimmed = s.trim();
                                if !trimmed.is_empty() {
                                    found = Some(DetectedProviderKey {
                                        key: trimmed.to_string(),
                                        source: format!("~/{rel}"),
                                    });
                                    break;
                                }
                            }
                        }
                    }
                }
                if found.is_some() {
                    break;
                }
            }
        }

        if found.is_none() {
            for env_name in *env_vars {
                if let Ok(val) = std::env::var(env_name) {
                    let trimmed = val.trim();
                    if !trimmed.is_empty() {
                        found = Some(DetectedProviderKey {
                            key: trimmed.to_string(),
                            source: format!("ENV {env_name}"),
                        });
                        break;
                    }
                }
            }
        }

        if let Some(item) = found {
            out.insert((*provider).to_string(), item);
        }
    }
    out
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AIHttpResponse {
    pub status: u16,
    pub body: String,
}

#[tauri::command]
pub async fn ai_http_request(
    url: String,
    method: String,
    headers: HashMap<String, String>,
    body: Option<String>,
) -> Result<AIHttpResponse, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let temp_dir = std::env::temp_dir();
        let req_id = Uuid::new_v4().to_string();
        let body_file = temp_dir.join(format!("dots-ai-body-{req_id}.json"));
        let hdr_file = temp_dir.join(format!("dots-ai-hdr-{req_id}.txt"));
        let out_file = temp_dir.join(format!("dots-ai-out-{req_id}.txt"));

        let mut cfg_lines = Vec::new();
        for (k, v) in &headers {
            let safe_v = v
                .replace(['\r', '\n'], "")
                .replace('\\', "\\\\")
                .replace('"', "\\\"");
            let safe_k = k.replace(['\r', '\n', ':'], "");
            cfg_lines.push(format!("header = \"{safe_k}: {safe_v}\""));
        }
        fs::write(&hdr_file, cfg_lines.join("\n")).map_err(|e| e.to_string())?;

        if let Some(ref b) = body {
            fs::write(&body_file, b.as_bytes()).map_err(|e| e.to_string())?;
        }

        let run_once = |force_tls12: bool| -> Result<std::process::Output, String> {
            let mut cmd = new_bg_cmd(curl_bin());
            cmd.arg("-sS")
                .arg("--max-time")
                .arg("60")
                .arg("-X")
                .arg(method.to_uppercase())
                .arg("-K")
                .arg(&hdr_file)
                .arg("-o")
                .arg(&out_file)
                .arg("-w")
                .arg("%{http_code}");
            configure_curl_network(&mut cmd, &url);
            if force_tls12 {
                cmd.arg("--tlsv1.2").arg("--tls-max").arg("1.2");
            }
            if body.is_some() {
                cmd.arg("--data-binary").arg(format!("@{}", body_file.display()));
            }
            cmd.arg(&url);
            cmd.output().map_err(|e| format!("curl failed: {e}"))
        };

        let mut output = run_once(false)?;
        if !output.status.success() && output.status.code() == Some(35) {
            output = run_once(true)?;
        }
        let status_str = String::from_utf8_lossy(&output.stdout).trim().to_string();
        let status = status_str.parse::<u16>().unwrap_or(0);
        let resp_body = fs::read_to_string(&out_file).unwrap_or_else(|_| {
            String::from_utf8_lossy(&output.stderr).to_string()
        });

        let _ = fs::remove_file(&body_file);
        let _ = fs::remove_file(&hdr_file);
        let _ = fs::remove_file(&out_file);

        if status == 0 && !output.status.success() {
            return Err(format!(
                "Network error: {}",
                String::from_utf8_lossy(&output.stderr).trim()
            ));
        }
        Ok(AIHttpResponse {
            status,
            body: resp_body,
        })
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub async fn ai_http_transcribe(
    url: String,
    api_key: String,
    model: String,
    language: String,
    audio_base64: String,
    filename: String,
) -> Result<AIHttpResponse, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let bytes = decode_base64(&audio_base64).ok_or_else(|| "Invalid audio base64".to_string())?;
        let temp_dir = std::env::temp_dir();
        let req_id = Uuid::new_v4().to_string();
        let audio_file = temp_dir.join(format!("dots-ai-audio-{req_id}-{filename}"));
        let hdr_file = temp_dir.join(format!("dots-ai-thdr-{req_id}.txt"));
        let out_file = temp_dir.join(format!("dots-ai-tout-{req_id}.txt"));

        fs::write(&audio_file, &bytes).map_err(|e| e.to_string())?;
        let safe_key = api_key
            .trim()
            .replace(['\r', '\n'], "")
            .replace('\\', "\\\\")
            .replace('"', "\\\"");
        fs::write(&hdr_file, format!("header = \"Authorization: Bearer {safe_key}\"\n"))
            .map_err(|e| e.to_string())?;

        let mut cmd = new_bg_cmd(curl_bin());
        cmd.arg("-sS")
            .arg("--max-time")
            .arg("45")
            .arg("-K")
            .arg(&hdr_file)
            .arg("-F")
            .arg(format!("model={model}"))
            .arg("-F")
            .arg(format!("file=@{}", audio_file.display()))
            .arg("-o")
            .arg(&out_file)
            .arg("-w")
            .arg("%{http_code}");

        if !language.trim().is_empty() {
            cmd.arg("-F").arg(format!("language={}", language.trim()));
        }
        configure_curl_network(&mut cmd, &url);
        cmd.arg(&url);

        let output = cmd.output().map_err(|e| format!("curl failed: {e}"))?;
        let status = String::from_utf8_lossy(&output.stdout)
            .trim()
            .parse::<u16>()
            .unwrap_or(0);
        let resp_body = fs::read_to_string(&out_file)
            .unwrap_or_else(|_| String::from_utf8_lossy(&output.stderr).to_string());

        let _ = fs::remove_file(&audio_file);
        let _ = fs::remove_file(&hdr_file);
        let _ = fs::remove_file(&out_file);

        Ok(AIHttpResponse {
            status,
            body: resp_body,
        })
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub fn ai_read_clipboard_text() -> Option<String> {
    #[cfg(target_os = "windows")]
    {
        let out = new_bg_cmd("powershell.exe")
            .args([
                "-NoProfile",
                "-NonInteractive",
                "-Command",
                "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; Get-Clipboard -Raw",
            ])
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        let s = String::from_utf8_lossy(&out.stdout).trim().to_string();
        if s.is_empty() { None } else { Some(s) }
    }
    #[cfg(not(target_os = "windows"))]
    {
        let out = Command::new("pbpaste").output().ok()?;
        let s = String::from_utf8_lossy(&out.stdout).trim().to_string();
        if s.is_empty() { None } else { Some(s) }
    }
}

#[tauri::command]
pub async fn ai_read_clipboard_image() -> Option<String> {
    tauri::async_runtime::spawn_blocking(move || {
        #[cfg(target_os = "windows")]
        {
            let script = r#"
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$img = [System.Windows.Forms.Clipboard]::GetImage()
if ($null -ne $img) {
  $ms = New-Object System.IO.MemoryStream
  $img.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
  [Convert]::ToBase64String($ms.ToArray())
  $ms.Dispose()
  $img.Dispose()
} elseif ([System.Windows.Forms.Clipboard]::ContainsFileDropList()) {
  $files = [System.Windows.Forms.Clipboard]::GetFileDropList()
  foreach ($f in $files) {
    if ([System.IO.File]::Exists($f)) {
      $ext = [System.IO.Path]::GetExtension($f).ToLowerInvariant()
      if ($ext -in @('.png','.jpg','.jpeg','.webp','.gif','.bmp')) {
        $info = New-Object System.IO.FileInfo($f)
        if ($info.Length -gt 0 -and $info.Length -le 12582912) {
          [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($f))
          break
        }
      }
    }
  }
}
"#;
            let out = new_bg_cmd("powershell.exe")
                .args(["-NoProfile", "-NonInteractive", "-STA", "-Command", script])
                .output()
                .ok()?;
            if !out.status.success() {
                return None;
            }
            let s = String::from_utf8_lossy(&out.stdout).trim().to_string();
            if s.is_empty() { None } else { Some(s) }
        }
        #[cfg(not(target_os = "windows"))]
        {
            None
        }
    })
    .await
    .ok()
    .flatten()
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AIFileAttachmentPayload {
    pub filename: String,
    pub mime_type: String,
    pub base64_data: Option<String>,
    pub extracted_text: Option<String>,
}

#[tauri::command]
pub fn ai_read_file_attachment(path: String) -> Option<AIFileAttachmentPayload> {
    let p = PathBuf::from(&path);
    if !p.is_file() {
        return None;
    }
    let filename = p.file_name()?.to_string_lossy().to_string();
    let ext = p
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_lowercase();

    let mime = match ext.as_str() {
        "png" => Some("image/png"),
        "jpg" | "jpeg" => Some("image/jpeg"),
        "webp" => Some("image/webp"),
        "gif" => Some("image/gif"),
        "bmp" => Some("image/bmp"),
        "pdf" => Some("application/pdf"),
        _ => None,
    };

    if let Some(m) = mime {
        let meta = fs::metadata(&p).ok()?;
        if meta.len() <= 4 * 1024 * 1024 {
            let bytes = fs::read(&p).ok()?;
            return Some(AIFileAttachmentPayload {
                filename,
                mime_type: m.to_string(),
                base64_data: Some(encode_base64(&bytes)),
                extracted_text: None,
            });
        }
    }

    if let Ok(meta) = fs::metadata(&p) {
        if meta.len() <= 512 * 1024 {
            if let Ok(bytes) = fs::read(&p) {
                if let Ok(text) = String::from_utf8(bytes) {
                    let clipped: String = text.chars().take(24_000).collect();
                    return Some(AIFileAttachmentPayload {
                        filename,
                        mime_type: "text/plain".to_string(),
                        base64_data: None,
                        extracted_text: Some(clipped),
                    });
                }
            }
        }
    }

    Some(AIFileAttachmentPayload {
        filename: filename.clone(),
        mime_type: "application/octet-stream".to_string(),
        base64_data: None,
        extracted_text: Some(format!("File: {filename} ({path})")),
    })
}

#[tauri::command]
pub fn ai_emit_commands(commands: Value) -> Result<(), String> {
    let dir = primary_runtime_dir();
    ensure_runtime_dir(&dir);
    let envelope = json!({ "commands": commands });
    write_atomic_json(&dir, "companion-inbox.json", &envelope);
    Ok(())
}

// MARK: - Local Subscription CLIs (AGY / Claude Code / Codex)

fn find_cli_binary(provider: &str, custom_path: Option<&str>) -> Option<String> {
    if let Some(cp) = custom_path {
        let trimmed = cp.trim();
        if !trimmed.is_empty() && Path::new(trimmed).exists() {
            return Some(trimmed.to_string());
        }
    }
    let bin = match provider {
        "agy_cli" => "agy",
        "claude_cli" => "claude",
        "codex_cli" => "codex",
        _ => return None,
    };

    #[cfg(target_os = "windows")]
    {
        if let Ok(out) = new_bg_cmd("where.exe").arg(bin).output() {
            if out.status.success() {
                if let Some(first) = String::from_utf8_lossy(&out.stdout)
                    .lines()
                    .map(|l| l.trim())
                    .find(|l| !l.is_empty() && Path::new(l).exists())
                {
                    return Some(first.to_string());
                }
            }
        }
        if let Some(home) = dirs::home_dir() {
            let candidates = [
                home.join(".local").join("bin").join(format!("{bin}.exe")),
                home.join(".local").join("bin").join(format!("{bin}.cmd")),
                home.join("AppData").join("Roaming").join("npm").join(format!("{bin}.cmd")),
            ];
            for c in candidates {
                if c.exists() {
                    return Some(c.display().to_string());
                }
            }
        }
        None
    }

    #[cfg(not(target_os = "windows"))]
    {
        if let Some(home) = dirs::home_dir() {
            for dir in [
                home.join(".local/bin"),
                PathBuf::from("/opt/homebrew/bin"),
                PathBuf::from("/usr/local/bin"),
            ] {
                let cand = dir.join(bin);
                if cand.exists() {
                    return Some(cand.display().to_string());
                }
            }
        }
        None
    }
}

#[tauri::command]
pub fn ai_detect_cli_binaries() -> HashMap<String, String> {
    let mut out = HashMap::new();
    for p in ["agy_cli", "claude_cli", "codex_cli"] {
        if let Some(path) = find_cli_binary(p, None) {
            out.insert(p.to_string(), path);
        }
    }
    out
}

#[tauri::command]
pub async fn ai_cli_fetch_models(
    provider: String,
    custom_path: Option<String>,
) -> Result<Vec<String>, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let bin = find_cli_binary(&provider, custom_path.as_deref())
            .ok_or_else(|| format!("CLI binary for {provider} not found"))?;
        if provider == "agy_cli" {
            let out = new_bg_cmd(&bin)
                .arg("models")
                .output()
                .map_err(|e| format!("Failed to run agy models: {e}"))?;
            if !out.status.success() {
                return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
            }
            let ids: Vec<String> = String::from_utf8_lossy(&out.stdout)
                .lines()
                .filter_map(|line| {
                    let t = line.trim();
                    if t.is_empty() || t.to_lowercase().starts_with("fetching") {
                        return None;
                    }
                    let first = t.split_whitespace().next()?;
                    if first.contains('-') {
                        Some(first.to_string())
                    } else {
                        None
                    }
                })
                .collect();
            return Ok(ids);
        }
        let out = new_bg_cmd(&bin)
            .arg("--version")
            .output()
            .map_err(|e| format!("Failed to run CLI: {e}"))?;
        if !out.status.success() {
            return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
        }
        if provider == "codex_cli" {
            if let Some(home) = dirs::home_dir() {
                let cache = home.join(".codex").join("models_cache.json");
                if let Ok(raw) = fs::read_to_string(cache) {
                    if let Ok(val) = serde_json::from_str::<Value>(&raw) {
                        if let Some(arr) = val.get("models").and_then(|v| v.as_array()) {
                            let mut slugs: Vec<String> = vec!["default".to_string()];
                            for m in arr {
                                if let Some(s) = m.get("slug").or_else(|| m.get("id")).and_then(|v| v.as_str()) {
                                    if !s.is_empty() && s != "codex-auto-review" && s != "gpt-reserve" {
                                        slugs.push(s.to_string());
                                    }
                                }
                            }
                            if slugs.len() > 1 {
                                return Ok(slugs);
                            }
                        }
                    }
                }
            }
        }
        Ok(Vec::new())
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub async fn ai_cli_ask(
    provider: String,
    model: String,
    prompt: String,
    image_base64: Option<String>,
    custom_path: Option<String>,
) -> Result<String, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let bin = find_cli_binary(&provider, custom_path.as_deref())
            .ok_or_else(|| format!("CLI binary for {provider} not found"))?;
        let temp_dir = std::env::temp_dir();
        let req_id = Uuid::new_v4().to_string();
        let mut temp_files: Vec<PathBuf> = Vec::new();

        let img_path = if let Some(b64) = image_base64 {
            if let Some(bytes) = decode_base64(&b64) {
                let p = temp_dir.join(format!("dots-cli-img-{req_id}.jpg"));
                if fs::write(&p, &bytes).is_ok() {
                    temp_files.push(p.clone());
                    Some(p.display().to_string())
                } else {
                    None
                }
            } else {
                None
            }
        } else {
            None
        };

        let mut full_prompt = prompt;
        if let Some(ref ip) = img_path {
            if provider != "codex_cli" {
                full_prompt.push_str(&format!("\n\nAttached image file path: {ip}"));
            }
        }

        let mut cmd = new_bg_cmd(&bin);
        let mut codex_out: Option<PathBuf> = None;
        let clean_model = model.trim();

        match provider.as_str() {
            "agy_cli" => {
                cmd.args([
                    "-p",
                    &full_prompt,
                    "--output-format",
                    "text",
                    "--disable-slash-commands",
                    "--print-timeout",
                    "90s",
                ]);
                if !clean_model.is_empty() && clean_model != "default" {
                    cmd.args(["--model", clean_model]);
                }
            }
            "claude_cli" => {
                cmd.args([
                    "-p",
                    &full_prompt,
                    "--output-format",
                    "text",
                    "--no-session-persistence",
                ]);
                if !clean_model.is_empty() && clean_model != "default" {
                    cmd.args(["--model", clean_model]);
                }
            }
            "codex_cli" => {
                let out_path = temp_dir.join(format!("dots-codex-out-{req_id}.txt"));
                temp_files.push(out_path.clone());
                cmd.args([
                    "exec",
                    "--skip-git-repo-check",
                    "--color",
                    "never",
                    "-o",
                    &out_path.display().to_string(),
                ]);
                if !clean_model.is_empty() && clean_model != "default" {
                    cmd.args(["-m", clean_model]);
                }
                if let Some(ref ip) = img_path {
                    cmd.args(["-i", ip]);
                }
                cmd.arg(&full_prompt);
                codex_out = Some(out_path);
            }
            _ => return Err(format!("Unsupported CLI provider: {provider}")),
        }

        let output = cmd.output().map_err(|e| format!("CLI exec error: {e}"))?;
        let text = if let Some(ref cp) = codex_out {
            fs::read_to_string(cp)
                .ok()
                .filter(|s| !s.trim().is_empty())
                .unwrap_or_else(|| String::from_utf8_lossy(&output.stdout).to_string())
        } else {
            String::from_utf8_lossy(&output.stdout).to_string()
        };
        let stderr = String::from_utf8_lossy(&output.stderr).trim().to_string();

        for f in temp_files {
            let _ = fs::remove_file(f);
        }

        let trimmed = text.trim().to_string();
        if !output.status.success() && trimmed.is_empty() {
            return Err(if stderr.is_empty() {
                format!("CLI exited with status {}", output.status)
            } else {
                stderr.chars().take(280).collect()
            });
        }
        Ok(trimmed)
    })
    .await
    .map_err(|e| e.to_string())?
}

// MARK: - Coding Agent Hooks (Windows + cross-platform)

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AIHooksStatus {
    pub script_installed: bool,
    pub script_path: String,
    pub claude_installed: bool,
    pub codex_installed: bool,
    pub codex_has_foreign_notify: bool,
    pub universal_cli_snippet: String,
}

fn ensure_hook_scripts() -> Result<PathBuf, String> {
    let py_path = hook_py_path();
    fs::write(&py_path, HOOK_SCRIPT_PY.as_bytes()).map_err(|e| e.to_string())?;
    #[cfg(target_os = "windows")]
    {
        let cmd_path = hook_exec_path();
        let cmd_body = "@echo off\r\npython \"%~dp0dots-agent-hook.py\" %*\r\n";
        fs::write(&cmd_path, cmd_body.as_bytes()).map_err(|e| e.to_string())?;
        Ok(cmd_path)
    }
    #[cfg(not(target_os = "windows"))]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(&py_path, fs::Permissions::from_mode(0o755));
        Ok(py_path)
    }
}

fn claude_settings_path() -> Option<PathBuf> {
    dirs::home_dir().map(|h| h.join(".claude").join("settings.json"))
}

fn codex_config_path() -> Option<PathBuf> {
    dirs::home_dir().map(|h| h.join(".codex").join("config.toml"))
}

fn claude_entry_has_dots(entry: &Value) -> bool {
    entry
        .get("hooks")
        .and_then(|v| v.as_array())
        .map(|arr| {
            arr.iter().any(|h| {
                h.get("command")
                    .and_then(|c| c.as_str())
                    .map(|s| s.contains("dots-agent-hook"))
                    .unwrap_or(false)
            })
        })
        .unwrap_or(false)
}

#[tauri::command]
pub fn ai_hooks_status() -> AIHooksStatus {
    let exec = hook_exec_path();
    let script_installed = exec.exists() && hook_py_path().exists();

    let claude_installed = claude_settings_path()
        .and_then(|p| fs::read_to_string(p).ok())
        .and_then(|raw| serde_json::from_str::<Value>(&raw).ok())
        .and_then(|root| root.get("hooks").cloned())
        .map(|hooks| {
            ["Stop", "Notification"].iter().any(|k| {
                hooks
                    .get(*k)
                    .and_then(|v| v.as_array())
                    .map(|arr| arr.iter().any(claude_entry_has_dots))
                    .unwrap_or(false)
            })
        })
        .unwrap_or(false);

    let (codex_installed, codex_has_foreign_notify) = codex_config_path()
        .and_then(|p| fs::read_to_string(p).ok())
        .map(|raw| {
            if raw.contains("dots-agent-hook") || raw.contains("dots-codex-notify-chain") {
                (true, false)
            } else {
                let foreign = raw.lines().any(|line| {
                    let t = line.trim();
                    t.starts_with("notify ") || t.starts_with("notify=")
                });
                (false, foreign)
            }
        })
        .unwrap_or((false, false));

    let script_path = exec.display().to_string();
    let universal_cli_snippet = format!(
        "\"{script_path}\" --agent \"Antigravity\" --event done --message \"Задача готова\""
    );

    AIHooksStatus {
        script_installed,
        script_path,
        claude_installed,
        codex_installed,
        codex_has_foreign_notify,
        universal_cli_snippet,
    }
}

#[tauri::command]
pub fn ai_hooks_install_claude() -> Result<AIHooksStatus, String> {
    let exec = ensure_hook_scripts()?;
    let path = claude_settings_path().ok_or("Home directory not found")?;
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let mut root: Value = if let Ok(raw) = fs::read_to_string(&path) {
        let _ = fs::write(path.with_extension("json.dots-backup"), &raw);
        serde_json::from_str(&raw).unwrap_or_else(|_| json!({}))
    } else {
        json!({})
    };

    if !root.is_object() {
        root = json!({});
    }
    let cmd_str = exec.display().to_string();
    let hooks_obj = root
        .as_object_mut()
        .unwrap()
        .entry("hooks")
        .or_insert_with(|| json!({}));
    if !hooks_obj.is_object() {
        *hooks_obj = json!({});
    }

    for ev in ["Stop", "Notification"] {
        let arr = hooks_obj
            .as_object_mut()
            .unwrap()
            .entry(ev)
            .or_insert_with(|| json!([]));
        if let Some(list) = arr.as_array_mut() {
            list.retain(|e| !claude_entry_has_dots(e));
            list.push(json!({
                "matcher": "",
                "hooks": [{ "type": "command", "command": cmd_str }]
            }));
        }
    }

    let formatted = serde_json::to_string_pretty(&root).map_err(|e| e.to_string())?;
    fs::write(&path, formatted).map_err(|e| e.to_string())?;
    Ok(ai_hooks_status())
}

#[tauri::command]
pub fn ai_hooks_uninstall_claude() -> Result<AIHooksStatus, String> {
    let Some(path) = claude_settings_path() else {
        return Ok(ai_hooks_status());
    };
    let Ok(raw) = fs::read_to_string(&path) else {
        return Ok(ai_hooks_status());
    };
    let Ok(mut root) = serde_json::from_str::<Value>(&raw) else {
        return Ok(ai_hooks_status());
    };
    if let Some(hooks) = root.get_mut("hooks").and_then(|v| v.as_object_mut()) {
        for ev in ["Stop", "Notification", "PermissionRequest"] {
            if let Some(list) = hooks.get_mut(ev).and_then(|v| v.as_array_mut()) {
                list.retain(|e| !claude_entry_has_dots(e));
            }
            if hooks
                .get(ev)
                .and_then(|v| v.as_array())
                .map(|a| a.is_empty())
                .unwrap_or(false)
            {
                hooks.remove(ev);
            }
        }
    }
    if root
        .get("hooks")
        .and_then(|v| v.as_object())
        .map(|m| m.is_empty())
        .unwrap_or(false)
    {
        root.as_object_mut().map(|m| m.remove("hooks"));
    }
    let formatted = serde_json::to_string_pretty(&root).map_err(|e| e.to_string())?;
    fs::write(&path, formatted).map_err(|e| e.to_string())?;
    Ok(ai_hooks_status())
}

#[tauri::command]
pub fn ai_hooks_install_codex() -> Result<AIHooksStatus, String> {
    let exec = ensure_hook_scripts()?;
    let path = codex_config_path().ok_or("Home directory not found")?;
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let existing = fs::read_to_string(&path).unwrap_or_default();
    if existing.contains("dots-agent-hook") || existing.contains("dots-codex-notify-chain") {
        return Ok(ai_hooks_status());
    }
    if !existing.is_empty() {
        let _ = fs::write(path.with_extension("toml.dots-backup"), &existing);
    }

    let lines: Vec<String> = existing.lines().map(|l| l.to_string()).collect();
    if let Some(idx) = lines.iter().position(|l| {
        let t = l.trim();
        t.starts_with("notify ") || t.starts_with("notify=")
    }) {
        let orig_line = lines[idx].clone();
        fs::write(codex_prev_backup_path(), &orig_line).map_err(|e| e.to_string())?;
        let escaped_orig = orig_line.replace('\\', "\\\\").replace('"', "\\\"");
        let escaped_hook = exec.display().to_string().replace('\\', "\\\\").replace('"', "\\\"");
        let chain_py = format!(
            "#!/usr/bin/env python3\nimport ast, subprocess, sys\nORIG_LINE = \"{escaped_orig}\"\nDOTS_HOOK = \"{escaped_hook}\"\neq = ORIG_LINE.find('=')\ncmd = []\nif eq >= 0:\n    try:\n        v = ast.literal_eval(ORIG_LINE[eq+1:].strip())\n        if isinstance(v, list): cmd = [str(x) for x in v]\n    except Exception: pass\nargs = sys.argv[1:]\nif cmd:\n    try: subprocess.Popen(cmd + args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)\n    except Exception: pass\ntry: subprocess.run([DOTS_HOOK] + args, check=False)\nexcept Exception: pass\n"
        );
        fs::write(codex_chain_py_path(), chain_py.as_bytes()).map_err(|e| e.to_string())?;
        let chain_exec = codex_chain_exec_path();
        #[cfg(target_os = "windows")]
        {
            fs::write(&chain_exec, "@echo off\r\npython \"%~dp0dots-codex-notify-chain.py\" %*\r\n")
                .map_err(|e| e.to_string())?;
        }
        let mut updated = lines;
        let escaped_chain = chain_exec.display().to_string().replace('\\', "\\\\");
        updated[idx] = format!("notify = [\"{escaped_chain}\"]");
        fs::write(&path, updated.join("\n") + "\n").map_err(|e| e.to_string())?;
        return Ok(ai_hooks_status());
    }

    let escaped_exec = exec.display().to_string().replace('\\', "\\\\");
    let notify_line = format!("notify = [\"{escaped_exec}\"]");
    let mut updated = Vec::new();
    let mut inserted = false;
    for line in lines {
        if !inserted && line.trim().starts_with('[') {
            updated.push(notify_line.clone());
            updated.push(String::new());
            inserted = true;
        }
        updated.push(line);
    }
    if !inserted {
        updated.push(notify_line);
    }
    fs::write(&path, updated.join("\n") + "\n").map_err(|e| e.to_string())?;
    Ok(ai_hooks_status())
}

#[tauri::command]
pub fn ai_hooks_uninstall_codex() -> Result<AIHooksStatus, String> {
    let Some(path) = codex_config_path() else {
        return Ok(ai_hooks_status());
    };
    let Ok(existing) = fs::read_to_string(&path) else {
        return Ok(ai_hooks_status());
    };
    let prev = fs::read_to_string(codex_prev_backup_path())
        .ok()
        .map(|s| s.trim().to_string());
    let mut out = Vec::new();
    for line in existing.lines() {
        if line.contains("dots-codex-notify-chain") {
            if let Some(ref p) = prev {
                if !p.is_empty() {
                    out.push(p.clone());
                }
            }
        } else if line.contains("dots-agent-hook") {
            continue;
        } else {
            out.push(line.to_string());
        }
    }
    fs::write(&path, out.join("\n") + "\n").map_err(|e| e.to_string())?;
    let _ = fs::remove_file(codex_chain_py_path());
    let _ = fs::remove_file(codex_chain_exec_path());
    let _ = fs::remove_file(codex_prev_backup_path());
    Ok(ai_hooks_status())
}

#[tauri::command]
pub fn ai_hooks_send_test() -> Result<(), String> {
    let _ = ensure_hook_scripts()?;
    let now = crate::protocol::unix_now();
    let commands = json!([
        { "id": Uuid::new_v4().to_string(), "kind": "confetti", "expiresAt": now + 12.0 },
        {
            "id": Uuid::new_v4().to_string(),
            "kind": "card",
            "text": "Coding Agent\nСборка и тесты прошли успешно — можно смотреть результат!",
            "style": "result",
            "expiresAt": now + 45.0
        }
    ]);
    ai_emit_commands(commands)
}

// MARK: - Minimal Base64 helpers (no extra crates)

fn encode_base64(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity((input.len() + 2) / 3 * 4);
    for chunk in input.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = if chunk.len() > 1 { chunk[1] as u32 } else { 0 };
        let b2 = if chunk.len() > 2 { chunk[2] as u32 } else { 0 };
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((n >> 18) & 63) as usize] as char);
        out.push(TABLE[((n >> 12) & 63) as usize] as char);
        out.push(if chunk.len() > 1 { TABLE[((n >> 6) & 63) as usize] as char } else { '=' });
        out.push(if chunk.len() > 2 { TABLE[(n & 63) as usize] as char } else { '=' });
    }
    out
}

fn decode_base64(input: &str) -> Option<Vec<u8>> {
    let clean: Vec<u8> = input
        .bytes()
        .filter(|b| !b.is_ascii_whitespace())
        .collect();
    if clean.len() % 4 != 0 {
        return None;
    }
    fn val(b: u8) -> Option<u32> {
        match b {
            b'A'..=b'Z' => Some((b - b'A') as u32),
            b'a'..=b'z' => Some((b - b'a' + 26) as u32),
            b'0'..=b'9' => Some((b - b'0' + 52) as u32),
            b'+' => Some(62),
            b'/' => Some(63),
            _ => None,
        }
    }
    let mut out = Vec::with_capacity(clean.len() / 4 * 3);
    for chunk in clean.chunks(4) {
        let a = val(chunk[0])?;
        let b = val(chunk[1])?;
        let c = if chunk[2] == b'=' { 0 } else { val(chunk[2])? };
        let d = if chunk[3] == b'=' { 0 } else { val(chunk[3])? };
        let n = (a << 18) | (b << 12) | (c << 6) | d;
        out.push(((n >> 16) & 0xff) as u8);
        if chunk[2] != b'=' {
            out.push(((n >> 8) & 0xff) as u8);
        }
        if chunk[3] != b'=' {
            out.push((n & 0xff) as u8);
        }
    }
    Some(out)
}

const HOOK_SCRIPT_PY: &str = r#"#!/usr/bin/env python3
import argparse, json, os, sys, tempfile, time, uuid

def runtime_dir():
    env_dir = os.environ.get("DOTS_COMPANION_RUNTIME_DIR", "").strip()
    if env_dir:
        return os.path.expanduser(env_dir)
    if sys.platform == "win32":
        appdata = os.environ.get("APPDATA") or os.path.expanduser("~")
        return os.path.join(appdata, "dots-companion")
    return os.path.expanduser("~/.config/dots-companion")

RUNTIME_DIR = runtime_dir()
INBOX_PATH = os.path.join(RUNTIME_DIR, "companion-inbox.json")
AI_CONFIG_PATH = os.path.join(RUNTIME_DIR, "ai-config.json")

def load_ai_config():
    try:
        with open(AI_CONFIG_PATH, "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}

def write_inbox(commands):
    os.makedirs(RUNTIME_DIR, exist_ok=True)
    payload = json.dumps({"commands": commands}, ensure_ascii=False, indent=2)
    fd, tmp_path = tempfile.mkstemp(prefix=".inbox-", suffix=".tmp", dir=RUNTIME_DIR)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(payload)
        os.replace(tmp_path, INBOX_PATH)
    except Exception:
        try: os.unlink(tmp_path)
        except OSError: pass

def read_stdin_json():
    try:
        if sys.stdin.isatty(): return None
        raw = sys.stdin.read().strip()
        return json.loads(raw) if raw else None
    except Exception:
        return None

def main():
    p = argparse.ArgumentParser()
    p.add_argument("--agent", default="")
    p.add_argument("--event", default="")
    p.add_argument("--title", default="")
    p.add_argument("--message", default="")
    p.add_argument("positional", nargs="*")
    a = p.parse_args()
    cfg = load_ai_config()
    if cfg.get("agentHooksEnabled") is False:
        return 0
    agent, event, msg, proj = a.agent.strip(), a.event.strip().lower(), a.message.strip(), ""
    if a.positional and not msg:
        raw = a.positional[0].strip()
        if raw.startswith("{"):
            try:
                d = json.loads(raw)
                agent = agent or "Codex"
                ev = str(d.get("type", "")).lower()
                event = event or ("done" if "complete" in ev else "attention" if "input" in ev else "done")
                cwd = str(d.get("cwd", "") or "")
                proj = os.path.basename(cwd.rstrip("/\\")) if cwd else ""
                msg = str(d.get("last-assistant-message") or d.get("message") or "").strip()
            except Exception:
                msg = raw
        else:
            msg = " ".join(a.positional)
    if not msg and not event:
        sd = read_stdin_json()
        if isinstance(sd, dict):
            agent = agent or "Claude Code"
            he = str(sd.get("hook_event_name", "")).lower()
            cwd = str(sd.get("cwd", "") or "")
            proj = os.path.basename(cwd.rstrip("/\\")) if cwd else ""
            event = "done" if he == "stop" else "attention" if he in ("notification", "permissionrequest") else "done"
            msg = str(sd.get("last_assistant_message") or sd.get("message") or ("Задача завершена" if event == "done" else "Ждёт твоего ответа")).strip()
    agent = agent or "Agent"
    event = event or "done"
    prefix = a.title.strip() or (f"{agent} · {proj}" if proj else agent)
    clean = " ".join((msg or "Готово").split())
    if len(clean) > 220: clean = clean[:217] + "…"
    now = time.time()
    style, eff = ("important", "hop") if event == "error" else ("reminder", "wink") if event == "attention" else ("result", "confetti")
    write_inbox([
        {"id": str(uuid.uuid4()), "kind": eff, "expiresAt": now + 12},
        {"id": str(uuid.uuid4()), "kind": "card", "text": f"{prefix}\n{clean}", "style": style, "expiresAt": now + 45},
    ])
    return 0

if __name__ == "__main__":
    sys.exit(main())
"#;

#[allow(dead_code)]
fn _touch_path(_p: &Path) {}
