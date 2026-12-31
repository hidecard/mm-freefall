//go:build linux

package brain

import (
	"fmt"
	"os/exec"
	"strings"
)

// linuxToolReport names the Linux executor/screen tools doctor found
// on PATH. LookPath only: doctor never runs a tool, never clicks,
// and never captures to find out.
func linuxToolReport() (executorTool, screenTool, hint string) {
	if _, err := exec.LookPath("xdotool"); err == nil {
		executorTool = "xdotool"
	}
	if tool, err := selectLinuxScreenTool(exec.LookPath); err == nil {
		screenTool = tool
	}
	_, ydotoolErr := exec.LookPath("ydotool")

	executorPart := "executor tool xdotool is missing (install it for background/drive input; dry-run and guide work without it)"
	if executorTool != "" {
		executorPart = "executor tool xdotool is present (X11; on Wayland it reaches XWayland apps only)"
	}
	screenPart := fmt.Sprintf("no screen tool found (install one of %s)",
		strings.Join(linuxScreenTools, ", "))
	if screenTool != "" {
		screenPart = "screen tool " + screenTool + " would be used first"
	}
	ydotoolPart := "ydotool is not installed"
	if ydotoolErr == nil {
		ydotoolPart = "ydotool is installed (noted as a Wayland fallback; not used automatically)"
	}
	hint = fmt.Sprintf("Linux tools, checked by PATH lookup only, nothing run: %s; %s; %s.",
		executorPart, screenPart, ydotoolPart)
	return executorTool, screenTool, hint
}
