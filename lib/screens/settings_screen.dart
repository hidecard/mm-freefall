import 'package:flutter/material.dart';

import '../engine/accessibility_status.dart';
import '../engine/app_notes.dart';
import '../engine/continuous_screen.dart';
import '../engine/packs.dart';
import '../engine/platform_capabilities.dart';
import '../engine/provider_setup.dart';
import '../engine/screen_privacy.dart';
import '../engine/settings_store.dart';
import '../engine/update_check.dart';
import '../models/action.dart';
import '../models/strings.dart';
import '../widgets/accessibility_card.dart';
import '../widgets/provider_connection_test.dart';
import '../widgets/update_dialog.dart';
import 'provider_wizard_screen.dart';

/// What the settings screen hands back on Save.
class SettingsResult {
  const SettingsResult({
    required this.provider,
    required this.sendScreenToModel,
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
  });

  final ProviderSettings provider;
  final bool sendScreenToModel;

  /// Per-app notes as edited on this screen (v0.3.0).
  final List<AppNote> appNotes;

  /// "Ask model to decide" toggle (v0.3.0), default OFF.
  final bool askModelToDecide;

  /// Custom instant pack text as imported on this screen (v0.4.0);
  /// '' means no pack (never imported, or deleted here).
  final String customPackText;

  /// "Speak results" toggle (v0.5.0), default OFF.
  final bool speakResults;

  /// "Continuous screen in Live" toggle (v0.6.0), default OFF.
  final bool continuousScreenInLive;

  /// Continuous capture interval seconds (v0.6.0): 3, 5 or 10.
  final int continuousIntervalSeconds;

  /// Private mode (v0.6.0), default OFF.
  final bool privateMode;

  /// Per-app screen exclusions as edited here (v0.6.0).
  final List<String> excludedApps;

  /// "Check for updates on start" toggle (v0.7.0), default OFF.
  final bool autoCheckUpdates;

