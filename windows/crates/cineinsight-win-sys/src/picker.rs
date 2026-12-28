use std::path::PathBuf;

use cineinsight_core::error::ApiError;

pub const SUBTITLE_EXTENSIONS: &[&str] = &["srt", "ass", "ssa", "vtt", "sub"];

/// Opens a native OS folder picker dialog asynchronously via `rfd 0.18`.
pub async fn pick_folder(title: &str) -> Option<PathBuf> {
    rfd::AsyncFileDialog::new()
        .set_title(title)
        .pick_folder()
        .await
        .map(|handle| handle.path().to_path_buf())
}

/// Opens a native OS file picker filtered to subtitle formats (`.srt`, `.ass`, `.ssa`, `.vtt`, `.sub`).
pub async fn pick_subtitle_file() -> Option<PathBuf> {
    rfd::AsyncFileDialog::new()
        .set_title("选择外挂字幕文件")
        .add_filter("字幕文件", SUBTITLE_EXTENSIONS)
        .pick_file()
        .await
        .map(|handle| handle.path().to_path_buf())
}

/// Opens a native OS file picker for choosing a custom external video player executable.
pub async fn pick_executable(title: &str) -> Option<PathBuf> {
    let dialog = rfd::AsyncFileDialog::new().set_title(title);
    #[cfg(target_os = "windows")]
    let dialog = dialog.add_filter("应用程序 (*.exe)", &["exe"]);
    dialog
        .pick_file()
        .await
        .map(|handle| handle.path().to_path_buf())
}

/// Copies UTF-8 text to the native OS clipboard via `arboard 3.7`.
pub fn copy_text_to_clipboard(text: &str) -> Result<(), ApiError> {
    let mut clipboard =
        arboard::Clipboard::new().map_err(|e| ApiError::Io(format!("打开系统剪贴板失败: {e}")))?;
    clipboard
        .set_text(text.to_string())
        .map_err(|e| ApiError::Io(format!("写入系统剪贴板失败: {e}")))
}

/// Reads UTF-8 text from the native OS clipboard via `arboard 3.7`.
pub fn read_text_from_clipboard() -> Result<String, ApiError> {
    let mut clipboard =
        arboard::Clipboard::new().map_err(|e| ApiError::Io(format!("打开系统剪贴板失败: {e}")))?;
    clipboard
        .get_text()
        .map_err(|e| ApiError::Io(format!("读取系统剪贴板失败: {e}")))
}
