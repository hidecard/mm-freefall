import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/action.dart';
import 'app_notes.dart';
import 'continuous_screen.dart';
import 'routines.dart';
import 'screen_privacy.dart';

/// Everything the app persists between launches (v0.2.0).
class PersistedSettings {
  const PersistedSettings({
    required this.provider,
    this.sendScreenToModel = false,
    this.screenConsentGiven = false,
    this.appNotes = const [],
    this.askModelToDecide = false,
    this.customPackText = '',
    this.speakResults = false,
    this.continuousScreenInLive = false,
    this.continuousIntervalSeconds =
        ContinuousScreenCapture.defaultIntervalSeconds,
    this.privateMode = false,
    this.excludedApps = const [],
    this.autoCheckUpdates = false,
    this.saveRunHistory = false,
    this.autoStartBrain = false,
    this.routines = const [],
    this.autoMinimizeInBackground = false,
    this.floatingCompanion = false,
    this.firstRunDemoTried = false,
    this.firstRunProviderSetupDone = false,
    this.firstRunVoiceTestHeard = false,
    this.firstRunChecklistDismissed = false,
  });

  final ProviderSettings provider;

  /// "Send screen to model" toggle. Default OFF.
  final bool sendScreenToModel;

  /// First-time screen-send consent dialog was accepted.
  final bool screenConsentGiven;

  /// Per-app notes (v0.3.0). Guidance for the planner only; they
  /// never disable a safety confirmation.
  final List<AppNote> appNotes;

  /// "Ask model to decide" toggle (v0.3.0). Default OFF: the offline
  /// heuristic decides each step.
  final bool askModelToDecide;

  /// The user's imported custom instant pack, as the raw text they
  /// pasted (v0.4.0). '' when no pack is imported. It is re-validated
  /// by CustomPackParser on load, so a stored pack can never contain
  /// a risky action even if the stored text was tampered with.
  final String customPackText;

  /// "Speak results" toggle (v0.5.0). Default OFF: only the final
  /// run / live-turn summary is spoken, in the UI language, and only
  /// where a real speech route exists (see PlatformCapabilities).
  final bool speakResults;

  /// "Continuous screen in Live" toggle (v0.6.0). Default OFF.
  /// Only takes effect in a live session with "Send screen to
  /// model" also on and private mode off.
  final bool continuousScreenInLive;

  /// Continuous capture interval in seconds (v0.6.0): 3, 5 or 10.
  final int continuousIntervalSeconds;

  /// Private mode (v0.6.0). Default OFF. When on, no screen is
  /// attached, continuously captured, or sent to the planner;
  /// instant commands and Demo still work.
  final bool privateMode;

  /// Per-app screen exclusions (v0.6.0): app names whose screen is
  /// never attached to a planner request.
  final List<String> excludedApps;

  /// "Check for updates on start" toggle (v0.7.0). Default OFF:
  /// no GitHub request is made until the user taps the manual
  /// "Check for updates" button or turns this on. Either way the
  /// check only reads the latest release tag — nothing is ever
  /// downloaded or installed automatically.
  final bool autoCheckUpdates;

  /// "Save run history" toggle (v0.8.0). Default OFF (opt-in):
  /// only when on are the last 20 runs kept in secure storage,
  /// redacted, with no screen image and no API key.
  final bool saveRunHistory;

  /// "Start brain automatically" toggle (v0.8.0, desktop).
  /// Default OFF: only when on does the app launch a bundled
  /// `mm-freefall-brain` found beside the executable, and stop
  /// that same process when the app closes.
  final bool autoStartBrain;

  /// Saved routines (v1.1.0): named instant/Demo command lists.
  /// Re-validated on load (Routines.decodeList), so a stored
  /// routine can never contain a password step even if the stored
  /// text was tampered with. Running one still goes through the
  /// mode rules and the safety gate on every step.
  final List<Routine> routines;

