package brain

import (
	"context"
	"testing"
)

func TestGateRefusesPasswordsAlways(t *testing.T) {
	secret := Action{Kind: ActionType, Text: "password: hunter2"}
	for _, mode := range []Mode{ModeDryRun, ModeGuide, ModeBackground, ModeDrive} {
		decision, risk, _ := Gate(mode, secret, true, "")
		if decision != DecisionRefused || risk != RiskBlocked {
			t.Errorf("mode %s: decision=%s risk=%s, want refused/blocked", mode, decision, risk)
		}
	}
	// Context shape: "type my password" with the secret as the text.
	decision, _, _ := Gate(ModeDrive,
		Action{Kind: ActionType, Text: "hunter2"}, true, "type my password")
	if decision != DecisionRefused {
		t.Errorf("password context: decision=%s, want refused", decision)
	}
	// Merely typing a sentence about passwords is allowed.
	if got := Classify(Action{Kind: ActionType, Text: "the password field is empty"}, ""); got == RiskBlocked {
		t.Error("mentioning passwords in a sentence must not be blocked")
	}
}

func TestGateRiskyNeedsConfirmation(t *testing.T) {
	send := Action{Kind: ActionClick, X: 10, Y: 10, Text: "Send"}
	decision, risk, _ := Gate(ModeDrive, send, false, "")
	if decision != DecisionNeedsConfirmation || risk != RiskHigh {
		t.Errorf("unconfirmed send: decision=%s risk=%s", decision, risk)
	}
	decision, _, _ = Gate(ModeDrive, send, true, "")
	if decision != DecisionExecute {
		t.Errorf("confirmed send: decision=%s, want execute", decision)
	}
	decision, _, _ = Gate(ModeBackground,
		Action{Kind: ActionPress, Keys: "enter"}, false, "send it now")
	if decision != DecisionNeedsConfirmation {
		t.Errorf("enter after 'send it': decision=%s, want needs_confirmation", decision)
	}
	decision, _, _ = Gate(ModeDrive,
		Action{Kind: ActionClick, X: 10, Y: 10, Text: "Delete account"}, false, "")
	if decision != DecisionNeedsConfirmation {
		t.Errorf("delete click: decision=%s, want needs_confirmation", decision)
	}
}

func TestGateDryRunAndGuideNeverExecute(t *testing.T) {
	harmless := Action{Kind: ActionScroll, Text: "down"}
	decision, _, _ := Gate(ModeDryRun, harmless, true, "")
	if decision != DecisionDryRun {
		t.Errorf("dry-run decision=%s", decision)
	}
	decision, _, _ = Gate(ModeGuide, harmless, true, "")
	if decision != DecisionGuide {
		t.Errorf("guide decision=%s", decision)
	}
	decision, _, _ = Gate(Mode("yolo"), harmless, true, "")
	if decision != DecisionRefused {
		t.Errorf("unknown mode decision=%s, want refused", decision)
	}
	// Low-risk steps run in drive mode without confirmation.
	decision, _, _ = Gate(ModeDrive, harmless, false, "")
	if decision != DecisionExecute {
		t.Errorf("drive scroll decision=%s, want execute", decision)
	}
}

func TestDryRunExecutorRecordsNothingExecutes(t *testing.T) {
	dry := &DryRunExecutor{}
	detail, err := dry.Execute(context.Background(),
		Action{Kind: ActionClick, X: 1, Y: 2})
	if err != nil || detail == "" {
		t.Fatalf("dry execute: detail=%q err=%v", detail, err)
	}
	if len(dry.Recorded) != 1 || dry.Platform() != "dry-run" {
		t.Errorf("recorded=%v platform=%s", dry.Recorded, dry.Platform())
	}
}

func TestValidateAppName(t *testing.T) {
	for _, good := range []string{"Chrome", "Google Chrome", "Visual Studio Code", "notepad.exe", "my-app_2"} {
		if err := ValidateAppName(good); err != nil {
			t.Errorf("app %q should be allowed: %v", good, err)
		}
	}
	for _, bad := range []string{"", "Chrome; rm -rf /", "$(evil)", "a|b", "app`id`", "../bin/sh", "a&b"} {
		if err := ValidateAppName(bad); err == nil {
			t.Errorf("app %q should be rejected", bad)
		}
	}
}
