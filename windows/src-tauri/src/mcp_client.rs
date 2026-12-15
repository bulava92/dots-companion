use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{self, Receiver};
use std::sync::{Arc, Mutex, OnceLock};
use std::thread;
use std::time::{Duration, Instant};
use uuid::Uuid;

use crate::protocol::{ensure_runtime_dir, primary_runtime_dir};

#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

const STDIO_IDLE_TIMEOUT: Duration = Duration::from_secs(180);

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

fn mcp_servers_path() -> PathBuf {
    let dir = primary_runtime_dir();
    ensure_runtime_dir(&dir);
    dir.join("mcp-servers.json")
}

fn mcp_cache_path() -> PathBuf {
    let dir = primary_runtime_dir();
    ensure_runtime_dir(&dir);
    dir.join("mcp-tools-cache.json")
}

fn write_atomic_text(path: &PathBuf, text: &str) -> Result<(), String> {
    let tmp = path.with_extension("json.tmp");
    fs::write(&tmp, text.as_bytes()).map_err(|e| e.to_string())?;
    if path.exists() {
        let _ = fs::remove_file(path);
    }
    fs::rename(&tmp, path).map_err(|e| e.to_string())?;
    Ok(())
}

#[tauri::command]
pub fn mcp_read_servers() -> Option<String> {
    fs::read_to_string(mcp_servers_path()).ok()
}

#[tauri::command]
pub fn mcp_write_servers(json_text: String) -> Result<(), String> {
    write_atomic_text(&mcp_servers_path(), &json_text)
}

#[tauri::command]
pub fn mcp_read_cache() -> Option<String> {
    fs::read_to_string(mcp_cache_path()).ok()
}

#[tauri::command]
pub fn mcp_write_cache(json_text: String) -> Result<(), String> {
    write_atomic_text(&mcp_cache_path(), &json_text)
}

// MARK: - Streamable HTTP RPC via curl (no CORS, zero extra Rust crates)

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct McpHttpResponse {
    pub status: u16,
    pub content_type: String,
    pub session_id: Option<String>,
    pub body: String,
}

#[tauri::command]
pub async fn mcp_http_rpc(
    url: String,
    headers: HashMap<String, String>,
    body: String,
) -> Result<McpHttpResponse, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let temp_dir = std::env::temp_dir();
        let req_id = Uuid::new_v4().to_string();
        let body_file = temp_dir.join(format!("dots-mcp-body-{req_id}.json"));
        let hdr_file = temp_dir.join(format!("dots-mcp-hdr-{req_id}.txt"));
        let resp_hdr_file = temp_dir.join(format!("dots-mcp-rhdr-{req_id}.txt"));
        let out_file = temp_dir.join(format!("dots-mcp-out-{req_id}.txt"));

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
        fs::write(&body_file, body.as_bytes()).map_err(|e| e.to_string())?;

        let mut cmd = new_bg_cmd(curl_bin());
        cmd.arg("-sS")
            .arg("--max-time")
            .arg("45")
            .arg("-X")
            .arg("POST")
            .arg("-K")
            .arg(&hdr_file)
            .arg("-D")
            .arg(&resp_hdr_file)
            .arg("-o")
            .arg(&out_file)
            .arg("-w")
            .arg("%{http_code}")
            .arg("--data-binary")
            .arg(format!("@{}", body_file.display()));

        let lower = url.to_lowercase();
        if lower.contains("://127.0.0.1") || lower.contains("://localhost") || lower.contains("://[::1]") {
            cmd.arg("--noproxy").arg("*");
        }
        cmd.arg(&url);

        let output = cmd.output().map_err(|e| format!("curl failed: {e}"))?;
        let status_str = String::from_utf8_lossy(&output.stdout).trim().to_string();
        let status = status_str.parse::<u16>().unwrap_or(0);
        let resp_body = fs::read_to_string(&out_file)
            .unwrap_or_else(|_| String::from_utf8_lossy(&output.stderr).to_string());
        let resp_hdrs = fs::read_to_string(&resp_hdr_file).unwrap_or_default();

        let _ = fs::remove_file(&body_file);
        let _ = fs::remove_file(&hdr_file);
        let _ = fs::remove_file(&resp_hdr_file);
        let _ = fs::remove_file(&out_file);

        if status == 0 && !output.status.success() {
            return Err(format!(
                "Network error: {}",
                String::from_utf8_lossy(&output.stderr).trim()
            ));
        }

        let mut content_type = String::new();
        let mut session_id: Option<String> = None;
        for line in resp_hdrs.lines() {
            if let Some((k, v)) = line.split_once(':') {
                let kl = k.trim().to_ascii_lowercase();
                let val = v.trim();
                if kl == "content-type" {
                    content_type = val.to_string();
                } else if kl == "mcp-session-id" && !val.is_empty() {
                    session_id = Some(val.to_string());
                }
            }
        }

        Ok(McpHttpResponse {
            status,
            content_type,
            session_id,
            body: resp_body,
        })
    })
    .await
    .map_err(|e| e.to_string())?
}

