import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Update check (v0.7.0): asks GitHub for the latest release of
/// hidecard/mm-freefall and compares its tag with this build's
/// version. That is all it does — it never downloads or installs
/// anything. When a newer release exists the UI shows the release
/// page URL as selectable text with a Copy button (no url_launcher
/// dependency), and the user decides what to do.
///
/// Auto-check on start is a settings toggle, default OFF: with it
/// off, no request is made until the user taps "Check for updates".
class AppVersion {
  const AppVersion(this.major, this.minor, this.patch, {this.prerelease = ''});

  final int major;
  final int minor;
  final int patch;

  /// Dot-separated prerelease identifiers ('beta.1'), '' for a release.
  final String prerelease;

  /// Parses 'v0.7.0', '0.7.0', '0.7.0+7' (build metadata ignored) and
  /// prereleases like '0.8.0-beta.1'. Returns null when unparseable —
  /// an unparseable tag is reported plainly, never guessed at.
  static AppVersion? parse(String raw) {
    var text = raw.trim();
    if (text.startsWith('v') || text.startsWith('V')) {
      text = text.substring(1);
    }
    final plus = text.indexOf('+');
    if (plus >= 0) text = text.substring(0, plus);
    var prerelease = '';
    final dash = text.indexOf('-');
    if (dash >= 0) {
      prerelease = text.substring(dash + 1);
      text = text.substring(0, dash);
      if (prerelease.isEmpty) return null;
    }
    final parts = text.split('.');
    if (parts.length != 3) return null;
    final numbers = <int>[];
    for (final part in parts) {
      // No leading zeros / signs / spaces: a release tag is plain.
      if (!RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(part)) return null;
      numbers.add(int.parse(part));
    }
    for (final id in prerelease.split('.')) {
      if (prerelease.isNotEmpty && !RegExp(r'^[0-9A-Za-z-]+$').hasMatch(id)) {
        return null;
      }
    }
    return AppVersion(
      numbers[0],
      numbers[1],
      numbers[2],
      prerelease: prerelease,
    );
  }

  /// Semver ordering: numeric core first; a release outranks its own
  /// prereleases; prerelease identifiers compare numerically when both
  /// numeric, lexically otherwise, numeric < alphanumeric, and a
  /// shorter list is smaller when it is a prefix of the longer.
  int compareTo(AppVersion other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    if (prerelease.isEmpty && other.prerelease.isEmpty) return 0;
    if (prerelease.isEmpty) return 1;
    if (other.prerelease.isEmpty) return -1;
    final mine = prerelease.split('.');
    final theirs = other.prerelease.split('.');
    for (var i = 0; i < mine.length && i < theirs.length; i++) {
      final a = mine[i];
      final b = theirs[i];
      if (a == b) continue;
      final aNum = int.tryParse(a);
      final bNum = int.tryParse(b);
      if (aNum != null && bNum != null) return aNum.compareTo(bNum);
      if (aNum != null) return -1;
      if (bNum != null) return 1;
      return a.compareTo(b);
    }
    return mine.length.compareTo(theirs.length);
  }

  bool isNewerThan(AppVersion other) => compareTo(other) > 0;

  @override
  String toString() =>
      '$major.$minor.$patch${prerelease.isEmpty ? '' : '-$prerelease'}';

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, prerelease);
}

enum UpdateStatus { upToDate, updateAvailable, error }

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.status,
    required this.currentVersion,
    this.latestVersion,
    this.releaseUrl,
    this.releaseName,
    this.message,
  });

  final UpdateStatus status;

  /// This build's version, e.g. '1.2.0'.
  final String currentVersion;

  /// Latest release version without the leading 'v', when known.
  final String? latestVersion;

  /// Release page URL to show/copy, when known. Never opened or
  /// downloaded automatically.
  final String? releaseUrl;
  final String? releaseName;

  /// Plain reason when [status] is [UpdateStatus.error].
  final String? message;

  bool get updateAvailable => status == UpdateStatus.updateAvailable;
}

