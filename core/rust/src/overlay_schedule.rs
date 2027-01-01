//! Overlay + schedule policy (Phase 12, v1.2.0).
//!
//! The app may show a floating overlay and may keep a schedule /
//! reminder for a routine. Neither surface is consent, and
//! neither may ever start work by itself — the pure mirror of
//! the Go brain (`overlay_schedule.go`,
//! `GET /v1/policy/overlay-schedule`) and
//! `zepa/overlay-schedule.zp`:
//!
//! 1. **Overlay is display/control only.** It needs the user's
//!    own opt-in plus the OS overlay permission; denied or
//!    unknown permission means no floating window (the in-app
//!    companion still works) and never a guessed grant.
//! 2. **Visibility is not consent.** Showing, hiding, minimising
//!    or timing out an overlay confirms nothing; a risky step
//!    still waits for an explicit confirmation, and no answer is
//!    never treated as yes ([`OVERLAY_TIMEOUT_CONFIRMS`] is false).
//! 3. **A schedule is a reminder, never a trigger.** Creating or
//!    editing one is not consent. When the time arrives the only
//!    allowed outcome is a prompt; a missed or ignored prompt
//!    does nothing and never catches up later
//!    ([`SCHEDULE_AUTO_RUN`] and [`SCHEDULE_MISSED_CATCH_UP`] are
//!    false).
//! 4. **Running is always fresh.** Explicit confirmation now, a
//!    fresh mode (dry-run/guide never execute), and the safety
//!    gate on every step, with risky steps confirming again.
//!
//! Pure rules, std only. This module draws nothing, stores no
//! schedule and executes nothing.

use crate::mode::Mode;

/// A schedule never runs a routine by itself.
pub const SCHEDULE_AUTO_RUN: bool = false;

/// A missed/ignored schedule prompt never catches up later.
pub const SCHEDULE_MISSED_CATCH_UP: bool = false;

/// An overlay timeout (or hiding it) never confirms a step.
pub const OVERLAY_TIMEOUT_CONFIRMS: bool = false;

/// The overlay verdict every surface shares. `permission` is
/// `"granted" | "denied" | "unknown"`; anything else is treated
/// as unknown, never as granted.
pub fn overlay_decision(user_opted_in: bool, permission: &str) -> &'static str {
    if !user_opted_in {
        return "overlay_off_not_opted_in";
    }
    match permission {
        "granted" => "overlay_may_show_display_only",
        "denied" => "overlay_blocked_permission_denied_in_app_only",
        _ => "overlay_blocked_permission_unknown_in_app_only",
    }
}

/// The schedule verdict. A due schedule only ever prompts;
/// execution is reachable solely through an explicit fresh
/// confirmation in an acting mode, and a routine that needs
/// confirmation still needs the risky confirmation too.
pub fn schedule_decision(
    due: bool,
    user_confirmed_now: bool,
    mode: Mode,
    routine_needs_confirmation: bool,
    confirmed_risky: bool,
) -> &'static str {
    if !due {
        return "reminder_not_due_nothing_happens";
    }
    if !user_confirmed_now {
        return "prompt_only_never_auto_run";
    }
    match mode {
        Mode::DryRun => "dry-run",
        Mode::Guide => "guide",
        Mode::Background | Mode::Drive => {
            if routine_needs_confirmation && !confirmed_risky {
                "needs_confirmation"
            } else {
                "execute_via_gate"
            }
        }
    }
}

