//! Partial-transcript logic for voice input.
//!
//! Speech recognisers emit a stream of *partial* transcripts that
//! keep being revised ("scroll…" → "scroll down") and finally one
//! *final* transcript. Phase 2's app plans from the final text
//! only; this module is the tested groundwork for starting to plan
//! while the user is still talking, plus the wake/stop phrase rules
//! every surface must agree on.
//!
//! Everything here is a heuristic over plain text — no audio, no
//! model. [`is_complete_request`] in particular is a documented
//! guess: it is only ever used to start *speculative* planning
//! early (work that can be thrown away when the final transcript
//! differs), never to execute. Execution still needs the final
//! transcript, the safety gate, and the mode.

use crate::grammar::parse_request;

/// How long a partial must be unchanged before a request that
/// already looks complete may start speculative planning.
pub const MIN_STABLE_MS: u64 = 400;
/// How long a partial must be unchanged before speculative planning
/// may start even if the request does not look complete yet (the
/// user paused; planning ahead is cheap and discardable).
pub const LONG_STABLE_MS: u64 = 1500;

/// English stop phrases, matched as whole words (so "stopwatch"
/// does not stop anything). A bare "cancel" is deliberately not
/// here: it is the instant command for Escape; "cancel that" is
/// the stop phrase.
pub const STOP_PHRASES_EN: &[&str] = &["stop", "cancel that", "never mind", "nevermind", "halt"];

/// Burmese stop phrases, matched as substrings (Burmese has no word
/// spaces to rely on — same rule as the safety gate).
pub const STOP_PHRASES_MM: &[&str] = &["ရပ်ပါ", "ရပ်လိုက်", "တော်ပြီ", "မလုပ်နဲ့"];

/// Accumulates one utterance: the latest partial, then the final.
///
/// Recognisers revise partials, so [`push_partial`](Self::push_partial)
/// *replaces* rather than appends. [`commit_final`](Self::commit_final)
/// stores the final text and clears the partial; the next partial
/// starts a new utterance.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct TranscriptBuffer {
    partial: String,
    committed: Option<String>,
}

impl TranscriptBuffer {
    pub fn new() -> TranscriptBuffer {
        TranscriptBuffer::default()
    }

    /// Replace the current partial with the recogniser's newest
    /// revision. Whitespace is trimmed; an empty partial clears it.
    pub fn push_partial(&mut self, text: &str) {
        self.partial = text.trim().to_string();
    }

    /// Commit the final transcript for this utterance and clear the
    /// partial. Returns the committed text.
    pub fn commit_final(&mut self, text: &str) -> &str {
        self.committed = Some(text.trim().to_string());
        self.partial.clear();
        self.committed.as_deref().unwrap_or("")
    }

    /// What to show/plan from right now: the live partial while the
    /// user is talking, otherwise the last committed final.
    pub fn current(&self) -> &str {
        if !self.partial.is_empty() {
            &self.partial
        } else {
            self.committed.as_deref().unwrap_or("")
        }
    }

    /// The live partial, empty once a final has been committed.
    pub fn partial(&self) -> &str {
        &self.partial
    }

    /// The last committed final, if any.
    pub fn committed(&self) -> Option<&str> {
        self.committed.as_deref()
    }

    /// Forget partial and committed text (new session / stop).
    pub fn reset(&mut self) {
        self.partial.clear();
        self.committed = None;
    }

    /// May speculative planning start on the current partial, given
    /// it has been unchanged for `stable_ms`? See
    /// [`should_start_planning`].
    pub fn should_start_planning(&self, stable_ms: u64) -> bool {
        should_start_planning(&self.partial, stable_ms)
    }
}

