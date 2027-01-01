import 'package:flutter/material.dart';

import '../engine/provider_setup.dart';
import '../models/action.dart';
import '../models/strings.dart';
import '../widgets/provider_connection_test.dart';

/// Provider setup wizard (v1.0.0): choose Demo / Ollama local /
/// OpenAI-compatible, fill in address + model + key with tappable
/// model suggestions, test the connection with plain EN/MM errors,
/// then finish. Returns the chosen [ProviderSettings]; the caller
/// persists it (secure storage) — the wizard itself saves nothing,
/// so backing out changes nothing.
///
/// The key field is obscured, never logged, and the test sends it
/// only to the typed address as its Authorization header.
class ProviderWizardScreen extends StatefulWidget {
  const ProviderWizardScreen({
    super.key,
    required this.initial,
    required this.strings,
    this.tester,
  });

  final ProviderSettings initial;
  final AppStrings strings;

  /// Injectable for tests; defaults to the real `/models` test.
  final ProviderConnectionTester? tester;

  @override
  State<ProviderWizardScreen> createState() => _ProviderWizardScreenState();
}

class _ProviderWizardScreenState extends State<ProviderWizardScreen> {
  int _step = 0;
  late ProviderKind _kind;
  late final TextEditingController _baseUrl;
  late final TextEditingController _model;
  late final TextEditingController _apiKey;
  bool _showKey = false;
  ProviderTestResult? _lastTest;

  @override
  void initState() {
    super.initState();
    _kind = widget.initial.kind;
    _baseUrl = TextEditingController(text: widget.initial.baseUrl);
    _model = TextEditingController(text: widget.initial.model);
    _apiKey = TextEditingController(text: widget.initial.apiKey);
  }

