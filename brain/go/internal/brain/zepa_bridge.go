package brain

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"
	"unicode"
)

// Brain-Zepa bridge (Phase 8, design in docs/ZEPA_RUNTIME_TEST.md;
// Phase 9 makes it primary by default in desktop packages): an
// escalate-only second opinion beside the built-in gate. The rules
// that keep it from ever weakening safety:
//
//   - Bundled by default on desktop, explicit off always wins.
//     Windows/Linux/macOS packages ship a pinned zepa 2.15.0
//     binary + zepa/policy-decision.zp beside the brain (macOS:
//     both under Contents/Resources, where the brain itself
//     sits), and the brain auto-detects that pair (source
//     "bundled"). The bridge stays off only when the owner sets
//     MM_FREEFALL_ZEPA_BIN and MM_FREEFALL_ZEPA_PACK (source
//     "env"). MM_FREEFALL_ZEPA=off disables the bridge outright
//     (source "off"); with no pair at all the built-in gate
//     stands alone, exactly as before.
//   - Built-in gate first, always. If Gate() refuses, Zepa is not
//     consulted. The verdicts combine as max(built-in, zepa) on
//     safe < confirm < refuse: Zepa "safe" changes nothing, Zepa
//     "confirm"/"refuse" can only add a confirmation or a refusal.
//   - Fallback is the built-in gate, never "allow". Any error,
//     timeout (2s, process killed), non-zero exit, oversized or
//     unparseable output leaves the built-in verdict untouched.
//   - No secrets, no screen text, no typed text. The probe input
//     is one step's wording only — a click label, a key chord, an
//     app name — length-capped and checked for secret shapes
//     before it is sent. Type and say actions send nothing.
//   - Scrubbed environment. The child sees exactly one variable,
//     FREEFALL_WORDING (the probe input); no inherited keys,
//     tokens or PATH. A .zp pack is code, so only a pack the
//     owner explicitly named may run — community registry packs
//     stay data and are never executed by this bridge.
//
// Zepa bridge sources, reported by doctor and /health.
const (
	ZepaSourceBundled = "bundled" // auto-detected beside the brain
	ZepaSourceEnv     = "env"     // explicit BIN/PACK paths
	ZepaSourceOff     = "off"     // disabled or nothing found
)

const (
	// ZepaEnv is the master switch: MM_FREEFALL_ZEPA=off disables
	// the bridge even when a bundled pair sits beside the brain.
	ZepaEnv = "MM_FREEFALL_ZEPA"
	// ZepaBinEnv names the trusted zepa binary (explicit opt-in).
	ZepaBinEnv = "MM_FREEFALL_ZEPA_BIN"
	// ZepaPackEnv names the trusted decision pack (explicit opt-in).
	ZepaPackEnv = "MM_FREEFALL_ZEPA_PACK"
	// ZepaWordingEnv is the sole variable in the child's
	// scrubbed environment: the probe input.
	ZepaWordingEnv = "FREEFALL_WORDING"
	// ZepaBridgeTimeout bounds one probe; a native pack run is
	// ~5ms, so 2s is generous headroom, not a wait users feel.
	ZepaBridgeTimeout = 2 * time.Second
	// MaxZepaWordingChars caps the probe input, in runes.
	MaxZepaWordingChars = 200
	// maxZepaOutputBytes caps captured stdout; a decision pack
	// prints a few lines, anything larger is an error.
	maxZepaOutputBytes = 64 << 10
)

// ZepaVerdict is the decision pack's answer for one wording.
type ZepaVerdict string

const (
	ZepaSafe    ZepaVerdict = "safe"
	ZepaConfirm ZepaVerdict = "confirm"
	ZepaRefuse  ZepaVerdict = "refuse"
)

// rank orders verdicts for the escalate-only max().
func (v ZepaVerdict) rank() int {
	switch v {
	case ZepaConfirm:
		return 1
	case ZepaRefuse:
		return 2
	}
	return 0
}

// ZepaBridge probes a trusted decision pack through a trusted
// zepa binary. The zero value is disabled.
type ZepaBridge struct {
	BinaryPath string
	PackPath   string
	// Source is bundled | env | off (see Config.ZepaSource).
	Source string
	// Timeout bounds one probe; zero means ZepaBridgeTimeout.
	Timeout time.Duration
}

