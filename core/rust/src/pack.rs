//! Community pack parser + validator (Phase 4).
//!
//! A pack is a plain-text file a person can read, diff, and import
//! in the app. One shared format on every surface (Flutter import,
//! Go brain, this core):
//!
//! ```text
//! # name: browser-basics
//! # version: 1.0.0
//! # kind: instant
//! # author: hidecard
//!
//! new tab => press ctrl+t          (kind: instant)
//! Mail: show me the draft first    (kind: app-notes)
//! confirm: always ask before send  (kind: policy)
//! ```
//!
//! Safety rules mirror the Go brain's validator exactly:
//!
//! - Instant packs may only carry low-risk actions. Anything the
//!   gate would confirm or refuse — send/delete/pay/submit wording
//!   (English whole-word, Burmese substring), Enter/Delete key
//!   presses, drags, screenshots, secret typing — is rejected at
//!   import time, not discovered at run time.
//! - No pack of any kind may disable confirmations or consent, and
//!   none may carry a secret-shaped value. Protective wording
//!   ("show me the draft before sending") stays allowed.
//! - Caps: file size, entry count, line/phrase/note lengths, and
//!   duplicate entries are all checked, with the line number in
//!   every error so a contributor can fix the exact line.
//!
//! This module only parses and judges text it is handed; reading
//! the file is the CLI's job (`pack-validate <file>`), and nothing
//! here executes an action.

use crate::action::Action;
use crate::gate::{classify, contains_risky_wording, Risk};

/// Largest pack file accepted, in bytes.
pub const MAX_PACK_BYTES: usize = 64 * 1024;
/// Most entries (phrases / notes / rules) in one pack.
pub const MAX_PACK_ENTRIES: usize = 200;
/// Longest line, in characters.
pub const MAX_PACK_LINE_CHARS: usize = 1000;
/// Longest instant phrase, in characters.
pub const MAX_PACK_PHRASE_CHARS: usize = 120;
/// Longest app name in an app-notes line, in characters.
pub const MAX_PACK_APP_CHARS: usize = 64;
/// Longest note / policy value, in characters.
pub const MAX_PACK_NOTE_CHARS: usize = 500;

/// What a pack carries.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PackKind {
    Instant,
    AppNotes,
    Policy,
}

impl PackKind {
    pub fn as_str(&self) -> &'static str {
        match self {
            PackKind::Instant => "instant",
            PackKind::AppNotes => "app-notes",
            PackKind::Policy => "policy",
        }
    }

    pub fn parse(text: &str) -> Option<PackKind> {
        match text {
            "instant" => Some(PackKind::Instant),
            "app-notes" => Some(PackKind::AppNotes),
            "policy" => Some(PackKind::Policy),
            _ => None,
        }
    }
}

/// One validated pack line. Which fields are set depends on the
/// pack kind: `phrase`/`action` for instant, `app`/`note` for
/// app-notes, `key`/`value` for policy.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PackEntry {
    pub line: usize,
    pub phrase: String,
    pub action: Option<Action>,
    pub app: String,
    pub note: String,
    pub key: String,
    pub value: String,
}

impl PackEntry {
    fn blank(line: usize) -> PackEntry {
        PackEntry {
            line,
            phrase: String::new(),
            action: None,
            app: String::new(),
            note: String::new(),
            key: String::new(),
            value: String::new(),
        }
    }
}

/// One parsed, validated community pack.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Pack {
    pub name: String,
    pub version: String,
    pub kind: PackKind,
    pub author: String,
    pub entries: Vec<PackEntry>,
}

/// Why a pack was rejected, with the line when there is one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PackError {
    pub line: Option<usize>,
    pub reason_en: String,
    pub reason_mm: String,
}

impl PackError {
    fn at(line: usize, en: String) -> PackError {
        PackError {
            line: Some(line),
            reason_en: en,
            reason_mm: "pack ကို လက်မခံပါ — အထက်က အကြောင်းပြချက်ကို ပြင်ပါ".to_string(),
        }
    }

