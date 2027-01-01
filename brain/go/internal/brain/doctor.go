package brain

import (
	"net"
	"runtime"
	"strings"
)

// DoctorReport is the plain-words health summary behind `doctor` and
// GET /v1/doctor. It names which key variables are present but never
// includes a key value.
type DoctorReport struct {
	Service     string   `json:"service"`
	Version     string   `json:"version"`
	Addr        string   `json:"addr"`
	Provider    Provider `json:"provider"`
	Model       string   `json:"model,omitempty"`
	BaseURL     string   `json:"base_url,omitempty"`
	KeyPresent  bool     `json:"key_present"`
	KeyEnvNames []string `json:"key_env_names_present"`
	Executor    string   `json:"executor_platform"`
	// LinuxExecutorTool / LinuxScreenTool / LinuxToolsHint report
	// which external tools doctor found on PATH on Linux (xdotool
	// for input; scrot/import/gnome-screenshot/grim for capture).
	// LookPath only — doctor never runs them. Empty off Linux.
	LinuxExecutorTool string `json:"linux_executor_tool,omitempty"`
	LinuxScreenTool   string `json:"linux_screen_tool,omitempty"`
	LinuxToolsHint    string `json:"linux_tools_hint,omitempty"`
	// ScreenCapture reports whether POST /v1/screen can capture on
	// this platform; ScreenHint explains the permission or limit.
	// Doctor never captures anything to find out.
	ScreenCapture bool   `json:"screen_capture_available"`
	ScreenHint    string `json:"screen_capture_hint"`
	// WhisperURL is the loopback transcription endpoint and
	// WhisperReachable whether something is listening there (dial
	// only, no audio sent). WhisperHint explains how to enable it.
	WhisperURL       string `json:"whisper_url"`
	WhisperReachable bool   `json:"whisper_reachable"`
	// WhisperStatus is listening | not_running | invalid_url
	// (Phase 7): clearer than a bare bool, which could not tell
	// "start whisper" apart from "fix the URL".
	WhisperStatus         string `json:"whisper_status"`
	WhisperExpectedFormat string `json:"whisper_expected_format"`
	WhisperHint           string `json:"whisper_hint"`
	// ZepaBridgeStatus is disabled | misconfigured | ready for
	// the escalate-only Zepa policy bridge (Phase 8; bundled by
	// default in desktop packages since Phase 9).
	// ZepaBridgeSource is bundled | env | off: where the pair
	// came from. Doctor stats the paths; it never runs the binary.
	ZepaBridgeStatus string `json:"zepa_bridge_status"`
	ZepaBridgeSource string `json:"zepa_bridge_source"`
	ZepaBridgeHint   string `json:"zepa_bridge_hint"`
	// Checklist is the v1.0 diagnostics checklist (Phase 10): one
	// plain verdict per surface a first-time user must get right.
	// Status is ready | action_needed | optional | not_available.
	// It is derived from the fields above and never carries a key
	// value, request text, or screen content. The same ids and
	// statuses are mirrored in Rust (diagnostics module) and Zepa
	// (zepa/diagnostics.zp).
	Checklist []DoctorCheck `json:"v1_checklist"`
	Hints     []string      `json:"permission_hints"`
}

