import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/brain_status.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/run_history.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/engine/update_check.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/models/strings.dart';
import 'package:mm_freefall/screens/home_screen.dart';

// Phase 9 (v0.9.0): Zepa primary by default in desktop packages —
// the brain card shows the bridge status/source from /health —
// and Android split-per-ABI asset names replace the universal APK.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('brain /health Zepa fields (v0.9.0)', () {
    test('ready + bundled parses', () {
      final health = BrainStatusChecker.parseHealth(
        200,
        '{"ok":true,"service":"mm-freefall-brain","version":"0.9.0",'
        '"zepa_bridge_status":"ready","zepa_bridge_source":"bundled"}',
      );
      expect(health.isOk, isTrue);
      expect(health.version, '0.9.0');
      expect(health.zepaBridgeStatus, 'ready');
      expect(health.zepaBridgeSource, 'bundled');
    });

    test('env and off parse; old brain without fields is unknown', () {
      final env = BrainStatusChecker.parseHealth(
        200,
        '{"ok":true,"zepa_bridge_status":"ready",'
        '"zepa_bridge_source":"env"}',
      );
      expect(env.zepaBridgeSource, 'env');
      final off = BrainStatusChecker.parseHealth(
        200,
        '{"ok":true,"zepa_bridge_status":"disabled",'
        '"zepa_bridge_source":"off"}',
      );
      expect(off.zepaBridgeStatus, 'disabled');
      expect(off.zepaBridgeSource, 'off');
      // A pre-0.9 brain reports neither field: null, never guessed
      // as off.
      final old = BrainStatusChecker.parseHealth(
        200,
        '{"ok":true,"service":"mm-freefall-brain","version":"0.8.0"}',
      );
      expect(old.isOk, isTrue);
      expect(old.zepaBridgeStatus, isNull);
      expect(old.zepaBridgeSource, isNull);
      // Blank / wrong-typed fields are unknown too.
      final blank = BrainStatusChecker.parseHealth(
        200,
        '{"ok":true,"zepa_bridge_status":" ","zepa_bridge_source":3}',
      );
      expect(blank.zepaBridgeStatus, isNull);
      expect(blank.zepaBridgeSource, isNull);
    });

    test('strings cover bundled/env/misconfigured/off in EN + MM', () {
      const en = AppStrings(burmese: false);
      const mm = AppStrings(burmese: true);
      expect(
        en.brainZepaBridge('ready', 'bundled'),
        contains('bundled beside the brain'),
      );
      expect(
        en.brainZepaBridge('ready', 'bundled'),
        contains('MM_FREEFALL_ZEPA=off'),
      );
      expect(
        en.brainZepaBridge('ready', 'env'),
        contains('MM_FREEFALL_ZEPA_BIN'),
      );
      expect(
        en.brainZepaBridge('misconfigured', 'env'),
        contains('built-in safety gate runs alone'),
      );
      expect(
        en.brainZepaBridge('disabled', 'off'),
        contains('Windows/Linux/macOS packages bundle pinned zepa'),
      );
      for (final text in [
        mm.brainZepaBridge('ready', 'bundled'),
        mm.brainZepaBridge('ready', 'env'),
        mm.brainZepaBridge('misconfigured', 'env'),
        mm.brainZepaBridge('disabled', 'off'),
      ]) {
        expect(text, contains('Zepa policy bridge'));
        expect(
          text.runes.any((r) => r >= 0x1000 && r <= 0x109f),
          isTrue,
          reason: 'Burmese text expected: $text',
        );
      }
    });
  });

  group('phase9 widgets', () {
    Future<void> pumpHome(
      WidgetTester tester, {
      required String healthBody,
    }) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemorySettingsStore();
      await store.save(const PersistedSettings(provider: ProviderSettings()));
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            store: store,
            historyStore: MemoryRunHistoryStore(),
            capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
            brainChecker: BrainStatusChecker(
              fetch: (_) async => (200, healthBody),
            ),
            brainLauncher: BrainLauncher(
              capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
              executableDir: '/app',
              fileExists: (_) => false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('brain card shows bundled Zepa bridge line', (tester) async {
      await pumpHome(
        tester,
        healthBody:
            '{"ok":true,"service":"mm-freefall-brain","version":"0.9.0",'
            '"zepa_bridge_status":"ready","zepa_bridge_source":"bundled"}',
      );
      expect(
        find.textContaining('Brain is running (version 0.9.0)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Zepa policy bridge: on (bundled'),
        findsOneWidget,
      );
    });

    testWidgets('brain card shows off honestly, old brain shows no line', (
      tester,
    ) async {
      await pumpHome(
        tester,
        healthBody:
            '{"ok":true,"service":"mm-freefall-brain","version":"0.9.0",'
            '"zepa_bridge_status":"disabled","zepa_bridge_source":"off"}',
      );
      expect(find.textContaining('Zepa policy bridge: off'), findsOneWidget);
    });

    testWidgets('old brain without Zepa fields shows no line', (tester) async {
      await pumpHome(
        tester,
        healthBody:
            '{"ok":true,"service":"mm-freefall-brain","version":"0.8.0"}',
      );
      expect(find.textContaining('Zepa policy bridge'), findsNothing);
    });
  });

  group('phone mode segmented control (390px)', () {
    Future<void> pumpPhone(WidgetTester tester, double width) async {
      tester.view.physicalSize = Size(width, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            store: MemorySettingsStore(),
            historyStore: MemoryRunHistoryStore(),
            capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
            brainChecker: BrainStatusChecker(
              fetch: (_) async => throw const SocketException('down'),
            ),
            brainLauncher: BrainLauncher(
              capabilities: PlatformCapabilities.forPlatform(
                AppPlatform.android,
              ),
              executableDir: '/app',
              fileExists: (_) => false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('390px: Background on one line, no icons, no overflow', (
      tester,
    ) async {
      await pumpPhone(tester, 390);
      final segmented = find.byKey(const ValueKey('mode-segmented'));
      await tester.ensureVisible(segmented);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Narrow layout drops segment icons so labels get the width.
      expect(
        find.descendant(of: segmented, matching: find.byType(Icon)),
        findsNothing,
      );
      for (final label in ['Dry-run', 'Guide', 'Background', 'Drive']) {
        final text = find.descendant(of: segmented, matching: find.text(label));
        expect(text, findsOneWidget, reason: label);
        // One line: 12px text is ~14-17px tall; a wrapped
        // "Backgrou/nd" would be two lines (~28px+).
        expect(
          tester.getSize(text).height,
          lessThan(20),
          reason: '$label must not wrap at 390px',
        );
      }
      // Still tappable: switching mode works at phone width.
      await tester.tap(
        find.descendant(of: segmented, matching: find.text('Guide')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('320px: still no overflow', (tester) async {
      await pumpPhone(tester, 320);
      final segmented = find.byKey(const ValueKey('mode-segmented'));
      await tester.ensureVisible(segmented);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final background = find.descendant(
        of: segmented,
        matching: find.text('Background'),
      );
      expect(tester.getSize(background).height, lessThan(20));
    });
  });

  group('app version + split APK assets', () {
    test('app version is 1.3.1 and pubspec build is +16', () {
      expect(UpdateChecker.currentAppVersion, '1.3.1');
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 1.3.1+16'));
    });

    test('release + CI workflows ship split APKs, no universal', () {
      final release = File('.github/workflows/release.yml').readAsStringSync();
      final ci = File('.github/workflows/ci.yml').readAsStringSync();
      for (final workflow in [release, ci]) {
        expect(workflow, contains('--split-per-abi'));
        expect(workflow, isNot(contains('app-release.apk')));
      }
      for (final abi in ['arm64-v8a', 'armeabi-v7a', 'x86_64']) {
        expect(release, contains('mm-freefall-android-$abi.apk'));
      }
      // The universal asset name is gone from the release workflow
      // (split names above contain it as a prefix, so match the
      // exact old asset token).
      expect(release, isNot(contains('mm-freefall-android.apk')));
      expect(release, contains('no universal APK'));
    });

    test('release workflow bundles pinned zepa 2.15.0 on all desktop', () {
      final release = File('.github/workflows/release.yml').readAsStringSync();
      expect(release, contains('zepa-2.15.0-linux-x86_64.tar.gz'));
      expect(release, contains('zepa-2.15.0-windows-x86_64.zip'));
      expect(release, contains('zepa-2.15.0-macos-arm64.tar.gz'));
      // Every bundle is SHA-256 verified against its release
      // .sha256 file before use (no invented literal digests).
      expect(release, contains('zepa-2.15.0-linux-x86_64.tar.gz.sha256'));
      expect(release, contains('zepa-2.15.0-windows-x86_64.zip.sha256'));
      expect(release, contains('zepa-2.15.0-macos-arm64.tar.gz.sha256'));
      expect(release, contains('policy-decision.zp'));
      expect(release, contains('Contents/Resources/zepa'));
      expect(release, isNot(contains('no macOS asset')));
      expect(release, contains('MM_FREEFALL_ZEPA=off'));
    });
  });
}
