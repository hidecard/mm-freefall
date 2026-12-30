import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/screen_frame.dart';

class ScreenCaptureException implements Exception {
  ScreenCaptureException(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => message;
}

/// One-shot screen capture (v0.2.0), consent-first and user-initiated.
///
/// - Android: MethodChannel `mm_freefall/screen`, method `capture`.
///   The native side shows the system MediaProjection consent dialog and
///   returns `{bytes, width, height}` for a single frame.
/// - Desktop (Windows/macOS): asks the local Go brain at
///   `POST http://127.0.0.1:8765/v1/screen`, which returns
///   `{png_base64, width, height, format}` (the brain downscales).
///
/// There is no continuous streaming and nothing is captured in the
/// background: capture happens only from the "Attach screen" button, the
/// thumbnail is shown to the user, and the frame is sent to a provider
/// only if "Send screen to model" is on and the user taps Run.
class ScreenCapture {
  ScreenCapture({
    MethodChannel? channel,
    this.brainBaseUrl = 'http://127.0.0.1:8765',
    bool? useAndroidChannel,
  }) : _channel = channel ?? const MethodChannel('mm_freefall/screen'),
       _useAndroidChannel = useAndroidChannel ?? Platform.isAndroid;

  final MethodChannel _channel;
  final String brainBaseUrl;
  final bool _useAndroidChannel;

  Future<ScreenFrame> capture() =>
      _useAndroidChannel ? _captureAndroid() : _captureViaBrain();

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
    );
  }

  Future<ScreenFrame> _captureViaBrain() async {
    final uri = Uri.parse('$brainBaseUrl/v1/screen');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.write('{}');
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ScreenCaptureException(
          'Go brain could not capture the screen '
          '(HTTP ${response.statusCode}). Nothing was attached or sent.',
          code: 'BRAIN_HTTP',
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
        'Go brain is not reachable at $brainBaseUrl — start it first, '
        'then attach the screen again. Nothing was attached or sent.',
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
    );
  }
}

/// Pure attach/send state for the ask area, unit-testable without any
/// platform channel.
///
/// Rules (v0.2.0):
/// - Attaching a frame never sends it by itself.
/// - A frame is sent only when [sendEnabled] is on, a frame is attached,
///   and the run goes to a real provider (not Demo, not an instant
///   command — the caller checks that part).
/// - After a send the frame is cleared (one-shot); the user attaches
///   again for the next request.
class ScreenAttachState {
  ScreenAttachState({this.sendEnabled = false, this.consentGiven = false});

  /// "Send screen to model" settings toggle. Default OFF.
  bool sendEnabled;

  /// The user has seen and accepted the first-time consent dialog.
  bool consentGiven;

  ScreenFrame? frame;
  bool capturing = false;

  bool get hasFrame => frame != null;

  /// Whether Run would send the attached frame to the provider.
  bool get willSend => sendEnabled && hasFrame;

  void attach(ScreenFrame newFrame) {
    frame = newFrame;
    capturing = false;
  }

  void detach() => frame = null;

  /// Call after a run that actually sent the frame: one-shot, so the
  /// next request starts with no screen attached.
  void consumeSentFrame() => frame = null;
}