// Doctor builds the report for a resolved config and executor.
func Doctor(cfg Config, executor Executor) DoctorReport {
	names := KeyPresentNames(nil)
	if names == nil {
		names = []string{}
	}
	platform := runtime.GOOS
	if executor != nil {
		platform = executor.Platform()
	}
	screenAvailable, screenHint := screenCaptureStatus()
	linuxExecutorTool, linuxScreenTool, linuxToolsHint := linuxToolReport()
	whisperURL := cfg.WhisperURL
	if whisperURL == "" {
		whisperURL = DefaultWhisperURL
	}
	whisperState, whisperOK, whisperHint := whisperStatus(whisperURL)
	zepaStatus, zepaHint := ZepaBridgeStatus(cfg)
	zepaSource := cfg.ZepaSource
	if zepaSource == "" {
		if cfg.ZepaBin == "" && cfg.ZepaPack == "" {
			zepaSource = ZepaSourceOff
		} else {
			zepaSource = ZepaSourceEnv
		}
	}
	report := DoctorReport{
		Service:               "mm-freefall-brain",
		Version:               Version,
		Addr:                  cfg.Addr,
		Provider:              cfg.Provider,
		Model:                 cfg.Model,
		BaseURL:               cfg.BaseURL,
		KeyPresent:            cfg.APIKey != "",
		KeyEnvNames:           names,
		Executor:              platform,
		LinuxExecutorTool:     linuxExecutorTool,
		LinuxScreenTool:       linuxScreenTool,
		LinuxToolsHint:        linuxToolsHint,
		ScreenCapture:         screenAvailable,
		ScreenHint:            screenHint,
		WhisperURL:            whisperURL,
		WhisperReachable:      whisperOK,
		WhisperStatus:         whisperState,
		WhisperExpectedFormat: WhisperExpectedFormat,
		WhisperHint:           whisperHint,
		ZepaBridgeStatus:      zepaStatus,
		ZepaBridgeSource:      zepaSource,
		ZepaBridgeHint:        zepaHint,
		Hints:                 PermissionHints(runtime.GOOS, cfg),
	}
	report.Checklist = V1Checklist(report)
	return report
}

// DoctorCheck is one row of the v1.0 diagnostics checklist.
type DoctorCheck struct {
	ID     string `json:"id"`
	Label  string `json:"label"`
	Status string `json:"status"` // ready | action_needed | optional | not_available
	Detail string `json:"detail"`
}

// Checklist status words, shared with Rust and Zepa.
const (
	CheckReady        = "ready"
	CheckActionNeeded = "action_needed"
	CheckOptional     = "optional"
	CheckNotAvailable = "not_available"
)

