// Showcase screenshot capture — real Flutter widget rendering, not a
// mockup and not a device screenshot.
//
// Renders the actual HomeScreen (same widgets, theme seed and strings
// as the shipped app) through flutter_test golden capture, with real
// Roboto / MaterialIcons / Noto Sans Myanmar fonts loaded so text is
// readable instead of the test harness's placeholder boxes. Phone
// shots use the Android capability matrix, desktop shots the macOS
// matrix, so platform notes match the platform being shown. The
// welcome card is dismissed (a normal user state) except where the
// dry-run demo is started from it.
//
// Regenerate (writes docs/assets/showcase-*.png):
//   flutter test tool/showcase_capture_test.dart --update-goldens
//
// This file lives in tool/, not test/, so CI's `flutter test` does not
// compare goldens across hosts with different fonts.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/brain_status.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/screens/home_screen.dart';

Future<ByteData> _font(String path) async {
  final bytes = await File(path).readAsBytes();
  return ByteData.sublistView(Uint8List.fromList(bytes));
}

String _materialFontsDir() {
  final candidates = <String>[
    if (Platform.environment['FLUTTER_ROOT'] != null)
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts',
    '${Platform.environment['HOME']}/flutter/bin/cache/artifacts/material_fonts',
    '/opt/flutter/bin/cache/artifacts/material_fonts',
  ];
  for (final dir in candidates) {
    if (File('$dir/Roboto-Regular.ttf').existsSync()) return dir;
  }
  throw StateError('material_fonts not found; tried $candidates');
}

Future<void> _loadFonts() async {
  final mf = _materialFontsDir();
  const noto = '/usr/share/fonts/truetype/noto';
  final roboto = FontLoader('Roboto')
    ..addFont(_font('$mf/Roboto-Regular.ttf'))
    ..addFont(_font('$mf/Roboto-Medium.ttf'))
    ..addFont(_font('$mf/Roboto-Bold.ttf'));
  await roboto.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(_font('$mf/MaterialIcons-Regular.otf'));
  await icons.load();
  // The brain start-command line uses fontFamily 'monospace'.
  const mono = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';
  if (File(mono).existsSync()) {
    final monospace = FontLoader('monospace')..addFont(_font(mono));
    await monospace.load();
  }
  // Burmese fallback family, named in the theme below.
  if (File('$noto/NotoSansMyanmar-Regular.ttf').existsSync()) {
    final myanmar = FontLoader('Noto Sans Myanmar')
      ..addFont(_font('$noto/NotoSansMyanmar-Regular.ttf'))
      ..addFont(_font('$noto/NotoSansMyanmar-Medium.ttf'))
      ..addFont(_font('$noto/NotoSansMyanmar-Bold.ttf'));
    await myanmar.load();
  }
}

/// Same shell as lib/app.dart (seed colour, Material 3, system
/// brightness), plus the font family/fallback a real device would
/// supply from the OS. HomeScreen gets the capability matrix of the
/// platform being shown and an in-memory store (fresh-install state).
Widget _app(AppPlatform platform) {
  const seed = Color(0xFF0E7C66);
  ThemeData theme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: seed, brightness: brightness),
    fontFamily: 'Roboto',
    fontFamilyFallback: const ['Noto Sans Myanmar'],
  );
  return MaterialApp(
    title: 'Mm Freefall',
    debugShowCheckedModeBanner: false,
    themeMode: ThemeMode.system,
    theme: theme(Brightness.light),
    darkTheme: theme(Brightness.dark),
    home: HomeScreen(
      store: MemorySettingsStore(),
      capabilities: PlatformCapabilities.forPlatform(platform),
      // First-run desktop state: no brain listening yet. Without this
      // the test harness's mock HTTP 400 would show a misleading
      // "something answered" warning no fresh install sees.
      brainChecker: BrainStatusChecker(
        fetch: (_) async => throw const SocketException('refused'),
      ),
    ),
  );
}

Future<void> _shoot(
  WidgetTester tester, {
  required String name,
  required Size logical,
  required double dpr,
  required Brightness brightness,
  required AppPlatform platform,
  Future<void> Function(WidgetTester tester)? interact,
}) async {
  tester.view.physicalSize = Size(logical.width * dpr, logical.height * dpr);
  tester.view.devicePixelRatio = dpr;
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

  await tester.pumpWidget(_app(platform));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  if (interact != null) await interact(tester);
  await tester.pump();
  expect(tester.takeException(), isNull, reason: '$name overflow/exception');
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../docs/assets/showcase-$name.png'),
  );
}

Future<void> _dismissWelcome(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Dismiss'));
  await tester.pump();
}

void main() {
  setUpAll(() async {
    await _loadFonts();
    // Native voice event channel: no recognizer in the test harness,
    // just an idle stream so Talk renders in its supported state.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          const EventChannel('mm_freefall/voice_events'),
          MockStreamHandler.inline(onListen: (arguments, events) {}),
        );
  });

  testWidgets('showcase phone light (Android, English)', (tester) async {
    await _shoot(
      tester,
      name: 'phone-light',
      logical: const Size(390, 844),
      dpr: 2,
      brightness: Brightness.light,
      platform: AppPlatform.android,
      interact: _dismissWelcome,
    );
  });

  testWidgets('showcase phone dark (Android, Burmese)', (tester) async {
    await _shoot(
      tester,
      name: 'phone-dark',
      logical: const Size(390, 844),
      dpr: 2,
      brightness: Brightness.dark,
      platform: AppPlatform.android,
      interact: (tester) async {
        await _dismissWelcome(tester);
        await tester.tap(find.text('မြန်မာ'));
        await tester.pump();
      },
    );
  });

  testWidgets('showcase desktop light (macOS, dry-run demo log)', (
    tester,
  ) async {
    await _shoot(
      tester,
      name: 'desktop-light',
      logical: const Size(1280, 800),
      dpr: 1.5,
      brightness: Brightness.light,
      platform: AppPlatform.macos,
      interact: (tester) async {
        // Start the offline demo from the welcome card, let the
        // dry-run plan finish, dismiss the card, show the step log.
        await tester.ensureVisible(find.textContaining('See it work'));
        await tester.pump();
        await tester.tap(find.textContaining('See it work'));
        for (var i = 0; i < 25; i++) {
          await tester.pump(const Duration(milliseconds: 350));
        }
        await _dismissWelcome(tester);
        await tester.scrollUntilVisible(
          find.text('Step log'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
      },
    );
  });

  testWidgets('showcase desktop dark (macOS, home)', (tester) async {
    await _shoot(
      tester,
      name: 'desktop-dark',
      logical: const Size(1280, 800),
      dpr: 1.5,
      brightness: Brightness.dark,
      platform: AppPlatform.macos,
      interact: _dismissWelcome,
    );
  });
}
