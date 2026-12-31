package brain

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"image"
	"image/color"
	"image/png"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// solidPNG builds a uniform PNG; two different fills differ in
// every signature cell, the same fill in none.
func solidPNG(t *testing.T, width, height int, fill uint8) string {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, width, height))
	for y := 0; y < height; y++ {
		for x := 0; x < width; x++ {
			img.Set(x, y, color.RGBA{R: fill, G: fill, B: fill, A: 255})
		}
	}
	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		t.Fatal(err)
	}
	return base64.StdEncoding.EncodeToString(buf.Bytes())
}

func TestScreenResponseOriginalSizeAndFactor(t *testing.T) {
	srv := screenTestServer(t, func(context.Context) ([]byte, error) {
		return syntheticPNG(t, 2560, 1440), nil
	})
	status, resp := postJSON(t, srv.URL+"/v1/screen", `{"consent":true}`)
	if status != http.StatusOK {
		t.Fatalf("screen status=%d: %+v", status, resp)
	}
	if resp["width"].(float64) != 1280 || resp["height"].(float64) != 720 ||
		resp["original_width"].(float64) != 2560 || resp["original_height"].(float64) != 1440 {
		t.Errorf("sizes: %+v, want 1280x720 from 2560x1440", resp)
	}
	if resp["downscale_factor"].(float64) != 0.5 {
		t.Errorf("downscale_factor=%v, want 0.5", resp["downscale_factor"])
	}

	// Narrow capture: unchanged, factor exactly 1.
	srv2 := screenTestServer(t, func(context.Context) ([]byte, error) {
		return syntheticPNG(t, 800, 600), nil
	})
	_, resp = postJSON(t, srv2.URL+"/v1/screen", `{"consent":true}`)
	if resp["original_width"].(float64) != 800 || resp["downscale_factor"].(float64) != 1.0 {
		t.Errorf("unchanged capture: %+v, want original 800 factor 1", resp)
	}

	// Undecodable capture: sizes unknown, factor 0, note explains.
	srv3 := screenTestServer(t, func(context.Context) ([]byte, error) {
		return []byte("not a png"), nil
	})
	_, resp = postJSON(t, srv3.URL+"/v1/screen", `{"consent":true}`)
	if resp["original_width"].(float64) != 0 || resp["downscale_factor"].(float64) != 0 {
		t.Errorf("undecodable capture: %+v, want original 0 factor 0", resp)
	}
}

func TestScreenPrivateModeBlocksCapture(t *testing.T) {
	called := false
	srv := screenTestServer(t, func(context.Context) ([]byte, error) {
		called = true
		return syntheticPNG(t, 100, 50), nil
	})
	status, resp := postJSON(t, srv.URL+"/v1/screen",
		`{"consent":true,"private_mode":true}`)
	if status != http.StatusForbidden {
		t.Errorf("private screen status=%d, want 403 (%+v)", status, resp)
	}
	if msg, _ := resp["error"].(string); !strings.Contains(msg, "private_mode") {
		t.Errorf("error should name private_mode, got %q", msg)
	}
	if called {
		t.Error("capturer must never run in private_mode")
	}
}

