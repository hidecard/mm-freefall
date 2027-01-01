import 'package:flutter/services.dart';

import 'routines.dart';

/// Android background/companion platform routes, no new
/// dependency: the native side answers on the
/// `mm_freefall/companion` channel.
///
/// - Auto-minimize (v1.1.0): `moveTaskToBack(true)` sends this
///   app's task to the background so a consented Background-mode
///   run can act in other apps without Mm Freefall covering them.
///   Dart only calls it when the user turned the (default-OFF)
///   toggle on, consented, is in Background mode, and no step in
///   the plan needs a confirmation dialog — a dialog must never
///   be hidden behind another app.
/// - Floating companion overlay (v1.2.0): a real small
///   `TYPE_APPLICATION_OVERLAY` WindowManager window (parachute +
///   status + Stop button) drawn by MainActivity. Dart shows it
///   only when the default-OFF toggle is on AND
///   `Settings.canDrawOverlays` says the user granted "draw over
///   other apps". Tap opens Mm Freefall; the Stop button calls
///   back here ([onOverlayStopRequested]) so Dart stops the run
///   and removes the window; native also polls the permission
///   while shown and removes the window itself, calling
///   [onOverlayPermissionLost], if the grant is revoked. The
///   window reads no screen content and cannot tap anything.
/// - Routine reminders (v1.2.0): daily AlarmManager alarms +
///   notifications, scheduled natively from the routine list
///   Dart syncs ([syncRoutineReminders]). Inexact
///   (`setAndAllowWhileIdle`, no exact-alarm permission), so a
///   reminder may arrive a few minutes late. Tapping the
///   notification only opens the app, where the due banner asks
///   before anything runs — a reminder never auto-runs.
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

/// One routine reminder as synced to Android: which routine, at
/// what local time, and the already-localised notification text
/// (Dart owns EN/MM; native only posts what it is given).
class RoutineReminderSpec {
  const RoutineReminderSpec({
    required this.name,
    required this.minutes,
    required this.title,
    required this.body,
  });

  final String name;

  /// Minutes since local midnight, 0-1439.
  final int minutes;
  final String title;
  final String body;

  Map<String, Object?> toMap() => {
    'name': name,
    'minutes': minutes,
    'title': title,
    'body': body,
  };
}

class AndroidCompanion {
  AndroidCompanion({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('mm_freefall/companion');

  final MethodChannel _channel;

  /// Called when the floating window's Stop button is tapped.
  /// Dart stops any run, turns the toggle off and hides the
  /// window (native has already removed it).
  void Function()? onOverlayStopRequested;

  /// Called when native removed the floating window because the
  /// overlay permission was revoked while it was showing.
  void Function()? onOverlayPermissionLost;

  /// Registers the native->Dart callbacks. Safe to call once at
  /// start-up; unknown native calls are ignored.
  void listenForOverlayEvents() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'overlayStopRequested':
          onOverlayStopRequested?.call();
        case 'overlayPermissionLost':
          onOverlayPermissionLost?.call();
      }
      return null;
    });
  }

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

  /// The reminder specs for [routines] (only those with a daily
  /// time), with notification text from the caller's language.
  /// Pure, so the mapping is unit-tested without a phone.
  static List<RoutineReminderSpec> reminderSpecs(
    List<Routine> routines, {
    required String Function(Routine routine) titleFor,
    required String Function(Routine routine) bodyFor,
  }) => [
    for (final routine in routines)
      if (routine.reminderMinutes != null)
        RoutineReminderSpec(
          name: routine.name,
          minutes: routine.reminderMinutes!,
          title: titleFor(routine),
          body: bodyFor(routine),
        ),
  ];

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

  /// Shows (or updates) the floating companion window with
  /// [status] text and a [stopLabel] button. Native refuses —
  /// returns false — when the overlay permission is not granted,
  /// so a stale Dart state can never draw without the grant.
  Future<bool> showOverlay({
    required String status,
    required String stopLabel,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('showOverlay', {
            'status': status,
            'stopLabel': stopLabel,
          }) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Removes the floating companion window if it is showing.
  Future<bool> hideOverlay() async {
    try {
      return await _channel.invokeMethod<bool>('hideOverlay') == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Syncs the daily routine-reminder alarms/notifications to
  /// [specs] (empty clears them). Returns whether Android
  /// accepted the sync; false off Android. Scheduling never runs
  /// a routine — the notification only opens the app.
  Future<bool> syncRoutineReminders(List<RoutineReminderSpec> specs) async {
    try {
      return await _channel.invokeMethod<bool>('syncRoutineReminders', {
            'reminders': [for (final spec in specs) spec.toMap()],
          }) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Asks for the Android 13+ notification permission (only when
  /// the user just set a reminder). Returns true when
  /// notifications may be posted (already granted, older Android,
  /// or the request was shown — the system dialog decides; the
  /// in-app due banner works either way).
  Future<bool> requestNotificationPermission() async {
    try {
      return await _channel.invokeMethod<bool>(
            'requestNotificationPermission',
          ) ==
          true;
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