// ZepaBridgeFromConfig builds the bridge from resolved config, or
// nil when the owner did not opt in (both paths empty). A
// half-configured bridge is returned as-is so doctor can report
// it and Verdict can fail closed to the built-in gate.
func ZepaBridgeFromConfig(cfg Config) *ZepaBridge {
	if cfg.ZepaBin == "" && cfg.ZepaPack == "" {
		return nil
	}
	return &ZepaBridge{BinaryPath: cfg.ZepaBin, PackPath: cfg.ZepaPack, Source: cfg.ZepaSource}
}

// zepaExplicitOff reports whether MM_FREEFALL_ZEPA says off.
// "off" is the documented value; a few plain synonyms are accepted
// so a natural spelling never silently enables what was meant off.
func zepaExplicitOff(raw string) bool {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "off", "false", "0", "no", "disabled":
		return true
	}
	return false
}

// bundledZepaBinaryName is the bundled binary's file name per OS.
func bundledZepaBinaryName() string {
	if runtime.GOOS == "windows" {
		return "zepa.exe"
	}
	return "zepa"
}

// DiscoverBundledZepa looks for a bundled zepa binary + decision
// pack pair starting at dir (empty means the brain executable's
// own directory). Two bases are searched: dir itself (the shipped
// macOS layout: brain and zepa/ both in Contents/Resources) and
// dir/../Resources (brain in Contents/MacOS, pair in Resources).
// At each base two layouts are accepted, in order:
//
//	<base>/zepa/zepa[.exe] + <base>/zepa/policy-decision.zp
//	<base>/zepa[.exe]      + <base>/policy-decision.zp
//
// The first is what the release workflow ships: a zepa/ folder
// beside the brain holding both files (a file named "zepa" and a
// folder named "zepa" cannot share one directory). Both files
// must exist and the binary must be executable; anything less is
// "not bundled" and the built-in gate stands alone. Discovery
// only stats files — it never runs the binary.
func DiscoverBundledZepa(dir string) (bin, pack string, ok bool) {
	if dir == "" {
		exe, err := os.Executable()
		if err != nil {
			return "", "", false
		}
		if resolved, err := filepath.EvalSymlinks(exe); err == nil {
			exe = resolved
		}
		dir = filepath.Dir(exe)
	}
	name := bundledZepaBinaryName()
	bases := []string{dir, filepath.Join(dir, "..", "Resources")}
	for _, base := range bases {
		layouts := [][2]string{
			{filepath.Join(base, "zepa", name),
				filepath.Join(base, "zepa", "policy-decision.zp")},
			{filepath.Join(base, name),
				filepath.Join(base, "policy-decision.zp")},
		}
		for _, layout := range layouts {
			if checkZepaFile(layout[0], true) == nil &&
				checkZepaFile(layout[1], false) == nil {
				return layout[0], layout[1], true
			}
		}
	}
	return "", "", false
}

// ZepaBridgeStatus is disabled | misconfigured | ready, with a
// plain-words hint. It stats the two paths; it never runs the
// binary, so doctor stays side-effect free.
func ZepaBridgeStatus(cfg Config) (string, string) {
	bin, pack := strings.TrimSpace(cfg.ZepaBin), strings.TrimSpace(cfg.ZepaPack)
	switch {
	case bin == "" && pack == "":
		return "disabled",
			"Zepa bridge: off (source: off; built-in gate only). " +
				"Windows/Linux/macOS desktop packages bundle pinned zepa 2.15.0 beside the brain (macOS: Contents/Resources/zepa) and enable it by default; " +
				"this brain found no bundled pair, or " +
				ZepaEnv + "=off disabled it. To opt in by hand, set " +
				ZepaBinEnv + " to a trusted zepa binary and " +
				ZepaPackEnv + " to a trusted decision pack such as zepa/policy-decision.zp; it can only escalate the built-in gate, never weaken it."
	case bin == "" || pack == "":
		return "misconfigured",
			"Zepa bridge: misconfigured — both " + ZepaBinEnv + " and " +
				ZepaPackEnv + " must be set; until then the built-in gate stands alone."
	}
	if err := checkZepaFile(bin, true); err != nil {
		return "misconfigured",
			"Zepa bridge: misconfigured — " + ZepaBinEnv + " " + err.Error() +
				"; the built-in gate stands alone."
	}
	if err := checkZepaFile(pack, false); err != nil {
		return "misconfigured",
			"Zepa bridge: misconfigured — " + ZepaPackEnv + " " + err.Error() +
				"; the built-in gate stands alone."
	}
	source := cfg.ZepaSource
	if source == "" {
		source = ZepaSourceEnv
	}
	how := "named explicitly by " + ZepaBinEnv + "/" + ZepaPackEnv
	if source == ZepaSourceBundled {
		how = "bundled beside the brain, on by default; set " + ZepaEnv + "=off to disable"
	}
	return "ready",
		"Zepa bridge: ready (source: " + source + "; " + how + "; " +
			filepath.Base(bin) + " + " + filepath.Base(pack) +
			", escalate-only, 2s timeout, scrubbed env). " +
			"The built-in gate runs first and Zepa can only make a step stricter."
}

