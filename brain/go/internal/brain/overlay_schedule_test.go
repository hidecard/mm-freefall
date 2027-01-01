package brain

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestOverlayDecisionNeverGuessesPermission(t *testing.T) {
	cases := []struct {
		optedIn    bool
		permission string
		want       string
	}{
		{false, "granted", "overlay_off_not_opted_in"},
		{true, "granted", "overlay_may_show_display_only"},
		{true, "denied", "overlay_blocked_permission_denied_in_app_only"},
		{true, "unknown", "overlay_blocked_permission_unknown_in_app_only"},
		{true, "", "overlay_blocked_permission_unknown_in_app_only"},
		{true, "yes", "overlay_blocked_permission_unknown_in_app_only"},
	}
	for _, c := range cases {
		if got := OverlayDecision(c.optedIn, c.permission); got != c.want {
			t.Errorf("OverlayDecision(%v,%q)=%q want %q", c.optedIn, c.permission, got, c.want)
		}
	}
}

func TestScheduleDecisionNeverAutoRuns(t *testing.T) {
	// Due, but no fresh confirmation: prompt only, in every mode.
	for _, mode := range []Mode{ModeDryRun, ModeGuide, ModeBackground, ModeDrive} {
		if got := ScheduleDecision(true, false, mode, false, true); got != "prompt_only_never_auto_run" {
			t.Errorf("due unconfirmed %s = %q, want prompt only", mode, got)
		}
	}
	if got := ScheduleDecision(false, true, ModeDrive, false, true); got != "reminder_not_due_nothing_happens" {
		t.Errorf("not due = %q", got)
	}
	// Confirmed now: mode still decides; dry-run/guide never act.
	if got := ScheduleDecision(true, true, ModeDryRun, false, false); got != "dry-run" {
		t.Errorf("confirmed dry-run = %q", got)
	}
	if got := ScheduleDecision(true, true, ModeGuide, false, false); got != "guide" {
		t.Errorf("confirmed guide = %q", got)
	}
	// Risky routine still needs the risky confirmation on top.
	if got := ScheduleDecision(true, true, ModeDrive, true, false); got != "needs_confirmation" {
		t.Errorf("risky unconfirmed = %q", got)
	}
	if got := ScheduleDecision(true, true, ModeDrive, true, true); got != "execute_via_gate" {
		t.Errorf("risky confirmed = %q", got)
	}
	if got := ScheduleDecision(true, true, Mode("yolo"), false, false); got != "refused_unknown_mode" {
		t.Errorf("unknown mode = %q", got)
	}
}

func TestOverlaySchedulePolicyEndpoint(t *testing.T) {
	srv := httptest.NewServer(NewServer(Config{}).Handler())
	defer srv.Close()
	resp, err := http.Get(srv.URL + "/v1/policy/overlay-schedule")
	if err != nil || resp.StatusCode != http.StatusOK {
		t.Fatalf("GET policy: %v status=%v", err, resp)
	}
	defer resp.Body.Close()
	var body struct {
		Policy OverlaySchedulePolicy `json:"policy"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&body); err != nil {
		t.Fatal(err)
	}
	p := body.Policy
	if !p.OverlayOptInOnly || p.OverlayGrantsConsent || p.OverlayTimeoutConfirms ||
		!p.ScheduleIsReminderOnly || p.ScheduleAutoRun || p.ScheduleMissedCatchUp ||
		!p.RunNeedsFreshConfirm || !p.RunNeedsFreshMode || !p.RiskyStepsConfirmAgain {
		t.Errorf("policy must never auto-run/confirm: %+v", p)
	}
	if !strings.Contains(p.PolicyEN, "never") || p.PolicyMM == "" {
		t.Errorf("policy lines EN+MM required: %+v", p)
	}
	// Read-only: POST is refused.
	resp2, err := http.Post(srv.URL+"/v1/policy/overlay-schedule", "application/json", strings.NewReader(`{}`))
	if err != nil || resp2.StatusCode != http.StatusMethodNotAllowed {
		t.Fatalf("POST policy status=%v err=%v", resp2, err)
	}
	resp2.Body.Close()
}
