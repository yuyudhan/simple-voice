// FilePath: crates/sv-text/src/spoken/numerals.rs
//! Numbers dictated in prose, written as numerals: versions and decimals ("zero point three
//! point nine one five one" → `0.3.9151`), digits said one by one ("one four three five" →
//! `1435`), whole numbers above ten ("twenty five tickets" → `25 tickets`), years ("twenty
//! twenty six" → `2026`), Indian and large amounts ("two lakh fifty thousand" → `2,50,000`) and
//! percentages ("five percent" → `5%`).
//!
//! Words that also mean something else stay: a lone number up to ten ("one of them", "one or
//! two things"), neighbours that are not one number ("one fifty", "nine eleven", "fifty fifty"),
//! ordinals, idioms and names ("Studio Fifty Four").

use super::numbers::{cardinal, ends_group, is_number, scale, small, Cardinal, LAKH, MILLION};
use super::{tokens, Edit, Token};

/// Whole numbers up to this one stay words in prose.
const SPELLED_MAX: u64 = 10;

/// Words after a number that make the two of them something else: "twenty something".
const NOT_A_COUNT_BEFORE: &[&str] = &["something", "somethings", "odd", "ish", "winks", "vision"];

/// Before "one point two ...", these make "point" the noun: "at one point two people left".
const POINT_AS_NOUN_AFTER: &[&str] = &["at", "that", "this", "another", "every", "any", "no"];

/// The number phrase at a token: `tokens[first..end]`, written as `with` unless it stays.
struct Phrase {
    first: usize,
    end: usize,
    with: Option<String>,
}

impl Phrase {
    fn stays(first: usize, end: usize) -> Phrase {
        Phrase {
            first,
            end,
            with: None,
        }
    }
}

pub(crate) fn edits(text: &str) -> Vec<Edit> {
    let tokens = tokens(text);
    let mut edits = Vec::new();
    // The end of the last phrase written as a numeral, for "fifteen or ten".
    let mut written = None;
    let mut at = 0;
    while at < tokens.len() {
        if !in_run(&tokens, at, at) {
            at += 1;
            continue;
        }
        let mut found = phrase(text, &tokens, at);
        if found.with.is_none()
            && written.is_some_and(|end| end + 1 == at && is_link(&tokens[end - 1], &tokens[end]))
        {
            found.with = small_number(&tokens, at, found.end)
                .filter(|value| *value != 1)
                .map(|value| value.to_string());
        }
        at = found.end;
        let Some(with) = found.with else {
            continue;
        };
        written = Some(found.end);
        let (start, end) = (tokens[found.first].start, tokens[found.end - 1].end);
        if text[start..end] != with {
            edits.push(Edit { start, end, with });
        }
    }
    edits
}

fn phrase(text: &str, tokens: &[Token<'_>], at: usize) -> Phrase {
    let head = run_end(tokens, at);
    if let Some(found) = decimal(text, tokens, at, head) {
        return found;
    }
    let before = at.checked_sub(1).map(|i| &tokens[i]).filter(|t| !t.closed);
    let article = before.is_some_and(|t| t.lower == "a") && ends_group(&tokens[at]);
    let first = at - usize::from(article);
    let (end, value) = whole(tokens, at, head, article);
    let Some(mut with) = value else {
        return Phrase::stays(first, end);
    };
    if let Some(end) = percent(tokens, end) {
        with.push('%');
        return Phrase {
            first,
            end,
            with: Some(with),
        };
    }
    let spoken_alone = small_number(tokens, at, end).is_some()
        && before.is_none_or(|t| t.lower != "version")
        && !counts_up(text, tokens, at);
    let another_word = follower(tokens, end).is_some_and(changes_the_number)
        || before.is_some_and(|t| t.lower == "catch")
        || goes_on_after_comma(text, tokens, at, end);
    if spoken_alone || another_word || is_name(text, tokens, at, end) {
        return Phrase::stays(first, end);
    }
    Phrase {
        first,
        end,
        with: Some(with),
    }
}

/// The token after `end` when no punctuation parts the two.
fn follower<'a, 'b>(tokens: &'a [Token<'b>], end: usize) -> Option<&'a Token<'b>> {
    tokens.get(end).filter(|_| !tokens[end - 1].closed)
}