  /// "Save run history" toggle (v0.8.0), default OFF (opt-in).
  final bool saveRunHistory;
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
    this.initialAppNotes = const [],
    this.initialAskModelToDecide = false,
    this.initialCustomPackText = '',
    this.initialSpeakResults = false,
    this.initialContinuousScreenInLive = false,
    this.initialContinuousIntervalSeconds =
        ContinuousScreenCapture.defaultIntervalSeconds,
    this.initialPrivateMode = false,
    this.initialExcludedApps = const [],
    this.initialAutoCheckUpdates = false,
    this.initialSaveRunHistory = false,
    this.updateChecker,
    this.store,
    this.capabilities,
    this.accessibilityChecker,
    this.providerTester,
  });

  final ProviderSettings initial;
  final AppStrings strings;
  final bool initialSendScreenToModel;
  final List<AppNote> initialAppNotes;
  final bool initialAskModelToDecide;

  /// The currently saved custom instant pack text (v0.4.0), '' if none.
  final String initialCustomPackText;

  /// Current "Speak results" toggle (v0.5.0), default OFF.
  final bool initialSpeakResults;

  /// Current "Continuous screen in Live" toggle (v0.6.0), OFF.
  final bool initialContinuousScreenInLive;

  /// Current continuous interval seconds (v0.6.0): 3, 5 or 10.
  final int initialContinuousIntervalSeconds;

  /// Current private mode (v0.6.0), default OFF.
  final bool initialPrivateMode;

  /// Current per-app screen exclusions (v0.6.0).
  final List<String> initialExcludedApps;

  /// Current "Check for updates on start" toggle (v0.7.0), OFF.
  final bool initialAutoCheckUpdates;

  /// Current "Save run history" toggle (v0.8.0), default OFF.
  final bool initialSaveRunHistory;

  /// Injectable for tests; defaults to the real GitHub check.
  final UpdateChecker? updateChecker;

  /// Used only for the immediate "Clear saved key" action.
  final SettingsStore? store;

  /// Platform matrix (v1.0.0): the accessibility onboarding card
  /// shows on Android only. Defaults to the running platform.
  final PlatformCapabilities? capabilities;

  /// Injectable for tests (v1.0.0 accessibility status/settings).
  final AccessibilityChecker? accessibilityChecker;

  /// Injectable for tests (v1.0.0 connection test).
  final ProviderConnectionTester? providerTester;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late ProviderKind _kind;
  late final TextEditingController _baseUrl;
  late final TextEditingController _model;
  late final TextEditingController _apiKey;
  late bool _sendScreenToModel;
  late List<AppNote> _notes;
  late bool _askModelToDecide;
  late bool _speakResults;
  late bool _continuousScreen;
  late int _continuousInterval;
  late bool _privateMode;
  late List<String> _excludedApps;
  late bool _autoCheckUpdates;
  late bool _saveRunHistory;
  bool _checkingUpdates = false;
  late final TextEditingController _excludedAppText;
  late final TextEditingController _packText;
  CustomInstantPack? _customPack;
  String _importedPackText = '';
  String? _packStatus;
  bool _packStatusIsError = false;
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
    _notes = List.of(widget.initialAppNotes);
    _askModelToDecide = widget.initialAskModelToDecide;
    _speakResults = widget.initialSpeakResults;
    _continuousScreen = widget.initialContinuousScreenInLive;
    _continuousInterval = ContinuousScreenCapture.sanitizeIntervalSeconds(
      widget.initialContinuousIntervalSeconds,
    );
    _privateMode = widget.initialPrivateMode;
    _excludedApps = List.of(
      ScreenPrivacy.sanitizeList(widget.initialExcludedApps),
    );
    _autoCheckUpdates = widget.initialAutoCheckUpdates;
    _saveRunHistory = widget.initialSaveRunHistory;
    _excludedAppText = TextEditingController();
    _packText = TextEditingController(text: widget.initialCustomPackText);
    if (widget.initialCustomPackText.trim().isNotEmpty) {
      // Re-validate what was saved; a pack that no longer validates
      // is shown as an error instead of being silently kept.
      final result = const CustomPackParser().parse(
        widget.initialCustomPackText,
      );
      _customPack = result.pack;
      if (result.isOk) _importedPackText = widget.initialCustomPackText.trim();
      if (!result.isOk) {
        _packStatus = result.errors.join('\n');
        _packStatusIsError = true;
      }
    }
  }

  @override
  void dispose() {
    _baseUrl.dispose();
    _model.dispose();
    _apiKey.dispose();
    _packText.dispose();
    _excludedAppText.dispose();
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

  /// Provider setup wizard (v1.0.0): applies the chosen provider
  /// to the fields above; nothing is saved until Save below, same
  /// as the custom pack import.
  Future<void> _openWizard() async {
    final chosen = await Navigator.of(context).push<ProviderSettings>(
      MaterialPageRoute(
        builder: (_) => ProviderWizardScreen(
          initial: ProviderSettings(
            kind: _kind,
            baseUrl: _baseUrl.text.trim(),
            model: _model.text.trim(),
            apiKey: _apiKey.text.trim(),
          ),
          strings: widget.strings,
          tester: widget.providerTester,
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _kind = chosen.kind;
      _baseUrl.text = chosen.baseUrl;
      _model.text = chosen.model;
      _apiKey.text = chosen.apiKey;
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
        appNotes: List.unmodifiable(_notes),
        askModelToDecide: _askModelToDecide,
        // Only a validated pack is saved; un-imported text in the box
        // is not silently kept.
        customPackText: _customPack == null ? '' : _importedPackText,
        speakResults: _speakResults,
        continuousScreenInLive: _continuousScreen,
        continuousIntervalSeconds: _continuousInterval,
        privateMode: _privateMode,
        excludedApps: List.unmodifiable(_excludedApps),
        autoCheckUpdates: _autoCheckUpdates,
        saveRunHistory: _saveRunHistory,
      ),
    );
  }

  /// Add or edit one per-app note. Empty app/note is not saved.
  Future<void> _editNote({int? index}) async {
    final existing = index == null ? null : _notes[index];
    final entry = await showDialog<AppNote>(
      context: context,
      builder: (context) =>
          _NoteEditDialog(strings: widget.strings, existing: existing),
    );
    if (entry == null || !mounted) return;
    setState(() {
      if (index == null) {
        _notes.add(entry);
      } else {
        _notes[index] = entry;
      }
    });
  }

  /// Validates the pasted pack text. All-or-nothing: on any error the
  /// previously imported pack (if any) stays as it was.
  void _importPack() {
    final s = widget.strings;
    final result = const CustomPackParser().parse(_packText.text);
    setState(() {
      if (result.isOk) {
        _customPack = result.pack;
        _importedPackText = _packText.text.trim();
        _packStatusIsError = false;
        _packStatus = s.pick(
          'Imported ${_customPack!.length} '
              'phrase${_customPack!.length == 1 ? '' : 's'}. '
              'Tap Save below to keep the pack.',
          'စကားစု ${_customPack!.length} ခု ထည့်ပြီးပါပြီ။ '
              'Pack ကို သိမ်းဖို့ အောက်က Save နှိပ်ပါ။',
        );
      } else {
        _packStatusIsError = true;
        _packStatus = result.errors.take(5).join('\n');
      }
    });
  }

  void _deletePack() {
    final s = widget.strings;
    setState(() {
      _customPack = null;
      _importedPackText = '';
      _packText.clear();
      _packStatusIsError = false;
      _packStatus = s.pick(
        'Pack deleted. Tap Save below to keep the deletion.',
        'Pack ဖျက်ပြီးပါပြီ။ ဖျက်တာကို သိမ်းဖို့ အောက်က Save နှိပ်ပါ။',
      );
    });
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

  /// Adds the typed app name to the exclusion list (de-duplicated,
  /// capped — see ScreenPrivacy.sanitizeList).
  void _addExcludedApp() {
    final name = _excludedAppText.text.trim();
    if (name.isEmpty) return;
    setState(() {
      _excludedApps = List.of(
        ScreenPrivacy.sanitizeList([..._excludedApps, name]),
      );
      _excludedAppText.clear();
    });
  }

  /// Continuous screen + private mode + exclusions card (v0.6.0).
  Widget _screenPrivacyCard(AppStrings s, {required bool isDemo}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _continuousScreen,
              onChanged: isDemo
                  ? null
                  : (v) => setState(() => _continuousScreen = v),
              secondary: const Icon(Icons.video_camera_front_outlined),
              title: Text(s.continuousScreen),
              subtitle: Text(s.continuousScreenHint),
            ),
            const SizedBox(height: 8),
            Text(
              s.continuousInterval,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            SegmentedButton<int>(
              segments: [
                for (final seconds
                    in ContinuousScreenCapture.allowedIntervalSeconds)
                  ButtonSegment<int>(
                    value: seconds,
                    label: Text(s.continuousIntervalLabel(seconds)),
                  ),
              ],
              selected: {_continuousInterval},
              onSelectionChanged: (isDemo || !_continuousScreen)
                  ? null
                  : (selection) =>
                        setState(() => _continuousInterval = selection.first),
              style: SegmentedButton.styleFrom(minimumSize: const Size(0, 48)),
            ),
            const Divider(height: 32),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _privateMode,
              onChanged: (v) => setState(() => _privateMode = v),
              secondary: const Icon(Icons.visibility_off_outlined),
              title: Text(s.privateMode),
              subtitle: Text(s.privateModeHint),
            ),
            const Divider(height: 32),
            Text(s.excludedApps, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              s.excludedAppsHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (_excludedApps.isEmpty)
              Text(
                s.noExcludedApps,
                style: Theme.of(context).textTheme.bodySmall,
              )
            else
              for (var i = 0; i < _excludedApps.length; i++)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: const Icon(Icons.block_outlined),
                  title: Text(_excludedApps[i]),
                  trailing: IconButton(
                    tooltip: s.deleteExcludedApp,
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() => _excludedApps.removeAt(i)),
                  ),
                ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _excludedAppText,
                    maxLength: ScreenPrivacy.maxAppNameChars,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _addExcludedApp(),
                    decoration: InputDecoration(
                      labelText: s.excludedAppLabel,
                      hintText: 'Bank',
                      border: const OutlineInputBorder(),
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: _addExcludedApp,
                  icon: const Icon(Icons.add),
                  label: Text(s.addExcludedApp),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 52),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Bundled packs list + custom instant pack import (v0.4.0).
  Widget _packsCard(AppStrings s) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.inventory_2_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.packs,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(s.bundledPacks, style: Theme.of(context).textTheme.titleSmall),
            Text(
              s.bundledPacksHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            for (final pack in bundledPacks)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_outlined),
                title: Text(pack.fileName),
                subtitle: Text(pack.description(burmese: s.burmese)),
              ),
            const Divider(),
            Text(s.customPack, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              s.customPackHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (_customPack == null)
              Text(s.noCustomPack, style: Theme.of(context).textTheme.bodySmall)
            else ...[
              Text(
                s.customPackCount(_customPack!.length),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              for (final entry in _customPack!.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: const Icon(Icons.bolt_outlined),
                  title: Text(entry.phrase),
                  subtitle: Text('${entry.actionLine} — ${entry.action.label}'),
                ),
            ],
            const SizedBox(height: 8),
            TextField(
              controller: _packText,
              minLines: 4,
              maxLines: 8,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'phrase => action',
                hintText:
                    '# my phrases\nopen gmail => open_app Gmail\n'
                    'reading mode => scroll_down',
                border: OutlineInputBorder(),
              ),
            ),
            if (_packStatus != null) ...[
              const SizedBox(height: 8),
              Text(
                _packStatus!,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: _packStatusIsError ? scheme.error : null,
                ),
              ),
            ],
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _importPack,
              icon: const Icon(Icons.file_upload_outlined),
              label: Text(s.importPack),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
            ),
            if (_customPack != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _deletePack,
                icon: const Icon(Icons.delete_outline),
                label: Text(s.deletePack),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Manual update check (v0.7.0): one GitHub request, then the
  /// result dialog. Nothing is downloaded or installed.
  Future<void> _checkForUpdates() async {
    if (_checkingUpdates) return;
    setState(() => _checkingUpdates = true);
    final result = await (widget.updateChecker ?? UpdateChecker()).check();
    if (!mounted) return;
    setState(() => _checkingUpdates = false);
    await showUpdateCheckDialog(context, widget.strings, result);
  }

  /// Updates card (v0.7.0): current version, manual check button,
  /// and the auto-check-on-start toggle (default OFF).
  Widget _updatesCard(AppStrings s) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Title + version stacked: side by side they overflow
            // a 320px phone (v1.0.0 UI audit).
            Row(
              children: [
                const Icon(Icons.system_update_alt_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.updates,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        s.currentVersionLabel(UpdateChecker.currentAppVersion),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _checkingUpdates ? null : _checkForUpdates,
              icon: _checkingUpdates
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_outlined),
              label: Text(
                _checkingUpdates ? s.checkingForUpdates : s.checkForUpdates,
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _autoCheckUpdates,
              onChanged: (v) => setState(() => _autoCheckUpdates = v),
              secondary: const Icon(Icons.schedule_outlined),
              title: Text(s.autoCheckUpdates),
              subtitle: Text(s.autoCheckUpdatesHint),
            ),
          ],
        ),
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
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.tune_outlined),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.providerSetup,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(s.providerSetupHint),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      key: const ValueKey('open-provider-wizard'),
                      onPressed: _openWizard,
                      icon: const Icon(Icons.arrow_forward_outlined),
                      label: Text(s.providerSetup),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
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
                          'Offline rules. No key, nothing leaves the device. Plans and live sessions are labelled Demo (offline) and work with typed or voice turns. Screen is never captured or sent.',
                          'Offline စည်းမျဉ်းများ။ key မလို၊ စက်က ဘာမှ မထွက်ပါ။ အစီအစဉ်နဲ့ live session ကို Demo (offline) လို့ ပြပြီး ရိုက်/ပြော အလှည့်နဲ့ အလုပ်လုပ်ပါတယ်။ မျက်နှာပြင်ကို မဖမ်းပါ၊ မပို့ပါ။',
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
            const SizedBox(height: 12),
            ProviderConnectionTest(
              strings: s,
              tester: widget.providerTester,
              settings: () => ProviderSettings(
                kind: _kind,
                baseUrl: _baseUrl.text.trim(),
                model: _model.text.trim(),
                apiKey: _apiKey.text.trim(),
              ),
              onPickModel: (model) => setState(() => _model.text = model),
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
                        'still image per attach. Continuous capture '
                        'exists only as the separate opt-in below, '
                        'during a live session. Demo and instant '
                        'commands never capture or send the screen, '
                        'and private mode / excluded apps block it.',
                    'ပုံမှန်အားဖြင့် ပိတ်ထားပါတယ်။ ဖွင့်ထားရင် "မျက်နှာပြင် '
                        'တွဲပါ" နဲ့ တွဲထားတဲ့ပုံကို Run နှိပ်တဲ့အခါ '
                        'တောင်းဆိုချက်နဲ့အတူ provider ဆီ ပို့ပါတယ်။ '
                        'တစ်ခါတွဲ ပုံတစ်ပုံပဲ။ ဆက်တိုက်ဖမ်းတာက '
                        'အောက်က သီးသန့် ရွေးချယ်မှုအဖြစ်ပဲ live session '
                        'အတွင်း ရှိပါတယ်။ Demo နဲ့ အမြန်အမိန့်တွေက '
                        'မျက်နှာပြင်ကို မဖမ်းပါ၊ မပို့ပါ။ Private mode / '
                        'ပိတ်ထားတဲ့ app တွေက ပိတ်ထားပါတယ်။',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            _screenPrivacyCard(s, isDemo: isDemo),
            const SizedBox(height: 16),
            Card(
              child: SwitchListTile(
                value: _askModelToDecide,
                onChanged: isDemo
                    ? null
                    : (v) => setState(() => _askModelToDecide = v),
                secondary: const Icon(Icons.rule_outlined),
                title: Text(s.askModelDecide),
                subtitle: Text(s.askModelDecideHint),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: SwitchListTile(
                value: _speakResults,
                onChanged: (v) => setState(() => _speakResults = v),
                secondary: const Icon(Icons.record_voice_over_outlined),
                title: Text(s.speakResults),
                subtitle: Text(s.speakResultsHint),
              ),
            ),
            const SizedBox(height: 16),
            if ((widget.capabilities ?? PlatformCapabilities.current())
                    .platform ==
                AppPlatform.android)
              AccessibilityCard(
                strings: s,
                checker: widget.accessibilityChecker,
              )
            else
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.accessibility_new_outlined),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          s.accessibilityPrivacyNote,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.note_alt_outlined),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.appNotes,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      s.appNotesHint,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    if (_notes.isEmpty)
                      Text(
                        s.noNotes,
                        style: Theme.of(context).textTheme.bodySmall,
                      )
                    else
                      for (var i = 0; i < _notes.length; i++)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.apps_outlined),
                          title: Text(_notes[i].app),
                          subtitle: Text(_notes[i].note),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: s.editNote,
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _editNote(index: i),
                              ),
                              IconButton(
                                tooltip: s.deleteNote,
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () =>
                                    setState(() => _notes.removeAt(i)),
                              ),
                            ],
                          ),
                        ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => _editNote(),
                      icon: const Icon(Icons.add),
                      label: Text(s.addNote),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            _packsCard(s),
            const SizedBox(height: 16),
            Card(
              child: SwitchListTile(
                value: _saveRunHistory,
                onChanged: (v) => setState(() => _saveRunHistory = v),
                secondary: const Icon(Icons.history_outlined),
                title: Text(s.saveRunHistory),
                subtitle: Text(s.saveRunHistoryHint),
              ),
            ),
            const SizedBox(height: 16),
            _updatesCard(s),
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

