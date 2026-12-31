//! Speak policy (Phase 5): what text-to-speech may say aloud.
//!
//! Speech is a broadcast — anyone in earshot hears it — so the rule
//! is narrow on purpose:
//!
//! 1. **Result summaries only.** The one thing TTS may speak is a
//!    short summary of what just happened ("Opened Calculator.",
//!    "ပြီးပါပြီ။"). Screen text, the user's own request, raw planner
//!    output and step detail are shown on screen, never spoken:
//!    they can contain anything the screen or a model produced.
//! 2. **Never secrets.** Passwords, PINs, OTPs, API keys, card
//!    numbers and token-shaped strings are refused outright — not
//!    redacted, not truncated, refused. The same rule the safety
//!    gate applies to `say` actions, applied here to every summary
//!    before a TTS engine sees it.
//! 3. **Short.** At most [`MAX_SPEAK_CHARS`] characters; a longer
//!    summary is cut at a word boundary with an ellipsis, because a
//!    summary that needs a paragraph belongs on screen.
//! 4. **Locale follows the text.** Burmese text is spoken with the
//!    `my-MM` voice, English with `en-US`; text with no letters
//!    (digits, punctuation) follows the UI language preference.
//!
//! This module only judges and cleans text. It contains no TTS
//! engine and makes no sound; engines live in the app surfaces,
//! which must pass every utterance through [`evaluate_speak`]
//! first. Mirrored for humans in `zepa/platform-tts.zp`.

/// Longest utterance TTS may speak, in characters. Longer summaries
/// are truncated at a word boundary (see [`evaluate_speak`]).
pub const MAX_SPEAK_CHARS: usize = 240;

/// Where a candidate utterance came from. Only
/// [`SpeakSource::ResultSummary`] may ever be spoken.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SpeakSource {
    /// A short summary of what just happened, written for the user.
    /// The only speakable source.
    ResultSummary,
    /// Text read off the screen (OCR, accessibility tree, vision
    /// model description). Never spoken: it can contain private
    /// content from any app.
    ScreenText,
    /// The user's own request, typed or transcribed. Never echoed
    /// back aloud.
    UserRequest,
    /// Raw planner/model output before it became steps. Never
    /// spoken; only the result summary of what it did may be.
    PlannerOutput,
    /// Per-step detail (coordinates, typed text, targets). Shown in
    /// the step log, never spoken.
    StepDetail,
}

impl SpeakSource {
    pub fn as_str(&self) -> &'static str {
        match self {
            SpeakSource::ResultSummary => "result-summary",
            SpeakSource::ScreenText => "screen-text",
            SpeakSource::UserRequest => "user-request",
            SpeakSource::PlannerOutput => "planner-output",
            SpeakSource::StepDetail => "step-detail",
        }
    }

    /// The whole allowlist, in one place.
    pub fn may_be_spoken(&self) -> bool {
        matches!(self, SpeakSource::ResultSummary)
    }
}

/// Voice locale for an utterance.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SpeakLocale {
    En,
    Mm,
}

impl SpeakLocale {
    /// BCP-47 tag a TTS engine expects.
    pub fn as_str(&self) -> &'static str {
        match self {
            SpeakLocale::En => "en-US",
            SpeakLocale::Mm => "my-MM",
        }
    }
}

/// True if `text` contains any Myanmar-script character
/// (U+1000–U+109F, which covers Burmese letters, digits and
/// punctuation).
pub fn contains_myanmar(text: &str) -> bool {
    text.chars().any(|c| ('\u{1000}'..='\u{109f}').contains(&c))
}

/// Pick the voice for `text`: Burmese script → `my-MM`, Latin
/// letters → `en-US`, and text with neither (digits/punctuation
/// only) follows the UI preference `prefer_burmese`. Mixed text
/// with any Burmese goes to the Burmese voice, which handles
/// embedded English words better than an English voice handles
/// Burmese script (it would skip or mangle it).
pub fn pick_locale(text: &str, prefer_burmese: bool) -> SpeakLocale {
    if contains_myanmar(text) {
        SpeakLocale::Mm
    } else if text.chars().any(|c| c.is_ascii_alphabetic()) {
        SpeakLocale::En
    } else if prefer_burmese {
        SpeakLocale::Mm
    } else {
        SpeakLocale::En
    }
}

