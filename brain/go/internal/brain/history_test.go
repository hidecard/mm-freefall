package brain

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"
)

func getHistory(t *testing.T, base string) HistoryResponse {
	t.Helper()
	resp, err := http.Get(base + "/v1/history")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /v1/history status=%d", resp.StatusCode)
	}
	var out HistoryResponse
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		t.Fatal(err)
	}
	return out
}

func TestRedactHistoryText(t *testing.T) {
	cases := []struct {
		in       string
		wantHas  string
		wantGone string
	}{
		{"scroll down", "scroll down", ""},
		{"type password hunter2 please", "password [redacted]", "hunter2"},
		{"my password is hunter2", "password is [redacted]", "hunter2"},
		{"api_key=abc123 open notes", "api_key=[redacted]", "abc123"},
		{"bearer abcdefghij scroll", "bearer [redacted]", "abcdefghij"},
		{"key sk-1234567890abcdef", "[redacted]", "sk-1234567890abcdef"},
		{"mail me at aung@example.com please", "[redacted]", "aung@example.com"},
		{"card 4111-1111-1111-1111 now", "[redacted]", "4111"},
		{"စကားဝှက် hunter2 ရိုက်ထည့်", "[redacted]", "hunter2"},
		{"  many\n\n spaces\t here ", "many spaces here", "\n"},
	}
	for _, c := range cases {
		got, _, _ := RedactHistoryText(c.in)
		if !strings.Contains(got, c.wantHas) {
			t.Errorf("RedactHistoryText(%q)=%q, want containing %q", c.in, got, c.wantHas)
		}
		if c.wantGone != "" && strings.Contains(got, c.wantGone) {
			t.Errorf("RedactHistoryText(%q)=%q, secret %q survived", c.in, got, c.wantGone)
		}
	}
	long := strings.Repeat("က", MaxHistoryTextChars+50)
	got, _, truncated := RedactHistoryText(long)
	if !truncated || len([]rune(got)) != MaxHistoryTextChars+1 {
		t.Errorf("long text: truncated=%v runes=%d", truncated, len([]rune(got)))
	}
	if _, redactions, _ := RedactHistoryText("password hunter2"); redactions != 1 {
		t.Errorf("redactions=%d, want 1", redactions)
	}
}

func TestHistoryOptInOnly(t *testing.T) {
	srv := testServer(t)
	// Default: plan and execute save nothing.
	status, body := postJSON(t, srv.URL+"/v1/plan", `{"text":"scroll down"}`)
	if status != http.StatusOK || body["history_saved"] != false {
		t.Fatalf("plan without opt-in: %d %+v", status, body)
	}
	status, body = postJSON(t, srv.URL+"/v1/execute",
		`{"mode":"dry-run","actions":[{"kind":"scroll","text":"down"}]}`)
	if status != http.StatusOK || body["history_saved"] != false {
		t.Fatalf("execute without opt-in: %d %+v", status, body)
	}
	hist := getHistory(t, srv.URL)
	if hist.Count != 0 || len(hist.Entries) != 0 {
		t.Fatalf("history should be empty by default, got %+v", hist)
	}
	if hist.Cap != MaxHistoryEntries || !hist.Policy.OptIn ||
		hist.Policy.DefaultSaved || hist.Policy.Storage != "memory-only" ||
		!hist.Policy.Redacted {
		t.Errorf("policy: %+v", hist.Policy)
	}

	// Opt-in plan: stored, secret redacted.
	status, body = postJSON(t, srv.URL+"/v1/plan",
		`{"text":"type password hunter2","save_history":true}`)
	if status != http.StatusOK || body["history_saved"] != true {
		t.Fatalf("plan with opt-in: %d %+v", status, body)
	}
	// Opt-in execute without text: action kinds only, never typed text.
	status, body = postJSON(t, srv.URL+"/v1/execute",
		`{"mode":"dry-run","save_history":true,"actions":[{"kind":"type","text":"hello private words"}]}`)
	if status != http.StatusOK || body["history_saved"] != true {
		t.Fatalf("execute with opt-in: %d %+v", status, body)
	}
	hist = getHistory(t, srv.URL)
	if hist.Count != 2 {
		t.Fatalf("history count=%d, want 2: %+v", hist.Count, hist.Entries)
	}
	if strings.Contains(hist.Entries[0].Text, "hunter2") ||
		hist.Entries[0].Redactions != 1 || hist.Entries[0].Kind != HistoryPlan {
		t.Errorf("plan entry: %+v", hist.Entries[0])
	}
	if hist.Entries[1].Text != "execute: type" ||
		strings.Contains(hist.Entries[1].Text, "private") {
		t.Errorf("execute entry must carry kinds only: %+v", hist.Entries[1])
	}
}

func TestHistoryPostCapDeleteAndValidation(t *testing.T) {
	srv := testServer(t)
	for i := 0; i < MaxHistoryEntries+3; i++ {
		status, _ := postJSON(t, srv.URL+"/v1/history",
			`{"text":"request number `+strings.Repeat("x", i)+`"}`)
		if status != http.StatusCreated {
			t.Fatalf("POST history %d status=%d", i, status)
		}
	}
	hist := getHistory(t, srv.URL)
	if hist.Count != MaxHistoryEntries {
		t.Fatalf("cap: count=%d, want %d", hist.Count, MaxHistoryEntries)
	}
	// Oldest three fell off; ids keep increasing.
	if hist.Entries[0].ID != 4 || hist.Entries[len(hist.Entries)-1].ID != 23 {
		t.Errorf("ring ids: first=%d last=%d",
			hist.Entries[0].ID, hist.Entries[len(hist.Entries)-1].ID)
	}
	if hist.Entries[0].Kind != HistoryManual {
		t.Errorf("default kind: %+v", hist.Entries[0])
	}

	for _, bad := range []string{
		`{"text":""}`, `{"text":"hi","kind":"yolo"}`,
		`{"text":"hi","actions":99}`,
	} {
		if status, _ := postJSON(t, srv.URL+"/v1/history", bad); status != http.StatusBadRequest {
			t.Errorf("POST %s status=%d, want 400", bad, status)
		}
	}

	req, _ := http.NewRequest(http.MethodDelete, srv.URL+"/v1/history", nil)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var cleared HistoryResponse
	if err := json.NewDecoder(resp.Body).Decode(&cleared); err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusOK || cleared.Count != 0 ||
		cleared.Cleared == nil || *cleared.Cleared != MaxHistoryEntries {
		t.Errorf("DELETE: %d %+v", resp.StatusCode, cleared)
	}
	if hist := getHistory(t, srv.URL); hist.Count != 0 {
		t.Errorf("history after delete count=%d", hist.Count)
	}

	req, _ = http.NewRequest(http.MethodPut, srv.URL+"/v1/history", nil)
	resp2, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp2.Body.Close()
	if resp2.StatusCode != http.StatusMethodNotAllowed {
		t.Errorf("PUT status=%d, want 405", resp2.StatusCode)
	}
}
