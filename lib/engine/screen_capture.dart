import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/screen_frame.dart';
import 'platform_capabilities.dart';

class ScreenCaptureException implements Exception {
  ScreenCaptureException(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => message;
}

/// Screen capture, consent-first and user-initiated.
///
/// - Android: MethodChannel `mm_freefall/screen`, method `capture`.
///   The native side shows the system MediaProjection consent dialog and
///   returns `{bytes, width, height}` for a single frame.
/// - Desktop (Windows/macOS/Linux): asks the local Go brain at
///   `POST http://127.0.0.1:8765/v1/screen` with `{"consent": true}`,
///   which returns `{png_base64, width, height, format}` (the brain
///   downscales to at most 1280 wide; display/original dimensions
///   are read too when the reply carries them). On Linux the brain
///   captures with scrot; if scrot (or the brain) is missing, that
///   plain message is surfaced as-is.
/// - iOS: screen attach is unavailable in this version; [capture]
///   explains plainly and captures nothing.
///
/// One-shot attach is the default. Continuous capture (v0.6.0,
/// "Continuous screen in Live", default OFF) reuses one consented
/// Android MediaProjection session for the live session
/// ([startContinuousSession] / [captureContinuousFrame] /
/// [stopContinuousSession]) so the system consent dialog is shown
/// once, not every interval; on desktop each frame is a fresh
/// brain capture. Frames are held in memory, change-gated in Dart,
/// and attached only to the user's next live turn — never sent
/// alone, never captured while private mode is on or the app is
/// backgrounded (the home screen enforces that), and capture stops
/// with the live session.
class ScreenCapture {
  ScreenCapture({
    MethodChannel? channel,
    this.brainBaseUrl = 'http://127.0.0.1:8765',
    bool? useAndroidChannel,
    PlatformCapabilities? capabilities,
  }) : _channel = channel ?? const MethodChannel('mm_freefall/screen'),
       capabilities = capabilities ?? PlatformCapabilities.current(),
       _useAndroidChannel =
           useAndroidChannel ??
           (capabilities ?? PlatformCapabilities.current()).platform ==
               AppPlatform.android;

  final MethodChannel _channel;
  final String brainBaseUrl;
  final bool _useAndroidChannel;

  /// The platform capability matrix this instance follows.
  final PlatformCapabilities capabilities;

  Future<ScreenFrame> capture() {
    if (!capabilities.screenAttachAttemptable) {
      // iOS / unknown platform: no route at all. Say so plainly;
      // nothing is captured, attached or sent.
      throw ScreenCaptureException(
        capabilities.screenUnavailableMessage(burmese: false),
        code: 'UNSUPPORTED_PLATFORM',
      );
    }
    return _useAndroidChannel ? _captureAndroid() : _captureViaBrain();
  }

  bool _continuousSessionActive = false;

  /// Whether a continuous capture session is open (Android
  /// MediaProjection session; desktop sessions are stateless).
  bool get continuousSessionActive => _continuousSessionActive;

  /// Opens a continuous capture session for a live session.
  /// Android shows the system MediaProjection consent dialog once
  /// here; frames then come from [captureContinuousFrame] without
  /// re-prompting. Desktop has no session to open (each frame is
  /// one brain capture), so this only records the state.
  /// Throws [ScreenCaptureException] plainly when consent is
  /// denied or capture is unavailable; nothing is captured then.
  Future<void> startContinuousSession() async {
    if (!capabilities.screenAttachAttemptable) {
      throw ScreenCaptureException(
        capabilities.screenUnavailableMessage(burmese: false),
        code: 'UNSUPPORTED_PLATFORM',
      );
    }
    if (_continuousSessionActive) return;
    if (_useAndroidChannel) {
      try {
        await _channel.invokeMethod<bool>('captureSessionStart');
      } on MissingPluginException {
        throw ScreenCaptureException(
          'Continuous screen capture is not available in this build. '
          'Nothing was captured or sent.',
          code: 'NOT_WIRED',
        );
      } on PlatformException catch (e) {
        throw ScreenCaptureException(
          e.message ??
              'Continuous screen capture could not start (${e.code}). '
                  'Nothing was captured or sent.',
          code: e.code,
        );
      }
    }
    _continuousSessionActive = true;
  }

