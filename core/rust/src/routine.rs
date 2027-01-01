//! Routines (Phase 11, v1.1.0; import Phase 12, v1.2.0): named,
//! saved step sequences.
//!
//! A routine is data, never consent and never a schedule. The
//! policy is the feature, so it is stated plainly and enforced in
//! one place, mirroring the Go brain (`routines.go`) and
//! `zepa/routines.zp`:
//!
//! 1. **Explicit save only.** A routine exists only when a caller
//!    adds it ([`RoutineBook::add`]; the brain: `POST /v1/routines`).
//!    Planning or executing never creates one, and
//!    [`validate_routine`] judges without saving anything.
//! 2. **Memory only.** Routines live in this process; there is no
//!    file, database or network write here or in the brain. Export
//!    ([`RoutineBook::export_text`] / [`RoutineBook::export_json`])
//!    is explicit and local.
//! 3. **Validated and gated at save time.** Name/description/step
//!    caps, per-step caps, and every step classified by the same
//!    safety gate ([`crate::gate::classify`]) with the routine name
//!    and description as context. A refused step (secret typing,
//!    out-of-range coordinates) or any secret-shaped value anywhere
//!    refuses the whole save — secrets are rejected, never
//!    redacted-and-kept, because replaying `[redacted]` would be
//!    wrong and storing the secret would be worse. Confirm steps
//!    (send/delete/pay/submit, screenshot) may be saved, but the
//!    routine is marked `needs_confirmation` and the fresh
//!    confirmation is still asked on every run.
//! 4. **Import re-validates everything (Phase 12).**
//!    [`RoutineBook::import_routines`] judges every imported
//!    routine again through [`validate_routine`]; exported ids,
//!    risks and confirmation marks are not even inputs, so they
//!    cannot be smuggled in. One refused routine, a duplicate
//!    name or exceeding the cap refuses the whole import
//!    atomically — nothing is stored — and importing runs and
//!    schedules nothing.
//! 5. **Saving is not running.** Nothing here executes, schedules
//!    or triggers a routine. A schedule elsewhere is a reminder
//!    only ([`crate::overlay_schedule`]), never a trigger. Running one means sending its actions
//!    through the executor path, where mode + confirmation are
//!    decided fresh and every step passes the gate again. A routine
//!    can never disable confirmations.
//! 6. **Capped, never evicted.** At most [`ROUTINE_CAP`] routines
//!    of at most [`MAX_ROUTINE_STEPS`] steps. Unlike history, a
//!    full book refuses a new routine instead of evicting one:
//!    routines are named things a person made on purpose.
//!
//! Pure rules, std only. This module never executes input.

use crate::action::Action;
use crate::gate::{classify, Risk};
use crate::history::{json_escape, redact_history_text};

/// Maximum routines kept; a full book refuses, never evicts.
pub const ROUTINE_CAP: usize = 20;

/// Maximum steps in one routine (matches the Go plan cap, so a
/// routine always fits one execute request).
pub const MAX_ROUTINE_STEPS: usize = 20;

/// Longest routine name, in characters (matches the app cap).
pub const MAX_ROUTINE_NAME_CHARS: usize = 60;

/// Longest optional description, in characters.
pub const MAX_ROUTINE_DESCRIPTION_CHARS: usize = 500;

/// Longest text/keys/app value in one step, in characters
/// (matches the app routine step cap).
pub const MAX_ROUTINE_TEXT_CHARS: usize = 200;

/// Longest single wait step, in milliseconds.
pub const MAX_ROUTINE_WAIT_MS: u64 = 10_000;

/// Longest total of all waits in one routine, in milliseconds, so
/// a routine cannot park the agent unattended for minutes.
pub const MAX_ROUTINE_TOTAL_WAIT_MS: u64 = 60_000;

/// Version of the export/import shape; an importer refuses what
/// it does not understand (the brain checks this on the wire).
pub const ROUTINE_EXPORT_VERSION: u32 = 1;