func TestStreamSessionLifecycleAndChangeGate(t *testing.T) {
	srv := testServer(t)
	dark := solidPNG(t, 320, 180, 40)
	bright := solidPNG(t, 320, 180, 220)

	// Status before start: inactive, not an error.
	status, resp := postJSON(t, srv.URL+"/v1/stream/session/status", `{}`)
	if status != http.StatusOK || resp["active"] != false {
		t.Fatalf("status before start: %d %+v", status, resp)
	}
	// Frame before start: conflict.
	status, _ = postJSON(t, srv.URL+"/v1/stream/session/frame",
		`{"frame_png_base64":"`+dark+`"}`)
	if status != http.StatusConflict {
		t.Errorf("frame without session status=%d, want 409", status)
	}
	// Start without consent: refused.
	status, resp = postJSON(t, srv.URL+"/v1/stream/session/start", `{}`)
	if status != http.StatusBadRequest || !strings.Contains(resp["error"].(string), "consent") {
		t.Errorf("start without consent: %d %+v", status, resp)
	}
	// Start in private_mode: refused even with consent.
	status, resp = postJSON(t, srv.URL+"/v1/stream/session/start",
		`{"consent":true,"private_mode":true}`)
	if status != http.StatusForbidden {
		t.Errorf("private start: %d %+v, want 403", status, resp)
	}
	// Real start, zero min interval so the gate is purely change.
	status, resp = postJSON(t, srv.URL+"/v1/stream/session",
		`{"action":"start","consent":true,"min_interval_ms":0,"excluded_apps":["Banking"," banking "]}`)
	if status != http.StatusOK || resp["active"] != true || resp["session_id"] == "" {
		t.Fatalf("start: %d %+v", status, resp)
	}
	if apps := resp["excluded_apps"].([]any); len(apps) != 1 || apps[0] != "Banking" {
		t.Errorf("excluded apps should de-duplicate: %+v", apps)
	}
	sessionID := resp["session_id"].(string)
	// Second start while active: conflict.
	status, _ = postJSON(t, srv.URL+"/v1/stream/session/start", `{"consent":true}`)
	if status != http.StatusConflict {
		t.Errorf("second start status=%d, want 409", status)
	}

	frame := func(body string) (int, map[string]any) {
		return postJSON(t, srv.URL+"/v1/stream/session/frame", body)
	}
	// First frame always changed.
	status, resp = frame(`{"session_id":"` + sessionID + `","frame_png_base64":"` + dark + `"}`)
	if status != http.StatusOK || resp["changed"] != true || resp["decision"] != "changed" {
		t.Fatalf("first frame: %d %+v", status, resp)
	}
	if resp["frames_received"].(float64) != 1 || resp["frames_changed"].(float64) != 1 {
		t.Errorf("counters after first frame: %+v", resp)
	}
	// Identical frame unchanged.
	_, resp = frame(`{"frame_png_base64":"` + dark + `"}`)
	if resp["changed"] != false || resp["decision"] != "unchanged" ||
		resp["changed_ratio"].(float64) != 0 {
		t.Errorf("identical frame: %+v", resp)
	}
	// Excluded current app: blocked before decoding (the frame
	// bytes here are not even a PNG), signature untouched.
	_, resp = frame(`{"current_app":"banking","frame_png_base64":"!!!not-base64!!!"}`)
	if resp["changed"] != false || resp["decision"] != "blocked_excluded_app" ||
		resp["frames_blocked"].(float64) != 1 {
		t.Errorf("excluded frame: %+v", resp)
	}
	// Private mode frame: blocked the same way.
	_, resp = frame(`{"private_mode":true,"frame_png_base64":"` + bright + `"}`)
	if resp["changed"] != false || resp["decision"] != "blocked_private_mode" ||
		resp["frames_blocked"].(float64) != 2 {
		t.Errorf("private frame: %+v", resp)
	}
	// The bright frame now really counts as changed, proving the
	// blocked submissions never updated the signature.
	_, resp = frame(`{"frame_png_base64":"` + bright + `"}`)
	if resp["changed"] != true || resp["changed_ratio"].(float64) != 1 {
		t.Errorf("bright frame after blocks: %+v", resp)
	}
	if resp["frames_received"].(float64) != 5 || resp["frames_changed"].(float64) != 2 ||
		resp["frames_skipped"].(float64) != 1 || resp["frames_blocked"].(float64) != 2 {
		t.Errorf("counter invariant received=changed+skipped+blocked broken: %+v", resp)
	}
	// Status never carries frame bytes.
	_, resp = postJSON(t, srv.URL+"/v1/stream/session", `{"action":"status"}`)
	raw, _ := json.Marshal(resp)
	if strings.Contains(string(raw), dark[:40]) || strings.Contains(string(raw), "frame_png") {
		t.Error("status must never contain frame data")
	}
	// Wrong session id: conflict, not counted.
	status, _ = frame(`{"session_id":"nope","frame_png_base64":"` + dark + `"}`)
	if status != http.StatusConflict {
		t.Errorf("wrong session frame status=%d, want 409", status)
	}
	// Invalid frame: 400, not counted.
	status, _ = frame(`{"frame_png_base64":"` +
		base64.StdEncoding.EncodeToString([]byte("hello")) + `"}`)
	if status != http.StatusBadRequest {
		t.Errorf("invalid frame status=%d, want 400", status)
	}
	_, resp = postJSON(t, srv.URL+"/v1/stream/session/status", `{}`)
	if resp["frames_received"].(float64) != 5 {
		t.Errorf("rejected frames must not be counted: %+v", resp)
	}
	// Stop returns the final counters, then status is empty and
	// a new session's first frame is changed again.
	_, resp = postJSON(t, srv.URL+"/v1/stream/session/stop", `{}`)
	if resp["active"] != false || resp["frames_received"].(float64) != 5 {
		t.Errorf("stop summary: %+v", resp)
	}
	_, resp = postJSON(t, srv.URL+"/v1/stream/session/status", `{}`)
	if resp["active"] != false || resp["frames_received"].(float64) != 0 {
		t.Errorf("status after stop: %+v", resp)
	}
	_, resp = postJSON(t, srv.URL+"/v1/stream/session/start",
		`{"consent":true,"min_interval_ms":0}`)
	if resp["active"] != true {
		t.Fatalf("restart: %+v", resp)
	}
	_, resp = frame(`{"frame_png_base64":"` + bright + `"}`)
	if resp["changed"] != true || resp["decision"] != "changed" {
		t.Errorf("first frame of new session must be changed (signature was deleted): %+v", resp)
	}
	// Unknown action on the unified endpoint: 400.
	status, _ = postJSON(t, srv.URL+"/v1/stream/session", `{"action":"yolo"}`)
	if status != http.StatusBadRequest {
		t.Errorf("unknown action status=%d, want 400", status)
	}
}