// V1Checklist derives the Phase 10 checklist from a doctor report.
// Pure: it probes nothing, runs nothing, and captures nothing.
func V1Checklist(r DoctorReport) []DoctorCheck {
	checks := []DoctorCheck{
		{ID: "version", Label: "Brain version", Status: CheckReady,
			Detail: "mm-freefall-brain " + r.Version + " (compare with the app; update-check is manual and downloads nothing)"},
	}
	// Planner: demo/ollama need no key; a hosted provider without
	// one cannot plan, and that is the user's one action.
	switch r.Provider {
	case ProviderDemo:
		checks = append(checks, DoctorCheck{ID: "planner", Label: "Planner", Status: CheckReady,
			Detail: "demo planner is offline; instant commands and Demo live need no key and no network"})
	case ProviderOllama:
		checks = append(checks, DoctorCheck{ID: "planner", Label: "Planner", Status: CheckReady,
			Detail: "ollama local model " + r.Model + "; no API key needed (Ollama itself must be running)"})
	case ProviderOpenAICompatible:
		if r.KeyPresent {
			checks = append(checks, DoctorCheck{ID: "planner", Label: "Planner", Status: CheckReady,
				Detail: "openai-compatible model " + r.Model + "; API key present in the environment (value never shown)"})
		} else {
			checks = append(checks, DoctorCheck{ID: "planner", Label: "Planner", Status: CheckActionNeeded,
				Detail: "openai-compatible selected but no API key found; set MM_FREEFALL_API_KEY, OPENAI_API_KEY, or OPENROUTER_API_KEY, or use demo/ollama"})
		}
	default:
		checks = append(checks, DoctorCheck{ID: "planner", Label: "Planner", Status: CheckActionNeeded,
			Detail: "unknown provider; use demo, ollama, or openai-compatible"})
	}
	// Listen address: loopback is the safe default; anything else
	// is an explicit exposure the user should mean.
	if addrIsLoopback(r.Addr) {
		checks = append(checks, DoctorCheck{ID: "listen_address", Label: "Listen address", Status: CheckReady,
			Detail: r.Addr + " is loopback only; other devices cannot reach the brain"})
	} else {
		checks = append(checks, DoctorCheck{ID: "listen_address", Label: "Listen address", Status: CheckActionNeeded,
			Detail: r.Addr + " is not loopback; anyone who can reach it can ask the brain to act — bind 127.0.0.1 unless you mean to expose it"})
	}
	// Executor: desktop platforms have one (permission is the
	// user's grant, named in the hints); elsewhere acting is not
	// available through the brain and Dry-run/Guide still work.
	switch r.Executor {
	case "darwin", "windows", "linux":
		detail := r.Executor + " executor is built in; Background/Drive still need your consent and the OS permission in the hints below"
		if r.Executor == "linux" && r.LinuxExecutorTool == "" {
			checks = append(checks, DoctorCheck{ID: "executor", Label: "Desktop executor", Status: CheckActionNeeded,
				Detail: "linux executor needs xdotool on PATH (for example: sudo apt install xdotool); Dry-run and Guide work without it"})
		} else {
			checks = append(checks, DoctorCheck{ID: "executor", Label: "Desktop executor", Status: CheckReady, Detail: detail})
		}
	default:
		checks = append(checks, DoctorCheck{ID: "executor", Label: "Desktop executor", Status: CheckNotAvailable,
			Detail: "no desktop executor on " + r.Executor + "; Dry-run and Guide work, and Android acts through its own AccessibilityService"})
	}
	if r.ScreenCapture {
		checks = append(checks, DoctorCheck{ID: "screen_capture", Label: "Screen capture", Status: CheckReady,
			Detail: "POST /v1/screen can capture with per-request consent; nothing is captured by doctor"})
	} else {
		checks = append(checks, DoctorCheck{ID: "screen_capture", Label: "Screen capture", Status: CheckNotAvailable,
			Detail: r.ScreenHint})
	}
	switch r.WhisperStatus {
	case WhisperStatusListening:
		checks = append(checks, DoctorCheck{ID: "whisper", Label: "Whisper voice (optional)", Status: CheckReady,
			Detail: "something is listening at " + r.WhisperURL + " (dial only; audio stays on this machine)"})
	case WhisperStatusInvalidURL:
		checks = append(checks, DoctorCheck{ID: "whisper", Label: "Whisper voice (optional)", Status: CheckActionNeeded,
			Detail: "whisper URL is not loopback; fix MM_FREEFALL_WHISPER_URL — audio is never sent elsewhere as a fallback"})
	default:
		checks = append(checks, DoctorCheck{ID: "whisper", Label: "Whisper voice (optional)", Status: CheckOptional,
			Detail: "no local whisper listening; typing and native voice still work, start whisper only if you want brain transcription"})
	}
	switch r.ZepaBridgeStatus {
	case "ready":
		checks = append(checks, DoctorCheck{ID: "zepa_bridge", Label: "Zepa policy bridge", Status: CheckReady,
			Detail: "escalate-only bridge ready (source " + r.ZepaBridgeSource + "); it can only make a step stricter, MM_FREEFALL_ZEPA=off disables it"})
	case "misconfigured":
		checks = append(checks, DoctorCheck{ID: "zepa_bridge", Label: "Zepa policy bridge", Status: CheckActionNeeded,
			Detail: "bridge paths are half-set or missing; set both MM_FREEFALL_ZEPA_BIN and MM_FREEFALL_ZEPA_PACK, or MM_FREEFALL_ZEPA=off — the built-in gate runs alone meanwhile"})
	default:
		checks = append(checks, DoctorCheck{ID: "zepa_bridge", Label: "Zepa policy bridge", Status: CheckOptional,
			Detail: "bridge off (source " + r.ZepaBridgeSource + "); the built-in safety gate runs alone, which is a supported setup"})
	}
	checks = append(checks,
		DoctorCheck{ID: "safety_gate", Label: "Safety gate", Status: CheckReady,
			Detail: "dry-run is the default; send/delete/pay/submit confirm first and passwords are never typed, in every mode"},
		DoctorCheck{ID: "history", Label: "History", Status: CheckOptional,
			Detail: "off by default; opt-in entries are redacted, memory only, last 20, clearable any time"},
		DoctorCheck{ID: "update_check", Label: "Update check", Status: CheckOptional,
			Detail: "manual and check-only (update-check); nothing is downloaded or installed, verify downloads against SHA256SUMS"},
	)
	return checks
}