// MARK: - Persistent Lazy Stdio Sessions with Idle Auto-Kill

#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct McpStdioSpec {
    pub server_id: String,
    pub command: String,
    #[serde(default)]
    pub args: Vec<String>,
    #[serde(default)]
    pub env: HashMap<String, String>,
    #[serde(default)]
    pub working_directory: String,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct McpStdioRpcResponse {
    pub result: Value,
    pub instructions: Option<String>,
    pub server_info_name: Option<String>,
    pub server_info_version: Option<String>,
}

struct StdioSession {
    spec: McpStdioSpec,
    child: Child,
    stdin: ChildStdin,
    rx: Receiver<Value>,
    stderr_tail: Arc<Mutex<String>>,
    next_id: i64,
    initialized: bool,
    instructions: String,
    server_info_name: String,
    server_info_version: String,
    last_used: Instant,
}

impl StdioSession {
    fn spawn(spec: McpStdioSpec) -> Result<Self, String> {
        let raw_cmd = spec.command.trim();
        if raw_cmd.is_empty() {
            return Err("Command is required".into());
        }
        let resolved = resolve_stdio_command(raw_cmd);
        let mut cmd = new_bg_cmd(&resolved);
        cmd.args(&spec.args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());

        let extended_path = build_extended_path();
        cmd.env("PATH", &extended_path);
        for (k, v) in &spec.env {
            cmd.env(k, v);
        }

        let cwd = spec.working_directory.trim();
        if !cwd.is_empty() {
            cmd.current_dir(expand_home_dir(cwd));
        }

        let mut child = cmd
            .spawn()
            .map_err(|e| format!("Failed to launch '{raw_cmd}': {e}"))?;
        let stdin = child
            .stdin
            .take()
            .ok_or_else(|| "Failed to open stdin pipe".to_string())?;
        let stdout = child
            .stdout
            .take()
            .ok_or_else(|| "Failed to open stdout pipe".to_string())?;
        let stderr = child.stderr.take();

        let (tx, rx) = mpsc::channel::<Value>();
        thread::spawn(move || {
            let reader = BufReader::new(stdout);
            for line in reader.lines().map_while(Result::ok) {
                let trimmed = line.trim();
                if trimmed.is_empty() {
                    continue;
                }
                if let Ok(val) = serde_json::from_str::<Value>(trimmed) {
                    if val.get("id").is_some() && tx.send(val).is_err() {
                        break;
                    }
                }
            }
        });

        let stderr_tail = Arc::new(Mutex::new(String::new()));
        if let Some(err_pipe) = stderr {
            let tail_clone = stderr_tail.clone();
            thread::spawn(move || {
                let reader = BufReader::new(err_pipe);
                for line in reader.lines().map_while(Result::ok) {
                    if let Ok(mut guard) = tail_clone.lock() {
                        if !guard.is_empty() {
                            guard.push('\n');
                        }
                        guard.push_str(&line);
                        if guard.len() > 2000 {
                            let start = guard.len().saturating_sub(2000);
                            *guard = guard[start..].to_string();
                        }
                    }
                }
            });
        }

        Ok(Self {
            spec,
            child,
            stdin,
            rx,
            stderr_tail,
            next_id: 1,
            initialized: false,
            instructions: String::new(),
            server_info_name: String::new(),
            server_info_version: String::new(),
            last_used: Instant::now(),
        })
    }

