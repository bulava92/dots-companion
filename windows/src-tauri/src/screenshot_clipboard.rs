use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use notify::{EventKind, RecommendedWatcher, RecursiveMode, Watcher};

use crate::window_ctrl::InnerState;

fn candidate_screenshot_dirs() -> Vec<PathBuf> {
    let mut dirs_out: Vec<PathBuf> = Vec::new();
    let mut seen: HashSet<PathBuf> = HashSet::new();

    let mut push_if_exists = |p: PathBuf| {
        if p.is_dir() && seen.insert(p.clone()) {
            dirs_out.push(p);
        }
    };

    if let Some(pic) = dirs::picture_dir() {
        push_if_exists(pic.join("Screenshots"));
    }
    if let Some(home) = dirs::home_dir() {
        push_if_exists(home.join("Pictures").join("Screenshots"));
        push_if_exists(home.join("OneDrive").join("Pictures").join("Screenshots"));
    }
    for env_key in ["OneDrive", "OneDriveConsumer", "OneDriveCommercial"] {
        if let Ok(val) = std::env::var(env_key) {
            if !val.trim().is_empty() {
                push_if_exists(PathBuf::from(val).join("Pictures").join("Screenshots"));
            }
        }
    }
    dirs_out
}

fn is_screenshot_image(path: &Path) -> bool {
    let Some(name) = path.file_name().and_then(|s| s.to_str()) else {
        return false;
    };
    if name.starts_with('.') || name.starts_with('~') {
        return false;
    }
    let ext = path
        .extension()
        .and_then(|s| s.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    matches!(ext.as_str(), "png" | "jpg" | "jpeg" | "bmp")
}

fn wait_for_stable_file(path: &Path) -> Option<Vec<u8>> {
    let mut last_len: Option<u64> = None;
    for attempt in 0..8 {
        std::thread::sleep(Duration::from_millis(if attempt == 0 { 80 } else { 90 }));
        let meta = std::fs::metadata(path).ok()?;
        let len = meta.len();
        if len > 0 && last_len == Some(len) {
            if let Ok(bytes) = std::fs::read(path) {
                if !bytes.is_empty() {
                    return Some(bytes);
                }
            }
        }
        last_len = Some(len);
    }
    std::fs::read(path).ok().filter(|b| !b.is_empty())
}

#[cfg(windows)]
fn copy_image_bytes_to_clipboard(bytes: &[u8], is_png: bool) -> bool {
    use std::ptr::copy_nonoverlapping;
    use windows::core::PCWSTR;
    use windows::Win32::Foundation::{GlobalFree, HANDLE, HGLOBAL};
    use windows::Win32::System::DataExchange::{
        CloseClipboard, EmptyClipboard, OpenClipboard, RegisterClipboardFormatW, SetClipboardData,
    };
    use windows::Win32::System::Memory::{GlobalAlloc, GlobalLock, GlobalUnlock, GMEM_MOVEABLE};

    const CF_DIB: u32 = 8;

    fn build_dib_from_png(png_bytes: &[u8]) -> Option<Vec<u8>> {
        let img = tauri::image::Image::from_bytes(png_bytes).ok()?;
        let w = img.width() as usize;
        let h = img.height() as usize;
        let rgba = img.rgba();
        if w == 0 || h == 0 || rgba.len() < w * h * 4 {
            return None;
        }
        let header_size = 40usize;
        let pixel_bytes = w * h * 4;
        let mut dib = Vec::with_capacity(header_size + pixel_bytes);
        // BITMAPINFOHEADER (40 bytes, little-endian)
        dib.extend_from_slice(&(header_size as u32).to_le_bytes()); // biSize
        dib.extend_from_slice(&(w as i32).to_le_bytes());           // biWidth
        dib.extend_from_slice(&(h as i32).to_le_bytes());           // biHeight (positive = bottom-up)
        dib.extend_from_slice(&1u16.to_le_bytes());                 // biPlanes
        dib.extend_from_slice(&32u16.to_le_bytes());                // biBitCount
        dib.extend_from_slice(&0u32.to_le_bytes());                 // biCompression = BI_RGB
        dib.extend_from_slice(&(pixel_bytes as u32).to_le_bytes()); // biSizeImage
        dib.extend_from_slice(&0i32.to_le_bytes());                 // biXPelsPerMeter
        dib.extend_from_slice(&0i32.to_le_bytes());                 // biYPelsPerMeter
        dib.extend_from_slice(&0u32.to_le_bytes());                 // biClrUsed
        dib.extend_from_slice(&0u32.to_le_bytes());                 // biClrImportant

        // Bottom-up BGRA rows
        for row in (0..h).rev() {
            let start = row * w * 4;
            let slice = &rgba[start..start + w * 4];
            for px in slice.chunks_exact(4) {
                dib.push(px[2]); // B
                dib.push(px[1]); // G
                dib.push(px[0]); // R
                dib.push(px[3]); // A
            }
        }
        Some(dib)
    }

    unsafe fn set_format(format: u32, payload: &[u8]) -> bool {
        let Ok(hmem) = GlobalAlloc(GMEM_MOVEABLE, payload.len()) else {
            return false;
        };
        let ptr = GlobalLock(hmem) as *mut u8;
        if ptr.is_null() {
            let _ = GlobalFree(Some(hmem));
            return false;
        }
        copy_nonoverlapping(payload.as_ptr(), ptr, payload.len());
        let _ = GlobalUnlock(hmem);
        if SetClipboardData(format, Some(HANDLE(hmem.0))).is_err() {
            let _ = GlobalFree(Some(HGLOBAL(hmem.0)));
            return false;
        }
        true
    }

    let dib = if is_png { build_dib_from_png(bytes) } else { None };
    if !is_png && dib.is_none() {
        return false;
    }

    unsafe {
        // Retry briefly if another process holds the clipboard
        let mut opened = false;
        for _ in 0..5 {
            if OpenClipboard(None).is_ok() {
                opened = true;
                break;
            }
            std::thread::sleep(Duration::from_millis(35));
        }
        if !opened {
            return false;
        }
        let _ = EmptyClipboard();
        let mut ok = false;
        if let Some(ref dib_bytes) = dib {
            if set_format(CF_DIB, dib_bytes) {
                ok = true;
            }
        }
        if is_png {
            let png_name: Vec<u16> = "PNG\0".encode_utf16().collect();
            let png_fmt = RegisterClipboardFormatW(PCWSTR(png_name.as_ptr()));
            if png_fmt != 0 && set_format(png_fmt, bytes) {
                ok = true;
            }
        }
        let _ = CloseClipboard();
        ok
    }
}

#[cfg(not(windows))]
fn copy_image_bytes_to_clipboard(_bytes: &[u8], _is_png: bool) -> bool {
    false
}

pub fn start_screenshot_watcher(inner: Arc<Mutex<InnerState>>) {
    std::thread::spawn(move || {
        let dirs_to_watch = candidate_screenshot_dirs();
        if dirs_to_watch.is_empty() {
            return;
        }
        let (tx, rx) = std::sync::mpsc::channel::<PathBuf>();
        let mut watcher: RecommendedWatcher = match notify::recommended_watcher(move |res: notify::Result<notify::Event>| {
            if let Ok(event) = res {
                match event.kind {
                    EventKind::Create(_) | EventKind::Modify(_) => {
                        for p in event.paths {
                            if is_screenshot_image(&p) {
                                let _ = tx.send(p);
                            }
                        }
                    }
                    _ => {}
                }
            }
        }) {
            Ok(w) => w,
            Err(_) => return,
        };

        for dir in &dirs_to_watch {
            let _ = watcher.watch(dir, RecursiveMode::NonRecursive);
        }

        let mut processed: HashSet<String> = HashSet::new();
        while let Ok(path) = rx.recv() {
            let (enabled, delete_original) = match inner.lock() {
                Ok(st) => (
                    st.settings.screenshot_to_clipboard,
                    st.settings.screenshot_delete_original,
                ),
                Err(_) => continue,
            };
            if !enabled {
                continue;
            }
            let mtime_secs = std::fs::metadata(&path)
                .and_then(|m| m.modified())
                .ok()
                .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                .map(|d| d.as_secs())
                .unwrap_or(0);
            let now_secs = SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .map(|d| d.as_secs())
                .unwrap_or(0);
            if mtime_secs > 0 && now_secs.saturating_sub(mtime_secs) > 15 {
                continue;
            }
            let dedup = format!("{}|{}", path.to_string_lossy(), mtime_secs);
            if processed.contains(&dedup) {
                continue;
            }
            let Some(bytes) = wait_for_stable_file(&path) else {
                continue;
            };
            let is_png = path
                .extension()
                .and_then(|s| s.to_str())
                .map(|s| s.eq_ignore_ascii_case("png"))
                .unwrap_or(false);
            if copy_image_bytes_to_clipboard(&bytes, is_png) {
                processed.insert(dedup);
                if processed.len() > 200 {
                    processed.clear();
                }
                if delete_original {
                    let _ = std::fs::remove_file(&path);
                }
            }
        }
    });
}
