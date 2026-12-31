package brain

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// fakeChatServer answers chat completions with the given reply
// content and records the request body it was sent.
func fakeChatServer(t *testing.T, content string) (*httptest.Server, *string) {
	t.Helper()
	var body string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw := make([]byte, 0, 4096)
		buf := make([]byte, 4096)
		for {
			n, err := r.Body.Read(buf)
			raw = append(raw, buf[:n]...)
			if err != nil {
				break
			}
		}
		body = string(raw)
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"choices": []any{map[string]any{
				"message": map[string]any{"role": "assistant", "content": content},
			}},
		})
	}))
	t.Cleanup(srv.Close)
	return srv, &body
}

func fakeModelConfig(t *testing.T, baseURL string) Config {
	t.Helper()
	cfg, err := ResolveConfig(Config{
		Provider: ProviderOllama,
		BaseURL:  baseURL,
		Model:    "test-model",
	}, func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	return cfg
}

func TestDecideModelValidVerdict(t *testing.T) {
	srv, body := fakeChatServer(t, "```json\n{\"verdict\":\"done\",\"reason\":\"page says complete\"}\n```")
	cfg := fakeModelConfig(t, srv.URL)
	resp, err := DecideWithModel(context.Background(), cfg, DecideRequest{
		Question: "done",
		Text:     "the page loaded",
		UseModel: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	if resp.DecisionSource != "model" || resp.Verdict != "done" || !resp.Answer {
		t.Errorf("model decide=%+v", resp)
	}
	if resp.Reason != "page says complete" {
		t.Errorf("reason=%q", resp.Reason)
	}
	// The prompt must demand the strict JSON schema and treat the
	// context as untrusted data.
	if !strings.Contains(*body, `\"verdict\"`) || !strings.Contains(*body, "untrusted") {
		t.Errorf("model prompt missing schema/untrusted framing: %s", *body)
	}

	// A model verdict that does not match the question answers no.
	srv2, _ := fakeChatServer(t, `{"verdict":"for_me","reason":"a fresh request"}`)
	resp, err = DecideWithModel(context.Background(), fakeModelConfig(t, srv2.URL),
		DecideRequest{Question: "done", Text: "open Chrome", UseModel: true})
	if err != nil {
		t.Fatal(err)
	}
	if resp.Answer || resp.Verdict != "for_me" || resp.DecisionSource != "model" {
		t.Errorf("mismatched verdict decide=%+v", resp)
	}

	// Action+context shape with no question: verdict classifies.
	srv3, _ := fakeChatServer(t, `{"verdict":"stale","reason":"old screenshot"}`)
	resp, err = DecideWithModel(context.Background(), fakeModelConfig(t, srv3.URL),
		DecideRequest{Context: "screen from a minute ago", UseModel: true})
	if err != nil {
		t.Fatal(err)
	}
	if resp.Question != "stale" || resp.Verdict != "stale" || !resp.Answer {
		t.Errorf("classification decide=%+v", resp)
	}
}

func TestDecideModelInvalidFallsBack(t *testing.T) {
	for _, content := range []string{
		"I think it is done!",                                  // prose, not JSON
		`{"verdict":"maybe","reason":"unsure"}`,                // verdict outside the enum
		`{"verdict":"done","reason":"ok","extra":true}`,        // unknown field
		`{"verdict":"done","reason":"ok"} and then some prose`, // trailing data
		`{"answer":true}`,                                      // wrong schema entirely
	} {
		srv, _ := fakeChatServer(t, content)
		resp, err := DecideWithModel(context.Background(), fakeModelConfig(t, srv.URL),
			DecideRequest{Question: "done", Text: "all done", UseModel: true})
		if err != nil {
			t.Fatal(err)
		}
		// Heuristic says done=true; the invalid model reply must
		// not change that, and the note must explain the fallback.
		if resp.DecisionSource != "heuristic" || !resp.Answer {
			t.Errorf("content %q: decide=%+v, want heuristic fallback", content, resp)
		}
		if !strings.Contains(resp.Note, "heuristic") {
			t.Errorf("content %q: note should explain fallback, got %q", content, resp.Note)
		}
	}

	// Reason is capped, not trusted at any length.
	long := strings.Repeat("x", 1000)
	srv, _ := fakeChatServer(t, `{"verdict":"done","reason":"`+long+`"}`)
	resp, err := DecideWithModel(context.Background(), fakeModelConfig(t, srv.URL),
		DecideRequest{Question: "done", Text: "done", UseModel: true})
	if err != nil {
		t.Fatal(err)
	}
	if len([]rune(resp.Reason)) > 300 {
		t.Errorf("reason not capped: %d runes", len([]rune(resp.Reason)))
	}
}

func TestDecideModelTimeoutFallsBack(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case <-time.After(600 * time.Millisecond):
		case <-r.Context().Done():
			return
		}
		_, _ = w.Write([]byte(`{"choices":[{"message":{"role":"assistant","content":"{\"verdict\":\"done\",\"reason\":\"late\"}"}}]}`))
	}))
	defer srv.Close()

	old := decideModelTimeout
	decideModelTimeout = 50 * time.Millisecond
	defer func() { decideModelTimeout = old }()

	start := time.Now()
	resp, err := DecideWithModel(context.Background(), fakeModelConfig(t, srv.URL),
		DecideRequest{Question: "done", Text: "still loading", UseModel: true})
	if err != nil {
		t.Fatal(err)
	}
	if time.Since(start) > time.Second {
		t.Errorf("timeout fallback took %s, want well under the provider delay", time.Since(start))
	}
	if resp.DecisionSource != "heuristic" || resp.Answer {
		t.Errorf("timeout decide=%+v, want heuristic still-loading answer", resp)
	}
	if !strings.Contains(resp.Note, "heuristic") {
		t.Errorf("note should explain fallback, got %q", resp.Note)
	}
}

