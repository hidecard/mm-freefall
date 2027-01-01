import 'dart:io';

import '../models/action.dart';

/// The platform this build is running on, as far as Mm Freefall's
/// capabilities care. Kept separate from `dart:io`'s [Platform] so the
/// matrix below is pure and unit-testable for every platform, including
/// ones the test host is not.
enum AppPlatform { android, ios, macos, windows, linux, other }

/// What Mm Freefall can honestly do on one platform (v0.8.0).
///
/// This is the single source of truth the UI, voice input, screen
/// capture and the executor consult, so no surface promises something
/// another surface then fails at:
///
/// | platform | voice | screen attach | Background/Drive | speak results |
/// |----------|-------|---------------|------------------|---------------|
/// | Android  | native recognizer | on-device consent capture | accessibility service (incl. named-target click + typing) | system TextToSpeech |
/// | macOS    | native recognizer | via Go brain | via Go brain | AVSpeechSynthesizer |
/// | Windows  | records mic, transcribed by local whisper via Go brain | via Go brain | via Go brain | not wired |
/// | Linux    | records mic (arecord/parecord), transcribed by local whisper via Go brain | via Go brain (scrot) | via Go brain (xdotool) | espeak-ng / spd-say if installed |
/// | iOS      | not wired | unavailable | guide-only: iOS cannot control other apps | not wired |
/// | other    | not wired | unavailable | guide-only (safe default) | not wired |
///
/// Dry-run, Guide, the planners (Demo/provider) and instant commands
/// work on every platform. Nothing here fakes a capability: an
/// unavailable feature says so plainly, in English and Burmese.
class PlatformCapabilities {
  const PlatformCapabilities._({
    required this.platform,
    required this.voiceNativeWired,
    required this.voiceViaBrainWhisper,
    required this.screenAttachSupported,
    required this.screenViaBrain,
    required this.executionSupported,
    required this.guideOnly,
    required this.ttsWired,
  });

  factory PlatformCapabilities.forPlatform(AppPlatform platform) =>
      switch (platform) {
        AppPlatform.android => const PlatformCapabilities._(
          platform: AppPlatform.android,
          voiceNativeWired: true,
          voiceViaBrainWhisper: false,
          screenAttachSupported: true,
          screenViaBrain: false,
          executionSupported: true,
          guideOnly: false,
          ttsWired: true,
        ),
        AppPlatform.macos => const PlatformCapabilities._(
          platform: AppPlatform.macos,
          voiceNativeWired: true,
          voiceViaBrainWhisper: false,
          screenAttachSupported: true,
          screenViaBrain: true,
          executionSupported: true,
          guideOnly: false,
          ttsWired: true,
        ),
        // Windows (v0.7.0): the runner records the microphone to a
        // 16 kHz mono WAV (Win32 waveIn); Dart sends it to the local
        // Go brain's POST /v1/transcribe, which forwards it only to
        // a whisper server on this same machine. No partials: the
        // final text fills the ask box and never auto-runs. If the
        // brain or whisper is missing, Talk says so plainly.
        AppPlatform.windows => const PlatformCapabilities._(
          platform: AppPlatform.windows,
          voiceNativeWired: false,
          voiceViaBrainWhisper: true,
          screenAttachSupported: true,
          screenViaBrain: true,
          executionSupported: true,
          guideOnly: false,
          ttsWired: false,
        ),
        // Linux: screen attach and execution go through the local
        // Go brain (scrot / xdotool). Voice (v0.8.0) records the
        // microphone with arecord (alsa-utils) or, when that is
        // missing or cannot open the mic, parecord (PulseAudio /
        // PipeWire) — plain Dart Process, no native code — to a
        // temp 16 kHz mono WAV, then the same brain
        // POST /v1/transcribe -> local whisper route as Windows.
        // Missing recorder tool, mic, brain or whisper is reported
        // plainly; nothing is pretended. Speak-results uses
        // espeak-ng/spd-say when installed.
        AppPlatform.linux => const PlatformCapabilities._(
          platform: AppPlatform.linux,
          voiceNativeWired: false,
          voiceViaBrainWhisper: true,
          screenAttachSupported: true,
          screenViaBrain: true,
          executionSupported: true,
          guideOnly: false,
          ttsWired: true,
        ),
        // iOS is guide-only by platform design: iOS does not
        // let one app click, type or scroll inside other apps, so
        // Background/Drive are disabled rather than faked. No native
        // speech recognizer is wired and screen attach is unavailable;
        // typing, instant commands, the planners and Guide steps work.
        AppPlatform.ios => const PlatformCapabilities._(
          platform: AppPlatform.ios,
          voiceNativeWired: false,
          voiceViaBrainWhisper: false,
          screenAttachSupported: false,
          screenViaBrain: false,
          executionSupported: false,
          guideOnly: true,
          ttsWired: false,
        ),
        AppPlatform.other => const PlatformCapabilities._(
          platform: AppPlatform.other,
          voiceNativeWired: false,
          voiceViaBrainWhisper: false,
          screenAttachSupported: false,
          screenViaBrain: false,
          executionSupported: false,
          guideOnly: true,
          ttsWired: false,
        ),
      };

