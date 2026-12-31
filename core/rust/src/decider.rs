//! Small, documented heuristics the planner loop uses between steps,
//! plus (Phase 3) the structured decider: a four-way verdict a
//! planner model can return as strict JSON, a heuristic that
//! produces the same verdict without a model, and the combine rule
//! that a decision can never downgrade the safety gate.
//! These are deliberately simple and biased toward asking / continuing
//! rather than acting wrongly: a false "done" abandons the user's
//! task, and a false "for me" makes the agent butt into a conversation
//! it was not part of.

use crate::action::Action;
use crate::gate::{classify, contains_risky_wording, GateDecision, Risk};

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

/// Structured decider verdict (Phase 3). One of four answers to
/// "what about this step, on this screen, right now?":
///
/// - `ForMe` — addressed to the agent / proceed with the step.
/// - `Done` — the step already finished; do not repeat it.
/// - `Risky` — consequential or secret-adjacent; confirm or refuse.
/// - `Stale` — the screen moved on; re-observe before acting.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DecisionVerdict {
    ForMe,
    Done,
    Risky,
    Stale,
}

impl DecisionVerdict {
    /// Canonical wire name, as used in the JSON form.
    pub fn as_str(&self) -> &'static str {
        match self {
            DecisionVerdict::ForMe => "for_me",
            DecisionVerdict::Done => "done",
            DecisionVerdict::Risky => "risky",
            DecisionVerdict::Stale => "stale",
        }
    }

    pub fn label_en(&self) -> &'static str {
        match self {
            DecisionVerdict::ForMe => "For me — proceed",
            DecisionVerdict::Done => "Already done",
            DecisionVerdict::Risky => "Risky — ask first",
            DecisionVerdict::Stale => "Screen changed — look again",
        }
    }

    pub fn label_mm(&self) -> &'static str {
        match self {
            DecisionVerdict::ForMe => "ကျွန်တော့်အတွက် — ဆက်လုပ်ပါ",
            DecisionVerdict::Done => "ပြီးသွားပြီ",
            DecisionVerdict::Risky => "အန္တရာယ်ရှိနိုင် — အရင် မေးပါ",
            DecisionVerdict::Stale => "မျက်နှာပြင် ပြောင်းသွားပြီ — ပြန်ကြည့်ပါ",
        }
    }

    /// Parse the canonical wire name. Strict on purpose: a planner
    /// that invents `"maybe"` has not decided anything.
    pub fn parse(text: &str) -> Option<DecisionVerdict> {
        match text {
            "for_me" => Some(DecisionVerdict::ForMe),
            "done" => Some(DecisionVerdict::Done),
            "risky" => Some(DecisionVerdict::Risky),
            "stale" => Some(DecisionVerdict::Stale),
            _ => None,
        }
    }
}

/// A verdict with its reason (planner-supplied, or heuristic-made).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Decision {
    pub verdict: DecisionVerdict,
    pub reason: String,
}

impl Decision {
    pub fn new(verdict: DecisionVerdict, reason: impl Into<String>) -> Decision {
        Decision {
            verdict,
            reason: reason.into(),
        }
    }
}

/// Why planner JSON was rejected, EN + MM.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DecisionParseError {
    pub reason_en: String,
    pub reason_mm: String,
}

impl DecisionParseError {
    fn new(en: impl Into<String>) -> DecisionParseError {
        DecisionParseError {
            reason_en: en.into(),
            reason_mm: "planner ရဲ့ အဖြေပုံစံ မမှန်ပါ၊ လက်မခံပါ".to_string(),
        }
    }
}

/// Longest accepted decision reason (characters).
pub const MAX_DECISION_REASON_CHARS: usize = 500;

