import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'platform_capabilities.dart';

/// Desktop Go brain status + optional launch (v0.8.0; Zepa bridge
/// status in the card since v0.9.0).
///
/// On desktop, screen attach, Background/Drive execution and
/// Windows/Linux voice transcription all go through the local Go
/// brain at `http://127.0.0.1:8765`. When it is not running those
/// features fail one by one, which reads as "the brain doesn't
/// work". So the home screen now checks `GET /health` on start (and
/// on demand) and says plainly which of these it is:
///
/// - [BrainHealthStatus.ok]: the brain answered
///   `{"ok": true, "service": "mm-freefall-brain", "version": …}`.
/// - [BrainHealthStatus.notRunning]: connection refused — nothing
///   is listening. Start instructions + a copyable command follow.
/// - [BrainHealthStatus.wrongResponse]: something answered on the
///   port, but it is not a healthy Mm Freefall brain (wrong HTTP
///   status, unreadable body, `ok` not true, another service).
///   Launching another brain would not help, so none is launched.
/// - [BrainHealthStatus.timeout]: something accepted the
///   connection but did not answer in time.
///
/// Launching: when a `mm-freefall-brain` binary sits beside the app
/// executable (or in a `brain/` folder beside it, or in the macOS
/// app bundle's Resources), the app can start it with `serve` —
/// only when the user taps Start, or when the "Start brain
/// automatically" toggle is on (default OFF). A brain this app
/// started is stopped when the app closes or the toggle is turned
/// off; a brain the user started themselves is never touched.
enum BrainHealthStatus { checking, ok, notRunning, wrongResponse, timeout }

class BrainHealth {
  const BrainHealth(
    this.status, {
    this.version,
    this.detail,
    this.zepaBridgeStatus,
    this.zepaBridgeSource,
  });

  final BrainHealthStatus status;

  /// Brain version from `/health`, when it reported one.
  final String? version;

  /// Zepa policy bridge status from `/health` (v0.9.0):
  /// `ready` | `misconfigured` | `disabled`, or null when an
  /// older brain did not report it (unknown, never guessed).
  final String? zepaBridgeStatus;

  /// Where the bridge pair came from: `bundled` (auto-detected
  /// beside the brain, the desktop-package default) | `env`
  /// (explicit MM_FREEFALL_ZEPA_BIN/PACK) | `off`.
  final String? zepaBridgeSource;

  /// Plain technical detail for wrong-response/timeout, e.g.
  /// `HTTP 404` or the body's own error text (shortened).
  final String? detail;

  bool get isOk => status == BrainHealthStatus.ok;
}

/// One HTTP GET, injectable so tests never touch the network.
/// Returns (statusCode, body).
typedef BrainFetchFn = Future<(int, String)> Function(Uri uri);

class BrainStatusChecker {
  BrainStatusChecker({
    this.baseUrl = 'http://127.0.0.1:8765',
    BrainFetchFn? fetch,
    this.timeout = const Duration(seconds: 2),
  }) : _fetch = fetch ?? _httpGet;

  final String baseUrl;
  final BrainFetchFn _fetch;
  final Duration timeout;

  Uri get healthUri => Uri.parse('$baseUrl/health');