/// Add/edit dialog for one per-app note. Owns its text controllers
/// and disposes them with the dialog (disposing right after
/// showDialog returns would break the exit animation).
class _NoteEditDialog extends StatefulWidget {
  const _NoteEditDialog({required this.strings, this.existing});

  final AppStrings strings;
  final AppNote? existing;

  @override
  State<_NoteEditDialog> createState() => _NoteEditDialogState();
}

class _NoteEditDialogState extends State<_NoteEditDialog> {
  late final TextEditingController _app;
  late final TextEditingController _note;

  @override
  void initState() {
    super.initState();
    _app = TextEditingController(text: widget.existing?.app ?? '');
    _note = TextEditingController(text: widget.existing?.note ?? '');
  }

  @override
  void dispose() {
    _app.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final app = _app.text.trim();
    final note = _note.text.trim();
    if (app.isEmpty || note.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pop(AppNote(app: app, note: note));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return AlertDialog(
      icon: const Icon(Icons.note_alt_outlined),
      title: Text(widget.existing == null ? s.addNote : s.editNote),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _app,
              maxLength: AppNote.maxAppChars,
              decoration: InputDecoration(
                labelText: s.noteAppLabel,
                hintText: 'Chrome',
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              maxLength: AppNote.maxNoteChars,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: s.noteTextLabel,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              s.pick(
                'Guidance only. This note can never disable a safety '
                    'confirmation.',
                'လမ်းညွှန်ပဲ ဖြစ်ပါတယ်။ ဒီမှတ်စုက လုံခြုံရေး '
                    'အတည်ပြုချက်ကို ဘယ်တော့မှ မပိတ်နိုင်ပါ။',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.cancel),
        ),
        FilledButton(onPressed: _save, child: Text(s.pick('Save', 'သိမ်းပါ'))),
      ],
    );
  }
}
