//go:build linux

package brain

import (
	"context"
	"fmt"
	"os/exec"
	"strconv"
	"strings"
)

// linuxExecutor drives a Linux desktop through xdotool, invoked with
// an argument list only — never through a shell. Typed text travels
// on xdotool's stdin, so it cannot become command syntax and does
// not appear in the process list. Apps open through gtk-launch or
// xdg-open with the validated app name as one argument.
//
// Honest limits: xdotool speaks X11. On a Wayland session it can
// only reach XWayland apps, and native Wayland windows will ignore
// it. ydotool (which needs its daemon and /dev/uinput access) is a
// possible Wayland fallback, but the brain does not use it
// automatically; doctor and the missing-tool error only note it.
// Typing also depends on the active X keymap, so text whose
// characters are not on the keymap (Myanmar included, unless a
// Myanmar layout is active) may be dropped or mistyped.
type linuxExecutor struct{}

func NewExecutor() Executor { return linuxExecutor{} }

func (linuxExecutor) Platform() string { return "linux" }

// lookPathFunc matches exec.LookPath. Command construction takes it
// as a parameter so tests can fake which tools are installed.
type lookPathFunc func(string) (string, error)

// linuxCommand is one fully built external command: program name,
// argument list (no shell anywhere), optional stdin text, and the
// human detail reported when it succeeds.
type linuxCommand struct {
	name   string
	args   []string
	stdin  string
	detail string
}

// buildLinuxCommand turns one gated action into the exact external
// command that would run, or a plain error explaining why it cannot
// (missing tool, unknown key, bad app name). It runs nothing.
func buildLinuxCommand(a Action, lookPath lookPathFunc) (linuxCommand, error) {
	if a.Kind == ActionOpenApp {
		// Opening an app does not need xdotool.
		if err := ValidateAppName(a.App); err != nil {
			return linuxCommand{}, err
		}
		app := strings.TrimSpace(a.App)
		for _, tool := range []string{"gtk-launch", "xdg-open"} {
			if _, err := lookPath(tool); err == nil {
				return linuxCommand{
					name:   tool,
					args:   []string{app},
					detail: fmt.Sprintf("opened %s via %s", app, tool),
				}, nil
			}
		}
		return linuxCommand{}, fmt.Errorf("cannot open %q: neither gtk-launch nor xdg-open is installed. Install xdg-utils (xdg-open) or gtk-launch with your distro's package manager, then try again", app)
	}

	if _, err := lookPath("xdotool"); err != nil {
		_, ydotoolErr := lookPath("ydotool")
		return linuxCommand{}, linuxXdotoolMissingError(ydotoolErr == nil)
	}

	switch a.Kind {
	case ActionClick:
		detail := fmt.Sprintf("clicked at %d,%d", a.X, a.Y)
		if a.X < 0 || a.Y < 0 {
			detail = "clicked at the current pointer position"
		}
		return linuxCommand{name: "xdotool", args: xdotoolClickArgs(a.X, a.Y), detail: detail}, nil
	case ActionDrag:
		args, err := xdotoolDragArgs(a.X, a.Y, a.X2, a.Y2)
		if err != nil {
			return linuxCommand{}, err
		}
		return linuxCommand{
			name:   "xdotool",
			args:   args,
			detail: fmt.Sprintf("dragged %d,%d to %d,%d", a.X, a.Y, a.X2, a.Y2),
		}, nil
	case ActionScroll:
		args, err := xdotoolScrollArgs(a.Text)
		if err != nil {
			return linuxCommand{}, err
		}
		return linuxCommand{name: "xdotool", args: args, detail: "scrolled " + a.Text}, nil
	case ActionType:
		args, stdin := xdotoolTypeCommand(a.Text)
		return linuxCommand{name: "xdotool", args: args, stdin: stdin, detail: "typed text"}, nil
	case ActionPress:
		chord, err := xdotoolKeyChord(a.Keys)
		if err != nil {
			return linuxCommand{}, err
		}
		return linuxCommand{
			name:   "xdotool",
			args:   []string{"key", "--clearmodifiers", chord},
			detail: "pressed " + a.Keys,
		}, nil
	}
	return linuxCommand{}, fmt.Errorf("unsupported action %q", a.Kind)
}

// linuxXdotoolMissingError is the plain missing-tool answer, with an
// install hint and the ydotool fallback note.
func linuxXdotoolMissingError(ydotoolPresent bool) error {
	msg := "xdotool is not installed, so Linux background/drive input cannot run. " +
		"Install it with your distro's package manager (for example: sudo apt install xdotool, " +
		"sudo dnf install xdotool, or sudo pacman -S xdotool), then try again. " +
		"dry-run and guide modes work without it."
	if ydotoolPresent {
		msg += " ydotool is installed and could serve as a Wayland fallback, " +
			"but the brain does not use it automatically yet."
	} else {
		msg += " On Wayland, xdotool only reaches XWayland apps; ydotool is a possible " +
			"fallback there, but the brain does not use it automatically yet."
	}
	return fmt.Errorf("%s", msg)
}

