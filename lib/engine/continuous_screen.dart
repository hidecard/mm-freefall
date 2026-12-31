import 'dart:async';

import '../models/screen_frame.dart';
import 'frame_signature.dart';

/// Continuous screen capture during a live session (v0.6.0).
///
/// Opt-in ("Continuous screen in Live", default OFF) and bounded:
/// - A frame is captured every [interval] while the live session
///   runs, and only while [canCapture] allows it (the home screen
///   wires that to: session active, "Send screen to model" on,
///   private mode off, app foregrounded, not paused). A tick that
///   may not capture is counted as a paused tick, never captured.
/// - The Dart change-gate ([FrameChangeGate]) skips frames that
///   look unchanged since the last kept frame. A changed frame is
///   held as *pending* and attached to the user's next live turn
///   via [takePending]. A frame is never sent by itself — there is
///   no send path in this class at all.
/// - [stop] ends capture with the session and drops any pending
///   frame. Kept/skipped counts are kept for the log.
///
/// A capture error (consent denied, brain unreachable, ...) stops
/// continuous capture for the rest of the session and reports once
/// through [onError], instead of re-prompting / re-failing every
/// interval. The live session itself continues text-only.
class ContinuousScreenCapture {
  ContinuousScreenCapture({
    required Future<ScreenFrame> Function() capture,
    required bool Function() canCapture,
    void Function(Object error)? onError,
    void Function()? onChanged,
    DateTime Function()? now,
  }) : _capture = capture,
       _canCapture = canCapture,
       _onError = onError,
       _onChanged = onChanged,
       _now = now ?? DateTime.now;

  final Future<ScreenFrame> Function() _capture;
  final bool Function() _canCapture;
  final void Function(Object error)? _onError;
  final void Function()? _onChanged;
  final DateTime Function() _now;

  /// Allowed interval choices in settings (seconds).
  static const allowedIntervalSeconds = [3, 5, 10];
  static const defaultIntervalSeconds = 5;

  /// Sanitises a stored interval to an allowed choice.
  static int sanitizeIntervalSeconds(int? seconds) =>
      allowedIntervalSeconds.contains(seconds)
      ? seconds!
      : defaultIntervalSeconds;

  Timer? _timer;
  bool _running = false;
  bool _capturing = false;
  bool _failed = false;
  final FrameChangeGate _gate = FrameChangeGate();

  ScreenFrame? _pendingFrame;
  DateTime? _pendingCapturedAt;

  /// Frames that changed and were kept for the next turn.
  int keptCount = 0;

  /// Frames skipped because the screen looked unchanged.
  int skippedCount = 0;

  /// Ticks where capture was paused (private mode, backgrounded,
  /// session paused, send-screen off).
  int pausedTickCount = 0;

  bool get running => _running;
  bool get failed => _failed;
  bool get hasPending => _pendingFrame != null;
  ScreenFrame? get pendingFrame => _pendingFrame;
  DateTime? get pendingCapturedAt => _pendingCapturedAt;

  String get countsLabel =>
      'continuous screen: $keptCount frame(s) kept, '
      '$skippedCount unchanged skipped, '
      '$pausedTickCount tick(s) paused';

  /// Starts interval capture. The first frame is captured
  /// immediately (so a quick first turn can use it), then one per
  /// [interval]. Starting twice is a no-op.
  void start(Duration interval) {
    if (_running) return;
    _running = true;
    _failed = false;
    keptCount = 0;
    skippedCount = 0;
    pausedTickCount = 0;
    _pendingFrame = null;
    _pendingCapturedAt = null;
    _gate.reset();
    unawaited(tick());
    _timer = Timer.periodic(interval, (_) => unawaited(tick()));
  }

  /// Stops capture (session end / private mode / dispose) and
  /// drops any pending frame so it can never be attached later.
  /// Counts stay readable for the final log line.
  void stop() {
    _timer?.cancel();
    _timer = null;
    _running = false;
    _pendingFrame = null;
    _pendingCapturedAt = null;
    _gate.reset();
  }

  /// One capture tick. Public so tests can drive it without timers.
  Future<void> tick() async {
    if (!_running || _capturing || _failed) return;
    if (!_canCapture()) {
      pausedTickCount++;
      _onChanged?.call();
      return;
    }
    _capturing = true;
    try {
      final frame = await _capture();
      // The session may have stopped / private mode may have
      // turned on while the capture was in flight: never keep a
      // frame captured across that boundary.
      if (!_running || !_canCapture()) {
        pausedTickCount++;
        return;
      }
      if (_gate.shouldSend(frame)) {
        _gate.markSent(frame);
        _pendingFrame = frame;
        _pendingCapturedAt = _now();
        keptCount++;
      } else {
        skippedCount++;
      }
    } catch (e) {
      _failed = true;
      _timer?.cancel();
      _timer = null;
      _running = false;
      _pendingFrame = null;
      _pendingCapturedAt = null;
      _onError?.call(e);
    } finally {
      _capturing = false;
      _onChanged?.call();
    }
  }

  /// Takes the pending changed frame for the next live turn, or
  /// null when the screen has not changed since the last turn (or
  /// nothing was captured yet). Taking clears the pending slot;
  /// the change-gate baseline stays at this frame, so an unchanged
  /// screen is not re-sent on the following turn.
  ({ScreenFrame frame, DateTime capturedAt})? takePending() {
    final frame = _pendingFrame;
    final at = _pendingCapturedAt;
    if (frame == null || at == null) return null;
    _pendingFrame = null;
    _pendingCapturedAt = null;
    return (frame: frame, capturedAt: at);
  }

  /// Discards the pending frame without sending it (private mode
  /// turned on, or the turn matches an excluded app). The
  /// change-gate baseline is reset: the frame was never sent, so
  /// the next capture of the same screen must be kept again rather
  /// than skipped as "unchanged since last sent".
  /// A taken pending frame was not sent after all (instant
  /// command, private mode, excluded app): reset the gate
  /// baseline so the same screen is kept again next capture.
  void noteFrameNotSent() => _gate.reset();

  void discardPending() {
    if (_pendingFrame == null) return;
    _pendingFrame = null;
    _pendingCapturedAt = null;
    _gate.reset();
    _onChanged?.call();
  }
}
