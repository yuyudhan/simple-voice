// FilePath: crates/sv-storage/src/secrets.rs
//! Secrets the user hands the app (today only the Groq API key), kept by the app itself: one
//! owner-only file per secret in `data_dir/secrets/` (directory 0700, file 0600), next to the
//! rest of the user's data. Nothing here goes near the macOS Keychain or a desktop keyring, so
//! reading or saving a key can never show a system password prompt, and an app update never
//! loses access to it. Debug builds use their own data directory, so `just dev` never reads the
//! installed release's key.

use std::fs::{self, OpenOptions};
use std::io::{ErrorKind, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};

use sv_domain::{AppError, AppResult};

use crate::paths::{self, data_dir, ensure_private_dir, remove_if_exists};

pub(crate) const SECRETS_DIR: &str = "secrets";
/// The user's Groq API key.
pub const GROQ_API_KEY: &str = "groq-api-key";

/// One secret's file. Reading never creates anything.
#[derive(Debug, Clone)]
pub struct Secret {
    path: PathBuf,
}

impl Secret {
    /// The secret `name` in the user's data directory.
    pub fn named(name: &str) -> AppResult<Self> {
        Ok(Self::in_dir(&data_dir()?, name))
    }

    /// The secret `name` under `data_dir` (tests pass a temporary directory).
    pub fn in_dir(data_dir: &Path, name: &str) -> Self {
        Self {
            path: data_dir.join(SECRETS_DIR).join(name),
        }
    }

    /// The saved secret, trimmed; `None` when there is none (or the file holds only blanks).
    pub fn read(&self) -> AppResult<Option<String>> {
        match fs::read_to_string(&self.path) {
            Ok(text) => {
                let text = text.trim();
                Ok((!text.is_empty()).then(|| text.to_owned()))
            }
            Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
            Err(error) => Err(AppError::io(error)),
        }
    }

    /// Saves `secret` owner-only, replacing any earlier one. Write-then-rename, so a crash never
    /// leaves half a key.
    pub fn write(&self, secret: &str) -> AppResult<()> {
        let dir = self
            .path
            .parent()
            .ok_or_else(|| AppError::Io("The secrets folder has no parent".to_owned()))?;
        ensure_private_dir(dir)?;
        let staging = self.path.with_extension("tmp");
        let mut file = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&staging)?;
        paths::set_private_file(&staging)?;
        file.write_all(secret.as_bytes())?;
        file.sync_all()?;
        fs::rename(&staging, &self.path)?;
        Ok(())
    }

    /// Removes the secret; removing one that is not there is not an error.
    pub fn delete(&self) -> AppResult<()> {
        remove_if_exists(&self.path)
    }
}

impl crate::Db {
    /// The secret `name` in this database's data directory. The phone apps open their database
    /// in the app's private storage (`Db::open_at`), which is where their key belongs too.
    pub async fn secret(&self, name: &str) -> Secret {
        Secret::in_dir(&self.read().await.data_dir, name)
    }
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::PermissionsExt;

    use super::*;

    #[test]
    fn a_missing_secret_reads_as_none_and_creates_nothing() {
        let data = tempfile::tempdir().unwrap();
        let secret = Secret::in_dir(data.path(), GROQ_API_KEY);
        assert_eq!(secret.read().unwrap(), None);
        assert!(!data.path().join(SECRETS_DIR).exists());
        secret.delete().unwrap();
    }

    #[test]
    fn a_saved_secret_round_trips_owner_only_and_can_be_replaced_and_removed() {
        let data = tempfile::tempdir().unwrap();
        let secret = Secret::in_dir(data.path(), GROQ_API_KEY);
        secret.write("gsk_first").unwrap();
        secret.write("gsk_second").unwrap();
        assert_eq!(secret.read().unwrap().as_deref(), Some("gsk_second"));

        let dir = data.path().join(SECRETS_DIR);
        let mode = |p: &Path| fs::metadata(p).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode(&dir), 0o700);
        assert_eq!(mode(&dir.join(GROQ_API_KEY)), 0o600);
        assert_eq!(
            fs::read_dir(&dir).unwrap().count(),
            1,
            "no staging file is left behind"
        );

        secret.delete().unwrap();
        assert_eq!(secret.read().unwrap(), None);
    }

    #[test]
    fn surrounding_whitespace_is_not_part_of_the_secret() {
        let data = tempfile::tempdir().unwrap();
        let secret = Secret::in_dir(data.path(), GROQ_API_KEY);
        let file = data.path().join(SECRETS_DIR).join(GROQ_API_KEY);
        fs::create_dir_all(data.path().join(SECRETS_DIR)).unwrap();
        fs::write(&file, " gsk_abc\n").unwrap();
        assert_eq!(secret.read().unwrap().as_deref(), Some("gsk_abc"));
        fs::write(&file, "\n").unwrap();
        assert_eq!(secret.read().unwrap(), None);
    }
}