  @override
  void dispose() {
    _baseUrl.dispose();
    _model.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  ProviderSettings get _current => ProviderSettings(
    kind: _kind,
    baseUrl: _baseUrl.text.trim(),
    model: _model.text.trim(),
    apiKey: _apiKey.text.trim(),
  );

  void _switchKind(ProviderKind kind) {
    setState(() {
      _kind = kind;
      _lastTest = null;
      // Same rule as Provider settings: only refill fields that
      // still hold another provider's default, so typed values
      // are never thrown away.
      final defaults = ProviderSettings.defaultsFor(kind);
      final knownBases = {
        ProviderSettings.defaultsFor(ProviderKind.openAiCompatible).baseUrl,
        ProviderSettings.defaultsFor(ProviderKind.ollama).baseUrl,
        '',
      };
      final knownModels = {
        ProviderSettings.defaultsFor(ProviderKind.openAiCompatible).model,
        ProviderSettings.defaultsFor(ProviderKind.ollama).model,
        '',
      };
      if (knownBases.contains(_baseUrl.text.trim())) {
        _baseUrl.text = defaults.baseUrl;
      }
      if (knownModels.contains(_model.text.trim())) {
        _model.text = defaults.model;
      }
    });
  }

  void _finish() => Navigator.of(context).pop(_current);

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return Scaffold(
      appBar: AppBar(title: Text(s.providerSetup)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(s.providerSetupHint),
            const SizedBox(height: 16),
            _stepHeader(s),
            const SizedBox(height: 16),
            if (_step == 0) _chooseStep(s),
            if (_step == 1) _configureStep(s),
            if (_step == 2) _doneStep(s),
            const SizedBox(height: 24),
            Row(
              children: [
                if (_step > 0) ...[
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _step--),
                    icon: const Icon(Icons.arrow_back_outlined),
                    label: Text(s.wizardBack),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 52),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: _step < 2
                      ? FilledButton.icon(
                          key: const ValueKey('wizard-next'),
                          onPressed: () => setState(() => _step++),
                          icon: const Icon(Icons.arrow_forward_outlined),
                          label: Text(s.wizardNext),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                          ),
                        )
                      : FilledButton.icon(
                          key: const ValueKey('wizard-finish'),
                          onPressed: _finish,
                          icon: const Icon(Icons.check),
                          label: Text(s.wizardFinish),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                          ),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepHeader(AppStrings s) {
    final labels = [
      s.wizardStepChoose,
      s.wizardStepConfigure,
      s.wizardStepDone,
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < labels.length; i++)
          Chip(
            avatar: Icon(
              i < _step
                  ? Icons.check_circle_outline
                  : i == _step
                  ? Icons.radio_button_checked_outlined
                  : Icons.radio_button_unchecked_outlined,
              size: 18,
            ),
            label: Text(labels[i]),
          ),
      ],
    );
  }

  Widget _chooseStep(AppStrings s) {
    return RadioGroup<ProviderKind>(
      groupValue: _kind,
      onChanged: (v) {
        if (v != null) _switchKind(v);
      },
      child: Column(
        children: [
          for (final kind in ProviderKind.values)
            Card(
              child: RadioListTile<ProviderKind>(
                value: kind,
                title: Text(kind.label),
                subtitle: Text(switch (kind) {
                  ProviderKind.demo => s.pick(
                    'Offline rules on this device. No key, no '
                        'internet, nothing leaves the device. Good '
                        'for trying the app and for instant '
                        'commands.',
                    'ဒီစက်ထဲက offline စည်းမျဉ်းများ။ key မလို၊ '
                        'အင်တာနက် မလို၊ စက်က ဘာမှ မထွက်ပါ။ App '
                        'စမ်းဖို့နဲ့ အမြန်အမိန့်တွေအတွက် ကောင်းပါတယ်။',
                  ),
                  ProviderKind.ollama => s.pick(
                    'A model running on this device via Ollama. '
                        'Free and private — request text stays on '
                        'the device. Needs Ollama installed and a '
                        'model downloaded.',
                    'ဒီစက်မှာ Ollama နဲ့ run နေတဲ့ model။ '
                        'အခမဲ့နဲ့ သီးသန့်ပါ — တောင်းဆိုစာသား '
                        'စက်ထဲမှာပဲ နေပါတယ်။ Ollama ထည့်ထားပြီး '
                        'model download လုပ်ထားဖို့ လိုပါတယ်။',
                  ),
                  ProviderKind.openAiCompatible => s.pick(
                    'Any service with a /chat/completions '
                        'endpoint (OpenAI and compatible '
                        'providers). Needs an API key from that '
                        'provider; your request text is sent to it.',
                    '/chat/completions ရှိတဲ့ ဝန်ဆောင်မှု (OpenAI '
                        'နဲ့ compatible provider များ)။ အဲဒီ '
                        'provider က API key လိုပါတယ်၊ '
                        'တောင်းဆိုစာသား အဲဒီကို ပို့ပါတယ်။',
                  ),
                }),
              ),
            ),
        ],
      ),
    );
  }

  Widget _configureStep(AppStrings s) {
    final isDemo = _kind == ProviderKind.demo;
    final scheme = Theme.of(context).colorScheme;
    if (isDemo) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.cloud_off_outlined),
              const SizedBox(width: 12),
              Expanded(child: Text(s.wizardDoneDemo)),
            ],
          ),
        ),
      );
    }
    final problems = ProviderConnectionTester.validate(
      _current,
      burmese: s.burmese,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _baseUrl,
          keyboardType: TextInputType.url,
          autocorrect: false,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Base URL',
            hintText: _kind == ProviderKind.ollama
                ? 'http://127.0.0.1:11434/v1'
                : 'https://api.openai.com/v1',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _model,
          autocorrect: false,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Model',
            hintText: _kind == ProviderKind.ollama ? 'llama3.1' : 'gpt-4o-mini',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _apiKey,
          obscureText: !_showKey,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'API key',
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: _showKey ? 'Hide key' : 'Show key',
              icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
              onPressed: () => setState(() => _showKey = !_showKey),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.lock_outline),
                const SizedBox(width: 12),
                Expanded(child: Text(s.wizardKeySecureNote)),
              ],
            ),
          ),
        ),
        if (_kind == ProviderKind.openAiCompatible &&
            _apiKey.text.trim().isEmpty) ...[
          const SizedBox(height: 8),
          Text(s.wizardNoKeyWarning),
        ],
        if (ProviderConnectionTester.sendsKeyInClear(_current)) ...[
          const SizedBox(height: 8),
          Text(
            s.wizardClearTextKeyWarning,
            style: TextStyle(color: scheme.error),
          ),
        ],
        if (problems.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final problem in problems)
            Text(problem, style: TextStyle(color: scheme.error)),
        ],
        const SizedBox(height: 16),
        ProviderConnectionTest(
          strings: s,
          settings: () => _current,
          tester: widget.tester,
          onPickModel: (model) => setState(() => _model.text = model),
          onResult: (result) => setState(() => _lastTest = result),
        ),
        const SizedBox(height: 8),
        Text(
          s.wizardTestFirstHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _doneStep(AppStrings s) {
    final current = _current;
    final scheme = Theme.of(context).colorScheme;
    final problems = ProviderConnectionTester.validate(
      current,
      burmese: s.burmese,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  problems.isEmpty
                      ? Icons.check_circle_outline
                      : Icons.warning_amber_outlined,
                  color: problems.isEmpty ? Colors.green : scheme.error,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    current.kind == ProviderKind.demo
                        ? s.wizardDoneDemo
                        : s.wizardDoneProvider(
                            current.kind.label,
                            current.model,
                            current.baseUrl,
                          ),
                  ),
                ),
              ],
            ),
            if (problems.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final problem in problems)
                Text(problem, style: TextStyle(color: scheme.error)),
            ],
            if (_lastTest != null) ...[
              const SizedBox(height: 8),
              Text(
                _lastTest!.message(current, burmese: s.burmese),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
