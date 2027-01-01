//! Platform capability matrix (Phase 5) — the Rust mirror of the
//! Flutter app's `lib/engine/platform_capabilities.dart`.
//!
//! One table every surface must agree on, so no surface promises
//! something another then fails at:
//!
//! | platform | voice | screen attach | Background/Drive | speak results |
//! |----------|-------|---------------|------------------|---------------|
//! | Android  | native recognizer | on-device consent capture | accessibility service | TextToSpeech |
//! | macOS    | native recognizer | via Go brain | via Go brain | AVSpeechSynthesizer |
//! | Windows  | records mic, transcribed by local whisper via Go brain | via Go brain | via Go brain | not wired |
//! | Linux    | records mic (arecord/parecord), transcribed by local whisper via Go brain | via Go brain (scrot) | via Go brain (xdotool) | espeak-ng / spd-say if installed |
//! | iOS      | not wired | unavailable | guide-only: iOS cannot control other apps | not wired |
//! | other    | not wired | unavailable | guide-only (safe default) | not wired |
//!
//! Dry-run, Guide, the planners (Demo/provider) and instant commands
//! work on every platform. Nothing here fakes a capability: an
//! unavailable feature says so plainly, in English and Burmese. The
//! limit lines below are copied from the Dart matrix; change them in
//! both places (and in `zepa/platform-tts.zp`) in the same pass.

use crate::mode::Mode;

/// The platform a build is running on, as far as Mm Freefall's
/// capabilities care. `Other` is the safe default for anything
/// unknown: guide-only, never executes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Platform {
    Android,
    MacOs,
    Windows,
    Linux,
    Ios,
    Other,
}

impl Platform {
    /// Every platform in the matrix, in display order.
    pub const ALL: [Platform; 6] = [
        Platform::Android,
        Platform::MacOs,
        Platform::Windows,
        Platform::Linux,
        Platform::Ios,
        Platform::Other,
    ];

    /// Machine name (`android`, `macos`, …).
    pub fn as_str(&self) -> &'static str {
        match self {
            Platform::Android => "android",
            Platform::MacOs => "macos",
            Platform::Windows => "windows",
            Platform::Linux => "linux",
            Platform::Ios => "ios",
            Platform::Other => "other",
        }
    }

    /// Human label, as shown in the app.
    pub fn label(&self) -> &'static str {
        match self {
            Platform::Android => "Android",
            Platform::MacOs => "macOS",
            Platform::Windows => "Windows",
            Platform::Linux => "Linux",
            Platform::Ios => "iOS",
            Platform::Other => "this platform",
        }
    }

    /// Parse a platform name (`darwin` is accepted for macOS, as the
    /// Go brain reports it). Unknown names return `None` — callers
    /// that must pick something use [`Platform::Other`], never a
    /// platform that can execute.
    pub fn parse(s: &str) -> Option<Platform> {
        match s.trim().to_ascii_lowercase().as_str() {
            "android" => Some(Platform::Android),
            "macos" | "mac-os" | "darwin" | "osx" => Some(Platform::MacOs),
            "windows" | "win32" => Some(Platform::Windows),
            "linux" => Some(Platform::Linux),
            "ios" => Some(Platform::Ios),
            "other" | "unknown" => Some(Platform::Other),
            _ => None,
        }
    }

    /// The platform this binary was built for. Anything unrecognised
    /// is [`Platform::Other`] (guide-only), never a guess.
    pub fn current() -> Platform {
        Platform::parse(std::env::consts::OS).unwrap_or(Platform::Other)
    }

    /// What Mm Freefall can honestly do on this platform.
    pub fn capabilities(&self) -> Capabilities {
        match self {
            Platform::Android => Capabilities {
                platform: *self,
                voice_native_wired: true,
                voice_via_brain_whisper: false,
                screen_attach_supported: true,
                screen_via_brain: false,
                execution_supported: true,
                guide_only: false,
                tts_wired: true,
            },
            Platform::MacOs => Capabilities {
                platform: *self,
                voice_native_wired: true,
                voice_via_brain_whisper: false,
                screen_attach_supported: true,
                screen_via_brain: true,
                execution_supported: true,
                guide_only: false,
                tts_wired: true,
            },
            Platform::Windows => Capabilities {
                platform: *self,
                voice_native_wired: false,
                voice_via_brain_whisper: true,
                screen_attach_supported: true,
                screen_via_brain: true,
                execution_supported: true,
                guide_only: false,
                tts_wired: false,
            },
            // Linux: screen attach and execution go through the
            // local Go brain (scrot / xdotool). Voice records the
            // microphone with arecord (alsa-utils) or parecord
            // (PulseAudio / PipeWire) to a temp 16 kHz mono WAV,
            // then the same brain POST /v1/transcribe -> local
            // whisper route as Windows. Missing recorder tool,
            // mic, brain or whisper is reported plainly; nothing
            // is pretended. Speak-results uses espeak-ng/spd-say
            // when installed.
            Platform::Linux => Capabilities {
                platform: *self,
                voice_native_wired: false,
                voice_via_brain_whisper: true,
                screen_attach_supported: true,
                screen_via_brain: true,
                execution_supported: true,
                guide_only: false,
                tts_wired: true,
            },
            // iOS is guide-only by platform design: iOS does not let
            // one app click, type or scroll inside other apps, so
            // Background/Drive are disabled rather than faked. No
            // native speech recognizer is wired and screen attach
            // is unavailable; typing, instant commands, the
            // planners and Guide steps work.
            Platform::Ios | Platform::Other => Capabilities {
                platform: *self,
                voice_native_wired: false,
                voice_via_brain_whisper: false,
                screen_attach_supported: false,
                screen_via_brain: false,
                execution_supported: false,
                guide_only: true,
                tts_wired: false,
            },
        }
    }
}