/// Secret-shaped patterns that must never be spoken, mirroring the
/// safety gate's list (`gate.rs`) plus spoken-specific shapes
/// (bearer tokens, `sk-` keys). Matched case-insensitively as
/// substrings; Burmese entries match as substrings too.
const SECRET_PATTERNS: &[&str] = &[
    "password",
    "passcode",
    "otp",
    "pin is",
    "pin:",
    "api key",
    "api_key",
    "apikey",
    "secret",
    "private key",
    "access token",
    "bearer ",
    "sk-",
    "စကားဝှက်",
    "ပင်နံပါတ်",
];

/// Does `text` look like it carries a secret value? Conservative on
/// purpose: a summary that merely *mentions* a password is refused
/// too — TTS can simply stay silent and let the screen explain.
pub fn looks_secret(text: &str) -> bool {
    let lower = text.to_ascii_lowercase();
    if SECRET_PATTERNS.iter().any(|p| lower.contains(p)) {
        return true;
    }
    // 16-digit card number, optionally grouped by spaces/dashes,
    // anywhere in the text (a summary embedding one is refused,
    // not cleaned).
    let mut run_digits = 0usize;
    for c in text.chars() {
        if c.is_ascii_digit() {
            run_digits += 1;
            if run_digits >= 16 {
                return true;
            }
        } else if c != ' ' && c != '-' {
            run_digits = 0;
        }
    }
    // Token-shaped: a long unbroken alphanumeric run (API keys,
    // session ids, hashes). Ordinary summary words are far shorter.
    text.split_whitespace().any(|word| {
        let trimmed = word.trim_matches(|c: char| !c.is_alphanumeric());
        trimmed.len() >= 32 && trimmed.chars().all(|c| c.is_ascii_alphanumeric())
    })
}

/// The verdict for one candidate utterance.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SpeakDecision {
    /// May a TTS engine speak this?
    pub allowed: bool,
    /// The exact text to speak (whitespace collapsed, truncated to
    /// [`MAX_SPEAK_CHARS`]) when allowed; `None` when refused, so a
    /// refused secret cannot leak through a caller that ignores
    /// `allowed`.
    pub text: Option<String>,
    /// Voice to use when allowed.
    pub locale: SpeakLocale,
    /// True when the summary was cut to fit [`MAX_SPEAK_CHARS`].
    pub truncated: bool,
    /// Plain reason, English and Burmese, for logs/UI.
    pub reason_en: &'static str,
    pub reason_mm: &'static str,
}

impl SpeakDecision {
    fn refused(locale: SpeakLocale, en: &'static str, mm: &'static str) -> SpeakDecision {
        SpeakDecision {
            allowed: false,
            text: None,
            locale,
            truncated: false,
            reason_en: en,
            reason_mm: mm,
        }
    }
}

/// Collapse all whitespace (including newlines) to single spaces and
/// drop control characters, so a summary cannot smuggle line breaks
/// or terminal escapes into a TTS engine or a log.
fn clean(text: &str) -> String {
    text.split_whitespace()
        .map(|word| word.chars().filter(|c| !c.is_control()).collect::<String>())
        .filter(|word| !word.is_empty())
        .collect::<Vec<_>>()
        .join(" ")
}

/// Cut `text` to at most [`MAX_SPEAK_CHARS`] characters at a word
/// boundary, ending with an ellipsis. Returns (text, truncated).
/// Burmese has no word spaces, so a spaceless overlong summary is
/// cut on a character boundary instead — never mid-character.
fn truncate(text: &str) -> (String, bool) {
    if text.chars().count() <= MAX_SPEAK_CHARS {
        return (text.to_string(), false);
    }
    // Reserve one character for the ellipsis.
    let budget = MAX_SPEAK_CHARS - 1;
    let mut cut: String = text.chars().take(budget).collect();
    if let Some(space) = cut.rfind(' ') {
        // Only back up to a word boundary if it keeps most of the
        // budget; a summary whose first "word" fills the budget
        // (spaceless Burmese) is cut where it stands.
        if cut[..space].chars().count() >= budget / 2 {
            cut.truncate(space);
        }
    }
    (format!("{}…", cut.trim_end()), true)
}

