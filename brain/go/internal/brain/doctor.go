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
	// ScreenCapture reports whether POST /v1/screen can capture on
	// this platform; ScreenHint explains the permission or limit.
	// Doctor never captures anything to find out.
	ScreenCapture bool   `json:"screen_capture_available"`
	ScreenHint    string `json:"screen_capture_hint"`
	// WhisperURL is the loopback transcription endpoint and
	// WhisperReachable whether something is listening there (dial
	// only, no audio sent). WhisperHint explains how to enable it.
	WhisperURL       string   `json:"whisper_url"`
	WhisperReachable bool     `json:"whisper_reachable"`
	WhisperHint      string   `json:"whisper_hint"`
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
	whisperURL := cfg.WhisperURL
	if whisperURL == "" {
		whisperURL = DefaultWhisperURL
	}
	whisperOK, whisperHint := whisperReachable(whisperURL)
	return DoctorReport{
		Service:          "mm-freefall-brain",
		Version:          Version,
		Addr:             cfg.Addr,
		Provider:         cfg.Provider,
		Model:            cfg.Model,
		BaseURL:          cfg.BaseURL,
		KeyPresent:       cfg.APIKey != "",
		KeyEnvNames:      names,
		Executor:         platform,
		ScreenCapture:    screenAvailable,
		ScreenHint:       screenHint,
		WhisperURL:       whisperURL,
		WhisperReachable: whisperOK,
		WhisperHint:      whisperHint,
		Hints:            PermissionHints(runtime.GOOS, cfg),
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
			"Linux: no real executor yet. dry-run and guide modes work; drive/background will report unsupported.",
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
