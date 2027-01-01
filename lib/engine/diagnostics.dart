import '../models/action.dart';
import 'run_history.dart';

/// Diagnostics export (v1.0.0): one copyable plain-text report for
/// bug reports — app version, platform, mode, provider (never the
/// key), brain/accessibility status, voice recognizer status
/// (v1.0.1: available/component, system-dialog component, mic
/// permission), last error, and the tail of the step log,
/// redacted.
///
/// Privacy by construction, same rule as run history: the API key
/// is never passed in as a value to print — only whether one is set
/// — and every free-text line still passes through
/// [RunHistoryEntry.redact]. As a second line, the exact key string
/// (when the caller provides it for scrubbing) is removed wherever
/// it appears, and any query string / userinfo in the base URL is
/// stripped, because people do paste keys into URLs. No screen
/// image, no request history beyond the visible log tail.
class DiagnosticsReport {
  const DiagnosticsReport._();

  /// Log lines kept in the export (the newest ones).
  static const maxLogLines = 20;

  /// Per-line cap so one huge detail cannot bloat the report.
  static const maxLineChars = 300;

  static String _cap(String text) => text.length <= maxLineChars
      ? text
      : '${text.substring(0, maxLineChars)}…';

  /// Redacts one free-text value: exact secret first, then the
  /// shared password/key-shape redaction, then cap.
  static String scrub(String text, {String secret = ''}) {
    var out = text;
    final key = secret.trim();
    if (key.isNotEmpty) out = out.replaceAll(key, '[redacted]');
    return _cap(RunHistoryEntry.redact(out));
  }

  /// Base URL safe to print: scheme/host/port/path only. Userinfo
  /// and query (where pasted keys hide) are dropped.
  static String safeBaseUrl(String baseUrl) {
    final trimmed = baseUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) {
      return scrub(trimmed);
    }
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port${uri.path}';
  }

  /// Builds the report. [logTail] is newest-first (the home
  /// screen's log order); the export prints oldest-first so it
  /// reads top to bottom. [brainStatus] / [accessibilityStatus]
  /// are plain status lines for the platform that has them; pass
  /// null where not applicable and the line is omitted rather than
  /// faked.
  static String build({
    required String appVersion,
    required String platformLabel,
    required AgentMode mode,
    required ProviderSettings provider,
    required bool sendScreenToModel,
    required bool privateMode,
    String? brainStatus,
    String? accessibilityStatus,
    String? voiceStatus,
    String? lastError,
    List<StepLogEntry> logTail = const [],
    DateTime? generatedAt,
  }) {
    final secret = provider.apiKey;
    final at = (generatedAt ?? DateTime.now()).toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    final lines = <String>[
      'Mm Freefall diagnostics',
      'Generated: ${at.year}-${two(at.month)}-${two(at.day)} '
          '${two(at.hour)}:${two(at.minute)}',
      'App version: $appVersion',
      'Platform: $platformLabel',
      'Mode: ${mode.label}',
      'Provider: ${provider.kind.label}',
      if (provider.kind != ProviderKind.demo) ...[
        'Provider base URL: ${safeBaseUrl(provider.baseUrl)}',
        'Provider model: ${scrub(provider.model.trim(), secret: secret)}',
        'API key: ${secret.trim().isEmpty ? 'not set' : 'set (not shown)'}',
      ],
      'Send screen to model: ${sendScreenToModel ? 'ON' : 'OFF'}',
      'Private mode: ${privateMode ? 'ON' : 'OFF'}',
      if (brainStatus != null)
        'Desktop brain: ${scrub(brainStatus, secret: secret)}',
      if (accessibilityStatus != null)
        'Android accessibility service: '
            '${scrub(accessibilityStatus, secret: secret)}',
      if (voiceStatus != null) 'Voice: ${scrub(voiceStatus, secret: secret)}',
      'Last error: '
          '${lastError == null || lastError.trim().isEmpty ? 'none recorded' : scrub(lastError.trim(), secret: secret)}',
      '',
      'Step log (last ${logTail.length > maxLogLines ? maxLogLines : logTail.length}, oldest first, redacted):',
    ];
    if (logTail.isEmpty) {
      lines.add('(log is empty)');
    } else {
      for (final entry in logTail.take(maxLogLines).toList().reversed) {
        lines.add(
          scrub(
            '${entry.timeLabel} [${entry.status.name}] '
            '${entry.action.label} — ${entry.detail}',
            secret: secret,
          ),
        );
      }
    }
    lines.addAll(const [
      '',
      'Not included: API key, screen images, saved run history.',
    ]);
    return lines.join('\n');
  }

  /// The newest failed/refused log detail, for "Last error".
  /// [log] is newest-first. Null when nothing failed.
  static String? lastErrorFromLog(List<StepLogEntry> log) {
    for (final entry in log) {
      if (entry.status == StepStatus.failed ||
          entry.status == StepStatus.refused) {
        return '${entry.action.label} — ${entry.detail}';
      }
    }
    return null;
  }
}
