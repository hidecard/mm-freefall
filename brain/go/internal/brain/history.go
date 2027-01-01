package brain

import (
	"net/http"
	"strings"
	"time"
	"unicode"
)

// History (Phase 8) is an opt-in, in-memory ring of recent requests
// so a person can see and re-use what they asked. The policy is the
// feature, so it is stated plainly and enforced in one place:
//
//   - OFF by default. A plan/execute request is recorded only when
//     it carries "save_history": true, or when the caller explicitly
//     POSTs an entry to /v1/history. Nothing else writes here —
//     bench records stay metadata-only and separate.
//   - Memory only. Entries live in this process and are gone when
//     it stops; they are never written to disk or sent anywhere.
//   - Redacted before storage. Secret-shaped values (password /
//     PIN / OTP assignments, bearer and sk- tokens, long token
//     runs, card-length digit runs, e-mail addresses) are replaced
//     with "[redacted]" and counted, so the stored text can be
//     shown and exported without carrying the secret.
//   - Capped. At most MaxHistoryEntries entries, each text at most
//     MaxHistoryTextChars characters; older entries fall off.
//
// The same rules are mirrored in the Rust core (history.rs) and for
// humans in zepa/history-packs.zp.

const (
	// MaxHistoryEntries caps the ring; older entries fall off.
	MaxHistoryEntries = 20
	// MaxHistoryTextChars caps one stored (redacted) text, in runes.
	MaxHistoryTextChars = 500
	// MaxHistoryInputChars caps text accepted for one entry before
	// redaction, matching the plan text cap.
	MaxHistoryInputChars = 4000
)

// HistoryKind says how an entry got here.
type HistoryKind string

const (
	HistoryPlan    HistoryKind = "plan"
	HistoryExecute HistoryKind = "execute"
	HistoryManual  HistoryKind = "manual"
)

// Valid reports whether k is a known history kind.
func (k HistoryKind) Valid() bool {
	switch k {
	case HistoryPlan, HistoryExecute, HistoryManual:
		return true
	}
	return false
}

// HistoryEntry is one stored request. Text is already redacted and
// capped; the original is never kept.
type HistoryEntry struct {
	ID         int64       `json:"id"`
	Time       string      `json:"time"` // RFC 3339, UTC
	Kind       HistoryKind `json:"kind"`
	Text       string      `json:"text"`
	Source     string      `json:"source,omitempty"`
	Mode       string      `json:"mode,omitempty"`
	Actions    int         `json:"actions"`
	Outcome    string      `json:"outcome,omitempty"`
	Redactions int         `json:"redactions"`
	Truncated  bool        `json:"truncated,omitempty"`
}

// HistoryPolicy is the policy as served, so a client can show the
// user exactly what saving means before asking them to opt in.
type HistoryPolicy struct {
	OptIn        bool   `json:"opt_in"`
	DefaultSaved bool   `json:"default_saved"`
	Storage      string `json:"storage"` // memory-only
	Redacted     bool   `json:"redacted"`
	Cap          int    `json:"cap"`
	MaxTextChars int    `json:"max_text_chars"`
	PolicyEN     string `json:"policy_en"`
	PolicyMM     string `json:"policy_mm"`
}

// CurrentHistoryPolicy returns the one policy every surface follows.
func CurrentHistoryPolicy() HistoryPolicy {
	return HistoryPolicy{
		OptIn:        true,
		DefaultSaved: false,
		Storage:      "memory-only",
		Redacted:     true,
		Cap:          MaxHistoryEntries,
		MaxTextChars: MaxHistoryTextChars,
		PolicyEN:     "History is off by default: an entry is saved only when a request sets save_history true or is posted to /v1/history. Entries stay in memory only, are redacted before storage, and the last 20 are kept.",
		PolicyMM:     "History က မူလ ပိတ်ထားပါတယ်: save_history true ပါတဲ့ request သို့မဟုတ် /v1/history ကို တိုက်ရိုက် ပို့မှသာ သိမ်းပါတယ်။ မှတ်တမ်းများက memory ထဲမှာပဲ ရှိပြီး မသိမ်းခင် လျှို့ဝှက်ချက်များ ဖျက်ထားကာ နောက်ဆုံး ၂၀ ခုပဲ ထားပါတယ်။",
	}
}

