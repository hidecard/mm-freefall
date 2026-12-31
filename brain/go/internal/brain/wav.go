package brain

import (
	"encoding/binary"
	"fmt"
)

// WAV validation (Phase 7, 0.7.0): POST /v1/transcribe used to
// forward whatever base64 it was given to the local whisper server
// and let whisper fail opaquely. Now the RIFF/WAVE header is parsed
// first — format, channels, sample rate, bits, data length — bad
// audio is refused with a plain reason before anything is
// forwarded, and the accepted audio is reported back (sample rate
// included) so the caller can see what was actually sent.
//
// Whisper's preferred input is 16 kHz mono 16-bit PCM. Other sane
// WAV shapes are accepted with warnings rather than refused: the
// local server may resample, and refusing a 44.1 kHz recording
// outright would be worse than transcribing it. The same rules
// live in the Rust core (core/rust/src/voice.rs) and in
// zepa/update-voice.zp; keep the numbers in sync.

const (
	// WhisperSampleRate is the rate whisper models are trained on.
	WhisperSampleRate = 16000
	// MinWAVSampleRate / MaxWAVSampleRate bound accepted audio.
	MinWAVSampleRate = 8000
	MaxWAVSampleRate = 48000
	// MaxWAVChannels: mono or stereo. More channels than that is a
	// surround mix, not speech for one microphone.
	MaxWAVChannels = 2
)

// WAVInfo describes one validated WAV file.
type WAVInfo struct {
	Format        string   `json:"format"`       // always "wav"
	AudioFormat   int      `json:"audio_format"` // 1 = PCM, 3 = IEEE float
	Channels      int      `json:"channels"`
	SampleRate    int      `json:"sample_rate"`
	BitsPerSample int      `json:"bits_per_sample"`
	DataBytes     int      `json:"data_bytes"`
	DurationMS    int64    `json:"duration_ms"`
	WhisperIdeal  bool     `json:"whisper_ideal"` // 16 kHz mono 16-bit PCM
	Warnings      []string `json:"warnings,omitempty"`
}

