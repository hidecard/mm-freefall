import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/run_history.dart';
import '../models/strings.dart';

/// Run history (v0.8.0): the last 20 saved runs as cards, with
/// copy-to-clipboard export and a clear button. Saving itself is
/// opt-in (default OFF, in Provider settings); this screen only
/// shows, exports and clears what was already saved. Entries never
/// contain a screen image or an API key, and password-like values
/// were redacted before saving.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.strings,
    required this.entries,
    required this.savingEnabled,
    required this.onClear,
  });

  final AppStrings strings;
  final List<RunHistoryEntry> entries;

  /// Whether "Save run history" is currently on, so the screen can
  /// say plainly when new runs are not being added.
  final bool savingEnabled;

  /// Removes every saved entry from secure storage.
  final Future<void> Function() onClear;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  late List<RunHistoryEntry> _entries;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _entries = List.of(widget.entries);
  }

  Future<void> _export() async {
    final s = widget.strings;
    await Clipboard.setData(
      ClipboardData(
        text: RunHistoryEntry.exportText(_entries, burmese: s.burmese),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(s.historyCopied)));
  }

  Future<void> _confirmClear() async {
    final s = widget.strings;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.delete_sweep_outlined),
        title: Text(s.clearHistoryTitle),
        content: Text(s.clearHistoryBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(s.clearHistory),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _clearing = true);
    await widget.onClear();
    if (!mounted) return;
    setState(() {
      _entries = const [];
      _clearing = false;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(s.historyCleared)));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.runHistory)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.lock_outline),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    s.historyPrivacyNote,
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
            if (!widget.savingEnabled) ...[
              const SizedBox(height: 8),
              Text(s.historySavingOff, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 16),
            if (_entries.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(s.historyEmpty),
                ),
              )
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _clearing ? null : _export,
                    icon: const Icon(Icons.copy_outlined),
                    label: Text(s.exportHistory),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _clearing ? null : _confirmClear,
                    icon: const Icon(Icons.delete_sweep_outlined),
                    label: Text(s.clearHistory),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              for (final entry in _entries)
                Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Chip(
                              avatar: const Icon(
                                Icons.play_circle_outline,
                                size: 18,
                              ),
                              label: Text(entry.modeLabel),
                            ),
                            Text(
                              entry.timestampLabel,
                              style: theme.textTheme.bodySmall,
                            ),
                            Text(
                              s.historySteps(entry.stepsCount),
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(entry.request, style: theme.textTheme.titleSmall),
                        const SizedBox(height: 4),
                        Text(
                          entry.resultSummary,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