// HistoryResponse is the body of GET /v1/history (and of POST/DELETE,
// which return the ring after the change).
type HistoryResponse struct {
	Entries []HistoryEntry `json:"entries"`
	Count   int            `json:"count"`
	Cap     int            `json:"cap"`
	Policy  HistoryPolicy  `json:"policy"`
	// Cleared is set by DELETE only: how many entries were removed.
	Cleared *int `json:"cleared,omitempty"`
}

// secretLabels mark a following value as secret: "password hunter2",
// "password: hunter2", "password is hunter2", "bearer <token>".
var secretLabels = map[string]bool{
	"password": true, "passcode": true, "pin": true, "otp": true,
	"bearer": true, "secret": true, "token": true,
	"စကားဝှက်": true, "ပင်နံပါတ်": true,
}

// RedactHistoryText collapses whitespace, replaces secret-shaped
// values with "[redacted]", and caps the result at
// MaxHistoryTextChars runes. It returns the stored text, how many
// values were redacted, and whether the text was truncated. The
// rules mirror history.rs; keep them in sync.
func RedactHistoryText(text string) (string, int, bool) {
	fields := strings.FieldsFunc(text, func(r rune) bool {
		return unicode.IsSpace(r) || unicode.IsControl(r)
	})
	redactions := 0
	redactNext := false
	for i, field := range fields {
		lower := strings.ToLower(field)
		trimmed := strings.Trim(lower, ":=")
		switch {
		case redactNext && trimmed != "is" && trimmed != "=" && trimmed != ":":
			// The value after a secret label (skipping "is").
			fields[i] = "[redacted]"
			redactions++
			redactNext = false
		case secretLabels[trimmed]:
			redactNext = true
		case isSecretAssignment(field):
			// password=hunter2 / api_key:abc — keep the label,
			// replace the value.
			if idx := strings.IndexAny(field, "=:"); idx >= 0 {
				fields[i] = field[:idx+1] + "[redacted]"
			} else {
				fields[i] = "[redacted]"
			}
			redactions++
		case looksSecretToken(field):
			fields[i] = "[redacted]"
			redactions++
		}
	}
	joined := strings.Join(fields, " ")
	runes := []rune(joined)
	if len(runes) > MaxHistoryTextChars {
		return string(runes[:MaxHistoryTextChars]) + "…", redactions, true
	}
	return joined, redactions, false
}

// isSecretAssignment reports "label=value" / "label:value" where the
// label names a secret (password, api_key, access-token, …).
func isSecretAssignment(field string) bool {
	idx := strings.IndexAny(field, "=:")
	if idx <= 0 || idx == len(field)-1 {
		return false
	}
	label := strings.ToLower(field[:idx])
	for _, word := range []string{
		"password", "passcode", "pin", "otp", "secret", "token",
		"api_key", "api-key", "apikey", "private_key", "private-key",
	} {
		if label == word || strings.HasSuffix(label, "_"+word) ||
			strings.HasSuffix(label, "-"+word) {
			return true
		}
	}
	return false
}

// looksSecretToken reports a single token that carries a secret by
// shape alone: an sk- key, an e-mail address, a card-length digit
// run, or a long unbroken alphanumeric run (keys, session ids).
func looksSecretToken(field string) bool {
	lower := strings.ToLower(field)
	if strings.HasPrefix(lower, "sk-") && len(field) > 8 {
		return true
	}
	if strings.Contains(field, "@") && strings.Contains(field, ".") {
		return true // e-mail address
	}
	digits := 0
	for _, r := range field {
		switch {
		case r >= '0' && r <= '9':
			digits++
		case r == '-' || r == ' ':
		default:
			digits = -1 // not a pure digit run
		}
		if digits < 0 {
			break
		}
	}
	if digits >= 13 {
		return true
	}
	trimmed := strings.Trim(field, ".,;:!?()[]{}\"'")
	if len(trimmed) >= 32 {
		alnum := true
		for _, r := range trimmed {
			if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' ||
				r >= '0' && r <= '9' || r == '_' || r == '-') {
				alnum = false
				break
			}
		}
		if alnum {
			return true
		}
	}
	return false
}