/// Judge one candidate utterance. `prefer_burmese` is the UI
/// language, used only when the text itself has no script to follow.
///
/// Order: source allowlist first (screen text is refused whatever
/// it says), then emptiness, then secrets, then cleaning +
/// truncation. A refusal never returns the text.
pub fn evaluate_speak(source: SpeakSource, text: &str, prefer_burmese: bool) -> SpeakDecision {
    let locale = pick_locale(text, prefer_burmese);
    if !source.may_be_spoken() {
        return SpeakDecision::refused(
            locale,
            "only a result summary may be spoken; screen text, requests, planner output and step detail stay on screen",
            "ရလဒ် အကျဉ်းချုပ်ကိုသာ အသံထွက် ပြောနိုင်ပါတယ်။ မျက်နှာပြင်စာ၊ တောင်းဆိုမှု၊ planner output နဲ့ အဆင့်အသေးစိတ်ကို မျက်နှာပြင်မှာပဲ ပြပါတယ်။",
        );
    }
    let cleaned = clean(text);
    if cleaned.is_empty() {
        return SpeakDecision::refused(locale, "nothing to speak", "ပြောစရာ မရှိပါ။");
    }
    if looks_secret(&cleaned) {
        return SpeakDecision::refused(
            locale,
            "this looks like it contains a password, code or key, so it will not be spoken",
            "စကားဝှက်၊ code သို့မဟုတ် key ပါဝင်နေပုံရလို့ အသံထွက် မပြောပါ။",
        );
    }
    let (spoken, truncated) = truncate(&cleaned);
    SpeakDecision {
        allowed: true,
        // Locale follows the text actually spoken.
        locale: pick_locale(&spoken, prefer_burmese),
        text: Some(spoken),
        truncated,
        reason_en: if truncated {
            "result summary, shortened to fit the speak limit"
        } else {
            "result summary"
        },
        reason_mm: if truncated {
            "ရလဒ် အကျဉ်းချုပ် (အသံထွက် ကန့်သတ်ချက်အတွင်း တိုအောင် ဖြတ်ထားသည်)"
        } else {
            "ရလဒ် အကျဉ်းချုပ်"
        },
    }
}