/// Routines never run or schedule themselves. A constant, so every
/// surface states the same default.
pub const ROUTINE_AUTO_RUN: bool = false;

/// One validated routine. `id` is 0 until a [`RoutineBook`] stores
/// it. `risks` is parallel to `actions`: the gate verdict per step
/// from save time; the gate re-judges every step on every run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Routine {
    pub id: u64,
    pub name: String,
    pub description: String,
    pub actions: Vec<Action>,
    pub risks: Vec<Risk>,
    pub needs_confirmation: bool,
}

impl Routine {
    pub fn step_count(&self) -> usize {
        self.actions.len()
    }

    /// Highest gate verdict across the steps (`Safe` when none —
    /// a validated routine always has at least one step).
    pub fn highest_risk(&self) -> Risk {
        if self.risks.contains(&Risk::Refuse) {
            Risk::Refuse
        } else if self.risks.contains(&Risk::Confirm) {
            Risk::Confirm
        } else {
            Risk::Safe
        }
    }
}

fn collapse_text(value: &str) -> String {
    value
        .split(|c: char| c.is_whitespace() || c.is_control())
        .filter(|f| !f.is_empty())
        .collect::<Vec<_>>()
        .join(" ")
}

/// Secret-shaped by the history redactor's shapes. Routines reject
/// such values outright instead of redacting them.
fn secret_shaped(value: &str) -> bool {
    redact_history_text(value).redactions > 0
}

/// Validate one routine and return it as it would be stored
/// (`id` 0), with each step's gate verdict. Saves and executes
/// nothing, so validation and saving share exactly one judgement.
/// Refusals are plain reasons, never a guess or a silent fix.
pub fn validate_routine(
    name: &str,
    description: &str,
    actions: &[Action],
) -> Result<Routine, String> {
    let name = collapse_text(name);
    if name.is_empty() || name.chars().count() > MAX_ROUTINE_NAME_CHARS {
        return Err(format!(
            "name is required and must be at most {MAX_ROUTINE_NAME_CHARS} characters"
        ));
    }
    let description = collapse_text(description);
    if description.chars().count() > MAX_ROUTINE_DESCRIPTION_CHARS {
        return Err(format!(
            "description must be at most {MAX_ROUTINE_DESCRIPTION_CHARS} characters"
        ));
    }
    if secret_shaped(&name) || secret_shaped(&description) {
        return Err(
            "routine name/description looks like it carries a secret; secrets are never stored in a routine"
                .to_string(),
        );
    }
    if actions.is_empty() || actions.len() > MAX_ROUTINE_STEPS {
        return Err(format!(
            "actions must contain 1 to {MAX_ROUTINE_STEPS} steps"
        ));
    }
    let context = if description.is_empty() {
        name.clone()
    } else {
        format!("{name} {description}")
    };
    let mut risks = Vec::with_capacity(actions.len());
    let mut total_wait: u64 = 0;
    for (i, action) in actions.iter().enumerate() {
        let payloads: Vec<&str> = match action {
            Action::Type { text } | Action::Say { text } => vec![text.as_str()],
            Action::Press { keys } => vec![keys.as_str()],
            Action::OpenApp { name } => vec![name.as_str()],
            _ => vec![],
        };
        for value in payloads {
            if value.chars().count() > MAX_ROUTINE_TEXT_CHARS {
                return Err(format!(
                    "action {i}: text/keys/app must be at most {MAX_ROUTINE_TEXT_CHARS} characters"
                ));
            }
            if secret_shaped(value) {
                return Err(format!(
                    "action {i} looks like it carries a secret; secrets are never stored in a routine — type secrets yourself when the routine runs"
                ));
            }
        }
        match action {
            Action::Click { x, y } => check_point(i, *x, *y)?,
            Action::Drag {
                from_x,
                from_y,
                to_x,
                to_y,
            } => {
                check_point(i, *from_x, *from_y)?;
                check_point(i, *to_x, *to_y)?;
            }
            Action::Scroll { dx, dy } => {
                if *dx == 0 && *dy == 0 {
                    return Err(format!("action {i}: scroll needs a direction"));
                }
                if dx.abs() > 20 || dy.abs() > 20 {
                    return Err(format!("action {i}: scroll amount out of range"));
                }
            }
            Action::Wait { ms } => {
                if *ms > MAX_ROUTINE_WAIT_MS {
                    return Err(format!(
                        "action {i}: wait ms must be at most {MAX_ROUTINE_WAIT_MS} in a routine"
                    ));
                }
                total_wait += ms;
                if total_wait > MAX_ROUTINE_TOTAL_WAIT_MS {
                    return Err(format!(
                        "routine waits total over {MAX_ROUTINE_TOTAL_WAIT_MS} ms; split it into shorter routines"
                    ));
                }
            }
            Action::Type { text } | Action::Say { text } => {
                if text.trim().is_empty() {
                    return Err(format!("action {i}: {} needs text", action.verb()));
                }
            }
            Action::Press { keys } => {
                if keys.trim().is_empty() {
                    return Err(format!("action {i}: press needs keys"));
                }
            }
            Action::OpenApp { name } => {
                if name.trim().is_empty() {
                    return Err(format!("action {i}: open needs an app name"));
                }
            }
            Action::Screenshot => {}
        }
        let decision = classify(action, &context, None);
        if decision.risk == Risk::Refuse {
            return Err(format!(
                "action {i} is refused: {} / {}",
                decision.reason_en, decision.reason_mm
            ));
        }
        risks.push(decision.risk);
    }
    let needs_confirmation = risks.contains(&Risk::Confirm);
    Ok(Routine {
        id: 0,
        name,
        description,
        actions: actions.to_vec(),
        risks,
        needs_confirmation,
    })
}

