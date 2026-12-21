use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::{Read, Write};
use std::net::{IpAddr, Ipv4Addr, SocketAddr, TcpListener, TcpStream, UdpSocket};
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

use crate::win_monitors;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};
use tauri::{AppHandle, Emitter, Manager};
use uuid::Uuid;

const LAN_UDP_PORT: u16 = 41877;
const MAX_LAN_PAYLOAD_BYTES: usize = 4 * 1024 * 1024; // 4 MB frame for 512 KB stream chunks + E2EE

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LanPeerInfo {
    pub peer_id: String,
    pub name: String,
    pub platform: String,
    pub addr: String,
    pub port: u16,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LanLocalInfo {
    pub port: u16,
    pub addrs: Vec<String>,
}

struct LanPeerEntry {
    info: LanPeerInfo,
    last_seen: Instant,
    hinted: bool,
}

struct LanState {
    running: Arc<AtomicBool>,
    peers: Arc<Mutex<HashMap<String, LanPeerEntry>>>,
    probing: Arc<Mutex<HashSet<String>>>,
    room_tag: String,
    peer_id: String,
    display_name: String,
    tcp_port: u16,
    app: AppHandle,
    udp_handle: Option<std::thread::JoinHandle<()>>,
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

#[derive(Serialize, Deserialize)]
struct LanProbePacket {
    #[serde(rename = "type")]
    kind: String,
    r: String,
    p: String,
    n: String,
    pl: String,
    port: u16,
}

fn emit_lan_peers(app: &AppHandle, peers: &Arc<Mutex<HashMap<String, LanPeerEntry>>>) {
    if let Ok(map) = peers.lock() {
        let list: Vec<LanPeerInfo> = map.values().map(|v| v.info.clone()).collect();
        let _ = app.emit("petlink://lan-peers", list);
    }
}

#[allow(clippy::too_many_arguments)]
fn spawn_probe_candidates(
    running: Arc<AtomicBool>,
    peers: Arc<Mutex<HashMap<String, LanPeerEntry>>>,
    probing: Arc<Mutex<HashSet<String>>>,
    app: AppHandle,
    room_tag: String,
    my_peer_id: String,
    my_name: String,
    my_tcp_port: u16,
    target_peer_id: String,
    target_name: String,
    target_platform: String,
    addrs: Vec<String>,
    target_port: u16,
) {
    if target_peer_id.is_empty() || target_peer_id == my_peer_id || target_port == 0 {
        return;
    }
    if let Ok(map) = peers.lock() {
        if let Some(existing) = map.get(&target_peer_id) {
            if !existing.hinted {
                return;
            }
            if existing.info.port == target_port && addrs.iter().any(|a| a == &existing.info.addr) {
                return;
            }
        }
    }
    let mut valid_ips: Vec<Ipv4Addr> = Vec::new();
    for raw in addrs {
        if let Ok(ip) = raw.trim().parse::<Ipv4Addr>() {
            if win_monitors::is_private_ipv4(ip) && !valid_ips.contains(&ip) {
                valid_ips.push(ip);
                if valid_ips.len() >= 6 {
                    break;
                }
            }
        }
    }
    if valid_ips.is_empty() {
        return;
    }
    if let Ok(mut set) = probing.lock() {
        if !set.insert(target_peer_id.clone()) {
            return;
        }
    } else {
        return;
    }

    std::thread::spawn(move || {
        let probe_bytes = serde_json::to_vec(&LanProbePacket {
            kind: "lan_probe".to_string(),
            r: room_tag.clone(),
            p: my_peer_id,
            n: my_name,
            pl: "windows".to_string(),
            port: my_tcp_port,
        })
        .unwrap_or_default();

        if !probe_bytes.is_empty() {
            let hdr = (probe_bytes.len() as u32).to_be_bytes();
            for ip in valid_ips {
                if !running.load(Ordering::Relaxed) {
                    break;
                }
                let sock_addr = SocketAddr::new(IpAddr::V4(ip), target_port);
                let Ok(mut stream) = TcpStream::connect_timeout(&sock_addr, Duration::from_millis(1200)) else {
                    continue;
                };
                let _ = stream.set_write_timeout(Some(Duration::from_millis(1500)));
                let _ = stream.set_read_timeout(Some(Duration::from_millis(1500)));
                if stream.write_all(&hdr).is_err() || stream.write_all(&probe_bytes).is_err() {
                    continue;
                }
                let _ = stream.flush();
                let mut resp_hdr = [0u8; 4];
                if stream.read_exact(&mut resp_hdr).is_err() {
                    continue;
                }
                let resp_len = u32::from_be_bytes(resp_hdr) as usize;
                if resp_len == 0 || resp_len > 4096 {
                    continue;
                }
                let mut resp_buf = vec![0u8; resp_len];
                if stream.read_exact(&mut resp_buf).is_err() {
                    continue;
                }
                let Ok(ack) = serde_json::from_slice::<LanProbePacket>(&resp_buf) else {
                    continue;
                };
                if ack.kind == "lan_probe_ack" && ack.r == room_tag && ack.p == target_peer_id {
                    if running.load(Ordering::Relaxed) {
                        let mut changed = false;
                        if let Ok(mut map) = peers.lock() {
                            let dominated_by_live = map.get(&target_peer_id).map(|e| !e.hinted).unwrap_or(false);
                            if !dominated_by_live {
                                let name = if !ack.n.is_empty() {
                                    ack.n
                                } else if !target_name.is_empty() {
                                    target_name.clone()
                                } else {
                                    "Dots".to_string()
                                };
                                let platform = if !ack.pl.is_empty() {
                                    ack.pl
                                } else if !target_platform.is_empty() {
                                    target_platform.clone()
                                } else {
                                    "unknown".to_string()
                                };
                                map.insert(
                                    target_peer_id.clone(),
                                    LanPeerEntry {
                                        info: LanPeerInfo {
                                            peer_id: target_peer_id.clone(),
                                            name,
                                            platform,
                                            addr: ip.to_string(),
                                            port: target_port,
                                        },
                                        last_seen: Instant::now(),
                                        hinted: true,
                                    },
                                );
                                changed = true;
                            }
                        }
                        if changed {
                            emit_lan_peers(&app, &peers);
                        }
                    }
                    break;
                }
            }
        }

        if let Ok(mut set) = probing.lock() {
            set.remove(&target_peer_id);
        }
    });
}

#[tauri::command]
pub fn lan_start(app: AppHandle, room_tag: String, peer_id: String, display_name: String) -> Result<LanLocalInfo, String> {
    lan_stop();
    let clean_tag: String = room_tag.chars().take(16).collect();
    if clean_tag.is_empty() || peer_id.is_empty() {
        return Ok(LanLocalInfo { port: 0, addrs: Vec::new() });
    }

    let listener = TcpListener::bind("0.0.0.0:0").map_err(|e| e.to_string())?;
    let tcp_port = listener.local_addr().map_err(|e| e.to_string())?.port();
    let _ = listener.set_nonblocking(true);

    let running = Arc::new(AtomicBool::new(true));
    let peers: Arc<Mutex<HashMap<String, LanPeerEntry>>> = Arc::new(Mutex::new(HashMap::new()));
    let probing: Arc<Mutex<HashSet<String>>> = Arc::new(Mutex::new(HashSet::new()));
    let my_name: String = display_name.chars().take(32).collect();

    // 1. TCP incoming server (4-byte big-endian length + JSON envelope or lan_probe handshake)
    {
        let running_tcp = running.clone();
        let peers_tcp = peers.clone();
        let probing_tcp = probing.clone();
        let app_tcp = app.clone();
        let tag_tcp = clean_tag.clone();
        let my_peer_tcp = peer_id.clone();
        let my_name_tcp = my_name.clone();
        std::thread::spawn(move || {
            while running_tcp.load(Ordering::Relaxed) {
                match listener.accept() {
                    Ok((mut stream, remote_addr)) => {
                        let _ = stream.set_nonblocking(false);
                        let _ = stream.set_read_timeout(Some(Duration::from_secs(8)));
                        let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));
                        let app_inner = app_tcp.clone();
                        let running_inner = running_tcp.clone();
                        let peers_inner = peers_tcp.clone();
                        let probing_inner = probing_tcp.clone();
                        let tag_inner = tag_tcp.clone();
                        let my_peer_inner = my_peer_tcp.clone();
                        let my_name_inner = my_name_tcp.clone();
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
                            if len <= 4096 {
                                if let Ok(pkt) = serde_json::from_slice::<LanProbePacket>(&buf) {
                                    if pkt.kind == "lan_probe" {
                                        if pkt.r == tag_inner && !pkt.p.is_empty() && pkt.p != my_peer_inner {
                                            if let Ok(ack_bytes) = serde_json::to_vec(&LanProbePacket {
                                                kind: "lan_probe_ack".to_string(),
                                                r: tag_inner.clone(),
                                                p: my_peer_inner.clone(),
                                                n: my_name_inner.clone(),
                                                pl: "windows".to_string(),
                                                port: tcp_port,
                                            }) {
                                                let ack_hdr = (ack_bytes.len() as u32).to_be_bytes();
                                                let _ = stream.write_all(&ack_hdr);
                                                let _ = stream.write_all(&ack_bytes);
                                                let _ = stream.flush();
                                            }
                                            if pkt.port > 0 {
                                                if let IpAddr::V4(v4) = remote_addr.ip() {
                                                    if win_monitors::is_private_ipv4(v4) {
                                                        spawn_probe_candidates(
                                                            running_inner,
                                                            peers_inner,
                                                            probing_inner,
                                                            app_inner,
                                                            tag_inner,
                                                            my_peer_inner,
                                                            my_name_inner,
                                                            tcp_port,
                                                            pkt.p,
                                                            pkt.n,
                                                            pkt.pl,
                                                            vec![v4.to_string()],
                                                            pkt.port,
                                                        );
                                                    }
                                                }
                                            }
                                        }
                                        return;
                                    }
                                }
                            }
                            if let Ok(text) = String::from_utf8(buf) {
                                let _ = app_inner.emit("petlink://lan-incoming", text);
                            }
                        });
                    }
                    Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                        std::thread::sleep(Duration::from_millis(200));
                    }
                    Err(_) => break,
                }
            }
        });
    }

    // 2. UDP broadcast discovery (per-interface directed broadcast + 255.255.255.255 + listener on LAN_UDP_PORT)
    let udp_handle = {
        let running_udp = running.clone();
        let peers_udp = peers.clone();
        let app_udp = app.clone();
        let my_peer = peer_id.clone();
        let my_name_udp = my_name.clone();
        let tag_udp = clean_tag.clone();
        std::thread::spawn(move || {
            let mut recv_sock = None;
            for attempt in 0..3 {
                if let Ok(s) = UdpSocket::bind(format!("0.0.0.0:{LAN_UDP_PORT}")) {
                    let _ = s.set_read_timeout(Some(Duration::from_millis(400)));
                    recv_sock = Some(s);
                    break;
                }
                if attempt < 2 && running_udp.load(Ordering::Relaxed) {
                    std::thread::sleep(Duration::from_millis(40));
                }
            }
            let send_sock = UdpSocket::bind("0.0.0.0:0").ok();
            if let Some(ref s) = send_sock {
                let _ = s.set_broadcast(true);
            }

            let beacon_bytes = serde_json::to_vec(&LanBeacon {
                t: "dots-lan".to_string(),
                r: tag_udp.clone(),
                p: my_peer.clone(),
                n: my_name_udp,
                pl: "windows".to_string(),
                port: tcp_port,
            })
            .unwrap_or_default();

            let mut ifaces: Vec<(Ipv4Addr, Ipv4Addr)> = Vec::new();
            let mut iface_sockets: Vec<(Ipv4Addr, UdpSocket)> = Vec::new();
            let mut last_iface_scan = Instant::now() - Duration::from_secs(30);
            let mut last_beacon = Instant::now() - Duration::from_secs(10);
            let mut last_prune = Instant::now();
            let mut buf = [0u8; 1024];

            while running_udp.load(Ordering::Relaxed) {
                if last_iface_scan.elapsed() >= Duration::from_secs(15) {
                    last_iface_scan = Instant::now();
                    let next_ifaces = win_monitors::local_ipv4_interfaces();
                    if next_ifaces != ifaces {
                        ifaces = next_ifaces;
                        iface_sockets.clear();
                        for (local_ip, bcast_ip) in &ifaces {
                            if let Ok(s) = UdpSocket::bind(SocketAddr::new(IpAddr::V4(*local_ip), 0)) {
                                let _ = s.set_broadcast(true);
                                iface_sockets.push((*bcast_ip, s));
                            }
                        }
                    }
                }

                if last_beacon.elapsed() >= Duration::from_secs(3) {
                    last_beacon = Instant::now();
                    if !iface_sockets.is_empty() {
                        for (bcast_ip, s) in &iface_sockets {
                            let _ = s.send_to(&beacon_bytes, SocketAddr::new(IpAddr::V4(*bcast_ip), LAN_UDP_PORT));
                            let _ = s.send_to(&beacon_bytes, SocketAddr::new(IpAddr::V4(Ipv4Addr::BROADCAST), LAN_UDP_PORT));
                        }
                    } else if let Some(ref s) = send_sock {
                        let _ = s.send_to(&beacon_bytes, format!("255.255.255.255:{LAN_UDP_PORT}"));
                    }
                }

                let mut changed = false;
                if let Some(ref s) = recv_sock {
                    if let Ok((n, src)) = s.recv_from(&mut buf) {
                        if let Ok(b) = serde_json::from_slice::<LanBeacon>(&buf[..n]) {
                            if b.t == "dots-lan" && b.r == tag_udp && b.p != my_peer && b.port > 0 {
                                if let Ok(mut map) = peers_udp.lock() {
                                    let addr = src.ip().to_string();
                                    let is_changed = match map.get(&b.p) {
                                        None => true,
                                        Some(prev) => prev.info.addr != addr || prev.info.port != b.port,
                                    };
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
                                            hinted: false,
                                        },
                                    );
                                    if is_changed {
                                        changed = true;
                                    }
                                }
                            }
                        }
                    }
                } else {
                    std::thread::sleep(Duration::from_millis(400));
                }

                if last_prune.elapsed() >= Duration::from_secs(4) {
                    last_prune = Instant::now();
                    if let Ok(mut map) = peers_udp.lock() {
                        let before = map.len();
                        map.retain(|_, v| v.hinted || v.last_seen.elapsed() < Duration::from_secs(12));
                        if map.len() != before {
                            changed = true;
                        }
                    }
                }

                if changed {
                    emit_lan_peers(&app_udp, &peers_udp);
                }
            }
        })
    };

    if let Ok(mut guard) = lan_slot().lock() {
        *guard = Some(LanState {
            running,
            peers,
            probing,
            room_tag: clean_tag,
            peer_id,
            display_name: my_name,
            tcp_port,
            app,
            udp_handle: Some(udp_handle),
        });
    }

    Ok(LanLocalInfo {
        port: tcp_port,
        addrs: win_monitors::local_private_ipv4_addrs(),
    })
}

