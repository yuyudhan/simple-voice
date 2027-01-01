// FilePath: apps/mobile/src-tauri/src/features/dictionary/files.rs
//! Files the user picks. A phone names them by address, not by path: `file://` on iPhone,
//! `content://` on Android. The fs plugin opens both, with the access the picker granted.

use std::io::{Read, Write};

use sv_domain::{AppError, AppResult};
use tauri::AppHandle;
use tauri_plugin_fs::{FilePath, FsExt, OpenOptions};

/// Far above any word list. A phone can offer every text file, a log of gigabytes too.
const MAX_BYTES: u64 = 1024 * 1024;

pub(super) async fn read(app: AppHandle, file: FilePath) -> AppResult<String> {
    with_file(app, file, |app, file| {
        let mut options = OpenOptions::new();
        options.read(true);
        read_list(app.fs().open(file, options)?)
    })
    .await
}

pub(super) async fn write(app: AppHandle, file: FilePath, text: String) -> AppResult<()> {
    with_file(app, file, move |app, file| {
        let mut options = OpenOptions::new();
        options.write(true).create(true).truncate(true);
        app.fs().open(file, options)?.write_all(text.as_bytes())?;
        Ok(())
    })
    .await
}

fn read_list(source: impl Read) -> AppResult<String> {
    let mut bytes = Vec::new();
    let length = source.take(MAX_BYTES + 1).read_to_end(&mut bytes);
    if length.map_err(AppError::io)? as u64 > MAX_BYTES {
        return Err(AppError::invalid("This file is too big to be a word list"));
    }
    String::from_utf8(bytes).map_err(|_| {
        AppError::invalid("This file is not plain text. Save it as UTF-8 text and try again")
    })
}

/// Android answers from its UI thread, so the wait for it must not hold the async runtime.
async fn with_file<T: Send + 'static>(
    app: AppHandle,
    file: FilePath,
    work: impl FnOnce(&AppHandle, FilePath) -> AppResult<T> + Send + 'static,
) -> AppResult<T> {
    tokio::task::spawn_blocking(move || {
        #[cfg(target_os = "ios")]
        let opened = file.clone();
        let result = work(&app, file);
        // Opening a picked file took access to it, which iOS counts until it is given back.
        #[cfg(target_os = "ios")]
        if let Err(error) = app.fs().stop_accessing_security_scoped_resource(opened) {
            tracing::warn!(%error, "could not give back access to a file");
        }
        result
    })
    .await
    .map_err(|error| AppError::other(format!("The file work stopped: {error}")))?
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_small_text_file_is_read() {
        assert_eq!(read_list(&b"Sienzo\n"[..]).unwrap(), "Sienzo\n");
        let endless = read_list(std::io::repeat(0xd0)).unwrap_err().to_string();
        assert!(endless.contains("too big"));
        let utf16 = [0xff, 0xfe, b'S', 0];
        assert!(read_list(&utf16[..])
            .unwrap_err()
            .to_string()
            .contains("UTF-8"));
    }
}
