/// First-run checklist progress (v1.3.0).
///
/// Pure derivation from facts the app already knows, plus three
/// persisted "I did this" flags (demo tried, voice test heard,
/// provider setup finished — see SettingsStore). Nothing here
/// grants a permission or runs anything: a step is only ever
/// marked done by the real state (accessibility actually on,
/// overlay actually granted, a routine actually saved) or by the
/// user actually doing the thing (demo run, voice test heard).
///
/// Steps that cannot apply on this platform (accessibility /
/// overlay off Android, voice with no voice route) are left out
/// of the denominator entirely instead of sitting forever
/// unchecked. Accessibility and overlay are optional — Dry-run
/// and Guide need neither — but they still count toward the
/// progress the user sees, labelled optional in the UI.
enum FirstRunStep { tryDemo, provider, accessibility, voice, overlay, routine }

class FirstRunChecklistItem {
  const FirstRunChecklistItem({
    required this.step,
    required this.done,
    this.optional = false,
  });

  final FirstRunStep step;
  final bool done;

  /// Not needed for Dry-run/Guide (accessibility, overlay).
  final bool optional;
}

class FirstRunChecklist {
  const FirstRunChecklist(this.items);

  final List<FirstRunChecklistItem> items;

  int get total => items.length;
  int get completed => items.where((item) => item.done).length;

  /// 0..1 for the progress bar. An empty checklist (cannot happen
  /// with the current steps) reads as complete, not 0/0.
  double get fraction => total == 0 ? 1 : completed / total;

  bool get isComplete => completed == total;

  /// First unfinished step, in checklist order, or null when done.
  FirstRunStep? get nextStep {
    for (final item in items) {
      if (!item.done) return item.step;
    }
    return null;
  }

  bool isDone(FirstRunStep step) =>
      items.any((item) => item.step == step && item.done);

  /// Builds the checklist for this platform/state.
  ///
  /// [providerReady] covers Demo chosen in the wizard, a saved
  /// provider from an earlier launch, or the demo having been
  /// tried (Demo is the preselected provider, so trying it is
  /// choosing it for the first run).
  static FirstRunChecklist build({
    required bool demoTried,
    required bool providerReady,
    required bool isAndroid,
    required bool accessibilityEnabled,
    required bool voiceSupported,
    required bool voiceTestHeard,
    required bool overlayGranted,
    required bool hasRoutine,
  }) => FirstRunChecklist([
    FirstRunChecklistItem(step: FirstRunStep.tryDemo, done: demoTried),
    FirstRunChecklistItem(
      step: FirstRunStep.provider,
      done: providerReady || demoTried,
    ),
    if (isAndroid)
      FirstRunChecklistItem(
        step: FirstRunStep.accessibility,
        done: accessibilityEnabled,
        optional: true,
      ),
    if (voiceSupported)
      FirstRunChecklistItem(step: FirstRunStep.voice, done: voiceTestHeard),
    if (isAndroid)
      FirstRunChecklistItem(
        step: FirstRunStep.overlay,
        done: overlayGranted,
        optional: true,
      ),
    FirstRunChecklistItem(step: FirstRunStep.routine, done: hasRoutine),
  ]);
}
