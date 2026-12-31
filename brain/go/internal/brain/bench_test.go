package brain

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestBenchRingCapAndNoTextStored(t *testing.T) {
	server := demoBrainServer(t)
	ctx := context.Background()
	secretText := "type my diary entry about the secret picnic"
	for i := 0; i < MaxBenchRecords+5; i++ {
		if _, err := server.plan(ctx, PlanRequest{Text: secretText}, "http"); err != nil {
			t.Fatal(err)
		}
	}
	records := server.BenchRecords()
	if len(records) != MaxBenchRecords {
		t.Fatalf("records=%d, want cap %d", len(records), MaxBenchRecords)
	}
	raw, err := json.Marshal(records)
	if err != nil {
		t.Fatal(err)
	}
	for _, leak := range []string{"diary", "picnic", "secret", "type my"} {
		if strings.Contains(string(raw), leak) {
			t.Errorf("bench records leaked request text %q: %s", leak, raw)
		}
	}
	last := records[len(records)-1]
	if last.Kind != "plan" || last.Origin != "http" || last.Outcome != "ok" ||
		last.Source == "" || last.Actions == 0 {
		t.Errorf("last record=%+v", last)
	}
	if last.PlanMs != last.TimingMs {
		t.Errorf("plan_ms should mirror timing_ms: %+v", last)
	}
}

func TestBenchEndpointAndTimingFields(t *testing.T) {
	cfg, err := ResolveConfig(Config{Provider: ProviderDemo},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(NewServer(cfg).Handler())
	defer srv.Close()

	status, plan := postJSON(t, srv.URL+"/v1/plan", `{"text":"scroll down"}`)
	if status != http.StatusOK {
		t.Fatalf("plan status=%d", status)
	}
	if _, ok := plan["plan_ms"]; !ok {
		t.Errorf("plan response missing plan_ms: %+v", plan)
	}
	if plan["plan_ms"] != plan["timing_ms"] {
		t.Errorf("plan_ms/timing_ms differ: %+v", plan)
	}

	status, decide := postJSON(t, srv.URL+"/v1/decide",
		`{"action":{"kind":"click","x":5,"y":5,"text":"Pay now"},"context":"checkout"}`)
	if status != http.StatusOK || decide["verdict"] != "risky" {
		t.Fatalf("decide: %d %+v", status, decide)
	}
	if _, ok := decide["decide_ms"]; !ok {
		t.Errorf("decide response missing decide_ms: %+v", decide)
	}

	status, exec := postJSON(t, srv.URL+"/v1/execute",
		`{"mode":"dry-run","actions":[{"kind":"scroll","text":"down"}]}`)
	if status != http.StatusOK {
		t.Fatalf("execute status=%d", status)
	}
	if _, ok := exec["execute_ms"]; !ok {
		t.Errorf("execute response missing execute_ms: %+v", exec)
	}

	resp, err := http.Get(srv.URL + "/v1/bench")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var bench map[string]any
	if err := json.NewDecoder(resp.Body).Decode(&bench); err != nil {
		t.Fatal(err)
	}
	if bench["count"].(float64) != 3 || bench["cap"].(float64) != MaxBenchRecords {
		t.Errorf("bench=%+v", bench)
	}
	records := bench["records"].([]any)
	kinds := []string{"plan", "decide", "execute"}
	for i, kind := range kinds {
		rec := records[i].(map[string]any)
		if rec["kind"] != kind || rec["time"] == "" || rec["outcome"] == "" {
			t.Errorf("record %d=%+v, want kind %s with time/outcome", i, rec, kind)
		}
	}
	raw, _ := json.Marshal(bench)
	if strings.Contains(string(raw), "checkout") || strings.Contains(string(raw), "scroll down") {
		t.Errorf("bench endpoint leaked request text: %s", raw)
	}
}

func TestBenchDemoTableOffline(t *testing.T) {
	cfg, err := ResolveConfig(Config{Provider: ProviderOllama},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	// Even with a model provider configured, the bench demo run is
	// offline demo + dry-run only.
	records, err := RunBenchDemo(cfg, "")
	if err != nil {
		t.Fatal(err)
	}
	if len(records) != 4 {
		t.Fatalf("records=%d, want 4: %+v", len(records), records)
	}
	sources := map[string]bool{}
	for _, r := range records {
		sources[r.Source] = true
		if r.Origin != "cli" {
			t.Errorf("record origin=%q, want cli", r.Origin)
		}
	}
	for _, want := range []string{"instant", "demo", "heuristic", "execute"} {
		if !sources[want] {
			t.Errorf("bench demo missing source %q: %+v", want, records)
		}
	}
	var buf bytes.Buffer
	FormatBenchTable(&buf, records)
	table := buf.String()
	for _, want := range []string{"TIME", "KIND", "SOURCE", "TIMING_MS", "OUTCOME", "dry-run"} {
		if !strings.Contains(table, want) {
			t.Errorf("table missing %q:\n%s", want, table)
		}
	}
	if strings.Contains(table, "Myanmar weather") || strings.Contains(table, "Pay now") {
		t.Errorf("table leaked request text:\n%s", table)
	}
}