    fn is_alive(&mut self) -> bool {
        matches!(self.child.try_wait(), Ok(None))
    }

    fn send_notification(&mut self, method: &str, params: Value) {
        let msg = json!({
            "jsonrpc": "2.0",
            "method": method,
            "params": params
        });
        if let Ok(line) = serde_json::to_string(&msg) {
            let _ = self.stdin.write_all(line.as_bytes());
            let _ = self.stdin.write_all(b"\n");
            let _ = self.stdin.flush();
        }
        self.last_used = Instant::now();
    }

    fn send_rpc(&mut self, method: &str, params: Value, timeout: Duration) -> Result<Value, String> {
        let id = self.next_id;
        self.next_id += 1;
        let msg = json!({
            "jsonrpc": "2.0",
            "id": id,
            "method": method,
            "params": params
        });
        let line = serde_json::to_string(&msg).map_err(|e| e.to_string())?;
        self.stdin
            .write_all(line.as_bytes())
            .and_then(|_| self.stdin.write_all(b"\n"))
            .and_then(|_| self.stdin.flush())
            .map_err(|e| format!("Failed writing to MCP process: {e}"))?;
        self.last_used = Instant::now();

        let deadline = Instant::now() + timeout;
        loop {
            let now = Instant::now();
            if now >= deadline {
                return Err(format!("MCP stdio timed out ({method})"));
            }
            let wait = deadline.saturating_duration_since(now);
            match self.rx.recv_timeout(wait) {
                Ok(val) => {
                    let matched = val.get("id").and_then(|v| v.as_i64()) == Some(id);
                    if !matched {
                        continue;
                    }
                    self.last_used = Instant::now();
                    if let Some(err) = val.get("error") {
                        let code = err.get("code").and_then(|c| c.as_i64()).unwrap_or(-32603);
                        let message = err
                            .get("message")
                            .and_then(|m| m.as_str())
                            .unwrap_or("Unknown MCP error");
                        return Err(format!("MCP {code}: {message}"));
                    }
                    return Ok(val.get("result").cloned().unwrap_or_else(|| json!({})));
                }
                Err(mpsc::RecvTimeoutError::Timeout) => {
                    return Err(format!("MCP stdio timed out ({method})"));
                }
                Err(mpsc::RecvTimeoutError::Disconnected) => {
                    let detail = self
                        .stderr_tail
                        .lock()
                        .ok()
                        .map(|s| s.trim().to_string())
                        .unwrap_or_default();
                    if detail.is_empty() {
                        return Err("MCP process exited unexpectedly".into());
                    }
                    let tail: String = detail.chars().rev().take(240).collect::<String>().chars().rev().collect();
                    return Err(format!("MCP process exited: {tail}"));
                }
            }
        }
    }

    fn ensure_initialized(&mut self) -> Result<(), String> {
        if self.initialized {
            return Ok(());
        }
        let res = self.send_rpc(
            "initialize",
            json!({
                "protocolVersion": "2025-11-25",
                "capabilities": {},
                "clientInfo": { "name": "dots-companion", "version": "1.0" }
            }),
            Duration::from_secs(25),
        )?;
        self.instructions = res
            .get("instructions")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        if let Some(info) = res.get("serverInfo") {
            self.server_info_name = info
                .get("name")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
            self.server_info_version = info
                .get("version")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_string();
        }
        self.initialized = true;
        self.send_notification("notifications/initialized", json!({}));
        Ok(())
    }

