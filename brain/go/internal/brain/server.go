package brain

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Server is the localhost HTTP face of the brain. It binds wherever
// Config.Addr says (127.0.0.1:8765 by default), speaks JSON only,
// caps request sizes, and logs method/path/status only — never the
// request text, and never any API key.
//
// The plan/decide/execute/screen operations live in methods shared
// with the MCP server (mcp.go), so both faces run the exact same
// planning, decision, and safety-gate code. There is one gate, not
// two copies of it.
type Server struct {
	Cfg      Config
	Executor Executor
	Logger   *log.Logger
	// Capturer takes screenshots for POST /v1/screen. Nil means the
	// platform capturer; tests inject a fake.
	Capturer ScreenCapturer
	// Zepa is the escalate-only policy bridge (zepa_bridge.go),
	// built from config by NewServer: bundled beside the brain by
	// default in desktop packages (Phase 9), explicit env paths,
	// or nil when off — then the built-in gate stands alone.
	Zepa *ZepaBridge

	mu   sync.Mutex
	last []Action // previous plan, for the instant "again" command

	benchMu sync.Mutex
	bench   []BenchRecord // recent runs, metadata only (bench.go)

	streamMu sync.Mutex
	stream   *streamSession // one in-memory stream session (stream.go)

	historyMu  sync.Mutex
	history    []HistoryEntry // opt-in history ring (history.go)
	historySeq int64

	routinesMu  sync.Mutex
	routines    []Routine // explicit-save routine book (routines.go)
	routinesSeq int64
}

// NewServer builds a server with the platform executor.
func NewServer(cfg Config) *Server {
	return &Server{Cfg: cfg, Executor: NewExecutor(),
		Zepa: ZepaBridgeFromConfig(cfg)}
}

// Handler returns the routed, logged HTTP handler.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/health", s.only(http.MethodGet, s.handleHealth))
	mux.HandleFunc("/v1/doctor", s.only(http.MethodGet, s.handleDoctor))
	mux.HandleFunc("/v1/plan", s.only(http.MethodPost, s.handlePlan))
	mux.HandleFunc("/v1/decide", s.only(http.MethodPost, s.handleDecide))
	mux.HandleFunc("/v1/execute", s.only(http.MethodPost, s.handleExecute))
	mux.HandleFunc("/v1/screen", s.only(http.MethodPost, s.handleScreen))
	mux.HandleFunc("/v1/stream/session", s.only(http.MethodPost, s.handleStreamSession))
	mux.HandleFunc("/v1/stream/session/start", s.only(http.MethodPost, s.handleStreamSessionAction("start")))
	mux.HandleFunc("/v1/stream/session/stop", s.only(http.MethodPost, s.handleStreamSessionAction("stop")))
	mux.HandleFunc("/v1/stream/session/status", s.only(http.MethodPost, s.handleStreamSessionAction("status")))
	mux.HandleFunc("/v1/stream/session/frame", s.only(http.MethodPost, s.handleStreamSessionAction("frame")))
	mux.HandleFunc("/v1/transcribe", s.only(http.MethodPost, s.handleTranscribe))
	mux.HandleFunc("/v1/bench", s.only(http.MethodGet, s.handleBench))
	mux.HandleFunc("/v1/packs", s.only(http.MethodGet, s.handlePacks))
	mux.HandleFunc("/v1/history", s.handleHistory)
	mux.HandleFunc("/v1/routines", s.handleRoutines)
	mux.HandleFunc("/v1/routines/validate", s.only(http.MethodPost, s.handleRoutineValidate))
	mux.HandleFunc("/v1/routines/export", s.only(http.MethodGet, s.handleRoutineExport))
	mux.HandleFunc("/v1/routines/import", s.only(http.MethodPost, s.handleRoutineImport))
	mux.HandleFunc("/v1/policy/overlay-schedule", s.only(http.MethodGet, s.handleOverlaySchedulePolicy))
	return s.logRequests(mux)
}

// ListenAndServe serves until the process is stopped.
func (s *Server) ListenAndServe() error {
	srv := &http.Server{
		Addr:              s.Cfg.Addr,
		Handler:           s.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
	}
	return srv.ListenAndServe()
}

func (s *Server) only(method string, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != method {
			writeJSON(w, http.StatusMethodNotAllowed,
				map[string]string{"error": "method not allowed, use " + method})
			return
		}
		next(w, r)
	}
}

