//! Small, documented heuristics the planner loop uses between steps.
//! These are deliberately simple and biased toward asking / continuing
//! rather than acting wrongly: a false "done" abandons the user's
//! task, and a false "for me" makes the agent butt into a conversation
//! it was not part of.

use crate::gate::contains_risky_wording;

/// Does this step/screen text mention something consequential
/// (send/delete/pay/…)? Same word list as the safety gate, so the
/// planner and the gate can never disagree about what is risky.
pub fn is_risky(text: &str) -> bool {
    contains_risky_wording(text).is_some()
}

const DONE_MARKERS: &[&str] = &[
    "done",
    "completed",
    "complete",
    "success",
    "successful",
    "successfully",
    "saved",
    "sent",
    "finished",
    "✓",
    "✔",
    "ပြီးပြီ",
    "ပြီးပါပြီ",
    "အောင်မြင်",
    "သိမ်းပြီး",
    "ပို့ပြီး",
];

const NOT_DONE_MARKERS: &[&str] = &[
    "not done",
    "unsaved",
    "not saved",
    "not sent",
    "failed",
    "failure",
    "error",
    "try again",
    "in progress",
    "loading",
    "please wait",
    "မပြီးသေး",
    "အမှား",
    "စောင့်ပါ",
];

const STOP_WORDS: &[&str] = &[
    "the", "a", "an", "to", "and", "then", "please", "open", "click", "tap", "press", "type", "go",
    "on", "in", "of", "for", "with",
];

/// Heuristic: does the screen show that `step_text` finished?
///
/// True only when (a) no failure/loading marker is present, (b) a
/// completion marker is present, and (c) either the marker is strong
/// ("successfully", "ပြီးပါပြီ") or at least one significant word from
/// the step also appears on screen — so a stray "Done" button on an
/// unrelated screen does not end the task.
pub fn looks_done(step_text: &str, screen_text: &str) -> bool {
    let screen = screen_text.to_ascii_lowercase();
    if NOT_DONE_MARKERS.iter().any(|m| screen.contains(m)) {
        return false;
    }
    if !DONE_MARKERS.iter().any(|m| screen.contains(m)) {
        return false;
    }
    // Strong markers stand alone, whichever weaker marker also matched.
    if ["successfully", "ပြီးပါပြီ", "✓", "✔"]
        .iter()
        .any(|m| screen.contains(m))
    {
        return true;
    }
    let step_words: Vec<String> = step_text
        .to_ascii_lowercase()
        .split(|c: char| !c.is_alphanumeric() && (c as u32) < 128)
        .filter(|w| w.len() >= 3 && !STOP_WORDS.contains(w))
        .map(|w| w.to_string())
        .collect();
    if step_words.is_empty() {
        // Burmese or very short step: the marker alone must do.
        return true;
    }
    step_words.iter().any(|w| screen.contains(w.as_str()))
}

/// Heuristic: was this transcript addressed to the agent?
///
/// True when the wake phrase appears as whole words (English) or as a
/// substring (Burmese / mixed), anywhere in the transcript — people
/// say "…okay, Freefall, scroll down" as often as they start with
/// the name. An empty wake phrase matches nothing: with no wake
/// phrase configured, the agent must not assume everything is for it.
pub fn is_for_me(transcript: &str, wake_phrase: &str) -> bool {
    let wake = wake_phrase.trim();
    if wake.is_empty() || transcript.trim().is_empty() {
        return false;
    }
    let heard = transcript.to_ascii_lowercase();
    let wake_lower = wake.to_ascii_lowercase();
    if !wake_lower.is_ascii() {
        return heard.contains(&wake_lower);
    }
    let words: Vec<&str> = heard
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .collect();
    let wake_words: Vec<&str> = wake_lower.split_whitespace().collect();
    if wake_words.is_empty() || wake_words.len() > words.len() {
        return false;
    }
    words
        .windows(wake_words.len())
        .any(|window| window == wake_words.as_slice())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn risky_detection_matches_gate_list() {
        assert!(is_risky("tap Send"));
        assert!(is_risky("ဖျက်ပစ်မလား"));
        assert!(!is_risky("scroll to the sender list"));
        assert!(!is_risky("open Settings"));
    }

    #[test]
    fn looks_done_needs_marker_and_relevance() {
        assert!(looks_done("save the note", "Note saved"));
        assert!(looks_done("send the email", "Message sent successfully"));
        assert!(looks_done("သိမ်းပါ", "သိမ်းပြီး ပြီးပါပြီ"));
        assert!(!looks_done("save the note", "Note editor, unsaved changes"));
        assert!(!looks_done("save the note", "Save failed, try again"));
        assert!(!looks_done("book the flight", "Done")); // unrelated Done button
        assert!(!looks_done("save the note", "Loading… please wait"));
    }

    #[test]
    fn wake_phrase_detection() {
        assert!(is_for_me("Freefall, scroll down", "freefall"));
        assert!(is_for_me("okay freefall scroll down", "Freefall"));
        assert!(is_for_me("မင်္ဂလာပါ ဖရီးဖော အောက်ဆင်း", "ဖရီးဖော"));
        assert!(!is_for_me("the waterfall is loud", "freefall"));
        assert!(!is_for_me("scroll down", ""));
        assert!(!is_for_me("", "freefall"));
    }
}
