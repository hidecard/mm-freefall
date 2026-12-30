import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/executor.dart';
import '../engine/instant_commands.dart';
import '../engine/provider_planner.dart';
import '../engine/safety_gate.dart';
import '../engine/screen_capture.dart';
import '../engine/settings_store.dart';
import '../engine/voice_input.dart';
import '../models/action.dart';
import '../models/strings.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.store, this.voice, this.screenCapture});

  /// Injectable for tests; defaults are the real secure store, native
  /// voice recognizer and one-shot screen capture.
  final SettingsStore? store;
  final VoiceInput? voice;
  final ScreenCapture? screenCapture;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _askController = TextEditingController();
  final _askFocus = FocusNode();
  final _instant = const InstantCommands();
  final _gate = const SafetyGate();
  final _planner = const ProviderPlanner();
  final _executor = AgentExecutor();
  late final VoiceInput _voice;
  late final ScreenCapture _screenCapture;
  late SettingsStore _store;

  // Voice (push-to-talk; final text fills the box, user taps Run).
  final _transcript = VoiceTranscript();
  StreamSubscription<VoiceEvent>? _voiceSub;
  bool _listening = false;
  String? _voiceStatus;

  // Screen attach (one-shot, opt-in send, preview before send).
  final _screen = ScreenAttachState();
  String? _storageNote;

  AgentMode _mode = AgentMode.dryRun;
  bool _burmese = false;
  ProviderSettings _settings = const ProviderSettings();
  final List<StepLogEntry> _log = [];
  AgentAction? _lastAction;
  AgentAction? _previewAction;
  bool _running = false;
  bool _stopRequested = false;
  bool _showOnboarding = true;
  final Set<AgentMode> _consented = {};

  AppStrings get _s => AppStrings(burmese: _burmese);

  @override
  void initState() {
    super.initState();
    _voice = widget.voice ?? VoiceInput();
    _screenCapture = widget.screenCapture ?? ScreenCapture();
    _store = widget.store ?? SecureSettingsStore();
    // Only platforms with a native recognizer have the event channel;
    // elsewhere Talk explains plainly when tapped (e.g. Windows).
    if (_voice.nativeSupported) {
      _voiceSub = _voice.events.listen(_onVoiceEvent);
    }
    _loadSettings();
  }

  @override
  void dispose() {
    _voiceSub?.cancel();
    _askController.dispose();
    _askFocus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- settings

  Future<void> _loadSettings() async {
    try {
      final saved = await _store.load();
      if (saved == null || !mounted) return;
      setState(() {
        _settings = saved.provider;
        _screen.sendEnabled = saved.sendScreenToModel;
        _screen.consentGiven = saved.screenConsentGiven;
      });
    } on SettingsStoreException catch (e) {
      // Secure storage unavailable: fall back to memory, say so plainly.
      _store = MemorySettingsStore();
      if (mounted) setState(() => _storageNote = e.message);
    }
  }

  Future<void> _persistSettings() async {
    try {
      await _store.save(
        PersistedSettings(
          provider: _settings,
          sendScreenToModel: _screen.sendEnabled,
          screenConsentGiven: _screen.consentGiven,
        ),
      );
    } on SettingsStoreException catch (e) {
      if (mounted) setState(() => _storageNote = e.message);
    }
  }

  // ---------------------------------------------------------------- actions

  Future<void> _selectMode(AgentMode mode) async {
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
            'the Stop button${mode == AgentMode.drive ? ' or the Esc key' : ''}.',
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
    setState(() => _mode = mode);
  }

  void _onVoiceEvent(VoiceEvent event) {
    if (!mounted) return;
    _transcript.apply(event);
    setState(() {
      _listening = _transcript.listening;
      final shown = _transcript.displayText;
      if (shown.isNotEmpty &&
          (event.type == VoiceEventType.partial ||
              event.type == VoiceEventType.finalResult)) {
        _askController.value = TextEditingValue(
          text: shown,
          selection: TextSelection.collapsed(offset: shown.length),
        );
      }
      if (event.type == VoiceEventType.finalResult) {
        // Fill only — the user reviews and taps Run. Nothing auto-runs.
        _voiceStatus = _s.voiceFilled;
      } else if (event.type == VoiceEventType.error) {
        _voiceStatus = VoiceInput.friendlyError(
          event.code,
          burmese: _burmese,
          nativeMessage: event.message,
        );
      }
    });
  }

  Future<void> _startVoice() async {
    if (_listening || _running) return;
    _transcript.reset();
    final result = await _voice.start(VoiceInput.localeFor(burmese: _burmese));
    if (!mounted) return;
    if (!result.ok) {
      final message = VoiceInput.friendlyError(
        result.code,
        burmese: _burmese,
        nativeMessage: result.message,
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
    await _voice.stop();
    if (mounted) setState(() => _listening = false);
  }

  /// Tap toggles listening (accessibility); hold is push-to-talk.
  void _talkTap() => _listening ? _stopVoice() : _startVoice();

  void _stop() {
    if (_listening) {
      _stopVoice();
      return;
    }
    if (!_running) return;
    setState(() => _stopRequested = true);
  }

  // ---------------------------------------------------------- screen attach

  Future<bool> _attachScreen({bool fromStep = false}) async {
    if (_screen.capturing || (_running && !fromStep)) return false;
    final s = _s;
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
      setState(() => _screen.attach(frame));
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
                'There is no continuous streaming and nothing is captured '
                'in the background. Demo and instant commands never '
                'capture or send the screen.',
            'Mm Freefall က အခု မျက်နှာပြင်ပုံ တစ်ပုံ ဖမ်းပါမယ် (စက်ကလည်း '
                'မျက်နှာပြင်ဖမ်း ခွင့်ပြုချက် တောင်းနိုင်ပါတယ်)။ '
                'အကြိုမြင်ကွင်း အရင် မြင်ရပါမယ်။\n\n'
                'ပုံကို Provider ဆက်တင်မှာ "မျက်နှာပြင်ကို model ဆီ ပို့ပါ" '
                'ဖွင့်ထားပြီး (အခု ${_screen.sendEnabled ? 'ဖွင့်' : 'ပိတ်'} '
                'ထားပါတယ်) Run နှိပ်မှသာ ပို့ပါတယ်။ ပို့မယ့်နေရာ: '
                '$destination၊ တောင်းဆိုစာသားနဲ့အတူပါ။ မျက်နှာပြင်မှာ '
                'မြင်ရသမျှ — စာတွေ၊ နာမည်တွေ၊ နံပါတ်တွေ — ပုံထဲ ပါပါမယ်။\n\n'
                'ဆက်တိုက် မပို့ပါ၊ နောက်ကွယ်မှာ မဖမ်းပါ။ Demo နဲ့ '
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
    setState(() {
      _mode = AgentMode.dryRun;
      _askController.text = 'open Chrome and search for weather in Yangon';
    });
    await _run();
  }

  Future<void> _run() async {
    final request = _askController.text.trim();
    if (request.isEmpty || _running) {
      if (request.isEmpty) _askFocus.requestFocus();
      return;
    }
    setState(() {
      _running = true;
      _stopRequested = false;
    });

    List<AgentAction> plan;
    try {
      final instant = _instant.parse(request, last: _lastAction);
      if (instant != null) {
        if (_screen.hasFrame) {
          _addLog(
            AgentAction(kind: ActionKind.note, label: request),
            StepStatus.planned,
            'Instant command — the attached screen was not sent anywhere.',
          );
        }
        plan = instant;
      } else {
        final frameToSend =
            _screen.willSend && _settings.kind != ProviderKind.demo
            ? _screen.frame
            : null;
        if (_screen.hasFrame && frameToSend == null) {
          _addLog(
            AgentAction(kind: ActionKind.note, label: request),
            StepStatus.planned,
            _settings.kind == ProviderKind.demo
                ? 'Demo plan — the attached screen was not sent anywhere.'
                : 'Screen attached but not sent: "Send screen to model" '
                      'is off in Provider settings.',
          );
        }
        plan = await _planner.plan(
          request,
          _settings,
          screen: frameToSend,
          onNote: (note) => _addLog(
            AgentAction(kind: ActionKind.note, label: request),
            StepStatus.planned,
            note,
          ),
        );
        if (frameToSend != null) {
          _addLog(
            AgentAction(kind: ActionKind.note, label: request),
            StepStatus.planned,
            'One screen image (${frameToSend.sizeLabel}) was sent to '
            '${_settings.kind.label} with this request.',
          );
          // One-shot: the next request starts with no screen attached.
          if (mounted) setState(_screen.consumeSentFrame);
        }
      }
    } on ProviderException catch (e) {
      _addLog(
        AgentAction(kind: ActionKind.note, label: request),
        StepStatus.failed,
        e.message,
      );
      if (mounted) setState(() => _running = false);
      return;
    }

    for (final action in plan) {
      if (_stopRequested) {
        _addLog(
          action,
          StepStatus.refused,
          'Stopped by you. Remaining steps were not run.',
        );
        break;
      }
      if (!mounted) return;
      setState(() => _previewAction = action);

      var confirmedRisky = false;
      final decision = _gate.evaluate(action);
      if (decision.isRefused) {
        _addLog(action, StepStatus.refused, decision.reason);
        continue;
      }
      if (decision.needsConfirm) {
        final ok = await _confirmRisky(action, decision.reason);
        if (!mounted) return;
        if (ok != true) {
          _addLog(
            action,
            StepStatus.refused,
            'You did not confirm, so this step was skipped.',
          );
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
        await Future<void>.delayed(const Duration(milliseconds: 300));
        continue;
      }

      if (action.kind == ActionKind.screenshot) {
        final ok = await _attachScreen(fromStep: true);
        _addLog(
          action,
          ok ? StepStatus.executed : StepStatus.failed,
          ok
              ? 'Screenshot attached — preview shown, sent only when you run with a model.'
              : 'Screenshot was not captured. Nothing was sent.',
        );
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
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }

    if (mounted) {
      setState(() {
        _running = false;
        _stopRequested = false;
      });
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
          store: _store,
        ),
      ),
    );
    if (result != null && mounted) {
      setState(() {
        _settings = result.provider;
        _screen.sendEnabled = result.sendScreenToModel;
      });
      await _persistSettings();
    }
  }

  // ------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _stop,
        const SingleActivator(LogicalKeyboardKey.space, control: true): () =>
            _askFocus.requestFocus(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            title: Text(s.appName),
            actions: [
              TextButton(
                onPressed: () => setState(() => _burmese = !_burmese),
                child: Text(_burmese ? 'EN' : 'မြန်မာ'),
              ),
              IconButton(
                tooltip: s.settings,
                icon: const Icon(Icons.settings_outlined),
                onPressed: _openSettings,
              ),
            ],
          ),
          body: SafeArea(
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
                        padding: const EdgeInsets.fromLTRB(0, 16, 16, 16),
                        children: [right],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _leftPane(AppStrings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_showOnboarding) ...[
          _onboardingCard(s),
          const SizedBox(height: 16),
        ],
        Text(s.tagline, style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 16),
        Text(s.mode, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        SegmentedButton<AgentMode>(
          segments: [
            for (final mode in AgentMode.values)
              ButtonSegment<AgentMode>(
                value: mode,
                icon: Icon(_modeIcon(mode), size: 18),
                label: Text(mode.label, style: const TextStyle(fontSize: 12)),
              ),
          ],
          selected: {_mode},
          onSelectionChanged: _running
              ? null
              : (selection) => _selectMode(selection.first),
          style: SegmentedButton.styleFrom(
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 4),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          s.modeExplanation(_mode.name),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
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
                TextButton(onPressed: _stopVoice, child: Text(s.cancel)),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: (_running || _screen.capturing)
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
                onPressed: _running ? null : () => setState(_screen.detach),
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
            '${_screen.willSend && _settings.kind != ProviderKind.demo ? s.screenAttachedWillSend : s.screenAttachedNotSent}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 8),
        Text(s.focusAskHint, style: Theme.of(context).textTheme.bodySmall),
        if (_running) ...[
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
    final enabled = !_running;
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
        _companionCard(s),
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
                      'Offline demo plans. Instant commands always work with no model and no key.',
                      'Offline demo အစီအစဉ်များ။ အမြန်အမိန့်တွေက model/key မလိုဘဲ အမြဲ အလုပ်လုပ်ပါတယ်။',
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
                  onPressed: () => setState(() => _showOnboarding = false),
                ),
              ],
            ),
            const SizedBox(height: 8),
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
                    'previewed first, no continuous streaming. Instant '
                    'commands never capture or send the screen.\n\n'
                    'Voice: hold Talk on Android/macOS (English UI listens '
                    'in English, မြန်မာ UI in Burmese); the system speech '
                    'service may process the audio. On Windows voice is not '
                    'available yet — typing always works. Heard words fill '
                    'the box; you check them and tap Run.\n\n'
                    'Settings and your API key are saved in this device\'s '
                    'secure storage. Permissions: microphone for Talk, '
                    'screen-capture consent for Attach screen, the Mm '
                    'Freefall accessibility service for Android '
                    'Drive/Background (Settings > Accessibility), and the '
                    'local Go brain at 127.0.0.1:8765 on desktop.',
                'လုပ်ချင်တာကို ပြောပါ သို့မဟုတ် ရိုက်ပါ။ Mm Freefall က '
                    'အဆင့်တွေကို အရင် ပြပါတယ်။ Dry-run နဲ့ Guide မှာ စက်ကို '
                    'မထိပါ။ Drive နဲ့ Background မှာ ခွင့်ပြုပြီးမှသာ လုပ်ပြီး '
                    'အန္တရာယ်ရှိတဲ့ အဆင့်က ထပ် မေးပါတယ်။\n\n'
                    'စက်က ထွက်တာ: Demo မှာ ဘာမှ မထွက်ပါ။ Provider '
                    'ရွေးထားရင် တောင်းဆိုစာသား အဲဒီ provider ဆီ '
                    'သွားပါတယ်။ မျက်နှာပြင်ပုံက "မျက်နှာပြင် တွဲပါ" နှိပ်၊ '
                    'ဆက်တင်မှာ "မျက်နှာပြင်ကို model ဆီ ပို့ပါ" ဖွင့် '
                    '(ပုံမှန် ပိတ်ထားပါတယ်)၊ Run နှိပ်မှသာ သွားပါတယ် — '
                    'ပုံတစ်ပုံပဲ၊ အရင် အကြိုမြင်ရပါတယ်၊ ဆက်တိုက် မပို့ပါ။ '
                    'အမြန်အမိန့်တွေက မျက်နှာပြင်ကို မဖမ်းပါ၊ မပို့ပါ။\n\n'
                    'အသံ: Android/macOS မှာ Talk ကို ဖိပြီး ပြောပါ (မြန်မာ UI က '
                    'မြန်မာလို နားထောင်ပါတယ်)။ စနစ် အသံဝန်ဆောင်မှုက အသံကို '
                    'စီမံနိုင်ပါတယ်။ Windows မှာ အသံ မရသေးပါ — ရိုက်တာက '
                    'အမြဲ ရပါတယ်။ ကြားတဲ့စာက ကွက်ထဲ ဝင်ပြီး စစ်ပြီး Run '
                    'နှိပ်ရပါတယ်။\n\n'
                    'ဆက်တင်နဲ့ API key ကို စက်ရဲ့ လုံခြုံသိမ်းဆည်းမှုမှာ '
                    'သိမ်းပါတယ်။ ခွင့်ပြုချက်: Talk အတွက် မိုက်ခရိုဖုန်း၊ '
                    'မျက်နှာပြင် တွဲဖို့ မျက်နှာပြင်ဖမ်း ခွင့်ပြုချက်၊ Android '
                    'Drive/Background အတွက် accessibility service '
                    '(Settings > Accessibility)၊ desktop မှာ local Go brain '
                    '127.0.0.1:8765။',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _running ? null : _runDemo,
              icon: const Icon(Icons.play_circle_outline),
              label: Text(s.seeItWork),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _companionCard(AppStrings s) {
    final action = _previewAction;
    final scheme = Theme.of(context).colorScheme;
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
                '${_screen.willSend && _settings.kind != ProviderKind.demo ? s.screenAttachedWillSend : s.screenAttachedNotSent}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
            ],
            // Simple mock screen showing where the step would act.
            AspectRatio(
              aspectRatio: 16 / 10,
              child: Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Stack(
                  children: [
                    Positioned(
                      left: 12,
                      right: 12,
                      top: 12,
                      child: Container(
                        height: 14,
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          borderRadius: BorderRadius.circular(7),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      right: 64,
                      top: 40,
                      child: Container(
                        height: 14,
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          borderRadius: BorderRadius.circular(7),
                        ),
                      ),
                    ),
                    Center(
                      child: Icon(
                        action == null
                            ? Icons.touch_app_outlined
                            : _actionIcon(action.kind),
                        size: 44,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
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

  IconData _actionIcon(ActionKind kind) => switch (kind) {
    ActionKind.scrollDown => Icons.arrow_downward,
    ActionKind.scrollUp => Icons.arrow_upward,
    ActionKind.nextTab => Icons.tab_outlined,
    ActionKind.zoomIn => Icons.zoom_in,
    ActionKind.zoomOut => Icons.zoom_out,
    ActionKind.pressKeys => Icons.keyboard_outlined,
    ActionKind.click => Icons.touch_app_outlined,
    ActionKind.typeText => Icons.text_fields_outlined,
    ActionKind.openApp => Icons.apps_outlined,
    ActionKind.goBack => Icons.arrow_back,
    ActionKind.goHome => Icons.home_outlined,
    ActionKind.recents => Icons.view_carousel_outlined,
    ActionKind.swipe => Icons.swipe_outlined,
    ActionKind.find => Icons.search_outlined,
    ActionKind.wait => Icons.hourglass_empty_outlined,
    ActionKind.send => Icons.send_outlined,
    ActionKind.delete => Icons.delete_outline,
    ActionKind.pay => Icons.payments_outlined,
    ActionKind.submit => Icons.upload_outlined,
    ActionKind.screenshot => Icons.screenshot_monitor_outlined,
    ActionKind.note => Icons.info_outline,
  };
}
