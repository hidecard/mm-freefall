import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/accessibility_status.dart';
import 'package:mm_freefall/engine/android_companion.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/routines.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/engine/update_check.dart';
import 'package:mm_freefall/engine/voice_input.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/screens/home_screen.dart';

// Phase 12 (v1.2.0): Android floating companion overlay (real
// WindowManager window, permission + default-OFF toggle, tap
// opens app, Stop removes, permission loss removes), routine
// daily schedule reminder (AlarmManager notification + in-app
// due banner, never auto-run, tap Run to confirm), and the
// one-tap voice diagnostics test (EN/MM).

class FakeAccessibility extends AccessibilityChecker {
  @override
  Future<AccessibilityStatus> check() async => const AccessibilityStatus(
    state: AccessibilityState.enabled,
    serviceBound: true,
  );
  @override
  Future<bool> openSettings() async => true;
}

class FakeCompanion extends AndroidCompanion {
  FakeCompanion({this.overlay = OverlayPermissionState.denied});
  OverlayPermissionState overlay;
  final List<String> shownStatuses = [];
  int hideCalls = 0;
  int moveToBackCalls = 0;
  int notificationRequests = 0;
  List<RoutineReminderSpec> synced = const [];

  @override
  Future<OverlayPermissionState> overlayStatus() async => overlay;
  @override
  Future<bool> openOverlaySettings() async => true;
  @override
  Future<bool> showOverlay({
    required String status,
    required String stopLabel,
  }) async {
    if (overlay != OverlayPermissionState.granted) return false;
    shownStatuses.add('$status|$stopLabel');
    return true;
  }

  @override
  Future<bool> hideOverlay() async {
    hideCalls++;
    return true;
  }

  @override
  Future<bool> syncRoutineReminders(List<RoutineReminderSpec> specs) async {
    synced = specs;
    return true;
  }

  @override
  Future<bool> requestNotificationPermission() async {
    notificationRequests++;
    return true;
  }

  @override
  Future<bool> moveToBack() async {
    moveToBackCalls++;
    return true;
  }
}

class FakeVoice extends VoiceInput {
  FakeVoice() : super(nativeSupported: true, viaBrainWhisper: false);

  final controller = StreamController<VoiceEvent>.broadcast();
  String? startedLocale;
  int cancelCalls = 0;

  @override
  Stream<VoiceEvent> get events => controller.stream;

  @override
  Future<VoiceDiagnostics?> diagnostics() async => const VoiceDiagnostics(
    recognizerAvailable: true,
    recognizerComponent: 'com.example.voice/.RecognitionService',
    dialogComponent: 'com.example.voice/.DialogActivity',
    micPermission: 'granted',
  );

  @override
  Future<VoiceStartResult> start(String locale) async {
    startedLocale = locale;
    return const VoiceStartResult(ok: true);
  }

  @override
  Future<void> cancel() async => cancelCalls++;
}

Widget wrap(Widget child, {Brightness brightness = Brightness.light}) =>
    MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        brightness: brightness,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0E7C66),
          brightness: brightness,
        ),
      ),
      home: child,
    );

