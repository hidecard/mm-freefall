import 'package:flutter/material.dart';

import '../models/action.dart';

/// Animated companion overlay (v0.3.0): a dot/card that flies to the
/// target coordinates of the current step inside a mock-screen
/// preview area, pulses before a click, and returns to its corner
/// when the step clears. In Guide mode a target ring marks where the
/// user should act themselves.
///
/// Coordinates: an action's x/y may be normalised (0..1) or pixels
/// of the captured screen; [referenceWidth]/[referenceHeight] give
/// the pixel space to scale from (the attached frame's size when
/// known, else 1000×1000). Values are clamped into the preview.
///
/// Reduced motion: when the platform asks to disable animations
/// (`MediaQuery.disableAnimations`), the dot jumps instead of flying
/// and does not pulse.
class CompanionOverlay extends StatefulWidget {
  const CompanionOverlay({
    super.key,
    required this.action,
    required this.mode,
    this.referenceWidth,
    this.referenceHeight,
  });

  final AgentAction? action;
  final AgentMode mode;
  final double? referenceWidth;
  final double? referenceHeight;

  /// Pure scaling helper (unit-tested): action coordinates -> a
  /// 0..1 fraction of the preview area.
  static Offset targetFraction(
    AgentAction action, {
    double? referenceWidth,
    double? referenceHeight,
  }) {
    final x = action.x;
    final y = action.y;
    if (x == null || y == null) return const Offset(0.5, 0.5);
    double scale(double value, double? reference) {
      if (value >= 0 && value <= 1) return value;
      final ref = (reference == null || reference <= 0) ? 1000.0 : reference;
      return (value / ref).clamp(0.0, 1.0);
    }

    return Offset(scale(x, referenceWidth), scale(y, referenceHeight));
  }

  @override
  State<CompanionOverlay> createState() => _CompanionOverlayState();
}

class _CompanionOverlayState extends State<CompanionOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );

  static const _dotSize = 34.0;

  bool get _pulsing =>
      widget.action?.kind == ActionKind.click &&
      !(MediaQuery.maybeOf(context)?.disableAnimations ?? false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse();
  }

  @override
  void didUpdateWidget(CompanionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPulse();
  }

  void _syncPulse() {
    if (_pulsing) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true, count: 3);
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final action = widget.action;
    final hasTarget = action != null && action.x != null && action.y != null;
    final fraction = hasTarget
        ? CompanionOverlay.targetFraction(
            action,
            referenceWidth: widget.referenceWidth,
            referenceHeight: widget.referenceHeight,
          )
        : const Offset(0.08, 0.85); // home corner; dot returns here

    return AspectRatio(
      aspectRatio: 16 / 10,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = constraints.maxHeight;
          final left = (fraction.dx * width - _dotSize / 2).clamp(
            0.0,
            width - _dotSize,
          );
          final top = (fraction.dy * height - _dotSize / 2).clamp(
            0.0,
            height - _dotSize,
          );
          return Container(
            key: const ValueKey('companion-preview'),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Stack(
              children: [
                Positioned(
                  left: 12,
                  right: 12,
                  top: 12,
                  child: Container(
                    height: 14,
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                ),
                Positioned(
                  left: 12,
                  right: 64,
                  top: 40,
                  child: Container(
                    height: 14,
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                ),
                if (action == null)
                  Center(
                    child: Icon(
                      Icons.touch_app_outlined,
                      size: 44,
                      color: scheme.primary,
                    ),
                  ),
                // Guide mode: a ring on the target for the user.
                if (hasTarget && widget.mode == AgentMode.guide)
                  Positioned(
                    left: left - 7,
                    top: top - 7,
                    child: Container(
                      key: const ValueKey('companion-target-ring'),
                      width: _dotSize + 14,
                      height: _dotSize + 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.tertiary, width: 3),
                      ),
                    ),
                  ),
                AnimatedPositioned(
                  key: const ValueKey('companion-dot'),
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 550),
                  curve: Curves.easeInOut,
                  left: left,
                  top: top,
                  child: AnimatedBuilder(
                    animation: _pulse,
                    builder: (context, child) {
                      final scale = 1 + _pulse.value * 0.25;
                      return Transform.scale(scale: scale, child: child);
                    },
                    child: Container(
                      width: _dotSize,
                      height: _dotSize,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: scheme.shadow.withValues(alpha: 0.25),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Icon(
                        action == null
                            ? Icons.smart_toy_outlined
                            : _actionIcon(action.kind),
                        size: 18,
                        color: scheme.onPrimary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  IconData _actionIcon(ActionKind kind) => switch (kind) {
    ActionKind.scrollDown => Icons.arrow_downward,
    ActionKind.scrollUp => Icons.arrow_upward,
    ActionKind.nextTab => Icons.tab_outlined,
    ActionKind.zoomIn => Icons.zoom_in,
    ActionKind.zoomOut => Icons.zoom_out,
    ActionKind.pressKeys => Icons.keyboard_outlined,
    ActionKind.click => Icons.touch_app_outlined,
    ActionKind.typeText => Icons.text_fields_outlined,
    ActionKind.openApp => Icons.apps_outlined,
    ActionKind.goBack => Icons.arrow_back,
    ActionKind.goHome => Icons.home_outlined,
    ActionKind.recents => Icons.view_carousel_outlined,
    ActionKind.swipe => Icons.swipe_outlined,
    ActionKind.find => Icons.search_outlined,
    ActionKind.wait => Icons.hourglass_empty_outlined,
    ActionKind.send => Icons.send_outlined,
    ActionKind.delete => Icons.delete_outline,
    ActionKind.pay => Icons.payments_outlined,
    ActionKind.submit => Icons.upload_outlined,
    ActionKind.screenshot => Icons.screenshot_monitor_outlined,
    ActionKind.note => Icons.info_outline,
  };
}
