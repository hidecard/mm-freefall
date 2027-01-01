//! History policy + ring (Phase 8): opt-in, redacted, capped.
//!
//! History exists so a person can see and re-use what they asked —
//! and only because they asked for it to be kept. The policy is
//! the feature:
//!
//! 1. **Off by default.** Nothing is recorded unless the caller
//!    explicitly opts in (the Go brain: `"save_history": true` on a
//!    plan/execute request, or a direct `POST /v1/history`). This
//!    module has no auto-record path at all; [`HistoryLog::push`]
//!    is only called by an opt-in caller.
//! 2. **Memory only.** Entries live in this process; there is no
//!    file, database or network write here or in the brain.
//! 3. **Redacted before storage.** Secret-shaped values —
//!    password/PIN/OTP assignments, bearer and `sk-` tokens, long
//!    token runs, card-length digit runs, e-mail addresses — are
//!    replaced with `[redacted]` and counted, so the stored text
//!    can be shown and exported without carrying the secret.
//! 4. **Capped.** At most [`HISTORY_CAP`] entries, each text at
//!    most [`MAX_HISTORY_CHARS`] characters; older entries fall
//!    off the front.
//!
//! Pure text rules, std only. The same rules run in the Go brain
//! (`history.go`) and are mirrored for humans in
//! `zepa/history-packs.zp`; keep them in sync.

use std::collections::VecDeque;

/// Maximum entries kept; pushing past it evicts the oldest.
pub const HISTORY_CAP: usize = 20;

/// Longest stored (redacted) text, in characters.
pub const MAX_HISTORY_CHARS: usize = 500;

/// Longest input accepted for one entry before redaction.
pub const MAX_HISTORY_INPUT_CHARS: usize = 4000;

/// History is never saved unless the user opted in. A constant, so
/// every surface states the same default.
pub const HISTORY_DEFAULT_SAVED: bool = false;

/// How an entry got here.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HistoryKind {
    Plan,
    Execute,
    Manual,
}

impl HistoryKind {
    pub fn as_str(&self) -> &'static str {
        match self {
            HistoryKind::Plan => "plan",
            HistoryKind::Execute => "execute",
            HistoryKind::Manual => "manual",
        }
    }

    pub fn label_en(&self) -> &'static str {
        match self {
            HistoryKind::Plan => "Plan",
            HistoryKind::Execute => "Execute",
            HistoryKind::Manual => "Manual",
        }
    }

    pub fn label_mm(&self) -> &'static str {
        match self {
            HistoryKind::Plan => "အစီအစဉ်",
            HistoryKind::Execute => "လုပ်ဆောင်မှု",
            HistoryKind::Manual => "ကိုယ်တိုင် ထည့်",
        }
    }

    /// Parse the wire name; unknown kinds are refused, never guessed.
    pub fn parse(name: &str) -> Option<HistoryKind> {
        match name {
            "plan" => Some(HistoryKind::Plan),
            "execute" => Some(HistoryKind::Execute),
            "manual" => Some(HistoryKind::Manual),
            _ => None,
        }
    }
}

/// The result of redacting one text for storage.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Redaction {
    /// The text as stored: whitespace collapsed, secrets replaced,
    /// capped at [`MAX_HISTORY_CHARS`] characters.
    pub text: String,
    /// How many secret-shaped values were replaced.
    pub redactions: usize,
    /// True when the text was cut to fit the cap.
    pub truncated: bool,
}

/// Labels whose following value is secret: "password hunter2",
/// "password: hunter2", "password is hunter2", "bearer <token>".
const SECRET_LABELS: &[&str] = &[
    "password",
    "passcode",
    "pin",
    "otp",
    "bearer",
    "secret",
    "token",
    "စကားဝှက်",
    "ပင်နံပါတ်",
];