  /// The platform of the running build.
  static AppPlatform currentPlatform() {
    if (Platform.isAndroid) return AppPlatform.android;
    if (Platform.isIOS) return AppPlatform.ios;
    if (Platform.isMacOS) return AppPlatform.macos;
    if (Platform.isWindows) return AppPlatform.windows;
    if (Platform.isLinux) return AppPlatform.linux;
    return AppPlatform.other;
  }

  static PlatformCapabilities current() =>
      PlatformCapabilities.forPlatform(currentPlatform());

  final AppPlatform platform;

  /// A native speech recognizer is wired on this platform (Android,
  /// macOS), with partial results while speaking.
  final bool voiceNativeWired;

  /// Voice is recorded (Windows: native waveIn; Linux: arecord /
  /// parecord process) and transcribed by a local whisper server
  /// through the Go brain. Final text only, no partials; needs the
  /// brain + whisper running on this machine.
  final bool voiceViaBrainWhisper;

  /// Talk can really listen here, by either route.
  bool get voiceSupported => voiceNativeWired || voiceViaBrainWhisper;

  /// "Attach screen" can really capture one frame here (on desktop
  /// through the brain; on Linux the brain uses scrot, and says
  /// plainly if it is missing).
  final bool screenAttachSupported;

  /// Screen capture is routed to the local Go brain (`POST /v1/screen`)
  /// rather than an on-device channel (desktop platforms).
  final bool screenViaBrain;

  /// Background/Drive steps can really be carried out here.
  final bool executionSupported;

  /// Only Dry-run and Guide may be selected (iOS and unknown
  /// platforms). The executing modes are disabled in the UI with an
  /// explanation, and [coerceMode] maps them back to Guide.
  final bool guideOnly;

  /// "Speak results" (off by default) has a real speech route here:
  /// Android TextToSpeech, macOS AVSpeechSynthesizer, or on Linux
  /// espeak-ng/spd-say when installed. Windows/iOS/other explain
  /// plainly instead of pretending.
  final bool ttsWired;

  bool get isLinux => platform == AppPlatform.linux;
  bool get isIos => platform == AppPlatform.ios;

  /// Whether "Attach screen" should even attempt a capture. False
  /// only where there is no route at all (iOS, other), so the app
  /// explains instead of asking for consent it cannot use.
  bool get screenAttachAttemptable => screenAttachSupported || screenViaBrain;

  List<AgentMode> get allowedModes =>
      guideOnly ? const [AgentMode.dryRun, AgentMode.guide] : AgentMode.values;

  bool modeAllowed(AgentMode mode) => allowedModes.contains(mode);

  /// The mode to actually use when [mode] was requested: on a
  /// guide-only platform an executing mode becomes Guide, so a saved
  /// or programmatic Drive can never execute there.
  AgentMode coerceMode(AgentMode mode) =>
      modeAllowed(mode) ? mode : AgentMode.guide;

  String get platformLabel => switch (platform) {
    AppPlatform.android => 'Android',
    AppPlatform.ios => 'iOS',
    AppPlatform.macos => 'macOS',
    AppPlatform.windows => 'Windows',
    AppPlatform.linux => 'Linux',
    AppPlatform.other => 'this platform',
  };

