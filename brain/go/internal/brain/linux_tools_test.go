//go:build linux

package brain

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

// fakeLookPath pretends exactly the named tools are installed.
func fakeLookPath(installed ...string) lookPathFunc {
	set := map[string]bool{}
	for _, name := range installed {
		set[name] = true
	}
	return func(name string) (string, error) {
		if set[name] {
			return "/fake/bin/" + name, nil
		}
		return "", fmt.Errorf("%s not found", name)
	}
}

func TestLinuxClickDragScrollArgs(t *testing.T) {
	if got, want := xdotoolClickArgs(10, 20),
		[]string{"mousemove", "--sync", "10", "20", "click", "1"}; !reflect.DeepEqual(got, want) {
		t.Errorf("click args = %v, want %v", got, want)
	}
	if got, want := xdotoolClickArgs(-1, -1), []string{"click", "1"}; !reflect.DeepEqual(got, want) {
		t.Errorf("current-pointer click args = %v, want %v", got, want)
	}

	drag, err := xdotoolDragArgs(1, 2, 30, 40)
	if err != nil {
		t.Fatal(err)
	}
	want := []string{"mousemove", "--sync", "1", "2", "mousedown", "1",
		"mousemove", "--sync", "30", "40", "mouseup", "1"}
	if !reflect.DeepEqual(drag, want) {
		t.Errorf("drag args = %v, want %v", drag, want)
	}
	drag, err = xdotoolDragArgs(-1, -1, 30, 40)
	if err != nil {
		t.Fatal(err)
	}
	want = []string{"mousedown", "1", "mousemove", "--sync", "30", "40", "mouseup", "1"}
	if !reflect.DeepEqual(drag, want) {
		t.Errorf("drag-from-current args = %v, want %v", drag, want)
	}
	if _, err := xdotoolDragArgs(1, 2, -1, -1); err == nil {
		t.Error("drag without a destination must error")
	}

	down, err := xdotoolScrollArgs("down")
	if err != nil || !reflect.DeepEqual(down, []string{"click", "5"}) {
		t.Errorf("scroll down = %v, %v; want [click 5]", down, err)
	}
	up, err := xdotoolScrollArgs("up")
	if err != nil || !reflect.DeepEqual(up, []string{"click", "4"}) {
		t.Errorf("scroll up = %v, %v; want [click 4]", up, err)
	}
	if _, err := xdotoolScrollArgs("sideways"); err == nil {
		t.Error("scroll sideways must error")
	}
}

func TestLinuxTypeUsesStdinNotArgs(t *testing.T) {
	// Shell metacharacters, a leading dash, quotes, and Myanmar text
	// must all travel verbatim on stdin and never appear in argv.
	text := "-rf $(rm -rf /); echo \"hi\" `whoami` မြန်မာ"
	cmd, err := buildLinuxCommand(
		Action{Kind: ActionType, Text: text}, fakeLookPath("xdotool"))
	if err != nil {
		t.Fatal(err)
	}
	if cmd.name != "xdotool" {
		t.Errorf("command = %q, want xdotool", cmd.name)
	}
	if want := []string{"type", "--clearmodifiers", "--file", "-"}; !reflect.DeepEqual(cmd.args, want) {
		t.Errorf("type args = %v, want %v", cmd.args, want)
	}
	if cmd.stdin != text {
		t.Errorf("stdin = %q, want the exact text %q", cmd.stdin, text)
	}
	for _, arg := range cmd.args {
		if strings.Contains(arg, "rm -rf") || strings.Contains(arg, "မြန်မာ") {
			t.Errorf("typed text leaked into argv: %q", arg)
		}
	}
}

