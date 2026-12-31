//! Voice audio shape rules (Phase 7) — WAV header parse/validate.
//!
//! Whisper (the Go brain's loopback `/v1/transcribe`) works best
//! with 16 kHz mono 16-bit PCM WAV. This module is the shared,
//! pure judgement of a WAV byte slice: walk the RIFF chunks, check
//! the `fmt ` fields agree with each other, refuse truncated or
//! unusable audio with a plain EN + MM reason, and report the
//! accepted shape (sample rate included) with warnings for
//! anything short of whisper-ideal. It never decodes samples,
//! records, or sends anything. Same numbers as the Go brain
//! (`brain/go/internal/brain/wav.go`) and `zepa/update-voice.zp`.

/// The sample rate whisper models are trained on.
pub const WHISPER_SAMPLE_RATE: u32 = 16_000;
/// Accepted sample-rate window (Hz). Outside it, refuse.
pub const MIN_SAMPLE_RATE: u32 = 8_000;
pub const MAX_SAMPLE_RATE: u32 = 48_000;
/// Mono or stereo; more is a surround mix, not one microphone.
pub const MAX_CHANNELS: u16 = 2;

/// The validated shape of one WAV file.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WavInfo {
    /// 1 = PCM, 3 = IEEE float.
    pub audio_format: u16,
    pub channels: u16,
    pub sample_rate: u32,
    pub bits_per_sample: u16,
    pub data_bytes: usize,
    pub duration_ms: u64,
}

impl WavInfo {
    /// 16 kHz mono 16-bit PCM: exactly what whisper wants.
    pub fn whisper_ideal(&self) -> bool {
        self.audio_format == 1
            && self.channels == 1
            && self.sample_rate == WHISPER_SAMPLE_RATE
            && self.bits_per_sample == 16
    }

    /// Plain warnings for accepted-but-not-ideal audio (EN, MM).
    /// Empty when [`WavInfo::whisper_ideal`]. The sample rate is
    /// always reported in the warning, never silently assumed.
    pub fn warnings(&self) -> Vec<(String, String)> {
        let mut out = Vec::new();
        if self.sample_rate != WHISPER_SAMPLE_RATE {
            out.push((
                format!(
                    "sample rate is {} Hz; whisper works best at {} Hz and the local server may resample",
                    self.sample_rate, WHISPER_SAMPLE_RATE
                ),
                format!(
                    "sample rate က {} Hz ပါ; whisper က {} Hz မှာ အကောင်းဆုံးဖြစ်ပြီး local server က resample လုပ်နိုင်ပါတယ်",
                    self.sample_rate, WHISPER_SAMPLE_RATE
                ),
            ));
        }
        if self.channels != 1 {
            out.push((
                "audio is stereo; whisper works best with mono".to_string(),
                "အသံက stereo ပါ; whisper က mono မှာ အကောင်းဆုံးပါ".to_string(),
            ));
        }
        if self.bits_per_sample != 16 || self.audio_format != 1 {
            out.push((
                "audio is not 16-bit PCM; whisper works best with 16-bit PCM".to_string(),
                "အသံက 16-bit PCM မဟုတ်ပါ; whisper က 16-bit PCM မှာ အကောင်းဆုံးပါ".to_string(),
            ));
        }
        out
    }

    /// One-line report, e.g. for `voice-demo` / doctor-style output.
    pub fn summary_line(&self) -> String {
        format!(
            "wav {} Hz, {} channel(s), {}-bit, {}ms{}",
            self.sample_rate,
            self.channels,
            self.bits_per_sample,
            self.duration_ms,
            if self.whisper_ideal() {
                " (whisper-ideal)"
            } else {
                ""
            }
        )
    }
}

/// Why a WAV was refused, in both languages. The English text names
/// the offending numbers so the caller can fix the recording.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WavError {
    pub reason_en: String,
    pub reason_mm: String,
}

impl std::fmt::Display for WavError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}", self.reason_en)
    }
}

impl std::error::Error for WavError {}

fn err(en: String) -> WavError {
    WavError {
        reason_en: en,
        reason_mm: "အသံဖိုင်က wav ပုံစံ မမှန်ပါ — 16 kHz mono wav ပို့ပါ။".to_string(),
    }
}

fn u16le(b: &[u8]) -> u16 {
    u16::from_le_bytes([b[0], b[1]])
}

fn u32le(b: &[u8]) -> u32 {
    u32::from_le_bytes([b[0], b[1], b[2], b[3]])
}