// ParseWAV validates a RIFF/WAVE byte slice and reports its shape.
// It walks the chunk list (fmt must come before data; unknown
// chunks such as LIST/fact are skipped with their pad byte) and
// refuses truncated files, inconsistent fmt fields, and shapes
// whisper cannot use. It never decodes samples.
func ParseWAV(audio []byte) (WAVInfo, error) {
	if len(audio) < 44 {
		return WAVInfo{}, fmt.Errorf("audio is %d bytes, too small to be a wav file (a wav header alone is 44 bytes)", len(audio))
	}
	if string(audio[0:4]) != "RIFF" || string(audio[8:12]) != "WAVE" {
		return WAVInfo{}, fmt.Errorf("audio is not a wav file: it does not start with a RIFF/WAVE header (send wav, for example 16 kHz mono)")
	}
	// The RIFF size covers everything after its own 8 bytes. Some
	// recorders write 0 or 0xFFFFFFFF while streaming; only a size
	// that claims more than the file holds is a truncation.
	if riffSize := binary.LittleEndian.Uint32(audio[4:8]); riffSize != 0 && riffSize != 0xFFFFFFFF &&
		int64(riffSize)+8 > int64(len(audio)) {
		return WAVInfo{}, fmt.Errorf("wav file is truncated: its header promises %d bytes but only %d arrived", int64(riffSize)+8, len(audio))
	}

	var info WAVInfo
	info.Format = "wav"
	var byteRate, blockAlign int
	haveFmt, haveData := false, false
	for off := 12; off+8 <= len(audio); {
		id := string(audio[off : off+4])
		size := int64(binary.LittleEndian.Uint32(audio[off+4 : off+8]))
		body := off + 8
		if size < 0 || int64(body)+size > int64(len(audio)) {
			return WAVInfo{}, fmt.Errorf("wav file is truncated: chunk %q claims %d bytes past the end of the file", id, size)
		}
		switch id {
		case "fmt ":
			if size < 16 {
				return WAVInfo{}, fmt.Errorf("wav fmt chunk is %d bytes, too small to describe the audio", size)
			}
			f := audio[body:]
			info.AudioFormat = int(binary.LittleEndian.Uint16(f[0:2]))
			info.Channels = int(binary.LittleEndian.Uint16(f[2:4]))
			info.SampleRate = int(binary.LittleEndian.Uint32(f[4:8]))
			byteRate = int(binary.LittleEndian.Uint32(f[8:12]))
			blockAlign = int(binary.LittleEndian.Uint16(f[12:14]))
			info.BitsPerSample = int(binary.LittleEndian.Uint16(f[14:16]))
			haveFmt = true
		case "data":
			if !haveFmt {
				return WAVInfo{}, fmt.Errorf("wav data chunk comes before the fmt chunk, so the audio shape is unknown")
			}
			info.DataBytes = int(size)
			haveData = true
		}
		// Chunks are word-aligned: an odd size carries one pad byte.
		off = body + int(size)
		if size%2 == 1 {
			off++
		}
	}
	if !haveFmt {
		return WAVInfo{}, fmt.Errorf("wav file has no fmt chunk describing channels and sample rate")
	}
	if !haveData {
		return WAVInfo{}, fmt.Errorf("wav file has no data chunk: there is no audio in it")
	}
	if info.DataBytes == 0 {
		return WAVInfo{}, fmt.Errorf("wav data chunk is empty: there is no audio in it")
	}
	if info.AudioFormat != 1 && info.AudioFormat != 3 {
		return WAVInfo{}, fmt.Errorf("wav audio format %d is not supported: send PCM (format 1) or IEEE float (format 3), 16 kHz mono works best with whisper", info.AudioFormat)
	}
	if info.Channels < 1 || info.Channels > MaxWAVChannels {
		return WAVInfo{}, fmt.Errorf("wav has %d channels: send mono or stereo speech audio", info.Channels)
	}
	if info.SampleRate < MinWAVSampleRate || info.SampleRate > MaxWAVSampleRate {
		return WAVInfo{}, fmt.Errorf("wav sample rate is %d Hz, outside the accepted %d-%d Hz (16 kHz mono works best with whisper)", info.SampleRate, MinWAVSampleRate, MaxWAVSampleRate)
	}
	switch info.BitsPerSample {
	case 8, 16, 24, 32:
	default:
		return WAVInfo{}, fmt.Errorf("wav has %d bits per sample: send 8, 16, 24, or 32 (16 works best with whisper)", info.BitsPerSample)
	}
	if info.AudioFormat == 3 && info.BitsPerSample != 32 {
		return WAVInfo{}, fmt.Errorf("wav IEEE float audio must be 32 bits per sample, not %d", info.BitsPerSample)
	}
	wantBlock := info.Channels * info.BitsPerSample / 8
	if blockAlign != wantBlock {
		return WAVInfo{}, fmt.Errorf("wav header is inconsistent: block align is %d but %d channel(s) x %d bits needs %d", blockAlign, info.Channels, info.BitsPerSample, wantBlock)
	}
	if byteRate != info.SampleRate*blockAlign {
		return WAVInfo{}, fmt.Errorf("wav header is inconsistent: byte rate is %d but %d Hz x %d bytes per frame is %d", byteRate, info.SampleRate, blockAlign, info.SampleRate*blockAlign)
	}
	if info.DataBytes%blockAlign != 0 {
		return WAVInfo{}, fmt.Errorf("wav data is %d bytes, not a whole number of %d-byte frames (truncated sample?)", info.DataBytes, blockAlign)
	}
	info.DurationMS = int64(info.DataBytes) * 1000 / int64(byteRate)
	info.WhisperIdeal = info.AudioFormat == 1 && info.Channels == 1 &&
		info.SampleRate == WhisperSampleRate && info.BitsPerSample == 16
	if info.SampleRate != WhisperSampleRate {
		info.Warnings = append(info.Warnings, fmt.Sprintf(
			"sample rate is %d Hz; whisper works best at %d Hz and the local server may resample", info.SampleRate, WhisperSampleRate))
	}
	if info.Channels != 1 {
		info.Warnings = append(info.Warnings, "audio is stereo; whisper works best with mono")
	}
	if info.BitsPerSample != 16 || info.AudioFormat != 1 {
		info.Warnings = append(info.Warnings, "audio is not 16-bit PCM; whisper works best with 16-bit PCM")
	}
	return info, nil
}
