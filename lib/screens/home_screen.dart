import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/accessibility_status.dart';
import '../engine/android_companion.dart';
import '../engine/app_notes.dart';
import '../engine/brain_status.dart';
import '../engine/bench.dart';
import '../engine/continuous_screen.dart';
import '../engine/coordinate_scaler.dart';
import '../engine/decider.dart';
import '../engine/diagnostics.dart';
import '../engine/executor.dart';
import '../engine/first_run_checklist.dart';
import '../engine/frame_signature.dart';
import '../engine/live_session.dart';
import '../engine/packs.dart';
import '../engine/platform_capabilities.dart';
import '../engine/instant_commands.dart';
import '../engine/provider_planner.dart';
import '../engine/provider_setup.dart';
import '../engine/routines.dart';
import '../engine/run_history.dart';
import '../engine/safety_gate.dart';
import '../engine/screen_privacy.dart';
import '../engine/screen_capture.dart';
import '../engine/settings_store.dart';
import '../engine/tts.dart';
import '../engine/update_check.dart';
import '../engine/voice_input.dart';
import '../models/action.dart';
import '../models/screen_frame.dart';
import '../models/strings.dart';
import '../widgets/accessibility_card.dart';
import '../widgets/companion_overlay.dart';
import '../widgets/status_dashboard.dart';
import '../widgets/update_dialog.dart';
import 'history_screen.dart';
import 'provider_wizard_screen.dart';
import 'settings_screen.dart';

