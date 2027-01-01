package brain

import (
	"encoding/json"
	"strings"
	"testing"
)

func checklistByID(t *testing.T, checks []DoctorCheck) map[string]DoctorCheck {
	t.Helper()
	byID := map[string]DoctorCheck{}
	for _, c := range checks {
		if c.ID == "" || c.Label == "" || c.Detail == "" {
			t.Fatalf("checklist row missing fields: %+v", c)
		}
		switch c.Status {
		case CheckReady, CheckActionNeeded, CheckOptional, CheckNotAvailable:
		default:
			t.Fatalf("checklist row %q has unknown status %q", c.ID, c.Status)
		}
		if _, dup := byID[c.ID]; dup {
			t.Fatalf("duplicate checklist id %q", c.ID)
		}
		byID[c.ID] = c
	}
	return byID
}

func TestV1ChecklistDemoLoopbackReady(t *testing.T) {
	report := Doctor(Config{Addr: DefaultAddr, Provider: ProviderDemo}, nil)
	byID := checklistByID(t, report.Checklist)
	for _, id := range []string{"version", "planner", "listen_address", "executor", "screen_capture", "whisper", "zepa_bridge", "safety_gate", "history", "update_check"} {
		if _, ok := byID[id]; !ok {
			t.Fatalf("checklist missing %q: %+v", id, report.Checklist)
		}
	}
	if report.Version != "1.2.0" {
		t.Fatalf("version = %q, want 1.2.0", report.Version)
	}
	if byID["planner"].Status != CheckReady || byID["listen_address"].Status != CheckReady || byID["safety_gate"].Status != CheckReady {
		t.Fatalf("demo/loopback/gate should be ready: %+v", byID)
	}
	if byID["history"].Status != CheckOptional || byID["update_check"].Status != CheckOptional {
		t.Fatalf("history/update must stay optional: %+v", byID)
	}
}

func TestV1ChecklistActionNeededCases(t *testing.T) {
	// Hosted provider, no key, exposed bind, half-set bridge,
	// invalid whisper URL: each is one named action, never a
	// silent failure and never a leaked secret.
	report := Doctor(Config{
		Addr:       "0.0.0.0:8765",
		Provider:   ProviderOpenAICompatible,
		Model:      "test-model",
		APIKey:     "",
		WhisperURL: "http://example.com:8178/v1/audio/transcriptions",
		ZepaBin:    "/nonexistent/zepa",
		ZepaSource: ZepaSourceEnv,
	}, nil)
	byID := checklistByID(t, report.Checklist)
	for _, id := range []string{"planner", "listen_address", "whisper", "zepa_bridge"} {
		if byID[id].Status != CheckActionNeeded {
			t.Fatalf("%s status = %q, want action_needed (%+v)", id, byID[id].Status, byID[id])
		}
	}
}

func TestDoctorChecklistNeverLeaksKey(t *testing.T) {
	const secret = "sk-test-secret-value-must-not-appear"
	report := Doctor(Config{
		Addr: DefaultAddr, Provider: ProviderOpenAICompatible,
		Model: "test-model", APIKey: secret, KeyName: "MM_FREEFALL_API_KEY",
	}, nil)
	raw, err := json.Marshal(report)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), secret) {
		t.Fatalf("doctor JSON leaked the API key: %s", raw)
	}
	if !strings.Contains(string(raw), `"v1_checklist"`) {
		t.Fatalf("doctor JSON missing v1_checklist: %s", raw)
	}
	byID := checklistByID(t, report.Checklist)
	if byID["planner"].Status != CheckReady {
		t.Fatalf("key present should make planner ready: %+v", byID["planner"])
	}
}

func TestAddrIsLoopback(t *testing.T) {
	for addr, want := range map[string]bool{
		"127.0.0.1:8765": true, "127.0.0.2:8765": true,
		"[::1]:8765": true, "localhost:8765": true,
		"0.0.0.0:8765": false, ":8765": false,
		"192.168.1.5:8765": false, "example.com:8765": false,
	} {
		if got := addrIsLoopback(addr); got != want {
			t.Fatalf("addrIsLoopback(%q) = %v, want %v", addr, got, want)
		}
	}
}
