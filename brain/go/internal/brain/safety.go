package brain

import "strings"

// The safety gate is deliberately boring and predictable:
//
//   - Typing a password, PIN, or one-time code is always refused. The
//     person types secrets themselves; the brain never does.
//   - Steps that send, delete, pay, or submit are high risk and need an
//     explicit confirmation in the execute request.
//   - dry-run and guide modes never execute anything.
//   - background and drive may execute low/medium steps, and high steps
//     only when the request confirms them.

// secretWords mark text that is, or asks for, a secret. Matching is
// case-insensitive substring matching over the request context and the
// action's own text.
var secretWords = []string{
	"password", "passcode", "pin code", "otp", "one-time code",
	"one time code", "verification code", "secret key",
	"စကားဝှက်", // password
}

// riskyWords mark steps with real-world side effects.
var riskyWords = []string{
	"send", "delete", "remove", "pay", "payment", "submit",
	"transfer", "checkout", "buy now", "place order", "confirm order",
	"erase", "uninstall", "format",
	"ပို့ပါ", "ပို့လိုက်", // send it
	"ဖျက်",             // delete
	"ငွေချေ", "ပေးချေ", // pay
	"လွှဲ", // transfer (money)
}

func containsAny(haystack string, needles []string) (string, bool) {
	lower := strings.ToLower(haystack)
	for _, n := range needles {
		if strings.Contains(lower, strings.ToLower(n)) {
			return n, true
		}
	}
	return "", false
}

// IsSecretText reports whether text looks like a secret being entered,
// e.g. "password: hunter2" or "my otp is 123456". Merely mentioning the
// word in a sentence to type ("the password field is empty") is not
// treated as entry; an assignment shape is required.
func IsSecretText(text string) bool {
	lower := strings.ToLower(strings.TrimSpace(text))
	for _, w := range secretWords {
		lw := strings.ToLower(w)
		if strings.HasPrefix(lower, lw+" ") ||
			strings.HasPrefix(lower, lw+":") ||
			strings.HasPrefix(lower, lw+"=") ||
			strings.Contains(lower, lw+" is ") ||
			strings.Contains(lower, lw+": ") {
			return true
		}
	}
	return false
}

// Classify judges one action. context is the original user request when
// known ("" otherwise); a secret mentioned in the context makes any
// type action in the same plan blocked, because that is exactly the
// "type my password" shape.
func Classify(a Action, context string) Risk {
	switch a.Kind {
	case ActionType:
		if IsSecretText(a.Text) {
			return RiskBlocked
		}
		if _, hit := containsAny(context, secretWords); hit {
			return RiskBlocked
		}
		if _, hit := containsAny(a.Text, riskyWords); hit {
			// Typing the word "send" is not sending, but a plan that
			// types a risky instruction is worth a human look.
			return RiskMedium
		}
		return RiskLow
	case ActionClick:
		// The label is what the button says, when the planner knows it.
		if _, hit := containsAny(a.Text, riskyWords); hit {
			return RiskHigh
		}
		if _, hit := containsAny(context, riskyWords); hit {
			return RiskHigh
		}
		return RiskLow
	case ActionPress:
		keys := strings.ToLower(a.Keys)
		if strings.Contains(keys, "delete") || strings.Contains(keys, "backspace") {
			return RiskHigh
		}
		if _, hit := containsAny(context, riskyWords); hit {
			// Enter after "send it" is the sending step.
			return RiskHigh
		}
		if strings.Contains(keys, "enter") || strings.Contains(keys, "return") {
			return RiskMedium
		}
		return RiskLow
	case ActionScreenshot:
		// Capturing the screen to show or send is sensitive: always
		// confirm, mirroring the Rust core gate.
		return RiskHigh
	case ActionOpenApp:
		return RiskLow
	case ActionScroll, ActionWait, ActionSay:
		return RiskLow
	case ActionDrag:
		return RiskMedium
	}
	return RiskHigh
}

// Decision is the gate's verdict for one action in one mode.
type Decision string

const (
	DecisionExecute           Decision = "execute"
	DecisionDryRun            Decision = "dry-run"
	DecisionGuide             Decision = "guide"
	DecisionNeedsConfirmation Decision = "needs_confirmation"
	DecisionRefused           Decision = "refused"
)

// Gate decides what may happen to one action. confirmedRisky is the
// explicit confirmation flag from the execute request; context is the
// original user request when known.
func Gate(mode Mode, a Action, confirmedRisky bool, context string) (Decision, Risk, string) {
	risk := Classify(a, context)
	if risk == RiskBlocked {
		return DecisionRefused, risk,
			"refused: the brain never types passwords, PINs, or one-time codes; type secrets yourself"
	}
	if !mode.Valid() {
		return DecisionRefused, risk, "refused: unknown mode " + string(mode)
	}
	switch mode {
	case ModeDryRun:
		return DecisionDryRun, risk, "dry-run: recorded only, nothing executed"
	case ModeGuide:
		return DecisionGuide, risk, "guide: step shown for you to do yourself, nothing executed"
	}
	// background and drive reach here.
	if risk == RiskHigh && !confirmedRisky {
		return DecisionNeedsConfirmation, risk,
			"this step can send, delete, pay, or submit; confirm it explicitly to run it"
	}
	return DecisionExecute, risk, ""
}
