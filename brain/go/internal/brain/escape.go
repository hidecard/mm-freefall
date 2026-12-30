package brain

import "strings"

// Escapers for the two script surfaces the executors use. User text is
// never interpolated into a shell command; on macOS it rides inside a
// quoted AppleScript string escaped here, and on Windows it travels
// through environment variables into a fixed PowerShell script, with
// SendKeys specials escaped here. Both escapers are unit-tested.

// EscapeAppleScriptString makes s safe inside a double-quoted
// AppleScript string literal. Backslash and quote are escaped, and
// control characters become spaces so a typed newline can never break
// out of the string or press Enter by accident.
func EscapeAppleScriptString(s string) string {
	var b strings.Builder
	for _, r := range s {
		switch {
		case r == '\\':
			b.WriteString(`\\`)
		case r == '"':
			b.WriteString(`\"`)
		case r < 0x20 || r == 0x7f:
			b.WriteByte(' ')
		default:
			b.WriteRune(r)
		}
	}
	return b.String()
}

// sendKeysSpecials are the characters SendKeys treats as syntax.
// Each one is wrapped in braces to mean the literal character.
var sendKeysSpecials = map[rune]string{
	'+': "{+}", '^': "{^}", '%': "{%}", '~': "{~}",
	'(': "{(}", ')': "{)}", '{': "{{}", '}': "{}}",
	'[': "{[}", ']': "{]}",
}

// EscapeSendKeys makes s safe to hand to SendKeys as literal text.
// Newlines become {ENTER} only when the caller asks for typing a
// paragraph; here they are dropped to spaces so typed text can never
// submit a form by itself.
func EscapeSendKeys(s string) string {
	var b strings.Builder
	for _, r := range s {
		if esc, ok := sendKeysSpecials[r]; ok {
			b.WriteString(esc)
		} else if r < 0x20 || r == 0x7f {
			b.WriteByte(' ')
		} else {
			b.WriteRune(r)
		}
	}
	return b.String()
}