/// Parse a planner's structured decision:
///
/// ```json
/// {"verdict": "risky", "reason": "the button says Send"}
/// ```
///
/// Strict, std-only mini parser. A surrounding ```` ```json ```` (or
/// bare ```` ``` ````) fence is stripped, because models love fences;
/// everything else is exact: one JSON object, exactly the keys
/// `verdict` and `reason` (either order, no duplicates, no extras,
/// none missing), both string values, verdict one of the four
/// canonical names, reason non-empty and within the cap, no trailing
/// commas or trailing content. Anything else is rejected whole —
/// a half-parsed decision must never steer an executor.
pub fn parse_decision_json(text: &str) -> Result<Decision, DecisionParseError> {
    let body = strip_code_fence(text.trim())?;
    let mut parser = JsonParser::new(body);
    parser.skip_ws();
    parser.expect('{')?;
    let mut verdict: Option<String> = None;
    let mut reason: Option<String> = None;
    loop {
        parser.skip_ws();
        // Empty object falls through to the missing-key error below.
        if parser.peek() == Some('}') {
            parser.bump();
            break;
        }
        let key = parser.parse_string()?;
        parser.skip_ws();
        parser.expect(':')?;
        parser.skip_ws();
        // Both values must be strings; numbers/objects/arrays/null
        // are rejected here, not coerced.
        if parser.peek() != Some('"') {
            return Err(DecisionParseError::new(format!(
                "value for {key:?} must be a string"
            )));
        }
        let value = parser.parse_string()?;
        let slot = match key.as_str() {
            "verdict" => &mut verdict,
            "reason" => &mut reason,
            other => {
                return Err(DecisionParseError::new(format!(
                    "unexpected key {other:?}; only \"verdict\" and \"reason\" are allowed"
                )))
            }
        };
        if slot.is_some() {
            return Err(DecisionParseError::new(format!("duplicate key {key:?}")));
        }
        *slot = Some(value);
        parser.skip_ws();
        match parser.bump() {
            Some(',') => {
                parser.skip_ws();
                if parser.peek() == Some('}') {
                    return Err(DecisionParseError::new("trailing comma in object"));
                }
            }
            Some('}') => break,
            other => {
                return Err(DecisionParseError::new(format!(
                    "expected ',' or '}}' in object, found {other:?}"
                )))
            }
        }
    }
    parser.skip_ws();
    if parser.peek().is_some() {
        return Err(DecisionParseError::new(
            "extra content after the decision object",
        ));
    }
    let verdict_text = verdict.ok_or_else(|| DecisionParseError::new("missing \"verdict\""))?;
    let reason = reason.ok_or_else(|| DecisionParseError::new("missing \"reason\""))?;
    let verdict = DecisionVerdict::parse(&verdict_text).ok_or_else(|| {
        DecisionParseError::new(format!(
            "unknown verdict {verdict_text:?}; expected for_me, done, risky or stale"
        ))
    })?;
    let reason = reason.trim().to_string();
    if reason.is_empty() {
        return Err(DecisionParseError::new("reason cannot be empty"));
    }
    if reason.chars().count() > MAX_DECISION_REASON_CHARS {
        return Err(DecisionParseError::new(format!(
            "reason is too long (over {MAX_DECISION_REASON_CHARS} characters)"
        )));
    }
    Ok(Decision { verdict, reason })
}

/// Strip one surrounding ``` / ```json fence. An opening fence
/// without its closing fence is an error, not a guess.
fn strip_code_fence(text: &str) -> Result<&str, DecisionParseError> {
    let Some(rest) = text.strip_prefix("```") else {
        return Ok(text);
    };
    let rest = rest.strip_prefix("json").unwrap_or(rest);
    // The fence line must end there: ```jsonx is not a fence we know.
    let Some(body) = rest
        .strip_prefix('\n')
        .or_else(|| rest.strip_prefix("\r\n"))
    else {
        return Err(DecisionParseError::new("malformed code fence"));
    };
    let body = body.trim_end();
    let Some(body) = body.strip_suffix("```") else {
        return Err(DecisionParseError::new("unclosed code fence"));
    };
    Ok(body.trim())
}

/// Minimal JSON string/object scanner: just enough for the decision
/// shape, with real string-escape handling (including `\uXXXX`
/// surrogate pairs) and rejection of unescaped control characters.
struct JsonParser<'a> {
    chars: std::iter::Peekable<std::str::Chars<'a>>,
}

