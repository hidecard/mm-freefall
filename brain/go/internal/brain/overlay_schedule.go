package brain

import "net/http"

// Overlay + schedule policy (Phase 12, v1.2.0).
//
// The app may show a floating overlay and may keep a schedule /
// reminder for a routine. Neither surface is consent, and neither
// may ever start work by itself:
//
//   - Overlay is display and explicit user control only. It needs
//     the user's own opt-in plus the OS overlay permission; denied
//     or unknown permission means no floating window (the in-app
//     companion still works) and never a guessed grant. Showing,
//     hiding, minimising or timing out an overlay confirms nothing:
//     a risky step still waits for an explicit confirmation, and
//     no answer is never treated as yes.
//   - A schedule is a reminder, never a trigger. Creating or
//     editing one is not consent. When the time arrives the only
//     allowed outcome is a prompt/reminder; a missed or ignored
//     prompt does nothing and never catches up later. Running the
//     routine still needs the user to explicitly confirm now,
//     choose a fresh mode, and pass the safety gate step by step
//     (risky steps confirm again) through POST /v1/execute.
//
// The brain serves this policy read-only so every client states the
// same rules; it stores no schedule and draws no overlay. The same
// decisions are mirrored in Rust (overlay_schedule.rs) and for
// humans in zepa/overlay-schedule.zp; keep them in sync.

// OverlaySchedulePolicy is the policy as served by
// GET /v1/policy/overlay-schedule.
type OverlaySchedulePolicy struct {
	OverlayOptInOnly       bool   `json:"overlay_opt_in_only"`
	OverlayPermission      string `json:"overlay_permission"` // granted-required; denied/unknown = in-app only
	OverlayGrantsConsent   bool   `json:"overlay_grants_consent"`
	OverlayTimeoutConfirms bool   `json:"overlay_timeout_confirms"`
	ScheduleIsReminderOnly bool   `json:"schedule_is_reminder_only"`
	ScheduleAutoRun        bool   `json:"schedule_auto_run"`
	ScheduleMissedCatchUp  bool   `json:"schedule_missed_catch_up"`
	RunNeedsFreshConfirm   bool   `json:"run_needs_fresh_confirmation"`
	RunNeedsFreshMode      bool   `json:"run_needs_fresh_mode"`
	RiskyStepsConfirmAgain bool   `json:"risky_steps_confirm_again"`
	PolicyEN               string `json:"policy_en"`
	PolicyMM               string `json:"policy_mm"`
}

// CurrentOverlaySchedulePolicy returns the one policy every
// surface follows.
func CurrentOverlaySchedulePolicy() OverlaySchedulePolicy {
	return OverlaySchedulePolicy{
		OverlayOptInOnly:       true,
		OverlayPermission:      "granted-required",
		OverlayGrantsConsent:   false,
		OverlayTimeoutConfirms: false,
		ScheduleIsReminderOnly: true,
		ScheduleAutoRun:        false,
		ScheduleMissedCatchUp:  false,
		RunNeedsFreshConfirm:   true,
		RunNeedsFreshMode:      true,
		RiskyStepsConfirmAgain: true,
		PolicyEN:               "The overlay is opt-in display/control only and needs the OS overlay permission: denied or unknown means no floating window (in-app companion only), never a guessed grant. Showing, hiding or timing out the overlay is not consent and never confirms a risky step. A schedule is a reminder only, never a trigger: when its time arrives it may only prompt you, a missed or ignored prompt does nothing and never catches up, and creating a schedule is not consent. Running still needs your explicit confirmation now, a fresh mode, and the safety gate on every step, with risky steps asking again.",
		PolicyMM:               "Overlay က ကိုယ်တိုင် ဖွင့်မှသာ ပြတဲ့/ထိန်းတဲ့ မျက်နှာပြင်သက်သက်ဖြစ်ပြီး OS overlay permission လိုပါတယ်: ငြင်းထားရင် သို့မဟုတ် မသိရင် floating window မပြပါ (app ထဲက အဖော်ပဲ ရှိမယ်)၊ ခွင့်ပြုထားတယ်လို့ မှန်းမယူပါ။ Overlay ပြတာ၊ ဖျောက်တာ၊ အချိန်ကုန်တာက ခွင့်ပြုတာ မဟုတ်ပါ၊ အန္တရာယ်ရှိတဲ့ step ကို ဘယ်တော့မှ အတည်မပြုပါ။ Schedule က သတိပေးရုံပဲ ဖြစ်ပြီး ဘယ်တော့မှ အလိုအလျောက် မစပါ: အချိန်ရောက်ရင် မေးရုံပဲ မေးနိုင်တယ်၊ လွတ်သွားရင်/လျစ်လျူရှုရင် ဘာမှ မလုပ်ဘဲ နောက်မှ လိုက်မလုပ်ပါ၊ schedule ဖန်တီးတာကလည်း ခွင့်ပြုတာ မဟုတ်ပါ။ Run ရင် အခု ကိုယ်တိုင် အတည်ပြုရပြီး mode အသစ် ရွေးကာ step တိုင်းကို safety gate ဖြတ်ရမယ်၊ အန္တရာယ်ရှိတဲ့ step တွေက ထပ်မေးပါတယ်။",
	}
}

// OverlayDecision is the pure overlay verdict every surface
// shares. permission is granted | denied | unknown (anything else
// is treated as unknown, never as granted).
func OverlayDecision(userOptedIn bool, permission string) string {
	if !userOptedIn {
		return "overlay_off_not_opted_in"
	}
	switch permission {
	case "granted":
		return "overlay_may_show_display_only"
	case "denied":
		return "overlay_blocked_permission_denied_in_app_only"
	default:
		return "overlay_blocked_permission_unknown_in_app_only"
	}
}

// ScheduleDecision is the pure schedule verdict. A due schedule
// only ever prompts; execution is reachable solely through an
// explicit fresh confirmation in an acting mode, and a routine
// that needs confirmation still needs the risky confirmation too.
// Dry-run/guide never execute, whatever the schedule says.
func ScheduleDecision(due, userConfirmedNow bool, mode Mode, routineNeedsConfirmation, confirmedRisky bool) string {
	if !due {
		return "reminder_not_due_nothing_happens"
	}
	if !userConfirmedNow {
		return "prompt_only_never_auto_run"
	}
	switch mode {
	case ModeDryRun:
		return "dry-run"
	case ModeGuide:
		return "guide"
	case ModeBackground, ModeDrive:
		if routineNeedsConfirmation && !confirmedRisky {
			return "needs_confirmation"
		}
		return "execute_via_gate"
	default:
		return "refused_unknown_mode"
	}
}

// handleOverlaySchedulePolicy serves the read-only policy. It
// stores no schedule, draws no overlay and runs nothing.
func (s *Server) handleOverlaySchedulePolicy(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"policy": CurrentOverlaySchedulePolicy(),
	})
}
