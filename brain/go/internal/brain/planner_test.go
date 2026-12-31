package brain

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestParseCommandLines(t *testing.T) {
	plan := ParseCommandLines(strings.Join([]string{
		"# a comment",
		"OPEN Google Chrome",
		"WAIT 800",
		"TYPE hello world",
		"PRESS ctrl+t",
		"SCROLL down",
		"CLICK 120 340",
		"DRAG 10 20 30 40",
		"SAY All done",
		"FLY to the moon",
		"CLICK left right",
		"",
	}, "\n"))
	if len(plan.Actions) != 8 {
		t.Fatalf("actions=%d, want 8: %+v", len(plan.Actions), plan.Actions)
	}
	if len(plan.Notes) != 2 {
		t.Errorf("notes=%v, want 2 ignored lines noted", plan.Notes)
	}
	if plan.Actions[0].App != "Google Chrome" || plan.Actions[2].Text != "hello world" {
		t.Errorf("parsed actions wrong: %+v", plan.Actions)
	}
	if plan.Actions[5].X != 120 || plan.Actions[5].Y != 340 {
		t.Errorf("click coords wrong: %+v", plan.Actions[5])
	}
	if plan.Actions[6].X2 != 30 || plan.Actions[6].Y2 != 40 {
		t.Errorf("drag coords wrong: %+v", plan.Actions[6])
	}
}

func TestDemoPlanOffline(t *testing.T) {
	plan := DemoPlan("search for Myanmar weather")
	if plan.Source != "demo" || len(plan.Actions) != 3 {
		t.Fatalf("demo search plan: %+v", plan)
	}
	if plan.Actions[1].Text != "Myanmar weather" {
		t.Errorf("demo query = %q", plan.Actions[1].Text)
	}
	plan = DemoPlan("plan my whole week please")
	if len(plan.Actions) == 0 || plan.Actions[0].Kind != ActionSay {
		t.Errorf("demo fallback should explain itself: %+v", plan)
	}
	if len(plan.Notes) == 0 || !strings.Contains(plan.Notes[0], "offline") {
		t.Errorf("demo plan must say it is offline: %v", plan.Notes)
	}
}

func TestOpenAIPlannerAgainstFakeServer(t *testing.T) {
	var gotAuth, gotModel string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAuth = r.Header.Get("Authorization")
		var req chatRequest
		_ = json.NewDecoder(r.Body).Decode(&req)
		gotModel = req.Model
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"choices":[{"message":{"role":"assistant","content":"SCROLL down\nSAY done"}}]}`))
	}))
	defer srv.Close()

	cfg, err := ResolveConfig(Config{
		Provider: ProviderOpenAICompatible,
		BaseURL:  srv.URL,
		Model:    "test-model",
	}, func(name string) string {
		if name == "OPENAI_API_KEY" {
			return "sk-test-not-real"
		}
		return ""
	})
	if err != nil {
		t.Fatal(err)
	}
	plan, err := PlannerFor(cfg).Plan(context.Background(), PlannerInput{Text: "scroll please"})
	if err != nil {
		t.Fatal(err)
	}
	if len(plan.Actions) != 2 || plan.Source != "model" {
		t.Errorf("plan=%+v", plan)
	}
	if gotAuth != "Bearer sk-test-not-real" || gotModel != "test-model" {
		t.Errorf("auth/model not sent as expected")
	}
	// The key must never appear in the plan or the marshalled config.
	raw, _ := json.Marshal(plan)
	cfgRaw, _ := json.Marshal(cfg)
	if strings.Contains(string(raw), "sk-test") || strings.Contains(string(cfgRaw), "sk-test") {
		t.Error("API key leaked into JSON output")
	}
}

func TestPlannerNeedsKeyForHostedProvider(t *testing.T) {
	cfg, err := ResolveConfig(Config{Provider: ProviderOpenAICompatible},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	if _, err := PlannerFor(cfg).Plan(context.Background(), PlannerInput{Text: "hi"}); err == nil {
		t.Error("hosted provider without a key should error with guidance")
	}
	// Ollama needs no key and defaults to the local endpoint.
	cfg, err = ResolveConfig(Config{Provider: ProviderOllama},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	if cfg.BaseURL != DefaultOllamaBase || cfg.Model != DefaultOllamaModel {
		t.Errorf("ollama defaults: %+v", cfg)
	}
	// An OpenRouter key alone selects the OpenRouter base URL.
	cfg, err = ResolveConfig(Config{Provider: ProviderOpenAICompatible},
		func(name string) string {
			if name == "OPENROUTER_API_KEY" {
				return "or-test"
			}
			return ""
		})
	if err != nil {
		t.Fatal(err)
	}
	if cfg.BaseURL != DefaultOpenRouter || cfg.KeyName != "OPENROUTER_API_KEY" {
		t.Errorf("openrouter resolution: %+v", cfg)
	}
}

func TestDecider(t *testing.T) {
	cases := []struct {
		req  DecideRequest
		want bool
	}{
		{DecideRequest{Question: "for_me", Text: "Freefall, open Chrome"}, true},
		{DecideRequest{Question: "for_me", Text: "scroll down"}, true},
		{DecideRequest{Question: "for_me", Text: "the weather is nice today"}, false},
		{DecideRequest{Question: "done", Text: "All done, page loaded"}, true},
		{DecideRequest{Question: "done", Text: "still loading"}, false},
		{DecideRequest{Question: "done", Text: "ပြီးပြီ"}, true},
		{DecideRequest{Question: "risky", Text: "delete the file"}, true},
		{DecideRequest{Question: "risky", Text: "scroll down"}, false},
		{DecideRequest{Question: "stale"}, true},
	}
	for _, tc := range cases {
		resp, err := Decide(tc.req)
		if err != nil {
			t.Fatalf("%+v: %v", tc.req, err)
		}
		if resp.Answer != tc.want {
			t.Errorf("%+v: answer=%v want %v (%s)", tc.req, resp.Answer, tc.want, resp.Reason)
		}
	}
	fresh := 100
	resp, _ := Decide(DecideRequest{Question: "stale", AgeMs: &fresh})
	if resp.Answer {
		t.Error("100ms-old screen should be fresh")
	}
	send := Action{Kind: ActionClick, Text: "Pay now"}
	resp, _ = Decide(DecideRequest{Question: "risky", Action: &send})
	if !resp.Answer {
		t.Error("pay click should be risky")
	}
	if _, err := Decide(DecideRequest{Question: "maybe"}); err == nil {
		t.Error("unknown question should error")
	}
}