type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (r *statusRecorder) WriteHeader(code int) {
	r.status = code
	r.ResponseWriter.WriteHeader(code)
}

func (s *Server) logRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rec, r)
		if s.Logger != nil {
			// Path only, no query string, no body: request text and
			// anything resembling a secret stay out of the log.
			s.Logger.Printf("%s %s %d %s", r.Method, r.URL.Path, rec.status,
				time.Since(start).Round(time.Millisecond))
		}
	})
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

// apiError carries an HTTP status with an operation error, so the
// shared core methods can report client errors (400) separately
// from provider failures (502) to both the HTTP and MCP faces.
type apiError struct {
	status int
	msg    string
}

func (e *apiError) Error() string { return e.msg }

func badRequest(format string, args ...any) error {
	return &apiError{status: http.StatusBadRequest, msg: fmt.Sprintf(format, args...)}
}

func errorStatus(err error) int {
	if ae, ok := err.(*apiError); ok {
		return ae.status
	}
	return http.StatusInternalServerError
}

// decodeJSON reads one JSON body with the default 64KB cap.
func decodeJSON(w http.ResponseWriter, r *http.Request, v any) bool {
	return decodeJSONLimit(w, r, v, 64<<10, "64KB")
}

// decodeJSONLimit reads one JSON body with a hard size cap. The
// larger caps exist only for endpoints that carry base64 media
// (plan screenshots, transcribe audio); the media itself is capped
// again after decoding.
func decodeJSONLimit(w http.ResponseWriter, r *http.Request, v any, limit int64, limitLabel string) bool {
	r.Body = http.MaxBytesReader(w, r.Body, limit)
	dec := json.NewDecoder(r.Body)
	if err := dec.Decode(v); err != nil {
		writeJSON(w, http.StatusBadRequest,
			map[string]string{"error": "request body must be valid JSON under " + limitLabel})
		return false
	}
	// Reject trailing garbage after the first JSON value.
	if err := dec.Decode(&struct{}{}); err != io.EOF {
		writeJSON(w, http.StatusBadRequest,
			map[string]string{"error": "request body must be a single JSON object"})
		return false
	}
	return true
}

func (s *Server) handleHealth(w http.ResponseWriter, _ *http.Request) {
	// Zepa bridge fields (Phase 9) let the app's brain status card
	// show whether the escalate-only policy bridge is ready and
	// where its pair came from (bundled | env | off), without a
	// second doctor call. Paths are not exposed here.
	zepaStatus, _ := ZepaBridgeStatus(s.Cfg)
	zepaSource := s.Cfg.ZepaSource
	if zepaSource == "" {
		if s.Cfg.ZepaBin == "" && s.Cfg.ZepaPack == "" {
			zepaSource = ZepaSourceOff
		} else {
			zepaSource = ZepaSourceEnv
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":                 true,
		"service":            "mm-freefall-brain",
		"version":            Version,
		"zepa_bridge_status": zepaStatus,
		"zepa_bridge_source": zepaSource,
	})
}

func (s *Server) handleDoctor(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, Doctor(s.Cfg, s.Executor))
}

// handlePacks serves the verified community pack registry index.
// When no registry directory is present it serves a plain empty
// index — packs are optional, never an error. A registry that is
// present but fails verification (bad hash, invalid pack) is a 500:
// unverified packs are never listed.
func (s *Server) handlePacks(w http.ResponseWriter, _ *http.Request) {
	dir := FindRegistryDir(s.Cfg.RegistryDir)
	if dir == "" {
		writeJSON(w, http.StatusOK, EmptyRegistry())
		return
	}
	if _, err := os.Stat(filepath.Join(dir, "index.json")); err != nil {
		writeJSON(w, http.StatusOK, EmptyRegistry())
		return
	}
	index, err := LoadRegistry(dir)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError,
			map[string]string{"error": "pack registry failed verification: " + err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, index)
}

func (s *Server) handleBench(w http.ResponseWriter, _ *http.Request) {
	records := s.BenchRecords()
	writeJSON(w, http.StatusOK, BenchResponse{
		Records: records,
		Count:   len(records),
		Cap:     MaxBenchRecords,
	})
}