/// Collapse whitespace, replace secret-shaped values with
/// `[redacted]`, and cap at [`MAX_HISTORY_CHARS`] characters.
/// Mirrors `RedactHistoryText` in the Go brain.
pub fn redact_history_text(text: &str) -> Redaction {
    let mut fields: Vec<String> = text
        .split(|c: char| c.is_whitespace() || c.is_control())
        .filter(|f| !f.is_empty())
        .map(|f| f.to_string())
        .collect();
    let mut redactions = 0usize;
    let mut redact_next = false;
    for field in fields.iter_mut() {
        let lower = field.to_lowercase();
        let trimmed = lower.trim_matches(|c| c == ':' || c == '=');
        if redact_next && trimmed != "is" && trimmed != "=" && trimmed != ":" {
            *field = "[redacted]".to_string();
            redactions += 1;
            redact_next = false;
        } else if SECRET_LABELS.contains(&trimmed) {
            redact_next = true;
        } else if let Some(idx) = secret_assignment_index(field) {
            let label = field[..=idx].to_string();
            *field = format!("{label}[redacted]");
            redactions += 1;
        } else if looks_secret_token(field) {
            *field = "[redacted]".to_string();
            redactions += 1;
        }
    }
    let joined = fields.join(" ");
    if joined.chars().count() > MAX_HISTORY_CHARS {
        let cut: String = joined.chars().take(MAX_HISTORY_CHARS).collect();
        Redaction {
            text: format!("{cut}…"),
            redactions,
            truncated: true,
        }
    } else {
        Redaction {
            text: joined,
            redactions,
            truncated: false,
        }
    }
}

/// Byte index of the `=`/`:` in "label=value" when the label names
/// a secret (password, api_key, access-token, …).
fn secret_assignment_index(field: &str) -> Option<usize> {
    let idx = field.find(['=', ':'])?;
    if idx == 0 || idx == field.len() - 1 {
        return None;
    }
    let label = field[..idx].to_lowercase();
    const WORDS: &[&str] = &[
        "password",
        "passcode",
        "pin",
        "otp",
        "secret",
        "token",
        "api_key",
        "api-key",
        "apikey",
        "private_key",
        "private-key",
    ];
    if WORDS.iter().any(|w| {
        label == *w || label.ends_with(&format!("_{w}")) || label.ends_with(&format!("-{w}"))
    }) {
        Some(idx)
    } else {
        None
    }
}

/// One token that carries a secret by shape alone: an `sk-` key,
/// an e-mail address, a card-length digit run, or a long unbroken
/// alphanumeric run (keys, session ids).
fn looks_secret_token(field: &str) -> bool {
    let lower = field.to_lowercase();
    if lower.starts_with("sk-") && field.len() > 8 {
        return true;
    }
    if field.contains('@') && field.contains('.') {
        return true;
    }
    let mut digits = 0usize;
    let mut pure = true;
    for c in field.chars() {
        match c {
            '0'..='9' => digits += 1,
            '-' | ' ' => {}
            _ => {
                pure = false;
                break;
            }
        }
    }
    if pure && digits >= 13 {
        return true;
    }
    let trimmed = field.trim_matches(|c: char| ".,;:!?()[]{}\"'".contains(c));
    trimmed.len() >= 32
        && trimmed
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
}

/// One stored entry. `text` is already redacted and capped; the
/// original is never kept. `seq` increases for the life of the log
/// so an evicted entry is visibly gone, not renumbered.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HistoryEntry {
    pub seq: u64,
    pub kind: HistoryKind,
    pub text: String,
    pub source: String,
    pub mode: String,
    pub actions: usize,
    pub outcome: String,
    pub redactions: usize,
    pub truncated: bool,
}

fn cap_field(value: &str) -> String {
    let collapsed = value.split_whitespace().collect::<Vec<_>>().join(" ");
    collapsed.chars().take(64).collect()
}

/// Ring log of the most recent [`HISTORY_CAP`] opt-in entries,
/// oldest first. In memory only; dropping it deletes the history.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct HistoryLog {
    entries: VecDeque<HistoryEntry>,
    next_seq: u64,
}

impl HistoryLog {
    pub fn new() -> HistoryLog {
        HistoryLog {
            entries: VecDeque::new(),
            next_seq: 1,
        }
    }

    /// Record one opted-in entry: validate, redact, cap, evict the
    /// oldest past [`HISTORY_CAP`]. Returns the stored entry, or a
    /// plain refusal reason (empty / over-long input). Callers
    /// must only call this after an explicit opt-in — see the
    /// module policy.
    pub fn push(
        &mut self,
        kind: HistoryKind,
        text: &str,
        source: &str,
        mode: &str,
        actions: usize,
        outcome: &str,
    ) -> Result<HistoryEntry, &'static str> {
        let text = text.trim();
        if text.is_empty() || text.chars().count() > MAX_HISTORY_INPUT_CHARS {
            return Err("text is required and must be under 4000 characters");
        }
        let redaction = redact_history_text(text);
        let entry = HistoryEntry {
            seq: self.next_seq,
            kind,
            text: redaction.text,
            source: cap_field(source),
            mode: cap_field(mode),
            actions,
            outcome: cap_field(outcome),
            redactions: redaction.redactions,
            truncated: redaction.truncated,
        };
        self.next_seq += 1;
        if self.entries.len() >= HISTORY_CAP {
            self.entries.pop_front();
        }
        self.entries.push_back(entry.clone());
        Ok(entry)
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// Delete every entry; returns how many were removed.
    pub fn clear(&mut self) -> usize {
        let n = self.entries.len();
        self.entries.clear();
        n
    }