// addHistory validates, redacts and stores one entry, evicting the
// oldest past the cap. It is the only writer of the ring.
func (s *Server) addHistory(kind HistoryKind, text, source, mode string, actions int, outcome string) (HistoryEntry, error) {
	if !kind.Valid() {
		return HistoryEntry{}, badRequest("kind must be plan, execute, or manual")
	}
	text = strings.TrimSpace(text)
	if text == "" || len([]rune(text)) > MaxHistoryInputChars {
		return HistoryEntry{}, badRequest(
			"text is required and must be under %d characters", MaxHistoryInputChars)
	}
	if actions < 0 || actions > MaxPlanActions {
		return HistoryEntry{}, badRequest("actions must be between 0 and %d", MaxPlanActions)
	}
	redacted, redactions, truncated := RedactHistoryText(text)
	s.historyMu.Lock()
	defer s.historyMu.Unlock()
	s.historySeq++
	entry := HistoryEntry{
		ID:         s.historySeq,
		Time:       time.Now().UTC().Format(time.RFC3339),
		Kind:       kind,
		Text:       redacted,
		Source:     capHistoryField(source),
		Mode:       capHistoryField(mode),
		Actions:    actions,
		Outcome:    capHistoryField(outcome),
		Redactions: redactions,
		Truncated:  truncated,
	}
	s.history = append(s.history, entry)
	if len(s.history) > MaxHistoryEntries {
		s.history = append([]HistoryEntry{},
			s.history[len(s.history)-MaxHistoryEntries:]...)
	}
	return entry, nil
}

func capHistoryField(v string) string {
	v = strings.Join(strings.Fields(v), " ")
	if runes := []rune(v); len(runes) > 64 {
		return string(runes[:64])
	}
	return v
}

// HistoryEntries returns a copy of the ring, oldest first.
func (s *Server) HistoryEntries() []HistoryEntry {
	s.historyMu.Lock()
	defer s.historyMu.Unlock()
	out := make([]HistoryEntry, len(s.history))
	copy(out, s.history)
	return out
}

// ClearHistory empties the ring and returns how many entries went.
func (s *Server) ClearHistory() int {
	s.historyMu.Lock()
	defer s.historyMu.Unlock()
	n := len(s.history)
	s.history = nil
	return n
}

func (s *Server) historyResponse() HistoryResponse {
	entries := s.HistoryEntries()
	return HistoryResponse{
		Entries: entries,
		Count:   len(entries),
		Cap:     MaxHistoryEntries,
		Policy:  CurrentHistoryPolicy(),
	}
}

// HistoryRequest is the body of POST /v1/history: one explicit,
// opt-in entry. Kind defaults to manual.
type HistoryRequest struct {
	Kind    HistoryKind `json:"kind,omitempty"`
	Text    string      `json:"text"`
	Source  string      `json:"source,omitempty"`
	Mode    string      `json:"mode,omitempty"`
	Actions int         `json:"actions,omitempty"`
	Outcome string      `json:"outcome,omitempty"`
}

// handleHistory serves GET (list + policy), POST (add one explicit
// entry) and DELETE (clear all) on /v1/history. Localhost face of
// the brain, like every other endpoint; nothing leaves the machine.
func (s *Server) handleHistory(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		writeJSON(w, http.StatusOK, s.historyResponse())
	case http.MethodPost:
		var req HistoryRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		if req.Kind == "" {
			req.Kind = HistoryManual
		}
		if _, err := s.addHistory(req.Kind, req.Text, req.Source,
			req.Mode, req.Actions, req.Outcome); err != nil {
			writeJSON(w, errorStatus(err),
				map[string]string{"error": err.Error()})
			return
		}
		writeJSON(w, http.StatusCreated, s.historyResponse())
	case http.MethodDelete:
		cleared := s.ClearHistory()
		resp := s.historyResponse()
		resp.Cleared = &cleared
		writeJSON(w, http.StatusOK, resp)
	default:
		writeJSON(w, http.StatusMethodNotAllowed, map[string]string{
			"error": "method not allowed, use GET, POST, or DELETE"})
	}
}
