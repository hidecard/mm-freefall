//! The safety gate. Every action line passes through [`classify`]
//! before any executor may perform it.
//!
//! Rules, in order (first match wins):
//!
//! 1. **Bounds** — a click/drag endpoint outside the screen (or a
//!    negative coordinate other than the `-1 -1` pointer sentinel)
//!    is refused: the planner is looking at a different screen than
//!    the one it would touch.
//! 2. **Passwords** — typing into a password/PIN field is always
//!    refused. The user types secrets themselves; the agent never
//!    sees, stores, or enters them. Speaking a secret aloud is
//!    refused too.
//! 3. **Secret-shaped text** — typing text like "password is …",
//!    "otp is …", an API key, or a 16-digit card number is refused.
//! 4. **Screenshot** — capturing the screen to show or send is
//!    always confirmed: it can contain anything the user can see,
//!    including other apps' private content.
//! 5. **Consequential wording** — if the visible context (button
//!    label, dialog text, step description) or the action itself
//!    says send / delete / pay / submit / transfer / purchase …
//!    (English or Burmese), a click/press/type needs explicit user
//!    confirmation first.
//! 6. Everything else is safe.
//!
//! `say`, `wait`, `scroll` and `open` do not change the user's data
//! (`screenshot` changes nothing either, but rule 4 still applies),
//! so context wording alone never blocks them (rule 2 still applies
//! to `say`). The gate is a heuristic seatbelt, not a proof: it
//! reads wording, so a button labelled with an icon only can slip
//! past rule 4. Modes and user confirmation remain the real control.

use crate::action::Action;

/// Gate verdict for one action.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Risk {
    Safe,
    Confirm,
    Refuse,
}

impl Risk {
    pub fn as_str(&self) -> &'static str {
        match self {
            Risk::Safe => "SAFE",
            Risk::Confirm => "CONFIRM",
            Risk::Refuse => "REFUSE",
        }
    }
}

/// Screen size in pixels, for bounds checking.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ScreenBounds {
    pub width: i32,
    pub height: i32,
}

impl ScreenBounds {
    pub fn new(width: i32, height: i32) -> ScreenBounds {
        ScreenBounds { width, height }
    }
    pub fn contains(&self, x: i32, y: i32) -> bool {
        x >= 0 && y >= 0 && x < self.width && y < self.height
    }
}

/// A gate verdict with the reason in plain English and Burmese, so
/// the UI can explain itself in the user's language.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GateDecision {
    pub risk: Risk,
    pub reason_en: String,
    pub reason_mm: String,
}

impl GateDecision {
    fn new(risk: Risk, en: &str, mm: &str) -> GateDecision {
        GateDecision {
            risk,
            reason_en: en.to_string(),
            reason_mm: mm.to_string(),
        }
    }
    pub fn allowed_without_confirmation(&self) -> bool {
        self.risk == Risk::Safe
    }
}

/// Words that make a consequential action need confirmation.
/// Matched as whole words (English) or substrings (Burmese, which
/// has no word spaces to rely on).
pub const RISKY_WORDS: &[&str] = &[
    "send",
    "delete",
    "pay",
    "payment",
    "submit",
    "transfer",
    "purchase",
    "buy",
    "checkout",
    "erase",
    "destroy",
    "withdraw",
    "deposit",
    "confirm order",
    "place order",
    "pay now",
    "send money",
    "ဖျက်",
    "ငွေပေး",
    "ငွေလွှဲ",
    "ပေးပို့",
    "ဝယ်ယူ",
    "အတည်ပြု",
];

const PASSWORD_CONTEXT: &[&str] = &[
    "password",
    "passcode",
    "pin field",
    "enter pin",
    "otp field",
    "စကားဝှက်",
    "ပင်နံပါတ်",
];

const SECRET_PATTERNS: &[&str] = &[
    "password is",
    "password:",
    "my password",
    "passcode is",
    "otp is",
    "pin is",
    "api key",
    "api_key",
    "secret key",
    "private key",
    "စကားဝှက်က",
    "စကားဝှက်မှာ",
];

/// True if `text` contains risky wording (shared with the decider).
pub fn contains_risky_wording(text: &str) -> Option<&'static str> {
    let lower = text.to_ascii_lowercase();
    let words: Vec<&str> = lower
        .split(|c: char| !c.is_alphanumeric() && (c as u32) < 128)
        .filter(|w| !w.is_empty())
        .collect();
    for risky in RISKY_WORDS {
        if risky.is_ascii() && !risky.contains(' ') {
            if words.iter().any(|w| w == risky) {
                return Some(risky);
            }
        } else if lower.contains(risky) {
            return Some(risky);
        }
    }
    None
}

fn contains_any(text_lower: &str, needles: &[&str]) -> bool {
    needles.iter().any(|n| text_lower.contains(n))
}