    /// Kept entries, oldest first.
    pub fn entries(&self) -> impl Iterator<Item = &HistoryEntry> {
        self.entries.iter()
    }

    /// Most recent entry, if any.
    pub fn latest(&self) -> Option<&HistoryEntry> {
        self.entries.back()
    }

    /// Plain-text export: one line per entry, already redacted, so
    /// it is safe to paste into a bug report or chat.
    pub fn export_text(&self) -> String {
        if self.entries.is_empty() {
            return "history: no entries (opt-in only, memory only)".to_string();
        }
        let mut out = format!(
            "history: {} entr{} (opt-in only, memory only, redacted, cap {})\n",
            self.entries.len(),
            if self.entries.len() == 1 { "y" } else { "ies" },
            HISTORY_CAP
        );
        for e in &self.entries {
            out.push_str(&format!(
                "#{} [{}] {} (source {}, mode {}, actions {}, outcome {}, redactions {})\n",
                e.seq,
                e.kind.as_str(),
                e.text,
                empty_dash(&e.source),
                empty_dash(&e.mode),
                e.actions,
                empty_dash(&e.outcome),
                e.redactions
            ));
        }
        out.trim_end().to_string()
    }

    /// JSON export with the same field names the Go brain serves
    /// from `GET /v1/history`, hand-escaped (std only, no serde).
    pub fn export_json(&self) -> String {
        let mut out = String::from("{\"entries\":[");
        for (i, e) in self.entries.iter().enumerate() {
            if i > 0 {
                out.push(',');
            }
            out.push_str(&format!(
                "{{\"id\":{},\"kind\":\"{}\",\"text\":\"{}\",\"source\":\"{}\",\"mode\":\"{}\",\"actions\":{},\"outcome\":\"{}\",\"redactions\":{},\"truncated\":{}}}",
                e.seq,
                e.kind.as_str(),
                json_escape(&e.text),
                json_escape(&e.source),
                json_escape(&e.mode),
                e.actions,
                json_escape(&e.outcome),
                e.redactions,
                e.truncated
            ));
        }
        out.push_str(&format!(
            "],\"count\":{},\"cap\":{},\"policy\":{{\"opt_in\":true,\"default_saved\":false,\"storage\":\"memory-only\",\"redacted\":true}}}}",
            self.entries.len(),
            HISTORY_CAP
        ));
        out
    }
}

fn empty_dash(value: &str) -> &str {
    if value.is_empty() {
        "-"
    } else {
        value
    }
}

/// Escape a string for JSON: quotes, backslash and control
/// characters. Non-ASCII (Burmese) passes through as UTF-8, which
/// is valid JSON.
pub fn json_escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                out.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => out.push(c),
        }
    }
    out
}

