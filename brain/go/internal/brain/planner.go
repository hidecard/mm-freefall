package brain

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"
)

// MaxPlanActions caps any plan, instant, demo, or model-written.
const MaxPlanActions = 20

// systemPrompt is the planner's instruction sheet. The model writes one
// plain command per line and nothing else, which keeps parsing exact
// and makes every step easy for a person to read before it runs.
const systemPrompt = `You plan small computer tasks for Mm Freefall, a voice assistant.
Reply with one command per line and nothing else: no explanation, no numbering, no markdown.
Allowed commands:
CLICK x y
TYPE the exact text to type
PRESS ctrl+t
SCROLL down
SCROLL up
DRAG x1 y1 x2 y2
OPEN App Name
WAIT milliseconds
SAY a short sentence to speak to the user
Rules:
- At most 12 commands. Prefer the fewest steps that finish the task.
- Never type a password, PIN, or one-time code. If the task needs one, reply with a single SAY line asking the user to type it themselves.
- If a step would send, delete, pay, or submit something, still write it; the app will ask the user to confirm before it runs.
- If you do not know the screen coordinates for a click, do not guess: use SAY to ask, or use keyboard steps instead.
- If the request is unclear, reply with one SAY line asking a short question.`

// ParseCommandLines turns one-command-per-line planner output into
// actions. Unknown or malformed lines are skipped and reported in the
// notes, never guessed at.
func ParseCommandLines(output string) Plan {
	p := Plan{Source: "model", Actions: []Action{}}
	for _, raw := range strings.Split(output, "\n") {
		line := strings.TrimSpace(raw)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		// Tolerate a stray bullet or backticks around a command.
		line = strings.Trim(line, "`")
		line = strings.TrimPrefix(line, "- ")
		verb, rest, _ := strings.Cut(line, " ")
		rest = strings.TrimSpace(rest)
		var a Action
		var err error
		switch strings.ToUpper(verb) {
		case "CLICK":
			a, err = parseCoords(rest, 2, ActionClick)
		case "DRAG":
			a, err = parseCoords(rest, 4, ActionDrag)
		case "TYPE":
			a = Action{Kind: ActionType, Text: rest}
		case "SAY":
			a = Action{Kind: ActionSay, Text: rest}
		case "PRESS":
			a = Action{Kind: ActionPress, Keys: normalizeKeys(rest)}
		case "SCROLL":
			dir := strings.ToLower(rest)
			if dir != "down" && dir != "up" {
				err = fmt.Errorf("scroll direction %q", rest)
			}
			a = Action{Kind: ActionScroll, Text: dir}
		case "OPEN":
			a = Action{Kind: ActionOpenApp, App: rest}
		case "WAIT":
			ms, convErr := strconv.Atoi(rest)
			if convErr != nil {
				err = fmt.Errorf("wait value %q", rest)
			}
			a = Action{Kind: ActionWait, Ms: ms}
		default:
			p.Notes = append(p.Notes, "ignored unknown planner line: "+truncate(line, 80))
			continue
		}
		if err == nil {
			err = a.Validate()
		}
		if err != nil {
			p.Notes = append(p.Notes, "ignored invalid planner line: "+truncate(line, 80))
			continue
		}
		p.Actions = append(p.Actions, a)
		if len(p.Actions) >= MaxPlanActions {
			p.Notes = append(p.Notes, fmt.Sprintf("plan stopped at %d actions", MaxPlanActions))
			break
		}
	}
	return p
}

func parseCoords(rest string, want int, kind ActionKind) (Action, error) {
	fields := strings.Fields(rest)
	if len(fields) != want {
		return Action{}, fmt.Errorf("want %d coordinates, got %q", want, rest)
	}
	nums := make([]int, want)
	for i, f := range fields {
		n, err := strconv.Atoi(f)
		if err != nil {
			return Action{}, fmt.Errorf("coordinate %q is not a number", f)
		}
		nums[i] = n
	}
	a := Action{Kind: kind, X: nums[0], Y: nums[1]}
	if want == 4 {
		a.X2, a.Y2 = nums[2], nums[3]
	}
	return a, nil
}

func truncate(s string, max int) string {
	if len(s) <= max {
		return s
	}
	return s[:max] + "..."
}

