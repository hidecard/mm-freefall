package brain

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func testServer(t *testing.T) *httptest.Server {
	t.Helper()
	cfg, err := ResolveConfig(Config{Provider: ProviderDemo, ZepaSearchDir: t.TempDir()},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(NewServer(cfg).Handler())
	t.Cleanup(srv.Close)
	return srv
}

func postJSON(t *testing.T, url, body string) (int, map[string]any) {
	t.Helper()
	resp, err := http.Post(url, "application/json", strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var decoded map[string]any
	if err := json.NewDecoder(resp.Body).Decode(&decoded); err != nil {
		t.Fatalf("response was not JSON: %v", err)
	}
	return resp.StatusCode, decoded
}

func TestHealthAndDoctor(t *testing.T) {
	srv := testServer(t)
	resp, err := http.Get(srv.URL + "/health")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var health map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&health)
	if resp.StatusCode != http.StatusOK || health["ok"] != true {
		t.Errorf("health: %d %+v", resp.StatusCode, health)
	}

	resp2, err := http.Get(srv.URL + "/v1/doctor")
	if err != nil {
		t.Fatal(err)
	}
	defer resp2.Body.Close()
	var doctor map[string]any
	_ = json.NewDecoder(resp2.Body).Decode(&doctor)
	if doctor["provider"] != "demo" || doctor["key_present"] != false {
		t.Errorf("doctor: %+v", doctor)
	}
	if _, leaked := doctor["api_key"]; leaked {
		t.Error("doctor response must never contain an api_key field")
	}
}

func TestPlanInstantAndDemo(t *testing.T) {
	srv := testServer(t)
	status, body := postJSON(t, srv.URL+"/v1/plan",
		`{"text":"scroll down","mode":"dry-run"}`)
	if status != http.StatusOK || body["source"] != "instant" {
		t.Fatalf("instant plan: %d %+v", status, body)
	}
	actions := body["actions"].([]any)
	if len(actions) != 1 || actions[0].(map[string]any)["kind"] != "scroll" {
		t.Errorf("instant actions: %+v", actions)
	}
	// "again" repeats through the server's memory.
	status, body = postJSON(t, srv.URL+"/v1/plan", `{"text":"again"}`)
	if status != http.StatusOK || body["source"] != "instant" {
		t.Errorf("again plan: %d %+v", status, body)
	}
	// Non-instant text falls to the demo planner offline.
	status, body = postJSON(t, srv.URL+"/v1/plan",
		`{"text":"organise my downloads folder"}`)
	if status != http.StatusOK || body["source"] != "demo" {
		t.Errorf("demo plan: %d %+v", status, body)
	}
	// Bad requests are rejected plainly.
	status, _ = postJSON(t, srv.URL+"/v1/plan", `{"text":""}`)
	if status != http.StatusBadRequest {
		t.Errorf("empty text status=%d, want 400", status)
	}
	status, _ = postJSON(t, srv.URL+"/v1/plan", `{"text":"hi","mode":"yolo"}`)
	if status != http.StatusBadRequest {
		t.Errorf("bad mode status=%d, want 400", status)
	}
}

func TestExecuteDryRunAndGate(t *testing.T) {
	srv := testServer(t)
	status, body := postJSON(t, srv.URL+"/v1/execute",
		`{"mode":"dry-run","actions":[{"kind":"scroll","text":"down"},{"kind":"say","text":"hi"}]}`)
	if status != http.StatusOK || body["executed"].(float64) != 0 {
		t.Fatalf("dry-run execute: %d %+v", status, body)
	}
	results := body["results"].([]any)
	if results[0].(map[string]any)["status"] != "dry-run" {
		t.Errorf("dry-run result: %+v", results[0])
	}

	// Risky step in drive mode without confirmation stops the plan.
	// (The gate answers before any executor is reached, so this
	// holds whether or not the host has a real executor/tool.)
	status, body = postJSON(t, srv.URL+"/v1/execute",
		`{"mode":"drive","actions":[{"kind":"click","x":5,"y":5,"text":"Send"},{"kind":"say","text":"after"}]}`)
	if status != http.StatusOK {
		t.Fatalf("drive execute status=%d", status)
	}
	results = body["results"].([]any)
	if results[0].(map[string]any)["status"] != "needs_confirmation" ||
		results[1].(map[string]any)["status"] != "skipped" {
		t.Errorf("gate results: %+v", results)
	}

	// Password typing is refused even when confirmed.
	status, body = postJSON(t, srv.URL+"/v1/execute",
		`{"mode":"drive","confirmed_risky":true,"actions":[{"kind":"type","text":"password: hunter2"}]}`)
	if status != http.StatusOK {
		t.Fatalf("password execute status=%d", status)
	}
	results = body["results"].([]any)
	if results[0].(map[string]any)["status"] != "refused" {
		t.Errorf("password result: %+v", results[0])
	}
}

func TestDecideEndpoint(t *testing.T) {
	srv := testServer(t)
	status, body := postJSON(t, srv.URL+"/v1/decide",
		`{"question":"for_me","text":"Freefall, scroll down"}`)
	if status != http.StatusOK || body["answer"] != true {
		t.Errorf("decide: %d %+v", status, body)
	}
	status, _ = postJSON(t, srv.URL+"/v1/decide", `{"question":"maybe"}`)
	if status != http.StatusBadRequest {
		t.Errorf("bad question status=%d, want 400", status)
	}
}
