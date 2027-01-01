import 'dart:async';

import 'package:flutter/services.dart';

/// Android accessibility onboarding status (v1.0.0).
///
/// Drive/Background on Android run through this app's
/// AccessibilityService, which only the user can turn on, in
/// Android Settings. Before v1.0.0 the first sign it was off was a
/// failed step. Now the app asks Android directly: the native side
/// reads `Settings.Secure.ACCESSIBILITY_ENABLED` and
/// `Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES` (the system's
/// own list of enabled services) and hands the raw values here;
/// [AccessibilityStatus.parseEnabledServices] decides whether our
/// component is in that list. The service being bound (instance
/// alive) is reported separately, because "on in Settings but not
/// bound yet" is a real state right after toggling, and the honest
/// advice then is toggle it off and on again.
///
/// Nothing here can enable the service — Android forbids that, by
/// design. [AccessibilityChecker.openSettings] only opens the
/// system Accessibility settings screen; the user flips the switch.
enum AccessibilityState {
  /// Not checked yet.
  unknown,

  /// Enabled in Android Settings (and usually bound).
  enabled,

  /// Not enabled in Android Settings: Drive/Background steps will
  /// fail until the user turns it on.
  disabled,

  /// The platform channel did not answer (not Android, or an old
  /// build): say so instead of guessing on or off.
  unavailable,
}

class AccessibilityStatus {
  const AccessibilityStatus({required this.state, this.serviceBound = false});

  const AccessibilityStatus.unknown()
    : state = AccessibilityState.unknown,
      serviceBound = false;

  final AccessibilityState state;

  /// The service instance is alive right now (bound by Android).
  final bool serviceBound;

  bool get isEnabled => state == AccessibilityState.enabled;
  bool get isDisabled => state == AccessibilityState.disabled;

  /// Enabled in Settings but Android has not bound it yet.
  bool get enabledButNotBound => isEnabled && !serviceBound;

  /// Whether [component] (flattened, e.g.
  /// `net.arkaryan.mm_freefall/.MmAccessibilityService` or the
  /// fully-qualified form) appears in the colon-separated
  /// `ENABLED_ACCESSIBILITY_SERVICES` value. Both the short
  /// (`package/.Class`) and long (`package/package.Class`) forms
  /// Android writes are recognised; comparison is exact per entry,
  /// never a substring guess.
  static bool parseEnabledServices(String? settingValue, String component) {
    if (settingValue == null || settingValue.trim().isEmpty) return false;
    final wanted = _normalise(component);
    if (wanted == null) return false;
    for (final entry in settingValue.split(':')) {
      if (_normalise(entry.trim()) == wanted) return true;
    }
    return false;
  }

  /// `pkg/.Class` and `pkg/pkg.Class` both normalise to
  /// `pkg/pkg.Class`.
  static String? _normalise(String component) {
    final slash = component.indexOf('/');
    if (slash <= 0 || slash == component.length - 1) return null;
    final pkg = component.substring(0, slash);
    var cls = component.substring(slash + 1);
    if (cls.startsWith('.')) cls = '$pkg$cls';
    if (pkg.isEmpty || cls.isEmpty) return null;
    return '$pkg/$cls';
  }

  /// Builds a status from the native reply map. Missing or
  /// wrong-typed fields mean [AccessibilityState.unavailable],
  /// never a guessed on/off.
  static AccessibilityStatus fromNativeReply(Object? reply) {
    if (reply is! Map) {
      return const AccessibilityStatus(state: AccessibilityState.unavailable);
    }
    final accessibilityEnabled = reply['accessibilityEnabled'];
    final enabledServices = reply['enabledServices'];
    final component = reply['component'];
    final bound = reply['serviceBound'];
    if (accessibilityEnabled is! bool || component is! String) {
      return const AccessibilityStatus(state: AccessibilityState.unavailable);
    }
    final listed = parseEnabledServices(
      enabledServices is String ? enabledServices : null,
      component,
    );
    return AccessibilityStatus(
      state: accessibilityEnabled && listed
          ? AccessibilityState.enabled
          : AccessibilityState.disabled,
      serviceBound: bound == true,
    );
  }
}

/// Talks to the `mm_freefall/accessibility` channel for status and
/// for opening system settings. Injectable channel for tests.
class AccessibilityChecker {
  AccessibilityChecker({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('mm_freefall/accessibility');

  final MethodChannel _channel;

  /// Current status from Settings.Secure. Never throws: a missing
  /// channel (non-Android) is [AccessibilityState.unavailable].
  /// A channel that never answers (broken embedder) times out to
  /// unavailable instead of spinning forever.
  Future<AccessibilityStatus> check() async {
    try {
      final reply = await _channel
          .invokeMethod<Object?>('serviceEnabledInSettings')
          .timeout(const Duration(seconds: 3));
      return AccessibilityStatus.fromNativeReply(reply);
    } on MissingPluginException {
      return const AccessibilityStatus(state: AccessibilityState.unavailable);
    } on PlatformException {
      return const AccessibilityStatus(state: AccessibilityState.unavailable);
    } on TimeoutException {
      return const AccessibilityStatus(state: AccessibilityState.unavailable);
    }
  }

  /// Opens Android's Accessibility settings screen. Returns false
  /// when Android would not open it (the step guide then tells the
  /// user the manual path). This never enables anything itself.
  Future<bool> openSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openAccessibilitySettings') ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
