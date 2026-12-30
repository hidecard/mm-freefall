//go:build windows

package brain

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"strconv"
	"strings"
)

// windowsExecutor drives Windows through one fixed PowerShell script.
// Every value (coordinates, text, keys, app name) travels in an
// environment variable, never inside the script text, so user input
// cannot become PowerShell syntax. Typing uses SendKeys with its
// special characters escaped by EscapeSendKeys; note SendKeys is
// unreliable for some non-Latin scripts, including Myanmar text, so
// typing Burmese on Windows may need the app's own input path.
type windowsExecutor struct{}

func NewExecutor() Executor { return windowsExecutor{} }

func (windowsExecutor) Platform() string { return "windows" }

// windowsScript is constant. It reads only MMFF_* environment values.
const windowsScript = `
$ErrorActionPreference = 'Stop'
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class MmffInput {
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags, int dx, int dy, int data, UIntPtr extra);
}
"@
Add-Type -AssemblyName System.Windows.Forms
switch ($env:MMFF_KIND) {
  'click' {
    if ([int]$env:MMFF_X -ge 0 -and [int]$env:MMFF_Y -ge 0) {
      [MmffInput]::SetCursorPos([int]$env:MMFF_X, [int]$env:MMFF_Y) | Out-Null
    }
    [MmffInput]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
    [MmffInput]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
  }
  'drag' {
    [MmffInput]::SetCursorPos([int]$env:MMFF_X, [int]$env:MMFF_Y) | Out-Null
    [MmffInput]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
    [MmffInput]::SetCursorPos([int]$env:MMFF_X2, [int]$env:MMFF_Y2) | Out-Null
    [MmffInput]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
  }
  'scroll' {
    $delta = 120
    if ($env:MMFF_DIR -eq 'down') { $delta = -120 }
    [MmffInput]::mouse_event(0x0800, 0, 0, $delta, [UIntPtr]::Zero)
  }
  'type'  { [System.Windows.Forms.SendKeys]::SendWait($env:MMFF_TEXT) }
  'press' { [System.Windows.Forms.SendKeys]::SendWait($env:MMFF_KEYS) }
  'open_app' { Start-Process $env:MMFF_APP }
  default { throw "unknown MMFF_KIND" }
}
`

var windowsKeyNames = map[string]string{
	"enter": "{ENTER}", "return": "{ENTER}", "esc": "{ESC}",
	"escape": "{ESC}", "tab": "{TAB}", "space": " ",
	"delete": "{DELETE}", "backspace": "{BACKSPACE}",
	"left": "{LEFT}", "right": "{RIGHT}", "up": "{UP}", "down": "{DOWN}",
	"home": "{HOME}", "end": "{END}",
	"pagedown": "{PGDN}", "pageup": "{PGUP}",
	"plus": "{+}", "minus": "-",
}

// windowsSendKeysChord converts "ctrl+shift+t" to SendKeys syntax.
func windowsSendKeysChord(keys string) (string, error) {
	modifiers, key := splitKeys(keys)
	var b strings.Builder
	for _, m := range modifiers {
		switch m {
		case "ctrl", "control":
			b.WriteByte('^')
		case "alt", "option":
			b.WriteByte('%')
		case "shift":
			b.WriteByte('+')
		case "cmd", "command", "win", "meta", "super":
			return "", fmt.Errorf("the Windows key cannot be sent with SendKeys; use ctrl-based shortcuts instead")
		default:
			return "", fmt.Errorf("unknown modifier %q", m)
		}
	}
	if named, ok := windowsKeyNames[key]; ok {
		b.WriteString(named)
	} else if len([]rune(key)) == 1 {
		b.WriteString(EscapeSendKeys(key))
	} else {
		return "", fmt.Errorf("unknown key %q", key)
	}
	return b.String(), nil
}

func (windowsExecutor) Execute(ctx context.Context, a Action) (string, error) {
	if detail, handled, err := sharedStep(ctx, a); handled {
		return detail, err
	}
	env := []string{
		"MMFF_KIND=" + string(a.Kind),
		"MMFF_X=" + strconv.Itoa(a.X),
		"MMFF_Y=" + strconv.Itoa(a.Y),
		"MMFF_X2=" + strconv.Itoa(a.X2),
		"MMFF_Y2=" + strconv.Itoa(a.Y2),
	}
	detail := ""
	switch a.Kind {
	case ActionClick:
		if a.X < 0 || a.Y < 0 {
			detail = "clicked at the current pointer position"
		} else {
			detail = fmt.Sprintf("clicked at %d,%d", a.X, a.Y)
		}
	case ActionDrag:
		detail = fmt.Sprintf("dragged %d,%d to %d,%d", a.X, a.Y, a.X2, a.Y2)
	case ActionScroll:
		env = append(env, "MMFF_DIR="+a.Text)
		detail = "scrolled " + a.Text
	case ActionType:
		env = append(env, "MMFF_TEXT="+EscapeSendKeys(a.Text))
		detail = "typed text"
	case ActionPress:
		chord, err := windowsSendKeysChord(a.Keys)
		if err != nil {
			return "", err
		}
		env = append(env, "MMFF_KEYS="+chord)
		detail = "pressed " + a.Keys
	case ActionOpenApp:
		if err := ValidateAppName(a.App); err != nil {
			return "", err
		}
		env = append(env, "MMFF_APP="+strings.TrimSpace(a.App))
		detail = "opened " + a.App
	default:
		return "", fmt.Errorf("unsupported action %q", a.Kind)
	}

	cmd := exec.CommandContext(ctx, "powershell",
		"-NoProfile", "-NonInteractive", "-Command", windowsScript)
	cmd.Env = append(os.Environ(), env...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		return "", fmt.Errorf("powershell executor failed: %v: %s",
			err, truncate(strings.TrimSpace(string(out)), 200))
	}
	return detail, nil
}