/// One HTTP GET, injectable so tests never touch the network.
/// Returns (statusCode, body).
typedef UpdateFetchFn = Future<(int, String)> Function(Uri uri);

class UpdateChecker {
  UpdateChecker({UpdateFetchFn? fetch, this.currentVersion = currentAppVersion})
    : _fetch = fetch ?? _githubFetch;

  /// This build's version. Keep in step with pubspec.yaml
  /// (a test asserts they match).
  static const currentAppVersion = '1.2.0';

  static final latestReleaseUri = Uri.parse(
    'https://api.github.com/repos/hidecard/mm-freefall/releases/latest',
  );

  /// Fallback shown when GitHub's reply carries no release URL.
  static const releasesPageUrl =
      'https://github.com/hidecard/mm-freefall/releases';

  final UpdateFetchFn _fetch;
  final String currentVersion;

  static Future<(int, String)> _githubFetch(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'MmFreefall/$currentAppVersion',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final body = await response.transform(utf8.decoder).join();
      return (response.statusCode, body);
    } finally {
      client.close(force: true);
    }
  }

  /// Checks once. Never throws: every failure is a plain
  /// [UpdateStatus.error] result the UI can show as-is.
  Future<UpdateCheckResult> check() async {
    final current = AppVersion.parse(currentVersion);
    if (current == null) {
      return UpdateCheckResult(
        status: UpdateStatus.error,
        currentVersion: currentVersion,
        message:
            'This build\'s own version ($currentVersion) could not be '
            'read, so no comparison was made.',
      );
    }
    final int statusCode;
    final String body;
    try {
      (statusCode, body) = await _fetch(latestReleaseUri);
    } on TimeoutException {
      return _error('GitHub did not reply in time. Nothing was downloaded.');
    } on SocketException {
      return _error(
        'GitHub could not be reached — check the connection and try '
        'again. Nothing was downloaded.',
      );
    } catch (_) {
      return _error('The update check could not run. Nothing was downloaded.');
    }
    return parseLatestRelease(
      statusCode: statusCode,
      body: body,
      current: current,
      currentVersion: currentVersion,
    );
  }

  UpdateCheckResult _error(String message) => UpdateCheckResult(
    status: UpdateStatus.error,
    currentVersion: currentVersion,
    message: message,
  );

  /// Pure parse/compare step (unit-tested): GitHub's
  /// `GET /repos/{owner}/{repo}/releases/latest` reply vs [current].
  static UpdateCheckResult parseLatestRelease({
    required int statusCode,
    required String body,
    required AppVersion current,
    required String currentVersion,
  }) {
    UpdateCheckResult error(String message) => UpdateCheckResult(
      status: UpdateStatus.error,
      currentVersion: currentVersion,
      message: message,
    );
    if (statusCode == 404) {
      return error(
        'GitHub has no published release for Mm Freefall yet, so '
        'there is nothing to compare with.',
      );
    }
    if (statusCode < 200 || statusCode >= 300) {
      return error(
        'GitHub answered HTTP $statusCode for the latest release. '
        'Nothing was downloaded.',
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return error(
        'GitHub\'s reply was not understood. Nothing was downloaded.',
      );
    }
    if (decoded is! Map) {
      return error(
        'GitHub\'s reply was not understood. Nothing was downloaded.',
      );
    }
    final tag = decoded['tag_name']?.toString().trim() ?? '';
    final latest = AppVersion.parse(tag);
    if (latest == null) {
      return error(
        'The latest release tag ("$tag") is not a version this app '
        'can compare, so no update claim is made.',
      );
    }
    final url = decoded['html_url']?.toString().trim();
    final name = decoded['name']?.toString().trim();
    final available = latest.isNewerThan(current);
    return UpdateCheckResult(
      status: available ? UpdateStatus.updateAvailable : UpdateStatus.upToDate,
      currentVersion: currentVersion,
      latestVersion: latest.toString(),
      releaseUrl: (url == null || url.isEmpty) ? releasesPageUrl : url,
      releaseName: (name == null || name.isEmpty) ? null : name,
    );
  }
}
