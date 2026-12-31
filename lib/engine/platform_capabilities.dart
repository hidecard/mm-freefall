import 'dart:io';

import '../models/action.dart';

/// The platform this build is running on, as far as Mm Freefall's
/// capabilities care. Kept separate from `dart:io`'s [Platform] so the
/// matrix below is pure and unit-testable for every platform, including
/// ones the test host is not.
enum AppPlatform { android, ios, macos, windows, linux, other }

/// What Mm Freefall can honestly do on one platform (v0.4.0).
///
/// This is the single source of truth the UI, voice input, screen
/// capture and the executor consult, so no surface promises something
/// another surface then fails at:
///
/// | platform | voice | screen attach | Background/Drive |
/// |----------|-------|---------------|------------------|
/// | Android  | native recognizer | on-device consent capture | accessibility service |
/// | macOS    | native recognizer | via Go brain | via Go brain |
/// | Windows  | not wired | via Go brain | via Go brain |
/// | Linux    | not wired | via Go brain, but the brain's Linux capturer is unsupported yet | via Go brain, but the brain's Linux executor is unsupported yet |
/// | iOS      | not wired | unavailable | guide-only: iOS cannot control other apps |
/// | other    | not wired | unavailable | guide-only (safe default) |
///
/// Dry-run, Guide, the planners (Demo/provider) and instant commands
/// work on every platform. Nothing here fakes a capability: an
/// unavailable feature says so plainly, in English and Burmese.
class PlatformCapabilities {
  const PlatformCapabilities._({
    required this.platform,
    required this.voiceNativeWired,
    required this.screenAttachSupported,
    required this.screenViaBrain,
    required this.executionSupported,
    required this.guideOnly,
  });

