use std::fs;
use std::path::PathBuf;
use std::process::Command;
use std::time::Duration;
use tauri::AppHandle;

const ALLOWED_DOWNLOAD_PREFIX: &str =
    "https://github.com/bulava92/dots-companion/releases/download/";

#[tauri::command]
pub fn get_update_platform() -> String {
    if std::env::consts::ARCH == "aarch64" {
        "arm64".to_string()
    } else {
        "x64".to_string()
    }
}

fn validate_update_args(url: &str, file_name: &str) -> Result<(), String> {
    if !url.starts_with(ALLOWED_DOWNLOAD_PREFIX) {
        return Err("Недопустимый URL обновления".to_string());
    }
    let clean = file_name.trim();
    if clean.is_empty()
        || clean.contains('/')
        || clean.contains('\\')
        || clean.contains("..")
        || !clean.to_ascii_lowercase().ends_with(".exe")
    {
        return Err("Недопустимое имя файла установщика".to_string());
    }
    Ok(())
}

#[cfg(target_os = "windows")]
fn configure_hidden_command(cmd: &mut Command) {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    cmd.creation_flags(CREATE_NO_WINDOW);
}

#[cfg(not(target_os = "windows"))]
fn configure_hidden_command(_cmd: &mut Command) {}

#[tauri::command]
pub async fn download_and_install_update(
    app: AppHandle,
    url: String,
    file_name: String,
) -> Result<(), String> {
    validate_update_args(&url, &file_name)?;

    let dest: PathBuf = tauri::async_runtime::spawn_blocking(move || -> Result<PathBuf, String> {
        let dir = std::env::temp_dir().join("DotsCompanion-Update");
        fs::create_dir_all(&dir).map_err(|e| format!("Не удалось создать временную папку: {e}"))?;
        let target = dir.join(&file_name);
        let _ = fs::remove_file(&target);

        let mut curl = Command::new("curl.exe");
        configure_hidden_command(&mut curl);
        let status = curl
            .args(["-fSL", "--retry", "2", "--connect-timeout", "20", "-o"])
            .arg(&target)
            .arg(&url)
            .status()
            .map_err(|e| format!("Не удалось запустить загрузку (curl.exe): {e}"))?;

        if !status.success() {
            let _ = fs::remove_file(&target);
            return Err(format!("Ошибка скачивания обновления (код {:?})", status.code()));
        }

        let meta = fs::metadata(&target)
            .map_err(|e| format!("Скачанный файл недоступен: {e}"))?;
        if meta.len() < 512 * 1024 {
            let _ = fs::remove_file(&target);
            return Err("Скачанный установщик повреждён или слишком мал".to_string());
        }
        Ok(target)
    })
    .await
    .map_err(|e| format!("Ошибка фоновой задачи обновления: {e}"))??;

    let mut installer = Command::new(&dest);
    installer
        .spawn()
        .map_err(|e| format!("Не удалось запустить установщик: {e}"))?;

    std::thread::sleep(Duration::from_millis(400));
    app.exit(0);
    Ok(())
}
