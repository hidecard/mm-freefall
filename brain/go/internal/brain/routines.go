package brain

import (
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"
	"unicode"
)

// Routines (Phase 11, v1.1.0) are named, saved step sequences a
// person can re-use instead of re-planning the same task. A routine
// is data, never consent and never a schedule:
//
//   - Explicit save only. A routine exists only when a caller POSTs
//     it to /v1/routines (or validates it at /v1/routines/validate,
//     which saves nothing). Planning or executing never creates one.
//   - Memory only. Routines live in this brain process and are gone
//     when it stops; they are never written to disk or sent anywhere.
//     Export is an explicit local GET the caller asked for.
//   - Validated and gated at save time. Name/description/step caps
//     are enforced, every step passes Action.Validate plus the
//     stricter routine caps below, and every step is classified by
//     the same safety gate (Classify) with the routine name and
//     description as context. A blocked step (secret typing) or any
//     secret-shaped value anywhere in the routine refuses the whole
//     save — secrets are rejected, never redacted-and-kept, because
//     replaying "[redacted]" would be wrong and storing the secret
//     would be worse. Risky steps (send/delete/pay/submit,
//     screenshot) may be saved, but the routine is marked
//     needs_confirmation and the fresh confirmation is still asked
//     on every run.
//   - Saving is not running. No routine endpoint executes, schedules
//     or triggers anything. Running a routine means sending its
//     actions to POST /v1/execute, where mode + confirmed_risky are
//     decided fresh and every step passes Gate (and the escalate-only
//     Zepa bridge) again. A routine can never disable confirmations.
//
// The same rules are mirrored in the Rust core (routine.rs) and for
// humans in zepa/routines.zp; keep them in sync.

const (
	// MaxRoutines caps the in-memory book. Unlike history, a full
	// book refuses a new routine instead of evicting one: routines
	// are named things a person made on purpose, so one must never
	// disappear silently. Delete one (or clear all) to make room.
	MaxRoutines = 20
	// MaxRoutineSteps caps one routine, matching MaxPlanActions so a
	// routine always fits one /v1/execute request.
	MaxRoutineSteps = MaxPlanActions
	// MaxRoutineNameChars caps a routine name, in runes, matching
	// the app routine cap (Routines.maxNameChars in Dart).
	MaxRoutineNameChars = 60
	// MaxRoutineDescriptionChars caps the optional description.
	MaxRoutineDescriptionChars = 500
	// MaxRoutineTextChars caps any one step's text/keys/app value,
	// matching the app routine step cap (maxStepChars in Dart):
	// a saved routine is a short reusable sequence, not a document.
	MaxRoutineTextChars = 200
	// MaxRoutineWaitMs caps one wait step; MaxRoutineTotalWaitMs
	// caps all waits together, so a routine cannot park the agent
	// unattended for minutes.
	MaxRoutineWaitMs      = 10000
	MaxRoutineTotalWaitMs = 60000
	// RoutineExportVersion versions the export shape so a future
	// importer can refuse what it does not understand.
	RoutineExportVersion = 1
)

// Routine is one saved, validated step sequence. Actions carry the
// server-computed risk from save time (client-supplied risk is
// ignored); the gate re-judges every step again on every run.
type Routine struct {
	ID                int64    `json:"id"`
	Name              string   `json:"name"`
	Description       string   `json:"description,omitempty"`
	Actions           []Action `json:"actions"`
	StepCount         int      `json:"step_count"`
	HighestRisk       Risk     `json:"highest_risk"`
	NeedsConfirmation bool     `json:"needs_confirmation"`
	CreatedAt         string   `json:"created_at,omitempty"` // RFC 3339, UTC; empty on validate-only
}

// RoutinePolicy is the policy as served, so a client can show the
// user exactly what saving a routine means before asking.
type RoutinePolicy struct {
	ExplicitSaveOnly bool   `json:"explicit_save_only"`
	Storage          string `json:"storage"` // memory-only
	AutoRun          bool   `json:"auto_run"`
	Cap              int    `json:"cap"`
	MaxSteps         int    `json:"max_steps"`
	Secrets          string `json:"secrets"` // rejected-never-stored
	PolicyEN         string `json:"policy_en"`
	PolicyMM         string `json:"policy_mm"`
}

