#[cfg(target_os = "windows")]
use std::ffi::c_void;
#[cfg(target_os = "windows")]
use std::sync::atomic::{AtomicBool, Ordering};
#[cfg(target_os = "windows")]
use std::sync::{mpsc, OnceLock};

#[cfg(target_os = "windows")]
static LAST_MIC_MUTED: AtomicBool = AtomicBool::new(false);
#[cfg(target_os = "windows")]
static LAST_MEDIA_PLAYING: AtomicBool = AtomicBool::new(false);
#[cfg(target_os = "windows")]
static SMTC_IN_FLIGHT: AtomicBool = AtomicBool::new(false);
#[cfg(target_os = "windows")]
static SMTC_WORKER: OnceLock<mpsc::SyncSender<mpsc::SyncSender<bool>>> = OnceLock::new();

#[cfg(target_os = "windows")]
const VPN_KEYWORDS: &[&str] = &[
    "wireguard",
    "tap",
    "tun",
    "vpn",
    "wintun",
    "openvpn",
    "cisco",
    "fortinet",
    "amnezia",
    "sing-box",
    "nekoray",
    "tailscale",
    "zerotier",
];

/// Native Windows Registry read of ConsentStore\microphone (0 PowerShell spawns, < 0.2ms).
#[cfg(target_os = "windows")]
pub fn is_mic_in_use() -> bool {
    const ROOTS: &[&str] = &[
        r"SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone",
        r"SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone\NonPackaged",
    ];
    for root in ROOTS {
        let Ok(key) = windows_registry::CURRENT_USER.open(root) else {
            continue;
        };
        let Ok(subkeys) = key.keys() else {
            continue;
        };
        for sub_name in subkeys {
            if let Ok(sub) = key.open(&sub_name) {
                if let Ok(stop_time) = sub.get_u64("LastUsedTimeStop") {
                    if stop_time == 0 {
                        return true;
                    }
                }
            }
        }
    }
    false
}

#[cfg(not(target_os = "windows"))]
pub fn is_mic_in_use() -> bool {
    false
}

/// Native COM Core Audio query/toggle of default capture endpoint mute state (0 PowerShell spawns).
#[cfg(target_os = "windows")]
fn with_default_mic_volume<T>(f: impl FnOnce(&windows::Win32::Media::Audio::Endpoints::IAudioEndpointVolume) -> Option<T>) -> Option<T> {
    use windows::Win32::Media::Audio::Endpoints::IAudioEndpointVolume;
    use windows::Win32::Media::Audio::{eCapture, eConsole, IMMDeviceEnumerator, MMDeviceEnumerator};
    use windows::Win32::System::Com::{
        CoCreateInstance, CoInitializeEx, CoUninitialize, CLSCTX_ALL, COINIT_MULTITHREADED,
    };

    unsafe {
        let hr = CoInitializeEx(None, COINIT_MULTITHREADED);
        let should_uninit = hr.is_ok();
        let res = (|| -> Option<T> {
            let enumerator: IMMDeviceEnumerator =
                CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL).ok()?;
            let device = enumerator.GetDefaultAudioEndpoint(eCapture, eConsole).ok()?;
            let volume: IAudioEndpointVolume = device.Activate(CLSCTX_ALL, None).ok()?;
            f(&volume)
        })();
        if should_uninit {
            CoUninitialize();
        }
        res
    }
}

#[cfg(target_os = "windows")]
pub fn get_mic_muted() -> bool {
    let muted = with_default_mic_volume(|vol| unsafe { vol.GetMute().ok().map(|b| b.as_bool()) })
        .unwrap_or_else(|| LAST_MIC_MUTED.load(Ordering::Relaxed));
    LAST_MIC_MUTED.store(muted, Ordering::Relaxed);
    muted
}

#[cfg(not(target_os = "windows"))]
pub fn get_mic_muted() -> bool {
    false
}

#[cfg(target_os = "windows")]
pub fn toggle_mic_mute() -> bool {
    let next = with_default_mic_volume(|vol| unsafe {
        let cur = vol.GetMute().ok()?.as_bool();
        let target = !cur;
        vol.SetMute(target, std::ptr::null()).ok()?;
        Some(target)
    })
    .unwrap_or_else(|| !LAST_MIC_MUTED.load(Ordering::Relaxed));
    LAST_MIC_MUTED.store(next, Ordering::Relaxed);
    next
}

