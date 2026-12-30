//go:build darwin

package brain

import (
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strings"
)

// captureScreen takes one macOS screenshot with the system
// screencapture tool (-x: no shutter sound, -t png). It writes to a
// temp file, reads it back, and deletes it; the image is never kept
// on disk. The terminal or app running the brain needs Screen
// Recording permission, or macOS fails the capture (or returns only
// the wallpaper/menu bar on some versions).
func captureScreen(ctx context.Context) ([]byte, error) {
	tmp, err := os.CreateTemp("", "mm-freefall-screen-*.png")
	if err != nil {
		return nil, fmt.Errorf("could not create a temp file for the screenshot: %w", err)
	}
	path := tmp.Name()
	_ = tmp.Close()
	defer os.Remove(path)

	out, err := exec.CommandContext(ctx, "/usr/sbin/screencapture", "-x", "-t", "png", path).CombinedOutput()
	if err != nil {
		return nil, fmt.Errorf("screen capture failed (%v: %s). Give Screen Recording permission to the terminal or app running the brain: System Settings > Privacy & Security > Screen Recording, then restart the brain",
			err, truncate(strings.TrimSpace(string(out)), 200))
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, fmt.Errorf("could not read the captured screenshot: %w", err)
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, maxRawCaptureBytes+1))
	if err != nil {
		return nil, fmt.Errorf("could not read the captured screenshot: %w", err)
	}
	if len(data) == 0 {
		return nil, fmt.Errorf("screen capture produced an empty image. Give Screen Recording permission to the terminal or app running the brain: System Settings > Privacy & Security > Screen Recording, then restart the brain")
	}
	return data, nil
}

// screenCaptureStatus reports availability and the permission hint
// for doctor. It only stats the system tool; it never captures.
func screenCaptureStatus() (available bool, hint string) {
	if _, err := os.Stat("/usr/sbin/screencapture"); err != nil {
		return false, "macOS: /usr/sbin/screencapture was not found, so POST /v1/screen cannot capture here."
	}
	return true, "macOS: POST /v1/screen captures only with \"consent\": true per request. The terminal or app running the brain needs Screen Recording permission (System Settings > Privacy & Security > Screen Recording), or captures fail."
}