  /// One frame from the continuous session. On Android this grabs
  /// the latest frame from the consented projection (no new
  /// consent dialog); on desktop it is a normal brain capture.
  Future<ScreenFrame> captureContinuousFrame() async {
    if (!_continuousSessionActive) {
      throw ScreenCaptureException(
        'Continuous screen capture is not running. Nothing was '
        'captured or sent.',
        code: 'NO_SESSION',
      );
    }
    if (!_useAndroidChannel) return _captureViaBrain();
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'captureSessionFrame',
      );
      if (result == null) {
        throw ScreenCaptureException(
          'Screen capture returned nothing. Nothing was attached or sent.',
          code: 'EMPTY',
        );
      }
      return parseChannelResult(result);
    } on MissingPluginException {
      throw ScreenCaptureException(
        'Continuous screen capture is not available in this build. '
        'Nothing was captured or sent.',
        code: 'NOT_WIRED',
      );
    } on PlatformException catch (e) {
      throw ScreenCaptureException(
        e.message ??
            'Screen capture failed (${e.code}). Nothing was attached or sent.',
        code: e.code,
      );
    }
  }

  /// Closes the continuous session (live session end, private
  /// mode, dispose). Best-effort: a failure to tell Android is
  /// swallowed here because the native side also tears the
  /// projection down when the activity is destroyed, and the
  /// Dart side stops asking for frames either way.
  Future<void> stopContinuousSession() async {
    if (!_continuousSessionActive) return;
    _continuousSessionActive = false;
    if (!_useAndroidChannel) return;
    try {
      await _channel.invokeMethod<bool>('captureSessionStop');
    } catch (_) {
      // Best effort only; see doc above.
    }
  }

  Future<ScreenFrame> _captureAndroid() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('capture');
      if (result == null) {
        throw ScreenCaptureException(
          'Screen capture returned nothing. Nothing was attached or sent.',
          code: 'EMPTY',
        );
      }
      return parseChannelResult(result);
    } on MissingPluginException {
      throw ScreenCaptureException(
        'Screen capture is not available in this build. '
        'Nothing was attached or sent.',
        code: 'NOT_WIRED',
      );
    } on PlatformException catch (e) {
      throw ScreenCaptureException(
        e.message ??
            'Screen capture failed (${e.code}). Nothing was attached or sent.',
        code: e.code,
      );
    }
  }

  /// Parses the Android channel result `{bytes, width, height}`.
  static ScreenFrame parseChannelResult(Map<String, Object?> result) {
    final bytes = result['bytes'];
    final width = (result['width'] as num?)?.toInt() ?? 0;
    final height = (result['height'] as num?)?.toInt() ?? 0;
    if (bytes is! Uint8List || bytes.isEmpty) {
      throw ScreenCaptureException(
        'Screen capture returned no image. Nothing was attached or sent.',
        code: 'EMPTY',
      );
    }
    return ScreenFrame(
      pngBytes: bytes,
      width: width,
      height: height,
      source: 'android',
      displayWidth: _positiveInt(result, const [
        'display_width',
        'displayWidth',
        'original_width',
      ]),
      displayHeight: _positiveInt(result, const [
        'display_height',
        'displayHeight',
        'original_height',
      ]),
    );
  }

  Future<ScreenFrame> _captureViaBrain() async {
    final uri = Uri.parse('$brainBaseUrl/v1/screen');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      // The brain requires explicit per-capture consent; the user
      // just tapped "Attach screen" and accepted the consent dialog.
      request.write(jsonEncode({'consent': true}));
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        // Surface the brain's own plain reason when it sends one —
        // e.g. on Linux without scrot installed. Never dress a
        // refusal up as success.
        final brainError = parseBrainError(body);
        throw ScreenCaptureException(
          brainError == null
              ? 'Go brain could not capture the screen '
                    '(HTTP ${response.statusCode}). '
                    'Nothing was attached or sent.'
              : 'Go brain could not capture the screen: $brainError '
                    'Nothing was attached or sent.',
          code: response.statusCode == 501
              ? 'UNSUPPORTED_PLATFORM'
              : 'BRAIN_HTTP',
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, Object?>) {
        throw ScreenCaptureException(
          'Go brain screen reply was not understood. '
          'Nothing was attached or sent.',
          code: 'BRAIN_BAD_REPLY',
        );
      }
      return parseBrainResponse(decoded);
    } on ScreenCaptureException {
      rethrow;
    } on TimeoutException {
      throw ScreenCaptureException(
        'Go brain did not reply in time for the screen capture. '
        'Nothing was attached or sent.',
        code: 'BRAIN_TIMEOUT',
      );
    } on SocketException {
      throw ScreenCaptureException(
        capabilities.isLinux
            ? capabilities.screenUnavailableMessage(burmese: false)
            : 'Go brain is not reachable at $brainBaseUrl — start it '
                  'first, then attach the screen again. '
                  'Nothing was attached or sent.',
        code: 'BRAIN_UNREACHABLE',
      );
    } on FormatException {
      throw ScreenCaptureException(
        'Go brain screen reply was not valid JSON. '
        'Nothing was attached or sent.',
        code: 'BRAIN_BAD_REPLY',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// First positive int among [keys] in [map], or null.
  static int? _positiveInt(Map<String, Object?> map, List<String> keys) {
    for (final key in keys) {
      final value = (map[key] as num?)?.toInt();
      if (value != null && value > 0) return value;
    }
    return null;
  }

  /// Extracts the brain's `{"error": "..."}` message, or null.
  static String? parseBrainError(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is String) {
        final error = (decoded['error'] as String).trim();
        if (error.isNotEmpty) return error;
      }
    } on FormatException {
      // Not JSON; caller falls back to the HTTP status message.
    }
    return null;
  }

  /// Parses the Go brain reply `{png_base64, width, height, format}`.
  static ScreenFrame parseBrainResponse(Map<String, Object?> decoded) {
    final base64Png = decoded['png_base64'];
    final width = (decoded['width'] as num?)?.toInt() ?? 0;
    final height = (decoded['height'] as num?)?.toInt() ?? 0;
    if (base64Png is! String || base64Png.isEmpty) {
      throw ScreenCaptureException(
        'Go brain returned no screen image. Nothing was attached or sent.',
        code: 'EMPTY',
      );
    }
    final Uint8List bytes;
    try {
      bytes = base64Decode(base64Png);
    } on FormatException {
      throw ScreenCaptureException(
        'Go brain screen image was not valid base64. '
        'Nothing was attached or sent.',
        code: 'BRAIN_BAD_REPLY',
      );
    }
    return ScreenFrame(
      pngBytes: bytes,
      width: width,
      height: height,
      source: 'brain',
      // The brain may report the real display size alongside the
      // downscaled frame; read it when present (several spellings
      // tolerated), otherwise it stays unknown and coordinate
      // scaling does not guess.
      displayWidth: _positiveInt(decoded, const [
        'display_width',
        'displayWidth',
        'original_width',
        'originalWidth',
        'screen_width',
      ]),
      displayHeight: _positiveInt(decoded, const [
        'display_height',
        'displayHeight',
        'original_height',
        'originalHeight',
        'screen_height',
      ]),
    );
  }
}

