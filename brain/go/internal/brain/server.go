package brain

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"strings"
	"sync"
	"time"
)

// Server is the localhost HTTP face of the brain. It binds wherever
// Config.Addr says (127.0.0.1:8765 by default), speaks JSON only,
// caps request sizes, and logs method/path/status only — never the
// request text, and never any API key.
type Server struct {
	Cfg      Config
	Executor Executor
	Logger   *log.Logger
	// Capturer takes screenshots for POST /v1/screen. Nil means the
	// platform capturer; tests inject a fake.
	Capturer ScreenCapturer

	mu   sync.Mutex
	last []Action // previous plan, for the instant "again" command
}

// NewServer builds a server with the platform executor.
func NewServer(cfg Config) *Server {
	return &Server{Cfg: cfg, Executor: NewExecutor()}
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
	mux.HandleFunc("/v1/transcribe", s.only(http.MethodPost, s.handleTranscribe))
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
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":      true,
		"service": "mm-freefall-brain",
		"version": Version,
	})
}

func (s *Server) handleDoctor(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, Doctor(s.Cfg, s.Executor))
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
}

// PlanResponse wraps a plan with the mode it was planned for.
type PlanResponse struct {
	Plan
	Mode Mode `json:"mode"`
}

func (s *Server) handlePlan(w http.ResponseWriter, r *http.Request) {
	var req PlanRequest
	// A 5 MB screenshot is ~6.7 MB of base64, plus the request text.
	if !decodeJSONLimit(w, r, &req, 8<<20, "8MB") {
		return
	}
	req.Text = strings.TrimSpace(req.Text)
	if req.Text == "" || len(req.Text) > 4000 {
		writeJSON(w, http.StatusBadRequest,
			map[string]string{"error": "text is required and must be under 4000 characters"})
		return
	}
	mode := req.Mode
	if mode == "" {
		mode = ModeDryRun
	}
	if !mode.Valid() {
		writeJSON(w, http.StatusBadRequest,
			map[string]string{"error": "mode must be dry-run, guide, background, or drive"})
		return
	}
	cfg, err := s.Cfg.WithProvider(req.Provider)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		return
	}
	if strings.TrimSpace(req.ScreenPNGBase64) != "" {
		if err := ValidateScreenImage(req.ScreenPNGBase64); err != nil {
			status := http.StatusBadRequest
			if strings.Contains(err.Error(), "too large") {
				status = http.StatusRequestEntityTooLarge
			}
			writeJSON(w, status, map[string]string{"error": err.Error()})
			return
		}
	}

	// Instant commands first: no model, no network, no cost.
	s.mu.Lock()
	last := s.last
	s.mu.Unlock()
	plan, instant := ParseInstant(req.Text, last)
	if !instant {
		ctx, cancel := context.WithTimeout(r.Context(), 60*time.Second)
		defer cancel()
		plan, err = PlannerFor(cfg).Plan(ctx, req.Text, req.Screen, req.ScreenPNGBase64)
		if err != nil {
			writeJSON(w, http.StatusBadGateway, map[string]string{"error": err.Error()})
			return
		}
	}
	if plan.Actions == nil {
		plan.Actions = []Action{}
	}
	if strings.TrimSpace(req.ScreenPNGBase64) != "" && (instant || cfg.Provider == ProviderDemo) {
		plan.Notes = append(plan.Notes,
			"screen image was not used: instant and demo planning do not look at images (use the ollama or openai-compatible provider with a vision model)")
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
	writeJSON(w, http.StatusOK, PlanResponse{Plan: plan, Mode: mode})
}

func (s *Server) handleDecide(w http.ResponseWriter, r *http.Request) {
	var req DecideRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	resp, err := Decide(req)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

// ExecuteRequest is the body of POST /v1/execute.
type ExecuteRequest struct {
	Actions        []Action `json:"actions"`
	Mode           Mode     `json:"mode,omitempty"`
	ConfirmedRisky bool     `json:"confirmed_risky,omitempty"`
	// Text is the original request, when known. It lets the gate
	// recognise "type my password" and "send it" shapes.
	Text string `json:"text,omitempty"`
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
}

func (s *Server) handleExecute(w http.ResponseWriter, r *http.Request) {
	var req ExecuteRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	mode := req.Mode
	if mode == "" {
		mode = ModeDryRun
	}
	if !mode.Valid() {
		writeJSON(w, http.StatusBadRequest,
			map[string]string{"error": "mode must be dry-run, guide, background, or drive"})
		return
	}
	if len(req.Actions) == 0 || len(req.Actions) > MaxPlanActions {
		writeJSON(w, http.StatusBadRequest,
			map[string]string{"error": fmt.Sprintf("actions must contain 1 to %d steps", MaxPlanActions)})
		return
	}
	for i, a := range req.Actions {
		if err := a.Validate(); err != nil {
			writeJSON(w, http.StatusBadRequest,
				map[string]string{"error": fmt.Sprintf("action %d: %v", i, err)})
			return
		}
	}

	dry := &DryRunExecutor{}
	resp := ExecuteResponse{Mode: mode, Results: []ActionResult{}}
	stopped := false
	for i, a := range req.Actions {
		decision, risk, reason := Gate(mode, a, req.ConfirmedRisky, req.Text)
		result := ActionResult{Index: i, Kind: a.Kind, Risk: risk}
		switch {
		case stopped:
			result.Status = "skipped"
			result.Detail = "skipped because an earlier step stopped the plan"
		case decision == DecisionRefused:
			result.Status = "refused"
			result.Detail = reason
			stopped = true
		case decision == DecisionNeedsConfirmation:
			result.Status = "needs_confirmation"
			result.Detail = reason
			stopped = true
		case decision == DecisionDryRun || decision == DecisionGuide:
			detail, _ := dry.Execute(r.Context(), a)
			result.Status = string(decision)
			result.Detail = detail
		default: // DecisionExecute
			ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
			detail, err := s.Executor.Execute(ctx, a)
			cancel()
			if err != nil {
				result.Status = "error"
				result.Detail = err.Error()
				stopped = true
			} else {
				result.Status = "executed"
				result.Detail = detail
				resp.Executed++
			}
		}
		resp.Results = append(resp.Results, result)
	}
	writeJSON(w, http.StatusOK, resp)
}
