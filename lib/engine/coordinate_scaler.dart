import '../models/action.dart';
import '../models/screen_frame.dart';

/// Vision coordinate rescaling (v0.6.0).
///
/// The planner sees a screen *frame* and replies with click/drag
/// coordinates in that frame's pixel space. The executor acts in
/// *display* pixel space. When the two differ (the desktop Go brain
/// downscales captures to at most [desktopFrameWidthCap] px wide),
/// coordinates must be scaled frame -> display or clicks land in
/// the wrong place.
///
/// No guessing: scaling happens only when both the frame size and
/// the display size are actually known. When either is unknown the
/// action is returned unchanged and the caller logs why.
class CoordinateScaler {
  const CoordinateScaler();

  /// The desktop Go brain downscales screen captures to this width.
  static const desktopFrameWidthCap = 1280;

  /// Scales one point from frame space to display space.
  /// Returns null when any dimension is unknown (<= 0) — the caller
  /// must not invent a factor.
  static ({double x, double y})? scalePoint({
    required double x,
    required double y,
    required int frameWidth,
    required int frameHeight,
    required int displayWidth,
    required int displayHeight,
  }) {
    if (frameWidth <= 0 ||
        frameHeight <= 0 ||
        displayWidth <= 0 ||
        displayHeight <= 0) {
      return null;
    }
    return (
      x: x * displayWidth / frameWidth,
      y: y * displayHeight / frameHeight,
    );
  }

  /// The display size for [frame] when it is known, else null.
  ///
  /// - A capture that reports its display size (Android
  ///   MediaProjection real display metrics; a desktop brain reply
  ///   carrying display/original dimensions when available) is
  ///   trusted as-is.
  /// - Android frames are captured at real display size, so the
  ///   frame size *is* the display size.
  /// - Desktop brain frames are downscaled to at most
  ///   [desktopFrameWidthCap] wide. A frame narrower than the cap
  ///   was not downscaled, so frame == display. A frame exactly at
  ///   the cap may have been downscaled from a wider display whose
  ///   size the brain does not report — unknown, never guessed.
  static ({int width, int height})? knownDisplaySize(ScreenFrame frame) {
    final dw = frame.displayWidth ?? 0;
    final dh = frame.displayHeight ?? 0;
    if (dw > 0 && dh > 0) return (width: dw, height: dh);
    final fw = frame.effectiveWidth;
    final fh = frame.effectiveHeight;
    if (fw <= 0 || fh <= 0) return null;
    if (frame.source == 'android') return (width: fw, height: fh);
    if (frame.source == 'brain' && fw < desktopFrameWidthCap) {
      return (width: fw, height: fh);
    }
    return null;
  }

  /// Why coordinates for [frame] cannot be scaled, or null when
  /// they can (including the identity case frame == display).
  static String? unscalableReason(ScreenFrame frame) {
    if (frame.effectiveWidth <= 0 || frame.effectiveHeight <= 0) {
      return 'the captured frame size is unknown';
    }
    if (knownDisplaySize(frame) == null) {
      return 'the display size is unknown (the desktop frame is at '
          'the ${desktopFrameWidthCap}px cap and may have been '
          'downscaled from a wider display)';
    }
    return null;
  }

  /// Scales the coordinate-bearing actions in [plan] (click, swipe/
  /// drag) from [frame] space to display space.
  ///
  /// Returns the (possibly unchanged) plan plus one plain log line
  /// per coordinate action, so the step log always shows the
  /// original and scaled coordinates — or why they were left as-is.
  static ({List<AgentAction> plan, List<String> logLines}) scalePlan(
    List<AgentAction> plan,
    ScreenFrame frame,
  ) {
    final frameWidth = frame.effectiveWidth;
    final frameHeight = frame.effectiveHeight;
    final display = knownDisplaySize(frame);
    final logLines = <String>[];
    final scaled = <AgentAction>[];
    for (final action in plan) {
      if (!action.hasCoordinates) {
        scaled.add(action);
        continue;
      }
      final reason = unscalableReason(frame);
      if (display == null || reason != null) {
        logLines.add(
          'Coordinates for "${action.label}" left as planned '
          '(${_fmt(action.x)}, ${_fmt(action.y)}): $reason, so no '
          'scaling was guessed. The click may land off target if '
          'the frame was downscaled.',
        );
        scaled.add(action);
        continue;
      }
      final start = scalePoint(
        x: action.x!,
        y: action.y!,
        frameWidth: frameWidth,
        frameHeight: frameHeight,
        displayWidth: display.width,
        displayHeight: display.height,
      )!;
      ({double x, double y})? end;
      if (action.x2 != null && action.y2 != null) {
        end = scalePoint(
          x: action.x2!,
          y: action.y2!,
          frameWidth: frameWidth,
          frameHeight: frameHeight,
          displayWidth: display.width,
          displayHeight: display.height,
        );
      }
      final identity =
          display.width == frameWidth && display.height == frameHeight;
      logLines.add(
        identity
            ? 'Coordinates for "${action.label}" are already in '
                  'display space (${frameWidth}x$frameHeight frame = '
                  'display): (${_fmt(start.x)}, ${_fmt(start.y)})'
                  '${end == null ? '' : ' to (${_fmt(end.x)}, ${_fmt(end.y)})'}.'
            : 'Scaled coordinates for "${action.label}" from frame '
                  '${frameWidth}x$frameHeight to display '
                  '${display.width}x${display.height}: '
                  '(${_fmt(action.x)}, ${_fmt(action.y)}) -> '
                  '(${_fmt(start.x)}, ${_fmt(start.y)})'
                  '${end == null ? '' : ', (${_fmt(action.x2)}, ${_fmt(action.y2)}) -> (${_fmt(end.x)}, ${_fmt(end.y)})'}.',
      );
      scaled.add(
        action.copyWith(
          x: start.x,
          y: start.y,
          x2: end?.x,
          y2: end?.y,
          label: _relabel(action, start, end),
        ),
      );
    }
    return (plan: scaled, logLines: logLines);
  }

  static String _fmt(double? v) => v == null ? '?' : v.round().toString();

  /// Keeps the human label honest after scaling: coordinate labels
  /// are rewritten with the display-space numbers.
  static String _relabel(
    AgentAction action,
    ({double x, double y}) start,
    ({double x, double y})? end,
  ) {
    return switch (action.kind) {
      ActionKind.click => 'Click at (${_fmt(start.x)}, ${_fmt(start.y)})',
      ActionKind.swipe when end != null =>
        'Drag from (${_fmt(start.x)}, ${_fmt(start.y)}) to '
            '(${_fmt(end.x)}, ${_fmt(end.y)})',
      _ => action.label,
    };
  }
}
