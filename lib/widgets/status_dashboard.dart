import 'package:flutter/material.dart';

import '../engine/accessibility_status.dart';
import '../engine/android_companion.dart';
import '../engine/first_run_checklist.dart';
import '../models/strings.dart';

/// Accessibility / voice / overlay status dashboard (v1.3.0):
/// the three permission-ish states that decide what can work,
/// in one card, with the first-run checklist progress on top.
///
/// Honest by construction: off Android, accessibility and
/// overlay say "not on this platform" instead of guessing; a
/// checking/unknown state says so; the voice tile only claims
/// ready when a voice route exists, and only claims tested when
/// a voice test actually heard speech. Buttons only open the
/// system place where the user decides, or start the voice test
/// — nothing here grants anything.
///
/// Layout audit: tiles stack full-width on a phone (<560px) and
/// sit three-across in a wide pane, so labels never squeeze;
/// every action keeps a 48px touch height.
class StatusDashboard extends StatelessWidget {
  const StatusDashboard({
    super.key,
    required this.strings,
    required this.checklist,
    required this.checklistDismissed,
    required this.isAndroid,
    required this.accessibilityStatus,
    required this.accessibilityChecking,
    required this.voiceSupported,
    required this.voiceListening,
    required this.voiceTestHeard,
    required this.voiceDiagnosticsLine,
    required this.overlayState,
    required this.overlayChecking,
    required this.overlayShowing,
    required this.onRefresh,
    required this.onShowChecklist,
    this.onOpenAccessibilitySettings,
    this.onTestVoice,
    this.onOpenOverlaySettings,
  });

  final AppStrings strings;
  final FirstRunChecklist checklist;
  final bool checklistDismissed;
  final bool isAndroid;
  final AccessibilityStatus accessibilityStatus;
  final bool accessibilityChecking;
  final bool voiceSupported;
  final bool voiceListening;
  final bool voiceTestHeard;

  /// Native recognizer/mic line when the platform reports one.
  final String? voiceDiagnosticsLine;
  final OverlayPermissionState overlayState;
  final bool overlayChecking;
  final bool overlayShowing;
  final VoidCallback onRefresh;
  final VoidCallback onShowChecklist;
  final VoidCallback? onOpenAccessibilitySettings;
  final VoidCallback? onTestVoice;
  final VoidCallback? onOpenOverlaySettings;

