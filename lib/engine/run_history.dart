import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Run history (v0.8.0): the last [RunHistoryEntry.maxEntries] runs,
/// kept only when the user opts in ("Save run history", default
/// OFF).
///
/// Privacy by construction: an entry holds only the request text,
/// the mode label, a short result summary, the timestamp and the
/// step count. It never holds a screen image, an API key, or any
/// provider settings — those are never passed in. Request and
/// summary text pass through [RunHistoryEntry.redact] first, so
/// password-ish values ("my password is …", "api_key=…", bearer
/// tokens, `sk-…` keys) are replaced with `[redacted]` before
/// anything is stored or exported. Entries live in the same OS
/// secure storage as the settings, on this device only.
class RunHistoryEntry {
  const RunHistoryEntry({
    required this.request,
    required this.modeLabel,
    required this.resultSummary,
    required this.timestamp,
    required this.stepsCount,
  });

  /// Builds an entry from one finished run, redacting and capping
  /// the text. This is the only way the app creates entries.
  factory RunHistoryEntry.fromRun({
    required String request,
    required String modeLabel,
    required String resultSummary,
    required int stepsCount,
    DateTime? timestamp,
  }) => RunHistoryEntry(
    request: _cap(redact(request.trim())),
    modeLabel: modeLabel,
    resultSummary: _cap(redact(resultSummary.trim())),
    timestamp: timestamp ?? DateTime.now(),
    stepsCount: stepsCount < 0 ? 0 : stepsCount,
  );

  final String request;

  /// Display label of the mode the run used, e.g. 'Dry-run'.
  final String modeLabel;
  final String resultSummary;
  final DateTime timestamp;
  final int stepsCount;

  static const maxEntries = 20;
  static const maxTextChars = 500;

  static String _cap(String text) => text.length <= maxTextChars
      ? text
      : '${text.substring(0, maxTextChars)}…';

  /// Replaces password-ish values with `[redacted]`. Deliberately
  /// eager: redacting a harmless word after "password" is fine,
  /// storing a real secret is not.
  static String redact(String text) {
    var out = text;
    // Bearer tokens and well-known key shapes first, wherever they
    // appear, so a label pattern below cannot eat the word "Bearer"
    // and leave the token itself behind.
    out = out.replaceAll(
      RegExp(r'bearer\s+\S+', caseSensitive: false),
      'Bearer [redacted]',
    );
    out = out.replaceAll(
      RegExp(r'\b(sk|ghp|gho|github_pat|xox[baprs])[-_][A-Za-z0-9_-]{8,}\b'),
      '[redacted]',
    );
    out = out.replaceAll(RegExp(r'\bAKIA[A-Z0-9]{16}\b'), '[redacted]');
    // "password is hunter2", "password: hunter2", "api_key=abc",
    // "စကားဝှက် hunter2", "pin 1234", …
    out = out.replaceAllMapped(
      RegExp(
        r'(password|passwd|passcode|pwd|pin|api[ _-]?key|secret|token|authorization|စကားဝှက်)'
        r'(\s*(?:is|:|=))?\s+\S+',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}: [redacted]',
    );
    // "password=hunter2" with no space before the value.
    out = out.replaceAllMapped(
      RegExp(
        r'(password|passwd|passcode|pwd|pin|api[ _-]?key|secret|token|authorization)\s*[:=]\s*\S+',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}: [redacted]',
    );
    return out;
  }