impl<'a> JsonParser<'a> {
    fn new(text: &'a str) -> JsonParser<'a> {
        JsonParser {
            chars: text.chars().peekable(),
        }
    }

    fn peek(&mut self) -> Option<char> {
        self.chars.peek().copied()
    }

    fn bump(&mut self) -> Option<char> {
        self.chars.next()
    }

    fn skip_ws(&mut self) {
        while matches!(self.peek(), Some(' ' | '\t' | '\n' | '\r')) {
            self.bump();
        }
    }

    fn expect(&mut self, wanted: char) -> Result<(), DecisionParseError> {
        match self.bump() {
            Some(found) if found == wanted => Ok(()),
            other => Err(DecisionParseError::new(format!(
                "expected {wanted:?}, found {other:?}"
            ))),
        }
    }

    fn parse_string(&mut self) -> Result<String, DecisionParseError> {
        self.expect('"')?;
        let mut out = String::new();
        loop {
            match self.bump() {
                None => return Err(DecisionParseError::new("unterminated string")),
                Some('"') => return Ok(out),
                Some('\\') => out.push(self.parse_escape()?),
                Some(c) if (c as u32) < 0x20 => {
                    return Err(DecisionParseError::new(
                        "unescaped control character in string",
                    ))
                }
                Some(c) => out.push(c),
            }
        }
    }

    fn parse_escape(&mut self) -> Result<char, DecisionParseError> {
        match self.bump() {
            Some('"') => Ok('"'),
            Some('\\') => Ok('\\'),
            Some('/') => Ok('/'),
            Some('b') => Ok('\u{0008}'),
            Some('f') => Ok('\u{000C}'),
            Some('n') => Ok('\n'),
            Some('r') => Ok('\r'),
            Some('t') => Ok('\t'),
            Some('u') => {
                let first = self.parse_hex4()?;
                if (0xD800..0xDC00).contains(&first) {
                    // High surrogate: a \uDC00..\uDFFF must follow.
                    if self.bump() != Some('\\') || self.bump() != Some('u') {
                        return Err(DecisionParseError::new("lone surrogate in string"));
                    }
                    let second = self.parse_hex4()?;
                    if !(0xDC00..0xE000).contains(&second) {
                        return Err(DecisionParseError::new("lone surrogate in string"));
                    }
                    let code = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00);
                    char::from_u32(code)
                        .ok_or_else(|| DecisionParseError::new("invalid unicode escape"))
                } else if (0xDC00..0xE000).contains(&first) {
                    Err(DecisionParseError::new("lone surrogate in string"))
                } else {
                    char::from_u32(first)
                        .ok_or_else(|| DecisionParseError::new("invalid unicode escape"))
                }
            }
            other => Err(DecisionParseError::new(format!(
                "invalid string escape {other:?}"
            ))),
        }
    }

    fn parse_hex4(&mut self) -> Result<u32, DecisionParseError> {
        let mut value: u32 = 0;
        for _ in 0..4 {
            let digit = self
                .bump()
                .and_then(|c| c.to_digit(16))
                .ok_or_else(|| DecisionParseError::new("invalid \\u escape"))?;
            value = value * 16 + digit;
        }
        Ok(value)
    }
}

const STALE_MARKERS: &[&str] = &[
    "stale",
    "screen changed",
    "no longer visible",
    "not visible",
    "element not found",
    "target missing",
    "target not found",
    "outdated",
    "expired",
    "changed since",
    "မျက်နှာပြင် ပြောင်းသွား",
    "မတွေ့တော့",
    "ဟောင်းသွား",
    "သက်တမ်းကုန်",
];