// CurrentRoutinePolicy returns the one policy every surface follows.
func CurrentRoutinePolicy() RoutinePolicy {
	return RoutinePolicy{
		ExplicitSaveOnly: true,
		Storage:          "memory-only",
		AutoRun:          false,
		Cap:              MaxRoutines,
		MaxSteps:         MaxRoutineSteps,
		Secrets:          "rejected-never-stored",
		PolicyEN:         "Routines are saved only when you explicitly post one to /v1/routines. They stay in brain memory only (gone on restart, at most 20 routines of at most 20 steps), never run or schedule themselves, and saving is not consent: running one goes through /v1/execute with a fresh mode and confirmation, and risky steps still ask every time. Secret-shaped values are rejected at save time, never stored. Export contains the typed text of steps, so share an export carefully.",
		PolicyMM:         "Routine များကို /v1/routines ကို ကိုယ်တိုင် ပို့မှသာ သိမ်းပါတယ်။ Brain memory ထဲမှာပဲ ရှိပြီး (restart လုပ်ရင် ပျောက်တယ်၊ routine အများဆုံး ၂၀ ခု၊ တစ်ခုကို step အများဆုံး ၂၀)၊ ကိုယ့်ဘာသာ ဘယ်တော့မှ မ� run ပါ၊ အချိန်သတ်မှတ် မလုပ်ပါ။ သိမ်းတာက ခွင့်ပြုတာ မဟုတ်ပါ: run ရင် /v1/execute ကနေ mode နဲ့ အတည်ပြုချက်ကို အသစ် ပြန်မေးပြီး အန္တရာယ်ရှိတဲ့ step တွေက အကြိမ်တိုင်း မေးပါတယ်။ လျှို့ဝှက်ချက် ပုံစံများကို သိမ်းချိန်မှာ ငြင်းပယ်ပြီး ဘယ်တော့မှ မသိမ်းပါ။ Export ထဲမှာ step တွေရဲ့ ရိုက်ထည့်စာသား ပါလို့ သတိထားပြီး မျှဝေပါ။",
	}
}

// RoutinesResponse is the body of GET/POST/DELETE /v1/routines.
type RoutinesResponse struct {
	Routines []Routine     `json:"routines"`
	Count    int           `json:"count"`
	Cap      int           `json:"cap"`
	Policy   RoutinePolicy `json:"policy"`
	// Saved is the routine a POST just stored (absent otherwise).
	Saved *Routine `json:"saved,omitempty"`
	// Cleared is set by DELETE only: how many routines were removed.
	Cleared *int `json:"cleared,omitempty"`
}

// RoutineExport is the body of GET /v1/routines/export: the whole
// book as portable data. It is not an import format yet — importing
// must re-validate and re-gate every step, which is future work.
type RoutineExport struct {
	Version  int           `json:"version"`
	Routines []Routine     `json:"routines"`
	Count    int           `json:"count"`
	Cap      int           `json:"cap"`
	Policy   RoutinePolicy `json:"policy"`
}

// RoutineRequest is the body of POST /v1/routines and
// POST /v1/routines/validate.
type RoutineRequest struct {
	Name        string   `json:"name"`
	Description string   `json:"description,omitempty"`
	Actions     []Action `json:"actions"`
}

func collapseRoutineText(v string) string {
	return strings.Join(strings.FieldsFunc(v, func(r rune) bool {
		return unicode.IsSpace(r) || unicode.IsControl(r)
	}), " ")
}

// routineSecretShaped reports whether a value carries a secret by
// the history redactor's shapes. Routines reject such values
// outright instead of redacting them (see the package comment).
func routineSecretShaped(v string) bool {
	if IsSecretText(v) {
		return true
	}
	_, redactions, _ := RedactHistoryText(v)
	return redactions > 0
}

func riskRank(r Risk) int {
	switch r {
	case RiskLow:
		return 0
	case RiskMedium:
		return 1
	case RiskHigh:
		return 2
	case RiskBlocked:
		return 3
	}
	return 2
}