/// Pure attach/send state for the ask area, unit-testable without any
/// platform channel.
///
/// Rules:
/// - Attaching a frame never sends it by itself.
/// - A frame is sent only when [sendEnabled] is on, private mode
///   is off, a frame is attached, and the run goes to a real
///   provider (not Demo, not an instant command — the caller
///   checks that part; per-app exclusions are checked there too).
/// - After a send the frame is cleared (one-shot); the user attaches
///   again for the next request.
class ScreenAttachState {
  ScreenAttachState({
    this.sendEnabled = false,
    this.consentGiven = false,
    this.privateMode = false,
  });

  /// "Send screen to model" settings toggle. Default OFF.
  bool sendEnabled;

  /// Private mode (v0.6.0). Default OFF. While on, attaching is
  /// blocked and [willSend] is always false.
  bool privateMode;

  /// The user has seen and accepted the first-time consent dialog.
  bool consentGiven;

  ScreenFrame? frame;
  bool capturing = false;

  bool get hasFrame => frame != null;

  /// Whether Run would send the attached frame to the provider.
  bool get willSend => sendEnabled && !privateMode && hasFrame;

  void attach(ScreenFrame newFrame) {
    frame = newFrame;
    capturing = false;
  }

  void detach() => frame = null;

  /// Call after a run that actually sent the frame: one-shot, so the
  /// next request starts with no screen attached.
  void consumeSentFrame() => frame = null;
}
