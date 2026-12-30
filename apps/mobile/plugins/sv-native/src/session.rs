// FilePath: apps/mobile/plugins/sv-native/src/session.rs
//! iPhone: the session that lets the keyboard record without opening the app (MB-7), as the app's
//! screens see it.

use serde::{Deserialize, Serialize};
use tauri::Runtime;

use crate::NativeBridge;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReadySession {
    /// Milliseconds since 1970; `None` when the keyboard cannot record right now.
    pub until: Option<f64>,
    /// Only the user ends it.
    pub until_stopped: bool,
    /// The keyboard opened the app this time, so the user wants to go back.
    pub opened_by_keyboard: bool,
    /// Why the microphone did not start.
    pub problem: Option<String>,
}

impl<R: Runtime> NativeBridge<R> {
    /// Blocks: call it from a blocking task.
    pub fn ready_session(&self) -> Result<ReadySession, String> {
        self.ask("readySession")
    }

    /// Lets go of the microphone now; the next mic tap opens the app.
    pub fn end_ready_session(&self) -> Result<(), String> {
        self.ask::<serde_json::Value>("endReadySession").map(|_| ())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_answer_without_a_session_decodes() {
        let answer: ReadySession =
            serde_json::from_str(r#"{"untilStopped":false,"openedByKeyboard":false}"#).unwrap();
        assert_eq!(answer.until, None);
        assert_eq!(answer.problem, None);
    }
}