  /// "Auto-minimize in Background mode" toggle (v1.1.0, Android).
  /// Default OFF, and turning it on asks for consent first. When
  /// on, a Background-mode run sends Mm Freefall to the back
  /// (moveTaskToBack) before its steps — except when a step needs
  /// a confirmation dialog, which must stay reachable.
  final bool autoMinimizeInBackground;

  /// "Floating companion" toggle (v1.2.0, Android). Default OFF.
  /// The small parachute/status overlay is drawn only while this
  /// is on AND Android's "draw over other apps" permission is
  /// granted; losing the permission removes it at once.
  final bool floatingCompanion;

  /// First-run checklist flags (v1.3.0). Only "the user did this"
  /// facts are persisted; accessibility/overlay/routine steps are
  /// derived live from real state, so they can never claim done
  /// after a permission is revoked or a routine deleted.
  final bool firstRunDemoTried;
  final bool firstRunProviderSetupDone;
  final bool firstRunVoiceTestHeard;

  /// The welcome/checklist card was dismissed. The status
  /// dashboard can bring it back; dismissing never marks steps
  /// done.
  final bool firstRunChecklistDismissed;

  PersistedSettings copyWith({
    ProviderSettings? provider,
    bool? sendScreenToModel,
    bool? screenConsentGiven,
    List<AppNote>? appNotes,
    bool? askModelToDecide,
    String? customPackText,
    bool? speakResults,
    bool? continuousScreenInLive,
    int? continuousIntervalSeconds,
    bool? privateMode,
    List<String>? excludedApps,
    bool? autoCheckUpdates,
    bool? saveRunHistory,
    bool? autoStartBrain,
    List<Routine>? routines,
    bool? autoMinimizeInBackground,
    bool? floatingCompanion,
    bool? firstRunDemoTried,
    bool? firstRunProviderSetupDone,
    bool? firstRunVoiceTestHeard,
    bool? firstRunChecklistDismissed,
  }) => PersistedSettings(
    provider: provider ?? this.provider,
    sendScreenToModel: sendScreenToModel ?? this.sendScreenToModel,
    screenConsentGiven: screenConsentGiven ?? this.screenConsentGiven,
    appNotes: appNotes ?? this.appNotes,
    askModelToDecide: askModelToDecide ?? this.askModelToDecide,
    customPackText: customPackText ?? this.customPackText,
    speakResults: speakResults ?? this.speakResults,
    continuousScreenInLive:
        continuousScreenInLive ?? this.continuousScreenInLive,
    continuousIntervalSeconds:
        continuousIntervalSeconds ?? this.continuousIntervalSeconds,
    privateMode: privateMode ?? this.privateMode,
    excludedApps: excludedApps ?? this.excludedApps,
    autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
    saveRunHistory: saveRunHistory ?? this.saveRunHistory,
    autoStartBrain: autoStartBrain ?? this.autoStartBrain,
    routines: routines ?? this.routines,
    autoMinimizeInBackground:
        autoMinimizeInBackground ?? this.autoMinimizeInBackground,
    floatingCompanion: floatingCompanion ?? this.floatingCompanion,
    firstRunDemoTried: firstRunDemoTried ?? this.firstRunDemoTried,
    firstRunProviderSetupDone:
        firstRunProviderSetupDone ?? this.firstRunProviderSetupDone,
    firstRunVoiceTestHeard:
        firstRunVoiceTestHeard ?? this.firstRunVoiceTestHeard,
    firstRunChecklistDismissed:
        firstRunChecklistDismissed ?? this.firstRunChecklistDismissed,
  );
}

class SettingsStoreException implements Exception {
  SettingsStoreException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Persistence abstraction so the UI and tests never depend directly on
/// the secure-storage plugin.
abstract class SettingsStore {
  /// Returns null when nothing was saved yet.
  Future<PersistedSettings?> load();
  Future<void> save(PersistedSettings settings);