func TestStreamTooSoonAndValidation(t *testing.T) {
	srv := testServer(t)
	dark := solidPNG(t, 320, 180, 40)
	bright := solidPNG(t, 320, 180, 220)

	// Exclusion caps and min-interval bounds are validated.
	status, _ := postJSON(t, srv.URL+"/v1/stream/session/start",
		`{"consent":true,"min_interval_ms":-1}`)
	if status != http.StatusBadRequest {
		t.Errorf("negative min_interval status=%d, want 400", status)
	}
	many := make([]string, MaxExcludedApps+1)
	for i := range many {
		many[i] = "app"
	}
	body, _ := json.Marshal(map[string]any{"consent": true, "excluded_apps": many})
	status, _ = postJSON(t, srv.URL+"/v1/stream/session/start", string(body))
	if status != http.StatusBadRequest {
		t.Errorf("too many excluded apps status=%d, want 400", status)
	}

	// Default 750ms interval: an immediate real change is too soon
	// and not lost — after stopping/restarting is not needed; the
	// same frame compared with the last changed one still differs.
	_, resp := postJSON(t, srv.URL+"/v1/stream/session/start", `{"consent":true}`)
	if resp["min_interval_ms"].(float64) != DefaultStreamMinIntervalMs {
		t.Fatalf("default min interval: %+v", resp)
	}
	postJSON(t, srv.URL+"/v1/stream/session/frame", `{"frame_png_base64":"`+dark+`"}`)
	_, resp = postJSON(t, srv.URL+"/v1/stream/session/frame",
		`{"frame_png_base64":"`+bright+`"}`)
	if resp["changed"] != false || resp["decision"] != "too_soon" {
		t.Errorf("immediate change should be too_soon: %+v", resp)
	}
	if resp["frames_skipped"].(float64) != 1 {
		t.Errorf("too_soon counts as skipped: %+v", resp)
	}
}

