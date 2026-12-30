import 'dart:typed_data';

/// One still image of the screen, captured only when the user taps
/// "Attach screen" (v0.2.0: one-shot, never continuous streaming).
///
/// The bytes live in memory only. They are sent to the chosen provider
/// only when the user has also turned on "Send screen to model" in
/// settings and then taps Run. Demo plans and instant commands never
/// capture or send a frame.
class ScreenFrame {
  const ScreenFrame({
    required this.pngBytes,
    required this.width,
    required this.height,
    required this.source,
  });

  /// PNG-encoded image bytes.
  final Uint8List pngBytes;
  final int width;
  final int height;

  /// Where the frame came from: 'android' (MediaProjection) or
  /// 'brain' (desktop Go brain /v1/screen).
  final String source;

  int get byteLength => pngBytes.length;

  String get sizeLabel => '$width×$height';
}