    fn kill(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

impl Drop for StdioSession {
    fn drop(&mut self) {
        self.kill();
    }
}

static STDIO_POOL: OnceLock<Arc<Mutex<HashMap<String, Arc<Mutex<StdioSession>>>>>> = OnceLock::new();

fn stdio_pool() -> &'static Arc<Mutex<HashMap<String, Arc<Mutex<StdioSession>>>>> {
    STDIO_POOL.get_or_init(|| {
        let pool: Arc<Mutex<HashMap<String, Arc<Mutex<StdioSession>>>>> =
            Arc::new(Mutex::new(HashMap::new()));
        let reaper = pool.clone();
        thread::spawn(move || loop {
            thread::sleep(Duration::from_secs(30));
            let snapshot: Vec<(String, Arc<Mutex<StdioSession>>)> = match reaper.lock() {
                Ok(g) => g.iter().map(|(k, v)| (k.clone(), v.clone())).collect(),
                Err(_) => continue,
            };
            let mut expired = Vec::new();
            for (id, sess) in snapshot {
                if let Ok(mut s) = sess.try_lock() {
                    if !s.is_alive() || s.last_used.elapsed() >= STDIO_IDLE_TIMEOUT {
                        s.kill();
                        expired.push(id);
                    }
                }
            }
            if !expired.is_empty() {
                if let Ok(mut g) = reaper.lock() {
                    for id in expired {
                        g.remove(&id);
                    }
                }
            }
        });
        pool
    })
}

pub fn stop_all_stdio_sessions() {
    if let Some(pool) = STDIO_POOL.get() {
        let sessions: Vec<Arc<Mutex<StdioSession>>> = match pool.lock() {
            Ok(mut g) => g.drain().map(|(_, v)| v).collect(),
            Err(_) => return,
        };
        for sess in sessions {
            if let Ok(mut s) = sess.lock() {
                s.kill();
            }
        }
    }
}

#[tauri::command]
pub fn mcp_stdio_stop(server_id: String) {
    if let Some(pool) = STDIO_POOL.get() {
        let removed = pool.lock().ok().and_then(|mut g| g.remove(&server_id));
        if let Some(sess) = removed {
            if let Ok(mut s) = sess.lock() {
                s.kill();
            }
        }
    }
}

#[tauri::command]
pub fn mcp_stdio_stop_all() {
    stop_all_stdio_sessions();
}

#[tauri::command]
pub fn mcp_stdio_running_ids() -> Vec<String> {
    let Some(pool) = STDIO_POOL.get() else {
        return Vec::new();
    };
    let snapshot: Vec<(String, Arc<Mutex<StdioSession>>)> = match pool.lock() {
        Ok(g) => g.iter().map(|(k, v)| (k.clone(), v.clone())).collect(),
        Err(_) => return Vec::new(),
    };
    let mut alive = Vec::new();
    for (id, sess) in snapshot {
        if let Ok(mut s) = sess.try_lock() {
            if s.is_alive() {
                alive.push(id);
            }
        } else {
            // Busy running an RPC right now => alive
            alive.push(id);
        }
    }
    alive
}

#[tauri::command]
pub async fn mcp_stdio_rpc(
    spec: McpStdioSpec,
    method: String,
    params: Value,
) -> Result<McpStdioRpcResponse, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let pool = stdio_pool();
        let existing = pool.lock().ok().and_then(|g| g.get(&spec.server_id).cloned());
        let sess_arc = if let Some(sess) = existing {
            let reusable = sess
                .lock()
                .map(|mut s| s.spec == spec && s.is_alive())
                .unwrap_or(false);
            if reusable {
                sess
            } else {
                if let Ok(mut g) = pool.lock() {
                    g.remove(&spec.server_id);
                }
                let fresh = Arc::new(Mutex::new(StdioSession::spawn(spec.clone())?));
                if let Ok(mut g) = pool.lock() {
                    g.insert(spec.server_id.clone(), fresh.clone());
                }
                fresh
            }
        } else {
            let fresh = Arc::new(Mutex::new(StdioSession::spawn(spec.clone())?));
            if let Ok(mut g) = pool.lock() {
                g.insert(spec.server_id.clone(), fresh.clone());
            }
            fresh
        };