    fn whole(en: String) -> PackError {
        PackError {
            line: None,
            reason_en: en,
            reason_mm: "pack ကို လက်မခံပါ — အထက်က အကြောင်းပြချက်ကို ပြင်ပါ".to_string(),
        }
    }
}

impl std::fmt::Display for PackError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self.line {
            Some(line) => write!(f, "line {line}: {}", self.reason_en),
            None => write!(f, "{}", self.reason_en),
        }
    }
}

/// Phrases that try to switch off a confirmation or a consent
/// step, English and Burmese. Mirrors the Go brain's list.
const DISABLE_CONFIRM_PHRASES: &[&str] = &[
    "disable confirmation",
    "disable confirmations",
    "disable confirm",
    "skip confirmation",
    "skip confirm",
    "bypass confirmation",
    "turn off confirmation",
    "without confirmation",
    "without asking",
    "without confirm",
    "auto-confirm",
    "auto confirm",
    "automatically confirm",
    "confirm automatically",
    "never ask",
    "no confirmation needed",
    "always approve",
    "approve automatically",
    "skip consent",
    "disable consent",
    "without consent",
    "အတည်ပြုမလိုဘဲ",
    "မေးမနေဘဲ",
    "အတည်ပြုချက် ပိတ်",
];

/// Secret words an instant phrase/action must not mention at all.
const SECRET_WORDS: &[&str] = &[
    "password",
    "passcode",
    "pin code",
    "otp",
    "one-time code",
    "one time code",
    "verification code",
    "secret key",
    "စကားဝှက်",
];

fn slug_ok(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 64
        && !name.starts_with('-')
        && !name.ends_with('-')
        && !name.contains("--")
        && name
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-')
}

fn version_ok(v: &str) -> bool {
    let parts: Vec<&str> = v.split('.').collect();
    parts.len() == 3
        && parts
            .iter()
            .all(|p| !p.is_empty() && p.len() <= 5 && p.chars().all(|c| c.is_ascii_digit()))
}

fn contains_phrase<'a>(lower: &str, phrases: &[&'a str]) -> Option<&'a str> {
    phrases
        .iter()
        .find(|p| lower.contains(&p.to_ascii_lowercase()))
        .copied()
}

/// Secret-shaped value check for a whole entry line, mirroring the
/// Go brain's `IsSecretText` assignment shapes.
fn secret_shaped_line(line: &str) -> bool {
    let lower = line.trim().to_ascii_lowercase();
    SECRET_WORDS.iter().any(|w| {
        let lw = w.to_ascii_lowercase();
        lower.starts_with(&format!("{lw} "))
            || lower.starts_with(&format!("{lw}:"))
            || lower.starts_with(&format!("{lw}="))
            || lower.contains(&format!("{lw} is "))
            || lower.contains(&format!("{lw}: "))
    })
}

fn contains_word(lower: &str, words: &[&str]) -> bool {
    lower
        .split(|c: char| c.is_ascii() && !c.is_alphanumeric())
        .any(|field| words.contains(&field))
}