  /// `2027-01-01 06:36` in local time, no locale package needed.
  String get timestampLabel {
    String two(int v) => v.toString().padLeft(2, '0');
    final t = timestamp.toLocal();
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}';
  }

  Map<String, Object?> toJson() => {
    'request': request,
    'mode': modeLabel,
    'summary': resultSummary,
    'timestamp': timestamp.toIso8601String(),
    'steps': stepsCount,
  };

  /// Tolerant decode: a malformed entry is skipped, never a crash.
  /// Text is re-redacted and re-capped, so even tampered storage
  /// cannot smuggle a secret back into the UI or an export.
  static RunHistoryEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final request = raw['request'];
    final mode = raw['mode'];
    final summary = raw['summary'];
    final stamp = raw['timestamp'];
    final steps = raw['steps'];
    if (request is! String || mode is! String || summary is! String) {
      return null;
    }
    final parsedStamp = stamp is String ? DateTime.tryParse(stamp) : null;
    if (parsedStamp == null) return null;
    return RunHistoryEntry(
      request: _cap(redact(request)),
      modeLabel: mode,
      resultSummary: _cap(redact(summary)),
      timestamp: parsedStamp,
      stepsCount: steps is int && steps >= 0 ? steps : 0,
    );
  }

  /// Newest first, capped at [maxEntries].
  static List<RunHistoryEntry> addTo(
    List<RunHistoryEntry> entries,
    RunHistoryEntry entry,
  ) => [entry, ...entries].take(maxEntries).toList();

  static String encodeList(List<RunHistoryEntry> entries) =>
      jsonEncode([for (final e in entries.take(maxEntries)) e.toJson()]);

  static List<RunHistoryEntry> decodeList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const [];
    }
    if (decoded is! List) return const [];
    return [
      for (final item in decoded)
        if (RunHistoryEntry.fromJson(item) case final entry?) entry,
    ].take(maxEntries).toList();
  }

  /// Plain-text export for the clipboard (already redacted).
  static String exportText(
    List<RunHistoryEntry> entries, {
    required bool burmese,
  }) {
    final header = burmese
        ? 'Mm Freefall run မှတ်တမ်း (နောက်ဆုံး ${entries.length} ခု)'
        : 'Mm Freefall run history (last ${entries.length})';
    final lines = <String>[header, ''];
    for (final e in entries) {
      lines.add(
        '[${e.timestampLabel}] ${e.modeLabel} · '
        '${e.stepsCount} ${burmese ? 'အဆင့်' : 'steps'}',
      );
      lines.add('${burmese ? 'တောင်းဆိုချက်' : 'Request'}: ${e.request}');
      lines.add('${burmese ? 'ရလဒ်' : 'Result'}: ${e.resultSummary}');
      lines.add('');
    }
    return lines.join('\n').trimRight();
  }
}

class RunHistoryStoreException implements Exception {
  RunHistoryStoreException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Persistence abstraction so the UI and tests never depend directly
/// on the secure-storage plugin.
abstract class RunHistoryStore {
  Future<List<RunHistoryEntry>> load();
  Future<void> save(List<RunHistoryEntry> entries);
  Future<void> clear();
}

/// OS secure storage (same store as settings): Android Keystore,
/// macOS/iOS Keychain, Windows DPAPI, Linux libsecret.
class SecureRunHistoryStore implements RunHistoryStore {
  SecureRunHistoryStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const storageKey = 'run_history_v1';

  @override
  Future<List<RunHistoryEntry>> load() async {
    try {
      return RunHistoryEntry.decodeList(await _storage.read(key: storageKey));
    } catch (e) {
      throw RunHistoryStoreException(
        'Saved run history could not be read from secure storage. '
        'Nothing was changed.',
      );
    }
  }

  @override
  Future<void> save(List<RunHistoryEntry> entries) async {
    try {
      await _storage.write(
        key: storageKey,
        value: RunHistoryEntry.encodeList(entries),
      );
    } catch (e) {
      throw RunHistoryStoreException(
        'Run history could not be saved to secure storage, so it is '
        'kept in memory only for this session.',
      );
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _storage.delete(key: storageKey);
    } catch (e) {
      throw RunHistoryStoreException(
        'Run history could not be removed from secure storage.',
      );
    }
  }
}

/// In-memory store: fallback when secure storage is unavailable,
/// and the fake in tests.
class MemoryRunHistoryStore implements RunHistoryStore {
  List<RunHistoryEntry> _entries = const [];

  @override
  Future<List<RunHistoryEntry>> load() async => List.of(_entries);

  @override
  Future<void> save(List<RunHistoryEntry> entries) async =>
      _entries = List.of(entries);

  @override
  Future<void> clear() async => _entries = const [];
}