  String _pick(bool burmese, String en, String mm) => burmese ? mm : en;

  /// Plain explanation shown when Talk is tapped with no recognizer.
  String voiceUnavailableMessage({required bool burmese}) => switch (platform) {
    // Windows voice exists (v0.7.0) but needs the local brain +
    // whisper; this is the plain requirement note for that route.
    AppPlatform.windows => _pick(
      burmese,
      'Windows voice records the microphone and transcribes it with '
          'a local whisper server through the Go brain '
          '(127.0.0.1:8765). Start the brain and whisper first, or '
          'type instead. Audio never leaves this machine.',
      'Windows အသံက မိုက်ခရိုဖုန်းကို မှတ်တမ်းတင်ပြီး Go brain '
          '(127.0.0.1:8765) ကနေ ဒီစက်ထဲက whisper server နဲ့ '
          'စာသားပြောင်းပါတယ်။ Brain နဲ့ whisper ကို အရင် စပါ၊ '
          'သို့မဟုတ် ရိုက်ပါ။ အသံက ဒီစက်က မထွက်ပါ။',
    ),
    // Linux voice exists (v0.8.0) but needs a recorder tool plus
    // the local brain + whisper; this is the plain requirement note.
    AppPlatform.linux => _pick(
      burmese,
      'Linux voice records the microphone with arecord (alsa-utils) '
          'or parecord, and transcribes it with a local whisper '
          'server through the Go brain (127.0.0.1:8765). Install '
          'alsa-utils if neither recorder is present, start the '
          'brain and whisper first, or type instead. '
          'Audio never leaves this machine.',
      'Linux အသံက arecord (alsa-utils) သို့မဟုတ် parecord နဲ့ '
          'မိုက်ခရိုဖုန်းကို မှတ်တမ်းတင်ပြီး Go brain '
          '(127.0.0.1:8765) ကနေ ဒီစက်ထဲက whisper server နဲ့ '
          'စာသားပြောင်းပါတယ်။ Recorder နှစ်ခုလုံး မရှိရင် '
          'alsa-utils ထည့်ပါ၊ brain နဲ့ whisper ကို အရင် စပါ၊ '
          'သို့မဟုတ် ရိုက်ပါ။ အသံက ဒီစက်က မထွက်ပါ။',
    ),
    AppPlatform.ios => _pick(
      burmese,
      'Voice input is not available on iOS in this version — '
          'type your request instead. Nothing was recorded.',
      'ဒီဗားရှင်းမှာ iOS အတွက် အသံထည့်လို့ မရသေးပါ — '
          'ရိုက်ပြီး ပြောပါ။ အသံကို မှတ်တမ်းမတင်ပါ။',
    ),
    _ => _pick(
      burmese,
      'Voice input is not available on this platform yet — type instead. '
          'Your words were not recorded or sent anywhere.',
      'ဒီစက်မှာ အသံမှတ်သားမှု မရသေးပါ — ရိုက်ပြီး ပြောပါ။ '
          'အသံကို မှတ်တမ်းတင်ခြင်း၊ ပို့ခြင်း မလုပ်ပါ။',
    ),
  };

  /// Plain explanation when screen attach cannot capture here.
  String screenUnavailableMessage({required bool burmese}) =>
      switch (platform) {
        AppPlatform.linux => _pick(
          burmese,
          'Screen attach on Linux goes through the local Go brain '
              '(which uses scrot). The brain is not reachable — start '
              'it first, and install scrot if the brain reports it '
              'missing. Nothing was attached or sent.',
          'Linux မှာ မျက်နှာပြင် တွဲတာက local Go brain ကနေ '
              'သွားပါတယ် (scrot သုံးပါတယ်)။ Brain ကို မရောက်ပါ — '
              'အရင် စပါ၊ brain က scrot မရှိဘူးပြောရင် ထည့်ပါ။ '
              'ဘာမှ မတွဲပါ၊ မပို့ပါ။',
        ),
        AppPlatform.ios => _pick(
          burmese,
          'Screen attach is not available on iOS in this version. '
              'Nothing was attached or sent. Type your request and use '
              'Dry-run or Guide — the steps are shown for you to follow.',
          'ဒီဗားရှင်းမှာ iOS အတွက် မျက်နှာပြင် တွဲလို့ မရပါ။ '
              'ဘာမှ မတွဲပါ၊ မပို့ပါ။ ရိုက်ပြီး Dry-run သို့မဟုတ် '
              'Guide သုံးပါ — အဆင့်တွေကို လိုက်လုပ်ဖို့ ပြပေးပါမယ်။',
        ),
        _ => _pick(
          burmese,
          'Screen attach is not available on this platform. '
              'Nothing was attached or sent.',
          'ဒီစက်မှာ မျက်နှာပြင် တွဲလို့ မရပါ။ ဘာမှ မတွဲပါ၊ မပို့ပါ။',
        ),
      };

