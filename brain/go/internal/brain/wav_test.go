package brain

import (
	"encoding/base64"
	"encoding/binary"
	"net/http"
	"strings"
	"testing"
)

// makeWAV builds a valid PCM WAV with the given shape and frame
// count (samples are silence; validation never decodes them).
func makeWAV(sampleRate, channels, bits, frames int) []byte {
	block := channels * bits / 8
	data := make([]byte, frames*block)
	out := make([]byte, 0, 44+len(data))
	out = append(out, "RIFF"...)
	out = binary.LittleEndian.AppendUint32(out, uint32(36+len(data)))
	out = append(out, "WAVE"...)
	out = append(out, "fmt "...)
	out = binary.LittleEndian.AppendUint32(out, 16)
	out = binary.LittleEndian.AppendUint16(out, 1) // PCM
	out = binary.LittleEndian.AppendUint16(out, uint16(channels))
	out = binary.LittleEndian.AppendUint32(out, uint32(sampleRate))
	out = binary.LittleEndian.AppendUint32(out, uint32(sampleRate*block))
	out = binary.LittleEndian.AppendUint16(out, uint16(block))
	out = binary.LittleEndian.AppendUint16(out, uint16(bits))
	out = append(out, "data"...)
	out = binary.LittleEndian.AppendUint32(out, uint32(len(data)))
	out = append(out, data...)
	return out
}

func TestParseWAVIdealAndReported(t *testing.T) {
	info, err := ParseWAV(makeWAV(16000, 1, 16, 16000)) // exactly 1s
	if err != nil {
		t.Fatal(err)
	}
	if info.SampleRate != 16000 || info.Channels != 1 || info.BitsPerSample != 16 ||
		info.DurationMS != 1000 || !info.WhisperIdeal || len(info.Warnings) != 0 {
		t.Errorf("ideal wav report: %+v", info)
	}
	// 44.1 kHz stereo is accepted, with warnings and the rate reported.
	info, err = ParseWAV(makeWAV(44100, 2, 16, 44100))
	if err != nil {
		t.Fatal(err)
	}
	if info.SampleRate != 44100 || info.Channels != 2 || info.WhisperIdeal ||
		len(info.Warnings) != 2 || !strings.Contains(info.Warnings[0], "44100") {
		t.Errorf("stereo 44.1k report: %+v", info)
	}
}

func TestParseWAVExtraChunksAndPadding(t *testing.T) {
	base := makeWAV(16000, 1, 16, 1600)
	// Insert an odd-sized LIST chunk (with pad byte) before data.
	list := []byte("LIST")
	list = binary.LittleEndian.AppendUint32(list, 3)
	list = append(list, "abc"...)
	list = append(list, 0) // pad
	wav := append([]byte{}, base[:36]...)
	wav = append(wav, list...)
	wav = append(wav, base[36:]...)
	binary.LittleEndian.PutUint32(wav[4:8], uint32(len(wav)-8))
	info, err := ParseWAV(wav)
	if err != nil {
		t.Fatalf("wav with LIST chunk: %v", err)
	}
	if info.DurationMS != 100 {
		t.Errorf("duration = %dms, want 100", info.DurationMS)
	}
}

func TestParseWAVRefusals(t *testing.T) {
	good := makeWAV(16000, 1, 16, 1600)
	cases := map[string][]byte{
		"empty":        {},
		"not wav":      []byte("RIFF fake wav bytes, definitely not a header........"),
		"mp3-ish":      append([]byte("ID3"), make([]byte, 64)...),
		"truncated":    good[:len(good)-10],
		"rate too low": makeWAV(4000, 1, 16, 400),
		"rate too hi":  makeWAV(96000, 1, 16, 9600),
		"3 channels":   makeWAV(16000, 3, 16, 1600),
		"no frames":    makeWAV(16000, 1, 16, 0),
	}
	// Inconsistent byte rate.
	bad := append([]byte{}, good...)
	binary.LittleEndian.PutUint32(bad[28:32], 12345)
	cases["bad byte rate"] = bad
	// Unsupported codec (6 = A-law).
	bad = append([]byte{}, good...)
	binary.LittleEndian.PutUint16(bad[20:22], 6)
	cases["a-law codec"] = bad
	for name, audio := range cases {
		if _, err := ParseWAV(audio); err == nil {
			t.Errorf("%s: should be refused", name)
		}
	}
	if _, err := ParseWAV(cases["rate too low"]); err == nil ||
		!strings.Contains(err.Error(), "4000") {
		t.Errorf("rate refusal should name the rate: %v", err)
	}
}

func TestTranscribeReportsAudioAndRefusesBadWAV(t *testing.T) {
	whisperHit := false
	srv := transcribeTestServer(t, DefaultWhisperURL) // nothing listening; bad wav must 400 before dialling
	_ = whisperHit
	for _, tc := range []struct {
		name  string
		audio []byte
	}{
		{"not wav", []byte("hello, this is not audio at all, really......")},
		{"rate too low", makeWAV(4000, 1, 16, 400)},
	} {
		body := `{"audio_base64":"` + base64.StdEncoding.EncodeToString(tc.audio) + `"}`
		status, resp := postJSON(t, srv.URL+"/v1/transcribe", body)
		if status != http.StatusBadRequest {
			t.Errorf("%s: status=%d, want 400 (%+v)", tc.name, status, resp)
		}
	}
}

func TestDoctorWhisperStatusClearer(t *testing.T) {
	cfg, err := ResolveConfig(Config{Provider: ProviderDemo},
		func(string) string { return "" })
	if err != nil {
		t.Fatal(err)
	}
	// Invalid URL: status says fix the URL, not "start whisper".
	cfg.WhisperURL = "http://example.com:8178/v1/audio/transcriptions"
	report := Doctor(cfg, NewExecutor())
	if report.WhisperStatus != WhisperStatusInvalidURL || report.WhisperReachable {
		t.Errorf("invalid url doctor: %+v", report)
	}
	if !strings.Contains(report.WhisperHint, "NOT usable") ||
		!strings.Contains(report.WhisperExpectedFormat, "16 kHz") {
		t.Errorf("invalid url hint/format: %q / %q", report.WhisperHint, report.WhisperExpectedFormat)
	}
	// Nothing listening on a loopback port: not_running + 502 named.
	cfg.WhisperURL = "http://127.0.0.1:1/v1/audio/transcriptions"
	report = Doctor(cfg, NewExecutor())
	if report.WhisperStatus != WhisperStatusNotRunning ||
		!strings.Contains(report.WhisperHint, "not running") ||
		!strings.Contains(report.WhisperHint, "502") {
		t.Errorf("not running doctor: %+v", report)
	}
}
