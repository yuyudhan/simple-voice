// FilePath: crates/sv-text/src/spoken/numbers.rs
//! Numbers as speech models write them, in words ("twenty five", "five hundred") or digits, and
//! the technical units that follow them: "five hundred milliseconds" → `500 ms`. Units of
//! everyday prose ("five minutes") stay words. [`super::numerals`] writes the numbers of prose
//! with the same parser.

use super::{tokens, Edit, Token};

pub(super) fn small(word: &str) -> Option<u64> {
    let value = match word {
        "zero" => 0,
        "one" => 1,
        "two" => 2,
        "three" => 3,
        "four" => 4,
        "five" => 5,
        "six" => 6,
        "seven" => 7,
        "eight" => 8,
        "nine" => 9,
        "ten" => 10,
        "eleven" => 11,
        "twelve" => 12,
        "thirteen" => 13,
        "fourteen" => 14,
        "fifteen" => 15,
        "sixteen" => 16,
        "seventeen" => 17,
        "eighteen" => 18,
        "nineteen" => 19,
        "twenty" => 20,
        "thirty" => 30,
        "forty" => 40,
        "fifty" => 50,
        "sixty" => 60,
        "seventy" => 70,
        "eighty" => 80,
        "ninety" => 90,
        _ => return None,
    };
    Some(value)
}

/// "thousand" and up: the words that close a group of a cardinal.
pub(super) fn scale(word: &str) -> Option<u64> {
    let value = match word {
        "thousand" => 1_000,
        "lakh" | "lakhs" => LAKH,
        "million" => MILLION,
        "crore" | "crores" => 10_000_000,
        "billion" => 1_000_000_000,
        _ => return None,
    };
    Some(value)
}

pub(super) const LAKH: u64 = 100_000;
pub(super) const MILLION: u64 = 1_000_000;

fn is_number_word(word: &str) -> bool {
    small(word).is_some() || word == "hundred" || scale(word).is_some()
}

/// Whether a token is part of a number: digits ("12", "0.3"), a number word, or number words
/// joined by hyphens ("twenty-five").
pub(super) fn is_number(token: &Token<'_>) -> bool {
    token.lower.split('-').all(is_number_word) || is_dotted_digits(&token.lower)
}

/// Whether a token ends in "hundred" or a scale, so that "and" may go on with the number.
pub(super) fn ends_group(token: &Token<'_>) -> bool {
    let word = token.lower.rsplit('-').next().unwrap_or_default();
    word == "hundred" || scale(word).is_some()
}

/// A whole number read from words.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) struct Cardinal {
    pub(super) value: u64,
    /// The biggest scale it named; 1 without one.
    pub(super) largest: u64,
    /// The number of its one scale when that scale is its last word: 2 of "two lakh".
    pub(super) round: Option<u64>,
}

/// What the last word of a cardinal allows after it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Slot {
    /// Nothing yet, or a scale: any group of up to three digits.
    Group,
    /// "hundred": anything below a hundred.
    Hundred,
    /// "twenty": one to nine.
    Tens,
    /// "five", "twelve" or digits: only "hundred" or a scale.
    Full,
}

