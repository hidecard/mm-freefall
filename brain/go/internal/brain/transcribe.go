package brain

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime/multipart"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// Transcription is whisper-local only. Audio sent to POST
// /v1/transcribe is forwarded to a whisper server on this same
// machine (whisper.cpp's server by default) and nowhere else: the
// URL must be a literal loopback address, redirects are refused, no
// proxy is used, and no API key is ever sent. If no local whisper
// server is running, the answer is a plain error explaining how to
// start one — audio is never sent to a hosted service as a fallback.

const (
	// DefaultWhisperURL is whisper.cpp server's OpenAI-shaped
	// transcription endpoint on its default port.
	DefaultWhisperURL = "http://127.0.0.1:8178/v1/audio/transcriptions"
	// WhisperURLEnv overrides DefaultWhisperURL. The override is
	// still validated as literal loopback before every use.
	WhisperURLEnv = "MM_FREEFALL_WHISPER_URL"
	// MaxAudioBytes caps one transcription request's decoded audio.
	MaxAudioBytes = 10 << 20
)

// whisperStartHint is the short how-to included in unreachable errors.
const whisperStartHint = "start a local whisper server first, for example whisper.cpp: ./build/bin/whisper-server -m models/ggml-base.bin --host 127.0.0.1 --port 8178 (audio never leaves this machine)"

// ValidateWhisperURL checks that raw is a plain http URL on a
// literal loopback host (127.0.0.1, ::1, or localhost). Anything
// else — a LAN address, a hostname, https, embedded credentials —
// is refused, so audio cannot be redirected off this machine by
// configuration.
func ValidateWhisperURL(raw string) error {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || u.Host == "" {
		return fmt.Errorf("whisper URL %q is not a valid URL", raw)
	}
	if u.Scheme != "http" {
		return fmt.Errorf("whisper URL must be http on this machine (got scheme %q); transcription is local-only", u.Scheme)
	}
	if u.User != nil {
		return fmt.Errorf("whisper URL must not contain credentials; transcription is local-only and sends no key")
	}
	switch strings.ToLower(u.Hostname()) {
	case "127.0.0.1", "::1", "localhost":
		return nil
	}
	return fmt.Errorf("whisper URL host %q is not loopback: transcription only forwards audio to 127.0.0.1, ::1, or localhost on this machine", u.Hostname())
}

// TranscribeRequest is the body of POST /v1/transcribe.
type TranscribeRequest struct {
	AudioBase64 string `json:"audio_base64"`
	Format      string `json:"format,omitempty"`   // only "wav" (default)
	Language    string `json:"language,omitempty"` // "my", "en", or "auto" (default)
}

// TranscribeResponse is the local whisper server's answer, plus
// the validated shape of the audio that was sent (Phase 7): the
// sample rate and friends are reported, never silently assumed.
type TranscribeResponse struct {
	Text     string   `json:"text"`
	Language string   `json:"language"`
	Audio    *WAVInfo `json:"audio,omitempty"`
}

// transcribeError carries the HTTP status the handler should answer
// with: 400 for a bad request, 500 for bad local configuration,
// 502 when the local whisper server is unreachable or unhappy.
type transcribeError struct {
	status int
	msg    string
}

func (e *transcribeError) Error() string { return e.msg }