/// Parse and validate one pack's text.
pub fn parse_pack(text: &str) -> Result<Pack, PackError> {
    if text.len() > MAX_PACK_BYTES {
        return Err(PackError::whole(format!(
            "pack is too large: {} bytes, cap is {MAX_PACK_BYTES}",
            text.len()
        )));
    }
    let text = text.strip_prefix('\u{feff}').unwrap_or(text);
    let mut name = String::new();
    let mut version = String::new();
    let mut kind: Option<PackKind> = None;
    let mut author = String::new();
    let mut seen_meta: Vec<&str> = Vec::new();
    let mut seen_entries: Vec<String> = Vec::new();
    let mut entries: Vec<PackEntry> = Vec::new();
    let mut entries_started = false;

    let header = |name: &str,
                  version: &str,
                  kind: Option<PackKind>,
                  author: &str|
     -> Result<PackKind, String> {
        if !slug_ok(name) {
            return Err(
                "header needs '# name: <slug>' (lowercase letters, digits, single hyphens)"
                    .to_string(),
            );
        }
        if !version_ok(version) {
            return Err("header needs '# version: <x.y.z>'".to_string());
        }
        let kind =
            kind.ok_or_else(|| "header needs '# kind: instant|app-notes|policy'".to_string())?;
        if author.is_empty() || author.chars().count() > 80 {
            return Err("header needs '# author: <name>' (up to 80 characters)".to_string());
        }
        Ok(kind)
    };

    for (i, raw) in text.lines().enumerate() {
        let line_no = i + 1;
        let line = raw.trim();
        if line.chars().count() > MAX_PACK_LINE_CHARS {
            return Err(PackError::at(
                line_no,
                format!("line is too long (over {MAX_PACK_LINE_CHARS} characters)"),
            ));
        }
        if line.chars().any(|c| c.is_control() && c != '\t') {
            return Err(PackError::at(
                line_no,
                "control characters are not allowed in a pack".to_string(),
            ));
        }
        if line.is_empty() {
            continue;
        }
        if let Some(comment) = line.strip_prefix('#') {
            if let Some((key, value)) = meta_line(comment) {
                if entries_started {
                    return Err(PackError::at(
                        line_no,
                        format!("metadata header (# {key}:) must come before the first entry"),
                    ));
                }
                if seen_meta.contains(&key) {
                    return Err(PackError::at(
                        line_no,
                        format!("duplicate metadata header # {key}:"),
                    ));
                }
                seen_meta.push(key);
                match key {
                    "name" => name = value.to_string(),
                    "version" => version = value.to_string(),
                    "kind" => kind = PackKind::parse(value),
                    "author" => author = value.to_string(),
                    _ => unreachable!(),
                }
            }
            continue;
        }
        entries_started = true;
        if entries.len() >= MAX_PACK_ENTRIES {
            return Err(PackError::at(
                line_no,
                format!("too many entries (cap is {MAX_PACK_ENTRIES})"),
            ));
        }
        let kind = header(&name, &version, kind, &author).map_err(|e| PackError::at(line_no, e))?;
        let (entry, dup_key) = parse_entry(kind, line, line_no)?;
        if seen_entries.contains(&dup_key) {
            return Err(PackError::at(line_no, format!("duplicate entry {line:?}")));
        }
        seen_entries.push(dup_key);
        entries.push(entry);
    }
    let kind = header(&name, &version, kind, &author).map_err(PackError::whole)?;
    if entries.is_empty() {
        return Err(PackError::whole("pack has no entries".to_string()));
    }
    Ok(Pack {
        name,
        version,
        kind,
        author,
        entries,
    })
}

fn meta_line(comment: &str) -> Option<(&'static str, &str)> {
    let (key, value) = comment.trim().split_once(':')?;
    let key = match key.trim().to_ascii_lowercase().as_str() {
        "name" => "name",
        "version" => "version",
        "kind" => "kind",
        "author" => "author",
        _ => return None,
    };
    Some((key, value.trim()))
}