HomeScreen home({
  MemorySettingsStore? store,
  FakeCompanion? companion,
  VoiceInput? voice,
}) => HomeScreen(
  store: store ?? MemorySettingsStore(),
  voice: voice ?? VoiceInput(nativeSupported: false, viaBrainWhisper: false),
  capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
  accessibilityChecker: FakeAccessibility(),
  androidCompanion: companion ?? FakeCompanion(),
);

Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(finder);
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('routine reminder schedule (v1.2.0)', () {
    test('parse/format reminder time, no guessing', () {
      expect(Routines.parseReminderTime('07:30'), 450);
      expect(Routines.parseReminderTime('7:05'), 425);
      expect(Routines.parseReminderTime('23:59'), 1439);
      expect(Routines.parseReminderTime('24:00'), isNull);
      expect(Routines.parseReminderTime('7:60'), isNull);
      expect(Routines.parseReminderTime('7am'), isNull);
      expect(Routines.formatReminderTime(450), '07:30');
      expect(Routines.formatReminderTime(0), '00:00');
    });

    test('due only after today time, once a day, never before', () {
      const routine = Routine(
        name: 'Morning',
        steps: ['scroll down'],
        reminderMinutes: 450,
      );
      expect(Routines.isDue(routine, DateTime(2027, 1, 2, 7, 29)), isFalse);
      expect(Routines.isDue(routine, DateTime(2027, 1, 2, 7, 30)), isTrue);
      expect(Routines.isDue(routine, DateTime(2027, 1, 2, 23, 0)), isTrue);
      final shown = routine.copyWith(reminderLastShownDay: '2027-01-02');
      expect(Routines.isDue(shown, DateTime(2027, 1, 2, 23, 0)), isFalse);
      expect(Routines.isDue(shown, DateTime(2027, 1, 3, 7, 31)), isTrue);
      const noReminder = Routine(name: 'X', steps: ['scroll down']);
      expect(Routines.isDue(noReminder, DateTime(2027, 1, 2, 23)), isFalse);
    });

    test('next reminder is today if ahead, else tomorrow', () {
      const routine = Routine(
        name: 'Morning',
        steps: ['scroll down'],
        reminderMinutes: 450,
      );
      expect(
        Routines.nextReminderAt(routine, DateTime(2027, 1, 2, 6)),
        DateTime(2027, 1, 2, 7, 30),
      );
      expect(
        Routines.nextReminderAt(routine, DateTime(2027, 1, 2, 7, 30)),
        DateTime(2027, 1, 3, 7, 30),
      );
      expect(
        Routines.nextReminderAt(
          const Routine(name: 'X', steps: ['a']),
          DateTime(2027),
        ),
        isNull,
      );
    });

    test('validate rejects out-of-range reminder', () {
      expect(
        Routines.validate('A', ['scroll down'], reminderMinutes: 1440),
        isNotEmpty,
      );
      expect(
        Routines.validate('A', ['scroll down'], reminderMinutes: 450),
        isEmpty,
      );
    });

    test('export/import round-trips remind line; bad time errors', () {
      const routines = [
        Routine(
          name: 'Morning မနက်',
          steps: ['open Chrome', 'အောက်ဆင်း'],
          reminderMinutes: 450,
        ),
        Routine(name: 'Reading', steps: ['scroll down']),
      ];
      final text = Routines.exportText(routines);
      expect(text, contains('remind: 07:30'));
      final back = Routines.importText(text);
      expect(back.isOk, isTrue);
      expect(back.routines.first.reminderMinutes, 450);
      expect(back.routines.last.reminderMinutes, isNull);

      final bad = Routines.importText(
        'name: Morning\nremind: 25:99\n- scroll down',
      );
      expect(bad.isOk, isFalse);
      expect(bad.errors.join(), contains('07:30'));
    });

    test('stored decode keeps reminder, drops tampered values', () {
      final encoded = Routines.encodeList(const [
        Routine(
          name: 'Morning',
          steps: ['scroll down'],
          reminderMinutes: 450,
          reminderLastShownDay: '2027-01-02',
        ),
      ]);
      final decoded = Routines.decodeList(encoded);
      expect(decoded.single.reminderMinutes, 450);
      expect(decoded.single.reminderLastShownDay, '2027-01-02');
      // Out-of-range stored reminder: routine rejected on decode.
      expect(
        Routines.decodeList(
          '[{"name":"A","steps":["scroll down"],"reminderMinutes":9999}]',
        ),
        isEmpty,
      );
    });

    test('reminder specs carry localised text, skip unscheduled', () {
      final specs = AndroidCompanion.reminderSpecs(
        const [
          Routine(name: 'Morning', steps: ['a'], reminderMinutes: 450),
          Routine(name: 'Reading', steps: ['b']),
        ],
        titleFor: (r) => 'Title ${r.name}',
        bodyFor: (_) => 'Tap to confirm',
      );
      expect(specs.length, 1);
      expect(specs.single.minutes, 450);
      expect(specs.single.title, 'Title Morning');
    });
  });

  group('companion channel (v1.2.0)', () {
    test('show/hide/sync go over the channel with exact args', () async {
      const channel = MethodChannel('mm_freefall/companion');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final companion = AndroidCompanion(channel: channel);
      expect(
        await companion.showOverlay(status: 'Ready', stopLabel: 'Stop'),
        isTrue,
      );
      expect(await companion.hideOverlay(), isTrue);
      expect(
        await companion.syncRoutineReminders(const [
          RoutineReminderSpec(
            name: 'Morning',
            minutes: 450,
            title: 'T',
            body: 'B',
          ),
        ]),
        isTrue,
      );
      expect(calls.map((c) => c.method), [
        'showOverlay',
        'hideOverlay',
        'syncRoutineReminders',
      ]);
      expect((calls.first.arguments as Map)['status'], 'Ready');
      final reminders =
          (calls.last.arguments as Map)['reminders'] as List<Object?>;
      expect((reminders.single as Map)['minutes'], 450);
    });

    test('floating toggle defaults off and persists', () {
      const defaults = PersistedSettings(provider: ProviderSettings());
      expect(defaults.floatingCompanion, isFalse);
      final encoded = SecureSettingsStore.encode(
        defaults.copyWith(floatingCompanion: true),
      );
      expect(SecureSettingsStore.decode(encoded)!.floatingCompanion, isTrue);
    });
  });

  group('voice test report (v1.2.0)', () {
    const diagnostics = VoiceDiagnostics(
      recognizerAvailable: true,
      recognizerComponent: 'com.example/.Svc',
      dialogComponent: 'com.example/.Dialog',
      micPermission: 'granted',
    );

    test('EN heard summary; export line omits transcript', () {
      const report = VoiceTestReport(
        locale: 'en-US',
        diagnostics: diagnostics,
        transcript: 'scroll down',
      );
      expect(report.heard, isTrue);
      expect(report.summary(burmese: false), contains('Heard: "scroll down"'));
      expect(report.summary(burmese: false), contains('Nothing was run'));
      expect(report.exportLine, contains('heard speech OK'));
      expect(report.exportLine, isNot(contains('scroll down')));
    });

    test('MM error summary', () {
      const report = VoiceTestReport(
        locale: 'my-MM',
        diagnostics: diagnostics,
        error: 'အသံ မရပါ',
      );
      expect(report.heard, isFalse);
      expect(report.summary(burmese: true), contains('အသံစမ်းတာ (my-MM)'));
      expect(report.summary(burmese: true), contains('အသံ မရပါ'));
    });
  });

  group('floating companion UI (v1.2.0)', () {
    testWidgets('denied: toggle stays off, nothing drawn', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      final companion = FakeCompanion();
      await tester.pumpWidget(wrap(home(store: store, companion: companion)));
      await tester.pump();
      await scrollTo(
        tester,
        find.byKey(const ValueKey('floating-companion-switch')),
      );
      await tester.tap(find.byKey(const ValueKey('floating-companion-switch')));
      await tester.pumpAndSettle();
      expect(companion.shownStatuses, isEmpty);
      expect(
        find.textContaining('needs the overlay permission'),
        findsOneWidget,
      );
      expect((await store.load())?.floatingCompanion ?? false, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('granted: shows Ready, Stop callback removes + '
        'toggle off, permission loss removes', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      final companion = FakeCompanion(overlay: OverlayPermissionState.granted);
      await tester.pumpWidget(wrap(home(store: store, companion: companion)));
      await tester.pump();
      await scrollTo(
        tester,
        find.byKey(const ValueKey('floating-companion-switch')),
      );
      await tester.tap(find.byKey(const ValueKey('floating-companion-switch')));
      await tester.pumpAndSettle();
      expect(companion.shownStatuses, contains('Ready|Stop'));
      expect((await store.load())!.floatingCompanion, isTrue);
      expect(find.textContaining('is showing'), findsWidgets);

      // Native Stop button callback.
      companion.onOverlayStopRequested!();
      await tester.pumpAndSettle();
      expect(companion.hideCalls, greaterThan(0));
      expect((await store.load())!.floatingCompanion, isFalse);

      // Turn back on, then permission revoked while showing.
      await tester.tap(find.byKey(const ValueKey('floating-companion-switch')));
      await tester.pumpAndSettle();
      expect((await store.load())!.floatingCompanion, isTrue);
      companion.overlay = OverlayPermissionState.denied;
      companion.onOverlayPermissionLost!();
      await tester.pumpAndSettle();
      expect(find.textContaining('Not allowed'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('routine reminder UI (v1.2.0)', () {
    Routine dueRoutine() {
      final now = DateTime.now();
      return Routine(
        name: 'Due routine',
        steps: const ['scroll down'],
        reminderMinutes: now.hour * 60 + now.minute,
      );
    }

    testWidgets('due banner asks, dismiss marks today, nothing ran', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      await store.save(
        PersistedSettings(
          provider: const ProviderSettings(),
          routines: [dueRoutine()],
        ),
      );
      final companion = FakeCompanion(overlay: OverlayPermissionState.granted);
      await tester.pumpWidget(wrap(home(store: store, companion: companion)));
      await tester.pump();
      // Reminder synced to Android on load.
      expect(companion.synced.length, 1);
      expect(companion.synced.single.name, 'Due routine');

      await scrollTo(
        tester,
        find.byKey(const ValueKey('routine-due-Due routine')),
      );
      expect(find.textContaining('Nothing has run'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('routine-due-dismiss-Due routine')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('routine-due-Due routine')),
        findsNothing,
      );
      final saved = (await store.load())!.routines.single;
      expect(saved.reminderLastShownDay, Routines.dayKey(DateTime.now()));
      expect(tester.takeException(), isNull);
    });

    testWidgets('due banner Run tap runs under mode rules', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      await store.save(
        PersistedSettings(
          provider: const ProviderSettings(),
          routines: [dueRoutine()],
        ),
      );
      await tester.pumpWidget(wrap(home(store: store)));
      await tester.pump();
      await scrollTo(
        tester,
        find.byKey(const ValueKey('routine-due-run-Due routine')),
      );
      await tester.tap(
        find.byKey(const ValueKey('routine-due-run-Due routine')),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 350));
      }
      expect(
        find.byKey(const ValueKey('routine-due-Due routine')),
        findsNothing,
      );
      expect(
        (await store.load())!.routines.single.reminderLastShownDay,
        Routines.dayKey(DateTime.now()),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('editor sets daily reminder, syncs + asks permission', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      final companion = FakeCompanion();
      await tester.pumpWidget(wrap(home(store: store, companion: companion)));
      await tester.pump();
      await scrollTo(tester, find.byKey(const ValueKey('routine-new')));
      await tester.tap(find.byKey(const ValueKey('routine-new')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('routine-name')),
        'Morning',
      );
      await tester.enterText(
        find.byKey(const ValueKey('routine-steps')),
        'scroll down',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('routine-reminder-switch')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('routine-reminder-switch')),
          matching: find.byType(Switch),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('routine-reminder-time')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Reminder time: 07:00'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('routine-save')));
      await tester.pumpAndSettle();
      final saved = (await store.load())!.routines.single;
      expect(saved.reminderMinutes, 420);
      expect(companion.synced.single.minutes, 420);
      expect(companion.notificationRequests, 1);
      expect(tester.takeException(), isNull);
    });
  });

  group('voice test UI (v1.2.0)', () {
    testWidgets('EN one tap listens, shows heard, ask box untouched', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final voice = FakeVoice();
      await tester.pumpWidget(wrap(home(voice: voice)));
      await tester.pump();
      // Pre-fill the ask box: the test must not overwrite it.
      await tester.enterText(find.byType(TextField).first, 'keep me');
      await scrollTo(tester, find.byKey(const ValueKey('voice-test')));
      await tester.tap(find.byKey(const ValueKey('voice-test')));
      await tester.pump();
      await tester.pump();
      expect(voice.startedLocale, 'en-US');
      expect(find.textContaining('Listening (en-US)'), findsOneWidget);
      expect(
        find.textContaining('microphone permission granted'),
        findsOneWidget,
      );

      voice.controller.add(
        const VoiceEvent(VoiceEventType.finalResult, text: 'scroll down'),
      );
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Heard: "scroll down"'), findsOneWidget);
      expect(find.textContaining('Nothing was run'), findsOneWidget);
      // Scroll back to the ask box: still the user's text.
      for (var i = 0; i < 12 && find.text('keep me').evaluate().isEmpty; i++) {
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, 700),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(find.text('keep me'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MM one tap listens in my-MM, MM result', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final voice = FakeVoice();
      await tester.pumpWidget(wrap(home(voice: voice)));
      await tester.pump();
      await tester.tap(find.text('မြန်မာ'));
      await tester.pump();
      await scrollTo(tester, find.byKey(const ValueKey('voice-test')));
      expect(find.text('အသံ စမ်းပါ'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('voice-test')));
      await tester.pump();
      await tester.pump();
      expect(voice.startedLocale, 'my-MM');
      voice.controller.add(
        const VoiceEvent(VoiceEventType.finalResult, text: 'အောက်ဆင်း'),
      );
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('ကြားပါတယ်: "အောက်ဆင်း"'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('native + version (v1.2.0)', () {
    test('app version is 1.3.1 and pubspec build is +16', () {
      expect(UpdateChecker.currentAppVersion, '1.3.1');
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 1.3.1+16'));
      // No new dependency for overlay/reminders/voice test.
      final deps = pubspec.split('dev_dependencies:').first;
      expect(deps, contains('flutter_secure_storage'));
      expect(deps, isNot(contains('overlay')));
      expect(deps, isNot(contains('notification')));
      expect(deps, isNot(contains('alarm')));
    });

    test('android overlay window is real and permission-gated', () {
      final main = File(
        'android/app/src/main/kotlin/net/arkaryan/mm_freefall/'
        'MainActivity.kt',
      ).readAsStringSync();
      expect(main, contains('TYPE_APPLICATION_OVERLAY'));
      expect(main, contains('WindowManager'));
      expect(main, contains('addView(container, params)'));
      expect(main, contains('removeView(view)'));
      expect(main, contains('overlayStopRequested'));
      expect(main, contains('overlayPermissionLost'));
      // Grant re-checked natively before drawing + polled.
      expect(main, contains('if (!Settings.canDrawOverlays(this))'));
      expect(main, contains('overlayPermissionPoll'));
      expect(
        main,
        contains('hideFloatingOverlay()\n        voiceGeneration++'),
      );
    });

    test('android reminder alarm + notification + boot restore', () {
      final reminders = File(
        'android/app/src/main/kotlin/net/arkaryan/mm_freefall/'
        'RoutineReminders.kt',
      ).readAsStringSync();
      expect(reminders, contains('AlarmManager'));
      expect(reminders, contains('setAndAllowWhileIdle'));
      expect(reminders, contains('NotificationCompat.Builder'));
      expect(reminders, contains('ACTION_BOOT_COMPLETED'));
      expect(reminders, contains('stillSaved'));
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(manifest, contains('SYSTEM_ALERT_WINDOW'));
      expect(manifest, contains('RECEIVE_BOOT_COMPLETED'));
      expect(manifest, contains('.RoutineReminderReceiver'));
      expect(manifest, contains('.RoutineBootReceiver'));
      expect(manifest, isNot(contains('SCHEDULE_EXACT_ALARM')));
    });
  });
}