#[cfg(not(target_os = "windows"))]
pub fn toggle_mic_mute() -> bool {
    false
}

/// Native WinRT SMTC check using a single persistent MTA worker thread, 400ms hard timeout,
/// and single-flight protection so a wedged SMTC broker can never hang the app or spawn threads.
#[cfg(target_os = "windows")]
pub fn is_media_playing() -> bool {
    use std::time::Duration;
    use windows::Media::Control::{
        GlobalSystemMediaTransportControlsSessionManager,
        GlobalSystemMediaTransportControlsSessionPlaybackStatus,
    };
    use windows::Win32::System::Com::{CoInitializeEx, CoUninitialize, COINIT_MULTITHREADED};

    if SMTC_IN_FLIGHT
        .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
        .is_err()
    {
        return LAST_MEDIA_PLAYING.load(Ordering::Relaxed);
    }

    let worker_tx = SMTC_WORKER.get_or_init(|| {
        let (req_tx, req_rx) = mpsc::sync_channel::<mpsc::SyncSender<bool>>(1);
        let _ = std::thread::Builder::new()
            .name("dots-smtc-worker".into())
            .spawn(move || unsafe {
                let hr = CoInitializeEx(None, COINIT_MULTITHREADED);
                let should_uninit = hr.is_ok();
                while let Ok(reply_tx) = req_rx.recv() {
                    struct InFlightGuard;
                    impl Drop for InFlightGuard {
                        fn drop(&mut self) {
                            SMTC_IN_FLIGHT.store(false, Ordering::SeqCst);
                        }
                    }
                    let _guard = InFlightGuard;
                    let playing = (|| -> bool {
                        let Ok(op) = GlobalSystemMediaTransportControlsSessionManager::RequestAsync() else {
                            return false;
                        };
                        let Ok(mgr) = op.join() else {
                            return false;
                        };
                        let Ok(session) = mgr.GetCurrentSession() else {
                            return false;
                        };
                        let Ok(info) = session.GetPlaybackInfo() else {
                            return false;
                        };
                        let Ok(status) = info.PlaybackStatus() else {
                            return false;
                        };
                        status == GlobalSystemMediaTransportControlsSessionPlaybackStatus::Playing
                    })();
                    LAST_MEDIA_PLAYING.store(playing, Ordering::Relaxed);
                    let _ = reply_tx.try_send(playing);
                }
                if should_uninit {
                    CoUninitialize();
                }
            });
        req_tx
    });

    let (reply_tx, reply_rx) = mpsc::sync_channel::<bool>(1);
    if worker_tx.try_send(reply_tx).is_err() {
        SMTC_IN_FLIGHT.store(false, Ordering::SeqCst);
        return LAST_MEDIA_PLAYING.load(Ordering::Relaxed);
    }

    match reply_rx.recv_timeout(Duration::from_millis(400)) {
        Ok(val) => val,
        Err(_) => LAST_MEDIA_PLAYING.load(Ordering::Relaxed),
    }
}

#[cfg(not(target_os = "windows"))]
pub fn is_media_playing() -> bool {
    false
}

/// Native Win32 GetAdaptersAddresses check for active VPN adapters (0 PowerShell/WMI spawns, ~0.3ms).
#[cfg(target_os = "windows")]
pub fn is_vpn_active() -> bool {
    use windows::Win32::Foundation::{ERROR_BUFFER_OVERFLOW, NO_ERROR};
    use windows::Win32::NetworkManagement::IpHelper::{
        GetAdaptersAddresses, GAA_FLAG_SKIP_ANYCAST, GAA_FLAG_SKIP_DNS_SERVER,
        GAA_FLAG_SKIP_MULTICAST, IP_ADAPTER_ADDRESSES_LH,
    };
    use windows::Win32::NetworkManagement::Ndis::IfOperStatusUp;
    use windows::Win32::Networking::WinSock::AF_UNSPEC;

    let flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER;
    let mut size: u32 = 16 * 1024;
    let mut buf: Vec<u8> = vec![0u8; size as usize];

    let status = unsafe {
        GetAdaptersAddresses(
            AF_UNSPEC.0 as u32,
            flags,
            None,
            Some(buf.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH),
            &mut size,
        )
    };
    let status = if status == ERROR_BUFFER_OVERFLOW.0 {
        buf.resize(size as usize, 0);
        unsafe {
            GetAdaptersAddresses(
                AF_UNSPEC.0 as u32,
                flags,
                None,
                Some(buf.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH),
                &mut size,
            )
        }
    } else {
        status
    };

    if status != NO_ERROR.0 {
        return false;
    }

    let mut ptr = buf.as_ptr() as *const IP_ADAPTER_ADDRESSES_LH;
    let _keep_alive = &buf as *const Vec<u8> as *const c_void;
    while !ptr.is_null() {
        let adapter = unsafe { &*ptr };
        if adapter.OperStatus == IfOperStatusUp {
            let desc = unsafe { adapter.Description.to_string() }
                .unwrap_or_default()
                .to_ascii_lowercase();
            let friendly = unsafe { adapter.FriendlyName.to_string() }
                .unwrap_or_default()
                .to_ascii_lowercase();
            if VPN_KEYWORDS
                .iter()
                .any(|kw| desc.contains(kw) || friendly.contains(kw))
            {
                return true;
            }
        }
        ptr = adapter.Next;
    }
    false
}

