import 'package:flutter/material.dart';

import '../engine/provider_setup.dart';
import '../models/action.dart';
import '../models/strings.dart';

/// "Test connection" button + plain result + model suggestion
/// chips (v1.0.0), shared by the provider setup wizard and
/// Provider settings.
///
/// [settings] is read at tap time so the test always uses what is
/// currently typed, saved or not. A successful test replaces the
/// built-in suggestions with the provider's own model list.
/// Tapping a chip calls [onPickModel]; the caller owns the model
/// text field. The key is used only as the Authorization header
/// to the typed address and is never shown or logged here.
class ProviderConnectionTest extends StatefulWidget {
  const ProviderConnectionTest({
    super.key,
    required this.strings,
    required this.settings,
    required this.onPickModel,
    this.tester,
    this.onResult,
  });

  final AppStrings strings;

  /// Current (possibly unsaved) provider settings.
  final ProviderSettings Function() settings;

  /// A suggestion chip was tapped.
  final void Function(String model) onPickModel;

  /// Injectable for tests; defaults to the real `/models` test.
  final ProviderConnectionTester? tester;

  /// Notified with every finished test result (wizard gating).
  final void Function(ProviderTestResult result)? onResult;

  @override
  State<ProviderConnectionTest> createState() => _ProviderConnectionTestState();
}

class _ProviderConnectionTestState extends State<ProviderConnectionTest> {
  bool _testing = false;
  ProviderTestResult? _result;
  ProviderSettings? _testedSettings;

  Future<void> _runTest() async {
    if (_testing) return;
    final settings = widget.settings();
    setState(() {
      _testing = true;
      _result = null;
      _testedSettings = settings;
    });
    final result = await (widget.tester ?? ProviderConnectionTester()).test(
      settings,
      burmese: widget.strings.burmese,
    );
    if (!mounted) return;
    setState(() {
      _testing = false;
      _result = result;
    });
    widget.onResult?.call(result);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final scheme = Theme.of(context).colorScheme;
    final current = widget.settings();
    final result = _result;
    // Suggestions: the provider's own list after a successful
    // test, else the built-in starting points for this kind.
    final listedModels =
        (result != null && result.isOk && result.models.isNotEmpty)
        ? result.models
        : const <String>[];
    final suggestions = listedModels.isNotEmpty
        ? listedModels
        : ProviderConnectionTester.suggestedModels(current.kind);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('test-connection'),
          onPressed: _testing ? null : _runTest,
          icon: _testing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.network_check_outlined),
          label: Text(_testing ? s.testingConnection : s.testConnection),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
        ),
        if (result != null && _testedSettings != null) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                result.isOk ? Icons.check_circle_outline : Icons.error_outline,
                size: 20,
                color: result.isOk ? Colors.green : scheme.error,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  result.message(_testedSettings!, burmese: s.burmese),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: result.isOk ? null : scheme.error,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (suggestions.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            listedModels.isNotEmpty
                ? s.providerModelsListed
                : s.modelSuggestions,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final model in suggestions.take(12))
                ActionChip(
                  label: Text(model),
                  onPressed: () => widget.onPickModel(model),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
