use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream, UdpSocket};
use std::path::{Path, PathBuf};
use std::process::Command;
#[cfg(target_os = "windows")]
use std::os::windows::process::CommandExt;
use std::sync::atomic::{AtomicBool, Ordering};

#[cfg(target_os = "windows")]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

fn hidden_command(program: &str) -> Command {
    let mut cmd = Command::new(program);
    #[cfg(target_os = "windows")]
    {
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    cmd
}

static LAST_MIC_MUTED: AtomicBool = AtomicBool::new(false);
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter};
use uuid::Uuid;

const LAN_UDP_PORT: u16 = 41877;
const MAX_LAN_PAYLOAD_BYTES: usize = 22 * 1024 * 1024;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LanPeerInfo {
    pub peer_id: String,
    pub name: String,
    pub platform: String,
    pub addr: String,
    pub port: u16,
}

struct LanPeerEntry {
    info: LanPeerInfo,
    last_seen: Instant,
}

struct LanState {
    running: Arc<AtomicBool>,
    peers: Arc<Mutex<HashMap<String, LanPeerEntry>>>,
}

static LAN_STATE: OnceLock<Mutex<Option<LanState>>> = OnceLock::new();

fn lan_slot() -> &'static Mutex<Option<LanState>> {
    LAN_STATE.get_or_init(|| Mutex::new(None))
}

#[derive(Serialize, Deserialize)]
struct LanBeacon {
    t: String,
    r: String,
    p: String,
    n: String,
    pl: String,
    port: u16,
}

#[tauri::command]
pub fn lan_start(app: AppHandle, room_tag: String, peer_id: String, display_name: String) -> Result<(), String> {
    lan_stop();
    let clean_tag: String = room_tag.chars().take(16).collect();
    if clean_tag.is_empty() || peer_id.is_empty() {
        return Ok(());
    }

    let listener = TcpListener::bind("0.0.0.0:0").map_err(|e| e.to_string())?;
    let tcp_port = listener.local_addr().map_err(|e| e.to_string())?.port();
    let _ = listener.set_nonblocking(true);

    let running = Arc::new(AtomicBool::new(true));
    let peers: Arc<Mutex<HashMap<String, LanPeerEntry>>> = Arc::new(Mutex::new(HashMap::new()));

    if let Ok(mut guard) = lan_slot().lock() {
        *guard = Some(LanState {
            running: running.clone(),
            peers: peers.clone(),
        });
    }

    // 1. TCP incoming server (4-byte big-endian length + JSON envelope)
    {
        let running_tcp = running.clone();
        let app_tcp = app.clone();
        std::thread::spawn(move || {
            while running_tcp.load(Ordering::Relaxed) {
                match listener.accept() {
                    Ok((mut stream, _)) => {
                        let _ = stream.set_nonblocking(false);
                        let _ = stream.set_read_timeout(Some(Duration::from_secs(8)));
                        let app_inner = app_tcp.clone();
                        std::thread::spawn(move || {
                            let mut hdr = [0u8; 4];
                            if stream.read_exact(&mut hdr).is_err() {
                                return;
                            }
                            let len = u32::from_be_bytes(hdr) as usize;
                            if len == 0 || len > MAX_LAN_PAYLOAD_BYTES {
                                return;
                            }
                            let mut buf = vec![0u8; len];
                            if stream.read_exact(&mut buf).is_err() {
                                return;
                            }
                            if let Ok(text) = String::from_utf8(buf) {
                                let _ = app_inner.emit("petlink://lan-incoming", text);
                            }
                        });
                    }
                    Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                        std::thread::sleep(Duration::from_millis(60));
                    }
                    Err(_) => break,
                }
            }
        });
    }

    // 2. UDP broadcast discovery (beacon + listener on LAN_UDP_PORT)
    {
        let running_udp = running.clone();
        let peers_udp = peers.clone();
        let app_udp = app.clone();
        let my_peer = peer_id.clone();
        let my_name: String = display_name.chars().take(32).collect();
        std::thread::spawn(move || {
            let recv_sock = UdpSocket::bind(format!("0.0.0.0:{LAN_UDP_PORT}")).ok();
            if let Some(ref s) = recv_sock {
                let _ = s.set_nonblocking(true);
            }
            let send_sock = UdpSocket::bind("0.0.0.0:0").ok();
            if let Some(ref s) = send_sock {
                let _ = s.set_broadcast(true);
            }

            let beacon_bytes = serde_json::to_vec(&LanBeacon {
                t: "dots-lan".to_string(),
                r: clean_tag.clone(),
                p: my_peer.clone(),
                n: my_name,
                pl: "windows".to_string(),
                port: tcp_port,
            })
            .unwrap_or_default();

            let mut last_beacon = Instant::now() - Duration::from_secs(10);
            let mut last_prune = Instant::now();
            let mut buf = [0u8; 1024];

            while running_udp.load(Ordering::Relaxed) {
                if last_beacon.elapsed() >= Duration::from_secs(3) {
                    last_beacon = Instant::now();
                    if let Some(ref s) = send_sock {
                        let _ = s.send_to(&beacon_bytes, format!("255.255.255.255:{LAN_UDP_PORT}"));
                    }
                }

                let mut changed = false;
                if let Some(ref s) = recv_sock {
                    while let Ok((n, src)) = s.recv_from(&mut buf) {
                        if let Ok(b) = serde_json::from_slice::<LanBeacon>(&buf[..n]) {
                            if b.t == "dots-lan" && b.r == clean_tag && b.p != my_peer && b.port > 0 {
                                if let Ok(mut map) = peers_udp.lock() {
                                    let addr = src.ip().to_string();
                                    let is_new = !map.contains_key(&b.p);
                                    map.insert(
                                        b.p.clone(),
                                        LanPeerEntry {
                                            info: LanPeerInfo {
                                                peer_id: b.p,
                                                name: if b.n.is_empty() { "Dots".to_string() } else { b.n },
                                                platform: if b.pl.is_empty() { "unknown".to_string() } else { b.pl },
                                                addr,
                                                port: b.port,
                                            },
                                            last_seen: Instant::now(),
                                        },
                                    );
                                    if is_new {
                                        changed = true;
                                    }
                                }
                            }
                        }
                    }
                }

                if last_prune.elapsed() >= Duration::from_secs(4) {
                    last_prune = Instant::now();
                    if let Ok(mut map) = peers_udp.lock() {
                        let before = map.len();
                        map.retain(|_, v| v.last_seen.elapsed() < Duration::from_secs(12));
                        if map.len() != before {
                            changed = true;
                        }
                    }
                }

                if changed {
                    if let Ok(map) = peers_udp.lock() {
                        let list: Vec<LanPeerInfo> = map.values().map(|v| v.info.clone()).collect();
                        let _ = app_udp.emit("petlink://lan-peers", list);
                    }
                }

                std::thread::sleep(Duration::from_millis(120));
            }
        });
    }

    Ok(())
}

