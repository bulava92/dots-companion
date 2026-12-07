#[cfg(target_os = "windows")]
use std::ffi::c_void;
#[cfg(target_os = "windows")]
use std::sync::atomic::{AtomicBool, Ordering};

#[cfg(target_os = "windows")]
static LAST_MIC_MUTED: AtomicBool = AtomicBool::new(false);
#[cfg(target_os = "windows")]
static LAST_MEDIA_PLAYING: AtomicBool = AtomicBool::new(false);
#[cfg(target_os = "windows")]
static SMTC_IN_FLIGHT: AtomicBool = AtomicBool::new(false);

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

/// Native WinRT SMTC check with MTA init, 400ms hard timeout, and single-flight protection
/// so a wedged Windows SMTC broker can never hang the app or leak worker threads.
#[cfg(target_os = "windows")]
pub fn is_media_playing() -> bool {
    use std::sync::mpsc;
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

    struct InFlightGuard;
    impl Drop for InFlightGuard {
        fn drop(&mut self) {
            SMTC_IN_FLIGHT.store(false, Ordering::SeqCst);
        }
    }

    let (tx, rx) = mpsc::sync_channel::<bool>(1);
    std::thread::spawn(move || {
        let _guard = InFlightGuard;
        let playing = unsafe {
            let hr = CoInitializeEx(None, COINIT_MULTITHREADED);
            let should_uninit = hr.is_ok();
            let res = (|| -> bool {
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
            if should_uninit {
                CoUninitialize();
            }
            res
        };
        LAST_MEDIA_PLAYING.store(playing, Ordering::Relaxed);
        let _ = tx.try_send(playing);
    });

    match rx.recv_timeout(Duration::from_millis(400)) {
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