#[cfg(not(target_os = "windows"))]
pub fn is_vpn_active() -> bool {
    false
}

pub fn is_private_ipv4(ip: std::net::Ipv4Addr) -> bool {
    let [a, b, _, _] = ip.octets();
    a == 10 || (a == 172 && (16..=31).contains(&b)) || (a == 192 && b == 168)
}

#[cfg(target_os = "windows")]
const VIRTUAL_LAN_KEYWORDS: &[&str] = &[
    "vethernet",
    "hyper-v",
    "wsl",
    "docker",
    "virtualbox",
    "vmware",
    "loopback",
    "bluetooth",
    "npcap",
];

/// Returns active non-loopback, non-VPN IPv4 interfaces as `(local_ip, directed_broadcast)`.
#[cfg(target_os = "windows")]
pub fn local_ipv4_interfaces() -> Vec<(std::net::Ipv4Addr, std::net::Ipv4Addr)> {
    use std::net::Ipv4Addr;
    use windows::Win32::Foundation::{ERROR_BUFFER_OVERFLOW, NO_ERROR};
    use windows::Win32::NetworkManagement::IpHelper::{
        GetAdaptersAddresses, GAA_FLAG_SKIP_ANYCAST, GAA_FLAG_SKIP_DNS_SERVER,
        GAA_FLAG_SKIP_MULTICAST, IP_ADAPTER_ADDRESSES_LH,
    };
    use windows::Win32::NetworkManagement::Ndis::IfOperStatusUp;
    use windows::Win32::Networking::WinSock::{AF_INET, SOCKADDR_IN};

    let flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER;
    let mut size: u32 = 16 * 1024;
    let mut buf: Vec<u8> = vec![0u8; size as usize];

    let status = unsafe {
        GetAdaptersAddresses(
            AF_INET.0 as u32,
            flags,
            None,
            Some(buf.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH),
            &mut size,
        )
    };
    let status = if status == ERROR_BUFFER_OVERFLOW.0 {
        buf.resize(size as usize, 0);
        unsafe {
            GetAdaptersAddresses(
                AF_INET.0 as u32,
                flags,
                None,
                Some(buf.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH),
                &mut size,
            )
        }
    } else {
        status
    };

    if status != NO_ERROR.0 {
        return Vec::new();
    }

    let mut primary: Vec<(Ipv4Addr, Ipv4Addr)> = Vec::new();
    let mut secondary: Vec<(Ipv4Addr, Ipv4Addr)> = Vec::new();
    let mut ptr = buf.as_ptr() as *const IP_ADAPTER_ADDRESSES_LH;
    let _keep_alive = &buf as *const Vec<u8> as *const c_void;

    while !ptr.is_null() {
        let adapter = unsafe { &*ptr };
        if adapter.OperStatus == IfOperStatusUp && adapter.IfType != 24 {
            let desc = unsafe { adapter.Description.to_string() }
                .unwrap_or_default()
                .to_ascii_lowercase();
            let friendly = unsafe { adapter.FriendlyName.to_string() }
                .unwrap_or_default()
                .to_ascii_lowercase();
            let is_vpn = VPN_KEYWORDS
                .iter()
                .any(|kw| desc.contains(kw) || friendly.contains(kw));
            if !is_vpn {
                let is_virtual = VIRTUAL_LAN_KEYWORDS
                    .iter()
                    .any(|kw| desc.contains(kw) || friendly.contains(kw));
                let mut u_ptr = adapter.FirstUnicastAddress;
                while !u_ptr.is_null() {
                    let unicast = unsafe { &*u_ptr };
                    let lp_sa = unicast.Address.lpSockaddr;
                    if !lp_sa.is_null() && unsafe { (*lp_sa).sa_family } == AF_INET {
                        let sin = unsafe { &*(lp_sa as *const SOCKADDR_IN) };
                        let raw = unsafe { sin.sin_addr.S_un.S_addr };
                        let ip = Ipv4Addr::from(raw.to_ne_bytes());
                        let prefix = unicast.OnLinkPrefixLength;
                        if !ip.is_loopback()
                            && !ip.is_link_local()
                            && !ip.is_unspecified()
                            && (1..=31).contains(&prefix)
                        {
                            let mask = !0u32 << (32 - prefix);
                            let bcast = Ipv4Addr::from((u32::from(ip) & mask) | !mask);
                            let pair = (ip, bcast);
                            if is_virtual {
                                if !secondary.contains(&pair) {
                                    secondary.push(pair);
                                }
                            } else if !primary.contains(&pair) {
                                primary.push(pair);
                            }
                        }
                    }
                    u_ptr = unicast.Next;
                }
            }
        }
        ptr = adapter.Next;
    }

    primary.extend(secondary);
    primary
}