/// The stop phrase in `text`, if any. English phrases match as
/// whole words, Burmese as substrings. "don't stop" / "do not stop"
/// is not a stop — the user is telling the agent to keep going.
pub fn stop_phrase(text: &str) -> Option<&'static str> {
    let lower = text.to_ascii_lowercase();
    if lower.contains("don't stop") || lower.contains("do not stop") {
        // Still honour an explicit Burmese stop in the same breath.
        return STOP_PHRASES_MM.iter().find(|p| text.contains(**p)).copied();
    }
    let words: Vec<&str> = lower
        .split(|c: char| !c.is_alphanumeric() && (c as u32) < 128)
        .filter(|w| !w.is_empty())
        .collect();
    for phrase in STOP_PHRASES_EN {
        let wanted: Vec<&str> = phrase.split_whitespace().collect();
        if wanted.len() <= words.len()
            && words.windows(wanted.len()).any(|w| w == wanted.as_slice())
        {
            return Some(phrase);
        }
    }
    STOP_PHRASES_MM.iter().find(|p| text.contains(**p)).copied()
}

/// True when `text` tells the agent to stop ("stop", "cancel
/// that", "ရပ်ပါ", "တော်ပြီ", …). See [`stop_phrase`].
pub fn contains_stop(text: &str) -> bool {
    stop_phrase(text).is_some()
}

/// Remove the first occurrence of the wake phrase from `text` and
/// tidy what is left, keeping the rest's original case:
/// `"Freefall, scroll down"` with wake `"freefall"` becomes
/// `"scroll down"`. English wake phrases match as whole words,
/// case-insensitively; Burmese/mixed ones match as substrings (the
/// same rule as the decider's `is_for_me`). An empty wake phrase,
/// or one that is not present, returns the trimmed text unchanged.
pub fn strip_wake_phrase(text: &str, wake: &str) -> String {
    let wake = wake.trim();
    let trimmed = text.trim();
    if wake.is_empty() || trimmed.is_empty() {
        return trimmed.to_string();
    }
    // to_ascii_lowercase preserves byte length, so indices found in
    // the lowered copy are valid in the original.
    let lower = trimmed.to_ascii_lowercase();
    let needle = wake.to_ascii_lowercase();
    let mut from = 0;
    while let Some(found) = lower[from..].find(&needle) {
        let start = from + found;
        let end = start + needle.len();
        let whole_word =
            !wake.is_ascii() || (boundary_before(&lower, start) && boundary_after(&lower, end));
        if whole_word {
            let mut rest = String::with_capacity(trimmed.len());
            rest.push_str(&trimmed[..start]);
            rest.push_str(&trimmed[end..]);
            return tidy(&rest);
        }
        from = start + 1;
    }
    trimmed.to_string()
}

fn boundary_before(s: &str, i: usize) -> bool {
    s[..i]
        .chars()
        .next_back()
        .is_none_or(|c| !c.is_alphanumeric())
}

fn boundary_after(s: &str, i: usize) -> bool {
    s[i..].chars().next().is_none_or(|c| !c.is_alphanumeric())
}

/// Collapse whitespace and drop punctuation left dangling where the
/// wake phrase was ("Freefall, scroll" -> "scroll", not ", scroll").
fn tidy(s: &str) -> String {
    s.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .trim_matches(|c: char| matches!(c, ',' | '.' | '!' | '?' | '၊' | '။' | ' '))
        .to_string()
}

/// Imperative verbs that start a request worth planning.
const REQUEST_VERBS: &[&str] = &[
    "open",
    "close",
    "book",
    "find",
    "search",
    "show",
    "tell",
    "write",
    "send",
    "play",
    "call",
    "set",
    "add",
    "make",
    "create",
    "remind",
    "check",
    "read",
    "translate",
    "summarise",
    "summarize",
    "buy",
    "order",
    "turn",
    "take",
    "give",
    "list",
    "help",
];

/// Words a request cannot end with and still be complete.
const DANGLING_ENDINGS: &[&str] = &[
    "and", "or", "to", "the", "a", "an", "for", "with", "of", "in", "on", "at", "my", "your",
    "then", "but", "because", "if", "when",
];

/// Burmese sentence-final endings that mark a finished request.
const MM_FINAL_ENDINGS: &[&str] = &["ပါပြီ", "ပါတယ်", "မယ်", "တယ်", "ပြီ", "ပါ"];