  static Future<(int, String)> _httpGet(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final request = await client.getUrl(uri);
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      return (response.statusCode, body);
    } finally {
      client.close(force: true);
    }
  }

  /// Parses one `/health` reply. Anything that is not the brain's
  /// own healthy shape is [BrainHealthStatus.wrongResponse] — a
  /// different program on port 8765 must never read as "brain OK".
  static BrainHealth parseHealth(int statusCode, String body) {
    if (statusCode < 200 || statusCode >= 300) {
      return BrainHealth(
        BrainHealthStatus.wrongResponse,
        detail: 'HTTP $statusCode',
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return const BrainHealth(
        BrainHealthStatus.wrongResponse,
        detail: 'reply was not JSON',
      );
    }
    if (decoded is! Map) {
      return const BrainHealth(
        BrainHealthStatus.wrongResponse,
        detail: 'reply was not a health object',
      );
    }
    if (decoded['ok'] != true) {
      final error = decoded['error'];
      return BrainHealth(
        BrainHealthStatus.wrongResponse,
        detail: error is String && error.trim().isNotEmpty
            ? _shorten(error)
            : 'ok was not true',
      );
    }
    final service = decoded['service'];
    if (service != null && service != 'mm-freefall-brain') {
      return BrainHealth(
        BrainHealthStatus.wrongResponse,
        detail: 'service was "$service"',
      );
    }
    final version = decoded['version'];
    final map = decoded;
    String? field(String key) {
      final value = map[key];
      return value is String && value.trim().isNotEmpty ? value.trim() : null;
    }

    return BrainHealth(
      BrainHealthStatus.ok,
      version: version is String && version.trim().isNotEmpty
          ? version.trim()
          : null,
      zepaBridgeStatus: field('zepa_bridge_status'),
      zepaBridgeSource: field('zepa_bridge_source'),
    );
  }

  static String _shorten(String text) {
    final oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return oneLine.length <= 120 ? oneLine : '${oneLine.substring(0, 120)}…';
  }

  Future<BrainHealth> check() async {
    try {
      final (statusCode, body) = await _fetch(healthUri).timeout(timeout);
      return parseHealth(statusCode, body);
    } on TimeoutException {
      return const BrainHealth(BrainHealthStatus.timeout);
    } on SocketException {
      // Connection refused / unreachable on loopback: not running.
      return const BrainHealth(BrainHealthStatus.notRunning);
    } on HttpException catch (e) {
      return BrainHealth(
        BrainHealthStatus.wrongResponse,
        detail: _shorten(e.message),
      );
    }
  }

  /// The copyable command that starts the brain by hand, per OS.
  /// Run it in a terminal in the folder holding the brain binary,
  /// and leave that terminal open while using the app.
  static String startCommand(AppPlatform platform) =>
      platform == AppPlatform.windows
      ? 'mm-freefall-brain.exe serve'
      : './mm-freefall-brain serve';

  /// Brain binary file name per OS.
  static String binaryName(AppPlatform platform) =>
      platform == AppPlatform.windows
      ? 'mm-freefall-brain.exe'
      : 'mm-freefall-brain';
}

/// One running brain process this app started.
abstract class BrainProcessHandle {
  Future<int> get exitCode;
  Stream<String> get stderrText;
  Stream<String> get stdoutText;
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]);
}

class _RealBrainProcess implements BrainProcessHandle {
  _RealBrainProcess(this._process);
  final Process _process;
  @override
  Future<int> get exitCode => _process.exitCode;
  @override
  Stream<String> get stderrText =>
      _process.stderr.transform(const Utf8Decoder(allowMalformed: true));
  @override
  Stream<String> get stdoutText =>
      _process.stdout.transform(const Utf8Decoder(allowMalformed: true));
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) =>
      _process.kill(signal);
}

typedef BrainProcessStarter =
    Future<BrainProcessHandle> Function(
      String executable,
      List<String> args, {
      String? workingDirectory,
    });

Future<BrainProcessHandle> _startBrainProcess(
  String executable,
  List<String> args, {
  String? workingDirectory,
}) async => _RealBrainProcess(
  await Process.start(executable, args, workingDirectory: workingDirectory),
);

enum BrainLaunchOutcome { launched, alreadyLaunched, notFound, failed }

class BrainLaunchResult {
  const BrainLaunchResult(this.outcome, {this.path, this.detail});
  final BrainLaunchOutcome outcome;

  /// The bundled binary that was (or would be) started.
  final String? path;

  /// Plain failure detail (exit code / stderr snippet).
  final String? detail;

  bool get ok =>
      outcome == BrainLaunchOutcome.launched ||
      outcome == BrainLaunchOutcome.alreadyLaunched;
}

/// Finds and (only when asked) launches a brain binary bundled
/// beside the app. Never downloads anything, never starts a binary
/// from anywhere else, and only ever stops a process it started.
class BrainLauncher {
  BrainLauncher({
    PlatformCapabilities? capabilities,
    BrainProcessStarter? starter,
    String? executableDir,
    bool Function(String path)? fileExists,
    this.startGrace = const Duration(milliseconds: 400),
  }) : capabilities = capabilities ?? PlatformCapabilities.current(),
       _starter = starter ?? _startBrainProcess,
       _executableDir =
           executableDir ?? File(Platform.resolvedExecutable).parent.path,
       _fileExists = fileExists ?? ((path) => File(path).existsSync());

