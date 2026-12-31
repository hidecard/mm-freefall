package brain

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// syntheticPNG builds a solid-colour PNG of the given size.
func syntheticPNG(t *testing.T, width, height int) []byte {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, width, height))
	for y := 0; y < height; y++ {
		for x := 0; x < width; x++ {
			img.Set(x, y, color.RGBA{R: uint8(x % 256), G: uint8(y % 256), B: 128, A: 255})
		}
	}
	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func screenTestServer(t *testing.T, capturer ScreenCapturer) *httptest.Server {
	t.Helper()
	cfg, err := ResolveConfig(Config{Provider: ProviderDemo},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	server := NewServer(cfg)
	server.Capturer = capturer
	srv := httptest.NewServer(server.Handler())
	t.Cleanup(srv.Close)
	return srv
}

func TestScreenRefusedWithoutConsent(t *testing.T) {
	called := false
	srv := screenTestServer(t, func(context.Context) ([]byte, error) {
		called = true
		return syntheticPNG(t, 100, 50), nil
	})
	for _, body := range []string{
		`{}`,
		`{"consent":false}`,
		`{"mode":"drive","consent":false}`,
	} {
		status, resp := postJSON(t, srv.URL+"/v1/screen", body)
		if status != http.StatusBadRequest {
			t.Errorf("%s: status=%d, want 400 (%+v)", body, status, resp)
		}
		if msg, _ := resp["error"].(string); !strings.Contains(msg, "consent") {
			t.Errorf("%s: error should name consent, got %q", body, msg)
		}
	}
	if called {
		t.Error("capturer must never run without consent")
	}
	// A bad mode is refused even with consent.
	status, _ := postJSON(t, srv.URL+"/v1/screen", `{"mode":"yolo","consent":true}`)
	if status != http.StatusBadRequest {
		t.Errorf("bad mode status=%d, want 400", status)
	}
}

func TestScreenHandlerDownscales(t *testing.T) {
	srv := screenTestServer(t, func(context.Context) ([]byte, error) {
		return syntheticPNG(t, 2560, 1440), nil
	})
	// Consent works in dry-run too: the image is for planning.
	status, resp := postJSON(t, srv.URL+"/v1/screen", `{"mode":"dry-run","consent":true}`)
	if status != http.StatusOK {
		t.Fatalf("screen status=%d: %+v", status, resp)
	}
	if resp["width"].(float64) != 1280 || resp["height"].(float64) != 720 {
		t.Errorf("downscaled size = %vx%v, want 1280x720", resp["width"], resp["height"])
	}
	if resp["format"] != "png" {
		t.Errorf("format=%v, want png", resp["format"])
	}
	if _, err := time.Parse(time.RFC3339, resp["captured_at"].(string)); err != nil {
		t.Errorf("captured_at not RFC3339: %v", err)
	}
	data, err := base64.StdEncoding.DecodeString(resp["png_base64"].(string))
	if err != nil {
		t.Fatalf("png_base64 did not decode: %v", err)
	}
	cfg, err := png.DecodeConfig(bytes.NewReader(data))
	if err != nil || cfg.Width != 1280 || cfg.Height != 720 {
		t.Errorf("returned PNG is %dx%d (err %v), want 1280x720", cfg.Width, cfg.Height, err)
	}
}

func TestScreenHandlerUndecodableAndError(t *testing.T) {
	srv := screenTestServer(t, func(context.Context) ([]byte, error) {
		return []byte("not a png"), nil
	})
	status, resp := postJSON(t, srv.URL+"/v1/screen", `{"consent":true}`)
	if status != http.StatusOK {
		t.Fatalf("undecodable status=%d: %+v", status, resp)
	}
	notes, _ := resp["notes"].([]any)
	if len(notes) != 1 || !strings.Contains(notes[0].(string), "could not be decoded") {
		t.Errorf("undecodable capture should carry a note, got %+v", resp["notes"])
	}

	srv2 := screenTestServer(t, func(context.Context) ([]byte, error) {
		return nil, fmt.Errorf("%w: no screen capturer for testos yet", errScreenUnsupported)
	})
	status, resp = postJSON(t, srv2.URL+"/v1/screen", `{"consent":true}`)
	if status != http.StatusNotImplemented {
		t.Errorf("unsupported status=%d, want 501 (%+v)", status, resp)
	}
}

func TestDownscalePNGMath(t *testing.T) {
	cases := []struct{ w, h, wantW, wantH int }{
		{2560, 1440, 1280, 720},
		{1920, 1080, 1280, 720},
		{2000, 3000, 1280, 1920},
		{1280, 800, 1280, 800},
		{800, 600, 800, 600},
	}
	for _, tc := range cases {
		raw := syntheticPNG(t, tc.w, tc.h)
		out, w, h, origW, origH, note := downscalePNG(raw, MaxScreenWidth)
		if origW != tc.w || origH != tc.h {
			t.Errorf("%dx%d original reported %dx%d", tc.w, tc.h, origW, origH)
		}
		if w != tc.wantW || h != tc.wantH {
			t.Errorf("%dx%d -> %dx%d, want %dx%d", tc.w, tc.h, w, h, tc.wantW, tc.wantH)
		}
		if note != "" {
			t.Errorf("%dx%d: unexpected note %q", tc.w, tc.h, note)
		}
		if tc.w <= MaxScreenWidth && !bytes.Equal(out, raw) {
			t.Errorf("%dx%d: narrow image should be returned unchanged", tc.w, tc.h)
		}
		cfg, err := png.DecodeConfig(bytes.NewReader(out))
		if err != nil || cfg.Width != tc.wantW || cfg.Height != tc.wantH {
			t.Errorf("%dx%d: encoded PNG is %dx%d (err %v)", tc.w, tc.h, cfg.Width, cfg.Height, err)
		}
	}
	if gotW, gotH := scaledSize(4000, 10, 1280); gotW != 1280 || gotH != 3 {
		t.Errorf("scaledSize(4000,10)=%dx%d, want 1280x3", gotW, gotH)
	}
}

// The doctor report must carry screen/whisper status without ever
// capturing or sending audio.
func TestDoctorScreenAndWhisperFields(t *testing.T) {
	cfg, err := ResolveConfig(Config{Provider: ProviderDemo},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	if cfg.WhisperURL != DefaultWhisperURL {
		t.Errorf("default whisper URL = %q", cfg.WhisperURL)
	}
	cfg.WhisperURL = "http://example.com/v1/audio/transcriptions"
	report := Doctor(cfg, NewExecutor())
	if report.Version != Version || report.ScreenHint == "" {
		t.Errorf("doctor screen fields: %+v", report)
	}
	if report.WhisperReachable {
		t.Error("non-loopback whisper URL must never be dialled or reported reachable")
	}
	if !strings.Contains(report.WhisperHint, "loopback") {
		t.Errorf("whisper hint should explain loopback refusal: %q", report.WhisperHint)
	}
	raw, _ := json.Marshal(report)
	for _, field := range []string{"screen_capture_available", "screen_capture_hint", "whisper_url", "whisper_reachable", "whisper_hint"} {
		if !strings.Contains(string(raw), field) {
			t.Errorf("doctor JSON missing %s", field)
		}
	}

	// A listening loopback server is reported reachable (dial only).
	whisper := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		t.Error("doctor must not send an HTTP request to whisper")
	}))
	defer whisper.Close()
	cfg.WhisperURL = whisper.URL + "/v1/audio/transcriptions"
	if report := Doctor(cfg, NewExecutor()); !report.WhisperReachable {
		t.Errorf("listening loopback whisper should be reachable: %+v", report)
	}
}