func TestDecideModelSafetyFloorAndDefaults(t *testing.T) {
	// Even a model that would say for_me is never asked about a
	// secret-typing action: the verdict stays risky.
	srv, body := fakeChatServer(t, `{"verdict":"for_me","reason":"looks fine"}`)
	cfg := fakeModelConfig(t, srv.URL)
	secret := Action{Kind: ActionType, Text: "password: hunter2"}
	resp, err := DecideWithModel(context.Background(), cfg, DecideRequest{
		Question: "risky", Action: &secret, UseModel: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	if resp.Verdict != "risky" || !resp.Answer || resp.DecisionSource != "heuristic" {
		t.Errorf("safety floor decide=%+v", resp)
	}
	if *body != "" {
		t.Error("model must not be asked when the safety floor applies")
	}
	if !strings.Contains(resp.Note, "safety floor") {
		t.Errorf("note=%q", resp.Note)
	}

	// use_model with the demo provider: heuristic plus a note.
	demoCfg, err := ResolveConfig(Config{Provider: ProviderDemo},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	resp, err = DecideWithModel(context.Background(), demoCfg, DecideRequest{
		Question: "for_me", Text: "Freefall, scroll down", UseModel: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	if resp.DecisionSource != "heuristic" || !resp.Answer ||
		!strings.Contains(resp.Note, "no model provider") {
		t.Errorf("demo use_model decide=%+v", resp)
	}

	// Without use_model the model is never consulted, even when
	// configured: heuristic is the default.
	srv2, body2 := fakeChatServer(t, `{"verdict":"done","reason":"x"}`)
	resp, err = DecideWithModel(context.Background(), fakeModelConfig(t, srv2.URL),
		DecideRequest{Question: "done", Text: "all done"})
	if err != nil {
		t.Fatal(err)
	}
	if resp.DecisionSource != "heuristic" || *body2 != "" {
		t.Errorf("default decide=%+v body=%q", resp, *body2)
	}
}

func TestDecideActionContextShapeHeuristic(t *testing.T) {
	pay := Action{Kind: ActionClick, X: 5, Y: 5, Text: "Pay now"}
	resp, err := Decide(DecideRequest{Action: &pay, Context: "checkout page"})
	if err != nil {
		t.Fatal(err)
	}
	if resp.Verdict != "risky" || resp.Question != "risky" || !resp.Answer ||
		resp.DecisionSource != "heuristic" {
		t.Errorf("action+context decide=%+v", resp)
	}
	resp, err = Decide(DecideRequest{Context: "all done, page loaded"})
	if err != nil {
		t.Fatal(err)
	}
	if resp.Verdict != "done" {
		t.Errorf("done context decide=%+v", resp)
	}
	if _, err := Decide(DecideRequest{}); err == nil {
		t.Error("empty decide request should error")
	}
}
