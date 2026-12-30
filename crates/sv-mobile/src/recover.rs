// FilePath: crates/sv-mobile/src/recover.rs
//! Recordings an earlier run of the app left behind (D-14): iOS can close it while it records or
//! writes a dictation down. Each becomes a failed dictation that Retry can finish.

use std::collections::HashMap;
use std::path::{Path, PathBuf};

use sv_domain::models::GROQ_WHISPER;
use sv_domain::{AppResult, HistoryStatus, NewHistory};
use sv_storage::Db;

use crate::pieces::close_recording;
use crate::pipeline::remove_audio;

const CUT_OFF: &str = "Simple Voice closed before this was written down";
/// A shorter recording holds no words worth keeping.
const SHORTEST_MS: i64 = 500;

/// Takes in the recordings in `audio_dir` begun before `started_ms`, when the app started, and
/// returns the history id of the newest one that is not written down. The app names a recording
/// `session-<milliseconds>.wav`. Kept audio follows the app's folder, which iOS moves on updates.
pub async fn recover(db: &Db, audio_dir: &Path, started_ms: i64) -> AppResult<Option<i64>> {
    let mut left = recordings(audio_dir, started_ms).await?;
    for (id, path) in db.history_audio().await? {
        let Some(name) = Path::new(&path).file_name() else {
            continue;
        };
        let here = audio_dir.join(name);
        left.remove(&here);
        if here != Path::new(&path) && tokio::fs::try_exists(&here).await? {
            db.move_history_audio(id, &here.to_string_lossy()).await?;
        }
    }

    let mut left: Vec<_> = left.into_iter().collect();
    left.sort_by_key(|(_, began)| *began);
    let mut newest = None;
    for (path, began) in left {
        let audio_ms = close_recording(&path).await?;
        if audio_ms < SHORTEST_MS {
            remove_audio(&path).await;
            continue;
        }
        newest = Some(
            db.insert_history(cut_off(&path, began, audio_ms, db).await?)
                .await?
                .id,
        );
    }
    Ok(newest)
}

async fn recordings(audio_dir: &Path, started_ms: i64) -> AppResult<HashMap<PathBuf, i64>> {
    let mut found = HashMap::new();
    if !tokio::fs::try_exists(audio_dir).await? {
        return Ok(found);
    }
    let mut entries = tokio::fs::read_dir(audio_dir).await?;
    while let Some(entry) = entries.next_entry().await? {
        let began = entry.file_name().to_str().and_then(|name| {
            name.strip_prefix("session-")?
                .strip_suffix(".wav")?
                .parse()
                .ok()
        });
        if let Some(began) = began.filter(|began| *began < started_ms) {
            found.insert(entry.path(), began);
        }
    }
    Ok(found)
}

async fn cut_off(path: &Path, began: i64, audio_ms: i64, db: &Db) -> AppResult<NewHistory> {
    let (style, style_source) = db.settings().await?.style_for(None, None);
    Ok(NewHistory {
        created_at: began,
        status: HistoryStatus::Failed,
        raw_text: String::new(),
        final_text: String::new(),
        source_text: None,
        error: Some(CUT_OFF.to_owned()),
        // Retry records the voice it runs.
        model: GROQ_WHISPER.to_owned(),
        format_model: None,
        language: None,
        style,
        style_source: Some(style_source),
        audio_ms,
        latency_ms: 0,
        transcribe_ms: None,
        format_ms: None,
        dictionary_fixes: 0,
        app_name: None,
        bundle_id: None,
        audio_path: Some(path.to_string_lossy().into_owned()),
        first_model: None,
        retry_reason: None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write(dir: &Path, name: &str, seconds: usize) -> PathBuf {
        let path = dir.join(name);
        std::fs::write(&path, vec![0_u8; 44 + seconds * 32_000]).unwrap();
        path
    }

    #[tokio::test]
    async fn a_recording_left_behind_becomes_a_dictation_to_retry_once() {
        let dir = tempfile::tempdir().unwrap();
        let db = Db::open_at(dir.path()).await.unwrap();
        let audio = dir.path().join("audio");
        assert_eq!(recover(&db, &audio, 5_000).await.unwrap(), None);

        std::fs::create_dir(&audio).unwrap();
        let kept = write(&audio, "session-1000.wav", 3);
        let blip = write(&audio, "session-2000.wav", 0);
        let running = write(&audio, "session-6000.wav", 3);

        let id = recover(&db, &audio, 5_000).await.unwrap().unwrap();
        let entry = db.history_entry(id).await.unwrap().unwrap();
        assert!(entry.can_retry);
        assert_eq!((entry.created_at, entry.audio_ms), (1_000, 3_000));
        assert!(kept.exists() && running.exists() && !blip.exists());

        assert_eq!(recover(&db, &audio, 5_000).await.unwrap(), None);
        assert_eq!(db.list_history(None, 10, None).await.unwrap().len(), 1);
    }

    #[tokio::test]
    async fn kept_audio_is_found_after_ios_moved_the_apps_folder() {
        let dir = tempfile::tempdir().unwrap();
        let db = Db::open_at(dir.path()).await.unwrap();
        let before = dir.path().join("before");
        let after = dir.path().join("after");
        std::fs::create_dir(&before).unwrap();
        write(&before, "session-1000.wav", 3);
        let id = recover(&db, &before, 5_000).await.unwrap().unwrap();

        std::fs::rename(&before, &after).unwrap();
        assert_eq!(recover(&db, &after, 5_000).await.unwrap(), None);
        let path = db.history_audio_path(id).await.unwrap().unwrap();
        assert_eq!(Path::new(&path), after.join("session-1000.wav"));
    }
}