  final PlatformCapabilities capabilities;
  final BrainProcessStarter _starter;
  final String _executableDir;
  final bool Function(String path) _fileExists;

  /// A brain that exits inside this window (port taken, bad binary)
  /// counts as a failed launch, with its stderr shown plainly.
  final Duration startGrace;

  BrainProcessHandle? _process;
  String? _launchedPath;
  final _stderr = StringBuffer();
  final _subscriptions = <StreamSubscription<String>>[];

  /// True only for a brain this app started and has not stopped.
  bool get launchedByUs => _process != null;
  String? get launchedPath => _launchedPath;

  /// Where a bundled brain may live, in order. Desktop only.
  List<String> get candidatePaths {
    final name = BrainStatusChecker.binaryName(capabilities.platform);
    final sep = Platform.pathSeparator;
    return [
      '$_executableDir$sep$name',
      '$_executableDir${sep}brain$sep$name',
      if (capabilities.platform == AppPlatform.macos)
        '$_executableDir$sep..${sep}Resources$sep$name',
    ];
  }

  /// The bundled brain binary beside the app, or null when the
  /// release did not ship one there.
  String? findBundled() {
    if (!capabilities.screenViaBrain) return null;
    for (final path in candidatePaths) {
      if (_fileExists(path)) return path;
    }
    return null;
  }

  Future<BrainLaunchResult> startIfBundled() async {
    if (_process != null) {
      return BrainLaunchResult(
        BrainLaunchOutcome.alreadyLaunched,
        path: _launchedPath,
      );
    }
    final path = findBundled();
    if (path == null) {
      return const BrainLaunchResult(BrainLaunchOutcome.notFound);
    }
    final BrainProcessHandle process;
    try {
      process = await _starter(path, const [
        'serve',
      ], workingDirectory: File(path).parent.path);
    } on ProcessException catch (e) {
      return BrainLaunchResult(
        BrainLaunchOutcome.failed,
        path: path,
        detail: e.message,
      );
    }
    _stderr.clear();
    // Drain both pipes so a chatty brain never blocks on a full
    // pipe buffer; keep only a short stderr tail for failures.
    _subscriptions.add(
      process.stderrText.listen((chunk) {
        _stderr.write(chunk);
        if (_stderr.length > 2000) {
          final tail = _stderr.toString().substring(_stderr.length - 1000);
          _stderr
            ..clear()
            ..write(tail);
        }
      }, onError: (_) {}),
    );
    _subscriptions.add(process.stdoutText.listen((_) {}, onError: (_) {}));
    final earlyExit = await Future.any<int?>([
      process.exitCode,
      Future<int?>.delayed(startGrace, () => null),
    ]);
    if (earlyExit != null) {
      await _clearSubscriptions();
      final detail = BrainStatusChecker._shorten(_stderr.toString());
      return BrainLaunchResult(
        BrainLaunchOutcome.failed,
        path: path,
        detail: detail.isEmpty
            ? 'brain exited at once (exit $earlyExit)'
            : detail,
      );
    }
    _process = process;
    _launchedPath = path;
    // If it dies later, forget it so status/start reflect reality.
    unawaited(
      process.exitCode.then((_) {
        if (identical(_process, process)) {
          _process = null;
          _launchedPath = null;
        }
      }),
    );
    return BrainLaunchResult(BrainLaunchOutcome.launched, path: path);
  }

  /// Stops a brain this app started. A brain the user started
  /// themselves is never touched (we hold no handle to it).
  Future<void> stop() async {
    final process = _process;
    _process = null;
    _launchedPath = null;
    if (process == null) {
      await _clearSubscriptions();
      return;
    }
    // Kill first: cancelling pipe subscriptions must never delay
    // or block stopping the process.
    process.kill(ProcessSignal.sigterm);
    try {
      await process.exitCode.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
    }
    await _clearSubscriptions();
  }

  Future<void> _clearSubscriptions() async {
    // Copy first: a concurrent stop() (toggle off + dispose) must
    // not mutate the list mid-iteration.
    final subs = List.of(_subscriptions);
    _subscriptions.clear();
    for (final sub in subs) {
      await sub.cancel();
    }
  }
}
