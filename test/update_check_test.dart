import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/engine/update_check.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/models/strings.dart';
import 'package:mm_freefall/screens/settings_screen.dart';

void main() {
  group('AppVersion.parse', () {
    test('parses v-prefixed, plain and build-metadata versions', () {
      expect(AppVersion.parse('v0.7.0').toString(), '0.7.0');
      expect(AppVersion.parse('0.7.0').toString(), '0.7.0');
      expect(AppVersion.parse('0.7.0+7').toString(), '0.7.0');
      expect(AppVersion.parse(' v1.2.3 ').toString(), '1.2.3');
      expect(AppVersion.parse('0.8.0-beta.1').toString(), '0.8.0-beta.1');
    });

    test('rejects unparseable tags instead of guessing', () {
      for (final bad in [
        '',
        'latest',
        'v0.7',
        '0.7.0.1',
        '01.2.3',
        'a.b.c',
        '0.7.x',
        '0.7.0-',
      ]) {
        expect(AppVersion.parse(bad), isNull, reason: bad);
      }
    });
  });

  group('AppVersion ordering (semver)', () {
    bool newer(String a, String b) =>
        AppVersion.parse(a)!.isNewerThan(AppVersion.parse(b)!);

    test('numeric core compares numerically, not lexically', () {
      expect(newer('0.10.0', '0.9.9'), isTrue);
      expect(newer('1.0.0', '0.99.99'), isTrue);
      expect(newer('0.7.1', '0.7.0'), isTrue);
      expect(newer('0.7.0', '0.7.0'), isFalse);
      expect(newer('0.6.9', '0.7.0'), isFalse);
    });

    test('release outranks its prereleases; prerelease rules hold', () {
      expect(newer('0.8.0', '0.8.0-beta.1'), isTrue);
      expect(newer('0.8.0-beta.2', '0.8.0-beta.1'), isTrue);
      expect(newer('0.8.0-beta.10', '0.8.0-beta.2'), isTrue);
      expect(newer('0.8.0-alpha', '0.8.0-beta'), isFalse);
      expect(newer('0.8.0-alpha.1', '0.8.0-alpha'), isTrue);
      expect(newer('0.8.0-1', '0.8.0-alpha'), isFalse);
    });
  });

  group('UpdateChecker', () {
    UpdateChecker checkerReturning(int status, String body) =>
        UpdateChecker(fetch: (_) async => (status, body));

    test('newer release -> updateAvailable with release link', () async {
      final result = await checkerReturning(
        200,
        '{"tag_name":"v0.10.0","name":"Mm Freefall 0.10.0",'
        '"html_url":"https://github.com/hidecard/mm-freefall/releases/tag/v0.10.0"}',
      ).check();
      expect(result.status, UpdateStatus.updateAvailable);
      expect(result.latestVersion, '0.10.0');
      expect(result.currentVersion, UpdateChecker.currentAppVersion);
      expect(result.releaseUrl, contains('/releases/tag/v0.10.0'));
      expect(result.releaseName, 'Mm Freefall 0.10.0');
    });

    test(
      'same or older release -> upToDate, never a downgrade prompt',
      () async {
        for (final tag in ['v${UpdateChecker.currentAppVersion}', 'v0.6.0']) {
          final result = await checkerReturning(
            200,
            '{"tag_name":"$tag","html_url":"https://example.invalid/r"}',
          ).check();
          expect(result.status, UpdateStatus.upToDate, reason: tag);
          expect(result.updateAvailable, isFalse);
        }
      },
    );

    test('missing html_url falls back to the releases page', () async {
      final result = await checkerReturning(
        200,
        '{"tag_name":"v9.0.0"}',
      ).check();
      expect(result.releaseUrl, UpdateChecker.releasesPageUrl);
    });

    test('404, HTTP errors and bad JSON are plain errors', () async {
      final notFound = await checkerReturning(404, '{}').check();
      expect(notFound.status, UpdateStatus.error);
      expect(notFound.message, contains('no published release'));

      final http = await checkerReturning(503, 'down').check();
      expect(http.status, UpdateStatus.error);
      expect(http.message, contains('503'));
      expect(http.message, contains('Nothing was downloaded'));

      final badJson = await checkerReturning(200, 'not json').check();
      expect(badJson.status, UpdateStatus.error);

      final badTag = await checkerReturning(
        200,
        '{"tag_name":"nightly"}',
      ).check();
      expect(badTag.status, UpdateStatus.error);
      expect(badTag.message, contains('nightly'));
    });

    test('network failure is a plain error, never throws', () async {
      final checker = UpdateChecker(
        fetch: (_) async => throw const SocketException('no route'),
      );
      final result = await checker.check();
      expect(result.status, UpdateStatus.error);
      expect(result.message, contains('could not be reached'));
    });

    test('current version constant matches pubspec.yaml', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final match = RegExp(
        r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+',
        multiLine: true,
      ).firstMatch(pubspec);
      expect(match, isNotNull);
      expect(match!.group(1), UpdateChecker.currentAppVersion);
      expect(UpdateChecker.currentAppVersion, '0.9.1');
    });
  });

  group('auto-check setting (default OFF)', () {
    test('defaults off and round-trips through encode/decode', () {
      const defaults = PersistedSettings(provider: ProviderSettings());
      expect(defaults.autoCheckUpdates, isFalse);
      final decoded = SecureSettingsStore.decode(
        SecureSettingsStore.encode(defaults.copyWith(autoCheckUpdates: true)),
      );
      expect(decoded!.autoCheckUpdates, isTrue);
      // Settings saved by older versions decode with it off.
      final old = SecureSettingsStore.decode({'provider_kind': 'demo'});
      expect(old!.autoCheckUpdates, isFalse);
    });
  });

  group('settings Updates card', () {
    Future<void> pumpSettings(
      WidgetTester tester, {
      required UpdateChecker checker,
      bool burmese = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            initial: const ProviderSettings(),
            strings: AppStrings(burmese: burmese),
            updateChecker: checker,
          ),
        ),
      );
      await tester.scrollUntilVisible(
        find.text(burmese ? 'Update ရှိမရှိ စစ်ပါ' : 'Check for updates'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('manual check shows update dialog with copyable link', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        checker: UpdateChecker(
          fetch: (_) async => (
            200,
            '{"tag_name":"v0.10.0","html_url":'
                '"https://github.com/hidecard/mm-freefall/releases/tag/v0.10.0"}',
          ),
        ),
      );
      expect(find.text('Check for updates on start'), findsOneWidget);
      expect(find.textContaining('This version: 0.9.1'), findsOneWidget);
      await tester.tap(find.text('Check for updates'));
      await tester.pumpAndSettle();
      expect(find.text('Update available: 0.10.0'), findsOneWidget);
      expect(
        find.textContaining('Nothing is downloaded or installed'),
        findsOneWidget,
      );
      // The release URL is selectable text, with a Copy button —
      // nothing opens or downloads by itself.
      expect(find.byType(SelectableText), findsOneWidget);
      expect(find.text('Copy link'), findsOneWidget);
    });

    testWidgets('up-to-date and failure dialogs are plain (EN + MM)', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        checker: UpdateChecker(
          fetch: (_) async => (200, '{"tag_name":"v0.9.1"}'),
        ),
      );
      await tester.tap(find.text('Check for updates'));
      await tester.pumpAndSettle();
      expect(find.text('You are up to date'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      await pumpSettings(
        tester,
        burmese: true,
        checker: UpdateChecker(
          fetch: (_) async => throw const SocketException('down'),
        ),
      );
      await tester.tap(find.text('Update ရှိမရှိ စစ်ပါ'));
      await tester.pumpAndSettle();
      expect(find.text('Update စစ်တာ မအောင်မြင်ပါ'), findsOneWidget);
    });
  });
}