// ValidateRoutine checks one routine request and returns the routine
// as it would be stored (id/created_at unset), with each step's risk
// computed by the safety gate. It saves and executes nothing, so the
// validate endpoint and the save path share exactly one judgement.
func ValidateRoutine(req RoutineRequest) (Routine, error) {
	name := collapseRoutineText(req.Name)
	if name == "" || len([]rune(name)) > MaxRoutineNameChars {
		return Routine{}, badRequest(
			"name is required and must be at most %d characters", MaxRoutineNameChars)
	}
	description := collapseRoutineText(req.Description)
	if len([]rune(description)) > MaxRoutineDescriptionChars {
		return Routine{}, badRequest(
			"description must be at most %d characters", MaxRoutineDescriptionChars)
	}
	if routineSecretShaped(name) || routineSecretShaped(description) {
		return Routine{}, badRequest(
			"routine name/description looks like it carries a secret; secrets are never stored in a routine")
	}
	if len(req.Actions) == 0 || len(req.Actions) > MaxRoutineSteps {
		return Routine{}, badRequest(
			"actions must contain 1 to %d steps", MaxRoutineSteps)
	}
	context := name
	if description != "" {
		context += " " + description
	}
	actions := make([]Action, len(req.Actions))
	highest := RiskLow
	totalWait := 0
	for i, a := range req.Actions {
		if err := a.Validate(); err != nil {
			return Routine{}, badRequest("action %d: %v", i, err)
		}
		for _, v := range []string{a.Text, a.Keys, a.App} {
			if len([]rune(v)) > MaxRoutineTextChars {
				return Routine{}, badRequest(
					"action %d: text/keys/app must be at most %d characters",
					i, MaxRoutineTextChars)
			}
			if v != "" && routineSecretShaped(v) {
				return Routine{}, badRequest(
					"action %d looks like it carries a secret; secrets are never stored in a routine — type secrets yourself when the routine runs", i)
			}
		}
		switch a.Kind {
		case ActionClick, ActionDrag:
			// Action.Validate ranges x/y only; a routine also
			// ranges the drag destination and requires the
			// pointer sentinel to be the exact (-1,-1) pair.
			points := [][2]int{{a.X, a.Y}}
			if a.Kind == ActionDrag {
				points = append(points, [2]int{a.X2, a.Y2})
			}
			for _, p := range points {
				if p == [2]int{-1, -1} {
					continue
				}
				if p[0] < 0 || p[1] < 0 || p[0] > 20000 || p[1] > 20000 {
					return Routine{}, badRequest(
						"action %d: coordinates out of range", i)
				}
			}
		case ActionWait:
			if a.Ms > MaxRoutineWaitMs {
				return Routine{}, badRequest(
					"action %d: wait ms must be at most %d in a routine",
					i, MaxRoutineWaitMs)
			}
			totalWait += a.Ms
			if totalWait > MaxRoutineTotalWaitMs {
				return Routine{}, badRequest(
					"routine waits total over %d ms; split it into shorter routines",
					MaxRoutineTotalWaitMs)
			}
		}
		a.Risk = Classify(a, context)
		if a.Risk == RiskBlocked {
			return Routine{}, badRequest(
				"action %d is refused: the brain never types passwords, PINs, or one-time codes, and a routine never stores them", i)
		}
		if riskRank(a.Risk) > riskRank(highest) {
			highest = a.Risk
		}
		actions[i] = a
	}
	return Routine{
		Name:              name,
		Description:       description,
		Actions:           actions,
		StepCount:         len(actions),
		HighestRisk:       highest,
		NeedsConfirmation: highest == RiskHigh,
	}, nil
}

// addRoutine validates and stores one routine. Duplicate names
// (case-insensitive) and a full book are conflicts, never silent
// replacements or evictions.
func (s *Server) addRoutine(req RoutineRequest) (Routine, error) {
	routine, err := ValidateRoutine(req)
	if err != nil {
		return Routine{}, err
	}
	s.routinesMu.Lock()
	defer s.routinesMu.Unlock()
	for _, existing := range s.routines {
		if strings.EqualFold(existing.Name, routine.Name) {
			return Routine{}, &apiError{status: http.StatusConflict,
				msg: fmt.Sprintf("a routine named %q already exists; delete it first or choose another name", existing.Name)}
		}
	}
	if len(s.routines) >= MaxRoutines {
		return Routine{}, &apiError{status: http.StatusConflict,
			msg: fmt.Sprintf("routine book is full (%d); delete a routine before saving another — routines are never evicted silently", MaxRoutines)}
	}
	s.routinesSeq++
	routine.ID = s.routinesSeq
	routine.CreatedAt = time.Now().UTC().Format(time.RFC3339)
	s.routines = append(s.routines, routine)
	return routine, nil
}

// Routines returns a copy of the book, oldest first.
func (s *Server) Routines() []Routine {
	s.routinesMu.Lock()
	defer s.routinesMu.Unlock()
	out := make([]Routine, len(s.routines))
	copy(out, s.routines)
	return out
}

// DeleteRoutine removes one routine by id; false when absent.
func (s *Server) DeleteRoutine(id int64) bool {
	s.routinesMu.Lock()
	defer s.routinesMu.Unlock()
	for i, r := range s.routines {
		if r.ID == id {
			s.routines = append(s.routines[:i], s.routines[i+1:]...)
			return true
		}
	}
	return false
}

// ClearRoutines empties the book and returns how many went.
func (s *Server) ClearRoutines() int {
	s.routinesMu.Lock()
	defer s.routinesMu.Unlock()
	n := len(s.routines)
	s.routines = nil
	return n
}

func (s *Server) routinesResponse() RoutinesResponse {
	routines := s.Routines()
	return RoutinesResponse{
		Routines: routines,
		Count:    len(routines),
		Cap:      MaxRoutines,
		Policy:   CurrentRoutinePolicy(),
	}
}