/// The policy in plain words, English and Burmese, for UI/CLI use.
pub fn overlay_schedule_policy_lines() -> [(&'static str, &'static str); 4] {
    [
        (
            "The overlay is opt-in display/control only and needs the OS overlay permission: denied or unknown means no floating window (in-app companion only), never a guessed grant.",
            "Overlay က ကိုယ်တိုင် ဖွင့်မှသာ ပြတဲ့/ထိန်းတဲ့ မျက်နှာပြင်သက်သက်ဖြစ်ပြီး OS overlay permission လိုပါတယ်: ငြင်းထားရင် သို့မဟုတ် မသိရင် floating window မပြပါ (app ထဲက အဖော်ပဲ ရှိမယ်)၊ ခွင့်ပြုထားတယ်လို့ မှန်းမယူပါ။",
        ),
        (
            "Showing, hiding or timing out the overlay is not consent and never confirms a risky step; no answer is never yes.",
            "Overlay ပြတာ၊ ဖျောက်တာ၊ အချိန်ကုန်တာက ခွင့်ပြုတာ မဟုတ်ပါ၊ အန္တရာယ်ရှိတဲ့ step ကို ဘယ်တော့မှ အတည်မပြုပါ၊ အဖြေမပေးတာက ဟုတ်ကဲ့ မဟုတ်ပါ။",
        ),
        (
            "A schedule is a reminder only, never a trigger: at its time it may only prompt you, a missed or ignored prompt does nothing and never catches up, and creating a schedule is not consent.",
            "Schedule က သတိပေးရုံပဲ ဖြစ်ပြီး ဘယ်တော့မှ အလိုအလျောက် မစပါ: အချိန်ရောက်ရင် မေးရုံပဲ မေးနိုင်တယ်၊ လွတ်သွားရင်/လျစ်လျူရှုရင် ဘာမှ မလုပ်ဘဲ နောက်မှ လိုက်မလုပ်ပါ၊ schedule ဖန်တီးတာကလည်း ခွင့်ပြုတာ မဟုတ်ပါ။",
        ),
        (
            "Running still needs your explicit confirmation now, a fresh mode, and the safety gate on every step, with risky steps asking again.",
            "Run ရင် အခု ကိုယ်တိုင် အတည်ပြုရပြီး mode အသစ် ရွေးကာ step တိုင်းကို safety gate ဖြတ်ရမယ်၊ အန္တရာယ်ရှိတဲ့ step တွေက ထပ်မေးပါတယ်။",
        ),
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn overlay_never_guesses_permission() {
        assert_eq!(
            overlay_decision(false, "granted"),
            "overlay_off_not_opted_in"
        );
        assert_eq!(
            overlay_decision(true, "granted"),
            "overlay_may_show_display_only"
        );
        assert_eq!(
            overlay_decision(true, "denied"),
            "overlay_blocked_permission_denied_in_app_only"
        );
        for p in ["unknown", "", "yes"] {
            assert_eq!(
                overlay_decision(true, p),
                "overlay_blocked_permission_unknown_in_app_only"
            );
        }
        let timeout_confirms = OVERLAY_TIMEOUT_CONFIRMS;
        assert!(!timeout_confirms);
    }

    #[test]
    fn schedule_never_auto_runs() {
        let (auto_run, catch_up) = (SCHEDULE_AUTO_RUN, SCHEDULE_MISSED_CATCH_UP);
        assert!(!auto_run && !catch_up);
        for mode in [Mode::DryRun, Mode::Guide, Mode::Background, Mode::Drive] {
            assert_eq!(
                schedule_decision(true, false, mode, false, true),
                "prompt_only_never_auto_run"
            );
        }
        assert_eq!(
            schedule_decision(false, true, Mode::Drive, false, true),
            "reminder_not_due_nothing_happens"
        );
        assert_eq!(
            schedule_decision(true, true, Mode::DryRun, false, false),
            "dry-run"
        );
        assert_eq!(
            schedule_decision(true, true, Mode::Guide, false, false),
            "guide"
        );
        assert_eq!(
            schedule_decision(true, true, Mode::Drive, true, false),
            "needs_confirmation"
        );
        assert_eq!(
            schedule_decision(true, true, Mode::Drive, true, true),
            "execute_via_gate"
        );
        assert_eq!(
            schedule_decision(true, true, Mode::Background, false, false),
            "execute_via_gate"
        );
    }

    #[test]
    fn policy_lines_en_mm() {
        for (en, mm) in overlay_schedule_policy_lines() {
            assert!(!en.is_empty() && !mm.is_empty());
        }
    }
}