#[tauri::command]
pub fn lan_stop() {
    if let Ok(mut guard) = lan_slot().lock() {
        if let Some(st) = guard.take() {
            st.running.store(false, Ordering::Relaxed);
            if let Ok(mut map) = st.peers.lock() {
                map.clear();
            }
        }
    }
}

#[tauri::command]
pub fn lan_send(to_peer_id: String, envelope_json: String) -> bool {
    let target: Option<LanPeerInfo> = lan_slot()
        .lock()
        .ok()
        .and_then(|g| {
            g.as_ref()
                .and_then(|st| st.peers.lock().ok().and_then(|m| m.get(&to_peer_id).map(|e| e.info.clone())))
        });
    let Some(peer) = target else {
        return false;
    };
    let bytes = envelope_json.as_bytes();
    if bytes.is_empty() || bytes.len() > MAX_LAN_PAYLOAD_BYTES {
        return false;
    }
    let Ok(addr) = format!("{}:{}", peer.addr, peer.port).parse::<SocketAddr>() else {
        return false;
    };
    let Ok(mut stream) = TcpStream::connect_timeout(&addr, Duration::from_millis(1800)) else {
        return false;
    };
    let timeout = if bytes.len() > 512_000 { 8 } else { 3 };
    let _ = stream.set_write_timeout(Some(Duration::from_secs(timeout)));
    let header = (bytes.len() as u32).to_be_bytes();
    if stream.write_all(&header).is_err() || stream.write_all(bytes).is_err() {
        return false;
    }
    let _ = stream.flush();
    true
}

// MARK: - Files, Folders (Auto-ZIP), Received Files & Base64