/// What Mm Freefall can honestly do on one platform. Mirrors the
/// Dart `PlatformCapabilities` field for field.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Capabilities {
    pub platform: Platform,
    /// A native speech recognizer is wired (Android, macOS),
    /// with partial results while speaking.
    pub voice_native_wired: bool,
    /// Voice is recorded (Windows: native waveIn; Linux: arecord /
    /// parecord process) and transcribed by a local whisper server
    /// through the Go brain. Final text only, no partials; needs
    /// the brain + whisper running on this machine.
    pub voice_via_brain_whisper: bool,
    /// "Attach screen" can really capture one frame here (on
    /// desktop through the brain; on Linux the brain uses scrot,
    /// and says plainly if it is missing).
    pub screen_attach_supported: bool,
    /// Screen capture is routed to the local Go brain
    /// (`POST /v1/screen`) rather than an on-device channel
    /// (desktop platforms).
    pub screen_via_brain: bool,
    /// Background/Drive steps can really be carried out here.
    pub execution_supported: bool,
    /// Only Dry-run and Guide may be selected (iOS and unknown
    /// platforms). Executing modes are disabled with an
    /// explanation, and [`Capabilities::coerce_mode`] maps them
    /// back to Guide.
    pub guide_only: bool,
    /// "Speak results" (off by default) has a real speech route
    /// here: Android TextToSpeech, macOS AVSpeechSynthesizer, or
    /// on Linux espeak-ng/spd-say when installed. Windows/iOS/other
    /// explain plainly instead of pretending.
    pub tts_wired: bool,
}

impl Capabilities {
    /// Talk can really listen here, by either route.
    pub fn voice_supported(&self) -> bool {
        self.voice_native_wired || self.voice_via_brain_whisper
    }

    /// Whether "Attach screen" should even attempt a capture.
    /// False only where there is no route at all (iOS, other), so
    /// the app explains instead of asking for consent it cannot
    /// use.
    pub fn screen_attach_attemptable(&self) -> bool {
        self.screen_attach_supported || self.screen_via_brain
    }

