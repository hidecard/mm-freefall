package brain

import (
	"bytes"
	"context"
	"fmt"
	"image/png"
	"regexp"
	"strings"
	"sync"
	"time"
)

// Executor carries out one gated action on the real machine, or
// honestly reports that it cannot. Implementations live in
// executor_darwin.go, executor_windows.go, and executor_other.go.
type Executor interface {
	// Execute performs the action and returns a short human detail.
	Execute(ctx context.Context, a Action) (string, error)
	// Platform names the executor, e.g. "darwin", "windows", "dry-run".
	Platform() string
}

// DryRunExecutor records actions and executes nothing. It backs the
// dry-run and guide modes and is safe on every platform.
type DryRunExecutor struct {
	mu       sync.Mutex
	Recorded []Action
}

func (d *DryRunExecutor) Platform() string { return "dry-run" }

func (d *DryRunExecutor) Execute(_ context.Context, a Action) (string, error) {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.Recorded = append(d.Recorded, a)
	return "recorded only, nothing executed", nil
}

// UnsupportedExecutor is the honest answer on platforms with no real
// executor yet. Android drives the screen through its in-app
// AccessibilityService instead of this brain; Linux desktop support is
// future work.
type UnsupportedExecutor struct{ GOOS string }

func (u UnsupportedExecutor) Platform() string { return u.GOOS }

func (u UnsupportedExecutor) Execute(_ context.Context, _ Action) (string, error) {
	return "", fmt.Errorf("no executor for %s yet: use dry-run/guide here, macOS or Windows for drive mode, or the Android app's AccessibilityService", u.GOOS)
}

// sharedStep handles the actions every platform treats the same way:
// wait and say never touch the input devices. It returns handled=true
// when the platform executor has nothing left to do.
func sharedStep(ctx context.Context, a Action) (detail string, handled bool, err error) {
	switch a.Kind {
	case ActionWait:
		ms := a.Ms
		if ms > 10000 {
			ms = 10000
		}
		select {
		case <-time.After(time.Duration(ms) * time.Millisecond):
			return fmt.Sprintf("waited %dms", ms), true, nil
		case <-ctx.Done():
			return "", true, ctx.Err()
		}
	case ActionScreenshot:
		// Gate has already required explicit confirmation. Capture
		// one frame, report its size, store nothing: the image
		// itself only ever leaves via a consented /v1/screen or a
		// vision plan the user asked for.
		raw, err := captureScreen(ctx)
		if err != nil {
			return "", true, err
		}
		if cfg, err := png.DecodeConfig(bytes.NewReader(raw)); err == nil {
			return fmt.Sprintf("screenshot captured %dx%d (not stored)", cfg.Width, cfg.Height), true, nil
		}
		return "screenshot captured (not stored)", true, nil
	case ActionSay:
		// Speech belongs to the app (it owns the voice); the brain
		// only confirms the line was part of the plan.
		return "say: " + a.Text, true, nil
	}
	return "", false, nil
}

// appNamePattern is the allowlist shape for open_app names: letters,
// digits, spaces, dots, dashes, underscores, plus. No shell or script
// metacharacters ever reach an executor through an app name.
var appNamePattern = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9 .+_-]*$`)

// ValidateAppName rejects app names that could smuggle script syntax.
func ValidateAppName(app string) error {
	app = strings.TrimSpace(app)
	if app == "" || len(app) > 80 || !appNamePattern.MatchString(app) {
		return fmt.Errorf("app name %q is not allowed: use plain letters, digits, spaces, dots, dashes", app)
	}
	return nil
}

// splitKeys breaks "ctrl+shift+t" into modifiers and the final key.
func splitKeys(keys string) (modifiers []string, key string) {
	parts := strings.Split(strings.ToLower(strings.TrimSpace(keys)), "+")
	for i, part := range parts {
		part = strings.TrimSpace(part)
		if i == len(parts)-1 {
			key = part
		} else if part != "" {
			modifiers = append(modifiers, part)
		}
	}
	return modifiers, key
}
