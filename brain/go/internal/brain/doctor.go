package brain

import "runtime"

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
	ZepaBridgeStatus string   `json:"zepa_bridge_status"`
	ZepaBridgeSource string   `json:"zepa_bridge_source"`
	ZepaBridgeHint   string   `json:"zepa_bridge_hint"`
	Hints            []string `json:"permission_hints"`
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
	return DoctorReport{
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