#[tauri::command]
pub fn lan_stop() {
    let old = lan_slot().lock().ok().and_then(|mut guard| guard.take());
    if let Some(mut st) = old {
        st.running.store(false, Ordering::Relaxed);
        if let Ok(mut map) = st.peers.lock() {
            map.clear();
        }
        if let Some(handle) = st.udp_handle.take() {
            let _ = handle.join();
        }
    }
}

#[tauri::command]
pub fn lan_probe_candidates(
    peer_id: String,
    name: String,
    platform: String,
    addrs: Vec<String>,
    port: u16,
) {
    let snapshot = lan_slot().lock().ok().and_then(|guard| {
        guard.as_ref().map(|st| {
            (
                st.running.clone(),
                st.peers.clone(),
                st.probing.clone(),
                st.app.clone(),
                st.room_tag.clone(),
                st.peer_id.clone(),
                st.display_name.clone(),
                st.tcp_port,
            )
        })
    });
    if let Some((running, peers, probing, app, room_tag, my_peer_id, my_name, my_tcp_port)) = snapshot {
        spawn_probe_candidates(
            running,
            peers,
            probing,
            app,
            room_tag,
            my_peer_id,
            my_name,
            my_tcp_port,
            peer_id,
            name,
            platform,
            addrs,
            port,
        );
    }
}

