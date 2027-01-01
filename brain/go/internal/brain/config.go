package brain

import (
	"fmt"
	"os"
	"strings"
)

// Provider names a planner backend.
type Provider string

const (
	ProviderDemo             Provider = "demo"
	ProviderOpenAICompatible Provider = "openai-compatible"
	ProviderOllama           Provider = "ollama"
)

// Valid reports whether p is a known provider.
func (p Provider) Valid() bool {
	switch p {
	case ProviderDemo, ProviderOpenAICompatible, ProviderOllama:
		return true
	}
	return false
}

// Default endpoints and models. All three can be overridden by flags.
const (
	DefaultAddr        = "127.0.0.1:8765"
	DefaultOpenAIBase  = "https://api.openai.com/v1"
	DefaultOpenRouter  = "https://openrouter.ai/api/v1"
	DefaultOllamaBase  = "http://127.0.0.1:11434/v1"
	DefaultOpenAIModel = "gpt-4o-mini"
	DefaultOllamaModel = "llama3.1"
)

// KeyEnvNames are the environment variables a planner key may come from,
// in priority order. Keys are read from the environment only; they are
// never accepted as flags, never logged, and never sent back to clients.
var KeyEnvNames = []string{
	"MM_FREEFALL_API_KEY",
	"OPENAI_API_KEY",
	"OPENROUTER_API_KEY",
}

// Config is the resolved brain configuration.
type Config struct {
	Addr     string   `json:"addr"`
	Provider Provider `json:"provider"`
	Model    string   `json:"model"`
	BaseURL  string   `json:"base_url"`

	// WhisperURL is the loopback whisper server POST /v1/transcribe
	// forwards audio to (see transcribe.go). It is validated as
	// literal loopback before every use, so it is safe to show.
	WhisperURL string `json:"whisper_url,omitempty"`

	// RegistryDir is the community pack registry directory served
	// at GET /v1/packs. Empty means discover ./registry (or the
	// MM_FREEFALL_REGISTRY environment variable); when no registry
	// is present the endpoint serves a plain empty index.
	RegistryDir string `json:"registry_dir,omitempty"`

	// ZepaBin / ZepaPack are the brain-Zepa bridge paths
	// (zepa_bridge.go). Phase 9: Zepa is primary by default in
	// desktop packages — when neither path is set explicitly the
	// brain auto-detects a bundled zepa binary + decision pack
	// beside its own executable (or in ../Resources) and enables
	// the escalate-only bridge. MM_FREEFALL_ZEPA=off disables it
	// outright; MM_FREEFALL_ZEPA_BIN / MM_FREEFALL_ZEPA_PACK still
	// name a trusted pair explicitly and win over the bundle.
	ZepaBin  string `json:"zepa_bin,omitempty"`
	ZepaPack string `json:"zepa_pack,omitempty"`
	// ZepaSource records where the bridge paths came from after
	// ResolveConfig: "bundled" (auto-detected beside the brain),
	// "env" (explicit MM_FREEFALL_ZEPA_BIN/PACK or caller-set), or
	// "off" (MM_FREEFALL_ZEPA=off, or nothing bundled/explicit —
	// built-in gate only). Doctor and /health report it.
	ZepaSource string `json:"zepa_source,omitempty"`
	// ZepaSearchDir overrides the directory bundled-zepa discovery
	// starts from (default: the brain executable's directory).
	// It exists for tests with fake files; it is never serialized.
	ZepaSearchDir string `json:"-"`

	// APIKey is deliberately excluded from JSON so a Config can never
	// leak its key into a response or a log line by accident.
	APIKey string `json:"-"`
	// KeyName records which environment variable supplied the key
	// (the name only, never the value).
	KeyName string `json:"key_env_name,omitempty"`
}

// KeyPresentNames lists which of KeyEnvNames are set in the environment.
// It returns names only; values are never exposed.
func KeyPresentNames(getenv func(string) string) []string {
	if getenv == nil {
		getenv = os.Getenv
	}
	var names []string
	for _, name := range KeyEnvNames {
		if strings.TrimSpace(getenv(name)) != "" {
			names = append(names, name)
		}
	}
	return names
}