fn check_point(index: usize, x: i32, y: i32) -> Result<(), String> {
    if (x, y) == (-1, -1) {
        return Ok(()); // current-pointer sentinel
    }
    if x < 0 || y < 0 || x > 20_000 || y > 20_000 {
        return Err(format!("action {index}: coordinates out of range"));
    }
    Ok(())
}

/// The in-memory routine book, oldest first. Dropping it deletes
/// the routines; nothing is written anywhere.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct RoutineBook {
    routines: Vec<Routine>,
    next_id: u64,
}

impl RoutineBook {
    pub fn new() -> RoutineBook {
        RoutineBook {
            routines: Vec::new(),
            next_id: 1,
        }
    }

    /// Validate and store one routine. Duplicate names
    /// (case-insensitive) and a full book are refusals, never
    /// silent replacements or evictions.
    pub fn add(
        &mut self,
        name: &str,
        description: &str,
        actions: &[Action],
    ) -> Result<Routine, String> {
        let mut routine = validate_routine(name, description, actions)?;
        if let Some(existing) = self
            .routines
            .iter()
            .find(|r| r.name.eq_ignore_ascii_case(&routine.name))
        {
            return Err(format!(
                "a routine named {:?} already exists; delete it first or choose another name",
                existing.name
            ));
        }
        if self.routines.len() >= ROUTINE_CAP {
            return Err(format!(
                "routine book is full ({ROUTINE_CAP}); delete a routine before saving another — routines are never evicted silently"
            ));
        }
        routine.id = self.next_id;
        self.next_id += 1;
        self.routines.push(routine.clone());
        Ok(routine)
    }