  factory PlatformCapabilities.forPlatform(AppPlatform platform) =>
      switch (platform) {
        AppPlatform.android => const PlatformCapabilities._(
          platform: AppPlatform.android,
          voiceNativeWired: true,
          screenAttachSupported: true,
          screenViaBrain: false,
          executionSupported: true,
          guideOnly: false,
        ),
        AppPlatform.macos => const PlatformCapabilities._(
          platform: AppPlatform.macos,
          voiceNativeWired: true,
          screenAttachSupported: true,
          screenViaBrain: true,
          executionSupported: true,
          guideOnly: false,
        ),
        AppPlatform.windows => const PlatformCapabilities._(
          platform: AppPlatform.windows,
          voiceNativeWired: false,
          screenAttachSupported: true,
          screenViaBrain: true,
          executionSupported: true,
          guideOnly: false,
        ),
        // Linux (v0.4.0): the app runs, and Dry-run/Guide/planner/
        // instant commands work. Voice has no native recognizer wired.
        // Screen and execution go through the local Go brain, whose
        // Linux capturer and executor are honestly unsupported yet, so
        // both report that plainly instead of pretending. Modes stay
        // selectable so the day the brain gains a Linux executor, only
        // these flags flip.
        AppPlatform.linux => const PlatformCapabilities._(
          platform: AppPlatform.linux,
          voiceNativeWired: false,
          screenAttachSupported: false,
          screenViaBrain: true,
          executionSupported: false,
          guideOnly: false,
        ),
        // iOS (v0.4.0) is guide-only by platform design: iOS does not
        // let one app click, type or scroll inside other apps, so
        // Background/Drive are disabled rather than faked. No native
        // speech recognizer is wired and screen attach is unavailable;
        // typing, instant commands, the planners and Guide steps work.
        AppPlatform.ios => const PlatformCapabilities._(
          platform: AppPlatform.ios,
          voiceNativeWired: false,
          screenAttachSupported: false,
          screenViaBrain: false,
          executionSupported: false,
          guideOnly: true,
        ),
        AppPlatform.other => const PlatformCapabilities._(
          platform: AppPlatform.other,
          voiceNativeWired: false,
          screenAttachSupported: false,
          screenViaBrain: false,
          executionSupported: false,
          guideOnly: true,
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
  /// macOS). Elsewhere Talk explains plainly and the user types.
  final bool voiceNativeWired;

  /// "Attach screen" can really capture one frame here. On Linux this
  /// is false for now even though [screenViaBrain] is true: the route
  /// exists, the brain's Linux capturer does not yet.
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

  bool get isLinux => platform == AppPlatform.linux;
  bool get isIos => platform == AppPlatform.ios;

  /// Whether "Attach screen" should even attempt a capture. True on
  /// Linux (the brain answers with its own plain unsupported message);
  /// false where there is no route at all (iOS, other), so the app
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
    AppPlatform.windows => _pick(
      burmese,
      'Voice input is not available on Windows in this version — '
          'type your request instead. Nothing was recorded.',
      'ဒီဗားရှင်းမှာ Windows အတွက် အသံထည့်လို့ မရသေးပါ — '
          'ရိုက်ပြီး ပြောပါ။ အသံကို မှတ်တမ်းမတင်ပါ။',
    ),
    AppPlatform.linux => _pick(
      burmese,
      'Voice input is not available on Linux in this version — '
          'type your request instead. Nothing was recorded.',
      'ဒီဗားရှင်းမှာ Linux အတွက် အသံထည့်လို့ မရသေးပါ — '
          'ရိုက်ပြီး ပြောပါ။ အသံကို မှတ်တမ်းမတင်ပါ။',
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
          'Screen attach is not supported on Linux yet: capture goes '
              'through the local Go brain, and the brain has no Linux '
              'screen capturer in this version. Nothing was attached '
              'or sent. Typing, instant commands and planning still work.',
          'Linux မှာ မျက်နှာပြင် တွဲလို့ မရသေးပါ: ဖမ်းတာက local Go '
              'brain ကနေ သွားပြီး ဒီဗားရှင်းမှာ brain အတွက် Linux '
              'screen capturer မရှိသေးပါ။ ဘာမှ မတွဲပါ၊ မပို့ပါ။ '
              'ရိုက်တာ၊ အမြန်အမိန့်နဲ့ အစီအစဉ်ချတာက အလုပ်လုပ်ပါတယ်။',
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
          'Execution is not supported on Linux yet: steps run through '
              'the local Go brain, and the brain has no Linux executor '
              'in this version, so nothing was executed. Dry-run and '
              'Guide show the steps here; use macOS, Windows or Android '
              'to carry them out.',
          'Linux မှာ လုပ်ဆောင်လို့ မရသေးပါ: အဆင့်တွေက local Go '
              'brain ကနေ သွားပြီး ဒီဗားရှင်းမှာ brain အတွက် Linux '
              'executor မရှိသေးလို့ ဘာမှ မလုပ်ပါ။ Dry-run နဲ့ Guide က '
              'အဆင့်တွေ ပြပါတယ်။ လုပ်ဆောင်ဖို့ macOS, Windows '
              'သို့မဟုတ် Android သုံးပါ။',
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

  /// Why an executing mode is disabled here, or null when it is not.
  String? modeDisabledReason(AgentMode mode, {required bool burmese}) {
    if (modeAllowed(mode)) return null;
    return executionUnavailableMessage(burmese: burmese);
  }

  /// A short platform-limit note for the home screen, or null when the
  /// platform has no limit worth a standing card (Android, macOS,
  /// Windows — Windows voice already explains itself on Talk).
  String? platformLimitNote({required bool burmese}) => switch (platform) {
    AppPlatform.linux => _pick(
      burmese,
      'Linux: Dry-run, Guide, planning and instant commands work. '
          'Voice is not wired yet, and screen attach and execution go '
          'through the local Go brain, whose Linux screen capturer and '
          'executor are not supported yet — those steps say so plainly '
          'instead of pretending.',
      'Linux: Dry-run, Guide, အစီအစဉ်ချတာနဲ့ အမြန်အမိန့်တွေ '
          'အလုပ်လုပ်ပါတယ်။ အသံ မရသေးပါ။ မျက်နှာပြင် တွဲတာနဲ့ '
          'လုပ်ဆောင်တာက local Go brain ကနေ သွားပြီး Linux အတွက် '
          'မရသေးလို့ အဲဒီအဆင့်တွေက ဟန်မဆောင်ဘဲ ရှင်းရှင်း ပြောပါမယ်။',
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
