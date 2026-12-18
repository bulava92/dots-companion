use serde::Serialize;
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

#[cfg(target_os = "windows")]
fn configure_hidden(cmd: &mut Command) {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    cmd.creation_flags(CREATE_NO_WINDOW);
}

#[cfg(not(target_os = "windows"))]
fn configure_hidden(_cmd: &mut Command) {}

fn home_dir() -> PathBuf {
    if let Ok(p) = std::env::var("USERPROFILE") {
        if !p.trim().is_empty() {
            return PathBuf::from(p);
        }
    }
    if let Ok(p) = std::env::var("HOME") {
        if !p.trim().is_empty() {
            return PathBuf::from(p);
        }
    }
    std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."))
}

fn expand_path(raw: &str) -> PathBuf {
    let trimmed = raw.trim();
    if trimmed == "~" {
        return home_dir();
    }
    if let Some(rest) = trimmed.strip_prefix("~/").or_else(|| trimmed.strip_prefix("~\\")) {
        return home_dir().join(rest);
    }
    if trimmed.to_ascii_lowercase().starts_with("%userprofile%") {
        let rest = &trimmed["%userprofile%".len()..];
        let rest = rest.trim_start_matches(['\\', '/']);
        return if rest.is_empty() {
            home_dir()
        } else {
            home_dir().join(rest)
        };
    }
    PathBuf::from(trimmed)
}

fn clip_utf8(text: &str, max_bytes: usize) -> (String, bool) {
    if text.len() <= max_bytes {
        return (text.to_string(), false);
    }
    let mut end = max_bytes;
    while end > 0 && !text.is_char_boundary(end) {
        end -= 1;
    }
    (format!("{}\n…[truncated]", &text[..end]), true)
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PowerShellResult {
    pub ok: bool,
    pub exit_code: i32,
    pub timed_out: bool,
    pub stdout: String,
    pub stderr: String,
    pub truncated: bool,
}

fn run_command_with_timeout(
    mut cmd: Command,
    timeout_secs: u64,
    max_stdout: usize,
    max_stderr: usize,
) -> Result<PowerShellResult, String> {
    configure_hidden(&mut cmd);
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    let mut child = cmd
        .spawn()
        .map_err(|e| format!("Failed to spawn process: {e}"))?;

    let mut out_pipe = child.stdout.take();
    let mut err_pipe = child.stderr.take();

    let out_handle = std::thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(ref mut p) = out_pipe {
            let _ = p.read_to_end(&mut buf);
        }
        buf
    });
    let err_handle = std::thread::spawn(move || {
        let mut buf = Vec::new();
        if let Some(ref mut p) = err_pipe {
            let _ = p.read_to_end(&mut buf);
        }
        buf
    });

    let deadline = Instant::now() + Duration::from_secs(timeout_secs);
    let mut timed_out = false;
    let exit_code: i32;

    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                exit_code = status.code().unwrap_or(-1);
                break;
            }
            Ok(None) => {
                if Instant::now() >= deadline {
                    timed_out = true;
                    let _ = child.kill();
                    let _ = child.wait();
                    exit_code = -1;
                    break;
                }
                std::thread::sleep(Duration::from_millis(40));
            }
            Err(e) => {
                return Err(format!("Failed while waiting for process: {e}"));
            }
        }
    }

    let out_bytes = out_handle.join().unwrap_or_default();
    let err_bytes = err_handle.join().unwrap_or_default();
    let raw_out = String::from_utf8_lossy(&out_bytes);
    let raw_err = String::from_utf8_lossy(&err_bytes);
    let (stdout, out_trunc) = clip_utf8(&raw_out, max_stdout);
    let (stderr, err_trunc) = clip_utf8(&raw_err, max_stderr);

    Ok(PowerShellResult {
        ok: exit_code == 0 && !timed_out,
        exit_code,
        timed_out,
        stdout,
        stderr,
        truncated: out_trunc || err_trunc,
    })
}