// PlanRequest is the body of POST /v1/plan.
type PlanRequest struct {
	Text     string   `json:"text"`
	Mode     Mode     `json:"mode,omitempty"`
	Provider Provider `json:"provider,omitempty"`
	Screen   string   `json:"screen,omitempty"`
	// ScreenPNGBase64 is an optional screenshot for vision planning,
	// normally from POST /v1/screen (consent-gated there). It is
	// validated, size-capped, never logged, and sent only to the
	// chosen planner provider. Instant and demo planning ignore it
	// and say so in the plan notes.
	ScreenPNGBase64 string `json:"screen_png_base64,omitempty"`
	// AppNotes are optional per-app guidance notes (capped at 20
	// notes of 500 characters). A note whose app the request
	// mentions, or that the resulting plan opens, is shown to a
	// model planner as delimited untrusted guidance; instant and
	// demo planning ignore notes and say so. Notes never reach
	// the safety gate.
	AppNotes []AppNote `json:"app_notes,omitempty"`
	// PrivateMode blocks screen use for this request (Phase 6):
	// any attached screenshot/description is dropped and never
	// reaches the planner, and the plan notes say so.
	PrivateMode bool `json:"private_mode,omitempty"`
	// ExcludedApps names apps that must never be seen (capped at
	// 20 names of 100 characters). The brain cannot verify an
	// excluded app is absent from an attached image, so with a
	// non-empty list the screen image/description is dropped
	// entirely and the plan notes say so. Planning from text
	// alone still proceeds.
	ExcludedApps []string `json:"excluded_apps,omitempty"`
	// CurrentApp optionally names the foreground app; it is
	// recorded for the exclusion check and never sent to the
	// planner as guidance.
	CurrentApp string `json:"current_app,omitempty"`
	// SaveHistory is the explicit opt-in for the history ring
	// (Phase 8, history.go): only when true is this request stored
	// (redacted, memory-only, last 20). Default false saves nothing.
	SaveHistory bool `json:"save_history,omitempty"`
}

// PlanResponse wraps a plan with the mode it was planned for.
type PlanResponse struct {
	Plan
	Mode Mode `json:"mode"`
	// PlanMs and TimingMs are the server-side planning time (the
	// same value under both names).
	PlanMs   float64 `json:"plan_ms"`
	TimingMs float64 `json:"timing_ms"`
	// HistorySaved says whether this request was stored in the
	// opt-in history ring (only when save_history was true).
	HistorySaved bool `json:"history_saved"`
}