func TestLinuxKeyChord(t *testing.T) {
	cases := map[string]string{
		"ctrl+shift+t": "ctrl+shift+t",
		"cmd+c":        "super+c",
		"win+d":        "super+d",
		"alt+tab":      "alt+Tab",
		"enter":        "Return",
		"esc":          "Escape",
		"pagedown":     "Next",
		"pageup":       "Prior",
		"f5":           "F5",
		"ctrl+plus":    "ctrl+plus",
		"ctrl+/":       "ctrl+slash",
		"ctrl+ctrl+a":  "ctrl+a",
	}
	for in, want := range cases {
		got, err := xdotoolKeyChord(in)
		if err != nil || got != want {
			t.Errorf("xdotoolKeyChord(%q) = %q, %v; want %q", in, got, err, want)
		}
	}
	for _, bad := range []string{"hyper+a", "ctrl+banana", "f99"} {
		if _, err := xdotoolKeyChord(bad); err == nil {
			t.Errorf("xdotoolKeyChord(%q) must error", bad)
		}
	}
}

func TestLinuxBuildCommandMissingXdotool(t *testing.T) {
	click := Action{Kind: ActionClick, X: 5, Y: 5}
	_, err := buildLinuxCommand(click, fakeLookPath())
	if err == nil {
		t.Fatal("click without xdotool must error")
	}
	for _, want := range []string{"xdotool is not installed", "apt install xdotool", "ydotool", "dry-run"} {
		if !strings.Contains(err.Error(), want) {
			t.Errorf("missing-xdotool error %q should mention %q", err, want)
		}
	}
	// ydotool present is noted, not silently used.
	_, err = buildLinuxCommand(click, fakeLookPath("ydotool"))
	if err == nil || !strings.Contains(err.Error(), "ydotool is installed") {
		t.Errorf("ydotool-present error = %v, want it noted as fallback", err)
	}
}

func TestLinuxOpenAppToolChoice(t *testing.T) {
	open := Action{Kind: ActionOpenApp, App: "Firefox"}
	// gtk-launch is preferred, and open_app does not need xdotool.
	cmd, err := buildLinuxCommand(open, fakeLookPath("gtk-launch", "xdg-open"))
	if err != nil || cmd.name != "gtk-launch" || !reflect.DeepEqual(cmd.args, []string{"Firefox"}) {
		t.Errorf("open via both = %+v, %v; want gtk-launch [Firefox]", cmd, err)
	}
	cmd, err = buildLinuxCommand(open, fakeLookPath("xdg-open"))
	if err != nil || cmd.name != "xdg-open" {
		t.Errorf("open via xdg-open only = %+v, %v", cmd, err)
	}
	if _, err := buildLinuxCommand(open, fakeLookPath("xdotool")); err == nil ||
		!strings.Contains(err.Error(), "gtk-launch nor xdg-open") {
		t.Errorf("open with no launcher error = %v", err)
	}
	// The app name is validated and stays one argument.
	bad := Action{Kind: ActionOpenApp, App: "Firefox; rm -rf /"}
	if _, err := buildLinuxCommand(bad, fakeLookPath("gtk-launch")); err == nil {
		t.Error("app name with shell metacharacters must be rejected")
	}
	spaced := Action{Kind: ActionOpenApp, App: "Visual Studio Code"}
	cmd, err = buildLinuxCommand(spaced, fakeLookPath("gtk-launch"))
	if err != nil || len(cmd.args) != 1 || cmd.args[0] != "Visual Studio Code" {
		t.Errorf("spaced app = %+v, %v; want one argument", cmd, err)
	}
}

