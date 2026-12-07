use serde::Serialize;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;
use tauri::{AppHandle, Emitter};

static CLEAN_MODE_ACTIVE: AtomicBool = AtomicBool::new(false);

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CleanModeTick {
    pub active: bool,
    pub remaining: u32,
    pub total: u32,
}

fn emit_tick(app: &AppHandle, active: bool, remaining: u32, total: u32) {
    let _ = app.emit(
        "clean-mode-tick",
        CleanModeTick {
            active,
            remaining,
            total,
        },
    );
}

pub fn start_clean_mode(app: AppHandle, seconds: u32) -> bool {
    if CLEAN_MODE_ACTIVE
        .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
        .is_err()
    {
        return false;
    }

    let total = seconds.max(1);

    #[cfg(windows)]
    {
        start_windows_clean_mode(app, total);
    }

    #[cfg(not(windows))]
    {
        std::thread::spawn(move || {
            for remaining in (1..=total).rev() {
                emit_tick(&app, true, remaining, total);
                std::thread::sleep(Duration::from_secs(1));
            }
            emit_tick(&app, false, 0, total);
            CLEAN_MODE_ACTIVE.store(false, Ordering::SeqCst);
        });
    }

    true
}

#[cfg(windows)]
unsafe extern "system" fn swallow_input_hook(
    code: i32,
    wparam: windows::Win32::Foundation::WPARAM,
    lparam: windows::Win32::Foundation::LPARAM,
) -> windows::Win32::Foundation::LRESULT {
    if code < 0 {
        return windows::Win32::UI::WindowsAndMessaging::CallNextHookEx(None, code, wparam, lparam);
    }
    windows::Win32::Foundation::LRESULT(1)
}

#[cfg(windows)]
fn start_windows_clean_mode(app: AppHandle, total: u32) {
    use std::sync::mpsc;
    use windows::Win32::Foundation::{LPARAM, WPARAM};
    use windows::Win32::System::Threading::GetCurrentThreadId;
    use windows::Win32::UI::WindowsAndMessaging::{
        GetMessageW, PeekMessageW, PostThreadMessageW, SetWindowsHookExW, UnhookWindowsHookEx,
        MSG, PM_NOREMOVE, WH_KEYBOARD_LL, WH_MOUSE_LL, WM_QUIT,
    };

    let (tx, rx) = mpsc::sync_channel::<u32>(1);

    let hook_thread = std::thread::spawn(move || unsafe {
        let mut msg = MSG::default();
        // Force creation of the thread message queue before sharing thread ID.
        let _ = PeekMessageW(&mut msg, None, 0, 0, PM_NOREMOVE);

        let kb_hook = SetWindowsHookExW(WH_KEYBOARD_LL, Some(swallow_input_hook), None, 0).ok();
        let mouse_hook = SetWindowsHookExW(WH_MOUSE_LL, Some(swallow_input_hook), None, 0).ok();

        let tid = GetCurrentThreadId();
        let _ = tx.send(tid);

        while GetMessageW(&mut msg, None, 0, 0).0 > 0 {}

        if let Some(h) = kb_hook {
            let _ = UnhookWindowsHookEx(h);
        }
        if let Some(h) = mouse_hook {
            let _ = UnhookWindowsHookEx(h);
        }
    });

    std::thread::spawn(move || {
        let hook_tid = rx.recv().ok();

        for remaining in (1..=total).rev() {
            emit_tick(&app, true, remaining, total);
            std::thread::sleep(Duration::from_secs(1));
        }

        if let Some(tid) = hook_tid {
            unsafe {
                let _ = PostThreadMessageW(tid, WM_QUIT, WPARAM(0), LPARAM(0));
            }
        }

        let _ = hook_thread.join();
        emit_tick(&app, false, 0, total);
        CLEAN_MODE_ACTIVE.store(false, Ordering::SeqCst);
    });
}
