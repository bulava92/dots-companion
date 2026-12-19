use serde::Serialize;
use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{BufRead, BufReader};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use tauri::{AppHandle, Emitter};
use uuid::Uuid;

#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AIStreamChunkEvent {
    pub request_id: String,
    pub data: String,
    pub done: bool,
    pub error: Option<String>,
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

#[tauri::command]
pub async fn ai_http_stream(
    app: AppHandle,
    request_id: String,
    url: String,
    method: String,
    headers: HashMap<String, String>,
    body: Option<String>,
) -> Result<(), String> {
    tauri::async_runtime::spawn_blocking(move || {
        let temp_dir = std::env::temp_dir();
        let file_id = Uuid::new_v4().to_string();
        let hdr_file = temp_dir.join(format!("dots-ai-shdr-{file_id}.txt"));
        let err_file = temp_dir.join(format!("dots-ai-serr-{file_id}.txt"));
        let mut body_file: Option<PathBuf> = None;

        let mut cfg_lines = Vec::new();
        for (k, v) in &headers {
            let safe_v = v
                .replace(['\r', '\n'], "")
                .replace('\\', "\\\\")
                .replace('"', "\\\"");
            let safe_k = k.replace(['\r', '\n', ':'], "");
            cfg_lines.push(format!("header = \"{safe_k}: {safe_v}\""));
        }
        if let Err(e) = fs::write(&hdr_file, cfg_lines.join("\n")) {
            let msg = format!("Failed to prepare stream headers: {e}");
            let _ = app.emit(
                "ai://stream-chunk",
                AIStreamChunkEvent {
                    request_id,
                    data: String::new(),
                    done: true,
                    error: Some(msg.clone()),
                },
            );
            return Err(msg);
        }

        if let Some(ref b) = body {
            let bf = temp_dir.join(format!("dots-ai-sbody-{file_id}.json"));
            if let Err(e) = fs::write(&bf, b.as_bytes()) {
                let _ = fs::remove_file(&hdr_file);
                let msg = format!("Failed to prepare stream body: {e}");
                let _ = app.emit(
                    "ai://stream-chunk",
                    AIStreamChunkEvent {
                        request_id,
                        data: String::new(),
                        done: true,
                        error: Some(msg.clone()),
                    },
                );
                return Err(msg);
            }
            body_file = Some(bf);
        }

        let mut stream_err: Option<String> = None;
        let mut http_status: u16 = 0;
        let mut error_body = String::new();
        let mut exit_ok = false;
        let mut stderr_text = String::new();

        for force_tls12 in [false, true] {
            stream_err = None;
            http_status = 0;
            error_body.clear();
            let mut cmd = new_bg_cmd(curl_bin());
            cmd.arg("-sS")
                .arg("-N")
                .arg("--no-buffer")
                .arg("-i")
                .arg("--max-time")
                .arg("180")
                .arg("-X")
                .arg(method.to_uppercase())
                .arg("-K")
                .arg(&hdr_file);
            crate::ai_brain::configure_curl_network(&mut cmd, &url);
            if force_tls12 {
                cmd.arg("--tlsv1.2").arg("--tls-max").arg("1.2");
            }
            if let Some(ref bf) = body_file {
                cmd.arg("--data-binary").arg(format!("@{}", bf.display()));
            }
            cmd.arg(&url);

            cmd.stdout(Stdio::piped());
            match File::create(&err_file) {
                Ok(f) => {
                    cmd.stderr(Stdio::from(f));
                }
                Err(_) => {
                    cmd.stderr(Stdio::null());
                }
            }

            let mut child = match cmd.spawn() {
                Ok(c) => c,
                Err(e) => {
                    let _ = fs::remove_file(&hdr_file);
                    let _ = fs::remove_file(&err_file);
                    if let Some(ref bf) = body_file {
                        let _ = fs::remove_file(bf);
                    }
                    let msg = format!("curl stream failed: {e}");
                    let _ = app.emit(
                        "ai://stream-chunk",
                        AIStreamChunkEvent {
                            request_id,
                            data: String::new(),
                            done: true,
                            error: Some(msg.clone()),
                        },
                    );
                    return Err(msg);
                }
            };

            if let Some(stdout) = child.stdout.take() {
                let mut reader = BufReader::new(stdout);
                let mut buf: Vec<u8> = Vec::with_capacity(1024);
                let mut in_headers = true;
                let mut saw_status_in_block = false;
                let mut proxy_connect_block = false;

                loop {
                buf.clear();
                let n = match reader.read_until(b'\n', &mut buf) {
                    Ok(0) => break,
                    Ok(n) => n,
                    Err(e) => {
                        stream_err = Some(format!("Stream read error: {e}"));
                        break;
                    }
                };
                if n == 0 {
                    break;
                }
                let line = String::from_utf8_lossy(&buf).into_owned();
                if in_headers {
                    let trimmed = line.trim();
                    if trimmed.is_empty() {
                        if !saw_status_in_block {
                            continue;
                        }
                        if http_status == 100 || proxy_connect_block {
                            saw_status_in_block = false;
                            proxy_connect_block = false;
                            http_status = 0;
                            continue;
                        }
                        in_headers = false;
                        continue;
                    }
                    if !saw_status_in_block && trimmed.starts_with("HTTP/") {
                        saw_status_in_block = true;
                        http_status = trimmed
                            .split_whitespace()
                            .nth(1)
                            .and_then(|s| s.parse::<u16>().ok())
                            .unwrap_or(0);
                        proxy_connect_block = trimmed
                            .to_ascii_lowercase()
                            .contains("connection established");
                    }
                    continue;
                }

                if http_status >= 400 {
                    if error_body.len() < 4096 {
                        error_body.push_str(&line);
                    }
                    continue;
                }

                let _ = app.emit(
                    "ai://stream-chunk",
                    AIStreamChunkEvent {
                        request_id: request_id.clone(),
                        data: line,
                        done: false,
                        error: None,
                    },
                );
            }
        }

            let wait_status = child.wait().ok();
            exit_ok = wait_status.map(|s| s.success()).unwrap_or(false);
            let exit_code = wait_status.and_then(|s| s.code());
            stderr_text = fs::read_to_string(&err_file).unwrap_or_default();
            if !force_tls12 && http_status == 0 && exit_code == Some(35) {
                continue;
            }
            break;
        }
        let _ = fs::remove_file(&hdr_file);
        let _ = fs::remove_file(&err_file);
        if let Some(ref bf) = body_file {
            let _ = fs::remove_file(bf);
        }

        let final_error = if let Some(err) = stream_err {
            Some(err)
        } else if http_status >= 400 {
            let preview: String = error_body.trim().chars().take(400).collect();
            Some(format!("HTTP {http_status}: {preview}"))
        } else if http_status == 0 && !exit_ok {
            let err_trim = stderr_text.trim();
            Some(if err_trim.is_empty() {
                "Network stream failed".to_string()
            } else {
                format!("Network error: {err_trim}")
            })
        } else {
            None
        };

        let _ = app.emit(
            "ai://stream-chunk",
            AIStreamChunkEvent {
                request_id,
                data: String::new(),
                done: true,
                error: final_error,
            },
        );
        Ok(())
    })
    .await
    .map_err(|e| e.to_string())?
}