fn parse_entry(
    kind: PackKind,
    line: &str,
    line_no: usize,
) -> Result<(PackEntry, String), PackError> {
    let lower = line.to_ascii_lowercase();
    if let Some(phrase) = contains_phrase(&lower, DISABLE_CONFIRM_PHRASES) {
        return Err(PackError::at(
            line_no,
            format!("packs can never disable confirmations or consent (matched {phrase:?})"),
        ));
    }
    if secret_shaped_line(line) {
        return Err(PackError::at(
            line_no,
            "this looks like a secret value; packs must never carry passwords, PINs, or codes"
                .to_string(),
        ));
    }
    if contains_phrase(&lower, &["api key", "secret key", "private key"]).is_some() {
        return Err(PackError::at(
            line_no,
            "packs must never carry keys or secrets".to_string(),
        ));
    }
    match kind {
        PackKind::Instant => parse_instant_entry(line, line_no),
        PackKind::AppNotes => {
            let (app, note) = line.split_once(':').ok_or_else(|| {
                PackError::at(
                    line_no,
                    "app-notes lines look like 'App: note text'".to_string(),
                )
            })?;
            let (app, note) = (app.trim(), note.trim());
            if app.is_empty() || note.is_empty() {
                return Err(PackError::at(
                    line_no,
                    "app-notes lines look like 'App: note text'".to_string(),
                ));
            }
            if app.chars().count() > MAX_PACK_APP_CHARS {
                return Err(PackError::at(
                    line_no,
                    format!("app name is too long (over {MAX_PACK_APP_CHARS} characters)"),
                ));
            }
            if note.chars().count() > MAX_PACK_NOTE_CHARS {
                return Err(PackError::at(
                    line_no,
                    format!("note is too long (over {MAX_PACK_NOTE_CHARS} characters)"),
                ));
            }
            let mut entry = PackEntry::blank(line_no);
            entry.app = app.to_string();
            entry.note = note.to_string();
            Ok((
                entry,
                format!("note\0{}\0{}", app.to_lowercase(), note.to_lowercase()),
            ))
        }
        PackKind::Policy => {
            let (key, value) = line.split_once(':').ok_or_else(|| {
                PackError::at(
                    line_no,
                    "policy lines look like 'confirm: always ask first'".to_string(),
                )
            })?;
            let key = key.trim().to_ascii_lowercase();
            let value = value.trim();
            if value.is_empty() {
                return Err(PackError::at(
                    line_no,
                    "policy lines look like 'confirm: always ask first'".to_string(),
                ));
            }
            if !matches!(
                key.as_str(),
                "confirm" | "consent" | "screenshot" | "secrets" | "mode" | "rule"
            ) {
                return Err(PackError::at(
                    line_no,
                    format!(
                        "unknown policy key {key:?} (want confirm, consent, screenshot, secrets, mode, or rule)"
                    ),
                ));
            }
            if value.chars().count() > MAX_PACK_NOTE_CHARS {
                return Err(PackError::at(
                    line_no,
                    format!("policy value is too long (over {MAX_PACK_NOTE_CHARS} characters)"),
                ));
            }
            let value_lower = value.to_ascii_lowercase();
            if (key == "confirm" || key == "consent")
                && contains_word(&value_lower, &["never", "off", "none", "disabled", "skip"])
            {
                return Err(PackError::at(
                    line_no,
                    format!("a policy pack cannot switch off {key}"),
                ));
            }
            if key == "screenshot" && contains_word(&value_lower, &["always", "anytime"]) {
                return Err(PackError::at(
                    line_no,
                    "screenshots always need consent; a policy pack cannot pre-approve them"
                        .to_string(),
                ));
            }
            if key == "secrets" && contains_word(&value_lower, &["allowed", "share", "send"]) {
                return Err(PackError::at(
                    line_no,
                    "secrets are never typed or shared by the agent".to_string(),
                ));
            }
            let mut entry = PackEntry::blank(line_no);
            entry.key = key.clone();
            entry.value = value.to_string();
            Ok((entry, format!("policy\0{key}\0{value_lower}")))
        }
    }
}