func (s *Server) handlePlan(w http.ResponseWriter, r *http.Request) {
	var req PlanRequest
	// A 5 MB screenshot is ~6.7 MB of base64, plus the request text.
	if !decodeJSONLimit(w, r, &req, 8<<20, "8MB") {
		return
	}
	resp, err := s.plan(r.Context(), req, "http")
	if err != nil {
		writeJSON(w, errorStatus(err), map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

// plan is the shared planning operation behind POST /v1/plan and
// the MCP freefall_plan tool.
func (s *Server) plan(ctx context.Context, req PlanRequest, origin string) (PlanResponse, error) {
	start := time.Now()
	req.Text = strings.TrimSpace(req.Text)
	if req.Text == "" || len(req.Text) > 4000 {
		return PlanResponse{}, badRequest("text is required and must be under 4000 characters")
	}
	mode := req.Mode
	if mode == "" {
		mode = ModeDryRun
	}
	if !mode.Valid() {
		return PlanResponse{}, badRequest("mode must be dry-run, guide, background, or drive")
	}
	cfg, err := s.Cfg.WithProvider(req.Provider)
	if err != nil {
		return PlanResponse{}, badRequest("%s", err.Error())
	}
	excludedApps, err := normalizeExcludedApps(req.ExcludedApps)
	if err != nil {
		return PlanResponse{}, err
	}
	if len([]rune(strings.TrimSpace(req.CurrentApp))) > MaxExcludedAppChars {
		return PlanResponse{}, badRequest("current_app must be at most %d characters", MaxExcludedAppChars)
	}
	// Phase 6 privacy: private_mode or an exclusion list blocks
	// screen use. The image/description is dropped before
	// validation or planning, so it is never decoded, sent to a
	// provider, or echoed; the notes below say it was not used.
	hadScreen := strings.TrimSpace(req.ScreenPNGBase64) != "" || strings.TrimSpace(req.Screen) != ""
	screenBlockNotes := planScreenBlockNotes(req.PrivateMode, excludedApps, hadScreen)
	if len(screenBlockNotes) > 0 {
		req.ScreenPNGBase64 = ""
		req.Screen = ""
	}
	if strings.TrimSpace(req.ScreenPNGBase64) != "" {
		if err := ValidateScreenImage(req.ScreenPNGBase64); err != nil {
			status := http.StatusBadRequest
			if strings.Contains(err.Error(), "too large") {
				status = http.StatusRequestEntityTooLarge
			}
			return PlanResponse{}, &apiError{status: status, msg: err.Error()}
		}
	}
	notes, notesCapped := capAppNotes(req.AppNotes)

	// Instant commands first: no model, no network, no cost.
	s.mu.Lock()
	last := s.last
	s.mu.Unlock()
	plan, instant := ParseInstant(req.Text, last)
	applied := []AppNote{}
	if !instant {
		// Notes the request mentions are known now and go into
		// the first model prompt.
		if cfg.Provider != ProviderDemo {
			applied = notesMentionedIn(notes, req.Text)
		}
		planCtx, cancel := context.WithTimeout(ctx, 60*time.Second)
		plan, err = PlannerFor(cfg).Plan(planCtx, PlannerInput{
			Text:            req.Text,
			Screen:          req.Screen,
			ScreenPNGBase64: req.ScreenPNGBase64,
			AppNotes:        applied,
		})
		cancel()
		if err != nil {
			s.recordBench(BenchRecord{
				Kind: "plan", Origin: origin, Mode: string(mode),
				Source: string(cfg.Provider), Actions: 0,
				TimingMs: elapsedMs(start), Outcome: "error",
			})
			return PlanResponse{}, &apiError{status: http.StatusBadGateway, msg: err.Error()}
		}
		// A note for an app the plan opens, that the request did
		// not mention, could not be in the first prompt. Re-plan
		// once with it included so the guidance is real, not just
		// reported. One extra model call, only in this case.
		if cfg.Provider != ProviderDemo {
			if extra := notesOpenedBy(notes, plan.Actions, applied); len(extra) > 0 {
				all := append(append([]AppNote{}, applied...), extra...)
				reCtx, reCancel := context.WithTimeout(ctx, 60*time.Second)
				replan, reErr := PlannerFor(cfg).Plan(reCtx, PlannerInput{
					Text:            req.Text,
					Screen:          req.Screen,
					ScreenPNGBase64: req.ScreenPNGBase64,
					AppNotes:        all,
				})
				reCancel()
				if reErr == nil {
					plan = replan
					applied = all
					plan.Notes = append(plan.Notes,
						"re-planned once so the app note for "+appliedNoteNames(extra)+
							" (opened by the first plan) could guide the steps")
				} else {
					plan.Notes = append(plan.Notes,
						"app note for "+appliedNoteNames(extra)+
							" matched the opened app, but re-planning with it failed; first plan kept")
				}
			}
		}
	}
	if plan.Actions == nil {
		plan.Actions = []Action{}
	}
	plan.Notes = append(plan.Notes, screenBlockNotes...)
	if strings.TrimSpace(req.ScreenPNGBase64) != "" && (instant || cfg.Provider == ProviderDemo) {
		plan.Notes = append(plan.Notes,
			"screen image was not used: instant and demo planning do not look at images (use the ollama or openai-compatible provider with a vision model)")
	}
	if len(notes) > 0 {
		switch {
		case instant || cfg.Provider == ProviderDemo:
			plan.Notes = append(plan.Notes,
				"app notes were ignored: instant and demo planning do not use per-app notes (use the ollama or openai-compatible provider)")
		case len(applied) > 0:
			plan.Notes = append(plan.Notes,
				"app note applied for "+appliedNoteNames(applied)+
					" (shown to the model as untrusted guidance; it cannot override safety)")
		default:
			plan.Notes = append(plan.Notes,
				"no app note matched this request, so none was shown to the model")
		}
		if notesCapped {
			plan.Notes = append(plan.Notes,
				fmt.Sprintf("app notes were capped at %d notes of %d characters", MaxAppNotes, MaxAppNoteChars))
		}
	}
	plan.annotate(req.Text)
	for _, a := range plan.Actions {
		if a.Risk == RiskBlocked {
			plan.Notes = append(plan.Notes,
				"a step was blocked: the brain never types passwords, PINs, or one-time codes")
			break
		}
	}
	s.mu.Lock()
	s.last = plan.Actions
	s.mu.Unlock()
	ms := elapsedMs(start)
	s.recordBench(BenchRecord{
		Kind: "plan", Origin: origin, Mode: string(mode),
		Source: plan.Source, Actions: len(plan.Actions),
		TimingMs: ms, Outcome: "ok",
	})
	historySaved := false
	if req.SaveHistory {
		if _, err := s.addHistory(HistoryPlan, req.Text, plan.Source,
			string(mode), len(plan.Actions), "ok"); err == nil {
			historySaved = true
		}
	}
	return PlanResponse{Plan: plan, Mode: mode, PlanMs: ms, TimingMs: ms,
		HistorySaved: historySaved}, nil
}

// instantPlan is the shared instant-only operation behind the MCP
// freefall_instant tool. It never calls a model; when nothing
// matches it says so instead of falling through to a planner.
func (s *Server) instantPlan(text, origin string) PlanResponse {
	start := time.Now()
	s.mu.Lock()
	last := s.last
	s.mu.Unlock()
	plan, matched := ParseInstant(strings.TrimSpace(text), last)
	if !matched {
		plan = Plan{
			Source:  "instant",
			Actions: []Action{},
			Notes:   []string{"no instant command matched; use freefall_plan for model or demo planning"},
		}
	} else {
		if plan.Actions == nil {
			plan.Actions = []Action{}
		}
		plan.annotate(text)
		s.mu.Lock()
		s.last = plan.Actions
		s.mu.Unlock()
	}
	ms := elapsedMs(start)
	s.recordBench(BenchRecord{
		Kind: "plan", Origin: origin, Mode: string(ModeDryRun),
		Source: "instant", Actions: len(plan.Actions),
		TimingMs: ms, Outcome: "ok",
	})
	return PlanResponse{Plan: plan, Mode: ModeDryRun, PlanMs: ms, TimingMs: ms}
}

func (s *Server) handleDecide(w http.ResponseWriter, r *http.Request) {
	var req DecideRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	resp, err := s.decide(r.Context(), req, "http")
	if err != nil {
		writeJSON(w, errorStatus(err), map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

// decide is the shared decision operation behind POST /v1/decide
// and the MCP freefall_decide tool.
func (s *Server) decide(ctx context.Context, req DecideRequest, origin string) (DecideResponse, error) {
	start := time.Now()
	cfg, err := s.Cfg.WithProvider(req.Provider)
	if err != nil {
		return DecideResponse{}, badRequest("%s", err.Error())
	}
	resp, err := DecideWithModel(ctx, cfg, req)
	if err != nil {
		return DecideResponse{}, badRequest("%s", err.Error())
	}
	ms := elapsedMs(start)
	resp.DecideMs = ms
	resp.TimingMs = ms
	actions := 0
	if req.Action != nil {
		actions = 1
	}
	s.recordBench(BenchRecord{
		Kind: "decide", Origin: origin, Source: resp.DecisionSource,
		Actions: actions, TimingMs: ms, Outcome: "ok",
	})
	return resp, nil
}

// ExecuteRequest is the body of POST /v1/execute.
type ExecuteRequest struct {
	Actions        []Action `json:"actions"`
	Mode           Mode     `json:"mode,omitempty"`
	ConfirmedRisky bool     `json:"confirmed_risky,omitempty"`
	// Text is the original request, when known. It lets the gate
	// recognise "type my password" and "send it" shapes.
	Text string `json:"text,omitempty"`
	// SaveHistory is the explicit opt-in for the history ring
	// (Phase 8): only when true is this run stored, redacted.
	// Without Text, only the action kinds are stored, never any
	// typed text. Default false saves nothing.
	SaveHistory bool `json:"save_history,omitempty"`
}

// ActionResult reports what happened to one action.
type ActionResult struct {
	Index  int        `json:"index"`
	Kind   ActionKind `json:"kind"`
	Status string     `json:"status"` // executed|dry-run|guide|needs_confirmation|refused|skipped|error
	Risk   Risk       `json:"risk"`
	Detail string     `json:"detail,omitempty"`
}

// ExecuteResponse wraps per-action results.
type ExecuteResponse struct {
	Mode     Mode           `json:"mode"`
	Executed int            `json:"executed"`
	Results  []ActionResult `json:"results"`
	// ExecuteMs and TimingMs are the server-side execution time
	// (the same value under both names).
	ExecuteMs float64 `json:"execute_ms"`
	TimingMs  float64 `json:"timing_ms"`
	// HistorySaved says whether this run was stored in the opt-in
	// history ring (only when save_history was true).
	HistorySaved bool `json:"history_saved"`
}

func (s *Server) handleExecute(w http.ResponseWriter, r *http.Request) {
	var req ExecuteRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	resp, err := s.execute(r.Context(), req, "http")
	if err != nil {
		writeJSON(w, errorStatus(err), map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

// execute is the shared gated execution behind POST /v1/execute
// and the MCP freefall_execute tool. Every action passes Gate:
// dry-run and guide never execute, high-risk steps need explicit
// confirmation, and secret typing is always refused. There is no
// second, weaker path for any caller.
func (s *Server) execute(ctx context.Context, req ExecuteRequest, origin string) (ExecuteResponse, error) {
	start := time.Now()
	mode := req.Mode
	if mode == "" {
		mode = ModeDryRun
	}
	if !mode.Valid() {
		return ExecuteResponse{}, badRequest("mode must be dry-run, guide, background, or drive")
	}
	if len(req.Actions) == 0 || len(req.Actions) > MaxPlanActions {
		return ExecuteResponse{}, badRequest("actions must contain 1 to %d steps", MaxPlanActions)
	}
	for i, a := range req.Actions {
		if err := a.Validate(); err != nil {
			return ExecuteResponse{}, badRequest("action %d: %v", i, err)
		}
	}

	dry := &DryRunExecutor{}
	resp := ExecuteResponse{Mode: mode, Results: []ActionResult{}}
	stopped := false
	outcome := string(mode)
	for i, a := range req.Actions {
		decision, risk, reason := Gate(mode, a, req.ConfirmedRisky, req.Text)
		if !stopped {
			// Built-in gate first; the optional Zepa bridge may
			// only escalate this verdict, never weaken it.
			decision, risk, reason = s.consultZepa(ctx, a,
				decision, risk, reason, req.ConfirmedRisky)
		}
		result := ActionResult{Index: i, Kind: a.Kind, Risk: risk}
		switch {
		case stopped:
			result.Status = "skipped"
			result.Detail = "skipped because an earlier step stopped the plan"
		case decision == DecisionRefused:
			result.Status = "refused"
			result.Detail = reason
			stopped = true
			outcome = "refused"
		case decision == DecisionNeedsConfirmation:
			result.Status = "needs_confirmation"
			result.Detail = reason
			stopped = true
			outcome = "needs_confirmation"
		case decision == DecisionDryRun || decision == DecisionGuide:
			detail, _ := dry.Execute(ctx, a)
			result.Status = string(decision)
			result.Detail = detail
		default: // DecisionExecute
			stepCtx, cancel := context.WithTimeout(ctx, 15*time.Second)
			detail, err := s.Executor.Execute(stepCtx, a)
			cancel()
			if err != nil {
				result.Status = "error"
				result.Detail = err.Error()
				stopped = true
				outcome = "error"
			} else {
				result.Status = "executed"
				result.Detail = detail
				resp.Executed++
				outcome = "executed"
			}
		}
		resp.Results = append(resp.Results, result)
	}
	ms := elapsedMs(start)
	resp.ExecuteMs = ms
	resp.TimingMs = ms
	s.recordBench(BenchRecord{
		Kind: "execute", Origin: origin, Mode: string(mode),
		Source: "execute", Actions: len(req.Actions),
		TimingMs: ms, Outcome: outcome,
	})
	if req.SaveHistory {
		text := strings.TrimSpace(req.Text)
		if text == "" {
			kinds := make([]string, len(req.Actions))
			for i, a := range req.Actions {
				kinds[i] = string(a.Kind)
			}
			text = "execute: " + strings.Join(kinds, ", ")
		}
		if _, err := s.addHistory(HistoryExecute, text, "execute",
			string(mode), len(req.Actions), outcome); err == nil {
			resp.HistorySaved = true
		}
	}
	return resp, nil
}