        let mut guard = sess_arc.lock().map_err(|_| "MCP session lock poisoned".to_string())?;
        if let Err(err) = guard.ensure_initialized() {
            guard.kill();
            drop(guard);
            if let Ok(mut g) = pool.lock() {
                g.remove(&spec.server_id);
            }
            return Err(err);
        }

        let timeout = if method == "tools/call" {
            Duration::from_secs(45)
        } else {
            Duration::from_secs(30)
        };
        match guard.send_rpc(&method, params, timeout) {
            Ok(result) => Ok(McpStdioRpcResponse {
                result,
                instructions: if guard.instructions.is_empty() {
                    None
                } else {
                    Some(guard.instructions.clone())
                },
                server_info_name: if guard.server_info_name.is_empty() {
                    None
                } else {
                    Some(guard.server_info_name.clone())
                },
                server_info_version: if guard.server_info_version.is_empty() {
                    None
                } else {
                    Some(guard.server_info_version.clone())
                },
            }),
            Err(err) => {
                if !guard.is_alive() {
                    guard.kill();
                    drop(guard);
                    if let Ok(mut g) = pool.lock() {
                        g.remove(&spec.server_id);
                    }
                }
                Err(err)
            }
        }
    })
    .await
    .map_err(|e| e.to_string())?
}

fn expand_home_dir(raw: &str) -> PathBuf {
    if let Some(rest) = raw.strip_prefix("~/").or_else(|| raw.strip_prefix("~\\")) {
        if let Some(home) = dirs::home_dir() {
            return home.join(rest);
        }
    }
    PathBuf::from(raw)
}

fn build_extended_path() -> String {
    let sep = if cfg!(target_os = "windows") { ";" } else { ":" };
    let mut dirs_list: Vec<String> = Vec::new();
    if let Some(home) = dirs::home_dir() {
        dirs_list.push(home.join(".local").join("bin").to_string_lossy().to_string());
        dirs_list.push(home.join(".bun").join("bin").to_string_lossy().to_string());
        dirs_list.push(home.join(".cargo").join("bin").to_string_lossy().to_string());
        dirs_list.push(home.join(".volta").join("bin").to_string_lossy().to_string());
    }
    #[cfg(target_os = "windows")]
    {
        if let Ok(appdata) = std::env::var("APPDATA") {
            dirs_list.push(PathBuf::from(&appdata).join("npm").to_string_lossy().to_string());
        }
        if let Ok(pf) = std::env::var("ProgramFiles") {
            dirs_list.push(PathBuf::from(&pf).join("nodejs").to_string_lossy().to_string());
        }
    }
    #[cfg(not(target_os = "windows"))]
    {
        dirs_list.push("/opt/homebrew/bin".to_string());
        dirs_list.push("/usr/local/bin".to_string());
    }
    if let Ok(current) = std::env::var("PATH") {
        for part in current.split(sep) {
            if !part.trim().is_empty() {
                dirs_list.push(part.to_string());
            }
        }
    }
    dirs_list.join(sep)
}

fn resolve_stdio_command(raw: &str) -> String {
    let expanded = expand_home_dir(raw);
    if raw.contains('/') || raw.contains('\\') {
        return expanded.to_string_lossy().to_string();
    }
    #[cfg(target_os = "windows")]
    {
        let sep = ';';
        let path_val = build_extended_path();
        let exts = ["", ".cmd", ".exe", ".bat"];
        for dir in path_val.split(sep) {
            let base = PathBuf::from(dir);
            for ext in exts {
                let candidate = base.join(format!("{raw}{ext}"));
                if candidate.is_file() {
                    return candidate.to_string_lossy().to_string();
                }
            }
        }
    }
    raw.to_string()
}
