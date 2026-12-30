//go:build darwin

package brain

import (
	"context"
	"fmt"
	"os/exec"
	"strings"
)

// darwinExecutor drives macOS through osascript. Clicks and drags use
// a fixed JavaScript-for-Automation script with integer coordinates
// formatted in (integers cannot smuggle script); typing and keys use
// System Events with text escaped by EscapeAppleScriptString. No user
// text ever reaches a shell.
//
// The app or terminal running the brain needs Accessibility permission
// (System Settings > Privacy & Security > Accessibility), or macOS
// will silently drop the synthetic input.
type darwinExecutor struct{}

func NewExecutor() Executor { return darwinExecutor{} }

func (darwinExecutor) Platform() string { return "darwin" }

func runOsascript(ctx context.Context, language, script string) error {
	args := []string{}
	if language != "" {
		args = append(args, "-l", language)
	}
	args = append(args, "-e", script)
	out, err := exec.CommandContext(ctx, "osascript", args...).CombinedOutput()
	if err != nil {
		return fmt.Errorf("osascript failed: %v: %s", err, truncate(strings.TrimSpace(string(out)), 200))
	}
	return nil
}

// clickScript posts a left click at x,y, or at the current pointer
// position when either coordinate is -1. Only validated integers are
// formatted into the script.
func clickScript(x, y int) string {
	return fmt.Sprintf(`ObjC.import('CoreGraphics');
var x = %d, y = %d;
if (x < 0 || y < 0) {
  var loc = $.CGEventGetLocation($.CGEventCreate(null));
  x = loc.x; y = loc.y;
}
function post(type, px, py) {
  var e = $.CGEventCreateMouseEvent(null, type, {x: px, y: py}, 0);
  $.CGEventPost(0, e);
}
post(1, x, y);
post(2, x, y);`, x, y)
}

// dragScript presses at x1,y1, drags to x2,y2, and releases.
// CGEvent types: 1 = left down, 6 = left dragged, 2 = left up.
func dragScript(x1, y1, x2, y2 int) string {
	return fmt.Sprintf(`ObjC.import('CoreGraphics');
function post(type, px, py) {
  var e = $.CGEventCreateMouseEvent(null, type, {x: px, y: py}, 0);
  $.CGEventPost(0, e);
}
post(1, %d, %d);
post(6, %d, %d);
post(2, %d, %d);`, x1, y1, x2, y2, x2, y2)
}

var darwinKeyCodes = map[string]int{
	"enter": 36, "return": 36, "esc": 53, "escape": 53, "tab": 48,
	"space": 49, "delete": 51, "backspace": 51, "forwarddelete": 117,
	"left": 123, "right": 124, "down": 125, "up": 126,
	"home": 115, "end": 119, "pagedown": 121, "pageup": 116,
}

var darwinModifiers = map[string]string{
	"cmd": "command down", "command": "command down",
	"win": "command down", "meta": "command down", "super": "command down",
	"ctrl": "control down", "control": "control down",
	"alt": "option down", "option": "option down",
	"shift": "shift down",
}

func darwinUsingClause(modifiers []string) (string, error) {
	if len(modifiers) == 0 {
		return "", nil
	}
	parts := make([]string, 0, len(modifiers))
	for _, m := range modifiers {
		phrase, ok := darwinModifiers[m]
		if !ok {
			return "", fmt.Errorf("unknown modifier %q", m)
		}
		parts = append(parts, phrase)
	}
	return " using {" + strings.Join(parts, ", ") + "}", nil
}

func (darwinExecutor) Execute(ctx context.Context, a Action) (string, error) {
	if detail, handled, err := sharedStep(ctx, a); handled {
		return detail, err
	}
	switch a.Kind {
	case ActionClick:
		if err := runOsascript(ctx, "JavaScript", clickScript(a.X, a.Y)); err != nil {
			return "", err
		}
		if a.X < 0 || a.Y < 0 {
			return "clicked at the current pointer position", nil
		}
		return fmt.Sprintf("clicked at %d,%d", a.X, a.Y), nil
	case ActionDrag:
		if err := runOsascript(ctx, "JavaScript", dragScript(a.X, a.Y, a.X2, a.Y2)); err != nil {
			return "", err
		}
		return fmt.Sprintf("dragged %d,%d to %d,%d", a.X, a.Y, a.X2, a.Y2), nil
	case ActionType:
		script := `tell application "System Events" to keystroke "` +
			EscapeAppleScriptString(a.Text) + `"`
		if err := runOsascript(ctx, "", script); err != nil {
			return "", err
		}
		return "typed text", nil
	case ActionPress:
		modifiers, key := splitKeys(a.Keys)
		using, err := darwinUsingClause(modifiers)
		if err != nil {
			return "", err
		}
		var script string
		if code, ok := darwinKeyCodes[key]; ok {
			script = fmt.Sprintf(`tell application "System Events" to key code %d%s`, code, using)
		} else {
			letter := key
			if key == "plus" {
				letter = "="
			} else if key == "minus" {
				letter = "-"
			}
			if len([]rune(letter)) != 1 {
				return "", fmt.Errorf("unknown key %q", key)
			}
			script = `tell application "System Events" to keystroke "` +
				EscapeAppleScriptString(letter) + `"` + using
		}
		if err := runOsascript(ctx, "", script); err != nil {
			return "", err
		}
		return "pressed " + a.Keys, nil
	case ActionScroll:
		// Approximation: a page key is the reliable System Events
		// scroll. It moves most documents and web pages one screen.
		code := 121 // page down
		if a.Text == "up" {
			code = 116 // page up
		}
		script := fmt.Sprintf(`tell application "System Events" to key code %d`, code)
		if err := runOsascript(ctx, "", script); err != nil {
			return "", err
		}
		return "scrolled " + a.Text + " (page key)", nil
	case ActionOpenApp:
		if err := ValidateAppName(a.App); err != nil {
			return "", err
		}
		out, err := exec.CommandContext(ctx, "open", "-a", strings.TrimSpace(a.App)).CombinedOutput()
		if err != nil {
			return "", fmt.Errorf("open -a failed: %v: %s", err, truncate(strings.TrimSpace(string(out)), 200))
		}
		return "opened " + a.App, nil
	}
	return "", fmt.Errorf("unsupported action %q", a.Kind)
}