func checkZepaFile(path string, executable bool) error {
	info, err := os.Stat(path)
	if err != nil {
		return fmt.Errorf("does not point at a readable file")
	}
	if info.IsDir() {
		return fmt.Errorf("points at a directory, not a file")
	}
	if executable && runtime.GOOS != "windows" && info.Mode()&0o111 == 0 {
		return fmt.Errorf("points at a file that is not executable")
	}
	return nil
}

// cappedBuffer keeps at most limit bytes and remembers overflow,
// so a runaway pack cannot exhaust memory before the timeout.
type cappedBuffer struct {
	buf      bytes.Buffer
	limit    int
	overflow bool
}

func (c *cappedBuffer) Write(p []byte) (int, error) {
	if c.buf.Len()+len(p) > c.limit {
		c.overflow = true
		keep := c.limit - c.buf.Len()
		if keep > 0 {
			c.buf.Write(p[:keep])
		}
		return len(p), nil // drain; overflow is reported after Wait
	}
	return c.buf.Write(p)
}

// Verdict asks the decision pack about one wording. Every failure
// is an error and the caller falls back to the built-in gate; an
// error here must never be read as "safe". Error strings carry no
// wording and no pack output, so they are safe to log.
func (b *ZepaBridge) Verdict(ctx context.Context, wording string) (ZepaVerdict, error) {
	if b == nil || b.BinaryPath == "" || b.PackPath == "" {
		return "", errors.New("zepa bridge is not configured")
	}
	wording = strings.Join(strings.FieldsFunc(wording, func(r rune) bool {
		return unicode.IsSpace(r) || unicode.IsControl(r)
	}), " ")
	if wording == "" {
		return "", errors.New("zepa bridge: empty wording, not consulted")
	}
	if runes := []rune(wording); len(runes) > MaxZepaWordingChars {
		wording = string(runes[:MaxZepaWordingChars])
	}
	if wordingLooksSecret(wording) {
		return "", errors.New("zepa bridge: secret-shaped wording, not consulted")
	}
	timeout := b.Timeout
	if timeout <= 0 {
		timeout = ZepaBridgeTimeout
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, b.BinaryPath, "run", b.PackPath)
	// Scrubbed environment: the probe input is the only variable.
	// No inherited API keys, tokens or PATH reach the pack.
	cmd.Env = []string{ZepaWordingEnv + "=" + wording}
	cmd.Dir = os.TempDir()
	cmd.Stdin = nil
	stdout := &cappedBuffer{limit: maxZepaOutputBytes}
	stderr := &cappedBuffer{limit: maxZepaOutputBytes}
	cmd.Stdout = stdout
	cmd.Stderr = stderr
	if err := cmd.Run(); err != nil {
		if ctx.Err() != nil {
			return "", fmt.Errorf("zepa bridge: probe timed out after %s", timeout)
		}
		return "", errors.New("zepa bridge: probe failed, built-in gate stands")
	}
	if stdout.overflow {
		return "", errors.New("zepa bridge: probe output too large, built-in gate stands")
	}
	return parseZepaVerdict(stdout.buf.String())
}

