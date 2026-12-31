import 'dart:typed_data';

import '../models/screen_frame.dart';

/// Cheap change-gate for repeated screen frames in a live session
/// (v0.3.0).
///
/// A signature samples bytes evenly across the PNG. Two frames count
/// as "unchanged" when more than 98% of sampled bytes match (and the
/// dimensions agree), so the live loop can skip re-sending a screen
/// image that looks the same as the last one sent.
///
/// Honest limit: this compares PNG *bytes*, not decoded pixels. The
/// same screen re-encoded differently can look "changed" here, which
/// only costs one extra send; a genuinely changed screen virtually
/// always changes far more than 2% of sampled bytes.
class FrameSignature {
  const FrameSignature({
    required this.samples,
    required this.width,
    required this.height,
    required this.byteLength,
  });

  /// Sampled bytes, evenly spaced across the PNG.
  final List<int> samples;
  final int width;
  final int height;
  final int byteLength;

  static const sampleCount = 256;

  /// Similarity above this counts as unchanged (skip re-send).
  static const unchangedThreshold = 0.98;

  static FrameSignature of(ScreenFrame frame) =>
      fromBytes(frame.pngBytes, width: frame.width, height: frame.height);

  static FrameSignature fromBytes(
    Uint8List bytes, {
    int width = 0,
    int height = 0,
  }) {
    if (bytes.isEmpty) {
      return FrameSignature(
        samples: const [],
        width: width,
        height: height,
        byteLength: 0,
      );
    }
    final count = bytes.length < sampleCount ? bytes.length : sampleCount;
    final samples = <int>[
      for (var i = 0; i < count; i++) bytes[(i * bytes.length) ~/ count],
    ];
    return FrameSignature(
      samples: samples,
      width: width,
      height: height,
      byteLength: bytes.length,
    );
  }

  /// Fraction of sampled positions with equal bytes, 0..1. Different
  /// dimensions (when both known) count as fully different.
  double similarityTo(FrameSignature other) {
    if (width != 0 &&
        other.width != 0 &&
        (width != other.width || height != other.height)) {
      return 0;
    }
    final count = samples.length < other.samples.length
        ? samples.length
        : other.samples.length;
    if (count == 0) return samples.isEmpty && other.samples.isEmpty ? 1 : 0;
    var matching = 0;
    for (var i = 0; i < count; i++) {
      if (samples[i] == other.samples[i]) matching++;
    }
    // A large length change is itself a change, even if the sampled
    // prefix happens to match.
    final longer = byteLength > other.byteLength
        ? byteLength
        : other.byteLength;
    final shorter = byteLength < other.byteLength
        ? byteLength
        : other.byteLength;
    if (longer > 0 && shorter / longer < unchangedThreshold) {
      return (matching / count) * (shorter / longer);
    }
    return matching / count;
  }

  bool isUnchangedFrom(FrameSignature other) =>
      similarityTo(other) > unchangedThreshold;
}

/// Remembers the last frame actually sent in a live session and
/// decides whether a fresh capture needs sending again.
class FrameChangeGate {
  FrameSignature? _lastSent;

  /// True when [frame] differs enough from the last sent frame (or
  /// nothing was sent yet) that it should be sent. Calling this does
  /// not record the frame; call [markSent] after a real send.
  bool shouldSend(ScreenFrame frame) {
    final last = _lastSent;
    if (last == null) return true;
    return !FrameSignature.of(frame).isUnchangedFrom(last);
  }

  void markSent(ScreenFrame frame) => _lastSent = FrameSignature.of(frame);

  void reset() => _lastSent = null;
}
