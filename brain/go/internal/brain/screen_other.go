//go:build !darwin && !windows && !linux

package brain

import (
	"context"
	"fmt"
	"runtime"
)

// captureScreen is honestly unsupported off macOS/Windows/Linux.
// Android captures on-device in the app, not through this brain.
func captureScreen(_ context.Context) ([]byte, error) {
	return nil, fmt.Errorf("%w: no screen capturer for %s yet (macOS and Windows are supported; on Android the app captures on-device)",
		errScreenUnsupported, runtime.GOOS)
}

// screenCaptureStatus reports availability and the hint for doctor.
func screenCaptureStatus() (available bool, hint string) {
	return false, fmt.Sprintf("%s: POST /v1/screen is not supported yet. Screen capture works on macOS, Windows, and Linux; on Android the app captures on-device.", runtime.GOOS)
}
