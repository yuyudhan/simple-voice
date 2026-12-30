// FilePath: crates/sv-recommend/src/store.rs
//! The last good file and the user's "Not now" / "Don't show again", kept in one folder. A disk
//! that can't be read or written only costs persistence: the app goes on with the bundled copy
//! or with what it holds in memory.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use sv_domain::{AppError, AppResult};

use crate::document::Document;
use crate::fetch::Reply;

const CACHE_FILE: &str = "cache.json";
const CHOICES_FILE: &str = "choices.json";
const DAY_MS: i64 = 24 * 60 * 60 * 1000;
/// Once the server has answered, whatever it said, it is left alone for a day.
pub const FETCH_INTERVAL_MS: i64 = DAY_MS;
/// How long "Not now" hides a suggestion.
pub const NOT_NOW_MS: i64 = 7 * DAY_MS;

/// The published file as received, so a newer app reads entries an older one had to skip.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct Cache {
    answered_at: Option<i64>,
    etag: Option<String>,
    body: Option<String>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct Choices {
    dismissed: BTreeSet<String>,
    /// Id → Unix ms until which "Not now" hides it.
    snoozed: BTreeMap<String, i64>,
}

#[derive(Debug)]
pub struct Store {
    dir: PathBuf,
    document: Arc<Document>,
    cache: Cache,
    choices: Choices,
}

impl Store {
    pub fn open(dir: impl Into<PathBuf>) -> Self {
        let dir = dir.into();
        let mut cache: Cache = read(&dir.join(CACHE_FILE));
        let document = match cache.body.as_deref().map(|b| Document::parse(b.as_bytes())) {
            Some(Ok(document)) => document,
            Some(Err(error)) => {
                // Forget the ETag with the body, or the server would never send it again.
                tracing::warn!(%error, "ignoring the saved recommendations");
                cache = Cache::default();
                Document::bundled()
            }
            None => Document::bundled(),
        };
        log_skipped(&document);
        let choices = read(&dir.join(CHOICES_FILE));
        Self {
            dir,
            document: Arc::new(document),
            cache,
            choices,
        }
    }

    pub fn document(&self) -> Arc<Document> {
        Arc::clone(&self.document)
    }

    pub fn etag(&self) -> Option<String> {
        self.cache.etag.clone()
    }

    /// Whether a day has passed since the server last answered. A clock set back counts too.
    pub fn is_due(&self, now_ms: i64) -> bool {
        self.cache
            .answered_at
            .is_none_or(|at| !(0..FETCH_INTERVAL_MS).contains(&(now_ms - at)))
    }

    /// Takes the server's answer; `true` when the recommendations changed. An answer without a
    /// usable file is an error and leaves the last good copy in place.
    pub fn receive(&mut self, reply: Reply, now_ms: i64) -> AppResult<bool> {
        self.cache.answered_at = Some(now_ms);
        let result = match reply {
            Reply::NotModified => Ok(false),
            Reply::Unusable(error) => Err(error),
            Reply::File { etag, body } => self.replace(etag, body),
        };
        self.write(CACHE_FILE, &self.cache);
        result
    }

    fn replace(&mut self, etag: Option<String>, body: Vec<u8>) -> AppResult<bool> {
        let document = Document::parse(&body)?;
        let body = String::from_utf8(body).map_err(AppError::other)?;
        self.cache.etag = etag;
        self.cache.body = Some(body);
        let changed = *self.document != document;
        if changed {
            log_skipped(&document);
            self.document = Arc::new(document);
        }
        Ok(changed)
    }

    pub fn is_hidden(&self, id: &str, now_ms: i64) -> bool {
        self.choices.dismissed.contains(id)
            || self
                .choices
                .snoozed
                .get(id)
                .is_some_and(|until| now_ms < *until)
    }

    /// "Not now": hides the suggestion for [`NOT_NOW_MS`].
    pub fn not_now(&mut self, id: &str, now_ms: i64) {
        self.choices.snoozed.retain(|_, until| now_ms < *until);
        self.choices
            .snoozed
            .insert(id.to_owned(), now_ms + NOT_NOW_MS);
        self.write(CHOICES_FILE, &self.choices);
    }

    /// "Don't show again": hides this id for good.
    pub fn dismiss(&mut self, id: &str) {
        self.choices.snoozed.remove(id);
        self.choices.dismissed.insert(id.to_owned());
        self.write(CHOICES_FILE, &self.choices);
    }