/// Reads all of `tokens` as one cardinal: "twenty five", "two thousand and ten", "2 lakh fifty
/// thousand". `None` when they are not one ("two two", "one fifty"). `implied_one` reads the
/// article of "a hundred and fifty" as the one it stands for.
pub(super) fn cardinal(tokens: &[Token<'_>], implied_one: bool) -> Option<Cardinal> {
    let mut total: u64 = 0;
    let mut group = u64::from(implied_one);
    let mut slot = if implied_one { Slot::Full } else { Slot::Group };
    let mut smallest = u64::MAX;
    let mut largest = 1;
    let mut round = None;
    for (index, token) in tokens.iter().enumerate() {
        if token.lower == "and" {
            let joins = index > 0 && index + 1 < tokens.len();
            if !joins || !matches!(slot, Slot::Group | Slot::Hundred) {
                return None;
            }
            continue;
        }
        for word in token.lower.split('-') {
            if word == "hundred" {
                if !(1..100).contains(&group) || group % 10 == 0 {
                    return None;
                }
                group *= 100;
                slot = Slot::Hundred;
            } else if let Some(size) = scale(word) {
                if group == 0 || size >= smallest {
                    return None;
                }
                round = (total == 0).then_some(group);
                total = total.checked_add(group.checked_mul(size)?)?;
                largest = largest.max(size);
                smallest = size;
                group = 0;
                slot = Slot::Group;
            } else {
                let spelled = small(word);
                let value = match spelled {
                    Some(value) => value,
                    None => word.parse().ok()?,
                };
                let fits = match slot {
                    Slot::Group => (value > 0 && value < 1_000) || tokens.len() == 1,
                    Slot::Hundred => value > 0 && value < 100,
                    Slot::Tens => spelled.is_some() && (1..10).contains(&value),
                    Slot::Full => false,
                };
                if !fits {
                    return None;
                }
                group += value;
                round = None;
                slot = if spelled.is_some() && value >= 20 {
                    Slot::Tens
                } else {
                    Slot::Full
                };
            }
        }
    }
    let value = total.checked_add(group)?;
    (!tokens.is_empty()).then_some(Cardinal {
        value,
        largest,
        round,
    })
}

/// The number starting at `tokens[at]` and how many tokens it spans: digits ("12", "2.5") or
/// number words ("twenty five", "twenty-five", "five hundred", "two thousand and ten").
pub(crate) fn number(tokens: &[Token<'_>], at: usize) -> Option<(String, usize)> {
    let mut end = at;
    while let Some(token) = tokens.get(end) {
        let joins = end > at && token.lower == "and" && ends_group(&tokens[end - 1]);
        if !joins && !is_number(token) {
            break;
        }
        end += 1;
        if token.closed {
            break;
        }
    }
    // The longest start that is one number: "two" of "two two".
    let longest = (at + 1..=end)
        .rev()
        .find_map(|end| Some((cardinal(&tokens[at..end], false)?, end - at)));
    let first = tokens.get(at)?;
    match longest {
        Some((found, used)) if used > 1 || !is_digits(first.core) => {
            Some((found.value.to_string(), used))
        }
        _ => is_digits(first.core).then(|| (first.core.to_owned(), 1)),
    }
}

/// Digits with any number of dots between them: "12", "2.5", "0.3.9".
fn is_dotted_digits(word: &str) -> bool {
    word.split('.')
        .all(|part| !part.is_empty() && part.bytes().all(|b| b.is_ascii_digit()))
}

fn is_digits(word: &str) -> bool {
    is_dotted_digits(word) && word.matches('.').count() <= 1
}

fn unit(word: &str) -> Option<&'static str> {
    let unit = match word {
        "millisecond" | "milliseconds" | "ms" => "ms",
        "kilobyte" | "kilobytes" => "KB",
        "megabyte" | "megabytes" => "MB",
        "gigabyte" | "gigabytes" => "GB",
        "terabyte" | "terabytes" => "TB",
        _ => return None,
    };
    Some(unit)
}

/// "five hundred milliseconds" → `500 ms`, "two gigabytes" → `2 GB`.
pub(crate) fn unit_edits(text: &str) -> Vec<Edit> {
    let tokens = tokens(text);
    let mut edits = Vec::new();
    let mut at = 0;
    while at < tokens.len() {
        let Some((value, used)) = number(&tokens, at) else {
            at += 1;
            continue;
        };
        let last = at + used - 1;
        let written = tokens.get(at + used).filter(|_| !tokens[last].closed);
        match written.and_then(|token| unit(&token.lower)) {
            Some(unit) => {
                let with = format!("{value} {unit}");
                let end = tokens[at + used].end;
                if text[tokens[at].start..end] != with {
                    edits.push(Edit {
                        start: tokens[at].start,
                        end,
                        with,
                    });
                }
                at += used + 1;
            }
            None => at += used,
        }
    }
    edits
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(text: &str) -> Option<(String, usize)> {
        number(&tokens(text), 0)
    }

    fn units(text: &str) -> String {
        super::super::splice(text, unit_edits(text))
    }

    #[test]
    fn number_words_and_digits() {
        assert_eq!(parse("six"), Some(("6".to_owned(), 1)));
        assert_eq!(parse("twenty five apples"), Some(("25".to_owned(), 2)));
        assert_eq!(parse("twenty-five"), Some(("25".to_owned(), 1)));
        assert_eq!(parse("five hundred ms"), Some(("500".to_owned(), 2)));
        assert_eq!(parse("two thousand and ten"), Some(("2010".to_owned(), 4)));
        assert_eq!(parse("12"), Some(("12".to_owned(), 1)));
        assert_eq!(parse("2.5"), Some(("2.5".to_owned(), 1)));
        // "two two" is two numbers, not twenty-two or four.
        assert_eq!(parse("two two"), Some(("2".to_owned(), 1)));
        assert_eq!(
            parse("two lakh fifty thousand"),
            Some(("250000".to_owned(), 4))
        );
        assert_eq!(
            parse("two hundred and fifty thousand"),
            Some(("250000".to_owned(), 5))
        );
        assert_eq!(parse("5 hundred ms"), Some(("500".to_owned(), 2)));
        // Neither 35 nor 10200.
        assert_eq!(parse("twenty fifteen"), Some(("20".to_owned(), 1)));
        assert_eq!(
            parse("one hundred and two hundred"),
            Some(("102".to_owned(), 4))
        );
        assert_eq!(parse("hundred"), None);
        assert_eq!(parse("v2"), None);
        assert_eq!(parse("and two"), None);
    }

    #[test]
    fn technical_units_become_symbols() {
        assert_eq!(
            units("Set the timeout to five hundred milliseconds."),
            "Set the timeout to 500 ms."
        );
        assert_eq!(units("It uses 512 megabytes"), "It uses 512 MB");
        assert_eq!(units("about two gigabytes, I think"), "about 2 GB, I think");
    }

    #[test]
    fn everyday_units_and_lone_numbers_stay() {
        for text in [
            "Give me five minutes.",
            "Ten percent of the team.",
            "One of them, milliseconds later.",
            "We saw 500 ms already.",
        ] {
            assert_eq!(units(text), text, "{text}");
        }
    }
}