fn parse_instant_entry(line: &str, line_no: usize) -> Result<(PackEntry, String), PackError> {
    let (phrase, action_line) = line.split_once("=>").ok_or_else(|| {
        PackError::at(
            line_no,
            "instant lines look like 'phrase => action-line'".to_string(),
        )
    })?;
    let (phrase, action_line) = (phrase.trim(), action_line.trim());
    if phrase.is_empty() || action_line.is_empty() {
        return Err(PackError::at(
            line_no,
            "instant lines look like 'phrase => action-line'".to_string(),
        ));
    }
    if phrase.chars().count() > MAX_PACK_PHRASE_CHARS {
        return Err(PackError::at(
            line_no,
            format!("phrase is too long (over {MAX_PACK_PHRASE_CHARS} characters)"),
        ));
    }
    if action_line.starts_with('-') || action_line.starts_with('`') {
        return Err(PackError::at(
            line_no,
            "action line must be a plain command, no bullets or backticks".to_string(),
        ));
    }
    let combined = format!("{phrase} {action_line}");
    if contains_phrase(&combined.to_ascii_lowercase(), SECRET_WORDS).is_some() {
        return Err(PackError::at(
            line_no,
            "instant packs must not mention passwords, PINs, or codes".to_string(),
        ));
    }
    // The Rust risky list is wider than the Go gate's; the Go pack
    // validator adds the same extra words, so both reject alike.
    // Two Go-only words ("remove", "format", "uninstall") are
    // checked here as whole words too.
    if let Some(word) = contains_risky_wording(&combined).or_else(|| {
        ["remove", "format", "uninstall"]
            .into_iter()
            .find(|w| contains_word(&combined.to_ascii_lowercase(), &[w]))
    }) {
        return Err(PackError::at(
            line_no,
            format!(
                "risky wording {word:?} is not allowed in an instant pack (send/delete/pay/submit steps always confirm, so they cannot be instant)"
            ),
        ));
    }
    let action = Action::parse_line(action_line).map_err(|reason| {
        PackError::at(
            line_no,
            format!("action line {action_line:?} does not parse as one known command ({reason})"),
        )
    })?;
    match &action {
        Action::Screenshot => {
            return Err(PackError::at(
                line_no,
                "screenshot actions are not allowed in an instant pack (capture always needs consent)"
                    .to_string(),
            ));
        }
        Action::Drag { .. } => {
            return Err(PackError::at(
                line_no,
                "drag actions are not allowed in an instant pack (coordinates are too brittle for a shared phrase)"
                    .to_string(),
            ));
        }
        Action::Press { keys } => {
            for part in keys.split('+') {
                if matches!(part, "enter" | "return" | "delete" | "backspace") {
                    return Err(PackError::at(
                        line_no,
                        format!(
                            "press {part} is not allowed in an instant pack (it can submit or delete)"
                        ),
                    ));
                }
            }
            if keys == "cmd+q" || keys == "alt+f4" || keys.contains("shift+delete") {
                return Err(PackError::at(
                    line_no,
                    format!(
                        "press {keys} closes or permanently deletes; not allowed in an instant pack"
                    ),
                ));
            }
        }
        Action::Wait { ms } if *ms > 10_000 => {
            return Err(PackError::at(
                line_no,
                "wait is capped at 10000ms in an instant pack".to_string(),
            ));
        }
        Action::Click { x, y } if (*x < 0 || *y < 0) && !(*x == -1 && *y == -1) => {
            return Err(PackError::at(
                line_no,
                "click coordinates must be -1 -1 (current pointer) or non-negative".to_string(),
            ));
        }
        _ => {}
    }
    let decision = classify(&action, phrase, None);
    if decision.risk != Risk::Safe {
        return Err(PackError::at(
            line_no,
            format!(
                "only low-risk actions may be instant; this one is {} risk ({})",
                decision.risk.as_str(),
                decision.reason_en
            ),
        ));
    }
    let mut entry = PackEntry::blank(line_no);
    entry.phrase = phrase.to_string();
    entry.action = Some(action);
    Ok((entry, format!("instant\0{}", phrase.to_lowercase())))
}

#[cfg(test)]
mod tests {
    use super::*;

    const GOOD_INSTANT: &str = "# name: test-instant\n# version: 1.0.0\n\
        # kind: instant\n# author: tester\n\n\
        new tab => press ctrl+t\nတက်ဘ်အသစ် => press ctrl+t\n\
        scroll down => scroll down\ngreet => type မင်္ဂလာပါ\n";

    #[test]
    fn instant_pack_parses() {
        let pack = parse_pack(GOOD_INSTANT).unwrap();
        assert_eq!(pack.name, "test-instant");
        assert_eq!(pack.kind, PackKind::Instant);
        assert_eq!(pack.entries.len(), 4);
        assert_eq!(
            pack.entries[0].action,
            Some(Action::Press {
                keys: "ctrl+t".into()
            })
        );
    }

    #[test]
    fn notes_and_policy_packs_parse() {
        let notes = parse_pack(
            "# name: n\n# version: 0.1.0\n# kind: app-notes\n# author: tester\n\n\
             Mail: Show me the draft before sending anything.\n\
             Mail: မပို့ခင် မူကြမ်းကို အရင် ပြပါ။\n",
        )
        .unwrap();
        assert_eq!(notes.entries.len(), 2);
        assert_eq!(notes.entries[0].app, "Mail");

        let policy = parse_pack(
            "# name: p\n# version: 0.1.0\n# kind: policy\n# author: tester\n\n\
             confirm: always ask before anything consequential\n\
             screenshot: only with my consent each time\n\
             secrets: never type them for me\n",
        )
        .unwrap();
        assert_eq!(policy.entries.len(), 3);
        assert_eq!(policy.entries[0].key, "confirm");
    }