#[cfg(not(target_os = "windows"))]
pub fn local_ipv4_interfaces() -> Vec<(std::net::Ipv4Addr, std::net::Ipv4Addr)> {
    Vec::new()
}

pub fn local_private_ipv4_addrs() -> Vec<String> {
    let mut out = Vec::new();
    for (ip, _) in local_ipv4_interfaces() {
        if is_private_ipv4(ip) {
            let s = ip.to_string();
            if !out.contains(&s) {
                out.push(s);
                if out.len() >= 6 {
                    break;
                }
            }
        }
    }
    out
}

#[cfg(target_os = "windows")]
static LAST_FULLSCREEN_VIDEO_PID: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);

#[cfg(target_os = "windows")]
const WIN_VIDEO_PLAYERS: &[&str] = &[
    "vlc.exe", "mpv.exe", "mpc-hc64.exe", "mpc-hc.exe", "mpc-be64.exe",
    "potplayermini64.exe", "potplayermini.exe", "wmplayer.exe", "video.ui.exe",
    "kodi.exe", "plex.exe", "stremio.exe", "netflix.exe", "kinopoisk.exe",
];

#[cfg(target_os = "windows")]
const WIN_BROWSERS: &[&str] = &[
    "chrome.exe", "msedge.exe", "firefox.exe", "brave.exe", "opera.exe",
    "vivaldi.exe", "yandex.exe", "arc.exe", "zen.exe", "waterfox.exe", "floorp.exe",
];