// ResolveConfig fills defaults for empty fields and reads the API key
// from the environment. getenv may be nil to use os.Getenv.
func ResolveConfig(cfg Config, getenv func(string) string) (Config, error) {
	if getenv == nil {
		getenv = os.Getenv
	}
	if cfg.Addr == "" {
		cfg.Addr = DefaultAddr
	}
	if cfg.Provider == "" {
		cfg.Provider = ProviderDemo
	}
	if !cfg.Provider.Valid() {
		return cfg, fmt.Errorf("unknown provider %q (want demo, openai-compatible, or ollama)", cfg.Provider)
	}

	// Pick the first key that is present, remembering only its name.
	cfg.APIKey = ""
	cfg.KeyName = ""
	for _, name := range KeyEnvNames {
		if v := strings.TrimSpace(getenv(name)); v != "" {
			cfg.APIKey = v
			cfg.KeyName = name
			break
		}
	}

	switch cfg.Provider {
	case ProviderOllama:
		if cfg.BaseURL == "" {
			cfg.BaseURL = DefaultOllamaBase
		}
		if cfg.Model == "" {
			cfg.Model = DefaultOllamaModel
		}
	case ProviderOpenAICompatible:
		if cfg.BaseURL == "" {
			// An OpenRouter key with no explicit base URL almost
			// certainly means OpenRouter.
			if cfg.KeyName == "OPENROUTER_API_KEY" {
				cfg.BaseURL = DefaultOpenRouter
			} else {
				cfg.BaseURL = DefaultOpenAIBase
			}
		}
		if cfg.Model == "" {
			cfg.Model = DefaultOpenAIModel
		}
	case ProviderDemo:
		// The demo planner is offline; base URL and model stay empty
		// unless the user set them, so doctor output stays honest.
	}
	cfg.BaseURL = strings.TrimRight(cfg.BaseURL, "/")
	if cfg.WhisperURL == "" {
		cfg.WhisperURL = strings.TrimSpace(getenv(WhisperURLEnv))
	}
	if cfg.WhisperURL == "" {
		cfg.WhisperURL = DefaultWhisperURL
	}
	if cfg.RegistryDir == "" {
		cfg.RegistryDir = strings.TrimSpace(getenv(RegistryEnv))
	}
	// Zepa bridge resolution (Phase 9), in priority order:
	//   1. MM_FREEFALL_ZEPA=off — explicit off, always wins, even
	//      over explicit paths and a bundled pair.
	//   2. Explicit paths (caller-set or MM_FREEFALL_ZEPA_BIN /
	//      MM_FREEFALL_ZEPA_PACK) — source "env". A half-set pair
	//      stays half-set so doctor reports it misconfigured; the
	//      bundle never silently fills the other half.
	//   3. Bundled pair auto-detected beside the brain executable
	//      (or ../Resources) — source "bundled", the desktop
	//      package default.
	//   4. Nothing found — source "off", built-in gate only.
	if zepaExplicitOff(getenv(ZepaEnv)) {
		cfg.ZepaBin, cfg.ZepaPack, cfg.ZepaSource = "", "", ZepaSourceOff
		return cfg, nil
	}
	if cfg.ZepaBin == "" {
		cfg.ZepaBin = strings.TrimSpace(getenv(ZepaBinEnv))
	}
	if cfg.ZepaPack == "" {
		cfg.ZepaPack = strings.TrimSpace(getenv(ZepaPackEnv))
	}
	switch {
	case cfg.ZepaBin != "" || cfg.ZepaPack != "":
		cfg.ZepaSource = ZepaSourceEnv
	default:
		if bin, pack, ok := DiscoverBundledZepa(cfg.ZepaSearchDir); ok {
			cfg.ZepaBin, cfg.ZepaPack, cfg.ZepaSource = bin, pack, ZepaSourceBundled
		} else {
			cfg.ZepaSource = ZepaSourceOff
		}
	}
	return cfg, nil
}

// WithProvider returns a copy of the config switched to another provider,
// re-applying that provider's defaults where the current values were
// only defaults for the old provider. Explicit user values are kept when
// they still make sense; a localhost Ollama base is dropped when moving
// to a hosted provider and vice versa.
func (c Config) WithProvider(p Provider) (Config, error) {
	if p == "" || p == c.Provider {
		return c, nil
	}
	next := c
	next.Provider = p
	switch p {
	case ProviderOllama:
		if next.BaseURL == "" || next.BaseURL == DefaultOpenAIBase || next.BaseURL == DefaultOpenRouter {
			next.BaseURL = DefaultOllamaBase
		}
		if next.Model == "" || next.Model == DefaultOpenAIModel {
			next.Model = DefaultOllamaModel
		}
	case ProviderOpenAICompatible:
		if next.BaseURL == "" || next.BaseURL == DefaultOllamaBase {
			if next.KeyName == "OPENROUTER_API_KEY" {
				next.BaseURL = DefaultOpenRouter
			} else {
				next.BaseURL = DefaultOpenAIBase
			}
		}
		if next.Model == "" || next.Model == DefaultOllamaModel {
			next.Model = DefaultOpenAIModel
		}
	case ProviderDemo:
		// Keep model/base as-is for display; demo ignores them.
	}
	if !next.Provider.Valid() {
		return c, fmt.Errorf("unknown provider %q", p)
	}
	return next, nil
}
