// FilePath: crates/sv-recommend/src/lib.rs
//! Recommendations the owner can change without an app release: one JSON file in the project's
//! GitHub repository (`recommendations/v1.json`), read by the desktop and phone apps.
//!
//! The file is data. It can only name things the app already has (a model in its catalogue, a
//! setting, a page, a link on an allowed host), and nothing here acts: the app runs an action
//! when the user presses its button. Matching happens on the device; the request says nothing
//! about it. No code here depends on a desktop, so every app shares these rules.
#![forbid(unsafe_code)]

mod action;
mod document;
mod fetch;
mod matching;
mod store;

pub use action::{allowed_link, Action, Page, SettingName, ALLOWED_LINK_HOSTS};
pub use document::{Document, Entry, Languages, Platform, VersionRange, SCHEMA_VERSION};
pub use fetch::{published_url, Reply, Source, MAX_BYTES};
pub use matching::{suggestions, Device, ModelFact, Suggestion, MAX_SHOWN};
pub use store::{Store, FETCH_INTERVAL_MS, NOT_NOW_MS};