func TestLinuxScreenToolSelectionOrder(t *testing.T) {
	cases := []struct {
		installed []string
		want      string
	}{
		{[]string{"grim", "gnome-screenshot", "import", "scrot"}, "scrot"},
		{[]string{"grim", "gnome-screenshot", "import"}, "import"},
		{[]string{"grim", "gnome-screenshot"}, "gnome-screenshot"},
		{[]string{"grim"}, "grim"},
	}
	for _, tc := range cases {
		got, err := selectLinuxScreenTool(fakeLookPath(tc.installed...))
		if err != nil || got != tc.want {
			t.Errorf("select from %v = %q, %v; want %q", tc.installed, got, err, tc.want)
		}
	}
	_, err := selectLinuxScreenTool(fakeLookPath())
	if err == nil {
		t.Fatal("no screen tool must error")
	}
	if !errors.Is(err, errScreenUnsupported) {
		t.Errorf("missing-tool error should wrap errScreenUnsupported (501): %v", err)
	}
	for _, tool := range linuxScreenTools {
		if !strings.Contains(err.Error(), tool) {
			t.Errorf("missing-tool error %q should list %q", err, tool)
		}
	}

	argsCases := map[string][]string{
		"scrot":            {"/tmp/x.png"},
		"import":           {"-window", "root", "/tmp/x.png"},
		"gnome-screenshot": {"-f", "/tmp/x.png"},
		"grim":             {"/tmp/x.png"},
	}
	for tool, want := range argsCases {
		got, err := linuxScreenArgs(tool, "/tmp/x.png")
		if err != nil || !reflect.DeepEqual(got, want) {
			t.Errorf("linuxScreenArgs(%q) = %v, %v; want %v", tool, got, err, want)
		}
	}
	if _, err := linuxScreenArgs("convert", "/tmp/x.png"); err == nil {
		t.Error("unknown screen tool must error")
	}
}

func TestLinuxExecutorWithoutXdotool(t *testing.T) {
	t.Setenv("PATH", t.TempDir())
	executor := NewExecutor()
	if executor.Platform() != "linux" {
		t.Fatalf("platform = %q, want linux", executor.Platform())
	}
	if _, err := executor.Execute(context.Background(),
		Action{Kind: ActionClick, X: 1, Y: 1}); err == nil ||
		!strings.Contains(err.Error(), "xdotool is not installed") {
		t.Errorf("click without xdotool error = %v", err)
	}
	// Wait/say never needed the tool and still work.
	if detail, err := executor.Execute(context.Background(),
		Action{Kind: ActionSay, Text: "hi"}); err != nil || detail != "say: hi" {
		t.Errorf("say = %q, %v", detail, err)
	}
	// Capture with no tool is the honest 501-shaped error.
	if _, err := captureScreen(context.Background()); !errors.Is(err, errScreenUnsupported) {
		t.Errorf("captureScreen with no tool = %v, want errScreenUnsupported", err)
	}
}

func TestLinuxDoctorToolReport(t *testing.T) {
	cfg, err := ResolveConfig(Config{Provider: ProviderDemo},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}

	// Nothing installed: fields empty, hint says what is missing,
	// screen capture unavailable.
	t.Setenv("PATH", t.TempDir())
	report := Doctor(cfg, NewExecutor())
	if report.LinuxExecutorTool != "" || report.LinuxScreenTool != "" {
		t.Errorf("tools = %q/%q, want both empty", report.LinuxExecutorTool, report.LinuxScreenTool)
	}
	if report.ScreenCapture {
		t.Error("screen capture must be unavailable with no tool installed")
	}
	if !strings.Contains(report.LinuxToolsHint, "xdotool is missing") ||
		!strings.Contains(report.ScreenHint, "scrot") {
		t.Errorf("hints should name the missing tools: %q / %q",
			report.LinuxToolsHint, report.ScreenHint)
	}

	// Fake tools on PATH: doctor reports them by lookup only and
	// must never run them (the script leaves a marker if executed).
	dir := t.TempDir()
	marker := filepath.Join(dir, "ran")
	for _, tool := range []string{"xdotool", "grim"} {
		script := "#!/bin/sh\ntouch " + marker + "\n"
		if err := os.WriteFile(filepath.Join(dir, tool), []byte(script), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("PATH", dir)
	report = Doctor(cfg, NewExecutor())
	if report.LinuxExecutorTool != "xdotool" || report.LinuxScreenTool != "grim" {
		t.Errorf("tools = %q/%q, want xdotool/grim",
			report.LinuxExecutorTool, report.LinuxScreenTool)
	}
	if !report.ScreenCapture || !strings.Contains(report.ScreenHint, "grim") {
		t.Errorf("screen status = %v %q, want available via grim",
			report.ScreenCapture, report.ScreenHint)
	}
	if _, err := os.Stat(marker); !os.IsNotExist(err) {
		t.Error("doctor ran a tool; it must only look tools up on PATH")
	}
}