// DemoPlan is the offline scripted planner. It never touches the
// network and its steps are safe to dry-run anywhere; it exists so the
// whole pipeline can be tried before any model or key is configured.
func DemoPlan(text string) Plan {
	lower := strings.ToLower(strings.TrimSpace(text))
	p := Plan{Source: "demo", Notes: []string{
		"demo planner: offline scripted plan, no model was called",
	}}
	switch {
	case strings.HasPrefix(lower, "search for "):
		query := strings.TrimSpace(text[len("search for "):])
		p.Actions = []Action{
			{Kind: ActionPress, Keys: "ctrl+l"},
			{Kind: ActionType, Text: query},
			{Kind: ActionPress, Keys: "enter"},
		}
	case strings.Contains(lower, "hello") || strings.Contains(text, "မင်္ဂလာပါ"):
		p.Actions = []Action{
			{Kind: ActionSay, Text: "Hello! I am Mm Freefall. Tell me what to open, type, or scroll."},
		}
	default:
		p.Actions = []Action{
			{Kind: ActionSay, Text: "Demo mode: I heard your request, but no model is connected yet, so here is a dry-run placeholder instead of real steps."},
			{Kind: ActionWait, Ms: 300},
		}
	}
	p.annotate(text)
	return p
}

// Planner turns a request into a plan. screen is an optional short
// description of what is on screen, supplied by the app when it has one.
type Planner interface {
	Plan(ctx context.Context, text, screen string) (Plan, error)
}

// PlannerFor builds the planner for a resolved config.
func PlannerFor(cfg Config) Planner {
	if cfg.Provider == ProviderDemo {
		return demoPlanner{}
	}
	return &openAIPlanner{cfg: cfg, client: &http.Client{Timeout: 45 * time.Second}}
}

type demoPlanner struct{}

func (demoPlanner) Plan(_ context.Context, text, _ string) (Plan, error) {
	return DemoPlan(text), nil
}

// openAIPlanner speaks the OpenAI chat-completions shape, which also
// covers OpenRouter and Ollama's compatible endpoint. One client, three
// providers; only the base URL, model, and key differ.
type openAIPlanner struct {
	cfg    Config
	client *http.Client
}

type chatMessage struct {
	Role    string `json:"role"`
	Content string `json:"content"`
}

type chatRequest struct {
	Model       string        `json:"model"`
	Messages    []chatMessage `json:"messages"`
	Temperature float64       `json:"temperature"`
}

type chatResponse struct {
	Choices []struct {
		Message chatMessage `json:"message"`
	} `json:"choices"`
	Error *struct {
		Message string `json:"message"`
	} `json:"error"`
}

func (p *openAIPlanner) Plan(ctx context.Context, text, screen string) (Plan, error) {
	if p.cfg.Provider == ProviderOpenAICompatible && p.cfg.APIKey == "" {
		return Plan{}, fmt.Errorf("no API key found: set MM_FREEFALL_API_KEY, OPENAI_API_KEY, or OPENROUTER_API_KEY in the environment, or use --provider demo or ollama")
	}
	user := "Request: " + text
	if strings.TrimSpace(screen) != "" {
		user += "\nScreen description: " + truncate(screen, 4000)
	}
	body, err := json.Marshal(chatRequest{
		Model: p.cfg.Model,
		Messages: []chatMessage{
			{Role: "system", Content: systemPrompt},
			{Role: "user", Content: user},
		},
		Temperature: 0.2,
	})
	if err != nil {
		return Plan{}, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost,
		p.cfg.BaseURL+"/chat/completions", bytes.NewReader(body))
	if err != nil {
		return Plan{}, err
	}
	req.Header.Set("Content-Type", "application/json")
	if p.cfg.APIKey != "" {
		req.Header.Set("Authorization", "Bearer "+p.cfg.APIKey)
	}
	resp, err := p.client.Do(req)
	if err != nil {
		// The error from net/http names the URL, never the key.
		return Plan{}, fmt.Errorf("planner request failed: %w", err)
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return Plan{}, err
	}
	if resp.StatusCode != http.StatusOK {
		return Plan{}, fmt.Errorf("planner returned %s: %s",
			resp.Status, truncate(strings.TrimSpace(string(raw)), 200))
	}
	var decoded chatResponse
	if err := json.Unmarshal(raw, &decoded); err != nil {
		return Plan{}, fmt.Errorf("planner reply was not valid JSON: %w", err)
	}
	if decoded.Error != nil && decoded.Error.Message != "" {
		return Plan{}, fmt.Errorf("planner error: %s", truncate(decoded.Error.Message, 200))
	}
	if len(decoded.Choices) == 0 {
		return Plan{}, fmt.Errorf("planner returned no choices")
	}
	plan := ParseCommandLines(decoded.Choices[0].Message.Content)
	plan.annotate(text)
	return plan, nil
}
