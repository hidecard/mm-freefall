package brain

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestVisionPlannerSendsImagePart(t *testing.T) {
	var rawBody []byte
	var gotAuth string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAuth = r.Header.Get("Authorization")
		rawBody, _ = readAllBody(r)
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"choices":[{"message":{"role":"assistant","content":"CLICK 100 200\nSAY done"}}]}`))
	}))
	defer srv.Close()

	cfg, err := ResolveConfig(Config{
		Provider: ProviderOpenAICompatible,
		BaseURL:  srv.URL,
		Model:    "vision-test-model",
	}, func(name string) string {
		if name == "OPENAI_API_KEY" {
			return "<redacted>"
		}
		return ""
	})
	if err != nil {
		t.Fatal(err)
	}
	img := base64.StdEncoding.EncodeToString(syntheticPNG(t, 1280, 720))
	plan, err := PlannerFor(cfg).Plan(context.Background(), PlannerInput{Text: "click the blue button", ScreenPNGBase64: img})
	if err != nil {
		t.Fatal(err)
	}
	if len(plan.Actions) != 2 || plan.Actions[0].X != 100 {
		t.Errorf("vision plan: %+v", plan)
	}
	// Payload shape: user content is parts, one text + one image_url
	// data URI; the key travels in the header only, never the body.
	var decoded struct {
		Messages []struct {
			Role    string          `json:"role"`
			Content json.RawMessage `json:"content"`
		} `json:"messages"`
	}
	if err := json.Unmarshal(rawBody, &decoded); err != nil {
		t.Fatal(err)
	}
	var parts []struct {
		Type     string `json:"type"`
		Text     string `json:"text"`
		ImageURL *struct {
			URL string `json:"url"`
		} `json:"image_url"`
	}
	if err := json.Unmarshal(decoded.Messages[1].Content, &parts); err != nil {
		t.Fatalf("user content is not content parts: %v", err)
	}
	if len(parts) != 2 || parts[0].Type != "text" || parts[1].Type != "image_url" {
		t.Fatalf("content parts: %+v", parts)
	}
	if !strings.HasPrefix(parts[1].ImageURL.URL, "data:image/png;base64,") ||
		!strings.Contains(parts[1].ImageURL.URL, img) {
		t.Error("image_url part should carry the PNG as a data URI")
	}
	if !strings.Contains(parts[0].Text, "1280x720") {
		t.Errorf("text part should state the image size for coordinates: %q", parts[0].Text)
	}
	if strings.Contains(string(rawBody), "sk-test-secret") {
		t.Error("API key leaked into the request body")
	}
	if gotAuth != "Bearer <redacted>" {
		t.Error("auth header not sent as expected")
	}
	planRaw, _ := json.Marshal(plan)
	if strings.Contains(string(planRaw), "sk-test-secret") || strings.Contains(string(planRaw), img) {
		t.Error("plan must not echo the key or the screenshot")
	}
	noted := false
	for _, note := range plan.Notes {
		if strings.Contains(note, "screen image was sent") {
			noted = true
		}
	}
	if !noted {
		t.Errorf("plan should note the image was sent to the provider: %v", plan.Notes)
	}
}

func TestPlannerWithoutImageKeepsPlainContent(t *testing.T) {
	var rawBody []byte
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		rawBody, _ = readAllBody(r)
		_, _ = w.Write([]byte(`{"choices":[{"message":{"role":"assistant","content":"SAY hi"}}]}`))
	}))
	defer srv.Close()
	cfg, err := ResolveConfig(Config{
		Provider: ProviderOllama, BaseURL: srv.URL, Model: "llava",
	}, func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	if _, err := PlannerFor(cfg).Plan(context.Background(), PlannerInput{Text: "hello there friend"}); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(rawBody), "image_url") {
		t.Error("no image part may be sent when no screenshot was attached")
	}
}

func TestPlanImageIgnoredByInstantAndDemo(t *testing.T) {
	srv := testServer(t) // demo provider
	img := base64.StdEncoding.EncodeToString(syntheticPNG(t, 64, 64))

	// Instant command + image: noted as unused.
	status, body := postJSON(t, srv.URL+"/v1/plan",
		`{"text":"scroll down","screen_png_base64":"`+img+`"}`)
	if status != http.StatusOK || body["source"] != "instant" {
		t.Fatalf("instant+image: %d %+v", status, body)
	}
	if !notesContain(body, "screen image was not used") {
		t.Errorf("instant plan should note the image was unused: %+v", body["notes"])
	}

	// Demo planner + image: noted as unused.
	status, body = postJSON(t, srv.URL+"/v1/plan",
		`{"text":"organise my downloads folder","screen_png_base64":"`+img+`"}`)
	if status != http.StatusOK || body["source"] != "demo" {
		t.Fatalf("demo+image: %d %+v", status, body)
	}
	if !notesContain(body, "screen image was not used") {
		t.Errorf("demo plan should note the image was unused: %+v", body["notes"])
	}
}

func TestPlanImageValidation(t *testing.T) {
	srv := testServer(t)
	notPNG := base64.StdEncoding.EncodeToString([]byte("hello"))
	oversized := base64.StdEncoding.EncodeToString(make([]byte, MaxScreenImageBytes+1))
	for _, tc := range []struct {
		img  string
		want int
	}{
		{"!!!not-base64!!!", http.StatusBadRequest},
		{notPNG, http.StatusBadRequest},
		{oversized, http.StatusRequestEntityTooLarge},
	} {
		status, body := postJSON(t, srv.URL+"/v1/plan",
			`{"text":"scroll down","screen_png_base64":"`+tc.img+`"}`)
		if status != tc.want {
			t.Errorf("image validation status=%d, want %d (%+v)", status, tc.want, body)
		}
		if msg, _ := body["error"].(string); len(tc.img) >= 20 && strings.Contains(msg, tc.img[:20]) {
			t.Error("validation error must never echo image data")
		}
	}
}

func notesContain(body map[string]any, needle string) bool {
	notes, _ := body["notes"].([]any)
	for _, n := range notes {
		if s, ok := n.(string); ok && strings.Contains(s, needle) {
			return true
		}
	}
	return false
}

func readAllBody(r *http.Request) ([]byte, error) {
	defer r.Body.Close()
	return io.ReadAll(r.Body)
}
