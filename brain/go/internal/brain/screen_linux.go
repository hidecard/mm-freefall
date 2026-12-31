//go:build linux

package brain

import (
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// Linux screen capture shells out to whichever screenshot tool the
// machine already has, in this order: scrot, ImageMagick's import,
// gnome-screenshot, then grim. The first three speak X11 (on Wayland
// they see at most XWayland content, and often fail); grim speaks
// the wlroots screencopy protocol, so it works on Sway/Hyprland
// style compositors but not on GNOME or KDE Wayland, which only
// allow capture through their own portals. There is no portal
// support yet, so on those desktops capture may honestly fail.
//
// Consent is enforced upstream (POST /v1/screen and the MCP tool
// require "consent": true per capture) before captureScreen runs.
// The PNG passes through a temp directory that is deleted
// immediately; nothing is stored or logged.
var linuxScreenTools = []string{"scrot", "import", "gnome-screenshot", "grim"}

// linuxScreenArgs is the exact argument list that makes tool write a
// PNG to path. Arguments only, never a shell.
func linuxScreenArgs(tool, path string) ([]string, error) {
	switch tool {
	case "scrot":
		return []string{path}, nil
	case "import":
		return []string{"-window", "root", path}, nil
	case "gnome-screenshot":
		return []string{"-f", path}, nil
	case "grim":
		return []string{path}, nil
	}
	return nil, fmt.Errorf("unknown Linux screen tool %q", tool)
}

// linuxScreenToolsAvailable lists the installed capture tools in
// preference order. LookPath only; nothing is run.
func linuxScreenToolsAvailable(lookPath lookPathFunc) []string {
	available := []string{}
	for _, tool := range linuxScreenTools {
		if _, err := lookPath(tool); err == nil {
			available = append(available, tool)
		}
	}
	return available
}

// selectLinuxScreenTool returns the first available capture tool.
func selectLinuxScreenTool(lookPath lookPathFunc) (string, error) {
	if available := linuxScreenToolsAvailable(lookPath); len(available) > 0 {
		return available[0], nil
	}
	return "", linuxScreenMissingError()
}

// linuxScreenMissingError is the plain no-tool answer. It wraps
// errScreenUnsupported so the API answers 501, and lists every tool
// that would work.
func linuxScreenMissingError() error {
	return fmt.Errorf("%w: no Linux screenshot tool is installed. Install one of %s with your distro's package manager (for example: sudo apt install scrot, or grim on a wlroots Wayland session), then try again",
		errScreenUnsupported, strings.Join(linuxScreenTools, ", "))
}

// captureScreen tries the available tools in preference order until
// one produces a PNG. A tool that is installed but cannot capture
// this session (scrot on Wayland, grim on GNOME) falls through to
// the next; if every available tool fails, the error says what each
// one reported.
func captureScreen(ctx context.Context) ([]byte, error) {
	available := linuxScreenToolsAvailable(exec.LookPath)
	if len(available) == 0 {
		return nil, linuxScreenMissingError()
	}
	dir, err := os.MkdirTemp("", "mm-freefall-screen-")
	if err != nil {
		return nil, fmt.Errorf("could not create a temp directory for the screenshot: %w", err)
	}
	defer os.RemoveAll(dir)
	path := filepath.Join(dir, "screen.png")

	failures := []string{}
	for _, tool := range available {
		args, err := linuxScreenArgs(tool, path)
		if err != nil {
			continue
		}
		_ = os.Remove(path)
		out, err := exec.CommandContext(ctx, tool, args...).CombinedOutput()
		if err != nil {
			failures = append(failures, fmt.Sprintf("%s: %v: %s",
				tool, err, truncate(strings.TrimSpace(string(out)), 120)))
			continue
		}
		data, err := readCaptureFile(path)
		if err != nil {
			failures = append(failures, fmt.Sprintf("%s: %v", tool, err))
			continue
		}
		return data, nil
	}
	return nil, fmt.Errorf("screen capture failed with every installed tool (%s). "+
		"On Wayland, scrot/import/gnome-screenshot cannot see native Wayland windows and grim only works on wlroots compositors (Sway, Hyprland); "+
		"GNOME/KDE Wayland capture needs a portal, which is not supported yet",
		strings.Join(failures, "; "))
}

func readCaptureFile(path string) ([]byte, error) {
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
		return nil, fmt.Errorf("capture produced an empty image")
	}
	return data, nil
}

// screenCaptureStatus reports availability and the hint for doctor.
// It only looks tools up on PATH; it never captures.
func screenCaptureStatus() (available bool, hint string) {
	tools := linuxScreenToolsAvailable(exec.LookPath)
	if len(tools) == 0 {
		return false, fmt.Sprintf("Linux: POST /v1/screen needs one of %s, and none is installed. Install one with your distro's package manager (for example: sudo apt install scrot, or grim on a wlroots Wayland session).",
			strings.Join(linuxScreenTools, ", "))
	}
	return true, fmt.Sprintf("Linux: POST /v1/screen captures only with \"consent\": true per request, using %s (first available of %s). X11 tools cannot see native Wayland windows; grim works only on wlroots compositors, not GNOME/KDE Wayland.",
		tools[0], strings.Join(linuxScreenTools, ", "))
}
