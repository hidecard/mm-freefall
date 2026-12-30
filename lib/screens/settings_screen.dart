import 'package:flutter/material.dart';

import '../engine/settings_store.dart';
import '../models/action.dart';
import '../models/strings.dart';

/// What the settings screen hands back on Save.
class SettingsResult {
  const SettingsResult({
    required this.provider,
    required this.sendScreenToModel,
  });

  final ProviderSettings provider;
  final bool sendScreenToModel;
}

/// Provider settings: Demo / OpenAI-compatible / Ollama local, plus the
/// "Send screen to model" opt-in (default OFF).
///
/// Since v0.2.0 the settings, including the API key, are saved in OS
/// secure storage (Android Keystore, macOS Keychain, Windows DPAPI) by
/// the home screen through [SettingsStore]; the key is never logged.
/// "Clear saved key" removes the stored key immediately.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.initial,
    required this.strings,
    this.initialSendScreenToModel = false,
    this.store,
  });

  final ProviderSettings initial;
  final AppStrings strings;
  final bool initialSendScreenToModel;

  /// Used only for the immediate "Clear saved key" action.
  final SettingsStore? store;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late ProviderKind _kind;
  late final TextEditingController _baseUrl;
  late final TextEditingController _model;
  late final TextEditingController _apiKey;
  late bool _sendScreenToModel;
  bool _showKey = false;
  bool _clearingKey = false;

  @override
  void initState() {
    super.initState();
    _kind = widget.initial.kind;
    _baseUrl = TextEditingController(text: widget.initial.baseUrl);
    _model = TextEditingController(text: widget.initial.model);
    _apiKey = TextEditingController(text: widget.initial.apiKey);
    _sendScreenToModel = widget.initialSendScreenToModel;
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
      SettingsResult(
        provider: ProviderSettings(
          kind: _kind,
          baseUrl: _baseUrl.text.trim(),
          model: _model.text.trim(),
          apiKey: _apiKey.text.trim(),
        ),
        sendScreenToModel: _sendScreenToModel,
      ),
    );
  }

  Future<void> _clearSavedKey() async {
    final s = widget.strings;
    setState(() => _clearingKey = true);
    String message;
    try {
      await widget.store?.clearSavedKey();
      _apiKey.clear();
      message = s.pick(
        'Saved API key cleared from secure storage.',
        'သိမ်းထားတဲ့ API key ကို လုံခြုံသိမ်းဆည်းမှုက ရှင်းပြီးပါပြီ။',
      );
    } on SettingsStoreException catch (e) {
      message = e.message;
    }
    if (!mounted) return;
    setState(() => _clearingKey = false);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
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
                        ProviderKind.demo => s.pick(
                          'Offline rules. No key, nothing leaves the device. Plans are labelled Demo. Screen is never captured or sent.',
                          'Offline စည်းမျဉ်းများ။ key မလို၊ စက်က ဘာမှ မထွက်ပါ။ မျက်နှာပြင်ကို မဖမ်းပါ၊ မပို့ပါ။',
                        ),
                        ProviderKind.openAiCompatible => s.pick(
                          'Any service with a /chat/completions endpoint. Your request text is sent to it, and the screen image too only if you attach it and the toggle below is on.',
                          '/chat/completions ရှိတဲ့ ဝန်ဆောင်မှု။ တောင်းဆိုစာသား ပို့ပါတယ်။ မျက်နှာပြင်ပုံက တွဲထားပြီး အောက်က ခလုတ် ဖွင့်ထားမှသာ ပို့ပါတယ်။',
                        ),
                        ProviderKind.ollama => s.pick(
                          'A model running on this device via Ollama. Request text (and an attached screen, if enabled below) stays on the device.',
                          'ဒီစက်မှာ Ollama နဲ့ run နေတဲ့ model။ စာသား (နဲ့ တွဲထားတဲ့ မျက်နှာပြင်) က စက်ထဲမှာပဲ နေပါတယ်။',
                        ),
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
                        s.pick(
                          'Settings and the API key are saved in this '
                              'device\'s secure storage (Android Keystore, '
                              'macOS Keychain, Windows protected storage) so '
                              'you do not retype them. The key is never '
                              'logged and is sent only to the provider above '
                              'as its Authorization header. Leave it empty '
                              'for Ollama.',
                          'ဆက်တင်နဲ့ API key ကို ဒီစက်ရဲ့ လုံခြုံသိမ်းဆည်းမှု '
                              '(Android Keystore, macOS Keychain, Windows '
                              'protected storage) မှာ သိမ်းပါတယ်။ key ကို '
                              'မှတ်တမ်းမှာ မရေးပါ၊ အပေါ်က provider ဆီပဲ '
                              'Authorization အဖြစ် ပို့ပါတယ်။ Ollama ဆို '
                              'အလွတ်ထားပါ။',
                        ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _clearingKey ? null : _clearSavedKey,
              icon: const Icon(Icons.key_off_outlined),
              label: Text(s.clearSavedKey),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: SwitchListTile(
                value: _sendScreenToModel,
                onChanged: isDemo
                    ? null
                    : (v) => setState(() => _sendScreenToModel = v),
                secondary: const Icon(Icons.screenshot_monitor_outlined),
                title: Text(s.sendScreenToggle),
                subtitle: Text(
                  s.pick(
                    'Off by default. When on, a screen image you attach '
                        'with "Attach screen" is sent to the provider above '
                        'together with your request when you tap Run. One '
                        'still image per attach — no continuous streaming, '
                        'nothing captured in the background. Demo and '
                        'instant commands never capture or send the screen.',
                    'ပုံမှန်အားဖြင့် ပိတ်ထားပါတယ်။ ဖွင့်ထားရင် "မျက်နှာပြင် '
                        'တွဲပါ" နဲ့ တွဲထားတဲ့ပုံကို Run နှိပ်တဲ့အခါ '
                        'တောင်းဆိုချက်နဲ့အတူ provider ဆီ ပို့ပါတယ်။ '
                        'တစ်ခါတွဲ ပုံတစ်ပုံပဲ — ဆက်တိုက် မပို့ပါ၊ '
                        'နောက်ကွယ်မှာ မဖမ်းပါ။ Demo နဲ့ အမြန်အမိန့်တွေက '
                        'မျက်နှာပြင်ကို မဖမ်းပါ၊ မပို့ပါ။',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.check),
              label: Text(s.pick('Save', 'သိမ်းပါ')),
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