/// Planner call shape (ProviderPlanner.plan), injectable for tests
/// so screen-privacy / coordinate-scaling paths can be exercised
/// without a real provider HTTP call.
typedef PlannerFn =
    Future<List<AgentAction>> Function(
      String request,
      ProviderSettings settings, {
      ScreenFrame? screen,
      List<AppNote> notes,
      void Function(String note)? onNote,
    });

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.store,
    this.voice,
    this.screenCapture,
    this.providerDecideOverride,
    this.plannerOverride,
    this.capabilities,
    this.tts,
    this.updateChecker,
    this.historyStore,
    this.brainChecker,
    this.brainLauncher,
    this.accessibilityChecker,
    this.providerTester,
    this.androidCompanion,
  });

  /// Injectable for tests; defaults are the real secure store, native
  /// voice recognizer and one-shot screen capture.
  final SettingsStore? store;
  final VoiceInput? voice;
  final ScreenCapture? screenCapture;

  /// Test seam for the optional provider decider; null uses the real
  /// provider call.
  final ProviderDecideFn? providerDecideOverride;

  /// Test seam for the planner; null uses the real provider call.
  final PlannerFn? plannerOverride;

  /// Platform capability matrix; defaults to the running platform.
  /// Injectable so iOS guide-only / Linux limits are widget-testable
  /// on any host.
  final PlatformCapabilities? capabilities;

  /// "Speak results" speech output; injectable for tests.
  final SpeechOutput? tts;

  /// Update checker for the opt-in auto-check on start (v0.7.0,
  /// default OFF); injectable for tests.
  final UpdateChecker? updateChecker;

  /// Run-history store (v0.8.0); injectable for tests. Defaults to
  /// secure storage (memory when the settings store is memory).
  final RunHistoryStore? historyStore;

  /// Desktop brain health checker / launcher (v0.8.0); injectable
  /// for tests so no real brain or binary is needed.
  final BrainStatusChecker? brainChecker;
  final BrainLauncher? brainLauncher;

  /// Android accessibility status/settings (v1.0.0); injectable
  /// for tests so no real Android settings are needed.
  final AccessibilityChecker? accessibilityChecker;

  /// Provider connection tester for the setup wizard (v1.0.0);
  /// injectable for tests.
  final ProviderConnectionTester? providerTester;

  /// Android background/companion routes (auto-minimize, overlay
  /// permission, floating companion, routine reminders);
  /// injectable for tests.
  final AndroidCompanion? androidCompanion;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _askController = TextEditingController();
  final _askFocus = FocusNode();
  final _instant = const InstantCommands();
  final _gate = const SafetyGate();
  final _planner = const ProviderPlanner();
  late final AgentExecutor _executor;
  late final PlatformCapabilities _caps;
  late final VoiceInput _voice;
  late final ScreenCapture _screenCapture;
  late final SpeechOutput _tts;
  late SettingsStore _store;

  // Voice (push-to-talk; final text fills the box, user taps Run).
  final _transcript = VoiceTranscript();
  StreamSubscription<VoiceEvent>? _voiceSub;
  bool _listening = false;
  bool _transcribing = false;
  String? _voiceStatus;
  // Native voice diagnostics line (v1.0.1), refreshed before a
  // diagnostics copy/view; null off Android / when unavailable.
  String? _voiceDiagnosticsLine;
  VoiceDiagnostics? _voiceDiagnostics;

  // Screen attach (one-shot, opt-in send, preview before send).
  final _screen = ScreenAttachState();
  String? _storageNote;

  AgentMode _mode = AgentMode.dryRun;
  // First-open default follows the device locale (v0.9.1): a
  // Burmese phone starts in Burmese; the toggle still switches.
  bool _burmese = false;
  ProviderSettings _settings = const ProviderSettings();
  final List<StepLogEntry> _log = [];
  AgentAction? _lastAction;
  AgentAction? _previewAction;
  bool _running = false;
  bool _stopRequested = false;

  // v0.3.0: per-app notes, decider toggle, bench, pause, live session.
  List<AppNote> _notes = const [];
  bool _askModelToDecide = false;
  bool _speakResults = false;
  CustomInstantPack? _customPack;
  String _customPackText = '';
  RunBench? _lastBench;
  String? _lastRequest;
  bool _paused = false;
  String _pauseReason = 'input';
  final _escTracker = EscTwiceTracker();
  final _clock = BenchClock();
  final _live = LiveSession();
  final _frameGate = FrameChangeGate();
  String? _liveStatus;
  Completer<String?>? _liveVoiceCompleter;
  Completer<String?>? _liveTypedCompleter;
  // A voice error mid-live-turn switches that turn to typed input
  // instead of ending (or hanging) the session (v0.9.1).
  bool _liveVoiceErrorFallback = false;
  // "See it work" always plans with the offline Demo planner, even
  // when a real provider is saved (v0.9.1).
  bool _seeItWorkDemo = false;
  DateTime? _frameCapturedAt;
  // First-run checklist (v1.3.0): persisted "did it" flags;
  // accessibility/overlay/routine steps derive from live state.
  bool _firstRunDemoTried = false;
  bool _firstRunProviderSetupDone = false;
  bool _firstRunVoiceTestHeard = false;
  bool _checklistDismissed = false;
  bool _hadSavedSettings = false;
  final _routinesKey = GlobalKey();

  // v0.6.0: continuous screen in Live, private mode, exclusions.
  bool _continuousEnabled = false;
  int _continuousIntervalSeconds =
      ContinuousScreenCapture.defaultIntervalSeconds;
  bool _privateMode = false;
  List<String> _excludedApps = const [];
  bool _autoCheckUpdates = false;
  bool _autoUpdateChecked = false;

  // v0.8.0: run history (opt-in, default OFF) + desktop brain status.
  bool _saveRunHistory = false;
  bool _autoStartBrain = false;
  List<RunHistoryEntry> _historyEntries = const [];
  late RunHistoryStore _historyStore;
  late final BrainStatusChecker _brainChecker;
  late final BrainLauncher _brainLauncher;
  BrainHealth _brainHealth = const BrainHealth(BrainHealthStatus.checking);
  bool _brainChecking = false;
  bool _brainStarting = false;
  String? _brainLaunchDetail;
  bool _appBackgrounded = false;

  // v1.0.0: Android accessibility onboarding status.
  AccessibilityStatus _accessibilityStatus =
      const AccessibilityStatus.unknown();
  bool _accessibilityChecking = false;

  AccessibilityChecker get _accessibilityChecker =>
      widget.accessibilityChecker ?? AccessibilityChecker();

  // v1.1.0: routines, Android auto-minimize + overlay status.
  // v1.2.0: floating companion overlay + routine reminders.
  List<Routine> _routines = const [];
  bool _autoMinimizeInBackground = false;
  bool _floatingCompanion = false;
  bool _overlayShowing = false;
  OverlayPermissionState _overlayState = OverlayPermissionState.unknown;
  bool _overlayChecking = false;
  Timer? _dueTimer;

  // v1.2.0: one-tap voice diagnostics test. While active, voice
  // events feed the test result only — never the ask box, never
  // a live turn, nothing runs.
  bool _voiceTestActive = false;
  String? _voiceTestResult;
  String? _voiceTestExportLine;
  VoiceDiagnostics? _voiceTestDiagnostics;
  Timer? _voiceTestTimer;

  /// This run sent the app to the back (auto-minimize); when the
  /// user returns, a plain note says what happened and where Stop
  /// and the log are. Cleared once shown.
  bool _returnNotePending = false;

  late final AndroidCompanion _companion;

  AndroidCompanion get _androidCompanion => _companion;

  bool get _isAndroid => _caps.platform == AppPlatform.android;

  /// Continuous capture was started (or attempted) for the current
  /// live session. While true, live turns take the pending
  /// continuous frame instead of capturing per turn — including
  /// after a capture failure, so a denied consent is never
  /// re-prompted every turn.
  bool _continuousForSession = false;
  bool _continuousCountsLogged = false;
  late final ContinuousScreenCapture _continuous;

  /// Companion preview reference size after coordinate rescaling:
  /// display space when known, else the frame size.
  double? _previewReferenceWidth;
  double? _previewReferenceHeight;
  final Set<AgentMode> _consented = {};

  AppStrings get _s => AppStrings(burmese: _burmese);

  @override
  void initState() {
    super.initState();
    _burmese = VoiceInput.initialBurmeseForLocale(
      WidgetsBinding.instance.platformDispatcher.locale.languageCode,
    );
    _caps = widget.capabilities ?? PlatformCapabilities.current();
    _mode = _caps.coerceMode(_mode);
    _voice = widget.voice ?? VoiceInput(capabilities: _caps);
    _screenCapture = widget.screenCapture ?? ScreenCapture(capabilities: _caps);
    _executor = AgentExecutor(capabilities: _caps);
    _tts = widget.tts ?? SpeechOutput(capabilities: _caps);
    _store = widget.store ?? SecureSettingsStore();
    _historyStore =
        widget.historyStore ??
        (widget.store is MemorySettingsStore
            ? MemoryRunHistoryStore()
            : SecureRunHistoryStore());
    _brainChecker = widget.brainChecker ?? BrainStatusChecker();
    _brainLauncher = widget.brainLauncher ?? BrainLauncher(capabilities: _caps);
    _companion = widget.androidCompanion ?? AndroidCompanion();
    _companion.onOverlayStopRequested = _onOverlayStopRequested;
    _companion.onOverlayPermissionLost = _onOverlayPermissionLost;
    if (_isAndroid) _companion.listenForOverlayEvents();
    _continuous = ContinuousScreenCapture(
      capture: () => _screenCapture.captureContinuousFrame(),
      canCapture: _canCaptureContinuous,
      onError: (error) {
        // One plain log line, then continuous capture stays off
        // for this session (no re-prompting every interval).
        unawaited(_screenCapture.stopContinuousSession());
        _addLog(
          const AgentAction(kind: ActionKind.note, label: 'Continuous screen'),
          StepStatus.failed,
          'Continuous screen capture stopped: $error '
          'The live session continues without screen frames.',
        );
      },
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
    WidgetsBinding.instance.addObserver(this);
    // Platforms with a voice route (native recognizer, or
    // Windows/Linux record + local whisper via the brain) deliver
    // events; elsewhere Talk explains plainly when tapped.
    if (_voice.supported) {
      _voiceSub = _voice.events.listen(_onVoiceEvent);
    }
    _loadSettings();
    unawaited(_loadHistory());
    // Android accessibility onboarding (v1.0.0): know on start
    // whether Drive/Background can work at all.
    if (_isAndroid) {
      unawaited(_checkAccessibility());
      unawaited(_checkOverlay());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Continuous capture pauses while the app is backgrounded.
    // `inactive` (a dialog, notification shade, focus loss) is
    // transient and does not pause it.
    final backgrounded =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (backgrounded == _appBackgrounded) return;
    _appBackgrounded = backgrounded;
    // Returning from Android Accessibility settings: re-check so
    // the card and mode warning reflect the switch just flipped.
    if (!backgrounded) _scheduleDueCheck();
    if (!backgrounded && _isAndroid) {
      unawaited(_checkAccessibility());
      unawaited(_checkOverlay());
      if (_returnNotePending) {
        _returnNotePending = false;
        _addLog(
          const AgentAction(kind: ActionKind.note, label: 'Background mode'),
          StepStatus.planned,
          _running
              ? 'Welcome back. The Background run is still going — '
                    'the log below shows each step, and Stop ends it.'
              : 'Welcome back. The Background run finished while '
                    'Mm Freefall was minimized — the log below shows '
                    'what ran.',
        );
      }
    }
    if (_live.active && _continuousForSession) {
      _addLog(
        const AgentAction(kind: ActionKind.note, label: 'Continuous screen'),
        StepStatus.planned,
        backgrounded
            ? 'App backgrounded — continuous screen capture paused. '
                  'No frames are captured while backgrounded.'
            : 'App foregrounded — continuous screen capture resumed.',
      );
    }
    if (mounted) setState(() {});
  }

  /// Whether a continuous tick may capture right now.
  bool _canCaptureContinuous() =>
      _live.active &&
      _continuousForSession &&
      _continuousEnabled &&
      _screen.sendEnabled &&
      !_privateMode &&
      !_appBackgrounded &&
      !_paused &&
      _caps.screenAttachAttemptable &&
      _settings.kind != ProviderKind.demo;

  /// Stops continuous capture and its native session, logging the
  /// kept/skipped counts once. Safe to call repeatedly.
  void _stopContinuous({bool logCounts = false}) {
    if (!_continuousForSession) {
      _continuous.stop();
      return;
    }
    _continuousForSession = false;
    final counts = _continuous.countsLabel;
    _continuous.stop();
    unawaited(_screenCapture.stopContinuousSession());
    if (logCounts && !_continuousCountsLogged) {
      _continuousCountsLogged = true;
      _addLog(
        const AgentAction(kind: ActionKind.note, label: 'Continuous screen'),
        StepStatus.planned,
        'Continuous screen capture stopped with the live session '
        '($counts). Any pending frame was dropped, not sent.',
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dueTimer?.cancel();
    _voiceTestTimer?.cancel();
    if (_isAndroid && _overlayShowing) {
      unawaited(_companion.hideOverlay());
    }
    _continuous.stop();
    unawaited(_screenCapture.stopContinuousSession());
    unawaited(_tts.stop());
    // Stop only a brain this app started; a brain the user started
    // themselves keeps running.
    unawaited(_brainLauncher.stop());
    unawaited(_voice.dispose());
    _voiceSub?.cancel();
    _askController.dispose();
    _askFocus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- settings

  Future<void> _loadSettings() async {
    try {
      final saved = await _store.load();
      if (saved == null || !mounted) {
        // Still check the desktop brain on start (v0.8.0), with
        // auto-start off until a saved toggle says otherwise.
        unawaited(_checkBrain());
        return;
      }
      setState(() {
        _hadSavedSettings = true;
        _firstRunDemoTried = saved.firstRunDemoTried;
        _firstRunProviderSetupDone = saved.firstRunProviderSetupDone;
        _firstRunVoiceTestHeard = saved.firstRunVoiceTestHeard;
        _checklistDismissed = saved.firstRunChecklistDismissed;
        _settings = saved.provider;
        _screen.sendEnabled = saved.sendScreenToModel;
        _screen.consentGiven = saved.screenConsentGiven;
        _notes = saved.appNotes;
        _askModelToDecide = saved.askModelToDecide;
        _speakResults = saved.speakResults;
        _continuousEnabled = saved.continuousScreenInLive;
        _continuousIntervalSeconds = saved.continuousIntervalSeconds;
        _privateMode = saved.privateMode;
        _screen.privateMode = saved.privateMode;
        _excludedApps = saved.excludedApps;
        _autoCheckUpdates = saved.autoCheckUpdates;
        _saveRunHistory = saved.saveRunHistory;
        _autoStartBrain = saved.autoStartBrain;
        _routines = saved.routines;
        _autoMinimizeInBackground = saved.autoMinimizeInBackground;
        _floatingCompanion = saved.floatingCompanion;
        if (_privateMode) _screen.detach();
        _customPackText = saved.customPackText;
        _customPack = null;
        if (saved.customPackText.trim().isNotEmpty) {
          // Re-validate on load: a stored pack never bypasses the
          // import checks, even if the stored text was tampered with.
          final result = const CustomPackParser().parse(saved.customPackText);
          _customPack = result.pack;
          if (!result.isOk) {
            _customPackText = '';
            _storageNote =
                'Saved custom pack was not loaded: '
                '${result.errors.first}';
          }
        }
      });
      // Routine reminders (v1.2.0): sync Android alarms to the
      // saved list and arm the in-app due-banner timer. Neither
      // runs anything — both only ask.
      _syncRoutineReminders();
      _scheduleDueCheck();
      if (_isAndroid) unawaited(_checkOverlay());
      // Opt-in auto update check (v0.7.0, default OFF): one GitHub
      // request after settings load; only a newer release is shown.
      unawaited(_maybeAutoCheckUpdates());
      // Desktop brain status on start (v0.8.0): check /health, and
      // launch a bundled brain only when the opt-in toggle is on.
      unawaited(_checkBrain(autoStart: _autoStartBrain));
    } on SettingsStoreException catch (e) {
      // Secure storage unavailable: fall back to memory, say so plainly.
      _store = MemorySettingsStore();
      if (mounted) setState(() => _storageNote = e.message);
      unawaited(_checkBrain());
    }
  }

  Future<void> _persistSettings() async {
    try {
      await _store.save(
        PersistedSettings(
          provider: _settings,
          sendScreenToModel: _screen.sendEnabled,
          screenConsentGiven: _screen.consentGiven,
          appNotes: _notes,
          askModelToDecide: _askModelToDecide,
          customPackText: _customPackText,
          speakResults: _speakResults,
          continuousScreenInLive: _continuousEnabled,
          continuousIntervalSeconds: _continuousIntervalSeconds,
          privateMode: _privateMode,
          excludedApps: _excludedApps,
          autoCheckUpdates: _autoCheckUpdates,
          saveRunHistory: _saveRunHistory,
          autoStartBrain: _autoStartBrain,
          routines: _routines,
          autoMinimizeInBackground: _autoMinimizeInBackground,
          floatingCompanion: _floatingCompanion,
          firstRunDemoTried: _firstRunDemoTried,
          firstRunProviderSetupDone: _firstRunProviderSetupDone,
          firstRunVoiceTestHeard: _firstRunVoiceTestHeard,
          firstRunChecklistDismissed: _checklistDismissed,
        ),
      );
    } on SettingsStoreException catch (e) {
      if (mounted) setState(() => _storageNote = e.message);
    }
  }

  // ---------------------------------------------------------------- actions

  /// Auto update check on start (v0.7.0): only when the toggle is
  /// ON (default OFF), once per launch, and only a newer release
  /// interrupts with a dialog. Up-to-date and failures stay silent
  /// here — the manual button in Settings reports every outcome.
  /// Nothing is downloaded or installed either way.
  Future<void> _maybeAutoCheckUpdates() async {
    if (!_autoCheckUpdates || _autoUpdateChecked) return;
    _autoUpdateChecked = true;
    final result = await (widget.updateChecker ?? UpdateChecker()).check();
    if (!mounted || !result.updateAvailable) return;
    await showUpdateCheckDialog(context, _s, result);
  }

  // ------------------------------------------------- brain status (v0.8.0)

  /// Desktop platforms route screen/execution/voice through the
  /// local Go brain; Android/iOS have no brain card.
  bool get _brainRelevant => _caps.screenViaBrain;

  /// Checks `GET /health` and updates the brain card. With
  /// [autoStart] (the opt-in toggle, default OFF) a not-running
  /// brain is launched from beside the executable when found.
  /// A wrong response never launches a second brain.
  Future<void> _checkBrain({bool autoStart = false}) async {
    if (!_brainRelevant || _brainChecking || _brainStarting) return;
    _brainChecking = true;
    if (mounted) {
      setState(
        () => _brainHealth = const BrainHealth(BrainHealthStatus.checking),
      );
    }
    final health = await _brainChecker.check();
    _brainChecking = false;
    if (!mounted) return;
    setState(() => _brainHealth = health);
    if (autoStart &&
        _autoStartBrain &&
        health.status == BrainHealthStatus.notRunning) {
      await _startBrain();
    }
  }

  /// Launches the bundled brain beside the app, then polls /health
  /// until it answers or a few seconds pass. Plain failure detail
  /// stays on the card; nothing is downloaded.
  Future<void> _startBrain() async {
    if (!_brainRelevant || _brainStarting) return;
    _brainStarting = true;
    if (mounted) setState(() => _brainLaunchDetail = null);
    final result = await _brainLauncher.startIfBundled();
    if (!mounted) {
      _brainStarting = false;
      return;
    }
    if (!result.ok) {
      _brainStarting = false;
      setState(() {
        _brainLaunchDetail = result.outcome == BrainLaunchOutcome.notFound
            ? _s.brainBundledMissing
            : _s.brainLaunchFailed(result.detail);
      });
      return;
    }
    // Poll briefly: the brain needs a moment to bind the port.
    for (var i = 0; i < 12; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (!mounted) break;
      final health = await _brainChecker.check();
      if (!mounted) break;
      setState(() => _brainHealth = health);
      if (health.isOk) break;
    }
    _brainStarting = false;
    if (mounted) setState(() {});
  }

  Future<void> _setAutoStartBrain(bool value) async {
    setState(() => _autoStartBrain = value);
    await _persistSettings();
    if (!mounted) return;
    if (value) {
      if (_brainHealth.status == BrainHealthStatus.notRunning) {
        await _startBrain();
      } else if (_brainHealth.status == BrainHealthStatus.checking) {
        await _checkBrain(autoStart: true);
      }
    } else if (_brainLauncher.launchedByUs) {
      // Turning the toggle off stops a brain this app started.
      await _brainLauncher.stop();
      await _checkBrain();
    }
  }

  // ------------------------------------------------ run history (v0.8.0)

  Future<void> _loadHistory() async {
    try {
      final entries = await _historyStore.load();
      if (mounted) setState(() => _historyEntries = entries);
    } on RunHistoryStoreException catch (e) {
      _historyStore = MemoryRunHistoryStore();
      if (mounted) setState(() => _storageNote = e.message);
    }
  }

  /// Records one finished run, only when the user opted in.
  /// Redaction/capping happen in [RunHistoryEntry.fromRun]; no
  /// screen image or API key is ever passed in.
  Future<void> _recordHistory({
    required String request,
    required String modeLabel,
    required String resultSummary,
    required int stepsCount,
  }) async {
    if (!_saveRunHistory) return;
    final entry = RunHistoryEntry.fromRun(
      request: request,
      modeLabel: modeLabel,
      resultSummary: resultSummary,
      stepsCount: stepsCount,
    );
    final entries = RunHistoryEntry.addTo(_historyEntries, entry);
    if (mounted) setState(() => _historyEntries = entries);
    try {
      await _historyStore.save(entries);
    } on RunHistoryStoreException catch (e) {
      if (mounted) setState(() => _storageNote = e.message);
    }
  }

  Future<void> _clearHistory() async {
    try {
      await _historyStore.clear();
    } on RunHistoryStoreException catch (e) {
      if (mounted) setState(() => _storageNote = e.message);
    }
    if (mounted) setState(() => _historyEntries = const []);
  }

  Future<void> _openHistory() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => HistoryScreen(
          strings: _s,
          entries: _historyEntries,
          savingEnabled: _saveRunHistory,
          onClear: _clearHistory,
        ),
      ),
    );
  }

  /// Refreshes the Android accessibility status from
  /// Settings.Secure (v1.0.0). No-op off Android.
  Future<void> _checkAccessibility() async {
    if (!_isAndroid || _accessibilityChecking) return;
    _accessibilityChecking = true;
    final status = await _accessibilityChecker.check();
    _accessibilityChecking = false;
    if (!mounted) return;
    setState(() => _accessibilityStatus = status);
  }

  /// Overlay ("draw over other apps") permission status (v1.1.0,
  /// Android), then floating-companion sync (v1.2.0): the window
  /// shows only while the toggle is on AND permission is
  /// granted; a revoked grant removes it here too (native also
  /// polls and removes it itself).
  Future<void> _checkOverlay() async {
    if (!_isAndroid || _overlayChecking) return;
    _overlayChecking = true;
    final state = await _androidCompanion.overlayStatus();
    _overlayChecking = false;
    if (!mounted) return;
    setState(() => _overlayState = state);
    await _syncFloatingOverlay();
  }

  /// First-run checklist (v1.3.0) from persisted flags + live
  /// state, so revoking a permission un-checks its step.
  FirstRunChecklist get _checklist => FirstRunChecklist.build(
    demoTried: _firstRunDemoTried,
    providerReady: _firstRunProviderSetupDone || _hadSavedSettings,
    isAndroid: _isAndroid,
    accessibilityEnabled: _accessibilityStatus.isEnabled,
    voiceSupported: _voice.supported,
    voiceTestHeard: _firstRunVoiceTestHeard,
    overlayGranted: _overlayState == OverlayPermissionState.granted,
    hasRoutine: _routines.isNotEmpty,
  );

  /// Status-dashboard refresh (v1.3.0): re-check accessibility,
  /// overlay and voice diagnostics. Read-only; grants nothing.
  Future<void> _refreshStatusDashboard() async {
    await Future.wait([
      _checkAccessibility(),
      _checkOverlay(),
      _refreshVoiceDiagnostics(),
    ]);
    if (mounted) setState(() {});
  }

  Future<void> _openAccessibilitySettingsFromDashboard() async {
    final opened = await _accessibilityChecker.openSettings();
    if (!mounted) return;
    if (!opened) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_s.accessibilityOpenFailed)));
    }
  }

  String get _overlayStatusText {
    final base = _paused
        ? _s.overlayPaused
        : (_running || _live.active)
        ? _s.overlayRunning
        : _s.overlayReady;
    return (_running || _live.active) ? '$base · ${_mode.label}' : base;
  }

  /// Shows/updates/hides the floating companion to match the
  /// toggle + permission + run status. Never draws without both
  /// the toggle and the grant; native refuses without the grant
  /// as a second line.
  Future<void> _syncFloatingOverlay() async {
    if (!_isAndroid) return;
    if (!_floatingCompanion ||
        _overlayState != OverlayPermissionState.granted) {
      if (_overlayShowing) {
        await _androidCompanion.hideOverlay();
        _overlayShowing = false;
        if (mounted) setState(() {});
      }
      return;
    }
    final shown = await _androidCompanion.showOverlay(
      status: _overlayStatusText,
      stopLabel: _s.stop,
    );
    if (!mounted) return;
    if (shown != _overlayShowing) {
      setState(() => _overlayShowing = shown);
    }
  }

  /// Floating-companion toggle (v1.2.0, default OFF): turning it
  /// on without the overlay permission keeps it off and says
  /// exactly where to grant it; turning it off removes the
  /// window at once.
  Future<void> _setFloatingCompanion(bool value) async {
    if (!value) {
      setState(() => _floatingCompanion = false);
      await _syncFloatingOverlay();
      await _persistSettings();
      return;
    }
    await _checkOverlay();
    if (!mounted) return;
    if (_overlayState != OverlayPermissionState.granted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_s.floatingNeedsPermission)));
      return;
    }
    setState(() => _floatingCompanion = true);
    await _persistSettings();
    await _syncFloatingOverlay();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _overlayShowing ? _s.floatingShown : _s.floatingNeedsPermission,
        ),
      ),
    );
  }

  /// The floating window's Stop button: stop any run/session/
  /// listening, turn the toggle off, remove the window. Native
  /// already removed its view; hide again as a belt-and-braces.
  void _onOverlayStopRequested() {
    if (!mounted) return;
    if (_voiceTestActive) unawaited(_cancelVoiceTest());
    if (_running || _live.active || _listening) _stopFully();
    setState(() {
      _floatingCompanion = false;
      _overlayShowing = false;
    });
    unawaited(_androidCompanion.hideOverlay());
    unawaited(_persistSettings());
    _addLog(
      const AgentAction(kind: ActionKind.note, label: 'Floating companion'),
      StepStatus.planned,
      'Stop tapped on the floating companion: the run was '
      'stopped, the window removed, and the toggle turned off.',
    );
  }

  /// Native removed the window because the overlay permission
  /// was revoked while it showed. The toggle stays on, so
  /// re-granting + returning shows it again; until then nothing
  /// is drawn.
  void _onOverlayPermissionLost() {
    if (!mounted) return;
    setState(() {
      _overlayShowing = false;
      _overlayState = OverlayPermissionState.denied;
    });
    _addLog(
      const AgentAction(kind: ActionKind.note, label: 'Floating companion'),
      StepStatus.planned,
      'Overlay permission was revoked, so the floating '
      'companion window was removed. Nothing is drawn over '
      'other apps now.',
    );
  }

  Future<void> _openOverlaySettings() async {
    final opened = await _androidCompanion.openOverlaySettings();
    if (!mounted) return;
    if (!opened) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_s.overlayOpenFailed)));
    }
  }

  /// Auto-minimize toggle (v1.1.0, Android, default OFF): turning
  /// it on asks for consent every time, with exactly what will
  /// happen; turning it off is immediate.
  Future<void> _setAutoMinimize(bool value) async {
    if (!value) {
      setState(() => _autoMinimizeInBackground = false);
      await _persistSettings();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.layers_outlined),
        title: Text(_s.autoMinimizeConsentTitle),
        content: SingleChildScrollView(child: Text(_s.autoMinimizeConsentBody)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(_s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(_s.autoMinimizeConsentYes),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _autoMinimizeInBackground = true);
    await _persistSettings();
  }

  // ------------------------------------------------------- routines

  /// Runs a saved routine through the same mode rules, safety gate
  /// (every expanded step), decider and Stop/pause as a typed
  /// request. Instant/Demo expansion only: no provider call (the
  /// model decider is disabled for routines) and no screen sent.
  Future<void> _runRoutine(Routine routine) async {
    if (_running || _live.active) return;
    final plan = Routines.plan(routine, last: _lastAction);
    await _runRequest('Routine: ${routine.name}', preplannedPlan: plan);
  }

  Future<void> _saveRoutines(List<Routine> routines) async {
    setState(() => _routines = routines);
    await _persistSettings();
    _syncRoutineReminders();
    _scheduleDueCheck();
  }

  /// Syncs daily reminder alarms/notifications to Android
  /// (v1.2.0). Notification text follows the UI language.
  /// Tapping a notification only opens the app; the due banner
  /// then asks before anything runs.
  void _syncRoutineReminders() {
    if (!_isAndroid) return;
    final specs = AndroidCompanion.reminderSpecs(
      _routines,
      titleFor: (routine) => _s.routineNotificationTitle(routine.name),
      bodyFor: (_) => _s.routineNotificationBody,
    );
    unawaited(_androidCompanion.syncRoutineReminders(specs));
  }

  /// Arms a one-shot timer for the next reminder instant so the
  /// due banner appears while the app is open. Due itself is
  /// computed in build from [Routines.dueRoutines].
  void _scheduleDueCheck() {
    _dueTimer?.cancel();
    _dueTimer = null;
    final now = DateTime.now();
    DateTime? next;
    for (final routine in _routines) {
      final at = Routines.nextReminderAt(routine, now);
      if (at != null && (next == null || at.isBefore(next))) next = at;
    }
    if (next == null) return;
    _dueTimer = Timer(next.difference(now) + const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(() {});
      _scheduleDueCheck();
    });
  }

  Future<void> _markReminderShown(Routine routine) async {
    final today = Routines.dayKey(DateTime.now());
    await _saveRoutines([
      for (final r in _routines)
        if (r.name == routine.name)
          r.copyWith(reminderLastShownDay: today)
        else
          r,
    ]);
  }

  /// Due banner Run: the tap is the confirmation. Marks today
  /// shown first so the banner does not repeat, then runs under
  /// the normal mode rules + safety gate.
  Future<void> _runDueRoutine(Routine routine) async {
    if (_running || _live.active) return;
    await _markReminderShown(routine);
    final updated = _routines.firstWhere(
      (r) => r.name == routine.name,
      orElse: () => routine,
    );
    await _runRoutine(updated);
  }

  /// Adds a routine template (v1.3.0) in the UI language.
  /// Saving only — nothing runs, no reminder is set.
  Future<void> _addRoutineTemplate(RoutineTemplate template) async {
    if (_routines.length >= Routines.maxRoutines) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_s.routinesFull)));
      return;
    }
    final routine = template.toRoutine(
      burmese: _burmese,
      existingNames: _routines.map((r) => r.name),
    );
    await _saveRoutines([..._routines, routine]);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_s.routineTemplateAdded(routine.name))),
    );
  }

  /// Create/edit dialog: name + one command per line. Validation
  /// errors stay in the dialog; nothing is saved until valid.
  Future<void> _editRoutine([Routine? existing]) async {
    if (existing == null && _routines.length >= Routines.maxRoutines) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_s.routinesFull)));
      return;
    }
    final saved = await showDialog<Routine>(
      context: context,
      builder: (context) => _RoutineEditorDialog(
        strings: _s,
        existing: existing,
        existingNames: _routines.map((r) => r.name).toList(),
      ),
    );
    if (saved == null || !mounted) return;
    final next = [..._routines];
    final index = existing == null ? -1 : next.indexOf(existing);
    if (index >= 0) {
      next[index] = saved;
    } else {
      next.add(saved);
    }
    await _saveRoutines(next);
    if (_isAndroid && saved.reminderMinutes != null) {
      // Asked only now, when the user just set a reminder. If
      // denied, the in-app due banner still works.
      await _androidCompanion.requestNotificationPermission();
    }
  }

  Future<void> _deleteRoutine(Routine routine) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.delete_outline),
        title: Text(_s.deleteRoutine),
        content: Text(_s.deleteRoutineBody(routine.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(_s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(_s.deleteRoutine),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _saveRoutines([..._routines]..remove(routine));
  }

  /// Import: paste exported text; validated like a save, added to
  /// the list (existing names get a number suffix), nothing runs.
  Future<void> _importRoutines() async {
    final imported = await showDialog<List<Routine>>(
      context: context,
      builder: (context) => _RoutineImportDialog(strings: _s),
    );
    if (imported == null || !mounted) return;
    final next = [..._routines];
    var added = 0;
    for (final routine in imported) {
      if (next.length >= Routines.maxRoutines) break;
      var name = routine.name;
      var suffix = 2;
      while (next.any(
        (r) =>
            InstantCommands.normalize(r.name) ==
            InstantCommands.normalize(name),
      )) {
        name = '${routine.name} ($suffix)';
        suffix++;
      }
      next.add(routine.copyWith(name: name));
      added++;
    }
    await _saveRoutines(next);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added < imported.length
              ? '${_s.routinesImported(added)} ${_s.routinesFull}'
              : _s.routinesImported(added),
        ),
      ),
    );
  }

  /// Export: the plain text for every saved routine, copyable.
  Future<void> _exportRoutines() async {
    final text = Routines.exportText(_routines);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.file_upload_outlined),
        title: Text('${_s.exportRoutines} · ${_s.routines}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(_s.exportRoutinesHint),
              const SizedBox(height: 12),
              SelectableText(text, key: const ValueKey('routine-export-text')),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(_s.cancel),
          ),
          FilledButton.icon(
            key: const ValueKey('routine-export-copy'),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) Navigator.of(context).pop();
              messenger.showSnackBar(
                SnackBar(content: Text(_s.routinesCopied)),
              );
            },
            icon: const Icon(Icons.copy_outlined),
            label: Text(_s.copyRoutines),
          ),
        ],
      ),
    );
  }

  /// Provider setup wizard (v1.0.0) from home: on finish the
  /// chosen provider is applied and saved to secure storage at
  /// once (the wizard itself saves nothing; backing out changes
  /// nothing).
  Future<void> _openProviderWizard() async {
    final chosen = await Navigator.of(context).push<ProviderSettings>(
      MaterialPageRoute(
        builder: (_) => ProviderWizardScreen(
          initial: _settings,
          strings: _s,
          tester: widget.providerTester,
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _settings = chosen;
      _firstRunProviderSetupDone = true;
    });
    await _persistSettings();
    if (!mounted) return;
    _addLog(
      const AgentAction(kind: ActionKind.note, label: 'Provider setup'),
      StepStatus.planned,
      chosen.kind == ProviderKind.demo
          ? 'Provider setup finished: Demo (offline) selected and '
                'saved. No key, no internet.'
          : 'Provider setup finished: ${chosen.kind.label} with '
                'model "${chosen.model}" at ${chosen.baseUrl} saved '
                'to secure storage. The API key was not logged.',
    );
  }

  /// Plain brain status line for diagnostics (desktop only).
  String? get _brainDiagnosticsLine {
    if (!_brainRelevant) return null;
    final health = _brainHealth;
    return switch (health.status) {
      BrainHealthStatus.checking => 'checking',
      BrainHealthStatus.ok =>
        'running${health.version == null ? '' : ' (version ${health.version})'}'
            '${health.zepaBridgeStatus == null ? '' : ', Zepa bridge ${health.zepaBridgeStatus}/${health.zepaBridgeSource ?? 'unknown'}'}',
      BrainHealthStatus.notRunning => 'not running',
      BrainHealthStatus.wrongResponse =>
        'wrong response${health.detail == null ? '' : ' (${health.detail})'}',
      BrainHealthStatus.timeout => 'timeout',
    };
  }

  /// Plain accessibility status line for diagnostics (Android).
  String? get _accessibilityDiagnosticsLine {
    if (!_isAndroid) return null;
    return switch (_accessibilityStatus.state) {
      AccessibilityState.unknown => 'not checked yet',
      AccessibilityState.enabled =>
        _accessibilityStatus.enabledButNotBound
            ? 'enabled in Settings, not bound yet'
            : 'enabled',
      AccessibilityState.disabled => 'disabled (Drive/Background will fail)',
      AccessibilityState.unavailable => 'could not be checked',
    };
  }

  /// Refreshes the native voice diagnostics line (v1.0.1):
  /// recognizer available/component, system voice-dialog
  /// component, microphone permission. Android only; elsewhere
  /// the line stays null and is omitted, never faked.
  Future<void> _refreshVoiceDiagnostics() async {
    if (!_isAndroid) return;
    final diag = await _voice.diagnostics();
    _voiceDiagnostics = diag;
    _voiceDiagnosticsLine = diag?.summaryLine;
    if (mounted) setState(() {});
  }

  String? get _voiceStatusForDiagnostics {
    final parts = [
      if (_voiceDiagnosticsLine != null) _voiceDiagnosticsLine!,
      if (_voiceTestExportLine != null) _voiceTestExportLine!,
    ];
    return parts.isEmpty ? null : parts.join('; ');
  }

  /// The copyable diagnostics report (v1.0.0): version, platform,
  /// mode, provider without the key, brain/accessibility/voice
  /// status, last error, redacted log tail.
  String _diagnosticsText() => DiagnosticsReport.build(
    appVersion: UpdateChecker.currentAppVersion,
    platformLabel: _caps.platformLabel,
    mode: _mode,
    provider: _settings,
    sendScreenToModel: _screen.sendEnabled,
    privateMode: _privateMode,
    brainStatus: _brainDiagnosticsLine,
    accessibilityStatus: _accessibilityDiagnosticsLine,
    voiceStatus: _voiceStatusForDiagnostics,
    lastError: DiagnosticsReport.lastErrorFromLog(_log),
    logTail: _log,
  );

  Future<void> _copyDiagnostics() async {
    await _refreshVoiceDiagnostics();
    await Clipboard.setData(ClipboardData(text: _diagnosticsText()));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(_s.diagnosticsCopied)));
  }

  Future<void> _viewDiagnostics() async {
    await _refreshVoiceDiagnostics();
    if (!mounted) return;
    final s = _s;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.bug_report_outlined),
        title: Text(s.diagnostics),
        content: SingleChildScrollView(
          child: SelectableText(
            _diagnosticsText(),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(s.cancel),
          ),
          FilledButton.icon(
            onPressed: () async {
              await _copyDiagnostics();
              if (context.mounted) Navigator.of(context).pop();
            },
            icon: const Icon(Icons.copy_outlined),
            label: Text(s.copyDiagnostics),
          ),
        ],
      ),
    );
  }

  Future<void> _selectMode(AgentMode mode) async {
    if (!_caps.modeAllowed(mode)) {
      // Guide-only platform (iOS): executing modes are disabled in
      // the UI; this is the second line if one is requested anyway.
      final message = _caps.modeDisabledReason(mode, burmese: _burmese)!;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      setState(() => _mode = _caps.coerceMode(mode));
      return;
    }
    if (mode == _mode) return;
    if (mode.needsConsent && !_consented.contains(mode)) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.warning_amber_outlined),
          title: Text('${mode.label} mode — please confirm'),
          content: Text(
            'In ${mode.label} mode Mm Freefall will carry out the planned '
            'steps on this device: clicking, scrolling, typing and opening '
            'apps (on desktop through the local Go brain, on Android through '
            'the accessibility service).\n\n'
            'Send, delete, pay and submit steps still ask you first. '
            'Passwords are always refused. You can stop at any time with '
            'the Stop button${mode == AgentMode.drive ? ' or the Esc key' : ''}.'
            '${_caps.platform == AppPlatform.android ? '\n\nOn Android, to click a button you named and to type into the focused field, the accessibility service reads the visible labels on screen on this device only, just to find that target. Screen content is never sent anywhere. Typing into a password field is always refused.' : ''}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text('I understand, use ${mode.label}'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      _consented.add(mode);
    }
    // Android accessibility onboarding (v1.0.0): warn before an
    // executing mode is selected while the service is off, with
    // a direct route to the system settings. Unknown/unavailable
    // never blocks — only a known OFF warns.
    if (_isAndroid && mode.executes) {
      await _checkAccessibility();
      if (!mounted) return;
      if (_accessibilityStatus.isDisabled) {
        final choice = await showDialog<String>(
          context: context,
          builder: (context) => AlertDialog(
            icon: const Icon(Icons.accessibility_new_outlined),
            title: Text(_s.accessibilityTitle),
            content: SingleChildScrollView(
              child: Text(_s.accessibilityModeWarning(mode.label)),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop('cancel'),
                child: Text(_s.cancel),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop('anyway'),
                child: Text(_s.useModeAnyway),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop('settings'),
                child: Text(_s.openAccessibilitySettings),
              ),
            ],
          ),
        );
        if (!mounted || choice == null || choice == 'cancel') return;
        if (choice == 'settings') {
          final opened = await _accessibilityChecker.openSettings();
          if (!mounted) return;
          if (!opened) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(_s.accessibilityOpenFailed)));
          }
        }
      }
    }
    setState(() => _mode = mode);
  }

  void _onVoiceEvent(VoiceEvent event) {
    if (!mounted) return;
    if (_voiceTestActive) {
      _onVoiceTestEvent(event);
      return;
    }
    _transcript.apply(event);
    setState(() {
      _listening = _transcript.listening;
      _transcribing = _transcript.transcribing;
      final shown = _transcript.displayText;
      if (shown.isNotEmpty &&
          (event.type == VoiceEventType.partial ||
              event.type == VoiceEventType.finalResult)) {
        _askController.value = TextEditingValue(
          text: shown,
          selection: TextSelection.collapsed(offset: shown.length),
        );
      }
      if (event.type == VoiceEventType.started &&
          event.code == VoiceInput.systemDialogCode) {
        // Android error-5/busy fallback (v1.0.1): the system
        // voice dialog is open; speak there. Its final/cancel
        // arrives as the usual final/error event.
        _voiceStatus = _burmese
            ? 'System voice dialog ပွင့်လာပါတယ် — အဲဒီမှာ ပြောပါ။'
            : 'The system voice dialog opened — speak there.';
      } else if (event.type == VoiceEventType.transcribing) {
        // Windows: recording done, local whisper is working. The
        // final text will fill the box; nothing runs by itself.
        _voiceStatus = _s.transcribing;
      } else if (event.type == VoiceEventType.finalResult) {
        // Fill only — the user reviews and taps Run. Nothing auto-runs.
        // (In a live session the final text is the turn the user
        // consented to run; see the live consent dialog.)
        _voiceStatus = event.message == null
            ? _s.voiceFilled
            : '${_s.voiceFilled} ${event.message}';
        final completer = _liveVoiceCompleter;
        if (_live.active && completer != null && !completer.isCompleted) {
          completer.complete(_transcript.finalText);
        }
      } else if (event.type == VoiceEventType.error) {
        _voiceStatus = VoiceInput.friendlyError(
          event.code,
          burmese: _burmese,
          nativeMessage: event.message,
          locale: VoiceInput.localeFor(burmese: _burmese),
        );
        // In a live session a voice error must not hang or kill
        // the session: this turn falls back to typed input.
        final completer = _liveVoiceCompleter;
        if (_live.active && completer != null && !completer.isCompleted) {
          _liveVoiceErrorFallback = true;
          completer.complete(null);
        }
      }
    });
  }

  // ------------------------------------------ voice test (v1.2.0)

  /// One-tap voice diagnostics test: check recognizer/mic/locale,
  /// listen once in the UI language, show what was heard here
  /// only. Never fills the ask box, never runs anything.
  /// Tapping again stops: on the record route that means
  /// stop-and-transcribe; on the native route it cancels.
  Future<void> _toggleVoiceTest() async {
    if (_voiceTestActive) {
      if (_voice.viaBrainWhisper && _listening) {
        setState(() => _voiceTestResult = _s.transcribing);
        // Transcription gets its own window; the 15s listen
        // timeout must not cancel it mid-whisper.
        _armVoiceTestTimer(
          VoiceInput.localeFor(burmese: _burmese),
          const Duration(seconds: 60),
        );
        await _voice.stop();
      } else {
        await _cancelVoiceTest();
      }
      return;
    }
    if (_listening || _transcribing || _running || _live.active) return;
    final locale = VoiceInput.localeFor(burmese: _burmese);
    final diagnostics = await _voice.diagnostics();
    if (!mounted) return;
    _voiceTestDiagnostics = diagnostics;
    _voiceDiagnostics = diagnostics;
    if (diagnostics != null) {
      _voiceDiagnosticsLine = diagnostics.summaryLine;
    }
    if (!_voice.supported) {
      _finishVoiceTest(
        locale: locale,
        error: VoiceInput.friendlyError(
          'UNSUPPORTED_PLATFORM',
          burmese: _burmese,
          locale: locale,
        ),
      );
      return;
    }
    _transcript.reset();
    setState(() {
      _voiceTestActive = true;
      _voiceTestResult = [
        _s.voiceTestListening(locale),
        if (diagnostics != null) diagnostics.summaryLine,
      ].join('\n');
    });
    _armVoiceTestTimer(locale, const Duration(seconds: 15));
    final result = await _voice.start(locale);
    if (!mounted || !_voiceTestActive) return;
    if (!result.ok) {
      _finishVoiceTest(
        locale: locale,
        error: VoiceInput.friendlyError(
          result.code,
          burmese: _burmese,
          nativeMessage: result.message,
          locale: locale,
        ),
      );
      return;
    }
    setState(() => _listening = true);
  }

  void _armVoiceTestTimer(String locale, Duration timeout) {
    _voiceTestTimer?.cancel();
    _voiceTestTimer = Timer(timeout, () {
      if (!_voiceTestActive || !mounted) return;
      unawaited(_voice.cancel());
      _finishVoiceTest(locale: locale, error: _s.voiceTestTimedOut);
    });
  }

  void _onVoiceTestEvent(VoiceEvent event) {
    _transcript.apply(event);
    final locale = VoiceInput.localeFor(burmese: _burmese);
    switch (event.type) {
      case VoiceEventType.started:
        if (event.code == VoiceInput.systemDialogCode) {
          // The system dialog has its own pacing; give it longer
          // than the in-process listen window.
          _armVoiceTestTimer(locale, const Duration(seconds: 60));
          setState(
            () => _voiceTestResult = _burmese
                ? 'System voice dialog ပွင့်လာပါတယ် — အဲဒီမှာ ပြောပါ။'
                : 'The system voice dialog opened — speak there.',
          );
        }
      case VoiceEventType.partial:
        setState(() {
          _listening = true;
          _voiceTestResult =
              '${_s.voiceTestListening(locale)}\n"${event.text}"';
        });
      case VoiceEventType.transcribing:
        setState(() {
          _listening = false;
          _transcribing = true;
          _voiceTestResult = _s.transcribing;
        });
      case VoiceEventType.finalResult:
        final heard = event.text.trim().isNotEmpty
            ? event.text
            : _transcript.finalText;
        _finishVoiceTest(
          locale: locale,
          transcript: heard,
          error: heard.trim().isEmpty ? _s.voiceTestNoSpeech : null,
        );
      case VoiceEventType.error:
        _finishVoiceTest(
          locale: locale,
          error: VoiceInput.friendlyError(
            event.code,
            burmese: _burmese,
            nativeMessage: event.message,
            locale: locale,
          ),
        );
      case VoiceEventType.stopped:
        break;
    }
  }

  void _finishVoiceTest({
    required String locale,
    String? transcript,
    String? error,
  }) {
    _voiceTestTimer?.cancel();
    _voiceTestTimer = null;
    final report = VoiceTestReport(
      locale: locale,
      diagnostics: _voiceTestDiagnostics,
      transcript: transcript,
      error: error,
    );
    if (!mounted) return;
    setState(() {
      _voiceTestActive = false;
      _listening = false;
      _transcribing = false;
      _voiceTestResult = report.summary(burmese: _burmese);
      _voiceTestExportLine = report.exportLine;
      if (report.heard) _firstRunVoiceTestHeard = true;
    });
    if (report.heard) unawaited(_persistSettings());
  }

  Future<void> _cancelVoiceTest() async {
    _voiceTestTimer?.cancel();
    _voiceTestTimer = null;
    await _voice.cancel();
    if (!mounted) return;
    setState(() {
      _voiceTestActive = false;
      _listening = false;
      _transcribing = false;
      _voiceTestResult = _s.voiceTestCancelled;
    });
  }

  Future<void> _startVoice() async {
    if (_listening || _transcribing || _running || _voiceTestActive) return;
    _transcript.reset();
    final result = await _voice.start(VoiceInput.localeFor(burmese: _burmese));
    if (!mounted) return;
    if (!result.ok) {
      final message = VoiceInput.friendlyError(
        result.code,
        burmese: _burmese,
        nativeMessage: result.message,
        locale: VoiceInput.localeFor(burmese: _burmese),
      );
      setState(() => _voiceStatus = message);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      _askFocus.requestFocus();
      return;
    }
    setState(() {
      _listening = true;
      _voiceStatus = _s.listening;
    });
  }

  Future<void> _stopVoice() async {
    if (!_listening) return;
    // Record route: stop() records-out, transcribes via local whisper and
    // emits transcribing/final; _listening clears on those events,
    // so only clear it here for the native route's best-effort stop.
    await _voice.stop();
    if (mounted && !_voice.viaBrainWhisper) {
      setState(() => _listening = false);
    }
  }

  /// Cancel discards the listening/recording without transcribing.
  Future<void> _cancelVoice() async {
    if (!_listening) return;
    await _voice.cancel();
    if (mounted) {
      setState(() {
        _listening = false;
        _voiceStatus = null;
      });
    }
  }

  /// Tap toggles listening (accessibility); hold is push-to-talk.
  void _talkTap() => _listening ? _stopVoice() : _startVoice();

  void _stop() {
    if (_listening && !_live.active) {
      _stopVoice();
      return;
    }
    if (!_running && !_live.active) return;
    _stopFully();
  }

  /// Stops the run and any live session completely.
  void _stopFully() {
    unawaited(_tts.stop());
    _escTracker.reset();
    _stopContinuous(logCounts: true);
    _liveVoiceErrorFallback = false;
    _live.stop();
    final voiceCompleter = _liveVoiceCompleter;
    if (voiceCompleter != null && !voiceCompleter.isCompleted) {
      voiceCompleter.complete(null);
    }
    final typedCompleter = _liveTypedCompleter;
    if (typedCompleter != null && !typedCompleter.isCompleted) {
      typedCompleter.complete(null);
    }
    if (_listening) _stopVoice();
    if (mounted) {
      setState(() {
        _stopRequested = true;
        _paused = false;
        _liveStatus = null;
      });
    }
  }

  /// Pauses the current run/session between steps (Esc, or the user
  /// touching the pointer/keyboard during a Background/Drive run).
  void _pause(String reason) {
    if (_paused || (!_running && !_live.active)) return;
    // Interrupting live listening: the turn is abandoned and the
    // session listens again after Resume.
    _liveVoiceErrorFallback = false;
    final completer = _liveVoiceCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete(null);
    }
    final typedCompleter = _liveTypedCompleter;
    if (typedCompleter != null && !typedCompleter.isCompleted) {
      typedCompleter.complete(null);
    }
    if (_listening) _stopVoice();
    setState(() {
      _paused = true;
      _pauseReason = reason;
      if (_live.active) _live.phase = LivePhase.paused;
    });
    unawaited(_syncFloatingOverlay());
    _addLog(
      const AgentAction(kind: ActionKind.note, label: 'Paused'),
      StepStatus.planned,
      reason == 'esc'
          ? 'Esc paused the run. Resume, press Esc again quickly to '
                'stop fully, or tap Stop.'
          : 'Your input paused the run. Resume when ready, or tap Stop.',
    );
  }

  void _resume() {
    _escTracker.reset();
    setState(() {
      _paused = false;
      if (_live.active) _live.phase = LivePhase.idle;
    });
    unawaited(_syncFloatingOverlay());
  }

  /// Esc: first press pauses a run/session, a second press within
  /// 800ms stops it fully. With nothing running, Esc stops listening
  /// as before. In-app only — no global OS hotkey.
  void _onEsc() {
    // Esc always silences speak-results speech, even after a run.
    unawaited(_tts.stop());
    final busy = _running || _live.active;
    final action = _escTracker.registerEsc(
      nowMs: _clock.nowMs(),
      busy: busy,
      alreadyPaused: _paused,
    );
    switch (action) {
      case EscAction.pause:
        _pause('esc');
      case EscAction.stop:
        _stopFully();
      case EscAction.none:
        _stop();
    }
  }

  /// User pointer/keyboard input during a Background/Drive run
  /// pauses it, with a Resume/Stop bar.
  void _onUserInputDuringRun() {
    if (_running && _mode.executes && !_paused) _pause('input');
  }

  Future<void> _waitWhilePaused() async {
    while (_paused && !_stopRequested && mounted) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  // ---------------------------------------------------------- screen attach

  Future<bool> _attachScreen({
    bool fromStep = false,
    String? requestText,
  }) async {
    if (_screen.capturing || (_running && !fromStep)) return false;
    final s = _s;
    if (_privateMode) {
      // Private mode blocks attaching entirely (v0.6.0).
      final message = s.pick(
        'Private mode is ON, so no screen was attached or captured. '
            'Turn private mode off in Provider settings to attach '
            'the screen.',
        'Private mode ဖွင့်ထားလို့ မျက်နှာပြင် မတွဲပါ၊ မဖမ်းပါ။ '
            'မျက်နှာပြင် တွဲဖို့ Provider ဆက်တင်မှာ private mode '
            'ပိတ်ပါ။',
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      _addLog(
        const AgentAction(kind: ActionKind.note, label: 'Attach screen'),
        StepStatus.refused,
        message,
      );
      return false;
    }
    final excluded = requestText == null
        ? null
        : ScreenPrivacy.matchingExcludedApp(
            _excludedApps,
            request: requestText,
          );
    if (excluded != null) {
      final message =
          '"$excluded" is on your never-attach list, so no screen '
          'was attached or captured for this turn.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      _addLog(
        const AgentAction(kind: ActionKind.note, label: 'Attach screen'),
        StepStatus.refused,
        message,
      );
      return false;
    }
    if (!_caps.screenAttachAttemptable) {
      // iOS / unknown platform: no capture route. Explain plainly
      // before any consent dialog; nothing is attached or sent.
      final message = _caps.screenUnavailableMessage(burmese: _burmese);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
      _addLog(
        const AgentAction(kind: ActionKind.note, label: 'Attach screen'),
        StepStatus.failed,
        message,
      );
      return false;
    }
    if (_settings.kind == ProviderKind.demo) {
      // Demo never captures or sends the screen.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            s.pick(
              'Demo mode never captures the screen. Choose a provider in '
                  'Provider settings first, then attach the screen.',
              'Demo ပုံစံက မျက်နှာပြင်ကို မဖမ်းပါ။ Provider ဆက်တင်မှာ '
                  'provider အရင် ရွေးပြီး မျက်နှာပြင် တွဲပါ။',
            ),
          ),
        ),
      );
      return false;
    }
    if (!_screen.consentGiven) {
      final ok = await _confirmScreenConsent();
      if (ok != true || !mounted) return false;
      setState(() => _screen.consentGiven = true);
      await _persistSettings();
      if (!mounted) return false;
    }
    setState(() => _screen.capturing = true);
    try {
      final frame = await _screenCapture.capture();
      if (!mounted) return false;
      setState(() {
        _screen.attach(frame);
        _frameCapturedAt = DateTime.now();
      });
      return true;
    } on ScreenCaptureException catch (e) {
      if (!mounted) return false;
      setState(() => _screen.capturing = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
      _addLog(
        const AgentAction(kind: ActionKind.note, label: 'Attach screen'),
        StepStatus.failed,
        e.message,
      );
      return false;
    }
  }

  Future<bool?> _confirmScreenConsent() {
    final s = _s;
    final destination = _settings.kind == ProviderKind.ollama
        ? 'Ollama on this device (${_settings.baseUrl})'
        : '${_settings.kind.label} at ${_settings.baseUrl} '
              '(model ${_settings.model})';
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.screenshot_monitor_outlined),
        title: Text(
          s.pick('Attach one screen image?', 'မျက်နှာပြင်ပုံ တစ်ပုံ တွဲမလား?'),
        ),
        content: Text(
          s.pick(
            'Mm Freefall will capture ONE still image of your screen now '
                '(your device may also ask for its own screen-capture '
                'permission). You will see a preview first.\n\n'
                'The image is sent only if "Send screen to model" is on in '
                'Provider settings (currently '
                '${_screen.sendEnabled ? 'ON' : 'OFF'}) and only when you '
                'tap Run. It then goes to: $destination, together with '
                'your request text. Anything visible on screen — '
                'messages, names, numbers — would be in that image.\n\n'
                'This attach is one image only. Continuous capture '
                'happens only if you separately turn on "Continuous '
                'screen in Live" (currently '
                '${_continuousEnabled ? 'ON, every $_continuousIntervalSeconds seconds during a live session; unchanged frames are skipped, a changed frame is attached to your next live turn and never sent by itself, capture pauses in private mode or while the app is backgrounded, and it stops with the session' : 'OFF'}). '
                'Private mode (currently ${_privateMode ? 'ON' : 'OFF'}) '
                'and your never-attach app list'
                '${_excludedApps.isEmpty ? '' : ' (${_excludedApps.join(', ')})'} '
                'block screen attaching. Demo and instant commands '
                'never capture or send the screen.',
            'Mm Freefall က အခု မျက်နှာပြင်ပုံ တစ်ပုံ ဖမ်းပါမယ် (စက်ကလည်း '
                'မျက်နှာပြင်ဖမ်း ခွင့်ပြုချက် တောင်းနိုင်ပါတယ်)။ '
                'အကြိုမြင်ကွင်း အရင် မြင်ရပါမယ်။\n\n'
                'ပုံကို Provider ဆက်တင်မှာ "မျက်နှာပြင်ကို model ဆီ ပို့ပါ" '
                'ဖွင့်ထားပြီး (အခု ${_screen.sendEnabled ? 'ဖွင့်' : 'ပိတ်'} '
                'ထားပါတယ်) Run နှိပ်မှသာ ပို့ပါတယ်။ ပို့မယ့်နေရာ: '
                '$destination၊ တောင်းဆိုစာသားနဲ့အတူပါ။ မျက်နှာပြင်မှာ '
                'မြင်ရသမျှ — စာတွေ၊ နာမည်တွေ၊ နံပါတ်တွေ — ပုံထဲ ပါပါမယ်။\n\n'
                'ဒီတွဲတာက ပုံတစ်ပုံပဲ ဖြစ်ပါတယ်။ ဆက်တိုက်ဖမ်းတာက '
                '"Live မှာ မျက်နှာပြင် ဆက်တိုက်ဖမ်းပါ" ကို သီးသန့် '
                'ဖွင့်ထားမှသာ ဖြစ်ပါတယ် (အခု '
                '${_continuousEnabled ? 'ဖွင့်၊ live session အတွင်း $_continuousIntervalSeconds စက္ကန့်တိုင်း၊ မပြောင်းတဲ့ပုံ ကျော်၊ ပြောင်းတဲ့ပုံကို နောက် live အလှည့်နဲ့ တွဲ၊ သီးသန့် မပို့၊ private mode / app နောက်ကွယ်မှာ ရပ်ထား၊ session နဲ့ ရပ်' : 'ပိတ်'} '
                'ထားပါတယ်)။ Private mode (အခု '
                '${_privateMode ? 'ဖွင့်' : 'ပိတ်'}) နဲ့ မတွဲရမယ့် app '
                'စာရင်း${_excludedApps.isEmpty ? '' : ' (${_excludedApps.join(', ')})'} '
                'က မျက်နှာပြင် တွဲတာကို ပိတ်ပါတယ်။ Demo နဲ့ '
                'အမြန်အမိန့်တွေက မျက်နှာပြင်ကို မဖမ်းပါ၊ မပို့ပါ။',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(s.attachScreen),
          ),
        ],
      ),
    );
  }

  Future<void> _runDemo() async {
    if (_live.active || _running) return;
    setState(() {
      _mode = AgentMode.dryRun;
      _askController.text = 'open Chrome and search for weather in Yangon';
    });
    _seeItWorkDemo = true;
    if (!_firstRunDemoTried) {
      setState(() => _firstRunDemoTried = true);
      unawaited(_persistSettings());
    }
    try {
      await _run();
    } finally {
      _seeItWorkDemo = false;
    }
  }

  Future<void> _run() async {
    // In a typed live turn, Run / Enter sends the turn instead.
    final typedCompleter = _liveTypedCompleter;
    if (_live.active && typedCompleter != null && !typedCompleter.isCompleted) {
      final turn = _askController.text.trim();
      if (turn.isEmpty) {
        _askFocus.requestFocus();
        return;
      }
      typedCompleter.complete(turn);
      return;
    }
    final request = _askController.text.trim();
    if (request.isEmpty || _running || _live.active) {
      if (request.isEmpty) _askFocus.requestFocus();
      return;
    }
    await _runRequest(request);
  }

  StepDecider _buildDecider({bool allowModel = true}) {
    final configured =
        _settings.kind != ProviderKind.demo &&
        _settings.baseUrl.trim().isNotEmpty &&
        _settings.model.trim().isNotEmpty;
    return StepDecider(
      askModel: allowModel && _askModelToDecide,
      providerConfigured: configured,
      providerDecide:
          widget.providerDecideOverride ??
          (system, user) => _planner.decideRaw(
            _settings,
            systemPrompt: system,
            userPrompt: user,
          ),
    );
  }

  /// Speaks the final summary when "Speak results" is on (v0.5.0).
  /// Only the summary — never steps, never screen content. A plain
  /// failure (no engine/voice/tool) is logged, not hidden.
  void _speakSummary(String summary) {
    if (!_speakResults) return;
    unawaited(
      _tts.speak(summary, burmese: _burmese).then((result) {
        if (!result.ok && mounted) {
          _addLog(
            const AgentAction(kind: ActionKind.note, label: 'Speak results'),
            StepStatus.planned,
            result.message ?? 'Speech output is not available.',
          );
        }
      }),
    );
  }

  /// Plans and runs one request through the mode rules, the safety
  /// gate and (in Background/Drive) the per-step decider. Records
  /// bench timings for the last run. Returns a short outcome line.
  Future<String> _runRequest(
    String request, {
    ScreenFrame? liveFrame,
    DateTime? screenCapturedAt,
    bool liveTurn = false,

    /// A routine's pre-expanded instant/Demo plan (v1.1.0). When
    /// set, planning is skipped entirely: no provider call, no
    /// screen sent, model decider disabled — but mode rules, the
    /// safety gate on every step, Stop/pause and history apply
    /// exactly as for a typed request.
    List<AgentAction>? preplannedPlan,
  }) async {
    setState(() {
      _running = true;
      _stopRequested = false;
      _paused = false;
    });
    unawaited(_syncFloatingOverlay());
    final runModeLabel = _mode.label;
    final isDemoPlan = _settings.kind == ProviderKind.demo || _seeItWorkDemo;
    final planSettings = _seeItWorkDemo ? const ProviderSettings() : _settings;
    final bench = BenchRecorder(clock: _clock)
      ..startRun(request: request, modeLabel: runModeLabel);
    if (preplannedPlan == null) _lastRequest = request;
    var executed = 0;
    var planned = 0;
    var skipped = 0;
    var failed = 0;

    List<AgentAction> plan;
    DateTime? planScreenCapturedAt = screenCapturedAt;
    final planStart = _clock.nowMs();
    if (preplannedPlan != null) {
      plan = preplannedPlan;
      if (_screen.hasFrame && !liveTurn) {
        _addLog(
          AgentAction(kind: ActionKind.note, label: request),
          StepStatus.planned,
          'Routine — the attached screen was not sent anywhere.',
        );
      }
    } else {
      try {
        // Custom pack phrases match first, before built-in instant
        // commands and before the planner. The matched step still goes
        // through the safety gate below like every other step.
        final packMatch = _customPack?.match(request);
        final instant = packMatch == null
            ? _instant.parse(request, last: _lastAction)
            : [packMatch.action];
        if (packMatch != null) {
          _addLog(
            AgentAction(kind: ActionKind.note, label: request),
            StepStatus.planned,
            'pack phrase matched: "${packMatch.entry.phrase}" => '
            '${packMatch.entry.actionLine}',
          );
        }
        // Screen-privacy gate (v0.6.0): private mode and per-app
        // exclusions block attaching a screen to this turn. They
        // never block the instant/Demo/planner work itself.
        final excludedMatch = ScreenPrivacy.matchingExcludedApp(
          _excludedApps,
          request: request,
          actions: instant ?? const [],
        );
        void logScreenBlocked(String detail) => _addLog(
          AgentAction(kind: ActionKind.note, label: request),
          StepStatus.planned,
          detail,
        );
        if (instant != null) {
          if (liveFrame != null) {
            // A pending continuous frame is never sent alone, and
            // instant commands never send it: keep it for a later
            // turn by resetting the change-gate baseline.
            _continuous.noteFrameNotSent();
            logScreenBlocked(
              'Instant command — the pending continuous screen frame '
              'was not sent anywhere.',
            );
          } else if (_screen.hasFrame && !liveTurn) {
            logScreenBlocked(
              _privateMode
                  ? 'Private mode is ON — the attached screen was not '
                        'sent anywhere and has been removed.'
                  : excludedMatch != null
                  ? '"$excludedMatch" is on your never-attach list, so '
                        'the attached screen was not sent anywhere and '
                        'has been removed for this turn.'
                  : packMatch != null
                  ? 'Pack phrase — the attached screen was not sent anywhere.'
                  : 'Instant command — the attached screen was not sent anywhere.',
            );
            if ((_privateMode || excludedMatch != null) && mounted) {
              setState(() {
                _screen.detach();
                _frameCapturedAt = null;
              });
            }
          }
          for (final note in AppNotes.matching(_notes, request: request)) {
            _addLog(
              AgentAction(kind: ActionKind.note, label: request),
              StepStatus.planned,
              'Instant command — the note for ${note.app} was not applied.',
            );
          }
          plan = instant;
        } else {
          var frameToSend = isDemoPlan
              ? null // Demo is offline: a screen is never sent.
              : liveTurn
              ? liveFrame
              : (_screen.willSend ? _screen.frame : null);
          // Private mode / excluded app: no planner screen, plainly
          // logged, frame dropped so it cannot ride a later turn.
          if (_privateMode) {
            if (frameToSend != null || _screen.hasFrame) {
              logScreenBlocked(
                'Private mode is ON — no screen was attached to the '
                'planner for this turn.',
              );
            }
            if (liveFrame != null) _continuous.noteFrameNotSent();
            frameToSend = null;
            if (!liveTurn && _screen.hasFrame && mounted) {
              setState(() {
                _screen.detach();
                _frameCapturedAt = null;
              });
            }
          } else if (excludedMatch != null) {
            if (frameToSend != null || _screen.hasFrame) {
              logScreenBlocked(
                '"$excludedMatch" is on your never-attach list, so no '
                'screen was attached to the planner for this turn.',
              );
            }
            if (liveFrame != null) _continuous.noteFrameNotSent();
            frameToSend = null;
            if (!liveTurn && _screen.hasFrame && mounted) {
              setState(() {
                _screen.detach();
                _frameCapturedAt = null;
              });
            }
          } else if (!liveTurn && _screen.hasFrame && frameToSend == null) {
            logScreenBlocked(
              isDemoPlan
                  ? 'Demo plan — the attached screen was not sent anywhere.'
                  : 'Screen attached but not sent: "Send screen to model" '
                        'is off in Provider settings.',
            );
          }
          if (frameToSend != null && !liveTurn) {
            planScreenCapturedAt = _frameCapturedAt;
          }
          void plannerNote(String note) => _addLog(
            AgentAction(kind: ActionKind.note, label: request),
            StepStatus.planned,
            note,
          );
          if (frameToSend != null && _excludedApps.isNotEmpty) {
            // The plan itself might open an excluded app even when
            // the request never named it. The only way to guarantee
            // "screen never attached for that turn" is to check a
            // text-only first plan before any image is sent. This
            // extra provider call happens only when exclusions are
            // set and a screen would otherwise be sent.
            logScreenBlocked(
              'Never-attach list is set, so this turn was planned '
              'first without the screen to check for an excluded '
              'open-app step before sending any image.',
            );
            final textOnlyPlan =
                await (widget.plannerOverride ?? _planner.plan)(
                  request,
                  planSettings,
                  notes: _notes,
                  onNote: plannerNote,
                );
            final openMatch = ScreenPrivacy.matchingExcludedApp(
              _excludedApps,
              actions: textOnlyPlan,
            );
            if (openMatch != null) {
              logScreenBlocked(
                'The plan opens "$openMatch", which is on your '
                'never-attach list, so no screen was attached to '
                'this turn. The text-only plan is used.',
              );
              if (liveFrame != null) _continuous.noteFrameNotSent();
              frameToSend = null;
              if (!liveTurn && mounted) {
                setState(() {
                  _screen.detach();
                  _frameCapturedAt = null;
                });
              }
              plan = textOnlyPlan;
            } else {
              plan = await (widget.plannerOverride ?? _planner.plan)(
                request,
                planSettings,
                screen: frameToSend,
                notes: _notes,
                onNote: plannerNote,
              );
              // Honest limit: the screen plan can differ from the
              // text-only check. If it opens an excluded app, the
              // image has already been sent for this turn and cannot
              // be unsent — say so plainly instead of hiding it.
              final lateMatch = ScreenPrivacy.matchingExcludedApp(
                _excludedApps,
                actions: plan,
              );
              if (lateMatch != null) {
                logScreenBlocked(
                  'Warning: the screen plan opens "$lateMatch" '
                  '(never-attach list) even though the text-only '
                  'check did not. The screen image was already sent '
                  'for this turn and cannot be unsent.',
                );
              }
            }
          } else {
            plan = await (widget.plannerOverride ?? _planner.plan)(
              request,
              planSettings,
              screen: frameToSend,
              notes: _notes,
              onNote: plannerNote,
            );
          }
          if (frameToSend != null) {
            _addLog(
              AgentAction(kind: ActionKind.note, label: request),
              StepStatus.planned,
              'One screen image (${frameToSend.sizeLabel}) was sent to '
              '${_settings.kind.label} with this request.',
            );
            // Rescale planner click/drag coordinates from frame
            // space to display space (v0.6.0); log every scaled or
            // deliberately unscaled coordinate. No guessing when a
            // size is unknown.
            final scaled = CoordinateScaler.scalePlan(plan, frameToSend);
            plan = scaled.plan;
            for (final line in scaled.logLines) {
              _addLog(
                AgentAction(kind: ActionKind.note, label: request),
                StepStatus.planned,
                line,
              );
            }
            final display = CoordinateScaler.knownDisplaySize(frameToSend);
            _previewReferenceWidth =
                (display?.width ?? frameToSend.effectiveWidth).toDouble();
            _previewReferenceHeight =
                (display?.height ?? frameToSend.effectiveHeight).toDouble();
            if (_previewReferenceWidth == 0) _previewReferenceWidth = null;
            if (_previewReferenceHeight == 0) _previewReferenceHeight = null;
            if (!liveTurn && mounted) {
              // One-shot: the next request starts with no screen attached.
              setState(() {
                _screen.consumeSentFrame();
                _frameCapturedAt = null;
              });
            }
          } else {
            _previewReferenceWidth = null;
            _previewReferenceHeight = null;
          }
        }
      } on ProviderException catch (e) {
        bench.recordPlan(_clock.nowMs() - planStart);
        _addLog(
          AgentAction(kind: ActionKind.note, label: request),
          StepStatus.failed,
          e.message,
        );
        if (mounted) {
          setState(() {
            _running = false;
            _paused = false;
            _lastBench = bench.finish();
            _previewAction = null;
          });
          unawaited(_syncFloatingOverlay());
        }
        if (!_stopRequested) {
          _speakSummary(
            SpeechOutput.planningFailedSummary(
              message: e.message,
              burmese: _burmese,
            ),
          );
        }
        final outcome = 'planning failed: ${e.message}';
        await _recordHistory(
          request: request,
          modeLabel: runModeLabel,
          resultSummary: outcome,
          stepsCount: 0,
        );
        return outcome;
      }
    }
    bench.recordPlan(_clock.nowMs() - planStart);

    // Auto-minimize (v1.1.0, Android, opt-in + consented): a
    // Background run moves Mm Freefall to the back before its
    // steps so it does not cover the app being acted in — unless
    // a step needs a confirmation dialog (gate) or the model
    // decider could ask for one, because that dialog must stay
    // reachable. Never for live turns (voice/typing need the app).
    if (!liveTurn &&
        _mode == AgentMode.background &&
        _isAndroid &&
        _autoMinimizeInBackground) {
      if (Routines.planNeedsConfirmation(plan)) {
        _addLog(
          AgentAction(kind: ActionKind.note, label: request),
          StepStatus.planned,
          'Auto-minimize skipped: a step in this plan needs your '
          'confirmation, so Mm Freefall stays in front where you '
          'can answer it.',
        );
      } else if (_askModelToDecide &&
          _settings.kind != ProviderKind.demo &&
          preplannedPlan == null) {
        _addLog(
          AgentAction(kind: ActionKind.note, label: request),
          StepStatus.planned,
          'Auto-minimize skipped: "Ask model to decide" is on and '
          'a model verdict could need your confirmation, so '
          'Mm Freefall stays in front.',
        );
      } else {
        final moved = await _androidCompanion.moveToBack();
        if (moved) {
          _returnNotePending = true;
          _addLog(
            AgentAction(kind: ActionKind.note, label: request),
            StepStatus.planned,
            'Auto-minimize: Mm Freefall moved to the back for this '
            'Background run. Return from Recents or the app icon '
            'to see the log and Stop.',
          );
        } else {
          _addLog(
            AgentAction(kind: ActionKind.note, label: request),
            StepStatus.planned,
            'Auto-minimize: Android would not move Mm Freefall to '
            'the back, so it stays in front for this run.',
          );
        }
      }
    }

    final decider = _buildDecider(allowModel: preplannedPlan == null);
    for (final action in plan) {
      await _waitWhilePaused();
      if (_stopRequested) {
        _addLog(
          action,
          StepStatus.refused,
          'Stopped by you. Remaining steps were not run.',
        );
        skipped++;
        break;
      }
      if (!mounted) return 'stopped (screen closed)';
      setState(() => _previewAction = action);

      final gate = _gate.evaluate(action);
      if (gate.isRefused) {
        // A gate refusal is final; no decider verdict overrides it.
        _addLog(action, StepStatus.refused, gate.reason);
        bench.recordStep(label: action.label, decideMs: 0, executeMs: 0);
        skipped++;
        continue;
      }

      // Per-step decision (Background/Drive only; Dry-run/Guide plan
      // only, so there is nothing to decide before executing).
      var decideMs = 0;
      var decision = const StepDecision(
        verdict: DecisionVerdict.forMe,
        reason: 'plan-only mode',
        source: DecisionSource.heuristic,
      );
      if (_mode.executes) {
        final decideStart = _clock.nowMs();
        decision = await decider.decide(
          action,
          requestText: request,
          screenAgeMs: planScreenCapturedAt == null
              ? null
              : DateTime.now().difference(planScreenCapturedAt).inMilliseconds,
          onNote: (note) => _addLog(action, StepStatus.planned, note),
        );
        decideMs = _clock.nowMs() - decideStart;
        _addLog(action, StepStatus.planned, decision.logLine);
      }

      final outcome = resolveStepOutcome(gate, decision);
      if (outcome == StepOutcome.skip) {
        _addLog(
          action,
          StepStatus.skipped,
          'Skipped by decider (${decision.verdict.wire}): '
          '${decision.reason}',
        );
        bench.recordStep(label: action.label, decideMs: decideMs, executeMs: 0);
        skipped++;
        continue;
      }

      var confirmedRisky = false;
      if (outcome == StepOutcome.confirmFirst) {
        final reason = gate.needsConfirm
            ? gate.reason
            : 'Decider marked this step risky: ${decision.reason}';
        final ok = await _confirmRisky(action, reason);
        if (!mounted) return 'stopped (screen closed)';
        if (ok != true) {
          _addLog(
            action,
            StepStatus.refused,
            'You did not confirm, so this step was skipped.',
          );
          bench.recordStep(
            label: action.label,
            decideMs: decideMs,
            executeMs: 0,
          );
          skipped++;
          continue;
        }
        confirmedRisky = true;
        _addLog(action, StepStatus.confirmed, 'You confirmed this step.');
      }

      _lastAction = action;
      if (!_mode.executes) {
        _addLog(
          action,
          StepStatus.planned,
          _mode == AgentMode.guide
              ? 'Guide: shown in the companion preview, not executed.'
              : 'Dry-run: planned only, not executed.',
        );
        bench.recordStep(label: action.label, decideMs: decideMs, executeMs: 0);
        planned++;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        continue;
      }

      final executeStart = _clock.nowMs();
      if (action.kind == ActionKind.screenshot) {
        final ok = await _attachScreen(fromStep: true, requestText: request);
        _addLog(
          action,
          ok ? StepStatus.executed : StepStatus.failed,
          ok
              ? 'Screenshot attached — preview shown, sent only when you run with a model.'
              : 'Screenshot was not captured. Nothing was sent.',
        );
        bench.recordStep(
          label: action.label,
          decideMs: decideMs,
          executeMs: _clock.nowMs() - executeStart,
        );
        if (ok) {
          executed++;
        } else {
          failed++;
        }
        continue;
      }
      final result = await _executor.execute(
        action,
        _mode,
        confirmedRisky: confirmedRisky,
        requestText: request,
      );
      _addLog(
        action,
        result.ok ? StepStatus.executed : StepStatus.failed,
        result.message,
      );
      bench.recordStep(
        label: action.label,
        decideMs: decideMs,
        executeMs: _clock.nowMs() - executeStart,
      );
      if (result.ok) {
        executed++;
      } else {
        failed++;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }

    final stoppedByUser = _stopRequested;
    if (mounted) {
      setState(() {
        _running = false;
        _stopRequested = false;
        _paused = false;
        _lastBench = bench.finish();
        // Companion dot returns to its corner after the run.
        _previewAction = null;
      });
      unawaited(_syncFloatingOverlay());
    }
    if (!stoppedByUser) {
      _speakSummary(
        SpeechOutput.runSummary(
          executes: _mode.executes,
          modeLabel: _mode.label,
          executed: executed,
          planned: planned,
          skipped: skipped,
          failed: failed,
          burmese: _burmese,
        ),
      );
    }
    final outcome = _mode.executes
        ? '$executed executed, $skipped skipped, $failed failed'
        : '$planned planned ($runModeLabel, nothing executed), '
              '$skipped skipped';
    await _recordHistory(
      request: request,
      modeLabel: runModeLabel,
      resultSummary: outcome,
      stepsCount: plan.length,
    );
    return outcome;
  }

  // ---------------------------------------------------------- live session

  Future<void> _startLive() async {
    if (_live.active || _running) return;
    final s = _s;
    // Demo live (v0.9.1): fully offline, no API key, no refusal.
    final isDemo = LiveSession.isOfflineDemo(_settings.kind);
    final destination = isDemo
        ? s.pick('Demo (offline, on this device)', 'Demo (offline, ဒီစက်ထဲမှာ)')
        : '${_settings.kind.label} at ${_settings.baseUrl} '
              '(model ${_settings.model})';
    final voiceLine = _voice.viaBrainWhisper
        ? s.pick(
            'The microphone records again after each turn; each '
                'recording is transcribed by a local whisper server '
                'through the Go brain on this machine. No partials. '
                'You can also type a turn and tap Send turn.',
            'အလှည့်တိုင်းပြီးရင် မိုက်ခရိုဖုန်းက ပြန် မှတ်တမ်းတင်ပါမယ်။ '
                'အသံကို ဒီစက်ထဲက whisper server က Go brain ကနေ '
                'စာသားပြောင်းပါမယ်။ ကြားစာ မပြပါ။ '
                'ရိုက်ပြီးလည်း Send turn နှိပ်နိုင်ပါတယ်။',
          )
        : _voice.nativeSupported
        ? s.pick(
            'The microphone listens again after each turn; the system '
                'speech service may process the audio. You can also '
                'type a turn and tap Send turn — if voice fails, '
                'the session stays open for typing.',
            'အလှည့်တိုင်းပြီးရင် မိုက်ခရိုဖုန်းက ပြန်နားထောင်ပါမယ်။ '
                'စနစ် အသံဝန်ဆောင်မှုက အသံကို စီမံနိုင်ပါတယ်။ '
                'ရိုက်ပြီးလည်း Send turn နှိပ်နိုင်ပါတယ် — အသံ '
                'မရရင် session က ရိုက်ဖို့ ပွင့်နေပါမယ်။',
          )
        : s.pick(
            'Voice is not available on this platform, so live turns '
                'are typed.',
            'ဒီစက်မှာ အသံ မရလို့ live အလှည့်တွေကို ရိုက်ရပါမယ်။',
          );
    final excludedLine = isDemo || _excludedApps.isEmpty
        ? ''
        : s.pick(
            '\n\nNever-attach list: ${_excludedApps.join(', ')}. '
                'A turn that mentions one of these apps, or whose '
                'plan opens one, gets no screen image.',
            '\n\nမတွဲရမယ့် စာရင်း: ${_excludedApps.join(', ')}။ '
                'ဒီ app တစ်ခု ပါတဲ့ အလှည့် သို့မဟုတ် တစ်ခုကို '
                'ဖွင့်တဲ့ အစီအစဉ်မှာ မျက်နှာပြင်ပုံ မပါပါ။',
          );
    final screenLine = isDemo
        ? s.liveDemoOffline
        : _privateMode
        ? s.pick(
            'Private mode is ON: no screen frames are captured, '
                'continuously or per turn, and none are sent in '
                'this session. Only your turn text goes to '
                '$destination.',
            'Private mode ဖွင့်ထားပါတယ်: ဒီ session မှာ '
                'မျက်နှာပြင်ပုံ ဆက်တိုက်လည်း မဖမ်းပါ၊ အလှည့်တိုင်းလည်း '
                'မဖမ်းပါ၊ မပို့ပါ။ အလှည့်စာသားပဲ $destination ဆီ '
                'သွားပါမယ်။',
          )
        : _screen.sendEnabled && !_caps.screenAttachAttemptable
        ? _caps.screenUnavailableMessage(burmese: _burmese)
        : _screen.sendEnabled && _continuousEnabled
        ? s.pick(
            '"Send screen to model" and "Continuous screen in '
                'Live" are ON: a screen frame is captured every '
                '$_continuousIntervalSeconds seconds during this '
                'session only (your device may ask once for its '
                'own screen-capture permission). Unchanged frames '
                'are skipped on this device; a changed frame is '
                'attached to your next turn and sent to '
                '$destination with that turn — never sent by '
                'itself without a request. Capture pauses while '
                'private mode is on or the app is backgrounded, '
                'stops when the session ends, and kept/skipped '
                'counts are logged.',
            '"မျက်နှာပြင်ကို model ဆီ ပို့ပါ" နဲ့ "Live မှာ '
                'မျက်နှာပြင် ဆက်တိုက်ဖမ်းပါ" ဖွင့်ထားပါတယ်: '
                'ဒီ session အတွင်းမှာပဲ '
                '$_continuousIntervalSeconds စက္ကန့်တိုင်း '
                'မျက်နှာပြင်ပုံ ဖမ်းပါတယ် (စက်က မျက်နှာပြင်ဖမ်း '
                'ခွင့်ပြုချက် တစ်ခါ တောင်းနိုင်ပါတယ်)။ မပြောင်းတဲ့ပုံကို '
                'ဒီစက်မှာပဲ ကျော်ပါတယ်။ ပြောင်းတဲ့ပုံကို နောက် '
                'အလှည့်နဲ့ တွဲပြီး $destination ဆီ ပို့ပါတယ် — '
                'တောင်းဆိုချက်မရှိဘဲ သီးသန့် မပို့ပါ။ Private mode '
                'ဖွင့်ချိန် သို့မဟုတ် app နောက်ကွယ်မှာ ရပ်ထားပြီး '
                'session ပြီးရင် ရပ်ပါတယ်။ ထားတဲ့/ကျော်တဲ့ '
                'အရေအတွက်ကို မှတ်ပါတယ်။',
          )
        : _screen.sendEnabled
        ? s.pick(
            '"Send screen to model" is ON: a fresh screen frame is '
                'captured for each turn and sent to $destination, '
                'unless it looks unchanged (>98% similar) since the '
                'last frame sent. "Continuous screen in Live" is '
                'OFF, so nothing is captured between turns.',
            '"မျက်နှာပြင်ကို model ဆီ ပို့ပါ" ဖွင့်ထားပါတယ်: '
                'အလှည့်တိုင်း မျက်နှာပြင်ပုံ အသစ်ဖမ်းပြီး '
                '$destination ဆီ ပို့ပါမယ်။ နောက်ဆုံးပို့တဲ့ပုံနဲ့ '
                'မပြောင်းသလိုဖြစ်ရင် (>98% တူ) မပို့ပါ။ "Live မှာ '
                'မျက်နှာပြင် ဆက်တိုက်ဖမ်းပါ" ပိတ်ထားလို့ '
                'အလှည့်ကြားမှာ ဘာမှ မဖမ်းပါ။',
          )
        : s.pick(
            '"Send screen to model" is OFF: no screen frames are '
                'captured or sent in this session'
                '${_continuousEnabled ? ' ("Continuous screen in Live" needs it on too)' : ''}. '
                'Only your turn text goes to $destination.',
            '"မျက်နှာပြင်ကို model ဆီ ပို့ပါ" ပိတ်ထားပါတယ်: '
                'ဒီ session မှာ မျက်နှာပြင်ပုံ မဖမ်းပါ၊ မပို့ပါ'
                '${_continuousEnabled ? ' ("Live မှာ မျက်နှာပြင် ဆက်တိုက်ဖမ်းပါ" အတွက်လည်း ဖွင့်ထားရပါမယ်)' : ''}။ '
                'အလှည့်စာသားပဲ $destination ဆီ သွားပါမယ်။',
          );
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.podcasts_outlined),
        title: Text(s.liveStart),
        content: SingleChildScrollView(
          child: Text(
            '${s.liveHonestLabel}\n\n$voiceLine\n\n$screenLine$excludedLine\n\n'
            '${s.pick('Mode: ${_mode.label}. ${s.modeExplanation(_mode.name)} Risky steps still ask first; passwords are always refused. Stop anytime with the big Stop button, or Esc (pause) then Esc again quickly (stop). Say or type "stop" to end.', 'ပုံစံ: ${_mode.label}။ ${s.modeExplanation(_mode.name)} အန္တရာယ်ရှိတဲ့ အဆင့်က အရင် မေးဆဲပါ။ စကားဝှက်ကို အမြဲ ငြင်းပါတယ်။ Stop ခလုတ်ကြီး သို့မဟုတ် Esc (ခဏရပ်) ပြီးရင် Esc မြန်မြန် (ရပ်) နဲ့ အချိန်မရွေး ရပ်နိုင်ပါတယ်။ "stop" လို့ ပြော/ရိုက်ရင် ပြီးပါတယ်။')}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(s.liveStart),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (!isDemo && _screen.sendEnabled && !_screen.consentGiven) {
      setState(() => _screen.consentGiven = true);
      await _persistSettings();
      if (!mounted) return;
    }
    _frameGate.reset();
    setState(() {
      _live.start();
      _liveStatus = s.liveHonestLabel;
    });
    _addLog(
      const AgentAction(kind: ActionKind.note, label: 'Live session'),
      StepStatus.planned,
      isDemo
          ? 'Demo live session started (${_mode.label}, offline). '
                'Turn-based, not realtime streaming. Instant '
                'commands and the scripted Demo planner only; '
                'nothing leaves this device and no screen is sent.'
          : 'Live session started (${_mode.label}). Turn-based, not '
                'realtime streaming.',
    );
    if (!isDemo &&
        _continuousEnabled &&
        _screen.sendEnabled &&
        !_privateMode &&
        _caps.screenAttachAttemptable) {
      // Continuous capture for this session only (v0.6.0). The
      // native session is opened first (Android shows its system
      // consent once); a failure is logged plainly and turns stay
      // text-only rather than re-prompting per turn.
      _continuousForSession = true;
      _continuousCountsLogged = false;
      try {
        await _screenCapture.startContinuousSession();
        if (!_live.active || !mounted) {
          _stopContinuous();
          return;
        }
        _continuous.start(Duration(seconds: _continuousIntervalSeconds));
        _addLog(
          const AgentAction(kind: ActionKind.note, label: 'Continuous screen'),
          StepStatus.planned,
          'Continuous screen capture started: one frame every '
          '$_continuousIntervalSeconds seconds during this live '
          'session. Unchanged frames are skipped; a changed frame '
          'attaches to your next turn and is never sent alone.',
        );
      } on ScreenCaptureException catch (e) {
        _addLog(
          const AgentAction(kind: ActionKind.note, label: 'Continuous screen'),
          StepStatus.failed,
          'Continuous screen capture could not start: ${e.message} '
          'This live session continues without screen frames.',
        );
      }
    } else if (_continuousEnabled) {
      _addLog(
        const AgentAction(kind: ActionKind.note, label: 'Continuous screen'),
        StepStatus.planned,
        isDemo
            ? 'Demo live is offline, so continuous screen capture '
                  'does not run and no screen frame is sent.'
            : _privateMode
            ? 'Continuous screen is on in settings but private '
                  'mode is ON, so nothing is captured in this '
                  'session.'
            : !_screen.sendEnabled
            ? 'Continuous screen is on in settings but "Send '
                  'screen to model" is OFF, so nothing is captured '
                  'in this session.'
            : 'Continuous screen is on in settings but screen '
                  'capture is not available on this platform, so '
                  'nothing is captured in this session.',
      );
    }
    unawaited(_liveLoop());
  }

  Future<void> _liveLoop() async {
    final s = _s;
    while (_live.active && mounted) {
      await _waitWhilePaused();
      if (!_live.active || !mounted) break;

      String? request;
      if (_voice.supported) {
        // Typed and voice turns race (v0.9.1): speak, or type and
        // tap Send turn. A voice failure falls back to a typed
        // turn — the session (Demo included) stays open.
        setState(() {
          _live.phase = LivePhase.listening;
          _liveStatus =
              '${s.liveListening} '
              '${s.pick('Or type your turn and tap Send turn.', 'သို့မဟုတ် ရိုက်ပြီး Send turn နှိပ်ပါ။')}';
        });
        final voiceCompleter = Completer<String?>();
        final typedCompleter = Completer<String?>();
        _liveVoiceCompleter = voiceCompleter;
        _liveTypedCompleter = typedCompleter;
        _liveVoiceErrorFallback = false;
        await _startVoice();
        if (!_listening && _live.active && !_paused) {
          // Voice could not start (permission/unavailable/busy):
          // plain log + typed turn, never a dead session.
          _addLog(
            const AgentAction(kind: ActionKind.note, label: 'Live session'),
            StepStatus.failed,
            'Voice could not start, so this live turn is typed. '
            'The session stays open. ${_voiceStatus ?? ''}',
          );
          setState(() {
            _live.phase = LivePhase.waitingTyped;
            _liveStatus = '${_voiceStatus ?? ''} ${s.liveTypeTurn}';
          });
          _askFocus.requestFocus();
          request = await typedCompleter.future;
        } else {
          request = await Future.any([
            voiceCompleter.future,
            typedCompleter.future,
          ]);
          if (request == null &&
              _liveVoiceErrorFallback &&
              _live.active &&
              !_paused) {
            // Voice error mid-turn (e.g. Android error 5 after the
            // one native retry): type this turn instead.
            _addLog(
              const AgentAction(kind: ActionKind.note, label: 'Live session'),
              StepStatus.failed,
              'Voice stopped with an error, so this live turn is '
              'typed. The session stays open. ${_voiceStatus ?? ''}',
            );
            setState(() {
              _live.phase = LivePhase.waitingTyped;
              _liveStatus = '${_voiceStatus ?? ''} ${s.liveTypeTurn}';
            });
            _askFocus.requestFocus();
            request = await typedCompleter.future;
          }
        }
        _liveVoiceCompleter = null;
        _liveTypedCompleter = null;
        _liveVoiceErrorFallback = false;
        if (_listening) {
          // Typed turn won (or pause/stop): discard the listening
          // so no stale final lands in the next turn.
          await _cancelVoice();
        }
      } else {
        setState(() {
          _live.phase = LivePhase.waitingTyped;
          _liveStatus = s.liveTypeTurn;
        });
        final completer = Completer<String?>();
        _liveTypedCompleter = completer;
        _askFocus.requestFocus();
        request = await completer.future;
        _liveTypedCompleter = null;
      }

      if (!_live.active || !mounted) break;
      if (request == null) continue; // paused/stopped mid-listen
      final turnText = request.trim();
      if (turnText.isEmpty) continue;
      if (LiveSession.isStopPhrase(turnText)) {
        _addLog(
          const AgentAction(kind: ActionKind.note, label: 'Live session'),
          StepStatus.planned,
          'You said stop — live session ended.',
        );
        break;
      }

      final turn = _live.beginTurn();
      final turnStart = _clock.nowMs();
      setState(() {
        _live.phase = LivePhase.planning;
        _liveStatus = s.pick(
          'Live turn $turn: planning…',
          'Live အလှည့် $turn: အစီအစဉ်ချနေပါတယ်…',
        );
      });

      ScreenFrame? frameToSend;
      DateTime? capturedAt;
      final turnExcluded = ScreenPrivacy.matchingExcludedApp(
        _excludedApps,
        request: turnText,
      );
      void logTurnScreen(String detail, {bool failed = false}) => _addLog(
        AgentAction(kind: ActionKind.note, label: 'Live turn $turn screen'),
        failed ? StepStatus.failed : StepStatus.planned,
        detail,
      );
      if (LiveSession.isOfflineDemo(_settings.kind)) {
        // Demo live is offline: never capture a frame for a turn,
        // and a manually attached screen stays preview-only.
        _continuous.discardPending();
        if (_screen.hasFrame || _screen.sendEnabled) {
          logTurnScreen(
            'Demo live (offline) — the attached screen was not '
            'sent anywhere; it stays as a preview only.',
          );
        }
      } else if (_privateMode) {
        // Private mode: continuous capture is paused and any
        // pending frame is dropped; the turn is text-only.
        _continuous.discardPending();
        if (_screen.sendEnabled || _continuousForSession) {
          logTurnScreen(
            'Private mode is ON — no screen attached to this turn.',
          );
        }
      } else if (turnExcluded != null) {
        _continuous.discardPending();
        if (_screen.sendEnabled || _continuousForSession) {
          logTurnScreen(
            '"$turnExcluded" is on your never-attach list, so no '
            'screen was attached to this turn.',
          );
        }
      } else if (_continuousForSession) {
        // Continuous mode: take the pending changed frame (never
        // captured or sent on its own). No pending frame means
        // the screen has not changed since the last turn.
        final pending = _continuous.takePending();
        if (pending != null) {
          frameToSend = pending.frame;
          capturedAt = pending.capturedAt;
          if (mounted) {
            setState(() {
              _screen.attach(pending.frame);
              _frameCapturedAt = capturedAt;
            });
          }
          logTurnScreen(
            'Changed continuous screen frame '
            '(${pending.frame.sizeLabel}) attached to this turn '
            'and sent to ${_settings.kind.label} '
            '(${_continuous.countsLabel}).',
          );
        } else {
          logTurnScreen(
            _continuous.failed
                ? 'Continuous screen capture is stopped after an '
                      'error, so this turn is text-only '
                      '(${_continuous.countsLabel}).'
                : 'Screen unchanged since the last frame sent, so '
                      'no screen was attached to this turn '
                      '(${_continuous.countsLabel}).',
          );
        }
      } else if (_screen.sendEnabled && _caps.screenAttachAttemptable) {
        try {
          final frame = await _screenCapture.capture();
          capturedAt = DateTime.now();
          if (_frameGate.shouldSend(frame)) {
            frameToSend = frame;
            _frameGate.markSent(frame);
            if (mounted) {
              setState(() {
                _screen.attach(frame);
                _frameCapturedAt = capturedAt;
              });
            }
            logTurnScreen(
              'Fresh screen frame (${frame.sizeLabel}) captured for '
              'this turn and sent to ${_settings.kind.label}.',
            );
          } else {
            logTurnScreen(
              'Screen looks unchanged (>98% similar to the last frame '
              'sent), so it was not re-sent this turn.',
            );
          }
        } on ScreenCaptureException catch (e) {
          logTurnScreen(
            '${e.message} This turn continues text-only.',
            failed: true,
          );
        }
      }
      if (!_live.active || !mounted) break;

      setState(() => _live.phase = LivePhase.acting);
      final outcome = await _runRequest(
        turnText,
        liveFrame: frameToSend,
        screenCapturedAt: capturedAt,
        liveTurn: true,
      );
      final elapsed = _clock.nowMs() - turnStart;
      _live.recordTurn(request: turnText, elapsedMs: elapsed, outcome: outcome);
      // Result is logged/shown; the turn summary is also spoken when
      // "Speak results" is on (inside _runRequest).
      _addLog(
        AgentAction(kind: ActionKind.note, label: 'Live turn $turn result'),
        StepStatus.planned,
        'Turn $turn done in ${elapsed}ms: $outcome. '
        '${_live.active ? 'Listening again.' : ''}',
      );
      if (mounted) setState(() {});
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    _stopContinuous(logCounts: true);
    _live.stop();
    if (_listening) await _stopVoice();
    if (mounted) {
      setState(() => _liveStatus = null);
    }
  }

  Future<bool?> _confirmRisky(AgentAction action, String reason) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.shield_outlined),
        title: const Text('Confirm this step'),
        content: Text('${action.label}\n\n$reason'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Skip this step'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Yes, do it'),
          ),
        ],
      ),
    );
  }

  void _addLog(AgentAction action, StepStatus status, String detail) {
    if (!mounted) return;
    setState(() {
      _log.insert(
        0,
        StepLogEntry(action: action, status: status, detail: detail),
      );
    });
  }

  Future<void> _openSettings() async {
    final result = await Navigator.of(context).push<SettingsResult>(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          initial: _settings,
          strings: _s,
          initialSendScreenToModel: _screen.sendEnabled,
          initialAppNotes: _notes,
          initialAskModelToDecide: _askModelToDecide,
          initialCustomPackText: _customPackText,
          initialSpeakResults: _speakResults,
          initialContinuousScreenInLive: _continuousEnabled,
          initialContinuousIntervalSeconds: _continuousIntervalSeconds,
          initialPrivateMode: _privateMode,
          initialExcludedApps: _excludedApps,
          initialAutoCheckUpdates: _autoCheckUpdates,
          initialSaveRunHistory: _saveRunHistory,
          updateChecker: widget.updateChecker,
          store: _store,
          capabilities: _caps,
          accessibilityChecker: widget.accessibilityChecker,
          providerTester: widget.providerTester,
        ),
      ),
    );
    if (result != null && mounted) {
      final wasPrivate = _privateMode;
      final wasContinuous = _continuousEnabled;
      final oldInterval = _continuousIntervalSeconds;
      final oldExcluded = _excludedApps;
      setState(() {
        _settings = result.provider;
        _screen.sendEnabled = result.sendScreenToModel;
        _notes = result.appNotes;
        _askModelToDecide = result.askModelToDecide;
        _speakResults = result.speakResults;
        if (!_speakResults) unawaited(_tts.stop());
        _customPackText = result.customPackText;
        _customPack = result.customPackText.trim().isEmpty
            ? null
            : const CustomPackParser().parse(result.customPackText).pack;
        _continuousEnabled = result.continuousScreenInLive;
        _continuousIntervalSeconds = result.continuousIntervalSeconds;
        _privateMode = result.privateMode;
        _screen.privateMode = result.privateMode;
        _excludedApps = result.excludedApps;
        _autoCheckUpdates = result.autoCheckUpdates;
        _saveRunHistory = result.saveRunHistory;
      });
      // Apply privacy changes immediately, mid-session included:
      // private mode drops any attached/pending frame and pauses
      // continuous capture (ticks check _privateMode); a changed
      // exclusion list drops the pending frame, which might show
      // a newly excluded app; turning continuous off stops it.
      if (_privateMode && !wasPrivate) {
        _continuous.discardPending();
        if (mounted) {
          setState(() {
            _screen.detach();
            _frameCapturedAt = null;
          });
        }
        _addLog(
          const AgentAction(kind: ActionKind.note, label: 'Private mode'),
          StepStatus.planned,
          'Private mode turned ON — attached/pending screen '
          'frames were dropped and continuous capture is paused.',
        );
      }
      if (oldExcluded.join('\n') != _excludedApps.join('\n')) {
        _continuous.discardPending();
      }
      if (_live.active && _continuousForSession) {
        if (!_continuousEnabled && wasContinuous) {
          // Stop capturing now. _continuousForSession stays true
          // so turns do not silently switch to per-turn capture
          // (which would re-prompt on Android); the rest of this
          // session is text-only for screen purposes.
          final counts = _continuous.countsLabel;
          _continuous.stop();
          _continuousCountsLogged = true;
          unawaited(_screenCapture.stopContinuousSession());
          _addLog(
            const AgentAction(
              kind: ActionKind.note,
              label: 'Continuous screen',
            ),
            StepStatus.planned,
            'Continuous screen turned off in settings — capture '
            'stopped ($counts). The rest of this live session '
            'continues without screen frames.',
          );
        } else if (_continuousEnabled &&
            _continuous.running &&
            oldInterval != _continuousIntervalSeconds) {
          final counts = _continuous.countsLabel;
          _continuous.stop();
          _continuous.start(Duration(seconds: _continuousIntervalSeconds));
          _addLog(
            const AgentAction(
              kind: ActionKind.note,
              label: 'Continuous screen',
            ),
            StepStatus.planned,
            'Continuous interval changed to '
            '$_continuousIntervalSeconds seconds ($counts so far; '
            'counts restart).',
          );
        }
      }
      if (_live.active &&
          !_continuousForSession &&
          _continuousEnabled &&
          _screen.sendEnabled &&
          !_privateMode &&
          (!wasContinuous || wasPrivate)) {
        _addLog(
          const AgentAction(kind: ActionKind.note, label: 'Continuous screen'),
          StepStatus.planned,
          'Continuous screen will start with the next live '
          'session; this session keeps the capture mode it '
          'started with.',
        );
      }
      await _persistSettings();
    }
  }

  // ------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _onEsc,
        const SingleActivator(LogicalKeyboardKey.space, control: true): () =>
            _askFocus.requestFocus(),
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              event.logicalKey != LogicalKeyboardKey.escape) {
            _onUserInputDuringRun();
          }
          return KeyEventResult.ignored;
        },
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _onUserInputDuringRun(),
          child: Scaffold(
            appBar: AppBar(
              title: Text(s.appName),
              actions: [
                TextButton(
                  onPressed: () {
                    setState(() => _burmese = !_burmese);
                    _syncRoutineReminders();
                    unawaited(_syncFloatingOverlay());
                  },
                  child: Text(_burmese ? 'EN' : 'မြန်မာ'),
                ),
                IconButton(
                  tooltip: s.runHistory,
                  icon: const Icon(Icons.history_outlined),
                  onPressed: _openHistory,
                ),
                IconButton(
                  tooltip: s.settings,
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: _openSettings,
                ),
              ],
            ),
            body: SafeArea(
              child: Column(
                children: [
                  if (_paused) _pauseBar(s),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final wide = constraints.maxWidth >= 900;
                        final left = _leftPane(s);
                        final right = _rightPane(s);
                        if (!wide) {
                          return ListView(
                            padding: const EdgeInsets.all(16),
                            children: [left, const SizedBox(height: 16), right],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 3,
                              child: ListView(
                                padding: const EdgeInsets.all(16),
                                children: [left],
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: ListView(
                                padding: const EdgeInsets.fromLTRB(
                                  0,
                                  16,
                                  16,
                                  16,
                                ),
                                children: [right],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Resume/Stop bar shown while a run/session is paused (Esc or
  /// the user's own input during a Background/Drive run).
  Widget _pauseBar(AppStrings s) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(Icons.pause_circle_outline, color: scheme.onErrorContainer),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Text(
                '${s.pausedTitle}: '
                '${_pauseReason == 'esc' ? s.pausedByEsc : s.pausedByInput}',
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
            FilledButton.icon(
              onPressed: _resume,
              icon: const Icon(Icons.play_arrow),
              label: Text(s.resume),
              style: FilledButton.styleFrom(minimumSize: const Size(120, 48)),
            ),
            FilledButton.icon(
              onPressed: _stopFully,
              icon: const Icon(Icons.stop_circle_outlined),
              label: Text(s.stop),
              style: FilledButton.styleFrom(
                minimumSize: const Size(120, 48),
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _leftPane(AppStrings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_privateMode) ...[
          Card(
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.visibility_off_outlined,
                    color: Theme.of(context).colorScheme.onSecondaryContainer,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      s.privateModeBanner,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(
                          context,
                        ).colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (!_checklistDismissed) ...[
          _onboardingCard(s),
          const SizedBox(height: 16),
        ],
        _statusDashboard(s),
        const SizedBox(height: 16),
        if (_isAndroid) ...[
          AccessibilityCard(
            strings: s,
            checker: widget.accessibilityChecker,
            initialStatus: _accessibilityStatus,
            onStatus: (status) {
              if (mounted && status != _accessibilityStatus) {
                setState(() => _accessibilityStatus = status);
              }
            },
          ),
          const SizedBox(height: 16),
        ],
        Text(s.tagline, style: Theme.of(context).textTheme.bodyLarge),
        if (_caps.platformLimitNote(burmese: _burmese) case final note?) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline),
                  const SizedBox(width: 12),
                  Expanded(child: Text(note)),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text(s.mode, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        // Narrow (phone) layout: four segments share ~358px at
        // 390px wide, so segment icons + the selected check stole
        // enough width to wrap "Background" as "Backgrou/nd".
        // Below 560px the icons and selected-check drop, labels
        // stay on one line (softWrap off), and the 48px touch
        // height is kept. Wider panes keep the icons.
        LayoutBuilder(
          builder: (context, constraints) {
            final narrow = constraints.maxWidth < 560;
            return SegmentedButton<AgentMode>(
              key: const ValueKey('mode-segmented'),
              showSelectedIcon: !narrow,
              segments: [
                for (final mode in AgentMode.values)
                  ButtonSegment<AgentMode>(
                    value: mode,
                    enabled: _caps.modeAllowed(mode),
                    icon: narrow ? null : Icon(_modeIcon(mode), size: 18),
                    label: Text(
                      mode.label,
                      softWrap: false,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
              ],
              selected: {_mode},
              onSelectionChanged: _running
                  ? null
                  : (selection) => _selectMode(selection.first),
              style: SegmentedButton.styleFrom(
                minimumSize: const Size(0, 48),
                padding: EdgeInsets.symmetric(horizontal: narrow ? 2 : 4),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        Text(
          s.modeExplanation(_mode.name),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        if (_caps.guideOnly) ...[
          const SizedBox(height: 8),
          Text(
            _caps.executionUnavailableMessage(burmese: _burmese),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _askController,
          focusNode: _askFocus,
          minLines: 1,
          maxLines: 3,
          textInputAction: TextInputAction.send,
          onSubmitted: (_) => _run(),
          decoration: InputDecoration(
            hintText: s.askHint,
            border: const OutlineInputBorder(),
            prefixIcon: const Icon(Icons.chat_bubble_outline),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: _talkButton(s)),
            const SizedBox(width: 12),
            FilledButton.icon(
              onPressed: _running ? null : _run,
              icon: _running
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow),
              label: Text(s.run),
              style: FilledButton.styleFrom(minimumSize: const Size(104, 56)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(s.talkHint, style: Theme.of(context).textTheme.bodySmall),
        if (_voiceStatus != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                _listening ? Icons.mic : Icons.info_outline,
                size: 18,
                color: _listening ? Theme.of(context).colorScheme.error : null,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(_voiceStatus!)),
              if (_listening)
                TextButton(onPressed: _cancelVoice, child: Text(s.cancel)),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: (_running || _screen.capturing || _privateMode)
                    ? null
                    : _attachScreen,
                icon: _screen.capturing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.screenshot_monitor_outlined),
                label: Text(
                  _screen.capturing
                      ? s.pick('Capturing…', 'ဖမ်းနေပါတယ်…')
                      : s.attachScreen,
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              ),
            ),
            if (_screen.hasFrame) ...[
              const SizedBox(width: 12),
              TextButton.icon(
                onPressed: _running
                    ? null
                    : () => setState(() {
                        _screen.detach();
                        _frameCapturedAt = null;
                      }),
                icon: const Icon(Icons.close),
                label: Text(s.removeScreen),
              ),
            ],
          ],
        ),
        if (_screen.hasFrame) ...[
          const SizedBox(height: 8),
          Text(
            '${_screen.frame!.sizeLabel} · '
            '${_settings.kind == ProviderKind.demo
                ? s.screenAttachedDemoNotSent
                : _screen.willSend
                ? s.screenAttachedWillSend
                : s.screenAttachedNotSent}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 8),
        Text(s.focusAskHint, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 16),
        _liveCard(s),
        const SizedBox(height: 16),
        KeyedSubtree(key: _routinesKey, child: _routinesCard(s)),
        if (_running && !_live.active) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _stop,
            icon: const Icon(Icons.stop_circle_outlined),
            label: Text('${s.stop}  (Esc)'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
          ),
        ],
        const SizedBox(height: 16),
        Text(s.examples, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final example in const [
              'scroll down',
              'အောက်ဆင်း',
              'နောက်ပြန်',
              'next tab',
              'zoom in',
              'press ctrl+l',
              'open Chrome and search for weather in Yangon',
            ])
              ActionChip(
                label: Text(example),
                onPressed: _running
                    ? null
                    : () {
                        setState(() => _askController.text = example);
                        _run();
                      },
              ),
          ],
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: Text(
                s.stepLog,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton.icon(
              onPressed: _log.isEmpty ? null : () => setState(_log.clear),
              icon: const Icon(Icons.delete_sweep_outlined),
              label: Text(s.clearLog),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_log.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                s.pick(
                  'No steps yet. Try an instant command above — in Dry-run nothing is executed.',
                  'အဆင့် မရှိသေးပါ။ အပေါ်က အမြန်အမိန့် စမ်းပါ — Dry-run မှာ ဘာမှ မလုပ်ပါ။',
                ),
              ),
            ),
          )
        else
          for (final entry in _log) _logTile(entry),
      ],
    );
  }

  /// Push-to-talk: hold to talk, release to stop. Tap toggles listening
  /// for accessibility. Final words fill the ask box; Run is separate.
  Widget _talkButton(AppStrings s) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = !_running && !_transcribing;
    return Semantics(
      button: true,
      label: '${s.talk}. ${s.talkSub}',
      child: GestureDetector(
        onTap: enabled ? _talkTap : null,
        onLongPressStart: enabled ? (_) => _startVoice() : null,
        onLongPressEnd: enabled ? (_) => _stopVoice() : null,
        child: Container(
          height: 56,
          decoration: BoxDecoration(
            color: !enabled
                ? scheme.surfaceContainerHighest
                : _listening
                ? scheme.error
                : scheme.primary,
            borderRadius: BorderRadius.circular(28),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                _listening ? Icons.stop_circle_outlined : Icons.mic,
                color: !enabled
                    ? scheme.onSurfaceVariant
                    : _listening
                    ? scheme.onError
                    : scheme.onPrimary,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  _listening
                      ? s.pick('Listening…', 'နားထောင်နေပါတယ်…')
                      : '${s.talk} · ${s.talkSub}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: !enabled
                        ? scheme.onSurfaceVariant
                        : _listening
                        ? scheme.onError
                        : scheme.onPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rightPane(AppStrings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_brainRelevant) ...[_brainCard(s), const SizedBox(height: 16)],
        _companionCard(s),
        if (_isAndroid) ...[const SizedBox(height: 16), _backgroundCard(s)],
        if (_lastBench != null) ...[const SizedBox(height: 16), _benchCard(s)],
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.hub_outlined),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.provider,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: _openSettings,
                      child: Text(s.pick('Change', 'ပြောင်းပါ')),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(_settings.kind.label),
                if (_settings.kind != ProviderKind.demo) ...[
                  const SizedBox(height: 4),
                  Text(
                    '${_settings.model} · ${_settings.baseUrl}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ] else
                  Text(
                    s.pick(
                      'Demo (offline) is selected: demo plans and live sessions work with no model, no API key and no internet. Instant commands always work too.',
                      'Demo (offline) ရွေးထားပါတယ်: demo အစီအစဉ်နဲ့ live session တွေက model/API key/အင်တာနက် မလိုဘဲ အလုပ်လုပ်ပါတယ်။ အမြန်အမိန့်တွေလည်း အမြဲ ရပါတယ်။',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      _screen.sendEnabled
                          ? Icons.screenshot_monitor_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _screen.sendEnabled
                            ? s.pick(
                                'Send screen to model: ON (only an attached screen, only on Run).',
                                'မျက်နှာပြင်ကို model ဆီ ပို့ပါ: ဖွင့် (တွဲထားတဲ့ပုံပဲ၊ Run နှိပ်မှပဲ)။',
                              )
                            : s.pick(
                                'Send screen to model: OFF.',
                                'မျက်နှာပြင်ကို model ဆီ ပို့ပါ: ပိတ်။',
                              ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      _privateMode
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _privateMode
                            ? s.pick(
                                'Private mode: ON (no screen attached, '
                                    'captured or sent).',
                                'Private mode: ဖွင့် (မျက်နှာပြင် '
                                    'မတွဲ၊ မဖမ်း၊ မပို့)။',
                              )
                            : s.pick(
                                'Private mode: OFF. Continuous screen '
                                    'in Live: '
                                    '${_continuousEnabled ? 'ON (every $_continuousIntervalSeconds s)' : 'OFF'}. '
                                    'Never-attach apps: '
                                    '${_excludedApps.isEmpty ? 'none' : _excludedApps.join(', ')}.',
                                'Private mode: ပိတ်။ Live ဆက်တိုက်'
                                    'မျက်နှာပြင်: '
                                    '${_continuousEnabled ? 'ဖွင့် ($_continuousIntervalSeconds စက္ကန့်တိုင်း)' : 'ပိတ်'}။ '
                                    'မတွဲရမယ့် app: '
                                    '${_excludedApps.isEmpty ? 'မရှိ' : _excludedApps.join(', ')}။',
                              ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.note_alt_outlined, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.pick(
                          'Per-app notes: ${_notes.length} saved. '
                              'Guidance only — never disables a '
                              'confirmation.',
                          'App အလိုက် မှတ်စု: ${_notes.length} ခု '
                              'သိမ်းထားပါတယ်။ လမ်းညွှန်ပဲ — အတည်ပြုချက်ကို '
                              'မပိတ်ပါ။',
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.rule_outlined, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _askModelToDecide && _settings.kind != ProviderKind.demo
                            ? s.pick(
                                'Ask model to decide: ON (heuristic '
                                    'fallback on invalid/slow replies).',
                                'Model ကို ဆုံးဖြတ်ခိုင်းပါ: ဖွင့် '
                                    '(အဖြေ မမှန်/နှေးရင် heuristic)။',
                              )
                            : s.pick(
                                'Ask model to decide: OFF (offline '
                                    'heuristic decides each step).',
                                'Model ကို ဆုံးဖြတ်ခိုင်းပါ: ပိတ် '
                                    '(offline heuristic က ဆုံးဖြတ်ပါတယ်)။',
                              ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.inventory_2_outlined, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _customPack == null
                            ? s.noCustomPack
                            : s.customPackCount(_customPack!.length),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                if (_storageNote != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _storageNote!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.shield_outlined),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.pick('Safety gate', 'လုံခြုံရေး စစ်ဆေးမှု'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  s.pick(
                    'Send, delete, pay and submit always ask first. '
                        'Typing a password is always refused. '
                        'Dry-run and Guide never execute anything.',
                    'Send, delete, pay, submit က အမြဲ အရင် မေးပါတယ်။ '
                        'စကားဝှက် ရိုက်တာကို အမြဲ ငြင်းပါတယ်။ '
                        'Dry-run နဲ့ Guide က ဘာမှ မလုပ်ပါ။',
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.bug_report_outlined),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.diagnostics,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  s.diagnosticsHint,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('copy-diagnostics'),
                      onPressed: _copyDiagnostics,
                      icon: const Icon(Icons.copy_outlined),
                      label: Text(s.copyDiagnostics),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('view-diagnostics'),
                      onPressed: _viewDiagnostics,
                      icon: const Icon(Icons.visibility_outlined),
                      label: Text(s.viewDiagnostics),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('voice-test'),
                      onPressed: (_running || _live.active)
                          ? null
                          : _toggleVoiceTest,
                      icon: Icon(
                        _voiceTestActive
                            ? Icons.stop_circle_outlined
                            : Icons.mic_outlined,
                      ),
                      label: Text(
                        _voiceTestActive ? s.stopVoiceTest : s.testVoice,
                      ),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  s.voiceTestHint,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (_voiceTestResult != null) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    _voiceTestResult!,
                    key: const ValueKey('voice-test-result'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _statusDashboard(AppStrings s) {
    return StatusDashboard(
      strings: s,
      checklist: _checklist,
      checklistDismissed: _checklistDismissed,
      isAndroid: _isAndroid,
      accessibilityStatus: _accessibilityStatus,
      accessibilityChecking: _accessibilityChecking,
      voiceSupported: _voice.supported,
      voiceListening: _listening || _voiceTestActive,
      voiceTestHeard: _firstRunVoiceTestHeard,
      voiceDiagnosticsLine: _voiceDiagnostics?.summaryLine,
      overlayState: _overlayState,
      overlayChecking: _overlayChecking,
      overlayShowing: _overlayShowing,
      onRefresh: () => unawaited(_refreshStatusDashboard()),
      onShowChecklist: () {
        setState(() => _checklistDismissed = false);
        unawaited(_persistSettings());
      },
      onOpenAccessibilitySettings: _isAndroid
          ? () => unawaited(_openAccessibilitySettingsFromDashboard())
          : null,
      onTestVoice: (_running || _live.active)
          ? null
          : () => unawaited(_toggleVoiceTest()),
      onOpenOverlaySettings: _isAndroid
          ? () => unawaited(_openOverlaySettings())
          : null,
    );
  }

  /// First-run checklist (v1.3.0): progress bar + one row per
  /// applicable step. Only the next unfinished step carries a
  /// Go button, so the card points at one thing at a time.
  Widget _firstRunChecklist(AppStrings s) {
    final checklist = _checklist;
    final theme = Theme.of(context);
    String label(FirstRunStep step) => switch (step) {
      FirstRunStep.tryDemo => s.firstRunStepDemo,
      FirstRunStep.provider => s.firstRunStepProvider,
      FirstRunStep.accessibility => s.firstRunStepAccessibility,
      FirstRunStep.voice => s.firstRunStepVoice,
      FirstRunStep.overlay => s.firstRunStepOverlay,
      FirstRunStep.routine => s.firstRunStepRoutine,
    };
    VoidCallback? action(FirstRunStep step) => switch (step) {
      FirstRunStep.tryDemo =>
        (_running || _live.active) ? null : () => unawaited(_runDemo()),
      FirstRunStep.provider => () => unawaited(_openProviderWizard()),
      FirstRunStep.accessibility => () => unawaited(
        _openAccessibilitySettingsFromDashboard(),
      ),
      FirstRunStep.voice =>
        (_running || _live.active) ? null : () => unawaited(_toggleVoiceTest()),
      FirstRunStep.overlay => () => unawaited(_openOverlaySettings()),
      FirstRunStep.routine => () {
        final ctx = _routinesKey.currentContext;
        if (ctx != null) {
          unawaited(
            Scrollable.ensureVisible(
              ctx,
              duration: const Duration(milliseconds: 350),
              alignment: 0.05,
            ),
          );
        }
      },
    };
    return Column(
      key: const ValueKey('first-run-checklist'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Wrap: MM title + progress text overflow a Row at
        // phone width; the count drops below instead.
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Icon(Icons.checklist_outlined, size: 20),
            Text(s.firstRunTitle, style: theme.textTheme.titleSmall),
            Text(
              s.firstRunProgress(checklist.completed, checklist.total),
              key: const ValueKey('first-run-progress-text'),
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          key: const ValueKey('first-run-progress'),
          value: checklist.fraction,
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
        ),
        const SizedBox(height: 8),
        for (final item in checklist.items)
          Padding(
            key: ValueKey('first-run-step-${item.step.name}'),
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                Icon(
                  item.done
                      ? Icons.check_circle_outline
                      : Icons.radio_button_unchecked,
                  size: 20,
                  color: item.done ? Colors.green : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.optional
                        ? '${label(item.step)} (${s.firstRunOptional})'
                        : label(item.step),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      decoration: item.done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
                if (!item.done && item.step == checklist.nextStep)
                  TextButton(
                    key: ValueKey('first-run-go-${item.step.name}'),
                    onPressed: action(item.step),
                    style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                    child: Text(s.firstRunGo),
                  ),
              ],
            ),
          ),
        if (checklist.isComplete) ...[
          const SizedBox(height: 4),
          Text(
            s.firstRunComplete,
            key: const ValueKey('first-run-complete'),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }

  Widget _onboardingCard(AppStrings s) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.waving_hand_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.pick(
                      'Welcome to Mm Freefall',
                      'Mm Freefall မှ ကြိုဆိုပါတယ်',
                    ),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: s.pick('Dismiss', 'ပိတ်ပါ'),
                  icon: const Icon(Icons.close),
                  key: const ValueKey('first-run-dismiss'),
                  onPressed: () {
                    setState(() => _checklistDismissed = true);
                    unawaited(_persistSettings());
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.cloud_off_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _settings.kind == ProviderKind.demo
                        ? s.demoPreselectedNoApi
                        : s.pick(
                            'Demo (offline) needs no API key and no '
                                'internet — the button below runs it '
                                'without touching your saved provider.',
                            'Demo (offline) က API key မလို၊ အင်တာနက် '
                                'မလိုပါ — အောက်က ခလုတ်က သိမ်းထားတဲ့ '
                                'provider ကို မထိဘဲ လုပ်ပြပါမယ်။',
                          ),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _firstRunChecklist(s),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: (_running || _live.active) ? null : _runDemo,
              icon: const Icon(Icons.play_circle_outline, size: 24),
              label: Text(s.seeItWork, style: const TextStyle(fontSize: 16)),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('onboarding-provider-setup'),
              onPressed: _openProviderWizard,
              icon: const Icon(Icons.tune_outlined),
              label: Text(s.providerSetup),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
            ),
            const SizedBox(height: 4),
            ExpansionTile(
              key: const ValueKey('first-run-details'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              title: Text(s.firstRunDetails),
              children: [
                Text(
                  s.pick(
                    'Say or type what you want done. Mm Freefall plans the '
                        'on-screen steps and shows them to you first. In Dry-run '
                        'and Guide it never touches your device; in Drive and '
                        'Background it acts only after you consent, and risky '
                        'steps still ask.\n\n'
                        'What leaves the device: nothing in Demo. With a '
                        'provider chosen, your request text goes to that '
                        'provider. A screen image goes only if you tap "Attach '
                        'screen", turn on "Send screen to model" in settings '
                        '(off by default), and tap Run — one still image, '
                        'previewed first. Continuous capture exists only '
                        'with the separate "Continuous screen in Live" '
                        'opt-in (off by default): a frame every 3/5/10 '
                        'seconds during a live session, unchanged frames '
                        'skipped, a changed frame attached to your next '
                        'turn and never sent alone, paused in private '
                        'mode or while backgrounded, stopped with the '
                        'session. Private mode and a never-attach app '
                        'list block screen attaching. Instant commands '
                        'never capture or send the screen.\n\n'
                        'Voice: hold Talk on Android/macOS (English UI listens '
                        'in English, မြန်မာ UI in Burmese); the system speech '
                        'service may process the audio. On Windows and Linux, Talk '
                        'records the microphone (Linux: arecord or parecord) and a '
                        'local whisper server transcribes it through the Go brain '
                        'on this machine (no partials; the brain and whisper must '
                        'be running — the Desktop brain card shows whether the '
                        'brain is up). On iOS voice is not available yet — typing '
                        'always works. Heard words fill '
                        'the box; you check them and tap Run. Nothing runs by itself.\n\n'
                        'Settings and your API key are saved in this device\'s '
                        'secure storage. Permissions: microphone for Talk, '
                        'screen-capture consent for Attach screen, the Mm '
                        'Freefall accessibility service for Android '
                        'Drive/Background (Settings > Accessibility), and the '
                        'local Go brain at 127.0.0.1:8765 on desktop (on Linux the brain uses scrot for screen capture and xdotool for actions).\n\n'
                        'Android accessibility: to click a button you named and to type into the focused field, it reads the visible labels on screen on this device only, just to find that target. Screen content is never sent anywhere, and typing into a password field is always refused.\n\n'
                        'New in v1.3.0: a first-run checklist with progress (demo, provider, accessibility, voice, overlay, first routine — dismiss it and bring it back from the status dashboard), an accessibility/voice/overlay status dashboard with refresh, routine templates in English and Burmese (tap to save, nothing runs), and the floating companion remembers where you dragged it. Earlier (v1.2.0): Android floating companion — an optional small parachute/status window over other apps (off by default, only with the overlay permission; tap opens the app, Stop stops the run and removes it, revoking the permission removes it). Routines can have a daily reminder time: an Android notification and an in-app due banner ask you to tap Run — nothing ever runs by itself. Diagnostics has a one-tap Test voice button (checks recognizer, microphone and language, listens once, shows what it heard; nothing runs). Earlier (v1.1.0): Routines — save a named list of instant/Demo commands (English or Burmese, one per line), run it with one tap under the current mode rules with the safety gate on every step (risky steps still ask, password steps are rejected and never saved), kept in secure storage, import/export as plain text; routines never call a provider or send a screen. Android Background mode can auto-minimize (off by default, consent first; it stays in front when a step needs your confirmation, and a note greets you when you return), and the overlay (draw over other apps) permission status is shown with a button to its system settings; the in-app companion flags risky steps. Earlier (v1.0.1): Android voice error 5 root fix — standard recognizer extras only, and if the speech service still fails, the system voice dialog opens automatically with the same language and its text fills the box; diagnostics now show the recognizer/dialog component and microphone permission. Earlier (v1.0.0): a provider setup wizard (choose Demo, Ollama local or OpenAI-compatible, model suggestions, a Test connection button with plain errors, key kept in secure storage), Android accessibility onboarding (live on/off status, step guide and a button to the system settings, with a warning if you pick Drive/Background while it is off), and copyable diagnostics for bug reports (version, platform, mode, provider without the key, brain/accessibility status, last error, redacted log tail). Earlier (v0.9.1): Demo live sessions work fully offline (no API key — instant commands + scripted Demo planner, typed or voice turns, attached screen preview-only), Android voice error 5 is retried once with a plain cause message, and a Burmese phone starts in Burmese. Earlier: Linux voice (arecord/parecord + local whisper via the brain), a Desktop brain status card that checks /health on start with plain start instructions and an opt-in auto-start for a bundled brain (off by default), and opt-in run history (off by default, last 20 runs, redacted, no screen image or API key). Earlier: Windows voice, a manual/opt-in update check that never downloads by itself, and a real app icon. Earlier: continuous screen in Live (opt-in, change-gated, never sent alone), private mode, never-attach app list, and vision coordinate rescaling. Earlier: Android named-target click and typing, optional Speak results (off by default, final summary only, Esc stops it), and Linux screen/execution through the Go brain. Earlier: per-app notes, an optional model decider per step (off by default), a turn-based live session (not realtime streaming; Demo live is offline), Esc pauses and Esc twice stops, and a bench table for the last run.',
                    'လုပ်ချင်တာကို ပြောပါ သို့မဟုတ် ရိုက်ပါ။ Mm Freefall က '
                        'အဆင့်တွေကို အရင် ပြပါတယ်။ Dry-run နဲ့ Guide မှာ စက်ကို '
                        'မထိပါ။ Drive နဲ့ Background မှာ ခွင့်ပြုပြီးမှသာ လုပ်ပြီး '
                        'အန္တရာယ်ရှိတဲ့ အဆင့်က ထပ် မေးပါတယ်။\n\n'
                        'စက်က ထွက်တာ: Demo မှာ ဘာမှ မထွက်ပါ။ Provider '
                        'ရွေးထားရင် တောင်းဆိုစာသား အဲဒီ provider ဆီ '
                        'သွားပါတယ်။ မျက်နှာပြင်ပုံက "မျက်နှာပြင် တွဲပါ" နှိပ်၊ '
                        'ဆက်တင်မှာ "မျက်နှာပြင်ကို model ဆီ ပို့ပါ" ဖွင့် '
                        '(ပုံမှန် ပိတ်ထားပါတယ်)၊ Run နှိပ်မှသာ သွားပါတယ် — '
                        'ပုံတစ်ပုံပဲ၊ အရင် အကြိုမြင်ရပါတယ်။ ဆက်တိုက်ဖမ်းတာက '
                        '"Live မှာ မျက်နှာပြင် ဆက်တိုက်ဖမ်းပါ" သီးသန့် '
                        'ရွေးချယ်မှုနဲ့ပဲ ရှိပါတယ် (ပုံမှန် ပိတ်): live '
                        'session အတွင်း 3/5/10 စက္ကန့်တိုင်း ပုံတစ်ပုံ၊ '
                        'မပြောင်းတဲ့ပုံ ကျော်၊ ပြောင်းတဲ့ပုံကို နောက် '
                        'အလှည့်နဲ့ တွဲ၊ သီးသန့် မပို့၊ private mode / '
                        'နောက်ကွယ်မှာ ရပ်ထား၊ session နဲ့ ရပ်။ Private '
                        'mode နဲ့ မတွဲရမယ့် app စာရင်းက တွဲတာကို '
                        'ပိတ်ပါတယ်။ အမြန်အမိန့်တွေက မျက်နှာပြင်ကို '
                        'မဖမ်းပါ၊ မပို့ပါ။\n\n'
                        'အသံ: Android/macOS မှာ Talk ကို ဖိပြီး ပြောပါ (မြန်မာ UI က '
                        'မြန်မာလို နားထောင်ပါတယ်)။ စနစ် အသံဝန်ဆောင်မှုက အသံကို '
                        'စီမံနိုင်ပါတယ်။ Windows မှာ Talk က မိုက်ခရိုဖုန်းကို '
                        'မှတ်တမ်းတင်ပြီး ဒီစက်ထဲက whisper server က Go brain ကနေ '
                        'စာသားပြောင်းပါတယ် (ကြားစာ မပြပါ၊ brain နဲ့ whisper '
                        'run ထားရပါမယ်)။ Linux မှာလည်း arecord သို့မဟုတ် '
                        'parecord နဲ့ မှတ်တမ်းတင်ပြီး အဲဒီလိုပဲ စာသားပြောင်းပါတယ် '
                        '(Desktop brain ကတ်က brain run နေလား ပြပါတယ်)။ '
                        'iOS မှာ အသံ မရသေးပါ — ရိုက်တာက '
                        'အမြဲ ရပါတယ်။ ကြားတဲ့စာက ကွက်ထဲ ဝင်ပြီး စစ်ပြီး Run '
                        'နှိပ်ရပါတယ်။ အလိုအလျောက် မလုပ်ပါ။\n\n'
                        'ဆက်တင်နဲ့ API key ကို စက်ရဲ့ လုံခြုံသိမ်းဆည်းမှုမှာ '
                        'သိမ်းပါတယ်။ ခွင့်ပြုချက်: Talk အတွက် မိုက်ခရိုဖုန်း၊ '
                        'မျက်နှာပြင် တွဲဖို့ မျက်နှာပြင်ဖမ်း ခွင့်ပြုချက်၊ Android '
                        'Drive/Background အတွက် accessibility service '
                        '(Settings > Accessibility)၊ desktop မှာ local Go brain '
                        '127.0.0.1:8765။\n\nAndroid accessibility: သင်ပြောတဲ့ ခလုတ်ကို နှိပ်ဖို့နဲ့ ရွေးထားတဲ့ကွက်ထဲ ရိုက်ဖို့ မျက်နှာပြင်ပေါ်က မြင်ရတဲ့ အညွှန်းတွေကို ဒီစက်ထဲမှာပဲ ဖတ်ပါတယ်။ မျက်နှာပြင် အကြောင်းအရာကို ဘယ်ကိုမှ မပို့ပါ၊ စကားဝှက်ကွက်ထဲ ရိုက်တာကို အမြဲ ငြင်းပါတယ်။\n\nv1.3.0 အသစ်: တိုးတက်မှု ပြတဲ့ ပထမဆုံး စတင်ရန် စာရင်း (demo၊ provider၊ accessibility၊ အသံ၊ overlay၊ ပထမ routine — ပိတ်ပြီး status dashboard ကနေ ပြန်ဖွင့်နိုင်ပါတယ်)၊ ပြန်စစ်နိုင်တဲ့ accessibility/အသံ/overlay status dashboard၊ အင်္ဂလိပ်နဲ့ မြန်မာ routine template များ (နှိပ်ပြီး သိမ်းပါ၊ ဘာမှ မလုပ်ပါ)၊ floating companion က ဆွဲထားတဲ့နေရာကို မှတ်ထားပါတယ်။ အရင်က (v1.2.0): Android floating companion — တခြား app ပေါ်မှာ parachute/အခြေအနေ window သေးသေးလေး (ပုံမှန် ပိတ်၊ overlay ခွင့်ပြုချက် ရမှ ပြပါတယ်၊ နှိပ်ရင် app ပွင့်ပြီး Stop က run ရပ်ပြီး ဖယ်ပါတယ်၊ ခွင့်ပြုချက် ရုပ်သိမ်းရင် ပျောက်ပါတယ်)။ Routine မှာ နေ့တိုင်း သတိပေးချိန် ထားနိုင်ပါတယ်: Android notification နဲ့ app ထဲ due banner က Run နှိပ်ဖို့ မေးပါတယ် — အလိုအလျောက် ဘာမှ မလုပ်ပါ။ Diagnostics မှာ အသံ စမ်းပါ ခလုတ် တစ်ချက်နှိပ်ရုံနဲ့ recognizer၊ မိုက်ခရိုဖုန်းနဲ့ ဘာသာကို စစ်ပြီး တစ်ခါ နားထောင်၊ ကြားတာ ပြပါတယ်၊ ဘာမှ မလုပ်ပါ။ အရင်က (v1.1.0): Routine များ — အမြန်/Demo အမိန့်စာရင်းကို နာမည်ပေးပြီး သိမ်းပါ (အင်္ဂလိပ် သို့မဟုတ် မြန်မာ၊ တစ်ကြောင်းတစ်ခု)၊ လက်ရှိပုံစံ စည်းမျဉ်းနဲ့ အဆင့်တိုင်း လုံခြုံရေး စစ်ဆေးမှုဖြတ်ပြီး တစ်ချက်နှိပ် လုပ်ပါ (အန္တရာယ်ရှိတဲ့ အဆင့် မေးဆဲ၊ စကားဝှက် အဆင့် ငြင်းပြီး မသိမ်းပါ)၊ လုံခြုံသိမ်းဆည်းမှုမှာ ထားပြီး စာသားအဖြစ် ထည့်/ထုတ် ရပါတယ်၊ routine က provider မခေါ်ပါ၊ မျက်နှာပြင် မပို့ပါ။ Android Background ပုံစံက အလိုအလျောက် ချုံ့နိုင်ပါတယ် (ပုံမှန် ပိတ်၊ အရင် ခွင့်ပြုရပါတယ်၊ အတည်ပြုချက် လိုတဲ့ အဆင့်ပါရင် ရှေ့မှာပဲ နေပြီး ပြန်လာရင် မှတ်ချက် ပြပါတယ်)၊ overlay (တခြား app ပေါ် ဆွဲပါ) ခွင့်ပြုချက် အခြေအနေကို စနစ် settings ခလုတ်နဲ့ ပြပါတယ်၊ app ထဲက အဖော်က အန္တရာယ်ရှိတဲ့ အဆင့်ကို အမှတ်အသား ပြပါတယ်။ အရင်က (v1.0.1): Android အသံ error 5 အမြစ်ပြင်ဆင်မှု — standard recognizer extras ပဲ ပို့ပြီး speech service က ထပ်ပျက်ရင် system voice dialog က အဲဒီဘာသာနဲ့ပဲ အလိုအလျောက် ပွင့်ကာ စာသားက box ထဲ ဝင်ပါတယ်၊ diagnostics မှာ recognizer/dialog component နဲ့ မိုက်ခရိုဖုန်း ခွင့်ပြုချက် ပြပါတယ်။ အရင်က (v1.0.0): Provider တပ်ဆင်တဲ့ wizard (Demo၊ ဒီစက်က Ollama၊ သို့မဟုတ် OpenAI-compatible ရွေးပါ၊ model အကြံပြုချက်များ၊ ရှင်းရှင်းလင်းလင်း အမှားပြတဲ့ ချိတ်ဆက်မှု စမ်းတဲ့ ခလုတ်၊ key ကို လုံခြုံသိမ်းဆည်းမှုမှာ ထားပါတယ်)၊ Android accessibility onboarding (ဖွင့်/ပိတ် အခြေအနေ တိုက်ရိုက်၊ အဆင့်လမ်းညွှန်နဲ့ စနစ် settings ခလုတ်၊ ပိတ်ထားချိန် Drive/Background ရွေးရင် သတိပေးပါတယ်)၊ bug report အတွက် ကူးနိုင်တဲ့ diagnostics (ဗားရှင်း၊ platform၊ ပုံစံ၊ key မပါတဲ့ provider၊ brain/accessibility အခြေအနေ၊ နောက်ဆုံး အမှား၊ [redacted] မှတ်တမ်း)။ အရင်က (v0.9.1): Demo live session က offline အပြည့်အဝ အလုပ်လုပ်ပါတယ် (API key မလို — အမြန်အမိန့်နဲ့ Demo planner၊ ရိုက်/ပြော အလှည့်၊ တွဲထားတဲ့ မျက်နှာပြင် အကြိုမြင်ဖို့ပဲ)၊ Android အသံ error 5 ကို တစ်ခါ ပြန်စမ်းပြီး အကြောင်းရင်း ရှင်းရှင်း ပြောပါတယ်၊ မြန်မာဖုန်းက မြန်မာလို စပါတယ်။ အရင်က: Linux အသံ (arecord/parecord + brain ကနေ local whisper)၊ စတင်ချိန် /health စစ်တဲ့ Desktop brain ကတ် (စဖို့ ရှင်းရှင်း ညွှန်ကြားချက်နဲ့၊ ပါလာတဲ့ brain အလိုအလျောက် စတာ ရွေးချယ်နိုင်၊ ပုံမှန် ပိတ်)၊ run မှတ်တမ်း ရွေးချယ်နိုင် (ပုံမှန် ပိတ်၊ နောက်ဆုံး ၂၀ ခု၊ [redacted] လုပ်ထား၊ မျက်နှာပြင်ပုံ/API key မပါ)။ အရင်က: Android မှာ နာမည်ပြော ခလုတ်နှိပ်တာနဲ့ ရိုက်တာ၊ ရလဒ် ဖတ်ပြတာ ရွေးချယ်နိုင် (ပုံမှန် ပိတ်၊ နောက်ဆုံး အကျဉ်းချုပ်ပဲ၊ Esc က ရပ်ပါတယ်)၊ Linux မှာ Go brain ကနေ မျက်နှာပြင်နဲ့ လုပ်ဆောင်တာ။ အရင်က: app အလိုက် မှတ်စု၊ အဆင့်တိုင်း model ဆုံးဖြတ်ချက် (ပုံမှန် ပိတ်)၊ အလှည့်ကျ live session (realtime streaming မဟုတ်၊ Demo live က offline)၊ Esc ခဏရပ် Esc နှစ်ခါ ရပ်၊ နောက်ဆုံး run bench ဇယား။',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _companionCard(AppStrings s) {
    final action = _previewAction;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.smart_toy_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.companion,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(label: Text(_mode.label)),
              ],
            ),
            const SizedBox(height: 12),
            if (_screen.hasFrame) ...[
              // The exact one-shot image that would be sent on Run.
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(
                  _screen.frame!.pngBytes,
                  fit: BoxFit.contain,
                  semanticLabel: s.pick(
                    'Attached screen preview',
                    'တွဲထားတဲ့ မျက်နှာပြင် အကြိုမြင်ကွင်း',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${_screen.frame!.sizeLabel} · '
                '${_settings.kind == ProviderKind.demo
                    ? s.screenAttachedDemoNotSent
                    : _screen.willSend
                    ? s.screenAttachedWillSend
                    : s.screenAttachedNotSent}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
            ],
            // Animated companion: flies to the step target, pulses
            // before a click, ring in Guide mode, returns after.
            CompanionOverlay(
              action: action,
              mode: _mode,
              referenceWidth:
                  _previewReferenceWidth ??
                  (_screen.frame != null && _screen.frame!.effectiveWidth > 0
                      ? _screen.frame!.effectiveWidth.toDouble()
                      : null),
              referenceHeight:
                  _previewReferenceHeight ??
                  (_screen.frame != null && _screen.frame!.effectiveHeight > 0
                      ? _screen.frame!.effectiveHeight.toDouble()
                      : null),
            ),
            const SizedBox(height: 12),
            Text(
              action == null
                  ? s.pick(
                      'Run something and this card shows where each step would act.',
                      'တစ်ခုခု လုပ်ကြည့်ပါ — အဆင့်တိုင်း ဘယ်မှာ လုပ်မလဲ ဒီကတ်မှာ ပြပါမယ်။',
                    )
                  : '${_mode.executes ? '' : 'Would: '}${action.label}',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            if (action != null && _gate.evaluate(action).needsConfirm) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.shield_outlined,
                    size: 18,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      s.pick(
                        'Risky step — it asks for your confirmation '
                            'before it runs, in every mode.',
                        'အန္တရာယ်ရှိတဲ့ အဆင့် — ပုံစံတိုင်းမှာ '
                            'မလုပ်ခင် အတည်ပြုချက် မေးပါတယ်။',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Text(
              s.companionInAppNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  /// Routines card (v1.1.0): saved named instant/Demo command
  /// lists, run/edit/delete, import/export as plain text.
  Widget _routinesCard(AppStrings s) {
    final busy = _running || _live.active;
    return Card(
      key: const ValueKey('routines-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.playlist_play_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.routines,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(label: Text('${_routines.length}')),
              ],
            ),
            const SizedBox(height: 8),
            Text(s.routinesHint, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            Text(
              s.routineTemplates,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              s.routineTemplatesHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final template in Routines.templates)
                  ActionChip(
                    key: ValueKey('routine-template-${template.id}'),
                    avatar: const Icon(Icons.add, size: 18),
                    label: Text(
                      '${template.name(burmese: _burmese)} — '
                      '${template.description(burmese: _burmese)}',
                    ),
                    onPressed: busy
                        ? null
                        : () => unawaited(_addRoutineTemplate(template)),
                  ),
              ],
            ),
            for (final due in Routines.dueRoutines(
              _routines,
              DateTime.now(),
            )) ...[
              const SizedBox(height: 12),
              Container(
                key: ValueKey('routine-due-${due.name}'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.alarm_outlined),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.routineDueTitle(due.name),
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      s.routineDueBody(
                        Routines.formatReminderTime(due.reminderMinutes!),
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          key: ValueKey('routine-due-run-${due.name}'),
                          onPressed: busy ? null : () => _runDueRoutine(due),
                          icon: const Icon(Icons.play_arrow),
                          label: Text(s.runRoutine),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 48),
                          ),
                        ),
                        OutlinedButton.icon(
                          key: ValueKey('routine-due-dismiss-${due.name}'),
                          onPressed: busy
                              ? null
                              : () => _markReminderShown(due),
                          icon: const Icon(Icons.close),
                          label: Text(s.dismissForToday),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 48),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (_routines.isEmpty)
              Text(s.noRoutines)
            else
              for (final routine in _routines) ...[
                const Divider(),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            routine.name,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          if (routine.reminderMinutes != null)
                            Text(
                              s.routineReminderAt(
                                Routines.formatReminderTime(
                                  routine.reminderMinutes!,
                                ),
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          Text(
                            '${s.routineStepsCount(routine.steps.length)}'
                            ' · ${routine.steps.join(' · ')}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      key: ValueKey('routine-run-${routine.name}'),
                      onPressed: busy ? null : () => _runRoutine(routine),
                      icon: const Icon(Icons.play_arrow),
                      label: Text(s.runRoutine),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  children: [
                    TextButton.icon(
                      onPressed: busy ? null : () => _editRoutine(routine),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: Text(s.editRoutine),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: busy ? null : () => _deleteRoutine(routine),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: Text(s.deleteRoutine),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 48),
                      ),
                    ),
                  ],
                ),
              ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('routine-new'),
                  onPressed: busy ? null : () => _editRoutine(),
                  icon: const Icon(Icons.add),
                  label: Text(s.newRoutine),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('routine-import'),
                  onPressed: busy ? null : _importRoutines,
                  icon: const Icon(Icons.file_download_outlined),
                  label: Text(s.importRoutines),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                  ),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('routine-export'),
                  onPressed: _routines.isEmpty ? null : _exportRoutines,
                  icon: const Icon(Icons.file_upload_outlined),
                  label: Text(s.exportRoutines),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Android background/companion card (v1.1.0, floating
  /// companion v1.2.0): opt-in auto-minimize for Background
  /// runs, overlay permission status + settings route, and the
  /// default-OFF floating parachute window toggle.
  Widget _backgroundCard(AppStrings s) {
    final overlayText = switch (_overlayState) {
      OverlayPermissionState.granted => s.overlayGranted,
      OverlayPermissionState.denied => s.overlayDenied,
      _ => s.overlayUnknown,
    };
    return Card(
      key: const ValueKey('background-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.layers_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.backgroundTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            SwitchListTile(
              key: const ValueKey('auto-minimize-switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(s.autoMinimize),
              subtitle: Text(s.autoMinimizeHint),
              value: _autoMinimizeInBackground,
              onChanged: _running ? null : _setAutoMinimize,
            ),
            const Divider(),
            Row(
              children: [
                const Icon(Icons.picture_in_picture_alt_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.overlayTitle,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _overlayChecking
                  ? s.pick('Checking…', 'စစ်နေပါတယ်…')
                  : overlayText,
              key: const ValueKey('overlay-status'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('open-overlay-settings'),
                  onPressed: _openOverlaySettings,
                  icon: const Icon(Icons.open_in_new_outlined),
                  label: Text(s.openOverlaySettings),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                  ),
                ),
                TextButton.icon(
                  onPressed: _overlayChecking ? null : _checkOverlay,
                  icon: const Icon(Icons.refresh_outlined),
                  label: Text(s.checkAgain),
                  style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                ),
              ],
            ),
            const Divider(),
            SwitchListTile(
              key: const ValueKey('floating-companion-switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(s.floatingCompanion),
              subtitle: Text(
                _overlayShowing
                    ? '${s.floatingCompanionHint}\n${s.floatingShown}'
                    : s.floatingCompanionHint,
              ),
              value: _floatingCompanion,
              onChanged: _setFloatingCompanion,
            ),
          ],
        ),
      ),
    );
  }

  /// Turn-based live session card: honest label, start, big Stop,
  /// status and the per-turn session log.
  Widget _liveCard(AppStrings s) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.podcasts_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.liveSession,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (_live.active)
                  Chip(
                    label: Text(
                      s.pick(
                        'Live · turn ${_live.turn}',
                        'Live · အလှည့် ${_live.turn}',
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              s.liveHonestLabel,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_settings.kind == ProviderKind.demo) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.cloud_off_outlined, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      s.liveDemoOffline,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ],
            if (_continuousEnabled || _continuousForSession) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    _privateMode
                        ? Icons.visibility_off_outlined
                        : Icons.video_camera_front_outlined,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _privateMode
                          ? s.pick(
                              'Continuous screen: paused — private '
                                  'mode is ON, nothing is captured.',
                              'ဆက်တိုက်မျက်နှာပြင်: ရပ်ထားပါတယ် — '
                                  'private mode ဖွင့်ထားလို့ ဘာမှ '
                                  'မဖမ်းပါ။',
                            )
                          : _live.active && _continuousForSession
                          ? s.pick(
                              'Continuous screen: every '
                                  '$_continuousIntervalSeconds s'
                                  '${_appBackgrounded ? ' (paused — app backgrounded)' : ''}'
                                  '${_continuous.hasPending ? ' · changed frame pending for next turn' : ''}'
                                  ' · ${_continuous.keptCount} kept / '
                                  '${_continuous.skippedCount} unchanged '
                                  'skipped. Frames are never sent '
                                  'without a turn.',
                              'ဆက်တိုက်မျက်နှာပြင်: '
                                  '$_continuousIntervalSeconds စက္ကန့်တိုင်း'
                                  '${_appBackgrounded ? ' (ရပ်ထားပါတယ် — app နောက်ကွယ်မှာ)' : ''}'
                                  '${_continuous.hasPending ? ' · ပြောင်းတဲ့ပုံ နောက်အလှည့်အတွက် စောင့်နေပါတယ်' : ''}'
                                  ' · ${_continuous.keptCount} ထား / '
                                  '${_continuous.skippedCount} မပြောင်း '
                                  'ကျော်။ အလှည့်မရှိဘဲ ပုံ မပို့ပါ။',
                            )
                          : s.pick(
                              'Continuous screen: ON (every '
                                  '$_continuousIntervalSeconds s in '
                                  'Live${_screen.sendEnabled ? '' : '; needs "Send screen to model" on too'}).',
                              'ဆက်တိုက်မျက်နှာပြင်: ဖွင့် (Live မှာ '
                                  '$_continuousIntervalSeconds စက္ကန့်တိုင်း'
                                  '${_screen.sendEnabled ? '' : '; "မျက်နှာပြင်ကို model ဆီ ပို့ပါ" လည်း ဖွင့်ထားရပါမယ်'})။',
                            ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ],
            if (_liveStatus != null) ...[
              const SizedBox(height: 8),
              Text(_liveStatus!),
            ],
            const SizedBox(height: 12),
            if (!_live.active)
              FilledButton.icon(
                onPressed: _running ? null : _startLive,
                icon: const Icon(Icons.podcasts_outlined),
                label: Text(s.liveStart),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              )
            else ...[
              if (_live.phase == LivePhase.waitingTyped ||
                  _live.phase == LivePhase.listening) ...[
                FilledButton.icon(
                  onPressed: _run,
                  icon: const Icon(Icons.send_outlined),
                  label: Text(s.liveSendTurn),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              // Big Stop, always visible during a live session.
              FilledButton.icon(
                onPressed: _stopFully,
                icon: const Icon(Icons.stop_circle_outlined, size: 28),
                label: Text(s.liveStop, style: const TextStyle(fontSize: 18)),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(64),
                  backgroundColor: scheme.error,
                  foregroundColor: scheme.onError,
                ),
              ),
            ],
            if (_live.log.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(s.liveLog, style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              for (final entry in _live.log.reversed.take(6))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    entry.line,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// Desktop brain status card (v0.8.0): /health result in plain
  /// words, the Zepa bridge status/source line (v0.9.0), start
  /// instructions with a copyable command, a Start button when a
  /// bundled brain sits beside the app, and the auto-start toggle
  /// (default OFF).
  Widget _brainCard(AppStrings s) {
    final scheme = Theme.of(context).colorScheme;
    final health = _brainHealth;
    final bundled = _brainLauncher.findBundled();
    final command = BrainStatusChecker.startCommand(_caps.platform);
    final (icon, color, message) = switch (health.status) {
      BrainHealthStatus.checking => (
        Icons.hourglass_top_outlined,
        scheme.primary,
        s.brainChecking,
      ),
      BrainHealthStatus.ok => (
        Icons.check_circle_outline,
        Colors.green,
        s.brainOk(health.version),
      ),
      BrainHealthStatus.notRunning => (
        Icons.cloud_off_outlined,
        scheme.error,
        s.brainNotRunning,
      ),
      BrainHealthStatus.wrongResponse => (
        Icons.warning_amber_outlined,
        scheme.error,
        s.brainWrongResponse(health.detail),
      ),
      BrainHealthStatus.timeout => (
        Icons.timer_off_outlined,
        scheme.error,
        s.brainTimeout,
      ),
    };
    final showStartHelp =
        health.status != BrainHealthStatus.ok &&
        health.status != BrainHealthStatus.checking;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.hub_outlined, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.brainTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (_brainChecking || _brainStarting)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: color, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(message)),
              ],
            ),
            if (health.isOk && health.zepaBridgeStatus != null) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.shield_outlined,
                    color: health.zepaBridgeStatus == 'ready'
                        ? Colors.green
                        : scheme.outline,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      s.brainZepaBridge(
                        health.zepaBridgeStatus,
                        health.zepaBridgeSource,
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ],
            if (_brainLaunchDetail != null) ...[
              const SizedBox(height: 8),
              Text(_brainLaunchDetail!, style: TextStyle(color: scheme.error)),
            ],
            if (showStartHelp) ...[
              const SizedBox(height: 8),
              Text(
                bundled != null ? s.brainBundledFound : s.brainBundledMissing,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Text(s.brainStartInstructions),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(
                  command,
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: (_brainChecking || _brainStarting)
                      ? null
                      : () => _checkBrain(),
                  icon: const Icon(Icons.refresh_outlined),
                  label: Text(s.brainCheckAgain),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                  ),
                ),
                if (showStartHelp)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: command));
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(s.brainCommandCopied)),
                      );
                    },
                    icon: const Icon(Icons.copy_outlined),
                    label: Text(s.brainCopyCommand),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                  ),
                if (health.status == BrainHealthStatus.notRunning &&
                    bundled != null)
                  FilledButton.icon(
                    onPressed: _brainStarting ? null : _startBrain,
                    icon: const Icon(Icons.play_arrow_outlined),
                    label: Text(s.brainStartNow),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                  ),
              ],
            ),
            const Divider(height: 32),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _autoStartBrain,
              onChanged: _brainStarting ? null : _setAutoStartBrain,
              secondary: const Icon(Icons.rocket_launch_outlined),
              title: Text(s.autoStartBrain),
              subtitle: Text(s.autoStartBrainHint),
            ),
          ],
        ),
      ),
    );
  }

  /// Bench table for the last run only (in memory, no disk), with
  /// copy-to-clipboard export and replay of the last request.
  Widget _benchCard(AppStrings s) {
    final bench = _lastBench!;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.timer_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.benchTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(label: Text('${bench.totalMs}ms')),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '"${bench.request}" · ${bench.modeLabel}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 16,
                headingRowHeight: 36,
                dataRowMinHeight: 32,
                dataRowMaxHeight: 48,
                columns: const [
                  DataColumn(label: Text('Step')),
                  DataColumn(label: Text('Plan'), numeric: true),
                  DataColumn(label: Text('Decide'), numeric: true),
                  DataColumn(label: Text('Exec'), numeric: true),
                  DataColumn(label: Text('Total'), numeric: true),
                ],
                rows: [
                  for (var i = 0; i < bench.steps.length; i++)
                    DataRow(
                      cells: [
                        DataCell(
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 150),
                            child: Text(
                              '${i + 1}. ${bench.steps[i].label}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        DataCell(Text('${bench.steps[i].planMs}')),
                        DataCell(Text('${bench.steps[i].decideMs}')),
                        DataCell(Text('${bench.steps[i].executeMs}')),
                        DataCell(Text('${bench.steps[i].totalMs}')),
                      ],
                    ),
                ],
              ),
            ),
            Text(
              s.pick(
                'Milliseconds. Plan time is on the first row '
                    '(planning happens once per run). Last run only — '
                    'kept in memory, not saved to disk.',
                'မီလီစက္ကန့်။ Plan အချိန်က ပထမအတန်းမှာ '
                    '(တစ်ခါ run ရင် တစ်ခါပဲ အစီအစဉ်ချပါတယ်)။ '
                    'နောက်ဆုံး run ပဲ — မှတ်ဉာဏ်ထဲမှာပဲ၊ disk မှာ '
                    'မသိမ်းပါ။',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: bench.exportText()),
                    );
                    if (!mounted) return;
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text(s.benchCopied)));
                  },
                  icon: const Icon(Icons.copy_outlined),
                  label: Text(s.benchCopy),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                  ),
                ),
                FilledButton.icon(
                  onPressed: (_running || _live.active || _lastRequest == null)
                      ? null
                      : () {
                          setState(() => _askController.text = _lastRequest!);
                          _run();
                        },
                  icon: const Icon(Icons.replay_outlined),
                  label: Text(s.replay),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _logTile(StepLogEntry entry) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, color) = switch (entry.status) {
      StepStatus.planned => (Icons.schedule_outlined, scheme.primary),
      StepStatus.confirmed => (Icons.check_circle_outline, scheme.tertiary),
      StepStatus.executed => (Icons.task_alt_outlined, Colors.green),
      StepStatus.refused => (Icons.block_outlined, scheme.error),
      StepStatus.failed => (Icons.error_outline, scheme.error),
      StepStatus.skipped => (Icons.skip_next_outlined, scheme.tertiary),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(icon, color: color),
        title: Text(entry.action.label),
        subtitle: Text(
          '${entry.timeLabel} · ${entry.status.name}\n${entry.detail}',
        ),
        isThreeLine: true,
      ),
    );
  }

  IconData _modeIcon(AgentMode mode) => switch (mode) {
    AgentMode.dryRun => Icons.visibility_outlined,
    AgentMode.guide => Icons.explore_outlined,
    AgentMode.background => Icons.layers_outlined,
    AgentMode.drive => Icons.directions_car_outlined,
  };
}

/// Routine create/edit dialog (v1.1.0). Owns its text controllers
/// so they live exactly as long as the dialog (including its exit
/// animation). Validation errors stay in the dialog; nothing is
/// saved until valid.
class _RoutineEditorDialog extends StatefulWidget {
  const _RoutineEditorDialog({
    required this.strings,
    required this.existing,
    required this.existingNames,
  });

  final AppStrings strings;
  final Routine? existing;
  final List<String> existingNames;

  @override
  State<_RoutineEditorDialog> createState() => _RoutineEditorDialogState();
}

class _RoutineEditorDialogState extends State<_RoutineEditorDialog> {
  late final _nameController = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late final _stepsController = TextEditingController(
    text: widget.existing?.steps.join('\n') ?? '',
  );
  List<String> _errors = const [];
  late bool _reminderOn = widget.existing?.reminderMinutes != null;
  late int _reminderMinutes = widget.existing?.reminderMinutes ?? 7 * 60;

  @override
  void dispose() {
    _nameController.dispose();
    _stepsController.dispose();
    super.dispose();
  }

  void _save() {
    final steps = Routines.cleanSteps(_stepsController.text.split('\n'));
    final problems = Routines.validate(
      _nameController.text,
      steps,
      existingNames: widget.existingNames,
      replacingName: widget.existing?.name,
      reminderMinutes: _reminderOn ? _reminderMinutes : null,
    );
    if (problems.isNotEmpty) {
      setState(() => _errors = problems);
      return;
    }
    final sameReminder =
        widget.existing?.reminderMinutes ==
        (_reminderOn ? _reminderMinutes : null);
    Navigator.of(context).pop(
      Routine(
        name: _nameController.text.trim(),
        steps: steps,
        reminderMinutes: _reminderOn ? _reminderMinutes : null,
        // Changing the time re-arms today's banner; keeping it
        // keeps today's dismissed/run state.
        reminderLastShownDay: sameReminder
            ? widget.existing?.reminderLastShownDay
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return AlertDialog(
      icon: const Icon(Icons.playlist_play_outlined),
      title: Text(widget.existing == null ? s.newRoutine : s.editRoutine),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('routine-name'),
              controller: _nameController,
              maxLength: Routines.maxNameChars,
              decoration: InputDecoration(
                labelText: s.routineName,
                hintText: s.pick('Morning / မနက်', 'မနက် / Morning'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('routine-steps'),
              controller: _stepsController,
              minLines: 3,
              maxLines: 8,
              decoration: InputDecoration(
                labelText: s.routineSteps,
                hintText: s.routineStepsHint,
                border: const OutlineInputBorder(),
              ),
            ),
            SwitchListTile(
              key: const ValueKey('routine-reminder-switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(s.routineReminder),
              subtitle: Text(s.routineReminderHint),
              value: _reminderOn,
              onChanged: (value) => setState(() => _reminderOn = value),
            ),
            if (_reminderOn)
              OutlinedButton.icon(
                key: const ValueKey('routine-reminder-time'),
                onPressed: () async {
                  final picked = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay(
                      hour: _reminderMinutes ~/ 60,
                      minute: _reminderMinutes % 60,
                    ),
                  );
                  if (picked != null && mounted) {
                    setState(
                      () => _reminderMinutes = picked.hour * 60 + picked.minute,
                    );
                  }
                },
                icon: const Icon(Icons.schedule_outlined),
                label: Text(
                  '${s.routineReminderTime}: '
                  '${Routines.formatReminderTime(_reminderMinutes)}',
                ),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              ),
            if (_errors.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final error in _errors)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.cancel),
        ),
        FilledButton(
          key: const ValueKey('routine-save'),
          onPressed: _save,
          child: Text(s.saveRoutine),
        ),
      ],
    );
  }
}

/// Routine import dialog (v1.1.0): paste exported text, validated
/// like a save. Owns its controller for the dialog's lifetime.
class _RoutineImportDialog extends StatefulWidget {
  const _RoutineImportDialog({required this.strings});

  final AppStrings strings;

  @override
  State<_RoutineImportDialog> createState() => _RoutineImportDialogState();
}

class _RoutineImportDialogState extends State<_RoutineImportDialog> {
  final _controller = TextEditingController();
  List<String> _errors = const [];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _import() {
    final result = Routines.importText(_controller.text);
    if (!result.isOk) {
      setState(() => _errors = result.errors);
      return;
    }
    Navigator.of(context).pop(result.routines);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return AlertDialog(
      icon: const Icon(Icons.file_download_outlined),
      title: Text('${s.importRoutines} · ${s.routines}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(s.importRoutinesHint),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('routine-import-text'),
              controller: _controller,
              minLines: 4,
              maxLines: 10,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'name: Morning\n- open Chrome\n- scroll down',
              ),
            ),
            if (_errors.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final error in _errors)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.cancel),
        ),
        FilledButton(
          key: const ValueKey('routine-import-confirm'),
          onPressed: _import,
          child: Text(s.importRoutines),
        ),
      ],
    );
  }
}
