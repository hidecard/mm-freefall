import 'package:flutter/material.dart';

import '../models/action.dart';
import '../models/strings.dart';

/// Provider settings: Demo / OpenAI-compatible / Ollama local.
/// The API key is kept in memory only for v0.1.0 (never saved, never logged).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.initial,
    required this.strings,
  });

  final ProviderSettings initial;
  final AppStrings strings;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late ProviderKind _kind;
  late final TextEditingController _baseUrl;
  late final TextEditingController _model;
  late final TextEditingController _apiKey;
  bool _showKey = false;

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

  void _switchKind(ProviderKind kind) {
    setState(() {
      _kind = kind;
      // Only refill fields that still hold another provider's default,
      // so a URL/model the user typed is not thrown away.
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

  void _save() {
    Navigator.of(context).pop(
      ProviderSettings(
        kind: _kind,
        baseUrl: _baseUrl.text.trim(),
        model: _model.text.trim(),
        apiKey: _apiKey.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final isDemo = _kind == ProviderKind.demo;
    return Scaffold(
      appBar: AppBar(title: Text(s.settings)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(s.provider, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            RadioGroup<ProviderKind>(
              groupValue: _kind,
              onChanged: (v) {
                if (v != null) _switchKind(v);
              },
              child: Column(
                children: [
                  for (final kind in ProviderKind.values)
                    RadioListTile<ProviderKind>(
                      value: kind,
                      title: Text(kind.label),
                      subtitle: Text(switch (kind) {
                        ProviderKind.demo =>
                          'Offline rules. No key, nothing leaves the device. Plans are labelled Demo.',
                        ProviderKind.openAiCompatible =>
                          'Any service with a /chat/completions endpoint. Your request text is sent to it.',
                        ProviderKind.ollama =>
                          'A model running on this device via Ollama. Request text stays on the device.',
                      }),
                      contentPadding: EdgeInsets.zero,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _baseUrl,
              enabled: !isDemo,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Base URL',
                hintText: 'https://api.openai.com/v1',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _model,
              enabled: !isDemo,
              decoration: const InputDecoration(
                labelText: 'Model',
                hintText: 'gpt-4o-mini',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _apiKey,
              enabled: !isDemo,
              obscureText: !_showKey,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'API key',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _showKey ? 'Hide key' : 'Show key',
                  icon: Icon(
                    _showKey ? Icons.visibility_off : Icons.visibility,
                  ),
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
                    Expanded(
                      child: Text(
                        'For v0.1.0 the API key is kept in memory only: it is '
                        'not saved to disk, not logged, and is gone when the '
                        'app closes. Leave it empty for Ollama. No screenshot '
                        'is captured or sent by this app.',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.check),
              label: const Text('Save'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