    fn write(&self, name: &str, value: &impl Serialize) {
        if let Err(error) = write(&self.dir, name, value) {
            tracing::warn!(%error, name, "could not save recommendations");
        }
    }
}

fn log_skipped(document: &Document) {
    for reason in &document.skipped {
        tracing::info!(reason, "skipping a recommendation");
    }
}

/// The saved value, or its default when the file is missing or unreadable.
fn read<T: DeserializeOwned + Default>(path: &Path) -> T {
    match fs::read(path) {
        Ok(bytes) => serde_json::from_slice(&bytes).unwrap_or_else(|error| {
            tracing::warn!(%error, path = %path.display(), "ignoring a damaged file");
            T::default()
        }),
        Err(_) => T::default(),
    }
}

/// Replaces the file in one step, so a crash leaves the old one.
fn write(dir: &Path, name: &str, value: &impl Serialize) -> AppResult<()> {
    let bytes = serde_json::to_vec(value).map_err(AppError::other)?;
    fs::create_dir_all(dir)?;
    let partial = dir.join(format!("{name}.partial"));
    fs::write(&partial, bytes)?;
    fs::rename(&partial, dir.join(name))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fetch::{Source, MAX_BYTES};
    use std::io::{Read, Write};
    use std::net::TcpListener;
    use std::thread::JoinHandle;

    const NOW: i64 = 1_800_000_000_000;

    fn file(title: &str) -> String {
        format!(
            r#"{{"schemaVersion":1,"recommendations":[{{"id":"one","title":"{title}",
            "text":"Text","why":"Why","platforms":["macos"],"priority":1,
            "action":{{"type":"open_page","page":"dictionary"}}}}]}}"#
        )
    }

    fn ok(etag: &str, body: &str) -> String {
        format!(
            "HTTP/1.1 200 OK\r\nETag: {etag}\r\nContent-Length: {}\r\n\r\n{body}",
            body.len()
        )
    }

    fn title(store: &Store) -> String {
        store.document().entries[0].title.clone()
    }

    /// Answers one request per response over real HTTP and returns what was asked.
    fn serve(responses: Vec<String>) -> (Source, JoinHandle<Vec<String>>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/v1.json", listener.local_addr().unwrap());
        let server = std::thread::spawn(move || {
            let mut requests = Vec::new();
            for response in responses {
                let (mut stream, _) = listener.accept().unwrap();
                let mut request = Vec::new();
                let mut buffer = [0; 1024];
                while !request.ends_with(b"\r\n\r\n") {
                    let read = stream.read(&mut buffer).unwrap();
                    request.extend_from_slice(&buffer[..read]);
                }
                requests.push(String::from_utf8(request).unwrap().to_lowercase());
                // The client hangs up on an oversized file, so a failed write is expected.
                let _ = stream.write_all(response.as_bytes());
            }
            requests
        });
        (Source::new(url).unwrap(), server)
    }

    async fn check(store: &mut Store, source: &Source, now: i64) -> AppResult<bool> {
        let reply = source.fetch(store.etag().as_deref()).await?;
        store.receive(reply, now)
    }

    #[tokio::test]
    async fn a_changed_file_replaces_the_old_one_and_survives_a_restart() {
        let dir = tempfile::tempdir().unwrap();
        let (source, server) = serve(vec![
            ok("\"a\"", &file("First")),
            "HTTP/1.1 304 Not Modified\r\n\r\n".to_owned(),
            ok("\"b\"", &file("Second")),
        ]);
        let mut store = Store::open(dir.path());
        assert_eq!(*store.document(), Document::bundled());

        assert_eq!(check(&mut store, &source, NOW).await, Ok(true));
        assert_eq!(title(&store), "First");
        assert_eq!(check(&mut store, &source, NOW).await, Ok(false));
        assert_eq!(title(&store), "First");
        assert_eq!(check(&mut store, &source, NOW).await, Ok(true));
        assert_eq!(title(&store), "Second");

        let reopened = Store::open(dir.path());
        assert_eq!(title(&reopened), "Second");
        assert_eq!(reopened.etag().as_deref(), Some("\"b\""));

        let requests = server.join().unwrap();
        assert!(!requests[0].contains("if-none-match"));
        assert!(requests[1].contains("if-none-match: \"a\""));
        // Nothing about the app, device or user goes along.
        assert!(!requests[1].contains("user-agent"), "{}", requests[1]);
        assert!(!requests[1].contains("cookie"), "{}", requests[1]);
    }

    #[tokio::test]
    async fn an_unusable_answer_keeps_the_last_good_file() {
        let dir = tempfile::tempdir().unwrap();
        let oversized = ok("\"x\"", &" ".repeat(MAX_BYTES + 1));
        // No length header: only counting the bytes catches it.
        let unannounced = format!("HTTP/1.1 200 OK\r\n\r\n{}", " ".repeat(MAX_BYTES + 1));
        let cases = [
            ("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n", "404"),
            ("HTTP/1.1 500 Oops\r\nContent-Length: 0\r\n\r\n", "500"),
            (
                "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:1/\r\nContent-Length: 0\r\n\r\n",
                "302",
            ),
            (&oversized, "larger than 64 KB"),
            (&unannounced, "larger than 64 KB"),
            (&ok("\"x\"", "{\"schemaVersion\": 1,"), "not JSON"),
            (
                &ok("\"x\"", r#"{"schemaVersion":2,"recommendations":[]}"#),
                "version 2",
            ),
        ];
        let mut responses = vec![ok("\"good\"", &file("Good"))];
        responses.extend(cases.iter().map(|(response, _)| (*response).to_owned()));
        let (source, server) = serve(responses);
        let mut store = Store::open(dir.path());
        assert_eq!(check(&mut store, &source, NOW).await, Ok(true));
        for (_, expected) in cases {
            let error = check(&mut store, &source, NOW).await.unwrap_err();
            assert!(error.to_string().contains(expected), "{error}");
            assert_eq!(title(&store), "Good");
            assert_eq!(store.etag().as_deref(), Some("\"good\""));
            assert!(!store.is_due(NOW + 1), "{expected} must wait for tomorrow");
        }
        assert_eq!(title(&Store::open(dir.path())), "Good");
        server.join().unwrap();
    }

    #[tokio::test]
    async fn without_a_network_the_known_file_stays_and_the_next_try_is_not_put_off() {
        let dir = tempfile::tempdir().unwrap();
        // Bound and dropped: nothing listens on this port.
        let address = TcpListener::bind("127.0.0.1:0")
            .unwrap()
            .local_addr()
            .unwrap();
        let source = Source::new(format!("http://{address}/v1.json")).unwrap();
        let mut store = Store::open(dir.path());
        assert!(check(&mut store, &source, NOW).await.is_err());
        assert_eq!(*store.document(), Document::bundled());
        assert!(store.is_due(NOW));
    }

    #[test]
    fn the_server_is_asked_at_most_once_a_day_across_restarts() {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::open(dir.path());
        assert!(store.is_due(NOW));
        assert_eq!(store.receive(Reply::NotModified, NOW), Ok(false));
        let store = Store::open(dir.path());
        assert!(!store.is_due(NOW + FETCH_INTERVAL_MS - 1));
        assert!(store.is_due(NOW + FETCH_INTERVAL_MS));
        assert!(
            store.is_due(NOW - 1),
            "a clock set back must not stop checks"
        );
    }

    #[test]
    fn a_damaged_cache_falls_back_to_the_bundled_copy_and_is_fetched_again() {
        for damaged in ["{", r#"{"answeredAt":1,"etag":"\"a\"","body":"{"}"#] {
            let dir = tempfile::tempdir().unwrap();
            fs::write(dir.path().join(CACHE_FILE), damaged).unwrap();
            let store = Store::open(dir.path());
            assert_eq!(*store.document(), Document::bundled());
            assert_eq!(store.etag(), None);
            assert!(store.is_due(2));
        }
    }

    #[test]
    fn not_now_ends_after_a_week_and_dismissed_never_does() {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Store::open(dir.path());
        store.not_now("later", NOW);
        store.not_now("never", NOW);
        store.dismiss("never");
        let store = Store::open(dir.path());
        assert!(store.is_hidden("later", NOW + NOT_NOW_MS - 1));
        assert!(!store.is_hidden("later", NOW + NOT_NOW_MS));
        assert!(store.is_hidden("never", NOW + 1000 * NOT_NOW_MS));
        assert!(!store.is_hidden("other", NOW));
    }
}