fn encode_base64(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(((input.len() + 2) / 3) * 4);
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
    fn val(b: u8) -> Option<u8> {
        match b {
            b'A'..=b'Z' => Some(b - b'A'),
            b'a'..=b'z' => Some(b - b'a' + 26),
            b'0'..=b'9' => Some(b - b'0' + 52),
            b'+' => Some(62),
            b'/' => Some(63),
            _ => None,
        }
    }
    let clean: Vec<u8> = input.bytes().filter(|b| !b.is_ascii_whitespace()).collect();
    if clean.len() % 4 != 0 {
        return None;
    }
    let mut out = Vec::with_capacity((clean.len() / 4) * 3);
    for chunk in clean.chunks(4) {
        let a = val(chunk[0])?;
        let b = val(chunk[1])?;
        out.push((a << 2) | (b >> 4));
        if chunk[2] != b'=' {
            let c = val(chunk[2])?;
            out.push((b << 4) | (c >> 2));
            if chunk[3] != b'=' {
                let d = val(chunk[3])?;
                out.push((c << 6) | d);
            }
        }
    }
    Some(out)
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PreparedFilePayload {
    pub file_name: String,
    pub file_size: usize,
    pub base64: String,
    pub is_directory: bool,
}

#[tauri::command]
pub fn prepare_file_for_transfer(path: String, max_bytes: usize) -> Result<PreparedFilePayload, String> {
    let src = PathBuf::from(&path);
    if !src.exists() {
        return Err("Файл не найден".to_string());
    }
    let is_dir = src.is_dir();
    let base_name = src
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("file.bin")
        .to_string();

    let mut temp_zip: Option<PathBuf> = None;
    let (read_path, final_name) = if is_dir {
        let zip_name = format!("{base_name}.zip");
        let tmp = std::env::temp_dir().join(format!("dots-{}-{zip_name}", Uuid::new_v4()));
        let parent = src.parent().unwrap_or_else(|| Path::new("."));
        let status = hidden_command("tar")
            .args(["-a", "-cf", &tmp.to_string_lossy(), "-C", &parent.to_string_lossy(), &base_name])
            .status();
        let ok = status.map(|s| s.success()).unwrap_or(false);
        if !ok {
            let _ = fs::remove_file(&tmp);
            return Err("Не удалось сжать папку в ZIP".to_string());
        }
        temp_zip = Some(tmp.clone());
        (tmp, zip_name)
    } else {
        (src, base_name)
    };

    let bytes = fs::read(&read_path).map_err(|_| "Не удалось прочитать файл".to_string());
    if let Some(tmp) = temp_zip {
        let _ = fs::remove_file(tmp);
    }
    let bytes = bytes?;

    if bytes.len() > max_bytes {
        let mb = bytes.len() as f64 / (1024.0 * 1024.0);
        let lim_kb = max_bytes / 1024;
        return Err(format!("«{final_name}» весит {mb:.1} МБ (лимит {lim_kb} КБ)"));
    }

    Ok(PreparedFilePayload {
        file_name: final_name,
        file_size: bytes.len(),
        base64: encode_base64(&bytes),
        is_directory: is_dir,
    })
}

#[tauri::command]
pub fn save_received_file(file_name: String, base64: String) -> Result<String, String> {
    let bytes = decode_base64(&base64).ok_or_else(|| "bad base64".to_string())?;
    let base = dirs::data_dir()
        .unwrap_or_else(std::env::temp_dir)
        .join("dots-companion")
        .join("received");
    fs::create_dir_all(&base).map_err(|e| e.to_string())?;
    let safe: String = Path::new(&file_name)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("file.bin")
        .chars()
        .map(|c| if c == '/' || c == '\\' || c == ':' { '_' } else { c })
        .take(120)
        .collect();
    let mut target = base.join(&safe);
    if target.exists() {
        target = base.join(format!("{}-{safe}", &Uuid::new_v4().to_string()[..6]));
    }
    fs::write(&target, bytes).map_err(|e| e.to_string())?;
    Ok(target.to_string_lossy().into_owned())
}

#[tauri::command]
pub fn open_path_in_explorer(path: String, reveal: bool) -> bool {
    let p = PathBuf::from(&path);
    if !p.exists() {
        return false;
    }
    #[cfg(target_os = "windows")]
    {
        if reveal {
            return Command::new("explorer")
                .args(["/select,", &path])
                .spawn()
                .is_ok();
        }
        return hidden_command("cmd")
            .args(["/C", "start", "", &path])
            .spawn()
            .is_ok();
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = reveal;
        false
    }
}

// MARK: - Windows Offline OCR (Windows.Media.Ocr via PowerShell WinRT)

#[tauri::command]
pub fn ocr_image_base64(base64: String) -> Option<String> {
    #[cfg(target_os = "windows")]
    {
        let bytes = decode_base64(&base64)?;
        let tmp = std::env::temp_dir().join(format!("dots-ocr-{}.jpg", Uuid::new_v4()));
        fs::write(&tmp, bytes).ok()?;
        let script = format!(
            r#"Add-Type -AssemblyName System.Runtime.WindowsRuntime;
$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics.Imaging, ContentType=WindowsRuntime];
$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType=WindowsRuntime];
$null = [Windows.Storage.StorageFile, Windows.Storage, ContentType=WindowsRuntime];
function Await($Op, $Type) {{
  $m = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {{ $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' }})[0].MakeGenericMethod($Type);
  $t = $m.Invoke($null, @($Op)); $t.Wait(); return $t.Result;
}}
$f = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync('{}')) ([Windows.Storage.StorageFile]);
$s = Await ($f.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream]);
$d = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($s)) ([Windows.Graphics.Imaging.BitmapDecoder]);
$b = Await ($d.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap]);
$e = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages();
$r = Await ($e.RecognizeAsync($b)) ([Windows.Media.Ocr.OcrResult]);
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8;
Write-Output $r.Text"#,
            tmp.to_string_lossy().replace('\'', "''")
        );
        let out = hidden_command("powershell")
            .args(["-NoProfile", "-WindowStyle", "Hidden", "-Command", &script])
            .output()
            .ok();
        let _ = fs::remove_file(&tmp);
        let text = out
            .filter(|o| o.status.success())
            .and_then(|o| String::from_utf8(o.stdout).ok())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty());
        return text;
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = base64;
        None
    }
}

