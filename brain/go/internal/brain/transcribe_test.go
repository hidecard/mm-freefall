package brain

import (
	"encoding/base64"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func transcribeTestServer(t *testing.T, whisperURL string) *httptest.Server {
	t.Helper()
	cfg, err := ResolveConfig(Config{Provider: ProviderDemo},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	cfg.WhisperURL = whisperURL
	srv := httptest.NewServer(NewServer(cfg).Handler())
	t.Cleanup(srv.Close)
	return srv
}

func TestValidateWhisperURLLoopbackOnly(t *testing.T) {
	ok := []string{
		DefaultWhisperURL,
		"http://localhost:8178/v1/audio/transcriptions",
		"http://[::1]:8178/v1/audio/transcriptions",
		"http://127.0.0.1:9999/custom",
	}
	for _, raw := range ok {
		if err := ValidateWhisperURL(raw); err != nil {
			t.Errorf("%s should be allowed: %v", raw, err)
		}
	}
	refused := []string{
		"http://example.com:8178/v1/audio/transcriptions",
		"http://192.168.1.10:8178/v1/audio/transcriptions",
		"http://127.0.0.2:8178/v1/audio/transcriptions",
		"https://127.0.0.1:8178/v1/audio/transcriptions",
		"http://user:pass@127.0.0.1:8178/v1/audio/transcriptions",
		"not a url",
		"",
	}
	for _, raw := range refused {
		if err := ValidateWhisperURL(raw); err == nil {
			t.Errorf("%s should be refused", raw)
		}
	}
}

func TestTranscribeAgainstFakeWhisper(t *testing.T) {
	var gotPath, gotAuth, gotLanguage, gotModel string
	var gotAudio []byte
	whisper := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotPath = r.URL.Path
		gotAuth = r.Header.Get("Authorization")
		if err := r.ParseMultipartForm(1 << 20); err != nil {
			t.Errorf("multipart parse: %v", err)
		}
		gotLanguage = r.FormValue("language")
		gotModel = r.FormValue("model")
		file, _, err := r.FormFile("file")
		if err != nil {
			t.Errorf("file part: %v", err)
		} else {
			gotAudio, _ = io.ReadAll(file)
			_ = file.Close()
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"text":" မင်္ဂလာပါ ","language":"my"}`))
	}))
	defer whisper.Close()

	srv := transcribeTestServer(t, whisper.URL+"/v1/audio/transcriptions")
	audio := makeWAV(16000, 1, 16, 16000)
	body := `{"audio_base64":"` + base64.StdEncoding.EncodeToString(audio) + `","format":"wav","language":"my"}`
	status, resp := postJSON(t, srv.URL+"/v1/transcribe", body)
	if status != http.StatusOK {
		t.Fatalf("transcribe status=%d: %+v", status, resp)
	}
	if resp["text"] != "မင်္ဂလာပါ" || resp["language"] != "my" {
		t.Errorf("transcribe response: %+v", resp)
	}
	// Phase 7: the accepted audio shape is reported back.
	audioReport, _ := resp["audio"].(map[string]interface{})
	if audioReport["sample_rate"] != float64(16000) || audioReport["channels"] != float64(1) ||
		audioReport["duration_ms"] != float64(1000) || audioReport["whisper_ideal"] != true {
		t.Errorf("audio report: %+v", resp["audio"])
	}
	if gotPath != "/v1/audio/transcriptions" || gotLanguage != "my" || gotModel == "" {
		t.Errorf("whisper saw path=%q language=%q model=%q", gotPath, gotLanguage, gotModel)
	}
	if string(gotAudio) != string(audio) {
		t.Errorf("whisper received different audio bytes")
	}
	if gotAuth != "" {
		t.Error("no Authorization header may be sent to the local whisper server")
	}
}

func TestTranscribeRefusesNonLoopbackAndBadRequests(t *testing.T) {
	srv := transcribeTestServer(t, "http://example.com:8178/v1/audio/transcriptions")
	audio := base64.StdEncoding.EncodeToString(makeWAV(16000, 1, 16, 1600))
	status, resp := postJSON(t, srv.URL+"/v1/transcribe",
		`{"audio_base64":"`+audio+`"}`)
	if status != http.StatusInternalServerError {
		t.Errorf("non-loopback status=%d, want 500 (%+v)", status, resp)
	}
	if msg, _ := resp["error"].(string); !strings.Contains(msg, "loopback") {
		t.Errorf("non-loopback error should say loopback: %q", msg)
	}

	srv2 := transcribeTestServer(t, DefaultWhisperURL)
	for _, tc := range []struct {
		body string
		want int
	}{
		{`{}`, http.StatusBadRequest},
		{`{"audio_base64":"!!!not-base64!!!"}`, http.StatusBadRequest},
		{`{"audio_base64":"` + audio + `","format":"mp3"}`, http.StatusBadRequest},
		{`{"audio_base64":"` + audio + `","language":"fr"}`, http.StatusBadRequest},
	} {
		status, resp := postJSON(t, srv2.URL+"/v1/transcribe", tc.body)
		if status != tc.want {
			t.Errorf("%s: status=%d, want %d (%+v)", tc.body, status, tc.want, resp)
		}
	}
}

func TestTranscribeSizeCap(t *testing.T) {
	srv := transcribeTestServer(t, DefaultWhisperURL)
	big := base64.StdEncoding.EncodeToString(make([]byte, MaxAudioBytes+1))
	status, resp := postJSON(t, srv.URL+"/v1/transcribe",
		`{"audio_base64":"`+big+`"}`)
	if status != http.StatusRequestEntityTooLarge {
		t.Errorf("oversized audio status=%d, want 413 (%+v)", status, resp)
	}
}

func TestTranscribeUnreachableAndRedirect(t *testing.T) {
	// A port that was listening a moment ago and now is not.
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := listener.Addr().String()
	_ = listener.Close()

	srv := transcribeTestServer(t, "http://"+addr+"/v1/audio/transcriptions")
	audio := base64.StdEncoding.EncodeToString(makeWAV(16000, 1, 16, 1600))
	status, resp := postJSON(t, srv.URL+"/v1/transcribe",
		`{"audio_base64":"`+audio+`","language":"en"}`)
	if status != http.StatusBadGateway {
		t.Fatalf("unreachable status=%d, want 502 (%+v)", status, resp)
	}
	msg, _ := resp["error"].(string)
	if !strings.Contains(msg, "unreachable") || !strings.Contains(msg, "whisper-server") {
		t.Errorf("unreachable error should explain how to start whisper: %q", msg)
	}

	// A redirect must be refused, not followed off loopback.
	targetHit := false
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		targetHit = true
		_, _ = w.Write([]byte(`{"text":"leaked"}`))
	}))
	defer target.Close()
	redirector := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, target.URL, http.StatusTemporaryRedirect)
	}))
	defer redirector.Close()

	srv2 := transcribeTestServer(t, redirector.URL+"/v1/audio/transcriptions")
	status, resp = postJSON(t, srv2.URL+"/v1/transcribe",
		`{"audio_base64":"`+audio+`"}`)
	if status != http.StatusBadGateway || targetHit {
		t.Errorf("redirect: status=%d targetHit=%v (%+v)", status, targetHit, resp)
	}
	if msg, _ := resp["error"].(string); !strings.Contains(msg, "redirect") {
		t.Errorf("redirect error should say so: %q", msg)
	}
}