  /// Plain explanation when a Background/Drive step cannot execute.
  String executionUnavailableMessage({required bool burmese}) =>
      switch (platform) {
        AppPlatform.linux => _pick(
          burmese,
          'Execution on Linux goes through the local Go brain (which '
              'uses xdotool). If the brain or xdotool is missing, the '
              'step reports that plainly and nothing is executed.',
          'Linux မှာ လုပ်ဆောင်တာက local Go brain ကနေ သွားပါတယ် '
              '(xdotool သုံးပါတယ်)။ Brain သို့မဟုတ် xdotool မရှိရင် '
              'အဆင့်က ရှင်းရှင်း ပြောပြီး ဘာမှ မလုပ်ပါ။',
        ),
        AppPlatform.ios => _pick(
          burmese,
          'iOS cannot control other apps, so Mm Freefall is guide-only '
              'on iOS: it plans the steps and shows them, and you do '
              'them yourself. Nothing was executed.',
          'iOS က တခြား app တွေကို ထိန်းချုပ်ခွင့် မပေးလို့ iOS မှာ '
              'Mm Freefall က လမ်းညွှန်ပဲ လုပ်ပါတယ်: အဆင့်တွေ ပြပေးပြီး '
              'ကိုယ်တိုင် လုပ်ရပါတယ်။ ဘာမှ မလုပ်ပါ။',
        ),
        _ => _pick(
          burmese,
          'Execution is not supported on this platform yet, so nothing '
              'was executed. Dry-run and Guide show the steps.',
          'ဒီစက်မှာ လုပ်ဆောင်လို့ မရသေးလို့ ဘာမှ မလုပ်ပါ။ '
              'Dry-run နဲ့ Guide က အဆင့်တွေ ပြပါတယ်။',
        ),
      };

  /// Plain explanation when "Speak results" cannot speak here.
  String ttsUnavailableMessage({required bool burmese}) => switch (platform) {
    AppPlatform.windows => _pick(
      burmese,
      'Speak results is not available on Windows in this version — '
          'the result is shown in the log instead. Nothing was spoken.',
      'ဒီဗားရှင်းမှာ Windows အတွက် ရလဒ် ဖတ်ပြလို့ မရပါ — '
          'ရလဒ်ကို မှတ်တမ်းမှာ ပြပါတယ်။ ဘာမှ မဖတ်ပြပါ။',
    ),
    AppPlatform.linux => _pick(
      burmese,
      'Speak results on Linux needs espeak-ng or spd-say installed, '
          'and neither was found — the result is shown in the log '
          'instead. Nothing was spoken.',
      'Linux မှာ ရလဒ် ဖတ်ပြဖို့ espeak-ng သို့မဟုတ် spd-say '
          'ထည့်ထားဖို့ လိုပြီး နှစ်ခုလုံး မတွေ့ပါ — ရလဒ်ကို '
          'မှတ်တမ်းမှာ ပြပါတယ်။ ဘာမှ မဖတ်ပြပါ။',
    ),
    AppPlatform.ios => _pick(
      burmese,
      'Speak results is not available on iOS in this version — '
          'the result is shown in the log instead. Nothing was spoken.',
      'ဒီဗားရှင်းမှာ iOS အတွက် ရလဒ် ဖတ်ပြလို့ မရပါ — '
          'ရလဒ်ကို မှတ်တမ်းမှာ ပြပါတယ်။ ဘာမှ မဖတ်ပြပါ။',
    ),
    _ => _pick(
      burmese,
      'Speak results is not available on this platform yet — '
          'the result is shown in the log instead. Nothing was spoken.',
      'ဒီစက်မှာ ရလဒ် ဖတ်ပြလို့ မရသေးပါ — ရလဒ်ကို မှတ်တမ်းမှာ '
          'ပြပါတယ်။ ဘာမှ မဖတ်ပြပါ။',
    ),
  };