    /// Import routines atomically, re-validating and re-gating
    /// every one (Phase 12, mirroring the brain's
    /// `POST /v1/routines/import`). Inputs are only
    /// name/description/actions — exported ids, risks and
    /// confirmation marks are recomputed, never trusted. A
    /// refused routine, a duplicate name (within the import or
    /// against the book) or exceeding the cap stores nothing.
    /// Returns how many routines were imported.
    pub fn import_routines(
        &mut self,
        inputs: &[(String, String, Vec<Action>)],
    ) -> Result<usize, String> {
        let mut validated = Vec::with_capacity(inputs.len());
        for (name, description, actions) in inputs {
            let routine = validate_routine(name, description, actions)
                .map_err(|e| format!("routine {name:?}: {e} — nothing was imported"))?;
            if validated
                .iter()
                .any(|r: &Routine| r.name.eq_ignore_ascii_case(&routine.name))
                || self
                    .routines
                    .iter()
                    .any(|r| r.name.eq_ignore_ascii_case(&routine.name))
            {
                return Err(format!(
                    "a routine named {:?} already exists; delete it first or choose another name — nothing was imported",
                    routine.name
                ));
            }
            validated.push(routine);
        }
        if self.routines.len() + validated.len() > ROUTINE_CAP {
            return Err(format!(
                "import of {} routine(s) would exceed the book cap ({ROUTINE_CAP}, {} saved); routines are never evicted silently and nothing was imported",
                validated.len(),
                self.routines.len()
            ));
        }
        let n = validated.len();
        for mut routine in validated {
            routine.id = self.next_id;
            self.next_id += 1;
            self.routines.push(routine);
        }
        Ok(n)
    }

    pub fn len(&self) -> usize {
        self.routines.len()
    }

    pub fn is_empty(&self) -> bool {
        self.routines.is_empty()
    }

    /// Kept routines, oldest first.
    pub fn routines(&self) -> impl Iterator<Item = &Routine> {
        self.routines.iter()
    }

    /// Delete one routine by id; false when absent.
    pub fn remove(&mut self, id: u64) -> bool {
        if let Some(pos) = self.routines.iter().position(|r| r.id == id) {
            self.routines.remove(pos);
            true
        } else {
            false
        }
    }

    /// Delete every routine; returns how many were removed.
    pub fn clear(&mut self) -> usize {
        let n = self.routines.len();
        self.routines.clear();
        n
    }

    /// Plain-text export: steps as protocol lines with their saved
    /// gate verdict. Typed text is included (secrets were rejected
    /// at save time), so share an export carefully.
    pub fn export_text(&self) -> String {
        let mut out = format!(
            "Mm Freefall routines export v{ROUTINE_EXPORT_VERSION}: {} routine(s), memory-only book, cap {ROUTINE_CAP}\n",
            self.routines.len()
        );
        out.push_str(
            "Saving is not consent: run a routine through the safety gate with a fresh confirmation. Export contains typed step text — share carefully.\n",
        );
        if self.routines.is_empty() {
            out.push_str("no routines saved\n");
        }
        for r in &self.routines {
            out.push_str(&format!(
                "\n#{} {} ({} steps, highest risk {}, needs_confirmation {})\n",
                r.id,
                r.name,
                r.step_count(),
                r.highest_risk().as_str(),
                r.needs_confirmation
            ));
            if !r.description.is_empty() {
                out.push_str(&format!("  {}\n", r.description));
            }
            for (i, (action, risk)) in r.actions.iter().zip(r.risks.iter()).enumerate() {
                out.push_str(&format!(
                    "  {}. {} [{}]\n",
                    i + 1,
                    action.to_line(),
                    risk.as_str()
                ));
            }
        }
        out.trim_end().to_string()
    }

    /// JSON export with the same field names the Go brain serves
    /// from `GET /v1/routines/export`, hand-escaped (std only).
    /// Action lines ride along as `line` because this core's
    /// action shape is the protocol line; an importer must
    /// re-validate and re-gate every step either way.
    pub fn export_json(&self) -> String {
        let mut out = format!("{{\"version\":{ROUTINE_EXPORT_VERSION},\"routines\":[");
        for (i, r) in self.routines.iter().enumerate() {
            if i > 0 {
                out.push(',');
            }
            out.push_str(&format!(
                "{{\"id\":{},\"name\":\"{}\",\"description\":\"{}\",\"step_count\":{},\"highest_risk\":\"{}\",\"needs_confirmation\":{},\"actions\":[",
                r.id,
                json_escape(&r.name),
                json_escape(&r.description),
                r.step_count(),
                r.highest_risk().as_str().to_lowercase(),
                r.needs_confirmation
            ));
            for (j, (action, risk)) in r.actions.iter().zip(r.risks.iter()).enumerate() {
                if j > 0 {
                    out.push(',');
                }
                out.push_str(&format!(
                    "{{\"kind\":\"{}\",\"line\":\"{}\",\"risk\":\"{}\"}}",
                    action.verb(),
                    json_escape(&action.to_line()),
                    risk.as_str().to_lowercase()
                ));
            }
            out.push_str("]}");
        }
        out.push_str(&format!(
            "],\"count\":{},\"cap\":{ROUTINE_CAP},\"policy\":{{\"explicit_save_only\":true,\"storage\":\"memory-only\",\"auto_run\":false,\"import_revalidates\":true,\"schedule_auto_run\":false,\"secrets\":\"rejected-never-stored\"}}}}",
            self.routines.len()
        ));
        out
    }
}