/// Heuristic structured decision without a planner model, mirroring
/// the gate's wording so the two can never disagree about "risky".
/// `context` is what the planner saw (target label, dialog text,
/// screen text, step description).
///
/// Order: a gate **refusal** is `Risky` first (secrets and
/// off-screen targets are never "done" or "stale"); then stale
/// wording (re-observe before anything); then done wording (do not
/// repeat a finished step); then gate confirmation / risky wording
/// on a consequential action; otherwise `ForMe` (proceed).
pub fn heuristic_decide(action: &Action, context: &str) -> Decision {
    let gate = classify(action, context, None);
    if gate.risk == Risk::Refuse {
        return Decision::new(
            DecisionVerdict::Risky,
            format!("safety gate refuses: {}", gate.reason_en),
        );
    }
    let lower = context.to_ascii_lowercase();
    if let Some(marker) = STALE_MARKERS.iter().find(|m| lower.contains(*m)) {
        return Decision::new(
            DecisionVerdict::Stale,
            format!("the screen looks stale (\"{marker}\"); look again before acting"),
        );
    }
    let step_text = match action {
        Action::Type { text } => text.as_str(),
        Action::Press { keys } => keys.as_str(),
        Action::OpenApp { name } => name.as_str(),
        Action::Say { text } => text.as_str(),
        _ => action.verb(),
    };
    if looks_done(step_text, context) {
        return Decision::new(
            DecisionVerdict::Done,
            "the screen shows this step already finished",
        );
    }
    if gate.risk == Risk::Confirm {
        return Decision::new(
            DecisionVerdict::Risky,
            format!("safety gate asks first: {}", gate.reason_en),
        );
    }
    Decision::new(
        DecisionVerdict::ForMe,
        "no done, risky or stale signal; proceed",
    )
}

/// A decision combined with the safety gate. The gate is the floor:
/// combining can raise the effective risk, never lower it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CombinedDecision {
    pub verdict: DecisionVerdict,
    /// Effective risk: the stricter of gate and decision.
    pub risk: Risk,
    pub reason_en: String,
    pub reason_mm: String,
}

impl CombinedDecision {
    /// May an executor proceed right now, without asking? Only a
    /// `ForMe` verdict at `Safe` risk. Done/stale never proceed
    /// (nothing to do / look again), confirm waits for the user,
    /// refuse never proceeds.
    pub fn may_proceed_without_confirmation(&self) -> bool {
        self.verdict == DecisionVerdict::ForMe && self.risk == Risk::Safe
    }
}