func TestPlanPrivateAndExcludedBlockScreenUse(t *testing.T) {
	// A fake model provider proves the image never reaches it.
	var rawBody []byte
	provider := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		rawBody, _ = readAllBody(r)
		_, _ = w.Write([]byte(`{"choices":[{"message":{"role":"assistant","content":"SAY hi"}}]}`))
	}))
	defer provider.Close()
	cfg, err := ResolveConfig(Config{
		Provider: ProviderOpenAICompatible, BaseURL: provider.URL, Model: "vision-test",
	}, func(name string) string {
		if name == "OPENAI_API_KEY" {
			return "sk-test"
		}
		return ""
	})
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(NewServer(cfg).Handler())
	defer srv.Close()
	img := solidPNG(t, 64, 64, 200)

	for _, tc := range []struct {
		name string
		body string
		note string
	}{
		{"private", `{"text":"click the button","private_mode":true,"screen_png_base64":"` + img + `"}`,
			"private_mode is on"},
		{"excluded", `{"text":"click the button","excluded_apps":["Banking"],"current_app":"Banking","screen_png_base64":"` + img + `"}`,
			"excluded_apps is set"},
		{"excluded-no-current", `{"text":"click the button","excluded_apps":["Banking"],"screen":"a bank page"}`,
			"excluded_apps is set"},
	} {
		rawBody = nil
		status, resp := postJSON(t, srv.URL+"/v1/plan", tc.body)
		if status != http.StatusOK {
			t.Fatalf("%s plan: %d %+v", tc.name, status, resp)
		}
		if strings.Contains(string(rawBody), "image_url") || strings.Contains(string(rawBody), img) {
			t.Errorf("%s: screen image reached the provider despite the block", tc.name)
		}
		if strings.Contains(string(rawBody), "a bank page") {
			t.Errorf("%s: screen description reached the provider despite the block", tc.name)
		}
		if !notesContain(resp, "was not used") || !notesContain(resp, tc.note) {
			t.Errorf("%s: plan notes should explain the block: %+v", tc.name, resp["notes"])
		}
	}

	// Blocked screen data is dropped before validation: even a
	// malformed image plans fine from text alone, with the note.
	status, resp := postJSON(t, srv.URL+"/v1/plan",
		`{"text":"scroll down","private_mode":true,"screen_png_base64":"!!!not-base64!!!"}`)
	if status != http.StatusOK || !notesContain(resp, "was not used") {
		t.Errorf("private malformed image: %d %+v", status, resp)
	}
	// Flags without screen data still note the block in force.
	_, resp = postJSON(t, srv.URL+"/v1/plan",
		`{"text":"scroll down","excluded_apps":["Banking"]}`)
	if !notesContain(resp, "screen images are blocked") {
		t.Errorf("excluded without image should note the block: %+v", resp["notes"])
	}
	// Exclusion validation applies to plan requests too.
	status, _ = postJSON(t, srv.URL+"/v1/plan",
		`{"text":"scroll down","excluded_apps":["`+strings.Repeat("a", MaxExcludedAppChars+1)+`"]}`)
	if status != http.StatusBadRequest {
		t.Errorf("overlong excluded app status=%d, want 400", status)
	}
}

func TestNormalizeExcludedAppsAndMatch(t *testing.T) {
	out, err := normalizeExcludedApps([]string{" Banking ", "", "banking", "Mail"})
	if err != nil || len(out) != 2 || out[0] != "Banking" || out[1] != "Mail" {
		t.Errorf("normalize: %v %v", out, err)
	}
	if !excludedAppMatch(out, " BANKING ") {
		t.Error("exact case-insensitive match should block")
	}
	if excludedAppMatch(out, "Banking App") || excludedAppMatch(out, "") {
		t.Error("substring/empty current app must not match")
	}
	if notes := planScreenBlockNotes(false, nil, true); notes != nil {
		t.Errorf("no flags, no block notes: %v", notes)
	}
	if notes := planScreenBlockNotes(true, []string{"Banking"}, true); len(notes) != 2 {
		t.Errorf("both flags, two notes: %v", notes)
	}
	// Signature math: identical 0, opposite fills 1, resize 1.
	dark, _, _, err := frameSignature(mustDecode64(t, solidPNG(t, 320, 180, 40)))
	if err != nil {
		t.Fatal(err)
	}
	bright, _, _, _ := frameSignature(mustDecode64(t, solidPNG(t, 320, 180, 220)))
	if signatureChangedRatio(dark, 320, 180, dark, 320, 180) != 0 ||
		signatureChangedRatio(dark, 320, 180, bright, 320, 180) != 1 ||
		signatureChangedRatio(dark, 320, 180, bright, 640, 360) != 1 {
		t.Error("signature ratio math wrong")
	}
}

func mustDecode64(t *testing.T, s string) []byte {
	t.Helper()
	data, err := base64.StdEncoding.DecodeString(s)
	if err != nil {
		t.Fatal(err)
	}
	return data
}