/// Whether `tokens[at]` belongs to the run of number words that began at `first`: a number, an
/// "oh" between digits, or a "double" or "triple" before one.
fn in_run(tokens: &[Token<'_>], first: usize, at: usize) -> bool {
    let Some(token) = tokens.get(at) else {
        return false;
    };
    let next = || follower(tokens, at + 1);
    match token.lower.as_str() {
        "oh" | "o" => at > first && next().is_some_and(is_number),
        "double" | "triple" => next().is_some_and(|t| digit(&t.lower).is_some()),
        _ => is_number(token),
    }
}

fn run_end(tokens: &[Token<'_>], first: usize) -> usize {
    let mut end = first + 1;
    while !tokens[end - 1].closed && in_run(tokens, first, end) {
        end += 1;
    }
    end
}

/// "three point five", "zero point three point nine one five one", "2 dot 5": numbers joined by
/// "point" or "dot". `None` when `tokens[at..head]` is not followed by one.
fn decimal(text: &str, tokens: &[Token<'_>], at: usize, head: usize) -> Option<Phrase> {
    if !point_at(tokens, head) || tokens[head - 1].closed {
        return None;
    }
    let mut out = String::new();
    let mut end = head;
    let mut points = 0;
    let mut scaled = false;
    loop {
        // The run counts from the point, so that an "oh" right after it is a digit.
        let from = end + 1;
        end = run_end(tokens, end);
        // "two point five million" keeps its scale as a word.
        if end - from > 1 && scale(&tokens[end - 1].lower).is_some() {
            end -= 1;
            scaled = true;
        }
        let Some(part) = side_by_side(&tokens[from..end]) else {
            return Some(Phrase::stays(at, run_end(tokens, from - 1)));
        };
        points += 1;
        out.push('.');
        out.push_str(&part);
        // A pause inside a version is heard as a comma: "zero point three, point nine".
        let pause = text[tokens[end - 1].end..].starts_with(", point ");
        if scaled || !point_at(tokens, end) || (tokens[end - 1].closed && !pause) {
            break;
        }
    }
    let one = &tokens[at..head];
    let whole = figures(one)
        .or_else(|| {
            let found = cardinal(one, false).filter(|c| c.largest < LAKH)?;
            Some(found.value.to_string())
        })
        .or_else(|| digits(one))
        .or_else(|| year(one))
        // "one ninety two dot one sixty eight dot one dot one"
        .or_else(|| side_by_side(one).filter(|_| points > 1));
    let percent = percent(tokens, end);
    let noun = points == 1
        && percent.is_none()
        && head == at + 1
        && tokens[at].lower == "one"
        && at.checked_sub(1).is_some_and(|before| {
            let before = &tokens[before];
            !before.closed && POINT_AS_NOUN_AFTER.contains(&before.lower.as_str())
        });
    let Some(whole) = whole.filter(|_| !noun) else {
        return Some(Phrase::stays(at, end));
    };
    out.insert_str(0, &whole);
    if percent.is_some() {
        out.push('%');
    }
    Some(Phrase {
        first: at,
        end: percent.unwrap_or(end),
        with: Some(out),
    })
}

/// Whether `tokens[at]` is a "point" or "dot" with a number right after it.
fn point_at(tokens: &[Token<'_>], at: usize) -> bool {
    tokens
        .get(at)
        .is_some_and(|t| !t.closed && matches!(t.lower.as_str(), "point" | "dot"))
        && in_run(tokens, at, at + 1)
}

/// The whole number at `tokens[at..head]`, continued over "and" ("one hundred and five"), and
/// where it ends.
fn whole(tokens: &[Token<'_>], at: usize, head: usize, article: bool) -> (usize, Option<String>) {
    let mut end = head;
    let mut found = cardinal(&tokens[at..head], article);
    let mut reach = head;
    while ends_group(&tokens[reach - 1])
        && follower(tokens, reach).is_some_and(|t| t.lower == "and" && !t.closed)
        && in_run(tokens, reach + 1, reach + 1)
    {
        reach = run_end(tokens, reach + 1);
        let longer = cardinal(&tokens[at..reach], article);
        // "between one hundred and fifty" waits for its own "and".
        let between = at > 0 && tokens[at - 1].lower == "between";
        let joins = !between || follower(tokens, reach).is_some_and(|t| t.lower == "and");
        if longer.is_some() && joins {
            (end, found) = (reach, longer);
        } else if found.is_none() {
            // "a couple hundred and fifty": what follows belongs to words that stay.
            end = reach;
        } else {
            break;
        }
    }
    let run = &tokens[at..end];
    // "a hundred" and "a million" alone are as often a figure of speech.
    if article && run.len() == 1 {
        return (end, None);
    }
    let written = figures(run)
        .or_else(|| found.map(|c| amount(c, &tokens[end - 1])))
        .or_else(|| digits(run))
        .or_else(|| year(run));
    (end, written)
}

/// A number the speech model wrote in digits, kept as it is: "007", "0.3".
fn figures(run: &[Token<'_>]) -> Option<String> {
    match run {
        [token] if token.core.starts_with(|c: char| c.is_ascii_digit()) => {
            Some(token.core.to_owned())
        }
        _ => None,
    }
}

/// A cardinal as written: `1200`, `2 lakh`, `2,50,000`, `1,250,000`.
fn amount(found: Cardinal, last: &Token<'_>) -> String {
    let Cardinal {
        value,
        largest,
        round,
    } = found;
    if largest < LAKH {
        return value.to_string();
    }
    if let Some(count) = round.filter(|_| !last.lower.contains('-')) {
        return format!("{count} {}", last.core);
    }
    // Lakh and crore group by two digits after the first three, million and billion by three.
    let indian = largest != MILLION && largest != 1_000 * MILLION;
    let digits = value.to_string();
    let mut out = String::with_capacity(digits.len() * 2);
    for (index, digit) in digits.chars().enumerate() {
        let left = digits.len() - index;
        let comma = if indian {
            left == 3 || (left > 3 && left % 2 == 1)
        } else {
            left % 3 == 0
        };
        if index > 0 && comma {
            out.push(',');
        }
        out.push(digit);
    }
    out
}

/// The digit a word or a one-digit token names.
fn digit(word: &str) -> Option<u64> {
    match word.as_bytes() {
        [byte @ b'0'..=b'9'] => Some(u64::from(byte - b'0')),
        _ => small(word).filter(|value| *value < 10),
    }
}

/// Digits said one by one: "one four three five", "nine double eight seven", "four oh four".
/// Two of them are as often two numbers, and "one two three" is counting.
fn digits(run: &[Token<'_>]) -> Option<String> {
    let mut out = String::new();
    let mut times = 1;
    for word in run.iter().flat_map(|token| token.lower.split('-')) {
        match word {
            "double" => times = 2,
            "triple" => times = 3,
            _ => {
                let value = match word {
                    "oh" | "o" => 0,
                    _ => digit(word)?,
                };
                for _ in 0..times {
                    out.push_str(&value.to_string());
                }
                times = 1;
            }
        }
    }
    let enough = out.len() >= 3 || (out.len() == 2 && out.starts_with('0'));
    // Digits the speech model already wrote apart ("columns 1 2 3") stay apart.
    let spoken = run
        .iter()
        .any(|t| digit(&t.lower).is_none() || small(&t.lower).is_some());
    (enough && spoken && !matches!(out.as_str(), "123" | "321")).then_some(out)
}

/// "nineteen ninety nine", "twenty twenty six", "nineteen oh five".
fn year(run: &[Token<'_>]) -> Option<String> {
    let (century, rest) = run.split_first()?;
    let century = small(&century.lower).filter(|c| matches!(c, 19 | 20))?;
    let rest = match rest {
        [oh, unit] if matches!(oh.lower.as_str(), "oh" | "o") => digit(&unit.lower)?,
        _ => cardinal(rest, false)
            .map(|c| c.value)
            .filter(|rest| (10..100).contains(rest))?,
    };
    Some(format!("{century}{rest:02}"))
}

/// Number words written next to each other, as after a point: "nine one five one" → `9151`,
/// "twenty five" → `25`. `None` with a "hundred" or a scale among them.
fn side_by_side(run: &[Token<'_>]) -> Option<String> {
    let mut out = String::new();
    let mut times = 1;
    let mut tens = false;
    for word in run.iter().flat_map(|token| token.lower.split('-')) {
        let value = match (word, small(word)) {
            ("double", _) => {
                times = 2;
                continue;
            }
            ("triple", _) => {
                times = 3;
                continue;
            }
            ("oh" | "o", _) => 0,
            (_, Some(value)) => value,
            _ if word.starts_with(|c: char| c.is_ascii_digit()) => {
                out.push_str(word);
                tens = false;
                continue;
            }
            _ => return None,
        };
        if tens && (1..10).contains(&value) {
            // The unit takes the place of the zero of "twenty".
            out.pop();
        }
        for _ in 0..times {
            out.push_str(&value.to_string());
        }
        times = 1;
        tens = value >= 20;
    }
    Some(out)
}

/// The end of a "percent" or "per cent" right after the number.
fn percent(tokens: &[Token<'_>], end: usize) -> Option<usize> {
    let next = follower(tokens, end)?;
    match next.lower.as_str() {
        "percent" => Some(end + 1),
        "per" => follower(tokens, end + 1)
            .filter(|t| t.lower == "cent")
            .map(|_| end + 2),
        _ => None,
    }
}

/// The value of a lone number word up to ten.
fn small_number(tokens: &[Token<'_>], at: usize, end: usize) -> Option<u64> {
    let value = small(&tokens[at].lower)?;
    (end == at + 1 && value <= SPELLED_MAX).then_some(value)
}

fn is_link(number: &Token<'_>, link: &Token<'_>) -> bool {
    !number.closed && !link.closed && matches!(link.lower.as_str(), "to" | "or")
}

/// Whether the small number at `at` starts a range whose other end is written as a numeral:
/// "five to fifteen", "between five and twenty". "one" is too often a pronoun outside "from one
/// to twenty".
fn counts_up(text: &str, tokens: &[Token<'_>], at: usize) -> bool {
    let before = at.checked_sub(1).map_or("", |i| tokens[i].lower.as_str());
    let Some(link) = follower(tokens, at + 1) else {
        return false;
    };
    let linked =
        is_link(&tokens[at], link) || (before == "between" && link.lower == "and" && !link.closed);
    linked
        && (tokens[at].lower != "one" || matches!(before, "from" | "between"))
        && in_run(tokens, at + 2, at + 2)
        && phrase(text, tokens, at + 2).with.is_some()
}

/// Whether the word after a number makes it another one or no count at all: "twenty first",
/// "nineteen eighties", "twenty five-minute slots", "forty something".
fn changes_the_number(next: &Token<'_>) -> bool {
    let word = next.lower.split('-').next().unwrap_or_default();
    let compound = word.len() < next.lower.len() && small(word).is_some();
    let ordinal = matches!(
        word.strip_suffix('s')
            .filter(|w| *w != "second")
            .unwrap_or(word),
        "first"
            | "second"
            | "third"
            | "fourth"
            | "fifth"
            | "sixth"
            | "seventh"
            | "eighth"
            | "ninth"
            | "hundredth"
            | "thousandth"
            | "millionth"
    );
    let decade = word
        .strip_suffix("ies")
        .is_some_and(|stem| small(&format!("{stem}y")).is_some());
    compound || ordinal || decade || NOT_A_COUNT_BEFORE.contains(&word)
}

/// "two thousand, five hundred": one number or two, so the words stay.
fn goes_on_after_comma(text: &str, tokens: &[Token<'_>], at: usize, end: usize) -> bool {
    let joined = |from: usize, to: usize| cardinal(&tokens[from..to], false).is_some();
    let after = |end: usize| {
        scale(&tokens[end - 1].lower).is_some()
            && text[tokens[end - 1].end..].starts_with(", ")
            && in_run(tokens, end, end)
    };
    let before = at > 0 && after(at) && {
        let mut first = at - 1;
        while first > 0 && !tokens[first - 1].closed && is_number(&tokens[first - 1]) {
            first -= 1;
        }
        joined(first, end)
    };
    before || (after(end) && joined(at, run_end(tokens, end)))
}

/// A number word with a capital the sentence does not explain is part of a name: "Studio Fifty
/// Four", "Twenty One Pilots".
fn is_name(text: &str, tokens: &[Token<'_>], at: usize, end: usize) -> bool {
    let capital = |i: usize| tokens[i].core.starts_with(char::is_uppercase);
    let starts_sentence = at
        .checked_sub(1)
        .is_none_or(|i| tokens[i].closed || text[tokens[i].end..].starts_with('\n'));
    let only_word = end == at + 1 && follower(tokens, end).is_some_and(|_| capital(end));
    (at + 1..end).any(capital) || (capital(at) && (!starts_sentence || only_word))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn written(text: &str) -> String {
        super::super::splice(text, edits(text))
    }

    fn all_become(cases: &[(&str, &str)]) {
        for (said, expected) in cases {
            assert_eq!(written(said), *expected, "{said}");
        }
    }

    fn all_stay(cases: &[&str]) {
        for text in cases {
            assert_eq!(written(text), *text);
        }
    }

    #[test]
    fn versions_and_decimals() {
        all_become(&[
            ("zero point three point nine one five one", "0.3.9151"),
            ("Zero point three point nine one five one.", "0.3.9151."),
            ("Zero point three, point nine one five one.", "0.3.9151."),
            ("Zero Point Three Point Nine One Five One", "0.3.9151"),
            ("version nineteen point eight point nine", "version 19.8.9"),
            ("three point five", "3.5"),
            ("0.3 point nine one five one", "0.3.9151"),
            ("0 point 3 point 9151", "0.3.9151"),
            ("two dot zero dot one", "2.0.1"),
            ("three point one four one five nine", "3.14159"),
            ("one point twenty five", "1.25"),
            ("zero point oh five", "0.05"),
            ("two point five million users", "2.5 million users"),
            ("one point five crore rupees", "1.5 crore rupees"),
            ("at one point five percent", "at 1.5%"),
            (
                "one ninety two dot one sixty eight dot one dot one",
                "192.168.1.1",
            ),
            ("move to version two today", "move to version 2 today"),
        ]);
    }

    #[test]
    fn digits_said_one_by_one() {
        all_become(&[
            ("one four three five", "1435"),
            ("the code is zero zero seven", "the code is 007"),
            ("zero four", "04"),
            ("nine-one-five-one", "9151"),
            ("a four oh four page", "a 404 page"),
            ("nine double eight seven triple zero", "9887000"),
            ("one 4 three five", "1435"),
        ]);
        all_stay(&[
            "one two three go",
            "three two one",
            "columns 1 2 3 4",
            "a one two punch",
        ]);
    }

    #[test]
    fn whole_numbers_and_amounts() {
        all_become(&[
            ("twenty five tickets", "25 tickets"),
            ("Twenty-five tickets are open.", "25 tickets are open."),
            ("one thousand two hundred", "1200"),
            ("two thousand and ten people", "2010 people"),
            ("a hundred and fifty people", "150 people"),
            ("twelve hundred rows", "1200 rows"),
            ("fifty percent", "50%"),
            ("five percent, or 50 per cent", "5%, or 50%"),
            ("two lakh fifty thousand", "2,50,000"),
            ("one crore twenty lakh", "1,20,00,000"),
            ("two lakh rupees", "2 lakh rupees"),
            ("one million two hundred and fifty thousand", "1,250,000"),
            ("in nineteen ninety nine", "in 1999"),
            ("by twenty twenty six", "by 2026"),
            ("five to fifteen people", "5 to 15 people"),
            ("between five and twenty people", "between 5 and 20 people"),
            ("fifteen or ten", "15 or 10"),
            ("five or ten percent", "5 or 10%"),
            ("between one hundred and two hundred", "between 100 and 200"),
        ]);
    }

    #[test]
    fn words_that_are_not_figures_stay() {
        all_stay(&[
            "one of them",
            "no one",
            "at one point",
            "At one point two people left.",
            "At one point twenty people left.",
            "the first one",
            "a point or two",
            "one or two things",
            "one on one",
            "two people joined, one left",
            "give me five minutes",
            "nine times out of ten",
            "a hundred percent sure",
            "a million reasons",
            "a couple hundred and fifty more",
            "half a million",
            "fifty fifty",
            "nine eleven",
            "twenty four seven",
            "meet at five thirty",
            "one fifty",
            "the twenty first of May",
            "the nineteen eighties",
            "twenty five-minute slots",
            "she is thirty something",
            "a catch twenty two",
            "forty winks",
            "we went to Studio Fifty Four",
            "Twenty One Pilots are playing",
            "Fifty Cent is on",
            "two thousand, five hundred",
            "the point is one",
            "point two is about money",
            "",
        ]);
    }

    #[test]
    fn mixed_sentences() {
        all_become(&[
            (
                "One of them moved from zero point three to one point two, and fifty percent of \
the twenty five users noticed.",
                "One of them moved from 0.3 to 1.2, and 50% of the 25 users noticed.",
            ),
            (
                "At one point, twenty five of us and no one else had version three point five.",
                "At one point, 25 of us and no one else had version 3.5.",
            ),
            (
                "yaar mujhe twenty five tickets chahiye, one ya two nahi",
                "yaar mujhe 25 tickets chahiye, one ya two nahi",
            ),
        ]);
        all_stay(&["0.3.9151 has 25 fixes", "It costs 1,200 on 2026-12-23."]);
    }
}
