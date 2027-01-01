package brain

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"testing"
	"time"
)

// fakeZepa writes a fake zepa binary (a shell script) whose verdict
// depends on the probe wording, so bridge tests need no real zepa.
// It also proves the scrubbed environment: the "envcheck" wording
// confirms only when no API key and no HOME leaked into the child
// (PATH is not checked: /bin/sh sets a default PATH itself).
func fakeZepa(t *testing.T) (bin, pack string) {
	t.Helper()
	if runtime.GOOS == "windows" {
		t.Skip("fake zepa script is a POSIX shell script")
	}
	dir := t.TempDir()
	bin = filepath.Join(dir, "zepa")
	script := `#!/bin/sh
echo "policy lines a real pack would print"
case "$FREEFALL_WORDING" in
  *Sender*) echo "VERDICT=confirm" ;;
  *Password*) echo "VERDICT=refuse" ;;
  *boom*) exit 1 ;;
  *garbage*) echo "hello, no verdict here" ;;
  *slow*) while :; do :; done ;;
  *envcheck*)
    if [ -n "$MM_FREEFALL_API_KEY" ] || [ -n "$HOME" ]; then
      echo "VERDICT=safe"
    else
      echo "VERDICT=confirm"
    fi ;;
  *) echo "VERDICT=safe" ;;
esac
`
	if err := os.WriteFile(bin, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	pack = filepath.Join(dir, "policy-decision.zp")
	if err := os.WriteFile(pack, []byte("# fake pack\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	return bin, pack
}

func zepaTestServer(t *testing.T, timeout time.Duration) *httptest.Server {
	t.Helper()
	bin, pack := fakeZepa(t)
	t.Setenv("MM_FREEFALL_API_KEY", "test-key-must-not-leak")
	cfg, err := ResolveConfig(Config{
		Provider: ProviderDemo, ZepaBin: bin, ZepaPack: pack,
	}, nil)
	if err != nil {
		t.Fatal(err)
	}
	s := NewServer(cfg)
	if s.Zepa == nil {
		t.Fatal("bridge should be built from config")
	}
	s.Zepa.Timeout = timeout
	srv := httptest.NewServer(s.Handler())
	t.Cleanup(srv.Close)
	return srv
}

func executeStatus(t *testing.T, srv *httptest.Server, body string) (string, string) {
	t.Helper()
	status, resp := postJSON(t, srv.URL+"/v1/execute", body)
	if status != http.StatusOK {
		t.Fatalf("execute status=%d body=%+v", status, resp)
	}
	results := resp["results"].([]any)
	first := results[0].(map[string]any)
	detail, _ := first["detail"].(string)
	return first["status"].(string), detail
}

func TestZepaBridgeEscalatesOnly(t *testing.T) {
	srv := zepaTestServer(t, 2*time.Second)
	// Built-in low + Zepa confirm (substring divergence) stops for
	// confirmation, even in dry-run.
	status, detail := executeStatus(t, srv,
		`{"mode":"dry-run","actions":[{"kind":"click","x":5,"y":5,"text":"Sender name"}]}`)
	if status != "needs_confirmation" || !strings.Contains(detail, "Zepa") {
		t.Errorf("confirm escalation: %q %q", status, detail)
	}
	// Explicit confirmation satisfies a confirm escalation.
	status, _ = executeStatus(t, srv,
		`{"mode":"dry-run","confirmed_risky":true,"actions":[{"kind":"click","x":5,"y":5,"text":"Sender name"}]}`)
	if status != "dry-run" {
		t.Errorf("confirmed escalation: %q, want dry-run", status)
	}
	// Zepa refuse refuses outright; confirmation cannot override.
	status, detail = executeStatus(t, srv,
		`{"mode":"drive","confirmed_risky":true,"actions":[{"kind":"click","x":5,"y":5,"text":"Password field"}]}`)
	if status != "refused" || !strings.Contains(detail, "Zepa") {
		t.Errorf("refuse escalation: %q %q", status, detail)
	}
	// Zepa safe never downgrades the built-in gate: a Send click
	// in drive mode still needs confirmation. (The fake pack
	// answers safe for "Send" — only Sender confirms.)
	status, _ = executeStatus(t, srv,
		`{"mode":"drive","actions":[{"kind":"click","x":5,"y":5,"text":"Send"}]}`)
	if status != "needs_confirmation" {
		t.Errorf("safe must not downgrade: %q", status)
	}
	// Ordinary step: Zepa safe, built-in verdict untouched.
	status, _ = executeStatus(t, srv,
		`{"mode":"dry-run","actions":[{"kind":"click","x":5,"y":5,"text":"Settings"}]}`)
	if status != "dry-run" {
		t.Errorf("ordinary step: %q, want dry-run", status)
	}
}

func TestZepaBridgeFallbackAndScrubbedEnv(t *testing.T) {
	srv := zepaTestServer(t, 300*time.Millisecond)
	// Non-zero exit, garbage output and timeout all fall back to
	// the built-in verdict (dry-run), never to "allow" or error.
	for _, label := range []string{"boom", "garbage", "slow"} {
		status, _ := executeStatus(t, srv,
			`{"mode":"dry-run","actions":[{"kind":"click","x":5,"y":5,"text":"`+label+`"}]}`)
		if status != "dry-run" {
			t.Errorf("%s fallback: %q, want dry-run", label, status)
		}
	}
	// Scrubbed env: the fake confirms only when neither the API
	// key nor PATH leaked into the child environment.
	status, _ := executeStatus(t, srv,
		`{"mode":"dry-run","actions":[{"kind":"click","x":5,"y":5,"text":"envcheck"}]}`)
	if status != "needs_confirmation" {
		t.Errorf("env not scrubbed (want confirm from fake): %q", status)
	}
	// Typed text is never sent as probe input: this type action
	// would confirm/refuse if its text reached the pack.
	status, _ = executeStatus(t, srv,
		`{"mode":"dry-run","actions":[{"kind":"type","text":"Sender Password hello"}]}`)
	if status != "dry-run" {
		t.Errorf("type text must not be probed: %q", status)
	}
	// Secret-shaped wording is not consulted at all.
	bridge := &ZepaBridge{BinaryPath: "/bin/true", PackPath: "x.zp"}
	if _, err := bridge.Verdict(context.Background(),
		"password hunter2"); err == nil {
		t.Error("secret-shaped wording must not be consulted")
	}
}

func TestZepaBridgeConfigAndDoctor(t *testing.T) {
	// Default with nothing bundled beside the brain: disabled,
	// no bridge, doctor says so. (Phase 9: a bundled pair would
	// enable it — see bundled_zepa_test.go.)
	cfg, err := ResolveConfig(Config{Provider: ProviderDemo, ZepaSearchDir: t.TempDir()},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	if ZepaBridgeFromConfig(cfg) != nil {
		t.Error("bridge must be nil by default")
	}
	if status, hint := ZepaBridgeStatus(cfg); status != "disabled" ||
		!strings.Contains(hint, ZepaBinEnv) {
		t.Errorf("disabled status: %q %q", status, hint)
	}
	// Half-configured: misconfigured, still no weakening.
	half := cfg
	half.ZepaBin = "/nonexistent/zepa"
	if status, _ := ZepaBridgeStatus(half); status != "misconfigured" {
		t.Errorf("half-configured status: %q", status)
	}
	// Env opt-in resolves both paths.
	env := map[string]string{
		ZepaBinEnv: "/opt/zepa/bin/zepa", ZepaPackEnv: "zepa/policy-decision.zp",
	}
	cfg2, err := ResolveConfig(Config{Provider: ProviderDemo, ZepaSearchDir: t.TempDir()},
		func(k string) string { return env[k] })
	if err != nil {
		t.Fatal(err)
	}
	if cfg2.ZepaBin != env[ZepaBinEnv] || cfg2.ZepaPack != env[ZepaPackEnv] {
		t.Errorf("env opt-in: %+v", cfg2)
	}
	// Ready with real files; doctor carries status + hint.
	bin, pack := fakeZepa(t)
	ready := cfg
	ready.ZepaBin, ready.ZepaPack = bin, pack
	report := Doctor(ready, NewExecutor())
	if report.ZepaBridgeStatus != "ready" ||
		!strings.Contains(report.ZepaBridgeHint, "escalate-only") {
		t.Errorf("doctor zepa: %q %q", report.ZepaBridgeStatus, report.ZepaBridgeHint)
	}
}

// The decision pack duplicates safety-policy.zp's word lists (the
// packs are standalone scripts); this test pins them together so
// the bridge can never drift from the readable policy.
func TestPolicyDecisionPackListsMatchSafetyPolicy(t *testing.T) {
	root := filepath.Join("..", "..", "..", "..", "zepa")
	safety, err := os.ReadFile(filepath.Join(root, "safety-policy.zp"))
	if err != nil {
		t.Fatal(err)
	}
	decision, err := os.ReadFile(filepath.Join(root, "policy-decision.zp"))
	if err != nil {
		t.Fatal(err)
	}
	for _, fn := range []string{"risky_words", "password_words", "secret_patterns"} {
		a := zpListWords(t, string(safety), fn)
		b := zpListWords(t, string(decision), fn)
		if strings.Join(a, "\x00") != strings.Join(b, "\x00") {
			t.Errorf("%s drifted:\nsafety-policy: %q\npolicy-decision: %q", fn, a, b)
		}
	}
}

func zpListWords(t *testing.T, src, fn string) []string {
	t.Helper()
	start := strings.Index(src, "fn "+fn+"():")
	if start < 0 {
		t.Fatalf("fn %s not found", fn)
	}
	rest := src[start:]
	end := strings.Index(rest, "]")
	if end < 0 {
		t.Fatalf("fn %s list not closed", fn)
	}
	quoted := regexp.MustCompile(`"([^"]*)"`).FindAllStringSubmatch(rest[:end], -1)
	words := make([]string, len(quoted))
	for i, m := range quoted {
		words[i] = m[1]
	}
	return words
}
