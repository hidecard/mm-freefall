import 'package:flutter/material.dart';

import '../engine/accessibility_status.dart';
import '../models/strings.dart';

/// Android accessibility onboarding card (v1.0.0): live status
/// from Settings.Secure, the step guide (EN/MM), a button that
/// opens Android's Accessibility settings, and a re-check button.
/// When the service is off it says plainly that Drive/Background
/// will not work until it is on. Shared by the home screen and
/// Provider settings; only shown on Android.
///
/// The card never enables anything itself — Android reserves that
/// switch for the user, and the guide says so.
class AccessibilityCard extends StatefulWidget {
  const AccessibilityCard({
    super.key,
    required this.strings,
    this.checker,
    this.initialStatus,
    this.onStatus,
  });

  final AppStrings strings;

  /// Injectable for tests; defaults to the real channel checker.
  final AccessibilityChecker? checker;

  /// Status the parent already knows (home checks on start and on
  /// resume); null means check on first build.
  final AccessibilityStatus? initialStatus;

  /// Notified whenever a fresh status arrives.
  final void Function(AccessibilityStatus status)? onStatus;

  @override
  State<AccessibilityCard> createState() => _AccessibilityCardState();
}

class _AccessibilityCardState extends State<AccessibilityCard> {
  AccessibilityStatus _status = const AccessibilityStatus.unknown();
  bool _checking = false;
  bool _openFailed = false;

  AccessibilityChecker get _checker => widget.checker ?? AccessibilityChecker();

  @override
  void initState() {
    super.initState();
    final initial = widget.initialStatus;
    if (initial != null && initial.state != AccessibilityState.unknown) {
      _status = initial;
    } else {
      // First build: ask Android. Post-frame so setState in the
      // check never runs during build.
      WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    }
  }

  @override
  void didUpdateWidget(AccessibilityCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Parent re-checked (e.g. app resumed after Settings): follow
    // its fresher status instead of the card's older one.
    final initial = widget.initialStatus;
    if (initial != null &&
        initial.state != AccessibilityState.unknown &&
        initial != oldWidget.initialStatus) {
      _status = initial;
    }
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    final status = await _checker.check();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _status = status;
    });
    widget.onStatus?.call(status);
  }

  Future<void> _openSettings() async {
    final opened = await _checker.openSettings();
    if (!mounted) return;
    setState(() => _openFailed = !opened);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    final scheme = Theme.of(context).colorScheme;
    final (icon, color, message) = switch (_status.state) {
      AccessibilityState.unknown => (
        Icons.hourglass_top_outlined,
        scheme.primary,
        s.accessibilityChecking,
      ),
      AccessibilityState.enabled when _status.enabledButNotBound => (
        Icons.warning_amber_outlined,
        scheme.tertiary,
        s.accessibilityOnNotBound,
      ),
      AccessibilityState.enabled => (
        Icons.check_circle_outline,
        Colors.green,
        s.accessibilityOn,
      ),
      AccessibilityState.disabled => (
        Icons.error_outline,
        scheme.error,
        s.accessibilityOff,
      ),
      AccessibilityState.unavailable => (
        Icons.help_outline,
        scheme.tertiary,
        s.accessibilityUnknown,
      ),
    };
    final showSteps =
        _status.state != AccessibilityState.enabled ||
        _status.enabledButNotBound;
    return Card(
      key: const ValueKey('accessibility-card'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.accessibility_new_outlined, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.accessibilityTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (_checking)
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
            if (showSteps) ...[
              const SizedBox(height: 8),
              Text(
                s.accessibilitySteps,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ],
            if (_openFailed) ...[
              const SizedBox(height: 8),
              Text(
                s.accessibilityOpenFailed,
                style: TextStyle(color: scheme.error),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const ValueKey('open-accessibility-settings'),
                  onPressed: _openSettings,
                  icon: const Icon(Icons.settings_outlined),
                  label: Text(s.openAccessibilitySettings),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('recheck-accessibility'),
                  onPressed: _checking ? null : _check,
                  icon: const Icon(Icons.refresh_outlined),
                  label: Text(s.checkAgain),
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
}
