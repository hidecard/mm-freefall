package brain

import "testing"

func TestEscapeAppleScriptString(t *testing.T) {
	cases := map[string]string{
		`hello`:                  `hello`,
		`say "hi"`:               `say \"hi\"`,
		`back\slash`:             `back\\slash`,
		`"; do shell script "id`: `\"; do shell script \"id`,
		"line1\nline2":           "line1 line2",
		"tab\there":              "tab here",
		"မင်္ဂလာပါ":              "မင်္ဂလာပါ",
	}
	for in, want := range cases {
		if got := EscapeAppleScriptString(in); got != want {
			t.Errorf("EscapeAppleScriptString(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestEscapeSendKeys(t *testing.T) {
	cases := map[string]string{
		"hello":        "hello",
		"a+b":          "a{+}b",
		"100% sure":    "100{%} sure",
		"(hi) [x]":     "{(}hi{)} {[}x{]}",
		"a^b~c{d}e":    "a{^}b{~}c{{}d{}}e",
		"line1\nline2": "line1 line2",
	}
	for in, want := range cases {
		if got := EscapeSendKeys(in); got != want {
			t.Errorf("EscapeSendKeys(%q) = %q, want %q", in, got, want)
		}
	}
}