// xdotoolClickArgs moves to x,y and left-clicks, or clicks where the
// pointer already is when either coordinate is -1.
func xdotoolClickArgs(x, y int) []string {
	if x < 0 || y < 0 {
		return []string{"click", "1"}
	}
	return []string{"mousemove", "--sync", strconv.Itoa(x), strconv.Itoa(y), "click", "1"}
}

// xdotoolDragArgs presses at x1,y1 (or at the current pointer when
// the start is -1), moves to x2,y2, and releases.
func xdotoolDragArgs(x1, y1, x2, y2 int) ([]string, error) {
	if x2 < 0 || y2 < 0 || x2 > 20000 || y2 > 20000 {
		return nil, fmt.Errorf("drag needs a destination within the screen, got %d,%d", x2, y2)
	}
	args := []string{}
	if x1 >= 0 && y1 >= 0 {
		args = append(args, "mousemove", "--sync", strconv.Itoa(x1), strconv.Itoa(y1))
	}
	args = append(args,
		"mousedown", "1",
		"mousemove", "--sync", strconv.Itoa(x2), strconv.Itoa(y2),
		"mouseup", "1")
	return args, nil
}

// xdotoolScrollArgs scrolls one wheel notch: button 4 is up, 5 is
// down in the X11 button numbering xdotool uses.
func xdotoolScrollArgs(direction string) ([]string, error) {
	switch direction {
	case "down":
		return []string{"click", "5"}, nil
	case "up":
		return []string{"click", "4"}, nil
	}
	return nil, fmt.Errorf("scroll action needs text \"down\" or \"up\"")
}

// xdotoolTypeCommand types text read from stdin (--file -), so the
// text itself is never an argument: no shell, no process-list leak,
// and a leading dash or shell metacharacters are just characters.
func xdotoolTypeCommand(text string) (args []string, stdin string) {
	return []string{"type", "--clearmodifiers", "--file", "-"}, text
}

var linuxModifiers = map[string]string{
	"ctrl": "ctrl", "control": "ctrl",
	"alt": "alt", "option": "alt",
	"shift": "shift",
	"cmd":   "super", "command": "super",
	"win": "super", "meta": "super", "super": "super",
}

// linuxKeyNames maps the brain's key words to X keysym names.
var linuxKeyNames = map[string]string{
	"enter": "Return", "return": "Return",
	"esc": "Escape", "escape": "Escape",
	"tab": "Tab", "space": "space",
	"delete": "Delete", "backspace": "BackSpace",
	"left": "Left", "right": "Right", "up": "Up", "down": "Down",
	"home": "Home", "end": "End",
	"pageup": "Prior", "pagedown": "Next",
	"plus": "plus", "minus": "minus",
	// Punctuation whose keysym name is not the character itself.
	"-": "minus", "=": "equal",
	"[": "bracketleft", "]": "bracketright",
	`\`: "backslash", ";": "semicolon", "'": "apostrophe",
	",": "comma", ".": "period", "/": "slash", "`": "grave",
}

// xdotoolKeyChord converts "ctrl+shift+t" to the xdotool key syntax
// "ctrl+shift+t" with X keysym names. Unknown modifiers or keys are
// a plain error, never a guess.
func xdotoolKeyChord(keys string) (string, error) {
	modifiers, key := splitKeys(keys)
	parts := []string{}
	seen := map[string]bool{}
	for _, m := range modifiers {
		name, ok := linuxModifiers[m]
		if !ok {
			return "", fmt.Errorf("unknown modifier %q", m)
		}
		if !seen[name] {
			seen[name] = true
			parts = append(parts, name)
		}
	}
	name, err := linuxKeyName(key)
	if err != nil {
		return "", err
	}
	return strings.Join(append(parts, name), "+"), nil
}

func linuxKeyName(key string) (string, error) {
	if name, ok := linuxKeyNames[key]; ok {
		return name, nil
	}
	if len(key) >= 2 && len(key) <= 3 && key[0] == 'f' {
		if n, err := strconv.Atoi(key[1:]); err == nil && n >= 1 && n <= 24 {
			return "F" + strconv.Itoa(n), nil
		}
	}
	if runes := []rune(key); len(runes) == 1 {
		return key, nil
	}
	return "", fmt.Errorf("unknown key %q", key)
}

func (linuxExecutor) Execute(ctx context.Context, a Action) (string, error) {
	if detail, handled, err := sharedStep(ctx, a); handled {
		return detail, err
	}
	cmd, err := buildLinuxCommand(a, exec.LookPath)
	if err != nil {
		return "", err
	}
	run := exec.CommandContext(ctx, cmd.name, cmd.args...)
	if cmd.stdin != "" {
		run.Stdin = strings.NewReader(cmd.stdin)
	}
	out, err := run.CombinedOutput()
	if err != nil {
		return "", fmt.Errorf("%s failed: %v: %s",
			cmd.name, err, truncate(strings.TrimSpace(string(out)), 200))
	}
	return cmd.detail, nil
}