// MARK: - Windows System Microphone Mute & Active State

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SystemMicState {
    pub in_use: bool,
    pub muted: bool,
}

#[tauri::command]
pub fn get_system_mic_state() -> SystemMicState {
    #[cfg(target_os = "windows")]
    {
        let script = r#"
$inUse = $false
$paths = @('HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone',
           'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone\NonPackaged')
foreach ($p in $paths) {
  if (Test-Path $p) {
    Get-ChildItem $p -ErrorAction SilentlyContinue | ForEach-Object {
      $v = (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).LastUsedTimeStop
      if ($v -eq 0) { $inUse = $true }
    }
  }
}
Write-Output ($inUse.ToString().ToLower())
"#;
        let in_use = hidden_command("powershell")
            .args(["-NoProfile", "-WindowStyle", "Hidden", "-Command", script])
            .output()
            .ok()
            .and_then(|o| String::from_utf8(o.stdout).ok())
            .map(|s| s.trim() == "true")
            .unwrap_or(false);
        return SystemMicState {
            in_use,
            muted: LAST_MIC_MUTED.load(Ordering::Relaxed),
        };
    }
    #[cfg(not(target_os = "windows"))]
    {
        SystemMicState { in_use: false, muted: false }
    }
}

#[tauri::command]
pub fn toggle_system_mic_mute() -> bool {
    #[cfg(target_os = "windows")]
    {
        let script = r#"
$code = @'
using System;
using System.Runtime.InteropServices;
[Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioEndpointVolume {
    int RegisterControlChangeNotify(IntPtr p); int UnregisterControlChangeNotify(IntPtr p);
    int GetChannelCount(out uint c); int SetMasterVolumeLevel(float l, Guid g);
    int SetMasterVolumeLevelScalar(float l, Guid g); int GetMasterVolumeLevel(out float l);
    int GetMasterVolumeLevelScalar(out float l); int SetChannelVolumeLevel(uint n, float l, Guid g);
    int SetChannelVolumeLevelScalar(uint n, float l, Guid g); int GetChannelVolumeLevel(uint n, out float l);
    int GetChannelVolumeLevelScalar(uint n, out float l);
    int SetMute([MarshalAs(UnmanagedType.Bool)] bool m, Guid g);
    int GetMute([MarshalAs(UnmanagedType.Bool)] out bool m);
}
[Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice { int Activate(ref Guid iid, uint ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator { int EnumAudioEndpoints(int df, int st, out IntPtr p); int GetDefaultAudioEndpoint(int df, int role, out IMMDevice d); }
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumerator {}
public class MicCtrl {
    public static bool Toggle() {
        var e = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
        IMMDevice d; e.GetDefaultAudioEndpoint(1, 0, out d);
        var iid = typeof(IAudioEndpointVolume).GUID; object o; d.Activate(ref iid, 23, IntPtr.Zero, out o);
        var v = (IAudioEndpointVolume)o; bool m; v.GetMute(out m); v.SetMute(!m, Guid.Empty); return !m;
    }
}
'@
Add-Type -TypeDefinition $code
Write-Output ([MicCtrl]::Toggle().ToString().ToLower())
"#;
        let next = hidden_command("powershell")
            .args(["-NoProfile", "-WindowStyle", "Hidden", "-Command", script])
            .output()
            .ok()
            .and_then(|o| String::from_utf8(o.stdout).ok())
            .map(|s| s.trim() == "true")
            .unwrap_or(false);
        LAST_MIC_MUTED.store(next, Ordering::Relaxed);
        return next;
    }
    #[cfg(not(target_os = "windows"))]
    {
        false
    }
}