// routineActionLine renders one step in the one-command-per-line
// protocol for the text export. Typed text is included (secrets were
// rejected at save time); the policy warns to share exports carefully.
func routineActionLine(a Action) string {
	switch a.Kind {
	case ActionClick:
		return fmt.Sprintf("click %d %d", a.X, a.Y)
	case ActionDrag:
		return fmt.Sprintf("drag %d %d %d %d", a.X, a.Y, a.X2, a.Y2)
	case ActionType:
		return "type " + a.Text
	case ActionPress:
		return "press " + a.Keys
	case ActionScroll:
		return "scroll " + a.Text
	case ActionOpenApp:
		return "open " + a.App
	case ActionWait:
		return fmt.Sprintf("wait %d", a.Ms)
	case ActionSay:
		return "say " + a.Text
	case ActionScreenshot:
		return "screenshot"
	}
	return string(a.Kind)
}

// ExportRoutinesText renders the book as plain text, one routine
// after another, steps as protocol lines with their saved risk.
func (s *Server) ExportRoutinesText() string {
	routines := s.Routines()
	var b strings.Builder
	fmt.Fprintf(&b, "Mm Freefall routines export v%d: %d routine(s), memory-only book, cap %d\n",
		RoutineExportVersion, len(routines), MaxRoutines)
	b.WriteString("Saving is not consent: run a routine through the safety gate with a fresh confirmation. Export contains typed step text — share carefully.\n")
	if len(routines) == 0 {
		b.WriteString("no routines saved\n")
	}
	for _, r := range routines {
		fmt.Fprintf(&b, "\n#%d %s (%d steps, highest risk %s, needs_confirmation %t)\n",
			r.ID, r.Name, r.StepCount, r.HighestRisk, r.NeedsConfirmation)
		if r.Description != "" {
			fmt.Fprintf(&b, "  %s\n", r.Description)
		}
		for i, a := range r.Actions {
			fmt.Fprintf(&b, "  %d. %s [%s]\n", i+1, routineActionLine(a), a.Risk)
		}
	}
	return b.String()
}

// handleRoutines serves GET (list + policy), POST (save one explicit
// routine) and DELETE (one by ?id=, or all) on /v1/routines.
// Nothing here executes a step.
func (s *Server) handleRoutines(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		writeJSON(w, http.StatusOK, s.routinesResponse())
	case http.MethodPost:
		var req RoutineRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		saved, err := s.addRoutine(req)
		if err != nil {
			writeJSON(w, errorStatus(err),
				map[string]string{"error": err.Error()})
			return
		}
		resp := s.routinesResponse()
		resp.Saved = &saved
		writeJSON(w, http.StatusCreated, resp)
	case http.MethodDelete:
		if raw := r.URL.Query().Get("id"); raw != "" {
			id, err := strconv.ParseInt(raw, 10, 64)
			if err != nil || id <= 0 {
				writeJSON(w, http.StatusBadRequest,
					map[string]string{"error": "id must be a positive routine id"})
				return
			}
			if !s.DeleteRoutine(id) {
				writeJSON(w, http.StatusNotFound,
					map[string]string{"error": "no routine with that id"})
				return
			}
			resp := s.routinesResponse()
			cleared := 1
			resp.Cleared = &cleared
			writeJSON(w, http.StatusOK, resp)
			return
		}
		cleared := s.ClearRoutines()
		resp := s.routinesResponse()
		resp.Cleared = &cleared
		writeJSON(w, http.StatusOK, resp)
	default:
		writeJSON(w, http.StatusMethodNotAllowed, map[string]string{
			"error": "method not allowed, use GET, POST, or DELETE"})
	}
}

// handleRoutineValidate serves POST /v1/routines/validate: the same
// validation + gate classification as saving, saving nothing. A
// client can show the verdict (including needs_confirmation) before
// asking the user to save.
func (s *Server) handleRoutineValidate(w http.ResponseWriter, r *http.Request) {
	var req RoutineRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	routine, err := ValidateRoutine(req)
	if err != nil {
		writeJSON(w, errorStatus(err),
			map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"valid":   true,
		"routine": routine,
		"policy":  CurrentRoutinePolicy(),
	})
}

// handleRoutineExport serves GET /v1/routines/export as JSON, or as
// plain text with ?format=text. Export is data only; it runs nothing
// and sends nothing anywhere — the caller asked for their own book.
func (s *Server) handleRoutineExport(w http.ResponseWriter, r *http.Request) {
	switch r.URL.Query().Get("format") {
	case "", "json":
		routines := s.Routines()
		writeJSON(w, http.StatusOK, RoutineExport{
			Version:  RoutineExportVersion,
			Routines: routines,
			Count:    len(routines),
			Cap:      MaxRoutines,
			Policy:   CurrentRoutinePolicy(),
		})
	case "text":
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(s.ExportRoutinesText()))
	default:
		writeJSON(w, http.StatusBadRequest,
			map[string]string{"error": "format must be json or text"})
	}
}