  @override
  Widget build(BuildContext context) {
    final s = strings;
    final theme = Theme.of(context);
    return Card(
      key: const ValueKey('status-dashboard'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.dashboard_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.statusDashboard,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  key: const ValueKey('status-dashboard-refresh'),
                  tooltip: s.statusRefresh,
                  icon: const Icon(Icons.refresh_outlined),
                  onPressed: onRefresh,
                  style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(s.statusDashboardHint, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            // First-run progress stays visible here even after
            // the welcome card is dismissed, with a way back.
            Row(
              children: [
                const Icon(Icons.checklist_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${s.firstRunTitle}: '
                    '${s.firstRunProgress(checklist.completed, checklist.total)}',
                    key: const ValueKey('status-checklist-progress'),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                if (checklistDismissed)
                  TextButton(
                    key: const ValueKey('status-show-checklist'),
                    onPressed: onShowChecklist,
                    style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                    child: Text(s.firstRunShowChecklist),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              key: const ValueKey('status-checklist-bar'),
              value: checklist.fraction,
              minHeight: 8,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final tiles = [
                  _accessibilityTile(context),
                  _voiceTile(context),
                  _overlayTile(context),
                ];
                if (constraints.maxWidth < 560) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < tiles.length; i++) ...[
                        if (i > 0) const SizedBox(height: 12),
                        tiles[i],
                      ],
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < tiles.length; i++) ...[
                      if (i > 0) const SizedBox(width: 12),
                      Expanded(child: tiles[i]),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(
    BuildContext context, {
    required String keyName,
    required IconData icon,
    required String title,
    required String status,
    required bool ok,
    required String detail,
    String? actionLabel,
    VoidCallback? onAction,
    String? actionKey,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      label: '$title: $status. $detail',
      child: Container(
        key: ValueKey(keyName),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Wrap, not Row: a long status chip (MM "not on this
            // platform") drops below the title in a narrow tile
            // instead of overflowing it.
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: ok ? Colors.green : scheme.onSurfaceVariant,
                ),
                Text(title, style: Theme.of(context).textTheme.titleSmall),
                Chip(label: Text(status), visualDensity: VisualDensity.compact),
              ],
            ),
            const SizedBox(height: 8),
            Text(detail, style: Theme.of(context).textTheme.bodySmall),
            if (actionLabel != null) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                key: actionKey == null ? null : ValueKey(actionKey),
                onPressed: onAction,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                child: Text(actionLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _accessibilityTile(BuildContext context) {
    final s = strings;
    if (!isAndroid) {
      return _tile(
        context,
        keyName: 'status-accessibility',
        icon: Icons.accessibility_new_outlined,
        title: s.accessibilityTitle,
        status: s.statusNotApplicable,
        ok: false,
        detail: s.statusAccessibilityNaDetail,
      );
    }
    final (status, ok, detail) = accessibilityChecking
        ? (s.statusChecking, false, s.accessibilityChecking)
        : switch (accessibilityStatus.state) {
            AccessibilityState.enabled =>
              accessibilityStatus.enabledButNotBound
                  ? (s.statusOn, false, s.statusAccessibilityNotBoundDetail)
                  : (s.statusOn, true, s.statusAccessibilityOnDetail),
            AccessibilityState.disabled => (
              s.statusOff,
              false,
              s.statusAccessibilityOffDetail,
            ),
            _ => (s.statusUnknown, false, s.accessibilityUnknown),
          };
    return _tile(
      context,
      keyName: 'status-accessibility',
      icon: Icons.accessibility_new_outlined,
      title: s.accessibilityTitle,
      status: status,
      ok: ok,
      detail: detail,
      actionLabel: accessibilityStatus.isEnabled
          ? null
          : s.openAccessibilitySettings,
      onAction: onOpenAccessibilitySettings,
      actionKey: 'status-open-accessibility',
    );
  }

  Widget _voiceTile(BuildContext context) {
    final s = strings;
    if (!voiceSupported) {
      return _tile(
        context,
        keyName: 'status-voice',
        icon: Icons.mic_off_outlined,
        title: s.statusVoice,
        status: s.statusNotApplicable,
        ok: false,
        detail: s.statusVoiceNaDetail,
      );
    }
    final detail = [
      voiceListening
          ? s.statusVoiceListeningDetail
          : s.statusVoiceReadyDetail(voiceTestHeard),
      if (voiceDiagnosticsLine != null) voiceDiagnosticsLine!,
    ].join('\n');
    return _tile(
      context,
      keyName: 'status-voice',
      icon: voiceListening ? Icons.mic : Icons.mic_outlined,
      title: s.statusVoice,
      status: voiceListening ? s.listening.split('…').first : s.statusReady,
      ok: voiceTestHeard || voiceListening,
      detail: detail,
      actionLabel: s.testVoice,
      onAction: onTestVoice,
      actionKey: 'status-test-voice',
    );
  }

  Widget _overlayTile(BuildContext context) {
    final s = strings;
    if (!isAndroid) {
      return _tile(
        context,
        keyName: 'status-overlay',
        icon: Icons.picture_in_picture_alt_outlined,
        title: s.statusOverlay,
        status: s.statusNotApplicable,
        ok: false,
        detail: s.statusOverlayNaDetail,
      );
    }
    final granted = overlayState == OverlayPermissionState.granted;
    final (status, detail) = overlayChecking
        ? (s.statusChecking, s.overlayUnknown)
        : switch (overlayState) {
            OverlayPermissionState.granted => (
              s.statusOn,
              s.statusOverlayDetail(granted: true, showing: overlayShowing),
            ),
            OverlayPermissionState.denied => (
              s.statusOff,
              s.statusOverlayDetail(granted: false, showing: false),
            ),
            _ => (s.statusUnknown, s.overlayUnknown),
          };
    return _tile(
      context,
      keyName: 'status-overlay',
      icon: Icons.picture_in_picture_alt_outlined,
      title: s.statusOverlay,
      status: status,
      ok: granted,
      detail: detail,
      actionLabel: granted ? null : s.openOverlaySettings,
      onAction: onOpenOverlaySettings,
      actionKey: 'status-open-overlay',
    );
  }
}
