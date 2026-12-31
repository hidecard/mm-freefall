import 'dart:typed_data';

/// One still image of the screen.
///
/// Captured one-shot when the user taps "Attach screen", per live
/// turn, or — only with "Continuous screen in Live" on (v0.6.0,
/// default OFF) — at a fixed interval during a live session. A
/// continuous frame is never sent by itself: a changed frame is
/// attached to the user's next live turn, unchanged frames are
/// skipped by the change-gate, and capture pauses in private mode
/// or while the app is backgrounded and stops with the session.
///
/// The bytes live in memory only. They are sent to the chosen
/// provider only when the user has also turned on "Send screen to
/// model" in settings. Demo plans and instant commands never
/// capture or send a frame; private mode and per-app exclusions
/// block attaching entirely (see screen_privacy.dart).
class ScreenFrame {
  const ScreenFrame({
    required this.pngBytes,
    required this.width,
    required this.height,
    required this.source,
    this.displayWidth,
    this.displayHeight,
  });

  /// PNG-encoded image bytes.
  final Uint8List pngBytes;

  /// Frame pixel size as reported by the capture route; 0 when the
  /// route did not report it (then [effectiveWidth] falls back to
  /// the PNG header).
  final int width;
  final int height;

  /// Where the frame came from: 'android' (MediaProjection) or
  /// 'brain' (desktop Go brain /v1/screen).
  final String source;

  /// Real display pixel size when the capture route reports it
  /// separately from the (possibly downscaled) frame size — e.g. a
  /// desktop brain reply carrying display/original dimensions.
  /// Null when unknown; coordinate scaling then follows the rules
  /// in coordinate_scaler.dart and never guesses.
  final int? displayWidth;
  final int? displayHeight;

  int get byteLength => pngBytes.length;

  /// Frame width: reported width, else the PNG IHDR width, else 0.
  int get effectiveWidth =>
      width > 0 ? width : (pngDimensions(pngBytes)?.width ?? 0);

  /// Frame height: reported height, else the PNG IHDR height, else 0.
  int get effectiveHeight =>
      height > 0 ? height : (pngDimensions(pngBytes)?.height ?? 0);

  bool get hasKnownSize => effectiveWidth > 0 && effectiveHeight > 0;

  String get sizeLabel =>
      hasKnownSize ? '$effectiveWidth×$effectiveHeight' : 'unknown size';

  /// Parses the PNG signature + IHDR chunk for pixel dimensions.
  /// Returns null for anything that is not a PNG with a readable
  /// IHDR — callers treat that as "size unknown", never a guess.
  static ({int width, int height})? pngDimensions(Uint8List bytes) {
    // 8-byte signature, 4-byte length, "IHDR", width (BE u32),
    // height (BE u32) => need at least 24 bytes.
    if (bytes.length < 24) return null;
    const signature = [137, 80, 78, 71, 13, 10, 26, 10];
    for (var i = 0; i < signature.length; i++) {
      if (bytes[i] != signature[i]) return null;
    }
    // First chunk must be IHDR.
    if (bytes[12] != 0x49 || // I
        bytes[13] != 0x48 || // H
        bytes[14] != 0x44 || // D
        bytes[15] != 0x52) {
      // R
      return null;
    }
    int be32(int offset) =>
        (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
    final w = be32(16);
    final h = be32(20);
    if (w <= 0 || h <= 0) return null;
    return (width: w, height: h);
  }
}
