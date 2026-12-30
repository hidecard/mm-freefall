package brain

import "strings"

// Instant commands are the small set of requests that never need a
// model: they are matched exactly (English plus a few everyday Burmese
// phrases) and answered in microseconds, offline, for free. Anything
// that does not match falls through to the planner.

// normalizeInstant lowercases, trims politeness punctuation, and
// collapses whitespace so "Scroll  down!" and "scroll down" agree.
func normalizeInstant(text string) string {
	t := strings.ToLower(strings.TrimSpace(text))
	t = strings.Trim(t, " .!?။")
	return strings.Join(strings.Fields(t), " ")
}

// exactInstant maps a whole normalized request to its actions.
var exactInstant = map[string][]Action{
	// Scrolling.
	"scroll down":  {{Kind: ActionScroll, Text: "down"}},
	"scroll up":    {{Kind: ActionScroll, Text: "up"}},
	"page down":    {{Kind: ActionScroll, Text: "down"}},
	"page up":      {{Kind: ActionScroll, Text: "up"}},
	"အောက်ဆင်း":    {{Kind: ActionScroll, Text: "down"}},
	"အောက်ကိုဆင်း": {{Kind: ActionScroll, Text: "down"}},
	"အောက်ရွှေ့":   {{Kind: ActionScroll, Text: "down"}},
	"အပေါ်တက်":     {{Kind: ActionScroll, Text: "up"}},
	"အပေါ်ကိုတက်":  {{Kind: ActionScroll, Text: "up"}},
	"အပေါ်ရွှေ့":   {{Kind: ActionScroll, Text: "up"}},
	// Tabs and zoom.
	"next tab":     {{Kind: ActionPress, Keys: "ctrl+tab"}},
	"previous tab": {{Kind: ActionPress, Keys: "ctrl+shift+tab"}},
	"နောက် tab":    {{Kind: ActionPress, Keys: "ctrl+tab"}},
	"zoom in":      {{Kind: ActionPress, Keys: "ctrl+plus"}},
	"zoom out":     {{Kind: ActionPress, Keys: "ctrl+minus"}},
	"ကြီးအောင်လုပ်": {{Kind: ActionPress, Keys: "ctrl+plus"}},
	"သေးအောင်လုပ်":  {{Kind: ActionPress, Keys: "ctrl+minus"}},
	// Click where the pointer already is.
	"click":     {{Kind: ActionClick, X: -1, Y: -1}},
	"နှိပ်":     {{Kind: ActionClick, X: -1, Y: -1}},
	"ကလစ်နှိပ်": {{Kind: ActionClick, X: -1, Y: -1}},
	// Navigation.
	"back":      {{Kind: ActionPress, Keys: "alt+left"}},
	"go back":   {{Kind: ActionPress, Keys: "alt+left"}},
	"နောက်ပြန်": {{Kind: ActionPress, Keys: "alt+left"}},
	"home":      {{Kind: ActionPress, Keys: "home"}},
	"go home":   {{Kind: ActionPress, Keys: "home"}},
	"ပင်မစာမျက်နှာ": {{Kind: ActionPress, Keys: "home"}},
	"screenshot":         {{Kind: ActionScreenshot}},
	"take a screenshot":  {{Kind: ActionScreenshot}},
	"capture the screen": {{Kind: ActionScreenshot}},
	"screenshot ရိုက်ပါ": {{Kind: ActionScreenshot}},
	"စခရင်ရှော့ ရိုက်ပါ":  {{Kind: ActionScreenshot}},
	"မျက်နှာပြင် ရိုက်ပါ": {{Kind: ActionScreenshot}},
	"enter":     {{Kind: ActionPress, Keys: "enter"}},
	"escape":    {{Kind: ActionPress, Keys: "esc"}},
	"ထွက်လိုက်": {{Kind: ActionPress, Keys: "esc"}},
}

// againWords repeat the previous plan.
var againWords = map[string]bool{
	"again": true, "repeat": true, "do it again": true,
	"နောက်တစ်ခါ": true, "ထပ်လုပ်": true,
}

// ParseInstant tries to answer text without a model. last is the
// previous plan's actions, used by "again"; it may be nil. The second
// return value reports whether an instant command matched.
func ParseInstant(text string, last []Action) (Plan, bool) {
	norm := normalizeInstant(text)
	if norm == "" {
		return Plan{}, false
	}

	if againWords[norm] {
		if len(last) == 0 {
			return Plan{
				Source: "instant",
				Notes:  []string{"nothing to repeat yet"},
				Actions: []Action{
					{Kind: ActionSay, Text: "Nothing to repeat yet."},
				},
			}, true
		}
		actions := make([]Action, len(last))
		copy(actions, last)
		p := Plan{Source: "instant", Actions: actions, Notes: []string{"repeating the previous plan"}}
		p.annotate(text)
		return p, true
	}

	if actions, ok := exactInstant[norm]; ok {
		out := make([]Action, len(actions))
		copy(out, actions)
		p := Plan{Source: "instant", Actions: out}
		p.annotate(text)
		return p, true
	}

	// Prefix commands keep the rest of the original text untouched,
	// because typed text and app names are case-sensitive.
	trimmed := strings.TrimSpace(text)
	lower := strings.ToLower(trimmed)
	prefixes := []struct {
		prefix string
		build  func(rest string) Action
	}{
		{"press ", func(rest string) Action {
			return Action{Kind: ActionPress, Keys: normalizeKeys(rest)}
		}},
		{"type ", func(rest string) Action {
			return Action{Kind: ActionType, Text: rest}
		}},
		{"ရိုက်ထည့် ", func(rest string) Action {
			return Action{Kind: ActionType, Text: rest}
		}},
		{"open ", func(rest string) Action {
			return Action{Kind: ActionOpenApp, App: strings.TrimSpace(rest)}
		}},
		{"ဖွင့် ", func(rest string) Action {
			return Action{Kind: ActionOpenApp, App: strings.TrimSpace(rest)}
		}},
	}
	for _, pf := range prefixes {
		if strings.HasPrefix(lower, pf.prefix) {
			rest := strings.TrimSpace(trimmed[len(pf.prefix):])
			if rest == "" {
				return Plan{}, false
			}
			p := Plan{Source: "instant", Actions: []Action{pf.build(rest)}}
			p.annotate(text)
			return p, true
		}
	}
	return Plan{}, false
}

// normalizeKeys turns "Control + T" or "ctrl t" into "ctrl+t".
func normalizeKeys(s string) string {
	s = strings.ToLower(strings.TrimSpace(s))
	s = strings.ReplaceAll(s, "control", "ctrl")
	s = strings.ReplaceAll(s, "command", "cmd")
	s = strings.ReplaceAll(s, "option", "alt")
	s = strings.ReplaceAll(s, " ", "+")
	parts := strings.Split(s, "+")
	out := parts[:0]
	for _, part := range parts {
		if part != "" {
			out = append(out, part)
		}
	}
	return strings.Join(out, "+")
}
