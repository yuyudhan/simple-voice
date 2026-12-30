// FilePath: crates/sv-recommend/src/fetch.rs
//! Reads the published file from GitHub's raw address: a plain GET with the last ETag, a short
//! timeout, no redirects and a size limit. It carries no app version, device or user detail.

use std::time::Duration;

use reqwest::header::{ETAG, IF_NONE_MATCH};
use reqwest::redirect::Policy;
use reqwest::{Client, StatusCode};
use sv_domain::{AppError, AppResult};

/// Far above a file of short suggestions; anything larger is not one.
pub const MAX_BYTES: usize = 64 * 1024;
const TIMEOUT: Duration = Duration::from_secs(10);
/// The workspace `repository` field, so a fork reads its own file.
const REPOSITORY: &str = env!("CARGO_PKG_REPOSITORY");
const FILE: &str = "main/recommendations/v1.json";

/// `https://raw.githubusercontent.com/<owner>/<name>/main/recommendations/v1.json`.
pub fn published_url() -> String {
    let path = REPOSITORY
        .trim_start_matches("https://github.com/")
        .trim_end_matches('/')
        .trim_end_matches(".git");
    format!("https://raw.githubusercontent.com/{path}/{FILE}")
}

/// What the server answered. No answer at all (no network, a timeout) is an error instead.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Reply {
    /// The copy with the given ETag is still the current one.
    NotModified,
    File {
        etag: Option<String>,
        body: Vec<u8>,
    },
    /// An HTTP error or an oversized file.
    Unusable(AppError),
}

#[derive(Debug, Clone)]
pub struct Source {
    client: Client,
    url: String,
}

impl Source {
    /// Only https, except for a server on this device, which tests and a development build use.
    pub fn new(url: impl Into<String>) -> AppResult<Self> {
        let url = url.into();
        let client = Client::builder()
            .https_only(!url.starts_with("http://127.0.0.1:"))
            .redirect(Policy::none())
            .timeout(TIMEOUT)
            .build()
            .map_err(|error| AppError::network(format!("Could not set up requests: {error}")))?;
        Ok(Self { client, url })
    }

    /// `etag` is that of the copy on disk; the server then sends the file only when it changed.
    pub async fn fetch(&self, etag: Option<&str>) -> AppResult<Reply> {
        let mut request = self.client.get(&self.url);
        if let Some(etag) = etag {
            request = request.header(IF_NONE_MATCH, etag);
        }
        let mut response = request.send().await.map_err(|e| no_answer(&e))?;
        match response.status() {
            StatusCode::OK => {}
            StatusCode::NOT_MODIFIED => return Ok(Reply::NotModified),
            status => {
                return Ok(Reply::Unusable(AppError::network(format!(
                    "GitHub answered with HTTP {} for the recommendations",
                    status.as_u16()
                ))))
            }
        }
        let etag = response
            .headers()
            .get(ETAG)
            .and_then(|value| value.to_str().ok())
            .map(str::to_owned);
        // Read in pieces: the length header is optional and may be wrong.
        let mut body = Vec::new();
        while let Some(chunk) = response.chunk().await.map_err(|e| no_answer(&e))? {
            if body.len() + chunk.len() > MAX_BYTES {
                return Ok(Reply::Unusable(AppError::network(format!(
                    "The recommendations file is larger than {} KB",
                    MAX_BYTES / 1024
                ))));
            }
            body.extend_from_slice(&chunk);
        }
        Ok(Reply::File { etag, body })
    }
}

fn no_answer(error: &reqwest::Error) -> AppError {
    if error.is_timeout() {
        AppError::network(format!(
            "GitHub did not answer within {} s",
            TIMEOUT.as_secs()
        ))
    } else {
        AppError::network(format!("Could not reach GitHub: {error}"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_file_is_read_from_the_main_branch() {
        assert_eq!(
            published_url(),
            "https://raw.githubusercontent.com/yuyudhan/simple-voice/main/recommendations/v1.json"
        );
    }

    #[tokio::test]
    async fn plain_http_is_refused_for_any_other_host() {
        let source = Source::new("http://raw.githubusercontent.com/x").unwrap();
        assert!(source.fetch(None).await.is_err());
    }
}