/// Does this text look like it carries a secret value?
fn secret_shaped(text: &str) -> bool {
    let lower = text.to_ascii_lowercase();
    if contains_any(&lower, SECRET_PATTERNS) {
        return true;
    }
    // 16-digit card number, optionally grouped by spaces/dashes.
    let digits: String = text.chars().filter(|c| c.is_ascii_digit()).collect();
    let only_card_chars = text
        .chars()
        .all(|c| c.is_ascii_digit() || c == ' ' || c == '-');
    only_card_chars && digits.len() == 16
}

/// Classify one action. `context_text` is whatever the planner saw:
/// the target's label, nearby dialog text, or the step description.
/// `bounds` is the real screen size when known; negative coordinates
/// are refused even without it (except the `-1 -1` sentinel).
pub fn classify(action: &Action, context_text: &str, bounds: Option<ScreenBounds>) -> GateDecision {
    let context = context_text.to_ascii_lowercase();

    // 1. Bounds.
    let points: Vec<(i32, i32)> = match action {
        Action::Click { x, y } => vec![(*x, *y)],
        Action::Drag {
            from_x,
            from_y,
            to_x,
            to_y,
        } => vec![(*from_x, *from_y), (*to_x, *to_y)],
        _ => vec![],
    };
    for (x, y) in points {
        if (x, y) == (-1, -1) {
            continue; // current-pointer sentinel
        }
        let outside = match bounds {
            Some(b) => !b.contains(x, y),
            None => x < 0 || y < 0,
        };
        if outside {
            return GateDecision::new(
                Risk::Refuse,
                "coordinates are outside the screen",
                "နေရာက မျက်နှာပြင်အပြင်ဘက်မှာ ရှိနေပါတယ်",
            );
        }
    }

    // 2. Password entry / speaking secrets: always refuse.
    let password_context = contains_any(&context, PASSWORD_CONTEXT);
    match action {
        Action::Type { .. } if password_context => {
            return GateDecision::new(
                Risk::Refuse,
                "typing into a password field is never done by the agent; please type it yourself",
                "စကားဝှက်ကို ကိုယ်တိုင်သာ ရိုက်ထည့်ပါ၊ agent က မရိုက်ပေးပါ",
            );
        }
        Action::Press { keys } if password_context && keys.ends_with("enter") => {
            return GateDecision::new(
                Risk::Refuse,
                "submitting a password is never done by the agent",
                "စကားဝှက် တင်သွင်းတာကို agent က မလုပ်ပါ",
            );
        }
        Action::Say { text } if secret_shaped(text) => {
            return GateDecision::new(
                Risk::Refuse,
                "that sounds like a secret; it will not be spoken aloud",
                "ဒါက လျှို့ဝှက်ချက်ပုံစံဖြစ်လို့ အသံထွက် မပြောပါ",
            );
        }
        _ => {}
    }

    // 3. Secret-shaped typed text.
    if let Action::Type { text } = action {
        if secret_shaped(text) {
            return GateDecision::new(
                Risk::Refuse,
                "the text looks like a password, code, key or card number; it will not be typed",
                "ဒီစာသားက စကားဝှက်/ကုဒ်/ကတ်နံပါတ်ပုံစံဖြစ်လို့ မရိုက်ထည့်ပါ",
            );
        }
        if text.to_ascii_lowercase().contains("password") || text.contains("စကားဝှက်")
        {
            return GateDecision::new(
                Risk::Confirm,
                "the text mentions a password; confirm before typing it",
                "စာသားထဲမှာ စကားဝှက်အကြောင်း ပါနေပါတယ်၊ အတည်ပြုပေးပါ",
            );
        }
    }

    // 4. Screenshot: capturing the screen to show/send is sensitive
    //    even though it changes nothing on the device.
    if matches!(action, Action::Screenshot) {
        return GateDecision::new(
            Risk::Confirm,
            "a screenshot captures everything on screen and may be sent to a planner; confirm first",
            "screenshot က မျက်နှာပြင်ပေါ်က အရာအားလုံးကို ရိုက်ယူပြီး ပို့နိုင်ပါတယ်၊ အရင် အတည်ပြုပေးပါ",
        );
    }

    // 5. Consequential wording on a consequential action.
    let consequential = matches!(
        action,
        Action::Click { .. } | Action::Press { .. } | Action::Type { .. } | Action::Drag { .. }
    );
    if consequential {
        let payload = match action {
            Action::Type { text } => text.as_str(),
            Action::Press { keys } => keys.as_str(),
            _ => "",
        };
        if let Some(word) =
            contains_risky_wording(context_text).or_else(|| contains_risky_wording(payload))
        {
            return GateDecision::new(
                Risk::Confirm,
                &format!("this looks like it will \"{word}\"; confirm before doing it"),
                "ဒီလုပ်ဆောင်ချက်က အရေးကြီးနိုင်ပါတယ်၊ မလုပ်ခင် အတည်ပြုပေးပါ",
            );
        }
        if let Action::Press { keys } = action {
            if keys == "cmd+q" || keys == "alt+f4" || keys.contains("shift+delete") {
                return GateDecision::new(
                    Risk::Confirm,
                    "this key chord closes or permanently deletes; confirm first",
                    "ဒီ key က ပိတ်တာ/အပြီးဖျက်တာ ဖြစ်နိုင်ပါတယ်၊ အတည်ပြုပေးပါ",
                );
            }
        }
    }

    // 6. Safe.
    GateDecision::new(Risk::Safe, "no risk found", "အန္တရာယ် မတွေ့ပါ")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bounds() -> Option<ScreenBounds> {
        Some(ScreenBounds::new(1920, 1080))
    }

    #[test]
    fn password_entry_always_refused() {
        let a = Action::Type {
            text: "hunter2".into(),
        };
        assert_eq!(classify(&a, "Password field", bounds()).risk, Risk::Refuse);
        assert_eq!(classify(&a, "စကားဝှက် ရိုက်ထည့်ပါ", bounds()).risk, Risk::Refuse);
        let enter = Action::Press {
            keys: "enter".into(),
        };
        assert_eq!(classify(&enter, "password", bounds()).risk, Risk::Refuse);
        // Clicking the field itself is fine; only entry is refused.
        let click = Action::Click { x: 10, y: 10 };
        assert_eq!(
            classify(&click, "Password field", bounds()).risk,
            Risk::Safe
        );
    }

    #[test]
    fn risky_wording_needs_confirmation() {
        let click = Action::Click { x: 100, y: 100 };
        for ctx in [
            "Send button",
            "Delete account",
            "Pay now",
            "Submit form",
            "Transfer money",
            "ဖျက်ပစ်ရန်",
        ] {
            assert_eq!(
                classify(&click, ctx, bounds()).risk,
                Risk::Confirm,
                "ctx: {ctx}"
            );
        }
        // "sender" is not "send".
        assert_eq!(classify(&click, "sender name", bounds()).risk, Risk::Safe);
        // Scrolling past a Send button is not sending.
        let scroll = Action::Scroll { dx: 0, dy: 5 };
        assert_eq!(
            classify(&scroll, "Send button below", bounds()).risk,
            Risk::Safe
        );
    }

    #[test]
    fn out_of_bounds_refused_sentinel_allowed() {
        assert_eq!(
            classify(&Action::Click { x: 5000, y: 10 }, "", bounds()).risk,
            Risk::Refuse
        );
        assert_eq!(
            classify(&Action::Click { x: -5, y: 10 }, "", None).risk,
            Risk::Refuse
        );
        assert_eq!(
            classify(&Action::Click { x: -1, y: -1 }, "", bounds()).risk,
            Risk::Safe
        );
        let drag = Action::Drag {
            from_x: 0,
            from_y: 0,
            to_x: 1920,
            to_y: 10,
        };
        assert_eq!(classify(&drag, "", bounds()).risk, Risk::Refuse);
    }

    #[test]
    fn secret_shaped_text_refused() {
        for text in [
            "password is hunter2",
            "my otp is 123456",
            "4111 1111 1111 1111",
            "api key abc",
        ] {
            let a = Action::Type { text: text.into() };
            assert_eq!(
                classify(&a, "", bounds()).risk,
                Risk::Refuse,
                "text: {text}"
            );
        }
        let say = Action::Say {
            text: "your password is hunter2".into(),
        };
        assert_eq!(classify(&say, "", bounds()).risk, Risk::Refuse);
        let mention = Action::Type {
            text: "I forgot my password hint".into(),
        };
        // "my password" is a secret pattern -> refuse; plain mention confirms.
        assert_eq!(classify(&mention, "", bounds()).risk, Risk::Refuse);
        let plain = Action::Type {
            text: "password recovery steps".into(),
        };
        assert_eq!(classify(&plain, "", bounds()).risk, Risk::Confirm);
    }

    #[test]
    fn screenshot_always_confirms() {
        // Even with innocent context, and even though it changes
        // nothing on the device: it captures and may send the screen.
        for ctx in ["", "Settings", "take a screenshot", "screenshot ရိုက်ပါ"] {
            let d = classify(&Action::Screenshot, ctx, bounds());
            assert_eq!(d.risk, Risk::Confirm, "ctx: {ctx}");
            assert!(!d.reason_en.is_empty() && !d.reason_mm.is_empty());
        }
    }

    #[test]
    fn ordinary_actions_safe_with_bilingual_reasons() {
        let d = classify(&Action::Click { x: 1, y: 2 }, "Settings", bounds());
        assert_eq!(d.risk, Risk::Safe);
        assert!(d.allowed_without_confirmation());
        assert!(!d.reason_en.is_empty() && !d.reason_mm.is_empty());
    }
}