// addrIsLoopback reports whether a listen address binds loopback
// only. An empty host (":8765") binds every interface, so it is
// not loopback.
func addrIsLoopback(addr string) bool {
	host, _, err := net.SplitHostPort(strings.TrimSpace(addr))
	if err != nil {
		host = strings.TrimSpace(addr)
	}
	switch strings.ToLower(strings.Trim(host, "[]")) {
	case "127.0.0.1", "::1", "localhost":
		return true
	}
	if ip := net.ParseIP(strings.Trim(host, "[]")); ip != nil {
		return ip.IsLoopback()
	}
	return false
}

// PermissionHints explains, per operating system, what a person must
// allow before drive/background mode can touch the screen.
func PermissionHints(goos string, cfg Config) []string {
	hints := []string{}
	switch goos {
	case "darwin":
		hints = append(hints,
			"macOS: give Accessibility permission to the terminal or app running the brain (System Settings > Privacy & Security > Accessibility), or clicks and typing will be silently dropped.",
			"macOS: POST /v1/screen also needs Screen Recording permission for that same app (System Settings > Privacy & Security > Screen Recording), and only captures with \"consent\": true per request.",
		)
	case "windows":
		hints = append(hints,
			"Windows: no special permission is needed for normal apps, but the brain cannot click or type into windows running as Administrator unless the brain also runs as Administrator.",
			"Windows: typing uses SendKeys, which is unreliable for Myanmar and some other non-Latin text.",
		)
	case "linux":
		hints = append(hints,
			"Linux: background/drive input uses xdotool (install it with your distro's package manager, for example: sudo apt install xdotool). xdotool speaks X11, so on Wayland it only reaches XWayland apps; ydotool is a possible Wayland fallback but is not used automatically.",
			"Linux: typing depends on the active X keymap, so Myanmar and other text not on the keymap may be dropped unless a matching layout is active.",
			"Linux: POST /v1/screen uses the first available of scrot, import (ImageMagick), gnome-screenshot, grim, only with \"consent\": true per request. grim works only on wlroots Wayland compositors; GNOME/KDE Wayland capture is not supported yet.",
		)
	case "android":
		hints = append(hints,
			"Android: the brain does not touch the screen. The Mm Freefall app uses its AccessibilityService on the phone instead.",
		)
	default:
		hints = append(hints,
			"This platform has no real executor yet. dry-run and guide modes work; drive/background will report unsupported.",
		)
	}
	switch cfg.Provider {
	case ProviderDemo:
		hints = append(hints, "Planner: demo mode is offline and scripted. Use --provider ollama for a local model, or openai-compatible with an API key in the environment.")
	case ProviderOllama:
		hints = append(hints, "Planner: Ollama must be running locally with the model pulled (for example: ollama pull "+cfg.Model+"). No API key is needed.")
	case ProviderOpenAICompatible:
		if cfg.APIKey == "" {
			hints = append(hints, "Planner: no API key found. Set MM_FREEFALL_API_KEY, OPENAI_API_KEY, or OPENROUTER_API_KEY in the environment before starting the brain. Keys are never accepted as flags.")
		} else {
			hints = append(hints, "Planner: API key found in "+cfg.KeyName+" (value never shown).")
		}
	}
	hints = append(hints, "Safety: dry-run and guide never execute. Passwords, PINs, and one-time codes are never typed. Send/delete/pay/submit steps always need explicit confirmation.")
	return hints
}