#[tauri::command]
pub fn lan_prune_hinted(online_peer_ids: Vec<String>) {
    let online: HashSet<String> = online_peer_ids.into_iter().collect();
    let target = lan_slot()
        .lock()
        .ok()
        .and_then(|guard| guard.as_ref().map(|st| (st.app.clone(), st.peers.clone())));
    if let Some((app, peers)) = target {
        let mut changed = false;
        if let Ok(mut map) = peers.lock() {
            let before = map.len();
            map.retain(|k, v| !v.hinted || online.contains(k));
            changed = map.len() != before;
        }
        if changed {
            emit_lan_peers(&app, &peers);
        }
    }
}

#[tauri::command]
pub fn lan_send(to_peer_id: String, envelope_json: String) -> bool {
    let target = lan_slot().lock().ok().and_then(|g| {
        g.as_ref().and_then(|st| {
            st.peers
                .lock()
                .ok()
                .and_then(|m| m.get(&to_peer_id).map(|e| (e.info.clone(), e.hinted, st.app.clone(), st.peers.clone())))
        })
    });
    let Some((peer, was_hinted, app, peers)) = target else {
        return false;
    };
    let bytes = envelope_json.as_bytes();
    if bytes.is_empty() || bytes.len() > MAX_LAN_PAYLOAD_BYTES {
        return false;
    }
    let Ok(addr) = format!("{}:{}", peer.addr, peer.port).parse::<SocketAddr>() else {
        return false;
    };
    let send_ok = (|| -> bool {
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
    })();
    if !send_ok && was_hinted {
        let mut removed = false;
        if let Ok(mut map) = peers.lock() {
            if map.get(&to_peer_id).map(|e| e.hinted).unwrap_or(false) {
                map.remove(&to_peer_id);
                removed = true;
            }
        }
        if removed {
            emit_lan_peers(&app, &peers);
        }
    }
    send_ok
}

