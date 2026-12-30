package brain

import "testing"

func TestInstantEnglish(t *testing.T) {
	cases := []struct {
		text string
		kind ActionKind
		keys string
		body string
	}{
		{"scroll down", ActionScroll, "", "down"},
		{"Scroll up!", ActionScroll, "", "up"},
		{"next tab", ActionPress, "ctrl+tab", ""},
		{"zoom in", ActionPress, "ctrl+plus", ""},
		{"zoom out", ActionPress, "ctrl+minus", ""},
		{"click", ActionClick, "", ""},
		{"back", ActionPress, "alt+left", ""},
		{"home", ActionPress, "home", ""},
		{"press ctrl + t", ActionPress, "ctrl+t", ""},
		{"press Control Shift T", ActionPress, "ctrl+shift+t", ""},
		{"type Hello World", ActionType, "", "Hello World"},
		{"open Google Chrome", ActionOpenApp, "", ""},
	}
	for _, tc := range cases {
		plan, ok := ParseInstant(tc.text, nil)
		if !ok {
			t.Errorf("%q: expected instant match", tc.text)
			continue
		}
		if plan.Source != "instant" || len(plan.Actions) != 1 {
			t.Errorf("%q: bad plan %+v", tc.text, plan)
			continue
		}
		a := plan.Actions[0]
		if a.Kind != tc.kind {
			t.Errorf("%q: kind = %s, want %s", tc.text, a.Kind, tc.kind)
		}
		if tc.keys != "" && a.Keys != tc.keys {
			t.Errorf("%q: keys = %q, want %q", tc.text, a.Keys, tc.keys)
		}
		if tc.body != "" && a.Text != tc.body {
			t.Errorf("%q: text = %q, want %q", tc.text, a.Text, tc.body)
		}
	}
	plan, _ := ParseInstant("open Google Chrome", nil)
	if plan.Actions[0].App != "Google Chrome" {
		t.Errorf("app = %q, want Google Chrome", plan.Actions[0].App)
	}
	plan, _ = ParseInstant("click", nil)
	if plan.Actions[0].X != -1 || plan.Actions[0].Y != -1 {
		t.Errorf("instant click should mean current position, got %d,%d",
			plan.Actions[0].X, plan.Actions[0].Y)
	}
}

func TestInstantBurmese(t *testing.T) {
	cases := []struct {
		text string
		kind ActionKind
		body string
	}{
		{"အောက်ဆင်း", ActionScroll, "down"},
		{"အပေါ်တက်", ActionScroll, "up"},
		{"နှိပ်", ActionClick, ""},
		{"နောက်ပြန်", ActionPress, ""},
		{"ဖွင့် Chrome", ActionOpenApp, ""},
		{"ရိုက်ထည့် မင်္ဂလာပါ", ActionType, "မင်္ဂလာပါ"},
	}
	for _, tc := range cases {
		plan, ok := ParseInstant(tc.text, nil)
		if !ok {
			t.Errorf("%q: expected instant match", tc.text)
			continue
		}
		a := plan.Actions[0]
		if a.Kind != tc.kind {
			t.Errorf("%q: kind = %s, want %s", tc.text, a.Kind, tc.kind)
		}
		if tc.body != "" && a.Text != tc.body {
			t.Errorf("%q: text = %q, want %q", tc.text, a.Text, tc.body)
		}
	}
}

func TestInstantAgainAndNoMatch(t *testing.T) {
	last := []Action{{Kind: ActionScroll, Text: "down"}}
	plan, ok := ParseInstant("again", last)
	if !ok || len(plan.Actions) != 1 || plan.Actions[0].Text != "down" {
		t.Errorf("again should repeat last plan, got %+v", plan)
	}
	plan, ok = ParseInstant("နောက်တစ်ခါ", nil)
	if !ok || len(plan.Actions) != 1 || plan.Actions[0].Kind != ActionSay {
		t.Errorf("again with no history should say so, got %+v", plan)
	}
	if _, ok := ParseInstant("write an essay about rivers", nil); ok {
		t.Error("open-ended request must not match an instant command")
	}
	if _, ok := ParseInstant("", nil); ok {
		t.Error("empty text must not match")
	}
	if _, ok := ParseInstant("type ", nil); ok {
		t.Error("type with no text must not match")
	}
}
