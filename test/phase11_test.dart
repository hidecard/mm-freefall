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

// Phase 11 (v1.1.0): routines (named instant/Demo lists, mode
// rules + safety gate per step, secure persist, import/export
// text), Android background auto-minimize (opt-in + consent),
// overlay permission status/settings + in-app companion, and the
// phone/desktop audit.

class FakeAccessibility extends AccessibilityChecker {
  FakeAccessibility(this.status);
  final AccessibilityStatus status;
  @override
  Future<AccessibilityStatus> check() async => status;
  @override
  Future<bool> openSettings() async => true;
}

class FakeCompanion extends AndroidCompanion {
  FakeCompanion({this.overlay = OverlayPermissionState.denied});
  OverlayPermissionState overlay;
  bool openedOverlaySettings = false;
  int moveToBackCalls = 0;
  bool moveResult = true;
  @override
  Future<OverlayPermissionState> overlayStatus() async => overlay;
  @override
  Future<bool> openOverlaySettings() async {
    openedOverlaySettings = true;
    return true;
  }

  @override
  Future<bool> moveToBack() async {
    moveToBackCalls++;
    return moveResult;
  }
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
  AppPlatform platform = AppPlatform.linux,
  FakeCompanion? companion,
}) => HomeScreen(
  store: store ?? MemorySettingsStore(),
  voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
  capabilities: PlatformCapabilities.forPlatform(platform),
  accessibilityChecker: FakeAccessibility(
    const AccessibilityStatus(
      state: AccessibilityState.enabled,
      serviceBound: true,
    ),
  ),
  androidCompanion: companion ?? FakeCompanion(),
);

