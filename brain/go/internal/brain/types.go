// Package brain is the local decision and execution core of Mm Freefall.
//
// A planner turns one spoken or typed request into a short list of plain
// actions. Instant commands skip the planner entirely. Every action passes
// a safety gate before an executor may touch the machine, and the default
// mode never executes anything at all.
package brain

import "fmt"

// Version is the brain release version, reported by /health and `version`.
const Version = "1.1.0"

// ActionKind names one thing the executor can do.
type ActionKind string

const (
	ActionClick      ActionKind = "click"
	ActionType       ActionKind = "type"
	ActionPress      ActionKind = "press"
	ActionScroll     ActionKind = "scroll"
	ActionDrag       ActionKind = "drag"
	ActionOpenApp    ActionKind = "open_app"
	ActionWait       ActionKind = "wait"
	ActionSay        ActionKind = "say"
	ActionScreenshot ActionKind = "screenshot"
)

// Valid reports whether k is a known action kind.
func (k ActionKind) Valid() bool {
	switch k {
	case ActionClick, ActionType, ActionPress, ActionScroll,
		ActionDrag, ActionOpenApp, ActionWait, ActionSay, ActionScreenshot:
		return true
	}
	return false
}

// Risk is the safety gate's judgement of one action.
type Risk string

const (
	RiskLow     Risk = "low"
	RiskMedium  Risk = "medium"
	RiskHigh    Risk = "high"
	RiskBlocked Risk = "blocked"
)

// Action is one step of a plan.
//
// X and Y are screen coordinates for click and drag. The value -1 means
// "where the pointer already is" (used by the instant "click" command).
// X2 and Y2 are the drag destination. Text carries the typed text for
// type, the spoken line for say, the direction ("down"/"up") for scroll,
// and an optional visible label for click. Keys holds a chord such as
// "ctrl+t" for press. App names the application for open_app. Ms is the
// pause length for wait.
type Action struct {
	Kind ActionKind `json:"kind"`
	X    int        `json:"x,omitempty"`
	Y    int        `json:"y,omitempty"`
	X2   int        `json:"x2,omitempty"`
	Y2   int        `json:"y2,omitempty"`
	Text string     `json:"text,omitempty"`
	Keys string     `json:"keys,omitempty"`
	App  string     `json:"app,omitempty"`
	Ms   int        `json:"ms,omitempty"`
	Risk Risk       `json:"risk,omitempty"`
}

// Validate checks the shape of an action before it is gated or executed.
func (a Action) Validate() error {
	if !a.Kind.Valid() {
		return fmt.Errorf("unknown action kind %q", string(a.Kind))
	}
	switch a.Kind {
	case ActionType, ActionSay:
		if a.Text == "" {
			return fmt.Errorf("%s action needs text", a.Kind)
		}
		if len(a.Text) > 4000 {
			return fmt.Errorf("%s text is too long", a.Kind)
		}
	case ActionPress:
		if a.Keys == "" {
			return fmt.Errorf("press action needs keys")
		}
	case ActionScroll:
		if a.Text != "down" && a.Text != "up" {
			return fmt.Errorf("scroll action needs text \"down\" or \"up\"")
		}
	case ActionOpenApp:
		if a.App == "" {
			return fmt.Errorf("open_app action needs app")
		}
	case ActionWait:
		if a.Ms < 0 || a.Ms > 60000 {
			return fmt.Errorf("wait ms must be between 0 and 60000")
		}
	case ActionClick, ActionDrag:
		if a.X < -1 || a.Y < -1 || a.X > 20000 || a.Y > 20000 {
			return fmt.Errorf("%s coordinates out of range", a.Kind)
		}
	}
	return nil
}

// Mode decides how much freedom a plan gets.
type Mode string

const (
	// ModeDryRun only records what would happen. Nothing executes.
	ModeDryRun Mode = "dry-run"
	// ModeGuide shows steps for the person to do themselves.
	ModeGuide Mode = "guide"
	// ModeBackground may execute, but risky steps still need confirmation.
	ModeBackground Mode = "background"
	// ModeDrive may execute while the person watches; risky steps still
	// need confirmation.
	ModeDrive Mode = "drive"
)

// Valid reports whether m is a known mode.
func (m Mode) Valid() bool {
	switch m {
	case ModeDryRun, ModeGuide, ModeBackground, ModeDrive:
		return true
	}
	return false
}

// Executes reports whether the mode is allowed to touch the machine.
func (m Mode) Executes() bool {
	return m == ModeBackground || m == ModeDrive
}

// Plan is a planner's answer: ordered actions plus honest notes.
type Plan struct {
	Actions []Action `json:"actions"`
	Source  string   `json:"source"` // instant | demo | model
	Notes   []string `json:"notes,omitempty"`
}

// annotate fills in each action's risk from the safety classifier,
// using the original request as context when it is known.
func (p *Plan) annotate(context string) {
	for i := range p.Actions {
		p.Actions[i].Risk = Classify(p.Actions[i], context)
	}
}