/// Validate a RIFF/WAVE byte slice and report its shape. `fmt `
/// must precede `data`; unknown chunks (LIST, fact, …) are skipped
/// with their pad byte. Truncation, inconsistent fmt fields, and
/// shapes whisper cannot use are refused.
pub fn parse_wav(audio: &[u8]) -> Result<WavInfo, WavError> {
    if audio.len() < 44 {
        return Err(err(format!(
            "audio is {} bytes, too small to be a wav file (a wav header alone is 44 bytes)",
            audio.len()
        )));
    }
    if &audio[0..4] != b"RIFF" || &audio[8..12] != b"WAVE" {
        return Err(err(
            "audio is not a wav file: it does not start with a RIFF/WAVE header (send wav, for example 16 kHz mono)"
                .to_string(),
        ));
    }
    // Some recorders write 0 / 0xFFFFFFFF while streaming; only a
    // RIFF size claiming more than the file holds is truncation.
    let riff_size = u32le(&audio[4..8]) as u64;
    if riff_size != 0 && riff_size != 0xFFFF_FFFF && riff_size + 8 > audio.len() as u64 {
        return Err(err(format!(
            "wav file is truncated: its header promises {} bytes but only {} arrived",
            riff_size + 8,
            audio.len()
        )));
    }

    let mut fmt: Option<(u16, u16, u32, u32, u16, u16)> = None;
    let mut data_bytes: Option<usize> = None;
    let mut off = 12usize;
    while off + 8 <= audio.len() {
        let id = &audio[off..off + 4];
        let size = u32le(&audio[off + 4..off + 8]) as usize;
        let body = off + 8;
        if body.checked_add(size).is_none_or(|end| end > audio.len()) {
            return Err(err(format!(
                "wav file is truncated: chunk {:?} claims {} bytes past the end of the file",
                String::from_utf8_lossy(id),
                size
            )));
        }
        match id {
            b"fmt " => {
                if size < 16 {
                    return Err(err(format!(
                        "wav fmt chunk is {size} bytes, too small to describe the audio"
                    )));
                }
                let f = &audio[body..];
                fmt = Some((
                    u16le(&f[0..2]),
                    u16le(&f[2..4]),
                    u32le(&f[4..8]),
                    u32le(&f[8..12]),
                    u16le(&f[12..14]),
                    u16le(&f[14..16]),
                ));
            }
            b"data" => {
                if fmt.is_none() {
                    return Err(err(
                        "wav data chunk comes before the fmt chunk, so the audio shape is unknown"
                            .to_string(),
                    ));
                }
                data_bytes = Some(size);
            }
            _ => {} // LIST/fact/etc: skipped, pad byte below
        }
        off = body + size + (size % 2);
    }

    let (audio_format, channels, sample_rate, byte_rate, block_align, bits) =
        fmt.ok_or_else(|| {
            err("wav file has no fmt chunk describing channels and sample rate".into())
        })?;
    let data_bytes = data_bytes
        .ok_or_else(|| err("wav file has no data chunk: there is no audio in it".into()))?;
    if data_bytes == 0 {
        return Err(err(
            "wav data chunk is empty: there is no audio in it".into()
        ));
    }
    if audio_format != 1 && audio_format != 3 {
        return Err(err(format!(
            "wav audio format {audio_format} is not supported: send PCM (format 1) or IEEE float (format 3), 16 kHz mono works best with whisper"
        )));
    }
    if channels == 0 || channels > MAX_CHANNELS {
        return Err(err(format!(
            "wav has {channels} channels: send mono or stereo speech audio"
        )));
    }
    if !(MIN_SAMPLE_RATE..=MAX_SAMPLE_RATE).contains(&sample_rate) {
        return Err(err(format!(
            "wav sample rate is {sample_rate} Hz, outside the accepted {MIN_SAMPLE_RATE}-{MAX_SAMPLE_RATE} Hz (16 kHz mono works best with whisper)"
        )));
    }
    if !matches!(bits, 8 | 16 | 24 | 32) {
        return Err(err(format!(
            "wav has {bits} bits per sample: send 8, 16, 24, or 32 (16 works best with whisper)"
        )));
    }
    if audio_format == 3 && bits != 32 {
        return Err(err(format!(
            "wav IEEE float audio must be 32 bits per sample, not {bits}"
        )));
    }
    let want_block = channels * bits / 8;
    if block_align != want_block {
        return Err(err(format!(
            "wav header is inconsistent: block align is {block_align} but {channels} channel(s) x {bits} bits needs {want_block}"
        )));
    }
    if byte_rate != sample_rate * block_align as u32 {
        return Err(err(format!(
            "wav header is inconsistent: byte rate is {byte_rate} but {sample_rate} Hz x {block_align} bytes per frame is {}",
            sample_rate * block_align as u32
        )));
    }
    if data_bytes % block_align as usize != 0 {
        return Err(err(format!(
            "wav data is {data_bytes} bytes, not a whole number of {block_align}-byte frames (truncated sample?)"
        )));
    }
    Ok(WavInfo {
        audio_format,
        channels,
        sample_rate,
        bits_per_sample: bits,
        data_bytes,
        duration_ms: data_bytes as u64 * 1000 / byte_rate as u64,
    })
}