// MARK: - Files, Folders (Auto-ZIP), Received Files & Base64

fn encode_base64(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(input.len().div_ceil(3) * 4);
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

fn resolve_download_dir(custom: Option<&str>) -> PathBuf {
    if let Some(raw) = custom {
        let trimmed = raw.trim();
        if !trimmed.is_empty() {
            return PathBuf::from(trimmed);
        }
    }
    dirs::download_dir()
        .or_else(dirs::data_dir)
        .unwrap_or_else(std::env::temp_dir)
        .join("Dots Companion")
}

#[tauri::command]
pub fn get_default_download_dir() -> String {
    resolve_download_dir(None).to_string_lossy().into_owned()
}

#[tauri::command]
pub fn pick_download_folder(initial_dir: Option<String>) -> Option<String> {
    #[cfg(target_os = "windows")]
    {
        let start = resolve_download_dir(initial_dir.as_deref());
        let _ = fs::create_dir_all(&start);
        let script = format!(
            r#"Add-Type -AssemblyName System.Windows.Forms;
$d = New-Object System.Windows.Forms.FolderBrowserDialog;
$d.Description = 'Выберите папку для загрузок Dots Companion';
$d.SelectedPath = '{}';
if ($d.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {{
  [Console]::OutputEncoding = [System.Text.Encoding]::UTF8;
  Write-Output $d.SelectedPath
}}"#,
            start.to_string_lossy().replace('\'', "''")
        );
        hidden_command("powershell")
            .args(["-NoProfile", "-STA", "-WindowStyle", "Hidden", "-Command", &script])
            .output()
            .ok()
            .filter(|o| o.status.success())
            .and_then(|o| String::from_utf8(o.stdout).ok())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = initial_dir;
        None
    }
}

struct OpenReadStream {
    file: fs::File,
    temp_zip: Option<PathBuf>,
    last_activity: Instant,
}

struct OpenWriteStream {
    file: fs::File,
    part_path: PathBuf,
    dir: PathBuf,
    file_name: String,
    last_activity: Instant,
}

const STREAM_STALE_TIMEOUT: Duration = Duration::from_secs(600);

fn prune_stale_read_streams(map: &mut HashMap<String, OpenReadStream>) {
    let stale: Vec<String> = map
        .iter()
        .filter(|(_, v)| v.last_activity.elapsed() > STREAM_STALE_TIMEOUT)
        .map(|(k, _)| k.clone())
        .collect();
    for k in stale {
        if let Some(entry) = map.remove(&k) {
            if let Some(tmp) = entry.temp_zip {
                let _ = fs::remove_file(tmp);
            }
        }
    }
}

fn prune_stale_write_streams(map: &mut HashMap<String, OpenWriteStream>) {
    let stale: Vec<String> = map
        .iter()
        .filter(|(_, v)| v.last_activity.elapsed() > STREAM_STALE_TIMEOUT)
        .map(|(k, _)| k.clone())
        .collect();
    for k in stale {
        if let Some(entry) = map.remove(&k) {
            drop(entry.file);
            let _ = fs::remove_file(entry.part_path);
        }
    }
}

static READ_STREAMS: OnceLock<Mutex<HashMap<String, OpenReadStream>>> = OnceLock::new();
static WRITE_STREAMS: OnceLock<Mutex<HashMap<String, OpenWriteStream>>> = OnceLock::new();

fn read_streams() -> &'static Mutex<HashMap<String, OpenReadStream>> {
    READ_STREAMS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn write_streams() -> &'static Mutex<HashMap<String, OpenWriteStream>> {
    WRITE_STREAMS.get_or_init(|| Mutex::new(HashMap::new()))
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StreamOpenInfo {
    pub stream_id: String,
    pub file_name: String,
    pub file_size: u64,
    pub is_directory: bool,
}

#[tauri::command]
pub fn stream_open_read(path: String) -> Result<StreamOpenInfo, String> {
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

    let (open_path, final_name, temp_zip) = if is_dir {
        let zip_name = format!("{base_name}.zip");
        let tmp = std::env::temp_dir().join(format!("dots-{}-{zip_name}", Uuid::new_v4()));
        let parent = src.parent().unwrap_or_else(|| Path::new("."));
        let ok = hidden_command("tar")
            .args(["-a", "-cf", &tmp.to_string_lossy(), "-C", &parent.to_string_lossy(), &base_name])
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        if !ok {
            let _ = fs::remove_file(&tmp);
            return Err("Не удалось сжать папку в ZIP".to_string());
        }
        (tmp.clone(), zip_name, Some(tmp))
    } else {
        (src, base_name, None)
    };

    let file = fs::File::open(&open_path).map_err(|e| {
        if let Some(ref z) = temp_zip {
            let _ = fs::remove_file(z);
        }
        e.to_string()
    })?;
    let file_size = file.metadata().map(|m| m.len()).unwrap_or(0);
    let stream_id = Uuid::new_v4().to_string();
    if let Ok(mut map) = read_streams().lock() {
        prune_stale_read_streams(&mut map);
        map.insert(
            stream_id.clone(),
            OpenReadStream {
                file,
                temp_zip,
                last_activity: Instant::now(),
            },
        );
    }
    Ok(StreamOpenInfo {
        stream_id,
        file_name: final_name,
        file_size,
        is_directory: is_dir,
    })
}

#[tauri::command]
pub fn stream_read_chunk(stream_id: String, chunk_size: usize) -> Result<Option<String>, String> {
    let size = chunk_size.clamp(64 * 1024, 1024 * 1024);
    let mut buf = vec![0u8; size];
    let mut eof = false;
    let n = {
        let mut map = read_streams().lock().map_err(|_| "lock poisoned".to_string())?;
        let Some(entry) = map.get_mut(&stream_id) else {
            return Ok(None);
        };
        let read_n = entry.file.read(&mut buf).map_err(|e| e.to_string())?;
        entry.last_activity = Instant::now();
        if read_n == 0 {
            eof = true;
        }
        read_n
    };
    if eof {
        if let Ok(mut map) = read_streams().lock() {
            if let Some(entry) = map.remove(&stream_id) {
                if let Some(tmp) = entry.temp_zip {
                    let _ = fs::remove_file(tmp);
                }
            }
        }
        return Ok(None);
    }
    Ok(Some(encode_base64(&buf[..n])))
}

#[tauri::command]
pub fn stream_close_read(stream_id: String) {
    if let Ok(mut map) = read_streams().lock() {
        if let Some(entry) = map.remove(&stream_id) {
            if let Some(tmp) = entry.temp_zip {
                let _ = fs::remove_file(tmp);
            }
        }
    }
}

#[tauri::command]
pub fn stream_open_write(
    transfer_id: String,
    file_name: String,
    download_dir: Option<String>,
) -> Result<(), String> {
    let dir = resolve_download_dir(download_dir.as_deref());
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let safe: String = Path::new(&file_name)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("file.bin")
        .chars()
        .map(|c| if c == '/' || c == '\\' || c == ':' { '_' } else { c })
        .take(120)
        .collect();
    let part_path = dir.join(format!(".{transfer_id}.part"));
    let file = fs::File::create(&part_path).map_err(|e| e.to_string())?;
    if let Ok(mut map) = write_streams().lock() {
        prune_stale_write_streams(&mut map);
        if let Some(old) = map.remove(&transfer_id) {
            drop(old.file);
            let _ = fs::remove_file(old.part_path);
        }
        map.insert(
            transfer_id,
            OpenWriteStream {
                file,
                part_path,
                dir,
                file_name: safe,
                last_activity: Instant::now(),
            },
        );
    }
    Ok(())
}

#[tauri::command]
pub fn stream_write_chunk(transfer_id: String, base64: String) -> Result<usize, String> {
    let bytes = decode_base64(&base64).ok_or_else(|| "bad base64".to_string())?;
    let mut map = write_streams().lock().map_err(|_| "lock poisoned".to_string())?;
    let Some(entry) = map.get_mut(&transfer_id) else {
        return Err("stream not open".to_string());
    };
    entry.file.write_all(&bytes).map_err(|e| e.to_string())?;
    entry.last_activity = Instant::now();
    Ok(bytes.len())
}

#[tauri::command]
pub fn stream_finish_write(transfer_id: String) -> Result<String, String> {
    let entry = {
        let mut map = write_streams().lock().map_err(|_| "lock poisoned".to_string())?;
        map.remove(&transfer_id)
    };
    let Some(mut entry) = entry else {
        return Err("stream not open".to_string());
    };
    let _ = entry.file.flush();
    drop(entry.file);
    let mut target = entry.dir.join(&entry.file_name);
    if target.exists() {
        target = entry
            .dir
            .join(format!("{}-{}", &Uuid::new_v4().to_string()[..6], entry.file_name));
    }
    fs::rename(&entry.part_path, &target).map_err(|e| {
        let _ = fs::remove_file(&entry.part_path);
        e.to_string()
    })?;
    Ok(target.to_string_lossy().into_owned())
}

#[tauri::command]
pub fn save_received_file(
    file_name: String,
    base64: String,
    download_dir: Option<String>,
) -> Result<String, String> {
    let bytes = decode_base64(&base64).ok_or_else(|| "bad base64".to_string())?;
    let base = resolve_download_dir(download_dir.as_deref());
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

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FilePreviewData {
    pub kind: String,
    pub mime: String,
    pub content: Option<String>,
    pub size: u64,
    pub truncated: bool,
}

#[tauri::command]
pub fn read_file_preview(path: String) -> Option<FilePreviewData> {
    let p = PathBuf::from(&path);
    let meta = fs::metadata(&p).ok()?;
    if !meta.is_file() {
        return None;
    }
    let size = meta.len();
    let ext = p
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    let img_mime = match ext.as_str() {
        "png" => Some("image/png"),
        "jpg" | "jpeg" => Some("image/jpeg"),
        "gif" => Some("image/gif"),
        "webp" => Some("image/webp"),
        "bmp" => Some("image/bmp"),
        "svg" => Some("image/svg+xml"),
        "ico" => Some("image/x-icon"),
        _ => None,
    };
    if let Some(mime) = img_mime {
        if size <= 8 * 1024 * 1024 {
            if let Ok(bytes) = fs::read(&p) {
                return Some(FilePreviewData {
                    kind: "image".to_string(),
                    mime: mime.to_string(),
                    content: Some(format!("data:{};base64,{}", mime, encode_base64(&bytes))),
                    size,
                    truncated: false,
                });
            }
        }
    }
    let is_text = matches!(
        ext.as_str(),
        "txt" | "md" | "json" | "js" | "jsx" | "ts" | "tsx" | "py" | "rs" | "swift" | "css"
            | "scss" | "html" | "htm" | "xml" | "yaml" | "yml" | "toml" | "log" | "csv" | "ini"
            | "cfg" | "conf" | "sh" | "bash" | "zsh" | "ps1" | "bat" | "cmd" | "sql" | "env"
            | "c" | "cpp" | "h" | "hpp" | "go" | "java" | "kt" | "rb" | "php" | "vue" | "svelte"
    );
    if is_text {
        const MAX_TEXT_BYTES: u64 = 65_536;
        if let Ok(file) = fs::File::open(&p) {
            let mut buf = Vec::new();
            let _ = file.take(MAX_TEXT_BYTES).read_to_end(&mut buf);
            let text = String::from_utf8_lossy(&buf).into_owned();
            return Some(FilePreviewData {
                kind: "text".to_string(),
                mime: "text/plain".to_string(),
                content: Some(text),
                size,
                truncated: size > MAX_TEXT_BYTES,
            });
        }
    }
    Some(FilePreviewData {
        kind: "binary".to_string(),
        mime: "application/octet-stream".to_string(),
        content: None,
        size,
        truncated: false,
    })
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
        hidden_command("cmd")
            .args(["/C", "start", "", &path])
            .spawn()
            .is_ok()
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
        out
            .filter(|o| o.status.success())
            .and_then(|o| String::from_utf8(o.stdout).ok())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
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
pub async fn get_system_mic_state() -> SystemMicState {
    tauri::async_runtime::spawn_blocking(|| SystemMicState {
        in_use: win_monitors::is_mic_in_use(),
        muted: win_monitors::get_mic_muted(),
    })
    .await
    .unwrap_or(SystemMicState {
        in_use: false,
        muted: false,
    })
}

#[tauri::command]
pub async fn toggle_system_mic_mute() -> bool {
    tauri::async_runtime::spawn_blocking(win_monitors::toggle_mic_mute)
        .await
        .unwrap_or(false)
}

// MARK: - Windows Media Playing (SMTC) & Network/VPN Health Monitor

#[tauri::command]
pub async fn get_system_media_playing() -> bool {
    tauri::async_runtime::spawn_blocking(win_monitors::is_media_playing)
        .await
        .unwrap_or(false)
}

#[tauri::command]
pub async fn get_fullscreen_video_active() -> bool {
    tauri::async_runtime::spawn_blocking(win_monitors::is_fullscreen_video_active)
        .await
        .unwrap_or(false)
}

#[tauri::command]
pub fn set_fullscreen_video_hidden(app: AppHandle, hidden: bool) {
    if let Some(win) = app.get_webview_window("main") {
        if hidden {
            let _ = win.hide();
        } else {
            let _ = win.show();
        }
    }
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SystemHealthState {
    pub network_online: bool,
    pub vpn_active: bool,
}

#[tauri::command]
pub async fn get_system_health() -> SystemHealthState {
    tauri::async_runtime::spawn_blocking(|| {
        let network_online = "1.1.1.1:443"
            .parse::<SocketAddr>()
            .ok()
            .and_then(|a| TcpStream::connect_timeout(&a, Duration::from_millis(1200)).ok())
            .is_some()
            || "8.8.8.8:53"
                .parse::<SocketAddr>()
                .ok()
                .and_then(|a| TcpStream::connect_timeout(&a, Duration::from_millis(1200)).ok())
                .is_some();

        let vpn_active = win_monitors::is_vpn_active();

        SystemHealthState {
            network_online,
            vpn_active,
        }
    })
    .await
    .unwrap_or(SystemHealthState {
        network_online: true,
        vpn_active: false,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn native_monitors_fast_and_safe() {
        let t0 = Instant::now();
        let mic_in_use = win_monitors::is_mic_in_use();
        let mic_muted = win_monitors::get_mic_muted();
        let media = win_monitors::is_media_playing();
        let vpn = win_monitors::is_vpn_active();
        let elapsed = t0.elapsed();
        eprintln!(
            "[audit] native monitors: mic_in_use={}, mic_muted={}, media_playing={}, vpn_active={} in {:?}",
            mic_in_use, mic_muted, media, vpn, elapsed
        );
        assert!(elapsed < Duration::from_secs(2), "native monitors took too long: {elapsed:?}");
    }

    #[test]
    fn stream_105mb_roundtrip_no_leak() {
        let tmp_dir = std::env::temp_dir().join(format!("dots-stream-test-{}", Uuid::new_v4()));
        fs::create_dir_all(&tmp_dir).unwrap();
        let src_path = tmp_dir.join("payload-105mb.bin");
        let dst_dir = tmp_dir.join("recv");
        fs::create_dir_all(&dst_dir).unwrap();

        // Create 105 MB file in 1 MB chunks
        let total_mb = 105usize;
        {
            let mut f = fs::File::create(&src_path).unwrap();
            let block = vec![0x5Au8; 1024 * 1024];
            for _ in 0..total_mb {
                f.write_all(&block).unwrap();
            }
        }

        let info = stream_open_read(src_path.to_string_lossy().into_owned()).unwrap();
        assert_eq!(info.file_size, (total_mb * 1024 * 1024) as u64);

        let tid = Uuid::new_v4().to_string();
        stream_open_write(
            tid.clone(),
            info.file_name.clone(),
            Some(dst_dir.to_string_lossy().into_owned()),
        )
        .unwrap();

        let mut chunks = 0usize;
        let mut written = 0usize;
        while let Some(b64) = stream_read_chunk(info.stream_id.clone(), 512 * 1024).unwrap() {
            written += stream_write_chunk(tid.clone(), b64).unwrap();
            chunks += 1;
        }
        let saved = stream_finish_write(tid).unwrap();
        assert_eq!(written, total_mb * 1024 * 1024);
        assert_eq!(chunks, total_mb * 2);
        assert_eq!(fs::metadata(&saved).unwrap().len(), info.file_size);
        assert!(read_streams().lock().unwrap().is_empty());
        assert!(write_streams().lock().unwrap().is_empty());

        let _ = fs::remove_dir_all(&tmp_dir);
    }
}
