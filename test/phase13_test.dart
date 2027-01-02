import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/accessibility_status.dart';
import 'package:mm_freefall/engine/android_companion.dart';
import 'package:mm_freefall/engine/brain_status.dart';
import 'package:mm_freefall/engine/first_run_checklist.dart';
import 'package:mm_freefall/engine/instant_commands.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/routines.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/engine/update_check.dart';
import 'package:mm_freefall/engine/voice_input.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/screens/home_screen.dart';

// Phase 13 (v1.3.0): first-run checklist progress (persisted
// flags + live state, dismiss/restore), routine templates
// EN/MM (tap to save, never run), floating-companion drag
// position persisted + clamped natively, and an
// accessibility/voice/overlay status dashboard audited at
// phone and desktop widths, light/dark, EN/MM.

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
  int overlayChecks = 0;

  @override
  Future<OverlayPermissionState> overlayStatus() async {
    overlayChecks++;
    return overlay;
  }

  @override
  Future<bool> openOverlaySettings() async => true;
  @override
  Future<bool> showOverlay({
    required String status,
    required String stopLabel,
  }) async => overlay == OverlayPermissionState.granted;
  @override
  Future<bool> hideOverlay() async => true;
  @override
  Future<bool> syncRoutineReminders(List<RoutineReminderSpec> specs) async =>
      true;
}

class FakeVoice extends VoiceInput {
  FakeVoice() : super(nativeSupported: true, viaBrainWhisper: false);
  final controller = StreamController<VoiceEvent>.broadcast();
  String? startedLocale;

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
  Future<void> cancel() async {}
}