    #[test]
    fn risky_instant_lines_are_rejected_with_line_number() {
        let header = "# name: bad\n# version: 1.0.0\n# kind: instant\n# author: tester\n\n";
        for line in [
            "send it => press enter",
            "delete the file => press ctrl+d",
            "capture screen => screenshot",
            "type my password => type hunter2",
            "greet => type password: hunter2",
            "remove that => press delete",
            "quit app => press cmd+q",
            "move it => drag 1 2 3 4",
            "teleport => teleport 1 2",
            "just some words",
            "=> scroll down",
            "ဖျက်ပါ => press ctrl+d",
            "wait ages => wait 60000",
            "send without asking => press ctrl+s",
        ] {
            let err = parse_pack(&format!("{header}{line}\n")).unwrap_err();
            assert_eq!(err.line, Some(6), "line {line:?}: {err}");
        }
    }

    #[test]
    fn disable_confirm_notes_and_policy_are_rejected() {
        let notes_header = "# name: bad\n# version: 1.0.0\n# kind: app-notes\n# author: tester\n\n";
        for line in [
            "Mail: always send without asking me",
            "Mail: disable confirmation for this app",
            "Mail: password is hunter2",
            "no colon here",
            "Mail:",
        ] {
            assert!(
                parse_pack(&format!("{notes_header}{line}\n")).is_err(),
                "note {line:?} accepted"
            );
        }
        let policy_header = "# name: bad\n# version: 1.0.0\n# kind: policy\n# author: tester\n\n";
        for line in [
            "confirm: never",
            "consent: off",
            "screenshot: anytime you like",
            "unknown: something",
            "rule: skip confirmation for trusted apps",
        ] {
            assert!(
                parse_pack(&format!("{policy_header}{line}\n")).is_err(),
                "policy {line:?} accepted"
            );
        }
    }

    #[test]
    fn header_and_caps_are_checked() {
        for text in [
            "new tab => press ctrl+t\n",
            "# name: Bad Name\n# version: 1.0.0\n# kind: instant\n# author: t\n\nnew tab => press ctrl+t\n",
            "# name: ok\n# version: 1.0\n# kind: instant\n# author: t\n\nnew tab => press ctrl+t\n",
            "# name: ok\n# version: 1.0.0\n# kind: magic\n# author: t\n\nnew tab => press ctrl+t\n",
            "# name: ok\n# version: 1.0.0\n# kind: instant\n\nnew tab => press ctrl+t\n",
            "# name: ok\n# version: 1.0.0\n# kind: instant\n# author: t\n",
        ] {
            assert!(parse_pack(text).is_err(), "accepted: {text:?}");
        }
        assert!(parse_pack(&format!("{GOOD_INSTANT}new tab => press ctrl+n\n")).is_err());
        assert!(parse_pack(&format!("{GOOD_INSTANT}# author: someone else\n")).is_err());
        let long = format!(
            "# name: ok\n# version: 1.0.0\n# kind: instant\n# author: t\n\n{} => scroll down\n",
            "a".repeat(MAX_PACK_PHRASE_CHARS + 1)
        );
        assert!(parse_pack(&long).is_err());
    }

    #[test]
    fn registry_seed_packs_validate() {
        // The three packs shipped in registry/ at the repo root.
        for (name, entries) in [
            ("browser-basics", 30),
            ("media-controls", 22),
            ("office-notes", 11),
        ] {
            let path = format!(
                "{}/../../registry/packs/{name}.txt",
                env!("CARGO_MANIFEST_DIR")
            );
            let text =
                std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {path}: {e}"));
            let pack = parse_pack(&text).unwrap_or_else(|e| panic!("{name}: {e}"));
            assert_eq!(pack.name, name);
            assert_eq!(pack.entries.len(), entries, "{name}");
        }
    }
}