Future<void> scrollEveryPane(WidgetTester tester) async {
  // Phone: one list. Desktop: left + right panes scroll separately;
  // audit both so the right-pane cards are really laid out.
  for (var pane = 0; pane < 2; pane++) {
    for (var i = 0; i < 14; i++) {
      final scrollables = find.byType(Scrollable);
      if (scrollables.evaluate().length <= pane) break;
      await tester.drag(
        scrollables.at(pane),
        const Offset(0, -700),
        warnIfMissed: false,
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }
  await tester.pump();
  expect(tester.takeException(), isNull);
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

Future<void> scrollDownUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 20 && finder.evaluate().isEmpty; i++) {
    await tester.drag(
      find.byType(Scrollable).first,
      const Offset(0, -600),
      warnIfMissed: false,
    );
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> pumpRun(WidgetTester tester, {int steps = 30}) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 350));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('routines validation + planning (v1.1.0)', () {
    test('EN/MM routine validates; blanks dropped', () {
      expect(
        Routines.validate('Morning မနက်', ['scroll down', ' အောက်ဆင်း ', '']),
        isEmpty,
      );
      expect(Routines.cleanSteps([' a ', '', 'b']), ['a', 'b']);
    });

    test('empty name/steps, duplicate, limits are plain errors', () {
      expect(Routines.validate('', ['scroll down']), isNotEmpty);
      expect(Routines.validate('X', const []), isNotEmpty);
      expect(
        Routines.validate(
          'morning',
          ['scroll down'],
          existingNames: ['Morning'],
        ),
        contains(contains('already exists')),
      );
      // Editing keeps its own name.
      expect(
        Routines.validate(
          'Morning',
          ['scroll down'],
          existingNames: ['Morning'],
          replacingName: 'Morning',
        ),
        isEmpty,
      );
      expect(
        Routines.validate('X', List.filled(21, 'scroll down')),
        contains(contains('Too many steps')),
      );
    });

    test('password steps rejected EN + MM, never saved', () {
      expect(
        Routines.validate('X', ['type my password']),
        contains(contains('never types one')),
      );
      expect(
        Routines.validate('X', ['စကားဝှက် ရိုက်ပါ']),
        contains(contains('password')),
      );
    });

    test('plan expands instant + MM + demo, again chains', () {
      final plan = Routines.plan(
        const Routine(
          name: 'မနက်',
          steps: [
            'scroll down',
            'again',
            'အောက်ဆင်း',
            'open Chrome and search for weather',
          ],
        ),
      );
      final kinds = plan.map((a) => a.kind).toList();
      expect(kinds.first, ActionKind.note);
      expect(plan.first.label, contains('instant/Demo only'));
      expect(kinds, contains(ActionKind.scrollDown));
      // Demo line expanded offline: open + wait + find/click/type.
      expect(kinds, contains(ActionKind.openApp));
      expect(kinds, contains(ActionKind.typeText));
      // The Demo header note is not repeated per line.
      expect(
        plan.where((a) => a.label.startsWith('Demo plan (offline')),
        isEmpty,
      );
      expect(
        plan.where((a) => a.label.startsWith('Routine step')),
        hasLength(4),
      );
    });

    test('planNeedsConfirmation sees gate-risky steps only', () {
      expect(
        Routines.planNeedsConfirmation(
          Routines.plan(const Routine(name: 'A', steps: ['scroll down'])),
        ),
        isFalse,
      );
      expect(
        Routines.planNeedsConfirmation(
          Routines.plan(const Routine(name: 'A', steps: ['send it'])),
        ),
        isTrue,
      );
      expect(
        Routines.planNeedsConfirmation(
          Routines.plan(
            const Routine(name: 'A', steps: ['click the Send button']),
          ),
        ),
        isTrue,
      );
    });

    test('encode/decode round-trips; tampered password dropped', () {
      const routines = [
        Routine(name: 'Morning မနက်', steps: ['open Chrome', 'အောက်ဆင်း']),
        Routine(name: 'Reading', steps: ['scroll down']),
      ];
      expect(Routines.decodeList(Routines.encodeList(routines)), routines);
      final tampered = Routines.encodeList(const [
        Routine(name: 'Bad', steps: ['type password123']),
        Routine(name: 'Good', steps: ['scroll down']),
      ]);
      expect(Routines.decodeList(tampered).map((r) => r.name), ['Good']);
      expect(Routines.decodeList('not json'), isEmpty);
      expect(Routines.decodeList(null), isEmpty);
    });

    test('export/import round-trips multiple routines', () {
      const routines = [
        Routine(name: 'Morning မနက်', steps: ['open Chrome', 'အောက်ဆင်း']),
        Routine(name: 'Reading', steps: ['scroll down', 'next tab']),
      ];
      final text = Routines.exportText(routines);
      expect(text, startsWith(Routines.exportHeader));
      final result = Routines.importText(text);
      expect(result.isOk, isTrue, reason: '${result.errors}');
      expect(result.routines, routines);
    });

    test('import is tolerant but all-or-nothing on bad steps', () {
      final ok = Routines.importText(
        '# comment\nname: Solo\nscroll down\n* next tab\n',
      );
      expect(ok.isOk, isTrue);
      expect(ok.routines.single.steps, ['scroll down', 'next tab']);

      final bad = Routines.importText(
        'name: Good\n- scroll down\n---\nname: Bad\n- type my password\n',
      );
      expect(bad.isOk, isFalse);
      expect(bad.routines, isEmpty);
      expect(bad.errors.join(), contains('password'));

      expect(Routines.importText('- scroll down').isOk, isFalse);
      expect(Routines.importText('').isOk, isFalse);
    });
  });

  group('settings persistence (v1.1.0)', () {
    test('routines + auto-minimize round-trip, defaults safe', () {
      const saved = PersistedSettings(
        provider: ProviderSettings(),
        routines: [
          Routine(name: 'မနက်', steps: ['အောက်ဆင်း']),
        ],
        autoMinimizeInBackground: true,
      );
      final decoded = SecureSettingsStore.decode(
        SecureSettingsStore.encode(saved),
      )!;
      expect(decoded.routines, saved.routines);
      expect(decoded.autoMinimizeInBackground, isTrue);

      final old = SecureSettingsStore.decode({'provider_kind': 'demo'})!;
      expect(old.routines, isEmpty);
      expect(old.autoMinimizeInBackground, isFalse);
    });
  });

  group('android companion channel (v1.1.0)', () {
    test('overlay reply parsing never guesses', () {
      expect(
        AndroidCompanion.parseOverlayReply({'canDrawOverlays': true}),
        OverlayPermissionState.granted,
      );
      expect(
        AndroidCompanion.parseOverlayReply({'canDrawOverlays': false}),
        OverlayPermissionState.denied,
      );
      expect(
        AndroidCompanion.parseOverlayReply(null),
        OverlayPermissionState.unavailable,
      );
      expect(
        AndroidCompanion.parseOverlayReply({'canDrawOverlays': 'yes'}),
        OverlayPermissionState.unavailable,
      );
    });

    test('channel methods reach the native names', () async {
      final calls = <String>[];
      const channel = MethodChannel('mm_freefall/companion');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            return switch (call.method) {
              'overlayStatus' => {'canDrawOverlays': true},
              _ => true,
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final companion = AndroidCompanion();
      expect(await companion.overlayStatus(), OverlayPermissionState.granted);
      expect(await companion.openOverlaySettings(), isTrue);
      expect(await companion.moveToBack(), isTrue);
      expect(calls, ['overlayStatus', 'openOverlaySettings', 'moveTaskToBack']);
    });
  });

  group('routines UI (v1.1.0)', () {
    testWidgets('create, persist, run in Dry-run (nothing executed)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      await tester.pumpWidget(wrap(home(store: store)));
      await tester.pump();

      await tapVisible(tester, find.byKey(const ValueKey('routine-new')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('routine-name')),
        'Morning မနက်',
      );
      await tester.enterText(
        find.byKey(const ValueKey('routine-steps')),
        'scroll down\nအောက်ဆင်း',
      );
      await tester.tap(find.byKey(const ValueKey('routine-save')));
      await tester.pumpAndSettle();

      expect(find.text('Morning မနက်'), findsWidgets);
      final saved = await store.load();
      expect(saved!.routines.single.name, 'Morning မနက်');
      expect(saved.routines.single.steps, ['scroll down', 'အောက်ဆင်း']);
      expect(saved.autoMinimizeInBackground, isFalse);

      await tester.ensureVisible(
        find.byKey(const ValueKey('routine-run-Morning မနက်')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('routine-run-Morning မနက်')));
      await pumpRun(tester);
      await scrollDownUntil(tester, find.textContaining('Routine step 1/2'));
      expect(find.textContaining('Routine step 1/2'), findsWidgets);
      expect(find.textContaining('Dry-run: planned only'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('password step is refused in the editor, not saved', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      await tester.pumpWidget(wrap(home(store: store)));
      await tester.pump();
      await tapVisible(tester, find.byKey(const ValueKey('routine-new')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('routine-name')), 'Bad');
      await tester.enterText(
        find.byKey(const ValueKey('routine-steps')),
        'type my password',
      );
      await tester.tap(find.byKey(const ValueKey('routine-save')));
      await tester.pumpAndSettle();
      expect(find.textContaining('never types one'), findsOneWidget);
      expect((await store.load())?.routines ?? const [], isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('risky routine step asks first even in Dry-run', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      await store.save(
        const PersistedSettings(
          provider: ProviderSettings(),
          routines: [
            Routine(name: 'Risky', steps: ['scroll down', 'send it']),
          ],
        ),
      );
      await tester.pumpWidget(wrap(home(store: store)));
      await tester.pump();
      await tapVisible(tester, find.byKey(const ValueKey('routine-run-Risky')));
      // Header + step notes + scroll pace at 300ms in Dry-run, then
      // the gate dialog for Send.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 350));
        if (find.text('Confirm this step').evaluate().isNotEmpty) break;
      }
      expect(find.text('Confirm this step'), findsOneWidget);
      await tester.tap(find.text('Skip this step'));
      await pumpRun(tester, steps: 6);
      await scrollDownUntil(tester, find.textContaining('You did not confirm'));
      expect(find.textContaining('You did not confirm'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('import adds, export shows the text', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      await tester.pumpWidget(wrap(home(store: store)));
      await tester.pump();
      await tapVisible(tester, find.byKey(const ValueKey('routine-import')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('routine-import-text')),
        'name: Reading\n- scroll down\n- next tab',
      );
      await tester.tap(find.byKey(const ValueKey('routine-import-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Reading'), findsWidgets);
      expect((await store.load())!.routines.single.name, 'Reading');

      await tester.ensureVisible(find.byKey(const ValueKey('routine-export')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('routine-export')));
      await tester.pumpAndSettle();
      expect(find.textContaining('name: Reading'), findsOneWidget);
      expect(find.textContaining('- scroll down'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('background + overlay UI (v1.1.0)', () {
    testWidgets('overlay status, settings route, consent-gated toggle', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      final companion = FakeCompanion();
      await tester.pumpWidget(
        wrap(
          home(
            store: store,
            platform: AppPlatform.android,
            companion: companion,
          ),
        ),
      );
      await tester.pump();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('background-card')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.textContaining('Not allowed'), findsOneWidget);
      expect(find.textContaining('does not draw'), findsNothing);
      expect(
        find.textContaining('companion preview stays in this app'),
        findsWidgets,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('open-overlay-settings')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-overlay-settings')));
      await tester.pump();
      expect(companion.openedOverlaySettings, isTrue);

      // Toggle on -> consent dialog; cancel keeps it off.
      await tester.ensureVisible(
        find.byKey(const ValueKey('auto-minimize-switch')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto-minimize-switch')));
      await tester.pumpAndSettle();
      expect(find.textContaining('please confirm'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect((await store.load())?.autoMinimizeInBackground ?? false, isFalse);

      // Consent -> on and persisted.
      await tester.tap(find.byKey(const ValueKey('auto-minimize-switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('I understand, turn it on'));
      await tester.pumpAndSettle();
      expect((await store.load())!.autoMinimizeInBackground, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('auto-minimize: safe Background run moves to back, '
        'risky plan stays in front', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      // Executor's Android accessibility channel: enabled, scroll ok.
      const channel = MethodChannel('mm_freefall/accessibility');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => true);
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final store = MemorySettingsStore();
      await store.save(
        const PersistedSettings(
          provider: ProviderSettings(),
          autoMinimizeInBackground: true,
          routines: [
            Routine(name: 'Safe', steps: ['scroll down']),
            Routine(name: 'Risky', steps: ['send it']),
          ],
        ),
      );
      final companion = FakeCompanion(overlay: OverlayPermissionState.granted);
      await tester.pumpWidget(
        wrap(
          home(
            store: store,
            platform: AppPlatform.android,
            companion: companion,
          ),
        ),
      );
      await tester.pump();

      // Select Background (consent dialog; accessibility is on).
      await tester.ensureVisible(find.text('Background'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Background'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('I understand, use Background'));
      await tester.pumpAndSettle();

      await tapVisible(tester, find.byKey(const ValueKey('routine-run-Safe')));
      await pumpRun(tester, steps: 10);
      expect(companion.moveToBackCalls, 1);

      await tapVisible(tester, find.byKey(const ValueKey('routine-run-Risky')));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 350));
        if (find.text('Confirm this step').evaluate().isNotEmpty) break;
      }
      // Confirmation must be reachable: no minimize for this plan.
      expect(find.text('Confirm this step'), findsOneWidget);
      expect(companion.moveToBackCalls, 1);
      await tester.tap(find.text('Skip this step'));
      await pumpRun(tester, steps: 6);
      expect(tester.takeException(), isNull);
    });
  });

  group('UI audit phone/desktop light/dark EN/MM (v1.1.0)', () {
    for (final size in [
      const Size(320, 640),
      const Size(390, 844),
      const Size(1200, 900),
    ]) {
      for (final brightness in Brightness.values) {
        for (final burmese in [false, true]) {
          final label =
              '${size.width.toInt()} ${brightness.name} '
              'mm=$burmese';
          testWidgets('home android $label', (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);
            final store = MemorySettingsStore();
            await store.save(
              const PersistedSettings(
                provider: ProviderSettings(),
                routines: [
                  Routine(
                    name: 'Morning မနက်ခင်း routine with a long name',
                    steps: ['open Chrome', 'အောက်ဆင်း', 'scroll down'],
                  ),
                ],
              ),
            );
            await tester.pumpWidget(
              wrap(
                home(
                  store: store,
                  platform: AppPlatform.android,
                  companion: FakeCompanion(),
                ),
                brightness: brightness,
              ),
            );
            await tester.pump();
            if (burmese) {
              await tester.tap(find.text('မြန်မာ'));
              await tester.pump();
            }
            await scrollEveryPane(tester);
          });
          testWidgets('home desktop $label', (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);
            await tester.pumpWidget(wrap(home(), brightness: brightness));
            await tester.pump();
            if (burmese) {
              await tester.tap(find.text('မြန်မာ'));
              await tester.pump();
            }
            await scrollEveryPane(tester);
          });
        }
      }
    }

    testWidgets('home android 320 with 1.3 text scale', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: home(platform: AppPlatform.android, companion: FakeCompanion()),
        ),
      );
      await tester.pump();
      await scrollEveryPane(tester);
    });
  });

  group('v1.1.0 version', () {
    test('app version is 1.1.0 and pubspec build is +13', () {
      expect(UpdateChecker.currentAppVersion, '1.1.0');
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 1.1.0+13'));
    });

    test('android native companion routes exist, no new dep', () {
      final main = File(
        'android/app/src/main/kotlin/net/arkaryan/mm_freefall/'
        'MainActivity.kt',
      ).readAsStringSync();
      expect(main, contains('mm_freefall/companion'));
      expect(main, contains('moveTaskToBack(true)'));
      expect(main, contains('Settings.canDrawOverlays'));
      expect(main, contains('ACTION_MANAGE_OVERLAY_PERMISSION'));
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(manifest, contains('SYSTEM_ALERT_WINDOW'));
      final pubspec = File('pubspec.yaml').readAsStringSync();
      // Only the pre-existing dependencies.
      expect(pubspec, contains('flutter_secure_storage'));
      expect('overlay'.allMatches(pubspec).length, 0);
    });
  });
}