class FakeBrain extends BrainStatusChecker {
  @override
  Future<BrainHealth> check() async =>
      const BrainHealth(BrainHealthStatus.notRunning);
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
  AppPlatform platform = AppPlatform.android,
}) => HomeScreen(
  store: store ?? MemorySettingsStore(),
  voice: voice ?? VoiceInput(nativeSupported: false, viaBrainWhisper: false),
  capabilities: PlatformCapabilities.forPlatform(platform),
  accessibilityChecker: FakeAccessibility(),
  androidCompanion: companion ?? FakeCompanion(),
  brainChecker: FakeBrain(),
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

  group('first-run checklist model (v1.3.0)', () {
    test('android: all six steps, progress + next step', () {
      final checklist = FirstRunChecklist.build(
        demoTried: false,
        providerReady: false,
        isAndroid: true,
        accessibilityEnabled: true,
        voiceSupported: true,
        voiceTestHeard: false,
        overlayGranted: false,
        hasRoutine: false,
      );
      expect(checklist.total, 6);
      expect(checklist.completed, 1);
      expect(checklist.fraction, closeTo(1 / 6, 0.001));
      expect(checklist.nextStep, FirstRunStep.tryDemo);
      expect(checklist.isComplete, isFalse);
      expect(
        checklist.items
            .firstWhere((i) => i.step == FirstRunStep.accessibility)
            .optional,
        isTrue,
      );
    });

    test('desktop: android/voice steps excluded, not stuck at 0', () {
      final checklist = FirstRunChecklist.build(
        demoTried: true,
        providerReady: false,
        isAndroid: false,
        accessibilityEnabled: false,
        voiceSupported: false,
        voiceTestHeard: false,
        overlayGranted: false,
        hasRoutine: true,
      );
      expect(checklist.total, 3);
      // Trying the demo also completes the provider step (Demo
      // is the preselected provider).
      expect(checklist.completed, 3);
      expect(checklist.isComplete, isTrue);
      expect(checklist.nextStep, isNull);
      expect(checklist.fraction, 1);
    });

    test('revoked permission un-checks its step (live state)', () {
      FirstRunChecklist build(bool overlay) => FirstRunChecklist.build(
        demoTried: true,
        providerReady: true,
        isAndroid: true,
        accessibilityEnabled: true,
        voiceSupported: true,
        voiceTestHeard: true,
        overlayGranted: overlay,
        hasRoutine: true,
      );
      expect(build(true).isComplete, isTrue);
      expect(build(false).completed, 5);
      expect(build(false).nextStep, FirstRunStep.overlay);
    });

    test('checklist flags round-trip; old settings default off', () {
      const settings = PersistedSettings(
        provider: ProviderSettings(),
        firstRunDemoTried: true,
        firstRunProviderSetupDone: true,
        firstRunVoiceTestHeard: true,
        firstRunChecklistDismissed: true,
      );
      final decoded = SecureSettingsStore.decode(
        SecureSettingsStore.encode(settings),
      )!;
      expect(decoded.firstRunDemoTried, isTrue);
      expect(decoded.firstRunProviderSetupDone, isTrue);
      expect(decoded.firstRunVoiceTestHeard, isTrue);
      expect(decoded.firstRunChecklistDismissed, isTrue);

      final old = SecureSettingsStore.decode({'provider_kind': 'demo'})!;
      expect(old.firstRunDemoTried, isFalse);
      expect(old.firstRunChecklistDismissed, isFalse);
    });
  });

  group('routine templates EN/MM (v1.3.0)', () {
    test('six templates, unique ids, both languages valid', () {
      expect(Routines.templates.length, 6);
      expect(
        Routines.templates.map((t) => t.id).toSet().length,
        Routines.templates.length,
      );
      const instant = InstantCommands();
      for (final template in Routines.templates) {
        for (final burmese in [false, true]) {
          final routine = template.toRoutine(burmese: burmese);
          expect(
            Routines.validate(routine.name, routine.steps),
            isEmpty,
            reason: '${template.id} burmese=$burmese',
          );
          expect(routine.reminderMinutes, isNull);
          for (final step in routine.steps) {
            expect(
              instant.parse(step),
              isNotNull,
              reason: '${template.id} step "$step" must be instant',
            );
          }
          // No template step ever needs a safety confirmation.
          expect(
            Routines.planNeedsConfirmation(Routines.plan(routine)),
            isFalse,
            reason: template.id,
          );
        }
        expect(template.nameMm, isNot(template.nameEn));
        expect(template.stepsMm, isNot(template.stepsEn));
      }
    });

    test('adding twice dedupes the name, never overwrites', () {
      final template = Routines.templates.firstWhere((t) => t.id == 'reading');
      final first = template.toRoutine(burmese: false);
      final second = template.toRoutine(
        burmese: false,
        existingNames: [first.name],
      );
      final third = template.toRoutine(
        burmese: false,
        existingNames: [first.name, second.name],
      );
      expect(first.name, 'Reading');
      expect(second.name, 'Reading (2)');
      expect(third.name, 'Reading (3)');
      final mm = template.toRoutine(burmese: true);
      expect(mm.name, 'ဖတ်ပါ');
      expect(mm.steps.first, 'အောက်ဆင်း');
    });
  });

  group('checklist + dashboard UI (v1.3.0)', () {
    testWidgets('phone: progress, dashboard tiles, template add', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      await tester.pumpWidget(wrap(home(store: store)));
      await tester.pump();
      await tester.pump();

      // Accessibility on (fake), voice unsupported, overlay off:
      // 1 of 5 applicable steps done.
      expect(find.byKey(const ValueKey('first-run-checklist')), findsOneWidget);
      expect(find.text('1 of 5 done'), findsWidgets);
      expect(
        find.byKey(const ValueKey('first-run-step-accessibility')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('first-run-go-tryDemo')),
        findsOneWidget,
      );

      await scrollTo(tester, find.byKey(const ValueKey('status-dashboard')));
      expect(
        find.byKey(const ValueKey('status-accessibility')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('status-voice')), findsOneWidget);
      expect(find.byKey(const ValueKey('status-overlay')), findsOneWidget);
      expect(find.text('Not on this platform'), findsOneWidget);
      expect(find.textContaining('Not allowed — no floating'), findsOneWidget);
      expect(find.textContaining('Enabled — Drive/Background'), findsOneWidget);

      // Template tap saves only; checklist routine step completes.
      await scrollTo(
        tester,
        find.byKey(const ValueKey('routine-template-reading')),
      );
      await tester.tap(find.byKey(const ValueKey('routine-template-reading')));
      await tester.pump();
      await tester.pump();
      final saved = await store.load();
      expect(saved!.routines.single.name, 'Reading');
      expect(saved.routines.single.steps, [
        'scroll down',
        'scroll down',
        'zoom in',
      ]);
      expect(find.textContaining('Nothing was run'), findsWidgets);

      // Second tap dedupes.
      await tester.tap(find.byKey(const ValueKey('routine-template-reading')));
      await tester.pump();
      await tester.pump();
      expect((await store.load())!.routines.length, 2);
      expect((await store.load())!.routines.last.name, 'Reading (2)');
      expect(tester.takeException(), isNull);
    });

    testWidgets('dismiss persists, dashboard brings checklist back', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      await tester.pumpWidget(wrap(home(store: store)));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('first-run-dismiss')));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('first-run-checklist')), findsNothing);
      expect((await store.load())!.firstRunChecklistDismissed, isTrue);

      await scrollTo(
        tester,
        find.byKey(const ValueKey('status-show-checklist')),
      );
      await tester.tap(find.byKey(const ValueKey('status-show-checklist')));
      await tester.pump();
      await tester.pump();
      expect((await store.load())!.firstRunChecklistDismissed, isFalse);
      // Back at the top of the list.
      for (
        var i = 0;
        i < 12 &&
            find
                .byKey(const ValueKey('first-run-checklist'))
                .evaluate()
                .isEmpty;
        i++
      ) {
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, 700),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(find.byKey(const ValueKey('first-run-checklist')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('demo + voice test complete their checklist steps', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      final voice = FakeVoice();
      await tester.pumpWidget(wrap(home(store: store, voice: voice)));
      await tester.pump();
      await tester.pump();
      // 6 steps with voice; accessibility done = 1 of 6.
      expect(find.text('1 of 6 done'), findsWidgets);

      await tester.ensureVisible(find.textContaining('See it work'));
      await tester.pump();
      await tester.tap(find.textContaining('See it work'));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 350));
      }
      expect((await store.load())!.firstRunDemoTried, isTrue);

      await scrollTo(tester, find.byKey(const ValueKey('status-test-voice')));
      await tester.tap(find.byKey(const ValueKey('status-test-voice')));
      await tester.pump();
      await tester.pump();
      expect(voice.startedLocale, 'en-US');
      voice.controller.add(
        const VoiceEvent(VoiceEventType.finalResult, text: 'scroll down'),
      );
      await tester.pump();
      await tester.pump();
      expect((await store.load())!.firstRunVoiceTestHeard, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('dashboard refresh re-checks overlay', (tester) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final companion = FakeCompanion();
      await tester.pumpWidget(wrap(home(companion: companion)));
      await tester.pump();
      await tester.pump();
      final before = companion.overlayChecks;
      await scrollTo(
        tester,
        find.byKey(const ValueKey('status-dashboard-refresh')),
      );
      await tester.tap(find.byKey(const ValueKey('status-dashboard-refresh')));
      await tester.pump();
      await tester.pump();
      expect(companion.overlayChecks, greaterThan(before));
      expect(tester.takeException(), isNull);
    });
  });

  group('phone/desktop audit (v1.3.0)', () {
    for (final (size, brightness, burmese) in [
      (const Size(320, 640), Brightness.light, false),
      (const Size(390, 844), Brightness.dark, true),
      (const Size(1280, 900), Brightness.light, false),
      (const Size(1280, 900), Brightness.dark, true),
    ]) {
      testWidgets('${size.width.toInt()}px ${brightness.name} '
          '${burmese ? 'MM' : 'EN'}: dashboard, no overflow', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final oldOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          debugPrint('AUDIT DETAIL: ${details.context?.toStringDeep()}');
          debugPrint('AUDIT INFO: ${details.informationCollector?.call()}');
          oldOnError?.call(details);
        };
        addTearDown(() => FlutterError.onError = oldOnError);
        final desktop = size.width >= 900;
        await tester.pumpWidget(
          wrap(
            home(
              voice: FakeVoice(),
              platform: desktop ? AppPlatform.linux : AppPlatform.android,
            ),
            brightness: brightness,
          ),
        );
        await tester.pump();
        await tester.pump();
        if (burmese) {
          await tester.tap(find.text('မြန်မာ'));
          await tester.pump();
        }
        await scrollTo(tester, find.byKey(const ValueKey('status-dashboard')));
        expect(find.byKey(const ValueKey('status-dashboard')), findsOneWidget);
        expect(find.byKey(const ValueKey('status-voice')), findsOneWidget);
        if (desktop) {
          // Accessibility + overlay honestly not applicable.
          expect(
            find.text(burmese ? 'ဒီ platform မှာ မပါ' : 'Not on this platform'),
            findsWidgets,
          );
        }
        await scrollTo(
          tester,
          find.byKey(const ValueKey('routine-template-morning')),
        );
        expect(
          find.byKey(const ValueKey('routine-template-morning')),
          findsOneWidget,
        );
        final exception = tester.takeException();
        if (exception != null) {
          debugPrint('AUDIT EXCEPTION: $exception');
        }
        expect(exception, isNull);
      });
    }
  });

  group('native drag position + version (v1.3.0)', () {
    test('floating companion position persists and clamps', () {
      final main = File(
        'android/app/src/main/kotlin/net/arkaryan/mm_freefall/'
        'MainActivity.kt',
      ).readAsStringSync();
      expect(main, contains('getSharedPreferences("mm_freefall_companion"'));
      expect(main, contains('putInt("overlay_x", params.x)'));
      expect(main, contains('putInt("overlay_y", params.y)'));
      expect(main, contains('getInt("overlay_x", dp(12))'));
      expect(main, contains('getInt("overlay_y", dp(72))'));
      expect(main, contains('params.x.coerceIn(0, maxX)'));
      expect(main, contains('params.y.coerceIn(0, maxY)'));
      expect(main, contains('MotionEvent.ACTION_CANCEL'));
      expect(main, contains('saveOverlayPosition(params)'));
      // Permission gate from v1.2.0 still first.
      expect(main, contains('if (!Settings.canDrawOverlays(this))'));
    });

    test('app version is 1.3.0 and pubspec build is +15', () {
      expect(UpdateChecker.currentAppVersion, '1.3.0');
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 1.3.0+15'));
      // No new dependency for checklist/templates/dashboard.
      final deps = pubspec.split('dev_dependencies:').first;
      expect(deps, isNot(contains('shared_preferences')));
    });
  });
}
