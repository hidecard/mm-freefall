//go:build !darwin && !windows

package brain

import "runtime"

// NewExecutor returns the platform executor. On Linux and other
// systems there is no real executor yet, so drive/background modes
// fail honestly while dry-run and guide work fully. Android does not
// use this brain to touch the screen; the app's AccessibilityService
// does that job on-device.
func NewExecutor() Executor {
	return UnsupportedExecutor{GOOS: runtime.GOOS}
}
