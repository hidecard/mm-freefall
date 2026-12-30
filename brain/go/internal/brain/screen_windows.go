//go:build windows

package brain

import (
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strings"
)

// windowsScreenScript is constant. The only value it reads is the
// temp file path from the MMFF_SCREEN_PATH environment variable, so
// nothing a client sends can become PowerShell syntax. It captures
// the primary screen only: on multi-monitor setups other displays
// are not included, and under display scaling the bounds are the
// logical (scaled) size PowerShell reports, which may differ from
// physical pixels.
const windowsScreenScript = `
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
$graphics = [System.Drawing.Graphics]::FromImage($bmp)
try {
  $graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
  $bmp.Save($env:MMFF_SCREEN_PATH, [System.Drawing.Imaging.ImageFormat]::Png)
} finally {
  $graphics.Dispose()
  $bmp.Dispose()
}
`

// captureScreen takes one Windows screenshot of the primary screen
// via the fixed PowerShell script above. The PNG goes to a temp
// file, is read back, and is deleted; it is never kept on disk.
func captureScreen(ctx context.Context) ([]byte, error) {
	tmp, err := os.CreateTemp("", "mm-freefall-screen-*.png")
	if err != nil {
		return nil, fmt.Errorf("could not create a temp file for the screenshot: %w", err)
	}
	path := tmp.Name()
	_ = tmp.Close()
	defer os.Remove(path)

	cmd := exec.CommandContext(ctx, "powershell",
		"-NoProfile", "-NonInteractive", "-Command", windowsScreenScript)
	cmd.Env = append(os.Environ(), "MMFF_SCREEN_PATH="+path)
	out, err := cmd.CombinedOutput()
	if err != nil {
		return nil, fmt.Errorf("screen capture failed: %v: %s",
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
		return nil, fmt.Errorf("screen capture produced an empty image")
	}
	return data, nil
}

// screenCaptureStatus reports availability and the limit hint for
// doctor. It never captures.
func screenCaptureStatus() (available bool, hint string) {
	return true, "Windows: POST /v1/screen captures the primary screen only, and only with \"consent\": true per request. Under display scaling the image size is the logical size Windows reports, which may differ from physical pixels."
}
