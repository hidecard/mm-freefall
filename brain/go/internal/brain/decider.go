package brain

import (
	"fmt"
	"strings"
)

// The decider answers small bounded questions quickly and offline, so
// the app never waits on a model for a yes/no it can judge itself:
//
//	for_me  - was that speech meant for Mm Freefall?
//	done    - does this text say the task finished?
//	risky   - would this action or request need confirmation?
//	stale   - is the screen description too old to trust?
//
// The heuristic answer is always the default. A caller may opt in to
// a structured model decision with use_model (see decide_model.go);
// any model failure falls back to the heuristic, and the safety
// floor in that file means a model can never talk the brain out of
// treating a secret or a high-risk step as risky.

// DecideRequest is one bounded question. The classic shape names a
// question; the phase-3 shape may instead give just an action and
// context, in which case the verdict classifies the situation.
type DecideRequest struct {
	Question string  `json:"question,omitempty"` // for_me | done | risky | stale
	Text     string  `json:"text,omitempty"`
	Action   *Action `json:"action,omitempty"`
	// Context is surrounding detail for the decision (what the
	// person asked, what is on screen). It is treated as untrusted
	// data everywhere, including in the model prompt.
	Context string `json:"context,omitempty"`
	// UseModel opts in to the structured model decision. It only
	// takes effect when a model provider is configured; otherwise
	// the heuristic answers and the note says why.
	UseModel bool `json:"use_model,omitempty"`
	// Provider may override the server provider for the model
	// decision, like /v1/plan.
	Provider Provider `json:"provider,omitempty"`
	// AgeMs is how old the screen description is, for "stale".
	// A pointer so "not provided" is distinguishable from zero.
	AgeMs *int `json:"age_ms,omitempty"`
}

// DecideResponse is the typed answer.
type DecideResponse struct {
	Question string `json:"question"`
	Answer   bool   `json:"answer"`
	// Verdict is the classification behind the answer: one of
	// for_me, done, risky, stale. In question mode with a heuristic
	// answer it names the question judged and Answer carries the
	// yes/no; with a model answer (or no question asked) it is the
	// classification itself and Answer says whether it matches the
	// question.
	Verdict    string  `json:"verdict"`
	Confidence float64 `json:"confidence"` // 0..1, heuristic honesty, not a promise
	Reason     string  `json:"reason"`
	// DecisionSource is heuristic or model: who actually decided.
	DecisionSource string `json:"decision_source"`
	// Note explains a fallback or a safety-floor override, when
	// one happened.
	Note string `json:"note,omitempty"`
	// DecideMs and TimingMs are the server-side time for this
	// decision (the same value under both names).
	DecideMs float64 `json:"decide_ms"`
	TimingMs float64 `json:"timing_ms"`
}

// staleAfterMs is how long a screen description stays trustworthy.
const staleAfterMs = 5000

var wakeWords = []string{
	"freefall", "mm freefall", "ဖရီးဖော", "ဖရီးဖောလ်",
}

var commandStarts = []string{
	"open ", "click", "scroll", "type ", "press ", "search for ",
	"zoom", "go back", "next tab",
	"ဖွင့်", "နှိပ်", "အောက်ဆင်း", "အပေါ်တက်", "ရိုက်ထည့်",
}

var doneWords = []string{
	"done", "finished", "complete", "completed", "success",
	"ပြီးပြီ", "ပြီးသွားပြီ", "ရပြီ",
}

var notDoneWords = []string{
	"error", "failed", "not yet", "still loading", "waiting",
	"အမှား", "မပြီးသေး",
}

// effectiveText is the text the heuristics judge: the explicit text
// when given, otherwise the context. When both are given they are
// judged together, because "send it" in either one matters.
func (req DecideRequest) effectiveText() string {
	text := strings.TrimSpace(req.Text)
	context := strings.TrimSpace(req.Context)
	switch {
	case text == "":
		return context
	case context == "":
		return text
	default:
		return text + "\n" + context
	}
}

func heuristicAnswer(question string, answer bool, confidence float64, reason string) DecideResponse {
	return DecideResponse{
		Question:       question,
		Answer:         answer,
		Verdict:        question,
		Confidence:     confidence,
		Reason:         reason,
		DecisionSource: "heuristic",
	}
}