#[tauri::command]
pub async fn power_shell(
    command: String,
    cwd: Option<String>,
    timeout_seconds: Option<u64>,
) -> Result<PowerShellResult, String> {
    let trimmed = command.trim().to_string();
    if trimmed.is_empty() {
        return Err("Empty command".to_string());
    }
    let timeout = timeout_seconds.unwrap_or(30).clamp(1, 120);
    let work_dir = cwd
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(expand_path)
        .unwrap_or_else(home_dir);

    tauri::async_runtime::spawn_blocking(move || {
        #[cfg(target_os = "windows")]
        let mut cmd = {
            let mut c = Command::new("powershell.exe");
            let wrapped = format!(
                "[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false); $OutputEncoding = [Console]::OutputEncoding; {}",
                trimmed
            );
            c.args([
                "-NoProfile",
                "-NonInteractive",
                "-ExecutionPolicy",
                "Bypass",
                "-Command",
                &wrapped,
            ]);
            c
        };
        #[cfg(not(target_os = "windows"))]
        let mut cmd = {
            let mut c = Command::new("/bin/sh");
            c.args(["-lc", &trimmed]);
            c
        };

        if work_dir.exists() {
            cmd.current_dir(&work_dir);
        }
        run_command_with_timeout(cmd, timeout, 24 * 1024, 8 * 1024)
    })
    .await
    .map_err(|e| format!("Task join error: {e}"))?
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PowerFileReadResult {
    pub ok: bool,
    pub path: String,
    pub total_lines: usize,
    pub truncated: bool,
    pub content: String,
}

#[tauri::command]
pub async fn power_file_read(
    path: String,
    start_line: Option<usize>,
    end_line: Option<usize>,
) -> Result<PowerFileReadResult, String> {
    let resolved = expand_path(&path);
    tauri::async_runtime::spawn_blocking(move || {
        let bytes = fs::read(&resolved)
            .map_err(|e| format!("Cannot read {}: {e}", resolved.display()))?;
        let text = String::from_utf8_lossy(&bytes).into_owned();
        let lines: Vec<&str> = text.lines().collect();
        let total_lines = lines.len();
        let sliced = if let Some(s) = start_line {
            let lo = s.saturating_sub(1).min(total_lines);
            let hi = end_line.unwrap_or(total_lines).max(lo).min(total_lines);
            lines[lo..hi].join("\n")
        } else {
            text
        };
        let (content, truncated) = clip_utf8(&sliced, 24 * 1024);
        Ok(PowerFileReadResult {
            ok: true,
            path: resolved.to_string_lossy().into_owned(),
            total_lines,
            truncated,
            content,
        })
    })
    .await
    .map_err(|e| format!("Task join error: {e}"))?
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PowerFileWriteResult {
    pub ok: bool,
    pub path: String,
    pub bytes_written: usize,
    pub append: bool,
}

#[tauri::command]
pub async fn power_file_write(
    path: String,
    content: String,
    append: Option<bool>,
) -> Result<PowerFileWriteResult, String> {
    let resolved = expand_path(&path);
    let do_append = append.unwrap_or(false);
    tauri::async_runtime::spawn_blocking(move || {
        if let Some(parent) = resolved.parent() {
            if !parent.as_os_str().is_empty() {
                fs::create_dir_all(parent)
                    .map_err(|e| format!("Cannot create parent dir: {e}"))?;
            }
        }
        let data = content.as_bytes();
        if do_append {
            let mut file = OpenOptions::new()
                .create(true)
                .append(true)
                .open(&resolved)
                .map_err(|e| format!("Cannot open {}: {e}", resolved.display()))?;
            file.write_all(data)
                .map_err(|e| format!("Write failed: {e}"))?;
        } else {
            fs::write(&resolved, data)
                .map_err(|e| format!("Write failed for {}: {e}", resolved.display()))?;
        }
        Ok(PowerFileWriteResult {
            ok: true,
            path: resolved.to_string_lossy().into_owned(),
            bytes_written: data.len(),
            append: do_append,
        })
    })
    .await
    .map_err(|e| format!("Task join error: {e}"))?
}

#[tauri::command]
pub fn power_file_exists(path: String) -> bool {
    let resolved = expand_path(&path);
    fs::metadata(&resolved).map(|m| m.len() > 0).unwrap_or(false)
}

#[tauri::command]
pub async fn power_open(target: String) -> Result<PowerShellResult, String> {
    let trimmed = target.trim().to_string();
    if trimmed.is_empty() {
        return Err("Missing target".to_string());
    }
    tauri::async_runtime::spawn_blocking(move || {
        #[cfg(target_os = "windows")]
        let cmd = {
            let resolved = if trimmed.contains("://") {
                trimmed
            } else {
                expand_path(&trimmed).to_string_lossy().into_owned()
            };
            let mut c = Command::new("cmd.exe");
            c.args(["/C", "start", "", &resolved]);
            c
        };
        #[cfg(not(target_os = "windows"))]
        let cmd = {
            let mut c = Command::new("open");
            c.arg(&trimmed);
            c
        };
        run_command_with_timeout(cmd, 15, 4096, 4096)
    })
    .await
    .map_err(|e| format!("Task join error: {e}"))?
}

#[tauri::command]
pub async fn power_screen_info(include_clipboard: Option<bool>) -> Result<String, String> {
    let inc_clip = include_clipboard.unwrap_or(true);
    tauri::async_runtime::spawn_blocking(move || {
        #[cfg(target_os = "windows")]
        {
            let script = format!(
                r#"[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$wins = Get-Process | Where-Object {{ $_.MainWindowTitle -ne '' }} | Select-Object -First 20 @{{N='app';E={{$_.ProcessName}}}}, @{{N='title';E={{$_.MainWindowTitle}}}}
$clip = $null
if ({}) {{
  try {{
    $raw = Get-Clipboard -Raw -ErrorAction SilentlyContinue
    if ($raw) {{ $clip = if ($raw.Length -gt 4000) {{ $raw.Substring(0, 4000) }} else {{ $raw }} }}
  }} catch {{}}
}}
@{{ ok = $true; visible_windows = @($wins); clipboard = $clip }} | ConvertTo-Json -Depth 4 -Compress"#,
                if inc_clip { "$true" } else { "$false" }
            );
            let mut c = Command::new("powershell.exe");
            c.args([
                "-NoProfile",
                "-NonInteractive",
                "-ExecutionPolicy",
                "Bypass",
                "-Command",
                &script,
            ]);
            let res = run_command_with_timeout(c, 12, 24 * 1024, 4096)?;
            if res.ok && !res.stdout.trim().is_empty() {
                return Ok(res.stdout.trim().to_string());
            }
            return Ok(serde_json::json!({
                "ok": false,
                "error": res.stderr
            })
            .to_string());
        }
        #[cfg(not(target_os = "windows"))]
        {
            let _ = inc_clip;
            Ok(serde_json::json!({ "ok": true, "visible_windows": [] }).to_string())
        }
    })
    .await
    .map_err(|e| format!("Task join error: {e}"))?
}