    /// Modes selectable on this platform.
    pub fn allowed_modes(&self) -> &'static [Mode] {
        if self.guide_only {
            &[Mode::DryRun, Mode::Guide]
        } else {
            &[Mode::DryRun, Mode::Guide, Mode::Background, Mode::Drive]
        }
    }

    pub fn mode_allowed(&self, mode: Mode) -> bool {
        self.allowed_modes().contains(&mode)
    }

    /// The mode to actually use when `mode` was requested: on a
    /// guide-only platform an executing mode becomes Guide, so a
    /// saved or programmatic Drive can never execute there.
    pub fn coerce_mode(&self, mode: Mode) -> Mode {
        if self.mode_allowed(mode) {
            mode
        } else {
            Mode::Guide
        }
    }

    /// Why an executing mode is disabled here, or `None` when it is
    /// not. (EN, MM)
    pub fn mode_disabled_reason(&self, mode: Mode) -> Option<(&'static str, &'static str)> {
        if self.mode_allowed(mode) {
            None
        } else {
            Some((
                self.execution_unavailable_en(),
                self.execution_unavailable_mm(),
            ))
        }
    }

    /// Plain explanation shown when Talk is tapped with no
    /// recognizer. (EN, MM; copied from the Dart matrix.)
    pub fn voice_unavailable(&self) -> (&'static str, &'static str) {
        (self.voice_unavailable_en(), self.voice_unavailable_mm())
    }

    fn voice_unavailable_en(&self) -> &'static str {
        match self.platform {
            Platform::Windows => "Windows voice records the microphone and transcribes it with a local whisper server through the Go brain (127.0.0.1:8765). Start the brain and whisper first, or type instead. Audio never leaves this machine.",
            Platform::Linux => "Linux voice records the microphone with arecord (alsa-utils) or parecord, and transcribes it with a local whisper server through the Go brain (127.0.0.1:8765). Install alsa-utils if neither recorder is present, start the brain and whisper first, or type instead. Audio never leaves this machine.",
            Platform::Ios => "Voice input is not available on iOS in this version — type your request instead. Nothing was recorded.",
            _ => "Voice input is not available on this platform yet — type instead. Your words were not recorded or sent anywhere.",
        }
    }

    fn voice_unavailable_mm(&self) -> &'static str {
        match self.platform {
            Platform::Windows => {
                "Windows အသံက မိုက်ခရိုဖုန်းကို မှတ်တမ်းတင်ပြီး Go brain (127.0.0.1:8765) ကနေ ဒီစက်ထဲက whisper server နဲ့ စာသားပြောင်းပါတယ်။ Brain နဲ့ whisper ကို အရင် စပါ၊ သို့မဟုတ် ရိုက်ပါ။ အသံက ဒီစက်က မထွက်ပါ။"
            }
            Platform::Linux => "Linux အသံက arecord (alsa-utils) သို့မဟုတ် parecord နဲ့ မိုက်ခရိုဖုန်းကို မှတ်တမ်းတင်ပြီး Go brain (127.0.0.1:8765) ကနေ ဒီစက်ထဲက whisper server နဲ့ စာသားပြောင်းပါတယ်။ Recorder နှစ်ခုလုံး မရှိရင် alsa-utils ထည့်ပါ၊ brain နဲ့ whisper ကို အရင် စပါ၊ သို့မဟုတ် ရိုက်ပါ။ အသံက ဒီစက်က မထွက်ပါ။",
            Platform::Ios => "ဒီဗားရှင်းမှာ iOS အတွက် အသံထည့်လို့ မရသေးပါ — ရိုက်ပြီး ပြောပါ။ အသံကို မှတ်တမ်းမတင်ပါ။",
            _ => "ဒီစက်မှာ အသံမှတ်သားမှု မရသေးပါ — ရိုက်ပြီး ပြောပါ။ အသံကို မှတ်တမ်းတင်ခြင်း၊ ပို့ခြင်း မလုပ်ပါ။",
        }
    }

    /// Plain explanation when screen attach cannot capture here.
    /// (EN, MM; copied from the Dart matrix.)
    pub fn screen_unavailable(&self) -> (&'static str, &'static str) {
        (self.screen_unavailable_en(), self.screen_unavailable_mm())
    }

    fn screen_unavailable_en(&self) -> &'static str {
        match self.platform {
            Platform::Linux => "Screen attach on Linux goes through the local Go brain (which uses scrot). The brain is not reachable — start it first, and install scrot if the brain reports it missing. Nothing was attached or sent.",
            Platform::Ios => "Screen attach is not available on iOS in this version. Nothing was attached or sent. Type your request and use Dry-run or Guide — the steps are shown for you to follow.",
            _ => "Screen attach is not available on this platform. Nothing was attached or sent.",
        }
    }

    fn screen_unavailable_mm(&self) -> &'static str {
        match self.platform {
            Platform::Linux => "Linux မှာ မျက်နှာပြင် တွဲတာက local Go brain ကနေ သွားပါတယ် (scrot သုံးပါတယ်)။ Brain ကို မရောက်ပါ — အရင် စပါ၊ brain က scrot မရှိဘူးပြောရင် ထည့်ပါ။ ဘာမှ မတွဲပါ၊ မပို့ပါ။",
            Platform::Ios => "ဒီဗားရှင်းမှာ iOS အတွက် မျက်နှာပြင် တွဲလို့ မရပါ။ ဘာမှ မတွဲပါ၊ မပို့ပါ။ ရိုက်ပြီး Dry-run သို့မဟုတ် Guide သုံးပါ — အဆင့်တွေကို လိုက်လုပ်ဖို့ ပြပေးပါမယ်။",
            _ => "ဒီစက်မှာ မျက်နှာပြင် တွဲလို့ မရပါ။ ဘာမှ မတွဲပါ၊ မပို့ပါ။",
        }
    }

    /// Plain explanation when a Background/Drive step cannot
    /// execute. (EN, MM; copied from the Dart matrix.)
    pub fn execution_unavailable(&self) -> (&'static str, &'static str) {
        (
            self.execution_unavailable_en(),
            self.execution_unavailable_mm(),
        )
    }

    fn execution_unavailable_en(&self) -> &'static str {
        match self.platform {
            Platform::Linux => "Execution on Linux goes through the local Go brain (which uses xdotool). If the brain or xdotool is missing, the step reports that plainly and nothing is executed.",
            Platform::Ios => "iOS cannot control other apps, so Mm Freefall is guide-only on iOS: it plans the steps and shows them, and you do them yourself. Nothing was executed.",
            _ => "Execution is not supported on this platform yet, so nothing was executed. Dry-run and Guide show the steps.",
        }
    }

    fn execution_unavailable_mm(&self) -> &'static str {
        match self.platform {
            Platform::Linux => "Linux မှာ လုပ်ဆောင်တာက local Go brain ကနေ သွားပါတယ် (xdotool သုံးပါတယ်)။ Brain သို့မဟုတ် xdotool မရှိရင် အဆင့်က ရှင်းရှင်း ပြောပြီး ဘာမှ မလုပ်ပါ။",
            Platform::Ios => "iOS က တခြား app တွေကို ထိန်းချုပ်ခွင့် မပေးလို့ iOS မှာ Mm Freefall က လမ်းညွှန်ပဲ လုပ်ပါတယ်: အဆင့်တွေ ပြပေးပြီး ကိုယ်တိုင် လုပ်ရပါတယ်။ ဘာမှ မလုပ်ပါ။",
            _ => "ဒီစက်မှာ လုပ်ဆောင်လို့ မရသေးလို့ ဘာမှ မလုပ်ပါ။ Dry-run နဲ့ Guide က အဆင့်တွေ ပြပါတယ်။",
        }
    }

    /// Plain explanation when "Speak results" cannot speak here.
    /// (EN, MM; copied from the Dart matrix.)
    pub fn tts_unavailable(&self) -> (&'static str, &'static str) {
        match self.platform {
            Platform::Windows => (
                "Speak results is not available on Windows in this version — the result is shown in the log instead. Nothing was spoken.",
                "ဒီဗားရှင်းမှာ Windows အတွက် ရလဒ် ဖတ်ပြလို့ မရပါ — ရလဒ်ကို မှတ်တမ်းမှာ ပြပါတယ်။ ဘာမှ မဖတ်ပြပါ။",
            ),
            Platform::Linux => (
                "Speak results on Linux needs espeak-ng or spd-say installed, and neither was found — the result is shown in the log instead. Nothing was spoken.",
                "Linux မှာ ရလဒ် ဖတ်ပြဖို့ espeak-ng သို့မဟုတ် spd-say ထည့်ထားဖို့ လိုပြီး နှစ်ခုလုံး မတွေ့ပါ — ရလဒ်ကို မှတ်တမ်းမှာ ပြပါတယ်။ ဘာမှ မဖတ်ပြပါ။",
            ),
            Platform::Ios => (
                "Speak results is not available on iOS in this version — the result is shown in the log instead. Nothing was spoken.",
                "ဒီဗားရှင်းမှာ iOS အတွက် ရလဒ် ဖတ်ပြလို့ မရပါ — ရလဒ်ကို မှတ်တမ်းမှာ ပြပါတယ်။ ဘာမှ မဖတ်ပြပါ။",
            ),
            _ => (
                "Speak results is not available on this platform yet — the result is shown in the log instead. Nothing was spoken.",
                "ဒီစက်မှာ ရလဒ် ဖတ်ပြလို့ မရသေးပါ — ရလဒ်ကို မှတ်တမ်းမှာ ပြပါတယ်။ ဘာမှ မဖတ်ပြပါ။",
            ),
        }
    }

    /// A short platform-limit note for the home screen, or `None`
    /// when the platform has no limit worth a standing card
    /// (Android, macOS, Windows — Windows voice explains its
    /// brain/whisper need on Talk). Linux keeps its card:
    /// screen/exec/voice all need local tools. (EN, MM; copied
    /// from the Dart matrix.)
    pub fn platform_limit_note(&self) -> Option<(&'static str, &'static str)> {
        match self.platform {
            Platform::Linux => Some((
                "Linux: Dry-run, Guide, planning and instant commands work. Screen attach and Background/Drive execution go through the local Go brain (needs scrot and xdotool installed; missing tools are reported plainly, never pretended). Voice records with arecord (alsa-utils) or parecord and is transcribed by local whisper through the brain. Speak results can use espeak-ng or spd-say if installed.",
                "Linux: Dry-run, Guide, အစီအစဉ်ချတာနဲ့ အမြန်အမိန့်တွေ အလုပ်လုပ်ပါတယ်။ မျက်နှာပြင် တွဲတာနဲ့ Background/Drive လုပ်ဆောင်တာက local Go brain ကနေ သွားပါတယ် (scrot နဲ့ xdotool ထည့်ထားဖို့ လိုပါတယ်၊ မရှိရင် ရှင်းရှင်း ပြောပါမယ်)။ အသံကို arecord (alsa-utils) သို့မဟုတ် parecord နဲ့ မှတ်တမ်းတင်ပြီး brain ကနေ local whisper နဲ့ စာသားပြောင်းပါတယ်။ ရလဒ် ဖတ်ပြတာက espeak-ng သို့မဟုတ် spd-say ရှိရင် ရပါတယ်။",
            )),
            Platform::Ios => Some((
                "iOS is guide-only: iOS cannot control other apps, so Background and Drive are disabled. Dry-run and Guide plan the steps and show them for you to follow; typing, instant commands and the planners work. Voice and screen attach are not available in this version.",
                "iOS က လမ်းညွှန်ပဲ ရပါတယ်: iOS က တခြား app တွေကို ထိန်းချုပ်ခွင့် မပေးလို့ Background နဲ့ Drive ကို ပိတ်ထားပါတယ်။ Dry-run နဲ့ Guide က အဆင့်တွေ ပြပေးပြီး ကိုယ်တိုင် လိုက်လုပ်ရပါတယ်။ ရိုက်တာ၊ အမြန်အမိန့်နဲ့ အစီအစဉ်ချတာက အလုပ်လုပ်ပါတယ်။ အသံနဲ့ မျက်နှာပြင် တွဲတာက ဒီဗားရှင်းမှာ မရပါ။",
            )),
            Platform::Other => Some((
                "This platform is guide-only: Dry-run and Guide plan the steps and show them. Voice, screen attach and execution are not available here.",
                "ဒီစက်က လမ်းညွှန်ပဲ ရပါတယ်: Dry-run နဲ့ Guide က အဆင့်တွေ ပြပေးပါတယ်။ အသံ၊ မျက်နှာပြင် တွဲတာနဲ့ လုပ်ဆောင်တာက ဒီမှာ မရပါ။",
            )),
            _ => None,
        }
    }

    /// One-line summary for `doctor` / `platform-demo`:
    /// `android: voice=yes screen=yes (on-device) execution=yes guide-only=no`.
    pub fn summary_line(&self) -> String {
        let yes_no = |b: bool| if b { "yes" } else { "no" };
        let screen_route = if self.screen_via_brain {
            "via Go brain"
        } else if self.screen_attach_supported {
            "on-device"
        } else {
            "unavailable"
        };
        format!(
            "{}: voice={} screen={} ({}) execution={} guide-only={}",
            self.platform.label(),
            yes_no(self.voice_supported()),
            yes_no(self.screen_attach_supported),
            screen_route,
            yes_no(self.execution_supported),
            yes_no(self.guide_only),
        )
    }
}