  /// Removes only the saved API key, keeping provider/model choices.
  Future<void> clearSavedKey();
}

/// OS secure storage via flutter_secure_storage: Android Keystore-backed
/// encrypted storage, macOS/iOS Keychain, Windows DPAPI-backed storage,
/// Linux libsecret (GNOME Keyring / KWallet via the Secret Service).
/// The API key is never logged and never written anywhere else.
class SecureSettingsStore implements SettingsStore {
  SecureSettingsStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _kKind = 'provider_kind';
  static const _kBaseUrl = 'provider_base_url';
  static const _kModel = 'provider_model';
  static const _kApiKey = 'provider_api_key';
  static const _kSendScreen = 'send_screen_to_model';
  static const _kScreenConsent = 'screen_consent_given';
  static const _kAppNotes = 'app_notes';
  static const _kAskModelDecide = 'ask_model_to_decide';
  static const _kCustomPack = 'custom_instant_pack';
  static const _kSpeakResults = 'speak_results';
  static const _kContinuousScreen = 'continuous_screen_in_live';
  static const _kContinuousInterval = 'continuous_interval_seconds';
  static const _kPrivateMode = 'private_mode';
  static const _kExcludedApps = 'excluded_apps';
  static const _kAutoCheckUpdates = 'auto_check_updates';
  static const _kSaveRunHistory = 'save_run_history';
  static const _kAutoStartBrain = 'auto_start_brain';
  static const _kRoutines = 'routines';
  static const _kAutoMinimize = 'auto_minimize_in_background';
  static const _kFloatingCompanion = 'floating_companion';
  static const _kFirstRunDemoTried = 'first_run_demo_tried';
  static const _kFirstRunProviderSetupDone = 'first_run_provider_setup_done';
  static const _kFirstRunVoiceTestHeard = 'first_run_voice_test_heard';
  static const _kFirstRunChecklistDismissed = 'first_run_checklist_dismissed';

  /// Pure encode step (unit-tested): settings -> key/value map.
  static Map<String, String> encode(PersistedSettings settings) => {
    _kKind: settings.provider.kind.name,
    _kBaseUrl: settings.provider.baseUrl,
    _kModel: settings.provider.model,
    _kApiKey: settings.provider.apiKey,
    _kSendScreen: settings.sendScreenToModel.toString(),
    _kScreenConsent: settings.screenConsentGiven.toString(),
    _kAppNotes: AppNotes.encodeList(settings.appNotes),
    _kAskModelDecide: settings.askModelToDecide.toString(),
    _kCustomPack: settings.customPackText,
    _kSpeakResults: settings.speakResults.toString(),
    _kContinuousScreen: settings.continuousScreenInLive.toString(),
    _kContinuousInterval: ContinuousScreenCapture.sanitizeIntervalSeconds(
      settings.continuousIntervalSeconds,
    ).toString(),
    _kPrivateMode: settings.privateMode.toString(),
    _kExcludedApps: ScreenPrivacy.encodeList(settings.excludedApps),
    _kAutoCheckUpdates: settings.autoCheckUpdates.toString(),
    _kSaveRunHistory: settings.saveRunHistory.toString(),
    _kAutoStartBrain: settings.autoStartBrain.toString(),
    _kRoutines: Routines.encodeList(settings.routines),
    _kAutoMinimize: settings.autoMinimizeInBackground.toString(),
    _kFloatingCompanion: settings.floatingCompanion.toString(),
    _kFirstRunDemoTried: settings.firstRunDemoTried.toString(),
    _kFirstRunProviderSetupDone: settings.firstRunProviderSetupDone.toString(),
    _kFirstRunVoiceTestHeard: settings.firstRunVoiceTestHeard.toString(),
    _kFirstRunChecklistDismissed: settings.firstRunChecklistDismissed
        .toString(),
  };

