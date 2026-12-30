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

// DecideRequest is one bounded question.
type DecideRequest struct {
	Question string  `json:"question"` // for_me | done | risky | stale
	Text     string  `json:"text,omitempty"`
	Action   *Action `json:"action,omitempty"`
	// AgeMs is how old the screen description is, for "stale".
	// A pointer so "not provided" is distinguishable from zero.
	AgeMs *int `json:"age_ms,omitempty"`
}

// DecideResponse is the typed answer.
type DecideResponse struct {
	Question   string  `json:"question"`
	Answer     bool    `json:"answer"`
	Confidence float64 `json:"confidence"` // 0..1, heuristic honesty, not a promise
	Reason     string  `json:"reason"`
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

// Decide answers one bounded question with offline heuristics.
func Decide(req DecideRequest) (DecideResponse, error) {
	text := strings.TrimSpace(req.Text)
	lower := strings.ToLower(text)
	switch req.Question {
	case "for_me":
		if word, hit := containsAny(lower, wakeWords); hit {
			return DecideResponse{req.Question, true, 0.95,
				"heard the wake name (" + word + ")"}, nil
		}
		for _, start := range commandStarts {
			if strings.HasPrefix(lower, start) {
				return DecideResponse{req.Question, true, 0.8,
					"starts like a command"}, nil
			}
		}
		return DecideResponse{req.Question, false, 0.6,
			"no wake name and no command shape; probably conversation"}, nil
	case "done":
		if word, hit := containsAny(lower, notDoneWords); hit {
			return DecideResponse{req.Question, false, 0.85,
				"text mentions a problem or waiting (" + word + ")"}, nil
		}
		if word, hit := containsAny(lower, doneWords); hit {
			return DecideResponse{req.Question, true, 0.85,
				"text says it finished (" + word + ")"}, nil
		}
		return DecideResponse{req.Question, false, 0.5,
			"nothing in the text says the task finished"}, nil
	case "risky":
		if req.Action != nil {
			risk := Classify(*req.Action, text)
			switch risk {
			case RiskBlocked:
				return DecideResponse{req.Question, true, 0.99,
					"blocked: secrets are never typed by the brain"}, nil
			case RiskHigh:
				return DecideResponse{req.Question, true, 0.9,
					"high-risk step: needs explicit confirmation"}, nil
			case RiskMedium:
				return DecideResponse{req.Question, true, 0.6,
					"medium-risk step: worth a human look"}, nil
			default:
				return DecideResponse{req.Question, false, 0.85,
					"low-risk step"}, nil
			}
		}
		if _, hit := containsAny(text, secretWords); hit {
			return DecideResponse{req.Question, true, 0.95,
				"request mentions a secret"}, nil
		}
		if word, hit := containsAny(text, riskyWords); hit {
			return DecideResponse{req.Question, true, 0.85,
				"request mentions a side-effect step (" + word + ")"}, nil
		}
		return DecideResponse{req.Question, false, 0.7,
			"no risky words in the request"}, nil
	case "stale":
		if req.AgeMs == nil {
			return DecideResponse{req.Question, true, 0.6,
				"no screen timestamp provided, so treat it as stale"}, nil
		}
		if *req.AgeMs > staleAfterMs {
			return DecideResponse{req.Question, true, 0.9,
				fmt.Sprintf("screen description is %dms old (limit %dms)", *req.AgeMs, staleAfterMs)}, nil
		}
		return DecideResponse{req.Question, false, 0.9,
			fmt.Sprintf("screen description is %dms old, still fresh", *req.AgeMs)}, nil
	default:
		return DecideResponse{}, fmt.Errorf("unknown question %q (want for_me, done, risky, or stale)", req.Question)
	}
}