/// Build a silent PCM WAV in memory — for `voice-demo` and tests.
/// (The core never records; this only shapes header + silence.)
pub fn synthetic_wav(sample_rate: u32, channels: u16, bits: u16, frames: usize) -> Vec<u8> {
    let block = (channels * bits / 8) as usize;
    let data_len = frames * block;
    let mut out = Vec::with_capacity(44 + data_len);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&((36 + data_len) as u32).to_le_bytes());
    out.extend_from_slice(b"WAVE");
    out.extend_from_slice(b"fmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes()); // PCM
    out.extend_from_slice(&channels.to_le_bytes());
    out.extend_from_slice(&sample_rate.to_le_bytes());
    out.extend_from_slice(&(sample_rate * block as u32).to_le_bytes());
    out.extend_from_slice(&(block as u16).to_le_bytes());
    out.extend_from_slice(&bits.to_le_bytes());
    out.extend_from_slice(b"data");
    out.extend_from_slice(&(data_len as u32).to_le_bytes());
    out.resize(44 + data_len, 0);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ideal_wav_reported() {
        let info = parse_wav(&synthetic_wav(16_000, 1, 16, 16_000)).expect("ideal");
        assert_eq!(info.sample_rate, 16_000);
        assert_eq!(info.duration_ms, 1000);
        assert!(info.whisper_ideal());
        assert!(info.warnings().is_empty());
        assert!(info.summary_line().contains("16000 Hz"));
    }

    #[test]
    fn stereo_44k_accepted_with_warnings() {
        let info = parse_wav(&synthetic_wav(44_100, 2, 16, 44_100)).expect("accepted");
        assert!(!info.whisper_ideal());
        let warnings = info.warnings();
        assert_eq!(warnings.len(), 2);
        assert!(warnings[0].0.contains("44100"));
        assert!(warnings
            .iter()
            .all(|(_, mm)| mm.chars().any(|c| ('\u{1000}'..='\u{109f}').contains(&c))));
    }

    #[test]
    fn extra_chunks_with_padding_skipped() {
        let base = synthetic_wav(16_000, 1, 16, 1600);
        let mut wav = base[..36].to_vec();
        wav.extend_from_slice(b"LIST");
        wav.extend_from_slice(&3u32.to_le_bytes());
        wav.extend_from_slice(b"abc\0"); // odd size + pad byte
        wav.extend_from_slice(&base[36..]);
        let riff = (wav.len() - 8) as u32;
        wav[4..8].copy_from_slice(&riff.to_le_bytes());
        let info = parse_wav(&wav).expect("LIST chunk skipped");
        assert_eq!(info.duration_ms, 100);
    }

    #[test]
    fn refusals_name_the_problem() {
        let good = synthetic_wav(16_000, 1, 16, 1600);
        let mut bad_rate = good.clone();
        bad_rate[28..32].copy_from_slice(&12345u32.to_le_bytes());
        let mut alaw = good.clone();
        alaw[20..22].copy_from_slice(&6u16.to_le_bytes());
        for (name, audio) in [
            ("empty", Vec::new()),
            (
                "not wav",
                b"RIFF fake wav bytes, not a header........".to_vec(),
            ),
            ("truncated", good[..good.len() - 10].to_vec()),
            ("rate low", synthetic_wav(4_000, 1, 16, 400)),
            ("rate high", synthetic_wav(96_000, 1, 16, 9600)),
            ("3 channels", synthetic_wav(16_000, 3, 16, 1600)),
            ("no frames", synthetic_wav(16_000, 1, 16, 0)),
            ("bad byte rate", bad_rate),
            ("a-law", alaw),
        ] {
            let e = parse_wav(&audio).expect_err(name);
            assert!(!e.reason_en.is_empty(), "{name}");
            assert!(
                e.reason_mm
                    .chars()
                    .any(|c| ('\u{1000}'..='\u{109f}').contains(&c)),
                "{name} mm reason"
            );
        }
        let e = parse_wav(&synthetic_wav(4_000, 1, 16, 400)).expect_err("rate");
        assert!(e.reason_en.contains("4000"), "{}", e.reason_en);
    }
}