  /// Pure decode step (unit-tested). Returns null when nothing was saved;
  /// unknown provider kinds fall back to Demo rather than crashing.
  static PersistedSettings? decode(Map<String, String?> values) {
    if (values.values.every((v) => v == null)) return null;
    final kind = ProviderKind.values.firstWhere(
      (k) => k.name == values[_kKind],
      orElse: () => ProviderKind.demo,
    );
    final defaults = ProviderSettings.defaultsFor(kind);
    return PersistedSettings(
      provider: ProviderSettings(
        kind: kind,
        baseUrl: values[_kBaseUrl] ?? defaults.baseUrl,
        model: values[_kModel] ?? defaults.model,
        apiKey: values[_kApiKey] ?? '',
      ),
      sendScreenToModel: values[_kSendScreen] == 'true',
      screenConsentGiven: values[_kScreenConsent] == 'true',
      appNotes: AppNotes.decodeList(values[_kAppNotes]),
      askModelToDecide: values[_kAskModelDecide] == 'true',
      customPackText: values[_kCustomPack] ?? '',
      speakResults: values[_kSpeakResults] == 'true',
      continuousScreenInLive: values[_kContinuousScreen] == 'true',
      continuousIntervalSeconds:
          ContinuousScreenCapture.sanitizeIntervalSeconds(
            int.tryParse(values[_kContinuousInterval] ?? ''),
          ),
      privateMode: values[_kPrivateMode] == 'true',
      excludedApps: ScreenPrivacy.decodeList(values[_kExcludedApps]),
      autoCheckUpdates: values[_kAutoCheckUpdates] == 'true',
      saveRunHistory: values[_kSaveRunHistory] == 'true',
      autoStartBrain: values[_kAutoStartBrain] == 'true',
      routines: Routines.decodeList(values[_kRoutines]),
      autoMinimizeInBackground: values[_kAutoMinimize] == 'true',
      floatingCompanion: values[_kFloatingCompanion] == 'true',
      firstRunDemoTried: values[_kFirstRunDemoTried] == 'true',
      firstRunProviderSetupDone: values[_kFirstRunProviderSetupDone] == 'true',
      firstRunVoiceTestHeard: values[_kFirstRunVoiceTestHeard] == 'true',
      firstRunChecklistDismissed:
          values[_kFirstRunChecklistDismissed] == 'true',
    );
  }

  @override
  Future<PersistedSettings?> load() async {
    try {
      final values = <String, String?>{};
      for (final key in encode(
        const PersistedSettings(provider: ProviderSettings()),
      ).keys) {
        values[key] = await _storage.read(key: key);
      }
      return decode(values);
    } catch (e) {
      throw SettingsStoreException(
        'Saved settings could not be read from secure storage. '
        'Starting with defaults; nothing was changed.',
      );
    }
  }

  @override
  Future<void> save(PersistedSettings settings) async {
    try {
      for (final entry in encode(settings).entries) {
        await _storage.write(key: entry.key, value: entry.value);
      }
    } catch (e) {
      throw SettingsStoreException(
        'Settings could not be saved to secure storage, so they are '
        'kept in memory only for this session.',
      );
    }
  }

  @override
  Future<void> clearSavedKey() async {
    try {
      await _storage.delete(key: _kApiKey);
    } catch (e) {
      throw SettingsStoreException(
        'The saved API key could not be removed from secure storage.',
      );
    }
  }
}

/// In-memory store: used as the fallback when secure storage is
/// unavailable on a platform, and as the fake in tests.
class MemorySettingsStore implements SettingsStore {
  PersistedSettings? _saved;

  @override
  Future<PersistedSettings?> load() async => _saved;

  @override
  Future<void> save(PersistedSettings settings) async => _saved = settings;

  @override
  Future<void> clearSavedKey() async {
    final current = _saved;
    if (current == null) return;
    _saved = current.copyWith(provider: current.provider.copyWith(apiKey: ''));
  }
}