/// The policy in plain words, English and Burmese, for UI/CLI use.
pub fn routine_policy_lines() -> [(&'static str, &'static str); 5] {
    [
        (
            "Routines are saved only when you explicitly save one; planning or executing never creates one.",
            "Routine များကို ကိုယ်တိုင် သိမ်းမှသာ ရှိပါတယ်။ plan/execute လုပ်ရုံနဲ့ routine မဖြစ်ပါ။",
        ),
        (
            "Routines stay in memory only (gone on restart, at most 20 routines of at most 20 steps) and never run themselves; a schedule is a reminder only, never a trigger.",
            "Routine များက memory ထဲမှာပဲ ရှိပြီး (restart လုပ်ရင် ပျောက်တယ်၊ အများဆုံး ၂၀ ခု၊ တစ်ခုကို step ၂၀) ကိုယ့်ဘာသာ မ� run ပါ၊ schedule က သတိပေးရုံပဲဖြစ်ပြီး အလိုအလျောက် မစပါ။",
        ),
        (
            "Saving is not consent: running a routine asks for a fresh mode and confirmation, and risky steps still ask every time.",
            "သိမ်းတာက ခွင့်ပြုတာ မဟုတ်ပါ: run ရင် mode နဲ့ အတည်ပြုချက်ကို အသစ် ပြန်မေးပြီး အန္တရာယ်ရှိတဲ့ step တွေက အကြိမ်တိုင်း မေးပါတယ်။",
        ),
        (
            "Import re-validates and re-gates every routine and stores nothing if any is refused; exported risks and confirmation marks are recomputed, never trusted.",
            "Import လုပ်ရင် routine တိုင်းကို ပြန်စစ်ပြီး တစ်ခုခု ငြင်းရင် ဘာမှ မသိမ်းပါ။ Export ထဲက risk နဲ့ အတည်ပြုချက် အမှတ်များကို မယုံဘဲ ပြန်တွက်ပါတယ်။",
        ),
        (
            "Secret-shaped values are rejected at save time, never stored; export contains typed step text, so share it carefully.",
            "လျှို့ဝှက်ချက် ပုံစံများကို သိမ်းချိန်မှာ ငြင်းပယ်ပြီး ဘယ်တော့မှ မသိမ်းပါ။ Export ထဲမှာ ရိုက်ထည့်စာသား ပါလို့ သတိထားပြီး မျှဝေပါ။",
        ),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    fn morning() -> Vec<Action> {
        vec![
            Action::OpenApp {
                name: "Notes".into(),
            },
            Action::Wait { ms: 500 },
            Action::Scroll { dx: 0, dy: 5 },
            Action::Type {
                text: "hello".into(),
            },
        ]
    }

    #[test]
    fn validates_and_saves_safe_routine() {
        let mut book = RoutineBook::new();
        assert!(book.is_empty());
        let preview =
            validate_routine("Morning setup", "Open notes", &morning()).expect("validate");
        assert_eq!(preview.id, 0);
        assert_eq!(preview.step_count(), 4);
        assert_eq!(preview.highest_risk(), Risk::Safe);
        assert!(!preview.needs_confirmation);
        assert!(book.is_empty(), "validate saves nothing");

        let saved = book
            .add("Morning setup", "Open notes", &morning())
            .expect("add");
        assert_eq!(saved.id, 1);
        assert_eq!(book.len(), 1);
        assert_eq!(book.routines().next().expect("one").name, "Morning setup");
        // Duplicate name, any case, is refused — never replaced.
        assert!(book.add("morning SETUP", "", &morning()).is_err());
        assert_eq!(book.len(), 1);
        assert!(book.remove(1));
        assert!(!book.remove(1));
        assert!(book.is_empty());
    }

    #[test]
    fn risky_steps_mark_needs_confirmation() {
        // Context wording carries the risk, as in the Go brain.
        let r = validate_routine("Send report", "", &[Action::Click { x: 10, y: 10 }])
            .expect("risky may be saved");
        assert!(r.needs_confirmation);
        assert_eq!(r.highest_risk(), Risk::Confirm);
        let shot = validate_routine("Capture", "", &[Action::Screenshot])
            .expect("screenshot may be saved");
        assert!(shot.needs_confirmation);
    }

    #[test]
    fn secrets_rejected_never_stored() {
        for (name, actions) in [
            (
                "Login",
                vec![Action::Type {
                    text: "password hunter2".into(),
                }],
            ),
            (
                "Key",
                vec![Action::Type {
                    text: "api_key=abc123".into(),
                }],
            ),
            ("password hunter2", vec![Action::Scroll { dx: 0, dy: 5 }]),
            (
                "Password help",
                vec![Action::Type {
                    text: "hunter2".into(),
                }],
            ),
            (
                "Card",
                vec![Action::Say {
                    text: "4111-1111-1111-1111".into(),
                }],
            ),
        ] {
            assert!(
                validate_routine(name, "", &actions).is_err(),
                "secret routine must be refused: {name}"
            );
        }
        let mut book = RoutineBook::new();
        assert!(book
            .add(
                "Login",
                "",
                &[Action::Type {
                    text: "password hunter2".into()
                }]
            )
            .is_err());
        assert!(book.is_empty());
        assert!(!book.export_text().contains("hunter2"));
        assert!(!book.export_json().contains("hunter2"));
    }

    #[test]
    fn validation_caps() {
        let scroll = Action::Scroll { dx: 0, dy: 5 };
        assert!(validate_routine("", "", std::slice::from_ref(&scroll)).is_err());
        assert!(validate_routine(
            &"က".repeat(MAX_ROUTINE_NAME_CHARS + 1),
            "",
            std::slice::from_ref(&scroll)
        )
        .is_err());
        assert!(validate_routine("Empty", "", &[]).is_err());
        assert!(
            validate_routine("Many", "", &vec![scroll.clone(); MAX_ROUTINE_STEPS + 1]).is_err()
        );
        assert!(validate_routine(
            "Long",
            "",
            &[Action::Type {
                text: "x".repeat(MAX_ROUTINE_TEXT_CHARS + 1)
            }]
        )
        .is_err());
        assert!(validate_routine(
            "Wait",
            "",
            &[Action::Wait {
                ms: MAX_ROUTINE_WAIT_MS + 1
            }]
        )
        .is_err());
        let waits = vec![
            Action::Wait {
                ms: MAX_ROUTINE_WAIT_MS
            };
            7
        ];
        assert!(validate_routine("Waits", "", &waits).is_err());
        assert!(validate_routine("Off", "", &[Action::Click { x: -5, y: 10 }]).is_err());
        assert!(validate_routine("Half", "", &[Action::Click { x: -1, y: 10 }]).is_err());
        assert!(validate_routine(
            "Drag",
            "",
            &[Action::Drag {
                from_x: 0,
                from_y: 0,
                to_x: 99_999,
                to_y: 0
            }]
        )
        .is_err());
        assert!(validate_routine("Still", "", &[Action::Scroll { dx: 0, dy: 0 }]).is_err());
        // The exact pointer sentinel is allowed.
        assert!(validate_routine("Here", "", &[Action::Click { x: -1, y: -1 }]).is_ok());
    }

    #[test]
    fn book_cap_refuses_never_evicts_and_export() {
        let mut book = RoutineBook::new();
        for i in 0..ROUTINE_CAP {
            book.add(
                &format!("Routine {i}"),
                "",
                &[Action::Scroll { dx: 0, dy: 5 }],
            )
            .expect("add");
        }
        assert!(book
            .add("One more", "", &[Action::Scroll { dx: 0, dy: 5 }])
            .is_err());
        assert_eq!(book.len(), ROUTINE_CAP);
        assert_eq!(book.routines().next().expect("first").name, "Routine 0");

        let text = book.export_text();
        assert!(text.contains("Routine 0"));
        assert!(text.contains("scroll down"));
        assert!(text.contains("Saving is not consent"));
        let json = book.export_json();
        assert!(json.contains("\"version\":1"));
        assert!(json.contains("\"count\":20"));
        assert!(json.contains("\"auto_run\":false"));
        assert!(json.contains("\"import_revalidates\":true"));
        assert!(json.contains("\"schedule_auto_run\":false"));
        assert!(json.contains("\"line\":\"scroll down\""));

        assert_eq!(book.clear(), ROUTINE_CAP);
        assert!(book.is_empty());
        assert!(book.export_text().contains("no routines saved"));
    }

    #[test]
    fn import_revalidates_atomically() {
        let mut book = RoutineBook::new();
        // Risk is recomputed: screenshot marks needs_confirmation
        // whatever an export claimed (claims are not even inputs).
        let n = book
            .import_routines(&[
                ("Capture".into(), "".into(), vec![Action::Screenshot]),
                (
                    "Morning setup".into(),
                    "".into(),
                    vec![Action::OpenApp {
                        name: "Notes".into(),
                    }],
                ),
            ])
            .expect("import");
        assert_eq!(n, 2);
        let first = book.routines().next().expect("first");
        assert!(first.needs_confirmation);
        assert_eq!(first.highest_risk(), Risk::Confirm);
        assert_eq!(first.id, 1);

        // Atomic: secret second routine, duplicate (in-file and
        // vs book) — nothing new is stored.
        for inputs in [
            vec![
                (
                    "Ok".to_string(),
                    "".to_string(),
                    vec![Action::Scroll { dx: 0, dy: 5 }],
                ),
                (
                    "Bad".to_string(),
                    "".to_string(),
                    vec![Action::Type {
                        text: "password hunter2".into(),
                    }],
                ),
            ],
            vec![
                (
                    "Twin".to_string(),
                    "".to_string(),
                    vec![Action::Scroll { dx: 0, dy: 5 }],
                ),
                (
                    "twin".to_string(),
                    "".to_string(),
                    vec![Action::Scroll { dx: 0, dy: -5 }],
                ),
            ],
            vec![(
                "capture".to_string(),
                "".to_string(),
                vec![Action::Scroll { dx: 0, dy: 5 }],
            )],
        ] {
            assert!(book.import_routines(&inputs).is_err());
            assert_eq!(book.len(), 2, "refused import stores nothing");
        }
        // Empty import is a no-op; over-cap import stores nothing.
        assert_eq!(book.import_routines(&[]).expect("empty"), 0);
        let many: Vec<(String, String, Vec<Action>)> = (0..ROUTINE_CAP)
            .map(|i| {
                (
                    format!("R{i}"),
                    "".to_string(),
                    vec![Action::Scroll { dx: 0, dy: 5 }],
                )
            })
            .collect();
        assert!(book.import_routines(&many).is_err());
        assert_eq!(book.len(), 2);
    }

    #[test]
    fn policy_constants_and_lines() {
        let auto_run = ROUTINE_AUTO_RUN;
        assert!(!auto_run);
        assert_eq!(ROUTINE_CAP, 20);
        assert_eq!(MAX_ROUTINE_STEPS, 20);
        for (en, mm) in routine_policy_lines() {
            assert!(!en.is_empty() && !mm.is_empty());
        }
    }
}
