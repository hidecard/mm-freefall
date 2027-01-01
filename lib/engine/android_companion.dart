import 'package:flutter/services.dart';

/// Android background/companion platform routes (v1.1.0), no new
/// dependency: the native side answers on the
/// `mm_freefall/companion` channel.
///
/// - Auto-minimize: `moveTaskToBack(true)` sends this app's task to
///   the background so a consented Background-mode run can act in
///   other apps without Mm Freefall covering them. Dart only calls
///   it when the user turned the (default-OFF) toggle on, consented,
///   is in Background mode, and no step in the plan needs a
///   confirmation dialog — a dialog must never be hidden behind
///   another app.
/// - Overlay ("draw over other apps") permission: status via
///   `Settings.canDrawOverlays`, and a button that opens the system
///   overlay-permission screen for this app. Honest scope: this
///   version does NOT draw a floating window yet — the companion
///   stays in-app. The status/settings route exists so the user can
///   see and control the permission; nothing is drawn over other
///   apps and no screen content is read through it.
enum OverlayPermissionState {
  /// Not checked yet.
  unknown,

  /// "Draw over other apps" is allowed for Mm Freefall.
  granted,

  /// Not allowed (the in-app companion is unaffected).
  denied,

  /// The platform channel did not answer (not Android, or an old
  /// build): say so instead of guessing.
  unavailable,
}

class AndroidCompanion {
  AndroidCompanion({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('mm_freefall/companion');

  final MethodChannel _channel;

  /// Parses the native reply (`{'canDrawOverlays': bool}`).
  /// Anything else is [OverlayPermissionState.unavailable], never a
  /// guessed granted/denied.
  static OverlayPermissionState parseOverlayReply(Object? reply) {
    if (reply is Map && reply['canDrawOverlays'] is bool) {
      return reply['canDrawOverlays'] == true
          ? OverlayPermissionState.granted
          : OverlayPermissionState.denied;
    }
    return OverlayPermissionState.unavailable;
  }

  /// Current overlay-permission status. Never throws: a missing
  /// channel (non-Android) is unavailable. No timeout timer — the
  /// native handler always replies, and a pending timer would
  /// outlive the widget in tests.
  Future<OverlayPermissionState> overlayStatus() async {
    try {
      final reply = await _channel.invokeMethod<Object?>('overlayStatus');
      return parseOverlayReply(reply);
    } on MissingPluginException {
      return OverlayPermissionState.unavailable;
    } on PlatformException {
      return OverlayPermissionState.unavailable;
    }
  }

  /// Opens Android's "Draw over other apps" screen for Mm Freefall.
  /// Returns false when Android would not open it. This never
  /// grants anything itself — only the user can flip that switch.
  Future<bool> openOverlaySettings() async {
    try {
      return await _channel.invokeMethod<bool>('openOverlaySettings') == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Sends this app's task to the background (`moveTaskToBack`).
  /// Returns false when Android refused or the channel is missing,
  /// so the caller can log plainly that the app stayed in front.
  Future<bool> moveToBack() async {
    try {
      return await _channel.invokeMethod<bool>('moveTaskToBack') == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