/// Returns true when the foreground window is a fullscreen video player or a fullscreen browser playing media.
#[cfg(target_os = "windows")]
pub fn is_fullscreen_video_active() -> bool {
    use windows::core::PWSTR;
    use windows::Win32::Foundation::{CloseHandle, RECT};
    use windows::Win32::System::Threading::{
        OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32,
        PROCESS_QUERY_LIMITED_INFORMATION,
    };
    use windows::Win32::UI::WindowsAndMessaging::{
        GetClassNameW, GetForegroundWindow, GetSystemMetrics, GetWindowRect,
        GetWindowThreadProcessId, SM_CXSCREEN, SM_CYSCREEN,
    };

    let hwnd = unsafe { GetForegroundWindow() };
    if hwnd.0.is_null() {
        LAST_FULLSCREEN_VIDEO_PID.store(0, Ordering::Relaxed);
        return false;
    }

    let mut cls_buf = [0u16; 128];
    let cls_len = unsafe { GetClassNameW(hwnd, &mut cls_buf) };
    if cls_len > 0 {
        let cls = String::from_utf16_lossy(&cls_buf[..cls_len as usize]);
        if cls == "Progman" || cls == "WorkerW" || cls == "Shell_TrayWnd" {
            LAST_FULLSCREEN_VIDEO_PID.store(0, Ordering::Relaxed);
            return false;
        }
    }

    let mut rect = RECT::default();
    if unsafe { GetWindowRect(hwnd, &mut rect) }.is_err() {
        LAST_FULLSCREEN_VIDEO_PID.store(0, Ordering::Relaxed);
        return false;
    }
    let sw = unsafe { GetSystemMetrics(SM_CXSCREEN) };
    let sh = unsafe { GetSystemMetrics(SM_CYSCREEN) };
    let width = rect.right - rect.left;
    let height = rect.bottom - rect.top;
    if sw <= 0 || sh <= 0 || width < sw - 2 || height < sh - 2 {
        LAST_FULLSCREEN_VIDEO_PID.store(0, Ordering::Relaxed);
        return false;
    }

    let mut pid: u32 = 0;
    unsafe { GetWindowThreadProcessId(hwnd, Some(&mut pid)) };
    if pid == 0 || pid == std::process::id() {
        LAST_FULLSCREEN_VIDEO_PID.store(0, Ordering::Relaxed);
        return false;
    }

    let exe_name = unsafe {
        let Ok(handle) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) else {
            LAST_FULLSCREEN_VIDEO_PID.store(0, Ordering::Relaxed);
            return false;
        };
        let mut buf = [0u16; 512];
        let mut len = buf.len() as u32;
        let ok = QueryFullProcessImageNameW(handle, PROCESS_NAME_WIN32, PWSTR(buf.as_mut_ptr()), &mut len).is_ok();
        let _ = CloseHandle(handle);
        if !ok || len == 0 {
            LAST_FULLSCREEN_VIDEO_PID.store(0, Ordering::Relaxed);
            return false;
        }
        let full = String::from_utf16_lossy(&buf[..len as usize]).to_ascii_lowercase();
        full.rsplit('\\').next().unwrap_or("").to_string()
    };

    if WIN_VIDEO_PLAYERS.iter().any(|p| *p == exe_name) {
        LAST_FULLSCREEN_VIDEO_PID.store(pid, Ordering::Relaxed);
        return true;
    }
    if WIN_BROWSERS.iter().any(|b| *b == exe_name) {
        if LAST_FULLSCREEN_VIDEO_PID.load(Ordering::Relaxed) == pid || is_media_playing() {
            LAST_FULLSCREEN_VIDEO_PID.store(pid, Ordering::Relaxed);
            return true;
        }
    }

    LAST_FULLSCREEN_VIDEO_PID.store(0, Ordering::Relaxed);
    false
}

#[cfg(not(target_os = "windows"))]
pub fn is_fullscreen_video_active() -> bool {
    false
}

/// Types `text` into the focused window via SendInput (KEYEVENTF_UNICODE), no clipboard.
#[cfg(target_os = "windows")]
fn send_unicode_text(text: &str) -> Result<(), String> {
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT, KEYEVENTF_KEYUP, KEYEVENTF_UNICODE,
        KEYBD_EVENT_FLAGS, VIRTUAL_KEY,
    };
    let units: Vec<u16> = text.encode_utf16().collect();
    let mut start = 0;
    while start < units.len() {
        let mut end = (start + 16).min(units.len());
        if end < units.len() && (0xD800..0xDC00).contains(&units[end - 1]) {
            end -= 1;
        }
        let mut inputs: Vec<INPUT> = Vec::with_capacity((end - start) * 2);
        for &unit in &units[start..end] {
            for flags in [KEYEVENTF_UNICODE, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP] {
                inputs.push(INPUT {
                    r#type: INPUT_KEYBOARD,
                    Anonymous: INPUT_0 {
                        ki: KEYBDINPUT {
                            wVk: VIRTUAL_KEY(0),
                            wScan: unit,
                            dwFlags: KEYBD_EVENT_FLAGS(flags.0),
                            time: 0,
                            dwExtraInfo: 0,
                        },
                    },
                });
            }
        }
        let sent = unsafe { SendInput(&inputs, std::mem::size_of::<INPUT>() as i32) };
        if sent as usize != inputs.len() {
            return Err("SendInput was blocked (target app may run elevated)".to_string());
        }
        start = end;
        std::thread::sleep(std::time::Duration::from_millis(3));
    }
    Ok(())
}

#[tauri::command]
pub async fn type_text(text: String) -> Result<(), String> {
    #[cfg(target_os = "windows")]
    {
        tauri::async_runtime::spawn_blocking(move || send_unicode_text(&text))
            .await
            .map_err(|e| e.to_string())?
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = text;
        Ok(())
    }
}