/// The policy in plain words, English and Burmese, for UI/CLI use.
pub fn history_policy_lines() -> [(&'static str, &'static str); 4] {
    [
        (
            "History is off by default: an entry is saved only when you opt in (save_history true, or posting to /v1/history).",
            "History က မူလ ပိတ်ထားပါတယ်: ကိုယ်တိုင် ခွင့်ပြုမှသာ (save_history true သို့မဟုတ် /v1/history ကို ပို့မှသာ) သိမ်းပါတယ်။",
        ),
        (
            "Entries stay in memory only and are gone when the brain stops; nothing is written to disk or sent anywhere.",
            "မှတ်တမ်းများက memory ထဲမှာပဲ ရှိပြီး brain ရပ်တာနဲ့ ပျောက်ပါတယ်။ disk မှာ မရေးပါ၊ ဘယ်မှ မပို့ပါ။",
        ),
        (
            "Secret-shaped values are redacted before storage, so history can be shown and exported safely.",
            "လျှို့ဝှက်ချက် ပုံစံများကို မသိမ်းခင် ဖျက်ထားလို့ history ကို လုံခြုံစွာ ပြနိုင်၊ export လုပ်နိုင်ပါတယ်။",
        ),
        (
            "Only the last 20 entries are kept, each at most 500 characters; you can clear them all at any time.",
            "နောက်ဆုံး မှတ်တမ်း ၂၀ ခုပဲ ထားပြီး တစ်ခုကို စာလုံး ၅၀၀ အထိပါ။ အချိန်မရွေး အကုန် ဖျက်နိုင်ပါတယ်။",
        ),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn redacts_secret_shapes() {
        for (input, gone) in [
            ("type password hunter2 please", "hunter2"),
            ("my password is hunter2", "hunter2"),
            ("api_key=abc123 open notes", "abc123"),
            ("bearer abcdefghij scroll", "abcdefghij"),
            ("key sk-1234567890abcdef", "sk-1234567890abcdef"),
            ("mail me at aung@example.com please", "aung@example.com"),
            ("card 4111-1111-1111-1111 now", "4111"),
            ("စကားဝှက် hunter2 ရိုက်ထည့်", "hunter2"),
        ] {
            let r = redact_history_text(input);
            assert!(!r.text.contains(gone), "{input:?} -> {:?}", r.text);
            assert!(r.text.contains("[redacted]"), "{input:?} -> {:?}", r.text);
            assert!(r.redactions >= 1);
        }
        let plain = redact_history_text("scroll down");
        assert_eq!(plain.text, "scroll down");
        assert_eq!(plain.redactions, 0);
        assert!(!plain.truncated);
    }

    #[test]
    fn collapses_whitespace_and_caps() {
        let r = redact_history_text("  many\n\n spaces\t here ");
        assert_eq!(r.text, "many spaces here");
        let long = "က".repeat(MAX_HISTORY_CHARS + 50);
        let r = redact_history_text(&long);
        assert!(r.truncated);
        assert_eq!(r.text.chars().count(), MAX_HISTORY_CHARS + 1);
    }

    #[test]
    fn ring_caps_at_twenty_and_evicts_oldest() {
        let mut log = HistoryLog::new();
        assert!(log.is_empty());
        for i in 0..HISTORY_CAP + 3 {
            log.push(HistoryKind::Manual, &format!("request {i}"), "", "", 0, "")
                .expect("push");
        }
        assert_eq!(log.len(), HISTORY_CAP);
        assert_eq!(log.entries().next().expect("first").seq, 4);
        assert_eq!(log.latest().expect("latest").seq, 23);
        assert_eq!(log.clear(), HISTORY_CAP);
        assert!(log.is_empty());
        assert_eq!(log.clear(), 0);
    }

    #[test]
    fn push_validates_and_redacts() {
        let mut log = HistoryLog::new();
        assert!(log.push(HistoryKind::Plan, "  ", "", "", 0, "").is_err());
        let too_long = "x".repeat(MAX_HISTORY_INPUT_CHARS + 1);
        assert!(log
            .push(HistoryKind::Plan, &too_long, "", "", 0, "")
            .is_err());
        let entry = log
            .push(
                HistoryKind::Plan,
                "type password hunter2",
                "instant",
                "dry-run",
                1,
                "ok",
            )
            .expect("push");
        assert!(!entry.text.contains("hunter2"));
        assert_eq!(entry.redactions, 1);
        assert_eq!(entry.kind.as_str(), "plan");
    }

    #[test]
    fn export_text_and_json_are_redacted() {
        let mut log = HistoryLog::new();
        log.push(
            HistoryKind::Execute,
            "say \"hello\" password hunter2",
            "execute",
            "dry-run",
            2,
            "dry-run",
        )
        .expect("push");
        let text = log.export_text();
        assert!(text.contains("[execute]"));
        assert!(!text.contains("hunter2"));
        let json = log.export_json();
        assert!(json.contains("\\\"hello\\\""), "escaped quotes: {json}");
        assert!(!json.contains("hunter2"));
        assert!(json.contains("\"count\":1"));
        assert!(json.contains("\"default_saved\":false"));
        assert!(HistoryLog::new().export_text().contains("no entries"));
    }

    #[test]
    fn kinds_and_policy() {
        assert_eq!(HistoryKind::parse("plan"), Some(HistoryKind::Plan));
        assert_eq!(HistoryKind::parse("yolo"), None);
        let default_saved = HISTORY_DEFAULT_SAVED;
        assert!(!default_saved);
        assert_eq!(HISTORY_CAP, 20);
        for (en, mm) in history_policy_lines() {
            assert!(!en.is_empty() && !mm.is_empty());
        }
        assert_eq!(json_escape("a\"b\\c\nd"), "a\\\"b\\\\c\\nd");
    }
}
