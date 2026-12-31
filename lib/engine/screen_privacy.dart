import 'dart:convert';

import '../models/action.dart';

/// Private mode + per-app screen exclusion (v0.6.0).
///
/// These are screen-privacy rules only. They never block instant
/// commands or Demo plans (those never capture/send a screen anyway),
/// and they never block the planned action itself — an excluded app
/// may still be opened; its screen is simply never attached to a
/// planner request for that turn.
///
/// Matching is deliberately fail-safe (privacy over convenience): a
/// request that merely mentions an excluded app name counts as a
/// match, even if the mention was incidental. The log says plainly
/// when this happens so the user can rename/remove the entry.
class ScreenPrivacy {
  const ScreenPrivacy();

  static const maxExcludedApps = 50;
  static const maxAppNameChars = 60;

  /// Normalises an app name / request fragment for comparison:
  /// lower-case, collapsed whitespace, trimmed punctuation at the
  /// edges. Burmese text is left as-is apart from whitespace.
  static String normalize(String text) {
    var out = text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    out = out.replaceAll(
      RegExp(r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$', unicode: true),
      '',
    );
    return out.trim();
  }

  /// Cleans a user-entered exclusion list: trims, drops empties and
  /// over-long names, de-duplicates case-insensitively (keeping the
  /// first spelling), caps the list length.
  static List<String> sanitizeList(Iterable<String> apps) {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in apps) {
      final app = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (app.isEmpty || app.length > maxAppNameChars) continue;
      if (!seen.add(normalize(app))) continue;
      out.add(app);
      if (out.length >= maxExcludedApps) break;
    }
    return List.unmodifiable(out);
  }

  /// True when [request] mentions [excludedApp]. Substring match on
  /// the normalised text, so "open my bank app" matches "Bank" and
  /// "open com.android.chrome" matches "Chrome". This can over-block
  /// (e.g. "banking news" for "Bank"); that is the safe direction
  /// for a privacy list and the log names the entry that matched.
  static bool requestMatches(String excludedApp, String request) {
    final app = normalize(excludedApp);
    if (app.isEmpty) return false;
    return normalize(request).contains(app);
  }

  /// True when an open-app [target] is the excluded app: equal, or
  /// either side contains the other ("Chrome" vs "Google Chrome",
  /// "Chrome" vs "com.android.chrome").
  static bool openTargetMatches(String excludedApp, String target) {
    final app = normalize(excludedApp);
    final open = normalize(target);
    if (app.isEmpty || open.isEmpty) return false;
    return open == app || open.contains(app) || app.contains(open);
  }

  /// The first excluded app that matches this turn — by request text
  /// or by an `open_app` step in [actions] — or null. [actions] is
  /// what is known before planning (instant/pack steps) or, in the
  /// two-pass check, a text-only first plan.
  static String? matchingExcludedApp(
    List<String> excludedApps, {
    String request = '',
    List<AgentAction> actions = const [],
  }) {
    for (final app in excludedApps) {
      if (requestMatches(app, request)) return app;
      for (final action in actions) {
        if (action.kind == ActionKind.openApp &&
            openTargetMatches(app, action.app ?? '')) {
          return app;
        }
      }
    }
    return null;
  }

  /// Persistence: one JSON string in the secure settings store.
  static String encodeList(List<String> apps) => jsonEncode(sanitizeList(apps));

  /// Tolerant decode: anything unreadable becomes an empty list.
  static List<String> decodeList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return sanitizeList([
        for (final item in decoded)
          if (item is String) item,
      ]);
    } on FormatException {
      return const [];
    }
  }
}
