import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/executor.dart';
import '../engine/instant_commands.dart';
import '../engine/provider_planner.dart';
import '../engine/safety_gate.dart';
import '../models/action.dart';
import '../models/strings.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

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
  final _voice = VoiceInput();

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
  void dispose() {
    _askController.dispose();
    _askFocus.dispose();
    super.dispose();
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

  Future<void> _talk() async {
    final text = await _voice.listen();
    if (!mounted) return;
    if (text != null && text.trim().isNotEmpty) {
      setState(() => _askController.text = text.trim());
      await _run();
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text(VoiceInput.notWiredMessage)));
    _askFocus.requestFocus();
  }

  void _stop() {
    if (!_running) return;
    setState(() => _stopRequested = true);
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
      plan =
          _instant.parse(request, last: _lastAction) ??
          await _planner.plan(request, _settings);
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
    final result = await Navigator.of(context).push<ProviderSettings>(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(initial: _settings, strings: _s),
      ),
    );
    if (result != null && mounted) setState(() => _settings = result);
  }

  // ------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _stop},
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
            Expanded(
              child: FilledButton.icon(
                onPressed: _running ? null : _talk,
                icon: const Icon(Icons.mic),
                label: Text('${s.talk} · ${s.talkSub}'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                ),
              ),
            ),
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
                    'What leaves the device: nothing in Demo or Dry-run. With '
                    'a provider chosen, only your request text goes to that '
                    'provider — this app captures and sends no screenshot in '
                    'v0.1.0.\n\n'
                    'Permissions: Android Drive/Background needs the Mm '
                    'Freefall accessibility service (Settings > Accessibility). '
                    'Desktop Drive/Background talks to the local Go brain at '
                    '127.0.0.1:8765. Voice input is not wired yet — typing '
                    'always works.',
                'လုပ်ချင်တာကို ပြောပါ သို့မဟုတ် ရိုက်ပါ။ Mm Freefall က '
                    'အဆင့်တွေကို အရင် ပြပါတယ်။ Dry-run နဲ့ Guide မှာ စက်ကို '
                    'မထိပါ။ Drive နဲ့ Background မှာ ခွင့်ပြုပြီးမှသာ လုပ်ပြီး '
                    'အန္တရာယ်ရှိတဲ့ အဆင့်က ထပ် မေးပါတယ်။\n\n'
                    'စက်က ထွက်တာ: Demo နဲ့ Dry-run မှာ ဘာမှ မထွက်ပါ။ '
                    'Provider ရွေးထားရင် တောင်းဆိုစာသားပဲ အဲဒီ provider ဆီ '
                    'သွားပါတယ် — v0.1.0 မှာ screenshot မပို့ပါ။\n\n'
                    'ခွင့်ပြုချက်: Android Drive/Background အတွက် Mm Freefall '
                    'accessibility service လိုပါတယ် (Settings > Accessibility)။ '
                    'Desktop မှာ local Go brain 127.0.0.1:8765 နဲ့ ချိတ်ပါတယ်။ '
                    'အသံထည့်တာ မချိတ်ရသေးပါ — ရိုက်တာက အမြဲ ရပါတယ်။',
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
    ActionKind.note => Icons.info_outline,
  };
}
