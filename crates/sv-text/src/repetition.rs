// FilePath: crates/sv-text/src/repetition.rs
//! A phrase repeated over and over, back to back, collapsed to one occurrence. Speech models
//! fall into such loops after a pause or on a trailing silence ("aaj kal ke baad mein" twenty
//! times in a row), and no one dictates a phrase four times running. The transcription stage
//! applies it to every model's transcript (on-device, Smart Select's retry, Groq), so a loop never
//! reaches the formatter, the LLM pass, history or the paste.
//!
//! Words compare by their letters and digits, ignoring case and punctuation. A single word needs
//! more copies than a phrase before it counts as a loop, so emphasis ("no no no no", "very very
//! very") stays as said.

/// Back-to-back copies of a phrase of two or more words kept as speech; more is a loop.
const MAX_PHRASE_REPEATS: usize = 3;
/// Back-to-back copies of one word kept as speech; more is a loop.
const MAX_WORD_REPEATS: usize = 6;
/// Longest phrase, in words, checked for repetition.
const MAX_PHRASE_WORDS: usize = 16;

/// Each line with every looped phrase kept once. The copy kept ends with the last copy's final
/// word, so the punctuation that closed the run ("... baad mein.") still closes it.
pub fn collapse_repeats(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for (index, line) in text.split('\n').enumerate() {
        if index > 0 {
            out.push('\n');
        }
        collapse_line(line, &mut out);
    }
    out
}

fn collapse_line(line: &str, out: &mut String) {
    let words: Vec<&str> = line.split(' ').collect();
    let keys: Vec<String> = words.iter().map(|word| key(word)).collect();
    let mut kept: Vec<&str> = Vec::with_capacity(words.len());
    let mut at = 0;
    while at < words.len() {
        match find_loop(&keys, at) {
            Some((length, copies)) => {
                let last = at + copies * length - 1;
                kept.extend_from_slice(&words[at..at + length - 1]);
                kept.push(words[last]);
                at = last + 1;
            }
            None => {
                kept.push(words[at]);
                at += 1;
            }
        }
    }
    out.push_str(&kept.join(" "));
}

/// The shortest phrase starting at `at` that repeats back to back more often than speech does,
/// as (words in the phrase, copies in the run).
fn find_loop(keys: &[String], at: usize) -> Option<(usize, usize)> {
    let longest = MAX_PHRASE_WORDS.min((keys.len() - at) / 2);
    (1..=longest).find_map(|length| {
        let phrase = &keys[at..at + length];
        // A phrase that is itself a repeat ("no no") is covered by its shorter unit, whose own
        // allowance decides.
        if phrase.iter().all(String::is_empty) || has_shorter_period(phrase) {
            return None;
        }
        let allowed = if length == 1 {
            MAX_WORD_REPEATS
        } else {
            MAX_PHRASE_REPEATS
        };
        let copies = keys[at..]
            .chunks_exact(length)
            .take_while(|chunk| *chunk == phrase)
            .count();
        (copies > allowed).then_some((length, copies))
    })
}

/// True when `phrase` is a shorter run repeated whole ("a b a b").
fn has_shorter_period(phrase: &[String]) -> bool {
    (1..phrase.len())
        .filter(|period| phrase.len() % period == 0)
        .any(|period| phrase.iter().skip(period).zip(phrase).all(|(a, b)| a == b))
}

/// A word's letters and digits, lower-cased; punctuation and case never make two copies differ.
fn key(word: &str) -> String {
    word.chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(char::to_lowercase)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_looped_phrase_is_kept_once_and_the_rest_of_the_line_stays() {
        let looped = "aaj kal ke baad mein ".repeat(19);
        let heard = format!("Jaise ki hai {looped}aaj kal kal ke I think it is fine");
        assert_eq!(
            collapse_repeats(&heard),
            "Jaise ki hai aaj kal ke baad mein aaj kal kal ke I think it is fine"
        );
    }

    #[test]
    fn up_to_three_copies_of_a_phrase_are_speech() {
        for said in [
            "no no",
            "go team go team go team",
            "very very very good",
            "No, no, no, no, no, no, that is wrong",
            "ha ha ha ha ha",
            "the the cat",
        ] {
            assert_eq!(collapse_repeats(said), said);
        }
    }

    #[test]
    fn four_copies_of_a_phrase_and_seven_of_a_word_are_a_loop() {
        assert_eq!(
            collapse_repeats("thank you thank you thank you thank you"),
            "thank you"
        );
        assert_eq!(collapse_repeats(&"okay ".repeat(7)), "okay ");
        assert_eq!(collapse_repeats(&"okay ".repeat(6)), "okay ".repeat(6));
    }

    #[test]
    fn copies_match_across_case_and_punctuation_and_keep_the_closing_mark() {
        assert_eq!(
            collapse_repeats("Send it now, send it now. Send it now send it now."),
            "Send it now."
        );
    }

    #[test]
    fn each_line_is_checked_on_its_own() {
        let text = format!("{}\nnext line", "hold on ".repeat(5).trim_end());
        assert_eq!(collapse_repeats(&text), "hold on\nnext line");
    }

    #[test]
    fn empty_and_single_word_text_pass_through() {
        assert_eq!(collapse_repeats(""), "");
        assert_eq!(collapse_repeats("hello"), "hello");
    }
}