/// Convenience: may this be spoken at all?
pub fn may_speak(source: SpeakSource, text: &str) -> bool {
    evaluate_speak(source, text, false).allowed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_result_summaries_may_be_spoken() {
        assert!(may_speak(SpeakSource::ResultSummary, "Opened Calculator."));
        for source in [
            SpeakSource::ScreenText,
            SpeakSource::UserRequest,
            SpeakSource::PlannerOutput,
            SpeakSource::StepDetail,
        ] {
            let d = evaluate_speak(source, "Opened Calculator.", false);
            assert!(!d.allowed, "{source:?} must not be spoken");
            assert_eq!(d.text, None, "{source:?} refusal returns no text");
            assert!(!source.may_be_spoken());
        }
        assert!(SpeakSource::ResultSummary.may_be_spoken());
    }

    #[test]
    fn screen_text_is_refused_whatever_it_says() {
        // Even harmless-looking screen text: the source decides.
        let d = evaluate_speak(SpeakSource::ScreenText, "Welcome back", false);
        assert!(!d.allowed);
        assert!(d.reason_en.contains("only a result summary"));
        assert!(contains_myanmar(d.reason_mm));
    }

    #[test]
    fn secrets_are_never_spoken_even_in_a_summary() {
        for text in [
            "Your password is hunter2",
            "OTP is 123456",
            "The api key was copied",
            "Card 4242 4242 4242 4242 charged",
            "Token sk-abcdefghijklmnopqrstuvwx saved",
            "စကားဝှက် ပြောင်းပြီးပါပြီ",
            "Session abcdefghijklmnopqrstuvwxyz0123456789 started",
        ] {
            let d = evaluate_speak(SpeakSource::ResultSummary, text, false);
            assert!(!d.allowed, "must refuse: {text}");
            assert_eq!(d.text, None, "refusal must not carry the secret");
        }
        // Merely mentioning one is refused too; silence is safe.
        assert!(!may_speak(
            SpeakSource::ResultSummary,
            "Password field is on screen"
        ));
    }

    #[test]
    fn ordinary_summaries_are_allowed_and_cleaned() {
        let d = evaluate_speak(
            SpeakSource::ResultSummary,
            "  Opened   Calculator.\n\tDone.  ",
            false,
        );
        assert!(d.allowed && !d.truncated);
        assert_eq!(d.text.as_deref(), Some("Opened Calculator. Done."));
        assert_eq!(d.locale, SpeakLocale::En);
        assert_eq!(d.locale.as_str(), "en-US");
        // Short numbers (times, counts) are not secrets.
        assert!(may_speak(
            SpeakSource::ResultSummary,
            "Scrolled 3 times, 12 items shown"
        ));
    }

    #[test]
    fn empty_summary_is_refused() {
        for text in ["", "   ", "\n\t"] {
            let d = evaluate_speak(SpeakSource::ResultSummary, text, false);
            assert!(!d.allowed && d.text.is_none());
        }
    }

    #[test]
    fn locale_follows_the_text_then_the_ui() {
        assert_eq!(pick_locale("Done", false), SpeakLocale::En);
        assert_eq!(pick_locale("ပြီးပါပြီ", false), SpeakLocale::Mm);
        assert_eq!(pick_locale("ပြီးပါပြီ", true), SpeakLocale::Mm);
        // Mixed: any Burmese wins, English voice would mangle it.
        assert_eq!(pick_locale("Calculator ဖွင့်ပြီးပါပြီ", false), SpeakLocale::Mm);
        // No script to follow: UI preference decides.
        assert_eq!(pick_locale("42", true), SpeakLocale::Mm);
        assert_eq!(pick_locale("42", false), SpeakLocale::En);
        assert_eq!(SpeakLocale::Mm.as_str(), "my-MM");

        let d = evaluate_speak(SpeakSource::ResultSummary, "ပြီးပါပြီ။", false);
        assert!(d.allowed);
        assert_eq!(d.locale, SpeakLocale::Mm);
    }

    #[test]
    fn long_summaries_are_truncated_at_a_word_boundary() {
        let long = "word ".repeat(100); // 500 chars
        let d = evaluate_speak(SpeakSource::ResultSummary, &long, false);
        assert!(d.allowed && d.truncated);
        let spoken = d.text.expect("allowed text");
        assert!(spoken.chars().count() <= MAX_SPEAK_CHARS);
        assert!(spoken.ends_with('…'));
        assert!(!spoken.contains("  "), "no double spaces");
        // Exactly at the limit is not truncated. (Words, not one
        // 240-char run — that is token-shaped and refused above.)
        let exact = "done ".repeat(MAX_SPEAK_CHARS / 5);
        let d = evaluate_speak(SpeakSource::ResultSummary, &exact, false);
        assert!(d.allowed && !d.truncated);
    }

    #[test]
    fn spaceless_burmese_truncates_on_a_character_boundary() {
        let long = "က".repeat(MAX_SPEAK_CHARS + 50);
        let d = evaluate_speak(SpeakSource::ResultSummary, &long, true);
        assert!(d.allowed && d.truncated);
        let spoken = d.text.expect("allowed text");
        assert_eq!(spoken.chars().count(), MAX_SPEAK_CHARS);
        assert!(spoken.ends_with('…'));
        assert_eq!(d.locale, SpeakLocale::Mm);
    }

    #[test]
    fn secret_check_runs_before_truncation() {
        // A secret past the truncation point still refuses the whole
        // utterance; truncation must never be the thing that "hides"
        // it, and the refusal carries no text at all.
        let text = format!("{} password is hunter2", "done ".repeat(80));
        let d = evaluate_speak(SpeakSource::ResultSummary, &text, false);
        assert!(!d.allowed && d.text.is_none());
    }
}