/// Heuristic: does this (partial) transcript already look like a
/// complete request?
///
/// True when any of these hold, in order:
/// 1. it contains a stop phrase (complete by definition);
/// 2. it is a known instant command ("scroll down", "အောက်ဆင်း");
/// 3. it ends with terminal punctuation (`.`, `!`, `?`, `။`) and
///    has at least two words / a few characters;
/// 4. it is Burmese, reasonably long, and ends with a sentence-final
///    ending (ပါ, မယ်, တယ်, ပြီ, …);
/// 5. it is English, at least four words, starts with a request
///    verb ("open …", "book …") and does not end on a dangling
///    word ("…and", "…to the").
///
/// A trailing "…" or a dangling ending is always incomplete. This
/// is a guess for *speculative* planning only — see the module docs.
pub fn is_complete_request(text: &str) -> bool {
    let trimmed = text.trim();
    if trimmed.is_empty() || trimmed.ends_with('…') || trimmed.ends_with("...") {
        return false;
    }
    if contains_stop(trimmed) {
        return true;
    }

    let words: Vec<&str> = trimmed.split_whitespace().collect();
    let last_word = words
        .last()
        .map(|w| {
            w.trim_matches(|c: char| !c.is_alphanumeric())
                .to_ascii_lowercase()
        })
        .unwrap_or_default();
    if DANGLING_ENDINGS.contains(&last_word.as_str()) {
        return false;
    }
    if parse_request(trimmed).is_some() {
        return true;
    }

    // Terminal punctuation: a finished sentence, not a fragment.
    if trimmed.ends_with(['.', '!', '?', '။']) && (words.len() >= 2 || trimmed.chars().count() >= 6)
    {
        return true;
    }

    // Burmese: long enough, ends with a sentence-final ending.
    if trimmed
        .chars()
        .any(|c| ('\u{1000}'..='\u{109F}').contains(&c))
        && trimmed.chars().count() >= 8
        && MM_FINAL_ENDINGS.iter().any(|e| trimmed.ends_with(e))
    {
        return true;
    }

    // English: verb-first and long enough to be a real request.
    if words.len() >= 4 {
        let first = words[0]
            .trim_matches(|c: char| !c.is_alphanumeric())
            .to_ascii_lowercase();
        if REQUEST_VERBS.contains(&first.as_str()) {
            return true;
        }
    }
    false
}

