package brain

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

// Phase 9: Zepa primary by default in desktop packages. These
// tests use fake files only — discovery stats, it never runs the
// binary — plus one escalation run through the fake shell script
// from zepa_bridge_test.go placed in the bundled layout.

// writeFakeBundledPair creates a fake bundled pair at base in the
// shipped layout: <base>/zepa/zepa[.exe] + policy-decision.zp.
func writeFakeBundledPair(t *testing.T, base string) (bin, pack string) {
	t.Helper()
	dir := filepath.Join(base, "zepa")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	bin = filepath.Join(dir, bundledZepaBinaryName())
	if err := os.WriteFile(bin, []byte("fake zepa binary\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	pack = filepath.Join(dir, "policy-decision.zp")
	if err := os.WriteFile(pack, []byte("# fake pack\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	return bin, pack
}

func resolveWithEnv(t *testing.T, cfg Config, env map[string]string) Config {
	t.Helper()
	cfg.Provider = ProviderDemo
	resolved, err := ResolveConfig(cfg, func(k string) string { return env[k] })
	if err != nil {
		t.Fatal(err)
	}
	return resolved
}

func TestDiscoverBundledZepaLayouts(t *testing.T) {
	// Shipped layout: zepa/ folder beside the brain.
	base := t.TempDir()
	wantBin, wantPack := writeFakeBundledPair(t, base)
	bin, pack, ok := DiscoverBundledZepa(base)
	if !ok || bin != wantBin || pack != wantPack {
		t.Errorf("zepa-folder layout: %q %q %v", bin, pack, ok)
	}

	// Flat layout: binary + pack directly beside the brain.
	flat := t.TempDir()
	flatBin := filepath.Join(flat, bundledZepaBinaryName())
	if err := os.WriteFile(flatBin, []byte("fake\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	flatPack := filepath.Join(flat, "policy-decision.zp")
	if err := os.WriteFile(flatPack, []byte("# fake\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	bin, pack, ok = DiscoverBundledZepa(flat)
	if !ok || bin != flatBin || pack != flatPack {
		t.Errorf("flat layout: %q %q %v", bin, pack, ok)
	}

	// macOS bundle layout: brain in Contents/MacOS, pair in
	// Contents/Resources (the ../Resources base).
	contents := t.TempDir()
	macosDir := filepath.Join(contents, "MacOS")
	if err := os.MkdirAll(macosDir, 0o755); err != nil {
		t.Fatal(err)
	}
	resBin, resPack := writeFakeBundledPair(t, filepath.Join(contents, "Resources"))
	bin, pack, ok = DiscoverBundledZepa(macosDir)
	if !ok || bin != resBin || pack != resPack {
		t.Errorf("Resources layout: %q %q %v", bin, pack, ok)
	}

	// Shipped macOS layout (v1.3.0): the brain itself sits in
	// Contents/Resources, so the pair is Resources/zepa/* and
	// discovery starts at Resources.
	resDir := filepath.Join(contents, "Resources")
	if bin, pack, ok = DiscoverBundledZepa(resDir); !ok ||
		bin != resBin || pack != resPack {
		t.Errorf("brain-in-Resources layout: %q %q %v", bin, pack, ok)
	}

	// Beside-the-brain wins over ../Resources when both exist.
	nearBin, _ := writeFakeBundledPair(t, macosDir)
	if bin, _, ok = DiscoverBundledZepa(macosDir); !ok || bin != nearBin {
		t.Errorf("near layout must win: %q %v", bin, ok)
	}

	// Half a pair is not bundled.
	half := t.TempDir()
	if err := os.MkdirAll(filepath.Join(half, "zepa"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(half, "zepa", bundledZepaBinaryName()),
		[]byte("fake\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	if _, _, ok := DiscoverBundledZepa(half); ok {
		t.Error("binary without pack must not count as bundled")
	}

	// A non-executable binary is not bundled (POSIX only; Windows
	// has no executable bit to check).
	if runtime.GOOS != "windows" {
		noExec := t.TempDir()
		b, _ := writeFakeBundledPair(t, noExec)
		if err := os.Chmod(b, 0o644); err != nil {
			t.Fatal(err)
		}
		if _, _, ok := DiscoverBundledZepa(noExec); ok {
			t.Error("non-executable binary must not count as bundled")
		}
	}

	// Empty directory: nothing bundled.
	if _, _, ok := DiscoverBundledZepa(t.TempDir()); ok {
		t.Error("empty dir must not count as bundled")
	}
}

func TestResolveConfigZepaPrecedence(t *testing.T) {
	base := t.TempDir()
	bundledBin, bundledPack := writeFakeBundledPair(t, base)

	// 1. No env: bundled pair is the default, source bundled,
	// bridge built, doctor ready with source bundled.
	cfg := resolveWithEnv(t, Config{ZepaSearchDir: base}, nil)
	if cfg.ZepaSource != ZepaSourceBundled ||
		cfg.ZepaBin != bundledBin || cfg.ZepaPack != bundledPack {
		t.Errorf("bundled default: %+v", cfg)
	}
	bridge := ZepaBridgeFromConfig(cfg)
	if bridge == nil || bridge.Source != ZepaSourceBundled {
		t.Errorf("bundled bridge: %+v", bridge)
	}
	report := Doctor(cfg, NewExecutor())
	if report.ZepaBridgeStatus != "ready" ||
		report.ZepaBridgeSource != ZepaSourceBundled ||
		!strings.Contains(report.ZepaBridgeHint, "source: bundled") ||
		!strings.Contains(report.ZepaBridgeHint, ZepaEnv+"=off") {
		t.Errorf("doctor bundled: %q %q %q",
			report.ZepaBridgeStatus, report.ZepaBridgeSource, report.ZepaBridgeHint)
	}

	// 2. Explicit env paths win over the bundle, source env.
	envBin, envPack := fakeZepa(t)
	cfg = resolveWithEnv(t, Config{ZepaSearchDir: base}, map[string]string{
		ZepaBinEnv: envBin, ZepaPackEnv: envPack,
	})
	if cfg.ZepaSource != ZepaSourceEnv || cfg.ZepaBin != envBin || cfg.ZepaPack != envPack {
		t.Errorf("env wins: %+v", cfg)
	}
	if report = Doctor(cfg, NewExecutor()); report.ZepaBridgeSource != ZepaSourceEnv ||
		!strings.Contains(report.ZepaBridgeHint, "source: env") {
		t.Errorf("doctor env: %q %q", report.ZepaBridgeSource, report.ZepaBridgeHint)
	}

	// 3. Half-set env stays misconfigured; the bundle never fills
	// the missing half silently.
	cfg = resolveWithEnv(t, Config{ZepaSearchDir: base}, map[string]string{
		ZepaBinEnv: envBin,
	})
	if cfg.ZepaSource != ZepaSourceEnv || cfg.ZepaPack != "" {
		t.Errorf("half env must not be bundle-filled: %+v", cfg)
	}
	if status, _ := ZepaBridgeStatus(cfg); status != "misconfigured" {
		t.Errorf("half env status: %q", status)
	}

	// 4. MM_FREEFALL_ZEPA=off wins over bundle AND explicit paths.
	for _, off := range []string{"off", "OFF", " false ", "0", "no", "disabled"} {
		cfg = resolveWithEnv(t, Config{ZepaSearchDir: base}, map[string]string{
			ZepaEnv: off, ZepaBinEnv: envBin, ZepaPackEnv: envPack,
		})
		if cfg.ZepaSource != ZepaSourceOff || cfg.ZepaBin != "" || cfg.ZepaPack != "" ||
			ZepaBridgeFromConfig(cfg) != nil {
			t.Errorf("explicit off %q: %+v", off, cfg)
		}
		if report = Doctor(cfg, NewExecutor()); report.ZepaBridgeStatus != "disabled" ||
			report.ZepaBridgeSource != ZepaSourceOff {
			t.Errorf("doctor off %q: %q %q", off,
				report.ZepaBridgeStatus, report.ZepaBridgeSource)
		}
	}

	// 5. Nothing bundled, no env: off, built-in gate only.
	cfg = resolveWithEnv(t, Config{ZepaSearchDir: t.TempDir()}, nil)
	if cfg.ZepaSource != ZepaSourceOff || ZepaBridgeFromConfig(cfg) != nil {
		t.Errorf("nothing found: %+v", cfg)
	}
	if status, hint := ZepaBridgeStatus(cfg); status != "disabled" ||
		!strings.Contains(hint, "source: off") {
		t.Errorf("off status: %q %q", status, hint)
	}
}

func TestHealthReportsZepaBridge(t *testing.T) {
	base := t.TempDir()
	writeFakeBundledPair(t, base)
	cfg := resolveWithEnv(t, Config{ZepaSearchDir: base}, nil)
	srv := httptest.NewServer(NewServer(cfg).Handler())
	t.Cleanup(srv.Close)
	resp, err := http.Get(srv.URL + "/health")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var health map[string]any
	if err := json.NewDecoder(resp.Body).Decode(&health); err != nil {
		t.Fatal(err)
	}
	if health["ok"] != true || health["version"] != Version ||
		health["zepa_bridge_status"] != "ready" ||
		health["zepa_bridge_source"] != ZepaSourceBundled {
		t.Errorf("health zepa fields: %+v", health)
	}
	// Paths stay out of /health.
	for key := range health {
		if strings.Contains(key, "path") || strings.Contains(key, "bin") {
			t.Errorf("health must not expose zepa paths: %q", key)
		}
	}

	// Off brain reports off honestly.
	offCfg := resolveWithEnv(t, Config{ZepaSearchDir: t.TempDir()},
		map[string]string{ZepaEnv: "off"})
	offSrv := httptest.NewServer(NewServer(offCfg).Handler())
	t.Cleanup(offSrv.Close)
	resp2, err := http.Get(offSrv.URL + "/health")
	if err != nil {
		t.Fatal(err)
	}
	defer resp2.Body.Close()
	health = map[string]any{}
	if err := json.NewDecoder(resp2.Body).Decode(&health); err != nil {
		t.Fatal(err)
	}
	if health["zepa_bridge_status"] != "disabled" ||
		health["zepa_bridge_source"] != ZepaSourceOff {
		t.Errorf("health off fields: %+v", health)
	}
}

// The bundled pair actually gates: the fake script in the shipped
// layout escalates exactly like an env-named pair did in Phase 8.
func TestBundledBridgeEscalates(t *testing.T) {
	scriptBin, _ := fakeZepa(t) // skips on Windows
	script, err := os.ReadFile(scriptBin)
	if err != nil {
		t.Fatal(err)
	}
	base := t.TempDir()
	bin, _ := writeFakeBundledPair(t, base)
	if err := os.WriteFile(bin, script, 0o755); err != nil {
		t.Fatal(err)
	}
	cfg := resolveWithEnv(t, Config{ZepaSearchDir: base}, nil)
	if cfg.ZepaSource != ZepaSourceBundled {
		t.Fatalf("source: %+v", cfg)
	}
	srv := httptest.NewServer(NewServer(cfg).Handler())
	t.Cleanup(srv.Close)
	status, detail := executeStatus(t, srv,
		`{"mode":"dry-run","actions":[{"kind":"click","x":5,"y":5,"text":"Sender name"}]}`)
	if status != "needs_confirmation" || !strings.Contains(detail, "Zepa") {
		t.Errorf("bundled escalation: %q %q", status, detail)
	}
	// And MM_FREEFALL_ZEPA=off removes that escalation entirely:
	// the same step is a plain dry-run under the built-in gate.
	offCfg := resolveWithEnv(t, Config{ZepaSearchDir: base},
		map[string]string{ZepaEnv: "off"})
	offSrv := httptest.NewServer(NewServer(offCfg).Handler())
	t.Cleanup(offSrv.Close)
	status, _ = executeStatus(t, offSrv,
		`{"mode":"dry-run","actions":[{"kind":"click","x":5,"y":5,"text":"Sender name"}]}`)
	if status != "dry-run" {
		t.Errorf("off must not escalate: %q", status)
	}
}