func (s *Server) handleTranscribe(w http.ResponseWriter, r *http.Request) {
	var req TranscribeRequest
	// 10 MB of audio is ~13.4 MB of base64, plus JSON overhead.
	if !decodeJSONLimit(w, r, &req, 16<<20, "16MB") {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 180*time.Second)
	defer cancel()
	resp, err := transcribe(ctx, s.Cfg.WhisperURL, req)
	if err != nil {
		status := http.StatusBadGateway
		var terr *transcribeError
		if errors.As(err, &terr) {
			status = terr.status
		}
		writeJSON(w, status, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

// transcribe validates the request and forwards the audio to the
// loopback whisper server as multipart form data in the
// OpenAI-shaped layout whisper.cpp's server accepts.
func transcribe(ctx context.Context, whisperURL string, req TranscribeRequest) (TranscribeResponse, error) {
	format := strings.ToLower(strings.TrimSpace(req.Format))
	if format == "" {
		format = "wav"
	}
	if format != "wav" {
		return TranscribeResponse{}, &transcribeError{http.StatusBadRequest,
			fmt.Sprintf("format %q is not supported yet: send wav audio (16 kHz mono works best with whisper)", req.Format)}
	}
	language := strings.ToLower(strings.TrimSpace(req.Language))
	if language == "" {
		language = "auto"
	}
	switch language {
	case "my", "en", "auto":
	default:
		return TranscribeResponse{}, &transcribeError{http.StatusBadRequest,
			fmt.Sprintf("language %q is not supported: use \"my\", \"en\", or \"auto\"", req.Language)}
	}
	if strings.TrimSpace(req.AudioBase64) == "" {
		return TranscribeResponse{}, &transcribeError{http.StatusBadRequest, "audio_base64 is required"}
	}
	// Reject oversized payloads before decoding them into memory.
	if len(req.AudioBase64) > base64.StdEncoding.EncodedLen(MaxAudioBytes)+1024 {
		return TranscribeResponse{}, &transcribeError{http.StatusRequestEntityTooLarge,
			fmt.Sprintf("audio is too large: one transcription is capped at %d MB", MaxAudioBytes>>20)}
	}
	audio, err := base64.StdEncoding.DecodeString(strings.TrimSpace(req.AudioBase64))
	if err != nil {
		return TranscribeResponse{}, &transcribeError{http.StatusBadRequest, "audio_base64 is not valid base64"}
	}
	if len(audio) == 0 {
		return TranscribeResponse{}, &transcribeError{http.StatusBadRequest, "audio is empty"}
	}
	if len(audio) > MaxAudioBytes {
		return TranscribeResponse{}, &transcribeError{http.StatusRequestEntityTooLarge,
			fmt.Sprintf("audio is too large: one transcription is capped at %d MB", MaxAudioBytes>>20)}
	}
	// Validate the WAV header before forwarding anything: bad audio
	// gets a plain 400 here instead of an opaque whisper failure,
	// and the accepted shape (sample rate, channels, duration,
	// warnings) is reported back in the response.
	wavInfo, err := ParseWAV(audio)
	if err != nil {
		return TranscribeResponse{}, &transcribeError{http.StatusBadRequest, err.Error()}
	}
	if err := ValidateWhisperURL(whisperURL); err != nil {
		return TranscribeResponse{}, &transcribeError{http.StatusInternalServerError, err.Error()}
	}

	var body bytes.Buffer
	form := multipart.NewWriter(&body)
	filePart, err := form.CreateFormFile("file", "audio.wav")
	if err != nil {
		return TranscribeResponse{}, err
	}
	if _, err := filePart.Write(audio); err != nil {
		return TranscribeResponse{}, err
	}
	// model is part of the OpenAI shape some local servers require;
	// whisper.cpp ignores it. No key is sent, ever.
	_ = form.WriteField("model", "whisper-1")
	_ = form.WriteField("response_format", "json")
	if language != "auto" {
		_ = form.WriteField("language", language)
	}
	if err := form.Close(); err != nil {
		return TranscribeResponse{}, err
	}

	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, whisperURL, &body)
	if err != nil {
		return TranscribeResponse{}, &transcribeError{http.StatusInternalServerError, err.Error()}
	}
	httpReq.Header.Set("Content-Type", form.FormDataContentType())
	// Deliberately no Authorization header: local whisper needs none,
	// and the planner API key must never travel with audio.

	client := &http.Client{
		Transport: &http.Transport{Proxy: nil}, // never via a proxy
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse // a redirect could leave loopback
		},
	}
	resp, err := client.Do(httpReq)
	if err != nil {
		return TranscribeResponse{}, &transcribeError{http.StatusBadGateway,
			fmt.Sprintf("local whisper server at %s is unreachable: %s", whisperURL, whisperStartHint)}
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return TranscribeResponse{}, &transcribeError{http.StatusBadGateway, "could not read the local whisper server's reply"}
	}
	if resp.StatusCode >= 300 && resp.StatusCode < 400 {
		return TranscribeResponse{}, &transcribeError{http.StatusBadGateway,
			"local whisper server tried to redirect the audio; redirects are refused so audio stays on this machine"}
	}
	if resp.StatusCode != http.StatusOK {
		return TranscribeResponse{}, &transcribeError{http.StatusBadGateway,
			fmt.Sprintf("local whisper server returned %s: %s", resp.Status, truncate(strings.TrimSpace(string(raw)), 200))}
	}
	var decoded struct {
		Text     string `json:"text"`
		Language string `json:"language"`
	}
	if err := json.Unmarshal(raw, &decoded); err != nil {
		return TranscribeResponse{}, &transcribeError{http.StatusBadGateway, "local whisper server reply was not valid JSON"}
	}
	lang := decoded.Language
	if lang == "" {
		lang = language
	}
	return TranscribeResponse{Text: strings.TrimSpace(decoded.Text), Language: lang, Audio: &wavInfo}, nil
}

// Whisper status values reported by doctor. "listening" means only
// that something accepted a TCP dial on loopback — doctor sends no
// request and no audio, so it cannot prove the listener really is
// whisper; the hint says exactly that.
const (
	WhisperStatusListening  = "listening"
	WhisperStatusNotRunning = "not_running"
	WhisperStatusInvalidURL = "invalid_url"
	// WhisperExpectedFormat is the audio shape /v1/transcribe
	// prefers; other sane WAV shapes are accepted with warnings
	// and their sample rate is reported in the response.
	WhisperExpectedFormat = "wav, 16 kHz mono 16-bit PCM preferred (8-48 kHz mono/stereo accepted, sample rate reported)"
)

// whisperStatus reports whether something is listening at the
// whisper URL's host:port. It only dials — no audio, no request —
// with a short timeout, and refuses to dial non-loopback hosts.
func whisperStatus(whisperURL string) (status string, reachable bool, hint string) {
	if err := ValidateWhisperURL(whisperURL); err != nil {
		return WhisperStatusInvalidURL, false, fmt.Sprintf(
			"Whisper local is NOT usable: %s Fix %s to a loopback address (for example %s); audio is never sent anywhere else as a fallback.",
			err.Error(), WhisperURLEnv, DefaultWhisperURL)
	}
	u, _ := url.Parse(whisperURL)
	host := u.Hostname()
	port := u.Port()
	if port == "" {
		port = "80"
	}
	conn, err := net.DialTimeout("tcp", net.JoinHostPort(host, port), 300*time.Millisecond)
	if err != nil {
		return WhisperStatusNotRunning, false, fmt.Sprintf(
			"Whisper local is not running at %s, so POST /v1/transcribe will answer 502 until you start one: %s. Expected audio: %s. (Doctor only tried to dial; no audio was sent.)",
			whisperURL, whisperStartHint, WhisperExpectedFormat)
	}
	_ = conn.Close()
	return WhisperStatusListening, true, fmt.Sprintf(
		"Something is listening at %s (doctor only dialled — no request, no audio — so this does not prove it is whisper). POST /v1/transcribe forwards audio there only. Expected audio: %s.",
		whisperURL, WhisperExpectedFormat)
}