/// May speculative planning start on this partial, which has been
/// unchanged for `stable_ms` milliseconds?
///
/// - A stop phrase starts immediately (stable 0): stopping late is
///   worse than planning early.
/// - A request that looks complete ([`is_complete_request`]) needs
///   [`MIN_STABLE_MS`] of stability, so a mid-word revision does
///   not trigger work.
/// - Anything else non-empty and not dangling needs
///   [`LONG_STABLE_MS`]: the user paused, so plan ahead — the work
///   is discardable if they keep talking.
///
/// Speculative planning must never execute; only the final
/// transcript, through the gate and mode, may do that.
pub fn should_start_planning(partial: &str, stable_ms: u64) -> bool {
    let trimmed = partial.trim();
    if trimmed.is_empty() {
        return false;
    }
    if contains_stop(trimmed) {
        return true;
    }
    if is_complete_request(trimmed) {
        return stable_ms >= MIN_STABLE_MS;
    }
    if stable_ms < LONG_STABLE_MS {
        return false;
    }
    let last_word = trimmed
        .split_whitespace()
        .last()
        .map(|w| {
            w.trim_matches(|c: char| !c.is_alphanumeric())
                .to_ascii_lowercase()
        })
        .unwrap_or_default();
    !DANGLING_ENDINGS.contains(&last_word.as_str()) && !trimmed.ends_with('…')
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn buffer_partial_replaces_and_final_commits() {
        let mut buf = TranscriptBuffer::new();
        assert_eq!(buf.current(), "");
        buf.push_partial("scroll");
        buf.push_partial("scroll down");
        assert_eq!(buf.current(), "scroll down");
        assert_eq!(buf.committed(), None);
        assert_eq!(buf.commit_final("Scroll down."), "Scroll down.");
        assert_eq!(buf.current(), "Scroll down.");
        assert_eq!(buf.partial(), "");
        // Next utterance starts fresh; committed survives until then.
        buf.push_partial("open");
        assert_eq!(buf.current(), "open");
        buf.reset();
        assert_eq!(buf.current(), "");
        assert_eq!(buf.committed(), None);
    }

    #[test]
    fn stop_phrases_english_and_burmese() {
        for text in [
            "stop",
            "Stop!",
            "please stop now",
            "cancel that",
            "never mind",
            "ရပ်ပါ",
            "တော်ပြီ ရပ်ပါ",
            "မလုပ်နဲ့",
        ] {
            assert!(contains_stop(text), "text: {text}");
        }
        for text in [
            "stopwatch app ဖွင့်",
            "don't stop, keep scrolling",
            "do not stop",
            "cancel", // bare cancel = Escape instant command, not stop
            "scroll down",
            "",
        ] {
            assert!(!contains_stop(text), "text: {text}");
        }
        assert_eq!(stop_phrase("cancel that please"), Some("cancel that"));
    }

    #[test]
    fn strip_wake_phrase_keeps_the_request() {
        assert_eq!(
            strip_wake_phrase("Freefall, scroll down", "freefall"),
            "scroll down"
        );
        assert_eq!(
            strip_wake_phrase("freefall open Calculator", "Freefall"),
            "open Calculator"
        );
        assert_eq!(
            strip_wake_phrase("okay freefall scroll down", "freefall"),
            "okay scroll down"
        );
        assert_eq!(strip_wake_phrase("ဖရီးဖော အောက်ဆင်း", "ဖရီးဖော"), "အောက်ဆင်း");
        // Not present / empty wake / whole-word only: unchanged.
        assert_eq!(strip_wake_phrase("scroll down", "freefall"), "scroll down");
        assert_eq!(strip_wake_phrase("scroll down", ""), "scroll down");
        assert_eq!(
            strip_wake_phrase("the waterfall is loud", "freefall"),
            "the waterfall is loud"
        );
    }

    #[test]
    fn complete_request_heuristic() {
        for text in [
            "scroll down",
            "အောက်ဆင်း",
            "stop",
            "ရပ်ပါ",
            "Book me a flight to Mandalay.",
            "open the notes app and show yesterday",
            "မနက်ဖြန် အစည်းအဝေး မှတ်ထားပါ",
            "what is the weather today?",
        ] {
            assert!(is_complete_request(text), "text: {text}");
        }
        for text in [
            "",
            "scroll",
            "open the",
            "book me a flight to",
            "I was thinking and",
            "မနက်ဖြန်",
            "wait…",
        ] {
            assert!(!is_complete_request(text), "text: {text}");
        }
    }

    #[test]
    fn planning_waits_for_stability_except_stop() {
        // Stop: immediate.
        assert!(should_start_planning("stop", 0));
        assert!(should_start_planning("ရပ်ပါ", 0));
        // Complete request: needs MIN_STABLE_MS.
        assert!(!should_start_planning("scroll down", 100));
        assert!(should_start_planning("scroll down", MIN_STABLE_MS));
        // Incomplete: needs the long pause, and no dangling ending.
        assert!(!should_start_planning("a flight to Mandalay tomorrow", 500));
        assert!(should_start_planning(
            "a flight to Mandalay tomorrow",
            LONG_STABLE_MS
        ));
        assert!(!should_start_planning(
            "book me a flight to",
            LONG_STABLE_MS * 4
        ));
        assert!(!should_start_planning("", LONG_STABLE_MS * 4));

        let mut buf = TranscriptBuffer::new();
        buf.push_partial("အောက်ဆင်း");
        assert!(buf.should_start_planning(MIN_STABLE_MS));
        buf.commit_final("အောက်ဆင်း");
        assert!(
            !buf.should_start_planning(MIN_STABLE_MS * 4),
            "no partial, no planning"
        );
    }
}
