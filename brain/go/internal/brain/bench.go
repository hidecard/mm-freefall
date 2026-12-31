package brain

import (
	"context"
	"fmt"
	"io"
	"strings"
	"text/tabwriter"
	"time"
)

// Bench / replay records are a small in-memory ring of recent runs so
// a person (or the app) can see what the brain has been doing and how
// long it took, without keeping anything private. A record holds only
// timing and shape metadata: never the request text, never a screen
// image, never an API key, never typed text. The ring lives in
// memory only and is gone when the process stops.

// MaxBenchRecords caps the ring; older records fall off the front.
const MaxBenchRecords = 20

// BenchRecord is one finished plan/decide/execute run.
type BenchRecord struct {
	// Time is when the run finished, RFC 3339 in UTC.
	Time string `json:"time"`
	// Kind is plan, decide, or execute.
	Kind string `json:"kind"`
	// Origin is http, mcp, or cli.
	Origin string `json:"origin"`
	// Mode is the requested mode, when the run had one.
	Mode string `json:"mode,omitempty"`
	// Source is where the answer came from: instant, demo, or model
	// for plans; heuristic or model for decisions; execute for runs
	// through the gate.
	Source string `json:"source"`
	// Actions is how many actions the run involved.
	Actions int `json:"actions"`
	// TimingMs is the server-side wall time of the whole run.
	TimingMs float64 `json:"timing_ms"`
	// PlanMs, DecideMs, and ExecuteMs mirror TimingMs under the
	// name of the kind of run, matching the response fields.
	PlanMs    float64 `json:"plan_ms,omitempty"`
	DecideMs  float64 `json:"decide_ms,omitempty"`
	ExecuteMs float64 `json:"execute_ms,omitempty"`
	// Outcome is ok, error, executed, dry-run, guide, refused, or
	// needs_confirmation.
	Outcome string `json:"outcome"`
}

// elapsedMs converts a duration to fractional milliseconds.
func elapsedMs(start time.Time) float64 {
	return float64(time.Since(start).Microseconds()) / 1000.0
}

// recordBench appends one record to the ring, dropping the oldest
// records past MaxBenchRecords. Callers pass metadata only; there is
// deliberately no field that could carry request text.
func (s *Server) recordBench(rec BenchRecord) {
	if rec.Time == "" {
		rec.Time = time.Now().UTC().Format(time.RFC3339)
	}
	switch rec.Kind {
	case "plan":
		rec.PlanMs = rec.TimingMs
	case "decide":
		rec.DecideMs = rec.TimingMs
	case "execute":
		rec.ExecuteMs = rec.TimingMs
	}
	s.benchMu.Lock()
	defer s.benchMu.Unlock()
	s.bench = append(s.bench, rec)
	if len(s.bench) > MaxBenchRecords {
		s.bench = append([]BenchRecord{}, s.bench[len(s.bench)-MaxBenchRecords:]...)
	}
}

// BenchRecords returns a copy of the ring, oldest first.
func (s *Server) BenchRecords() []BenchRecord {
	s.benchMu.Lock()
	defer s.benchMu.Unlock()
	out := make([]BenchRecord, len(s.bench))
	copy(out, s.bench)
	return out
}

// BenchResponse is the body of GET /v1/bench.
type BenchResponse struct {
	Records []BenchRecord `json:"records"`
	Count   int           `json:"count"`
	Cap     int           `json:"cap"`
}

// RunBenchDemo performs a small offline demo run (instant plan, demo
// plan, heuristic decision, dry-run execute) against a throwaway
// server and returns its bench records. It never touches the network
// and never executes anything: the provider is forced to demo and
// the execute step is dry-run. When text is non-empty it replaces
// the demo-plan request.
func RunBenchDemo(cfg Config, text string) ([]BenchRecord, error) {
	cfg.Provider = ProviderDemo
	cfg.APIKey = ""
	s := NewServer(cfg)
	ctx := context.Background()
	demoText := strings.TrimSpace(text)
	if demoText == "" {
		demoText = "search for Myanmar weather"
	}
	if _, err := s.plan(ctx, PlanRequest{Text: "scroll down", Mode: ModeDryRun}, "cli"); err != nil {
		return nil, err
	}
	if _, err := s.plan(ctx, PlanRequest{Text: demoText, Mode: ModeDryRun}, "cli"); err != nil {
		return nil, err
	}
	pay := Action{Kind: ActionClick, X: 5, Y: 5, Text: "Pay now"}
	if _, err := s.decide(ctx, DecideRequest{Question: "risky", Action: &pay}, "cli"); err != nil {
		return nil, err
	}
	if _, err := s.execute(ctx, ExecuteRequest{
		Mode: ModeDryRun,
		Actions: []Action{
			{Kind: ActionScroll, Text: "down"},
			{Kind: ActionSay, Text: "bench demo"},
		},
	}, "cli"); err != nil {
		return nil, err
	}
	return s.BenchRecords(), nil
}

// FormatBenchTable renders bench records as a plain text table for
// the `bench` subcommand. Only metadata columns exist, so request
// text cannot appear here.
func FormatBenchTable(w io.Writer, records []BenchRecord) {
	tw := tabwriter.NewWriter(w, 0, 4, 2, ' ', 0)
	fmt.Fprintln(tw, "TIME\tKIND\tORIGIN\tMODE\tSOURCE\tACTIONS\tTIMING_MS\tOUTCOME")
	for _, r := range records {
		mode := r.Mode
		if mode == "" {
			mode = "-"
		}
		fmt.Fprintf(tw, "%s\t%s\t%s\t%s\t%s\t%d\t%.3f\t%s\n",
			r.Time, r.Kind, r.Origin, mode, r.Source, r.Actions, r.TimingMs, r.Outcome)
	}
	_ = tw.Flush()
}