// parseZepaVerdict reads the strict contract: the last non-empty
// line is exactly VERDICT=safe|confirm|refuse. Anything else is
// an error, never a silent "safe".
func parseZepaVerdict(output string) (ZepaVerdict, error) {
	lines := strings.Split(strings.ReplaceAll(output, "\r\n", "\n"), "\n")
	for i := len(lines) - 1; i >= 0; i-- {
		line := strings.TrimSpace(lines[i])
		if line == "" {
			continue
		}
		switch line {
		case "VERDICT=safe":
			return ZepaSafe, nil
		case "VERDICT=confirm":
			return ZepaConfirm, nil
		case "VERDICT=refuse":
			return ZepaRefuse, nil
		}
		return "", errors.New("zepa bridge: unparseable verdict, built-in gate stands")
	}
	return "", errors.New("zepa bridge: empty probe output, built-in gate stands")
}

// wordingLooksSecret reports secret *values* (assignments,
// token shapes), not mere mentions: a "Password field" label is
// exactly what the pack should judge, while "password hunter2"
// must never leave the brain.
func wordingLooksSecret(wording string) bool {
	// A label naming the field ("Password field", "PIN box") is
	// not a secret value — it is exactly what the pack should
	// judge. IsSecretText alone would block it (label + space).
	fields := strings.Fields(strings.ToLower(wording))
	if len(fields) == 2 {
		switch fields[1] {
		case "field", "box", "button", "label", "input", "screen", "page", "form":
			return false
		}
	}
	if IsSecretText(wording) {
		return true
	}
	for _, field := range strings.Fields(wording) {
		if isSecretAssignment(field) || looksSecretToken(field) {
			return true
		}
	}
	return false
}

// zepaWording is the probe input for one action: its label or
// chord only. Type and say text are never sent (typed text may be
// private; spoken text may quote the screen), so those actions
// return "" and the bridge is not consulted for them.
func zepaWording(a Action) string {
	switch a.Kind {
	case ActionClick:
		return a.Text // button label, when the planner knows it
	case ActionPress:
		return "press " + a.Keys
	case ActionOpenApp:
		return "open " + a.App
	case ActionScroll:
		return "scroll " + a.Text
	case ActionScreenshot:
		return "screenshot"
	case ActionDrag:
		return "drag"
	case ActionWait:
		return "wait"
	}
	return ""
}

// escalateGate combines a built-in gate verdict with a Zepa
// verdict as max() on safe < confirm < refuse. It can only make
// the outcome stricter:
//   - refuse always refuses, whatever the mode or confirmation;
//   - confirm needs the explicit confirmation flag, otherwise it
//     stops for confirmation (risk raised to at least high);
//   - safe changes nothing — in particular it never downgrades a
//     built-in needs_confirmation.
func escalateGate(decision Decision, risk Risk, reason string,
	verdict ZepaVerdict, confirmedRisky bool) (Decision, Risk, string) {
	switch verdict {
	case ZepaRefuse:
		return DecisionRefused, RiskBlocked,
			"refused: the Zepa policy pack escalated this step to refuse; the built-in gate verdict was not weakened"
	case ZepaConfirm:
		if risk != RiskBlocked && risk != RiskHigh {
			risk = RiskHigh
		}
		if confirmedRisky {
			return decision, risk, reason
		}
		if decision == DecisionNeedsConfirmation {
			return decision, risk, reason
		}
		return DecisionNeedsConfirmation, risk,
			"the Zepa policy pack escalated this step to confirm; confirm it explicitly to run it"
	}
	return decision, risk, reason
}

// consultZepa runs the bridge for one gated step and returns the
// possibly-escalated verdict. Built-in refusals are returned
// untouched without consulting Zepa, and every bridge failure
// falls back to the built-in verdict (logged without wording).
func (s *Server) consultZepa(ctx context.Context, a Action,
	decision Decision, risk Risk, reason string,
	confirmedRisky bool) (Decision, Risk, string) {
	if s.Zepa == nil || decision == DecisionRefused {
		return decision, risk, reason
	}
	wording := zepaWording(a)
	if strings.TrimSpace(wording) == "" {
		return decision, risk, reason
	}
	verdict, err := s.Zepa.Verdict(ctx, wording)
	if err != nil {
		if s.Logger != nil {
			s.Logger.Printf("zepa bridge fallback: %v", err)
		}
		return decision, risk, reason
	}
	return escalateGate(decision, risk, reason, verdict, confirmedRisky)
}