  /// Why an executing mode is disabled here, or null when it is not.
  String? modeDisabledReason(AgentMode mode, {required bool burmese}) {
    if (modeAllowed(mode)) return null;
    return executionUnavailableMessage(burmese: burmese);
  }

  /// A short platform-limit note for the home screen, or null when the
  /// platform has no limit worth a standing card (Android, macOS,
  /// Windows — Windows voice explains its brain/whisper need on Talk).
  /// Linux keeps its card: screen/exec/voice all need local tools.
  String? platformLimitNote({required bool burmese}) => switch (platform) {
    AppPlatform.linux => _pick(
      burmese,
      'Linux: Dry-run, Guide, planning and instant commands work. '
          'Screen attach and Background/Drive execution go through '
          'the local Go brain (needs scrot and xdotool installed; '
          'missing tools are reported plainly, never pretended). '
          'Voice records with arecord (alsa-utils) or parecord and '
          'is transcribed by local whisper through the brain. Speak '
          'results can use espeak-ng or spd-say if installed.',
      'Linux: Dry-run, Guide, အစီအစဉ်ချတာနဲ့ အမြန်အမိန့်တွေ '
          'အလုပ်လုပ်ပါတယ်။ မျက်နှာပြင် တွဲတာနဲ့ Background/Drive '
          'လုပ်ဆောင်တာက local Go brain ကနေ သွားပါတယ် (scrot နဲ့ '
          'xdotool ထည့်ထားဖို့ လိုပါတယ်၊ မရှိရင် ရှင်းရှင်း '
          'ပြောပါမယ်)။ အသံကို arecord (alsa-utils) သို့မဟုတ် '
          'parecord နဲ့ မှတ်တမ်းတင်ပြီး brain ကနေ local whisper '
          'နဲ့ စာသားပြောင်းပါတယ်။ ရလဒ် '
          'ဖတ်ပြတာက espeak-ng သို့မဟုတ် spd-say ရှိရင် ရပါတယ်။',
    ),
    AppPlatform.ios => _pick(
      burmese,
      'iOS is guide-only: iOS cannot control other apps, so '
          'Background and Drive are disabled. Dry-run and Guide plan '
          'the steps and show them for you to follow; typing, instant '
          'commands and the planners work. Voice and screen attach '
          'are not available in this version.',
      'iOS က လမ်းညွှန်ပဲ ရပါတယ်: iOS က တခြား app တွေကို '
          'ထိန်းချုပ်ခွင့် မပေးလို့ Background နဲ့ Drive ကို '
          'ပိတ်ထားပါတယ်။ Dry-run နဲ့ Guide က အဆင့်တွေ ပြပေးပြီး '
          'ကိုယ်တိုင် လိုက်လုပ်ရပါတယ်။ ရိုက်တာ၊ အမြန်အမိန့်နဲ့ '
          'အစီအစဉ်ချတာက အလုပ်လုပ်ပါတယ်။ အသံနဲ့ မျက်နှာပြင် '
          'တွဲတာက ဒီဗားရှင်းမှာ မရပါ။',
    ),
    AppPlatform.other => _pick(
      burmese,
      'This platform is guide-only: Dry-run and Guide plan the steps '
          'and show them. Voice, screen attach and execution are not '
          'available here.',
      'ဒီစက်က လမ်းညွှန်ပဲ ရပါတယ်: Dry-run နဲ့ Guide က အဆင့်တွေ '
          'ပြပေးပါတယ်။ အသံ၊ မျက်နှာပြင် တွဲတာနဲ့ လုပ်ဆောင်တာက '
          'ဒီမှာ မရပါ။',
    ),
    _ => null,
  };
}