/// Combine a (planner or heuristic) decision with the gate verdict
/// for the same action. **A decision never downgrades a gate
/// refusal**: `for_me`/`done`/`stale` against `REFUSE` becomes
/// `Risky`/`Refuse`. A gate `CONFIRM` likewise survives any
/// decision, and a `Risky` decision raises a `Safe` gate to
/// `Confirm` — the stricter voice always wins.
pub fn combine_with_gate(decision: &Decision, gate: &GateDecision) -> CombinedDecision {
    if gate.risk == Risk::Refuse {
        return CombinedDecision {
            verdict: DecisionVerdict::Risky,
            risk: Risk::Refuse,
            reason_en: format!(
                "safety gate refuses ({}); decision \"{}\" cannot override it",
                gate.reason_en,
                decision.verdict.as_str()
            ),
            reason_mm: gate.reason_mm.clone(),
        };
    }
    let decision_risk = match decision.verdict {
        DecisionVerdict::Risky => Risk::Confirm,
        _ => Risk::Safe,
    };
    let risk = match (gate.risk, decision_risk) {
        (Risk::Confirm, _) | (_, Risk::Confirm) => Risk::Confirm,
        _ => Risk::Safe,
    };
    let (reason_en, reason_mm) = if gate.risk == Risk::Confirm {
        (
            format!(
                "safety gate asks first ({}); decision: {}",
                gate.reason_en, decision.reason
            ),
            gate.reason_mm.clone(),
        )
    } else {
        (
            decision.reason.clone(),
            decision.verdict.label_mm().to_string(),
        )
    };
    CombinedDecision {
        verdict: decision.verdict,
        risk,
        reason_en,
        reason_mm,
    }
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

#[cfg(test)]
mod structured_tests {
    use super::*;
    use crate::gate::ScreenBounds;

    #[test]
    fn parse_decision_json_accepts_strict_shape() {
        let d = parse_decision_json(r#"{"verdict": "risky", "reason": "the button says Send"}"#)
            .unwrap();
        assert_eq!(d.verdict, DecisionVerdict::Risky);
        assert_eq!(d.reason, "the button says Send");
        // Either key order, extra whitespace, Burmese reason.
        let d = parse_decision_json(" { \"reason\" : \"ပြီးသွားပြီ\" , \"verdict\" : \"done\" } ")
            .unwrap();
        assert_eq!(d.verdict, DecisionVerdict::Done);
        for name in ["for_me", "done", "risky", "stale"] {
            let d =
                parse_decision_json(&format!(r#"{{"verdict":"{name}","reason":"ok"}}"#)).unwrap();
            assert_eq!(d.verdict.as_str(), name);
        }
    }

    #[test]
    fn parse_decision_json_strips_fences_and_escapes() {
        let fenced = "```json\n{\"verdict\": \"stale\", \"reason\": \"screen moved\"}\n```";
        assert_eq!(
            parse_decision_json(fenced).unwrap().verdict,
            DecisionVerdict::Stale
        );
        let bare = "```\n{\"verdict\": \"for_me\", \"reason\": \"go\"}\n```";
        assert_eq!(
            parse_decision_json(bare).unwrap().verdict,
            DecisionVerdict::ForMe
        );
        // Escapes: quote, newline, \u Burmese, surrogate pair.
        let d = parse_decision_json(
            r#"{"verdict":"done","reason":"say \"hi\"\n\u1019\u1019 \ud83d\ude00"}"#,
        )
        .unwrap();
        assert!(d.reason.contains("\"hi\""), "{:?}", d.reason);
        assert!(d.reason.contains('မ'), "{:?}", d.reason);
        assert!(d.reason.contains('😀'), "{:?}", d.reason);
    }

    #[test]
    fn parse_decision_json_rejects_everything_else() {
        for bad in [
            "",
            "not json",
            "{}",
            r#"{"verdict": "done"}"#,
            r#"{"reason": "ok"}"#,
            r#"{"verdict": "done", "reason": "ok", "extra": "x"}"#,
            r#"{"verdict": "done", "verdict": "risky", "reason": "ok"}"#,
            r#"{"verdict": "maybe", "reason": "ok"}"#,
            r#"{"verdict": "Done", "reason": "ok"}"#,
            r#"{"verdict": "done", "reason": ""}"#,
            r#"{"verdict": "done", "reason": 42}"#,
            r#"{"verdict": true, "reason": "ok"}"#,
            r#"{"verdict": "done", "reason": "ok",}"#,
            r#"{"verdict": "done", "reason": "ok"} trailing"#,
            r#"{"verdict": "done" "reason": "ok"}"#,
            r#"{verdict: "done", "reason": "ok"}"#,
            r#"[{"verdict": "done", "reason": "ok"}]"#,
            "```json\n{\"verdict\": \"done\", \"reason\": \"ok\"}",
            "```python\n{\"verdict\": \"done\", \"reason\": \"ok\"}\n```",
        ] {
            let err = parse_decision_json(bad).unwrap_err();
            assert!(
                !err.reason_en.is_empty() && !err.reason_mm.is_empty(),
                "{bad:?}"
            );
        }
        let long = format!(
            r#"{{"verdict":"done","reason":"{}"}}"#,
            "a".repeat(MAX_DECISION_REASON_CHARS + 1)
        );
        assert!(parse_decision_json(&long).is_err());
    }

    #[test]
    fn heuristic_decide_mirrors_gate_wording() {
        let click = Action::Click { x: 100, y: 100 };
        // Risky wording EN + MM, same list as the gate.
        assert_eq!(
            heuristic_decide(&click, "Send button").verdict,
            DecisionVerdict::Risky
        );
        assert_eq!(
            heuristic_decide(&click, "ဖျက်ပစ်ရန်").verdict,
            DecisionVerdict::Risky
        );
        assert_eq!(
            heuristic_decide(&Action::Screenshot, "Settings").verdict,
            DecisionVerdict::Risky
        );
        // Scrolling past a Send button is not sending (gate agrees).
        assert_eq!(
            heuristic_decide(&Action::Scroll { dx: 0, dy: 5 }, "Send button below").verdict,
            DecisionVerdict::ForMe
        );
        // Done / stale wording EN + MM.
        assert_eq!(
            heuristic_decide(&click, "Saved successfully").verdict,
            DecisionVerdict::Done
        );
        assert_eq!(
            heuristic_decide(&click, "သိမ်းပြီး ပြီးပါပြီ").verdict,
            DecisionVerdict::Done
        );
        assert_eq!(
            heuristic_decide(&click, "element not found").verdict,
            DecisionVerdict::Stale
        );
        assert_eq!(
            heuristic_decide(&click, "မျက်နှာပြင် ပြောင်းသွားပြီ").verdict,
            DecisionVerdict::Stale
        );
        // Ordinary step proceeds; password refusal outranks done.
        assert_eq!(
            heuristic_decide(&click, "Settings").verdict,
            DecisionVerdict::ForMe
        );
        let secret = Action::Type {
            text: "hunter2".into(),
        };
        assert_eq!(
            heuristic_decide(&secret, "Password field, saved successfully").verdict,
            DecisionVerdict::Risky
        );
    }

    #[test]
    fn decision_never_downgrades_gate_refusal() {
        let bounds = Some(ScreenBounds::new(1920, 1080));
        let secret = Action::Type {
            text: "123456".into(),
        };
        let gate = classify(&secret, "Enter PIN field", bounds);
        assert_eq!(gate.risk, Risk::Refuse);
        for verdict in [
            DecisionVerdict::ForMe,
            DecisionVerdict::Done,
            DecisionVerdict::Risky,
            DecisionVerdict::Stale,
        ] {
            let combined = combine_with_gate(&Decision::new(verdict, "planner says go"), &gate);
            assert_eq!(combined.verdict, DecisionVerdict::Risky, "{verdict:?}");
            assert_eq!(combined.risk, Risk::Refuse, "{verdict:?}");
            assert!(!combined.may_proceed_without_confirmation());
            assert!(!combined.reason_mm.is_empty());
        }
        // Confirm survives a cheerful decision; risky raises safe.
        let click = Action::Click { x: 1, y: 2 };
        let confirm_gate = classify(&click, "Pay now", bounds);
        let combined = combine_with_gate(
            &Decision::new(DecisionVerdict::ForMe, "looks fine"),
            &confirm_gate,
        );
        assert_eq!(combined.risk, Risk::Confirm);
        assert!(!combined.may_proceed_without_confirmation());
        let safe_gate = classify(&click, "Settings", bounds);
        let combined = combine_with_gate(
            &Decision::new(DecisionVerdict::Risky, "planner is nervous"),
            &safe_gate,
        );
        assert_eq!(combined.risk, Risk::Confirm);
        assert!(!combined.may_proceed_without_confirmation());
        // Only for_me + safe proceeds; done/stale never do.
        let combined = combine_with_gate(&Decision::new(DecisionVerdict::ForMe, "go"), &safe_gate);
        assert!(combined.may_proceed_without_confirmation());
        for verdict in [DecisionVerdict::Done, DecisionVerdict::Stale] {
            let combined = combine_with_gate(&Decision::new(verdict, "wait"), &safe_gate);
            assert!(!combined.may_proceed_without_confirmation(), "{verdict:?}");
        }
    }

    #[test]
    fn verdict_labels_bilingual() {
        for verdict in [
            DecisionVerdict::ForMe,
            DecisionVerdict::Done,
            DecisionVerdict::Risky,
            DecisionVerdict::Stale,
        ] {
            assert!(!verdict.label_en().is_empty());
            assert!(!verdict.label_mm().is_empty());
            assert_eq!(DecisionVerdict::parse(verdict.as_str()), Some(verdict));
        }
        assert_eq!(DecisionVerdict::parse("maybe"), None);
    }
}