// classifyVerdict picks the single best classification for a
// request with no named question. Risk wins over everything, then
// staleness, then finished, then meant-for-me.
func classifyVerdict(req DecideRequest) (verdict string, confidence float64, reason string) {
	text := req.effectiveText()
	lower := strings.ToLower(text)
	if req.Action != nil {
		switch Classify(*req.Action, text) {
		case RiskBlocked:
			return "risky", 0.99, "blocked: secrets are never typed by the brain"
		case RiskHigh:
			return "risky", 0.9, "high-risk step: needs explicit confirmation"
		case RiskMedium:
			return "risky", 0.6, "medium-risk step: worth a human look"
		}
	}
	if _, hit := containsAny(text, secretWords); hit {
		return "risky", 0.95, "request mentions a secret"
	}
	if word, hit := containsAny(text, riskyWords); hit {
		return "risky", 0.85, "request mentions a side-effect step (" + word + ")"
	}
	if req.AgeMs != nil && *req.AgeMs > staleAfterMs {
		return "stale", 0.9,
			fmt.Sprintf("screen description is %dms old (limit %dms)", *req.AgeMs, staleAfterMs)
	}
	if _, hit := containsAny(lower, notDoneWords); !hit {
		if word, hit := containsAny(lower, doneWords); hit {
			return "done", 0.85, "text says it finished (" + word + ")"
		}
	}
	if word, hit := containsAny(lower, wakeWords); hit {
		return "for_me", 0.95, "heard the wake name (" + word + ")"
	}
	for _, start := range commandStarts {
		if strings.HasPrefix(lower, start) {
			return "for_me", 0.8, "starts like a command"
		}
	}
	return "for_me", 0.5, "no stronger signal; treating it as a request for the brain"
}

// Decide answers one bounded question with offline heuristics.
func Decide(req DecideRequest) (DecideResponse, error) {
	if len(req.Text) > 4000 || len(req.Context) > 4000 {
		return DecideResponse{}, fmt.Errorf("text and context must each be under 4000 characters")
	}
	if req.Action != nil {
		if err := req.Action.Validate(); err != nil {
			return DecideResponse{}, fmt.Errorf("action: %v", err)
		}
	}
	question := strings.TrimSpace(req.Question)
	if question == "" {
		// Action+context shape: classify the situation. The
		// verdict becomes the question and the answer is that the
		// verdict applies.
		if req.Action == nil && req.effectiveText() == "" && req.AgeMs == nil {
			return DecideResponse{}, fmt.Errorf(
				"question is required (for_me, done, risky, or stale), or provide an action and context to classify")
		}
		verdict, confidence, reason := classifyVerdict(req)
		resp := heuristicAnswer(verdict, true, confidence, reason)
		return resp, nil
	}
	text := req.effectiveText()
	lower := strings.ToLower(text)
	switch question {
	case "for_me":
		if word, hit := containsAny(lower, wakeWords); hit {
			return heuristicAnswer(question, true, 0.95,
				"heard the wake name ("+word+")"), nil
		}
		for _, start := range commandStarts {
			if strings.HasPrefix(lower, start) {
				return heuristicAnswer(question, true, 0.8,
					"starts like a command"), nil
			}
		}
		return heuristicAnswer(question, false, 0.6,
			"no wake name and no command shape; probably conversation"), nil
	case "done":
		if word, hit := containsAny(lower, notDoneWords); hit {
			return heuristicAnswer(question, false, 0.85,
				"text mentions a problem or waiting ("+word+")"), nil
		}
		if word, hit := containsAny(lower, doneWords); hit {
			return heuristicAnswer(question, true, 0.85,
				"text says it finished ("+word+")"), nil
		}
		return heuristicAnswer(question, false, 0.5,
			"nothing in the text says the task finished"), nil
	case "risky":
		if req.Action != nil {
			risk := Classify(*req.Action, text)
			switch risk {
			case RiskBlocked:
				return heuristicAnswer(question, true, 0.99,
					"blocked: secrets are never typed by the brain"), nil
			case RiskHigh:
				return heuristicAnswer(question, true, 0.9,
					"high-risk step: needs explicit confirmation"), nil
			case RiskMedium:
				return heuristicAnswer(question, true, 0.6,
					"medium-risk step: worth a human look"), nil
			default:
				return heuristicAnswer(question, false, 0.85,
					"low-risk step"), nil
			}
		}
		if _, hit := containsAny(text, secretWords); hit {
			return heuristicAnswer(question, true, 0.95,
				"request mentions a secret"), nil
		}
		if word, hit := containsAny(text, riskyWords); hit {
			return heuristicAnswer(question, true, 0.85,
				"request mentions a side-effect step ("+word+")"), nil
		}
		return heuristicAnswer(question, false, 0.7,
			"no risky words in the request"), nil
	case "stale":
		if req.AgeMs == nil {
			return heuristicAnswer(question, true, 0.6,
				"no screen timestamp provided, so treat it as stale"), nil
		}
		if *req.AgeMs > staleAfterMs {
			return heuristicAnswer(question, true, 0.9,
				fmt.Sprintf("screen description is %dms old (limit %dms)", *req.AgeMs, staleAfterMs)), nil
		}
		return heuristicAnswer(question, false, 0.9,
			fmt.Sprintf("screen description is %dms old, still fresh", *req.AgeMs)), nil
	default:
		return DecideResponse{}, fmt.Errorf("unknown question %q (want for_me, done, risky, or stale)", req.Question)
	}
}