/// The whole matrix as plain text (the `platform-demo` output):
/// one summary line per platform, each followed by its EN + MM
/// limit note where it has one.
pub fn format_matrix() -> String {
    let mut out = String::from(
        "platform capability matrix (mirror of lib/engine/platform_capabilities.dart)\n\
         Dry-run, Guide, planners and instant commands work on every platform.\n",
    );
    for platform in Platform::ALL {
        let caps = platform.capabilities();
        out.push_str(&format!("  {}\n", caps.summary_line()));
        if let Some((en, mm)) = caps.platform_limit_note() {
            out.push_str(&format!("    limit: {en}\n    {mm}\n"));
        }
    }
    out.trim_end().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn caps(p: Platform) -> Capabilities {
        p.capabilities()
    }

    #[test]
    fn android_and_macos_do_everything() {
        for p in [Platform::Android, Platform::MacOs] {
            let c = caps(p);
            assert!(c.voice_native_wired, "{p:?} voice");
            assert!(c.screen_attach_supported, "{p:?} screen");
            assert!(c.screen_attach_attemptable(), "{p:?} attemptable");
            assert!(c.execution_supported, "{p:?} execution");
            assert!(!c.guide_only, "{p:?} not guide-only");
            assert_eq!(c.platform_limit_note(), None, "{p:?} no limit note");
            assert_eq!(c.allowed_modes().len(), 4, "{p:?} all modes");
        }
        // Android captures on-device; macOS goes through the brain.
        assert!(!caps(Platform::Android).screen_via_brain);
        assert!(caps(Platform::MacOs).screen_via_brain);
    }

    #[test]
    fn windows_executes_and_voice_via_brain_whisper() {
        let c = caps(Platform::Windows);
        assert!(!c.voice_native_wired);
        assert!(c.voice_via_brain_whisper && c.voice_supported());
        assert!(c.screen_attach_supported && c.screen_via_brain);
        assert!(c.execution_supported);
        assert!(!c.guide_only);
        assert!(!c.tts_wired);
        assert_eq!(c.platform_limit_note(), None);
        let (en, mm) = c.voice_unavailable();
        assert!(en.contains("Windows") && en.contains("whisper"));
        assert!(mm.contains("Windows"));
    }

    #[test]
    fn linux_executes_and_captures_via_brain() {
        let c = caps(Platform::Linux);
        assert!(!c.voice_native_wired);
        assert!(c.voice_via_brain_whisper && c.voice_supported());
        assert!(c.screen_attach_supported);
        assert!(c.screen_via_brain && c.screen_attach_attemptable());
        assert!(c.execution_supported);
        assert!(!c.guide_only);
        assert!(c.tts_wired);
        assert!(c.mode_allowed(Mode::Drive));
        assert_eq!(c.coerce_mode(Mode::Drive), Mode::Drive);
        let (en, mm) = c.platform_limit_note().expect("linux limit note");
        assert!(en.contains("xdotool") && en.contains("arecord"));
        assert!(mm.contains("Linux"));
        assert!(c.execution_unavailable().0.contains("xdotool"));
        assert!(c.screen_unavailable().0.contains("scrot"));
        assert!(c.voice_unavailable().0.contains("arecord"));
    }

    #[test]
    fn ios_is_guide_only_and_coerces_executing_modes() {
        let c = caps(Platform::Ios);
        assert!(!c.voice_native_wired);
        assert!(!c.screen_attach_supported && !c.screen_attach_attemptable());
        assert!(!c.execution_supported);
        assert!(c.guide_only);
        assert_eq!(c.allowed_modes(), &[Mode::DryRun, Mode::Guide]);
        assert_eq!(c.coerce_mode(Mode::Drive), Mode::Guide);
        assert_eq!(c.coerce_mode(Mode::Background), Mode::Guide);
        assert_eq!(c.coerce_mode(Mode::Guide), Mode::Guide);
        assert_eq!(c.coerce_mode(Mode::DryRun), Mode::DryRun);
        let (en, mm) = c.mode_disabled_reason(Mode::Drive).expect("reason");
        assert!(en.contains("guide-only") && mm.contains("iOS"));
        assert_eq!(c.mode_disabled_reason(Mode::Guide), None);
        assert!(c
            .platform_limit_note()
            .expect("ios note")
            .0
            .contains("guide-only"));
    }

    #[test]
    fn unknown_platform_defaults_to_guide_only() {
        let c = caps(Platform::Other);
        assert!(c.guide_only && !c.execution_supported);
        assert!(!c.voice_native_wired && !c.screen_attach_attemptable());
        assert_eq!(c.coerce_mode(Mode::Drive), Mode::Guide);
        assert!(c.platform_limit_note().is_some());
        // Parsing never invents an executing platform.
        assert_eq!(Platform::parse("plan9"), None);
        assert_eq!(Platform::parse("unknown"), Some(Platform::Other));
    }

    #[test]
    fn parse_names_and_labels() {
        assert_eq!(Platform::parse("Android"), Some(Platform::Android));
        assert_eq!(Platform::parse("darwin"), Some(Platform::MacOs));
        assert_eq!(Platform::parse(" macOS "), Some(Platform::MacOs));
        assert_eq!(Platform::parse("windows"), Some(Platform::Windows));
        assert_eq!(Platform::parse("linux"), Some(Platform::Linux));
        assert_eq!(Platform::parse("iOS"), Some(Platform::Ios));
        for p in Platform::ALL {
            assert_eq!(Platform::parse(p.as_str()), Some(p), "{p:?} round-trip");
            assert!(!p.label().is_empty());
        }
        // The build host is one of the known platforms or Other.
        assert!(Platform::ALL.contains(&Platform::current()));
    }

    #[test]
    fn every_limit_line_has_english_and_burmese() {
        for p in Platform::ALL {
            let c = caps(p);
            for (en, mm) in [
                c.voice_unavailable(),
                c.screen_unavailable(),
                c.execution_unavailable(),
                c.tts_unavailable(),
            ] {
                assert!(
                    en.chars().any(|c| c.is_ascii_alphabetic()),
                    "{p:?} en: {en}"
                );
                assert!(
                    mm.chars().any(|ch| ('\u{1000}'..='\u{109f}').contains(&ch)),
                    "{p:?} mm must contain Burmese: {mm}"
                );
            }
            if let Some((en, mm)) = c.platform_limit_note() {
                assert!(
                    en.chars().any(|c| c.is_ascii_alphabetic()) && !mm.is_empty(),
                    "{p:?} note"
                );
            }
        }
        // Only Linux / iOS / other carry a standing limit note.
        let noted: Vec<Platform> = Platform::ALL
            .into_iter()
            .filter(|p| caps(*p).platform_limit_note().is_some())
            .collect();
        assert_eq!(noted, vec![Platform::Linux, Platform::Ios, Platform::Other]);
    }

    #[test]
    fn matrix_text_lists_every_platform() {
        let text = format_matrix();
        for label in ["Android", "macOS", "Windows", "Linux", "iOS"] {
            assert!(text.contains(label), "matrix missing {label}");
        }
        assert!(text.contains("guide-only=yes"), "ios/other guide-only");
        assert!(text.contains("voice=yes"), "android/macos voice");
        assert!(caps(Platform::Android)
            .summary_line()
            .contains("screen=yes (on-device)"));
        assert!(caps(Platform::Linux)
            .summary_line()
            .contains("execution=yes"));
        assert!(caps(Platform::Windows).summary_line().contains("voice=yes"));
    }
}
