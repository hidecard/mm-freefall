import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/accessibility_status.dart';
import 'package:mm_freefall/engine/diagnostics.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/provider_setup.dart';
import 'package:mm_freefall/engine/run_history.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/engine/update_check.dart';
import 'package:mm_freefall/engine/voice_input.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/models/strings.dart';
import 'package:mm_freefall/screens/history_screen.dart';
import 'package:mm_freefall/screens/home_screen.dart';
import 'package:mm_freefall/screens/provider_wizard_screen.dart';
import 'package:mm_freefall/screens/settings_screen.dart';

// Phase 10 (v1.0.0): provider setup wizard + connection test,
// Android accessibility onboarding, diagnostics export, and the
// 320/390/desktop light+dark EN/MM overflow audit.

class FakeAccessibility extends AccessibilityChecker {
  FakeAccessibility(this.status);
  AccessibilityStatus status;
  bool opened = false;
  bool openResult = true;
  @override
  Future<AccessibilityStatus> check() async => status;
  @override
  Future<bool> openSettings() async {
    opened = true;
    return openResult;
  }
}

ProviderConnectionTester fakeTester(
  Future<(int, String)> Function(Uri, Map<String, String>) fetch,
) => ProviderConnectionTester(fetch: fetch);

const openAi = ProviderSettings(
  kind: ProviderKind.openAiCompatible,
  baseUrl: 'https://api.example.com/v1',
  model: 'gpt-4o-mini',
  apiKey: 'sk-secret-key-123',
);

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

Future<void> scrollAll(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    final scrollables = find.byType(Scrollable);
    if (scrollables.evaluate().isEmpty) break;
    await tester.drag(
      scrollables.first,
      const Offset(0, -700),
      warnIfMissed: false,
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
  await tester.pump();
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('provider connection test (v1.0.0)', () {
    test('demo is ready offline, no fetch', () async {
      var fetched = false;
      final tester = fakeTester((uri, headers) async {
        fetched = true;
        return (200, '{}');
      });
      final result = await tester.test(
        const ProviderSettings(),
        burmese: false,
      );
      expect(result.kind, ProviderTestKind.demoReady);
      expect(result.isOk, isTrue);
      expect(fetched, isFalse);
      expect(
        result.message(const ProviderSettings(), burmese: false),
        contains('nothing leaves this device'),
      );
      expect(
        result.message(const ProviderSettings(), burmese: true),
        contains('ဒီစက်က ဘာမှ မထွက်ပါ'),
      );
    });

    test('ok: /models parsed, key only in Authorization header', () async {
      Uri? seenUri;
      Map<String, String>? seenHeaders;
      final tester = fakeTester((uri, headers) async {
        seenUri = uri;
        seenHeaders = headers;
        return (
          200,
          '{"data":[{"id":"gpt-4o"},{"id":"gpt-4o-mini"},{"id":"gpt-4o"}]}',
        );
      });
      final result = await tester.test(openAi, burmese: false);
      expect(seenUri.toString(), 'https://api.example.com/v1/models');
      expect(seenHeaders, {
        HttpHeaders.authorizationHeader: 'Bearer sk-secret-key-123',
      });
      expect(result.kind, ProviderTestKind.ok);
      expect(result.models, ['gpt-4o', 'gpt-4o-mini']);
      expect(result.modelListed, isTrue);
      final message = result.message(openAi, burmese: false);
      expect(message, contains('Connected'));
      expect(message, isNot(contains('sk-secret-key-123')));
    });

    test('ok but model not listed warns plainly EN + MM', () async {
      final tester = fakeTester(
        (uri, headers) async => (200, '{"data":[{"id":"other-model"}]}'),
      );
      final result = await tester.test(openAi, burmese: false);
      expect(result.isOk, isTrue);
      expect(result.modelListed, isFalse);
      expect(result.message(openAi, burmese: false), contains('NOT in'));
      expect(result.message(openAi, burmese: true), contains('မရှိပါ'));
    });

    test('empty model list is unknown, not a failure', () async {
      final tester = fakeTester((uri, headers) async => (200, '{"data":[]}'));
      final result = await tester.test(openAi, burmese: false);
      expect(result.isOk, isTrue);
      expect(result.modelListed, isNull);
      expect(result.message(openAi, burmese: false), contains('did not list'));
    });

    test('401 / 404 / 429 / 500 plain errors', () async {
      Future<ProviderTestResult> run(int status) => fakeTester(
        (uri, headers) async => (status, '{}'),
      ).test(openAi, burmese: false);
      final unauthorized = await run(401);
      expect(unauthorized.kind, ProviderTestKind.unauthorized);
      expect(
        unauthorized.message(openAi, burmese: false),
        contains('refused the key'),
      );
      expect(
        unauthorized.message(openAi, burmese: true),
        contains('key ကို ငြင်းပါတယ်'),
      );
      final notFound = await run(404);
      expect(notFound.kind, ProviderTestKind.notFound);
      expect(notFound.message(openAi, burmese: false), contains('"/v1"'));
      final limited = await run(429);
      expect(limited.kind, ProviderTestKind.httpError);
      expect(limited.message(openAi, burmese: false), contains('credit'));
      final server = await run(500);
      expect(server.kind, ProviderTestKind.httpError);
      expect(server.message(openAi, burmese: false), contains('HTTP 500'));
    });

    test('unreachable: ollama wording differs from provider', () async {
      final tester = fakeTester((uri, headers) async {
        throw const SocketException('refused');
      });
      const ollama = ProviderSettings(
        kind: ProviderKind.ollama,
        baseUrl: 'http://127.0.0.1:11434/v1',
        model: 'llama3.1',
      );
      final ollamaResult = await tester.test(ollama, burmese: false);
      expect(ollamaResult.kind, ProviderTestKind.unreachable);
      expect(
        ollamaResult.message(ollama, burmese: false),
        contains('Is Ollama running'),
      );
      expect(
        ollamaResult.message(ollama, burmese: false),
        contains('ollama pull llama3.1'),
      );
      final providerResult = await tester.test(openAi, burmese: false);
      expect(
        providerResult.message(openAi, burmese: false),
        contains('Check your internet'),
      );
    });

    test('timeout and unreadable reply', () async {
      final slow = ProviderConnectionTester(
        fetch: (uri, headers) => Completer<(int, String)>().future,
        timeout: const Duration(milliseconds: 30),
      );
      final timedOut = await slow.test(openAi, burmese: false);
      expect(timedOut.kind, ProviderTestKind.timeout);
      final garbage = await fakeTester(
        (uri, headers) async => (200, '<html>hi</html>'),
      ).test(openAi, burmese: false);
      expect(garbage.kind, ProviderTestKind.unreadableReply);
    });

    test('invalid input sends nothing', () async {
      var fetched = false;
      final tester = fakeTester((uri, headers) async {
        fetched = true;
        return (200, '{}');
      });
      for (final bad in [
        const ProviderSettings(
          kind: ProviderKind.openAiCompatible,
          baseUrl: '',
          model: 'm',
        ),
        const ProviderSettings(
          kind: ProviderKind.openAiCompatible,
          baseUrl: 'not a url',
          model: 'm',
        ),
        const ProviderSettings(
          kind: ProviderKind.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          model: ' ',
        ),
      ]) {
        final result = await tester.test(bad, burmese: false);
        expect(result.kind, ProviderTestKind.invalidInput);
        expect(
          result.message(bad, burmese: false),
          contains('nothing was sent'),
        );
      }
      expect(fetched, isFalse);
    });

    test('validate + clear-text key warning + suggestions', () {
      expect(
        ProviderConnectionTester.validate(openAi, burmese: false),
        isEmpty,
      );
      expect(
        ProviderConnectionTester.validate(
          const ProviderSettings(),
          burmese: false,
        ),
        isEmpty,
      );
      expect(ProviderConnectionTester.sendsKeyInClear(openAi), isFalse);
      expect(
        ProviderConnectionTester.sendsKeyInClear(
          openAi.copyWith(baseUrl: 'http://api.example.com/v1'),
        ),
        isTrue,
      );
      expect(
        ProviderConnectionTester.sendsKeyInClear(
          openAi.copyWith(baseUrl: 'http://127.0.0.1:11434/v1'),
        ),
        isFalse,
      );
      expect(
        ProviderConnectionTester.suggestedModels(ProviderKind.ollama),
        contains('llama3.1'),
      );
      expect(
        ProviderConnectionTester.suggestedModels(ProviderKind.openAiCompatible),
        contains('gpt-4o-mini'),
      );
      expect(
        ProviderConnectionTester.suggestedModels(ProviderKind.demo),
        isEmpty,
      );
      expect(ProviderConnectionTester.parseModels('nope'), isNull);
      expect(ProviderConnectionTester.parseModels('{"data":[]}'), isEmpty);
    });
  });

  group('accessibility status (v1.0.0)', () {
    const component = 'net.arkaryan.mm_freefall/.MmAccessibilityService';

    test('parseEnabledServices: short + long forms, exact entries', () {
      expect(
        AccessibilityStatus.parseEnabledServices(component, component),
        isTrue,
      );
      expect(
        AccessibilityStatus.parseEnabledServices(
          'com.other/.Svc:$component:com.third/com.third.Svc',
          component,
        ),
        isTrue,
      );
      expect(
        AccessibilityStatus.parseEnabledServices(
          'net.arkaryan.mm_freefall/net.arkaryan.mm_freefall.MmAccessibilityService',
          component,
        ),
        isTrue,
      );
      // Substring lookalikes must not count.
      expect(
        AccessibilityStatus.parseEnabledServices(
          'net.arkaryan.mm_freefall2/.MmAccessibilityService',
          component,
        ),
        isFalse,
      );
      expect(
        AccessibilityStatus.parseEnabledServices(null, component),
        isFalse,
      );
      expect(AccessibilityStatus.parseEnabledServices('', component), isFalse);
      expect(
        AccessibilityStatus.parseEnabledServices('com.other/.Svc', component),
        isFalse,
      );
    });

    test('fromNativeReply: enabled / disabled / unavailable', () {
      final on = AccessibilityStatus.fromNativeReply({
        'accessibilityEnabled': true,
        'enabledServices': component,
        'component': component,
        'serviceBound': true,
      });
      expect(on.state, AccessibilityState.enabled);
      expect(on.enabledButNotBound, isFalse);
      final onNotBound = AccessibilityStatus.fromNativeReply({
        'accessibilityEnabled': true,
        'enabledServices': component,
        'component': component,
        'serviceBound': false,
      });
      expect(onNotBound.enabledButNotBound, isTrue);
      final off = AccessibilityStatus.fromNativeReply({
        'accessibilityEnabled': true,
        'enabledServices': 'com.other/.Svc',
        'component': component,
        'serviceBound': false,
      });
      expect(off.state, AccessibilityState.disabled);
      final masterOff = AccessibilityStatus.fromNativeReply({
        'accessibilityEnabled': false,
        'enabledServices': component,
        'component': component,
        'serviceBound': false,
      });
      expect(masterOff.state, AccessibilityState.disabled);
      expect(
        AccessibilityStatus.fromNativeReply(null).state,
        AccessibilityState.unavailable,
      );
      expect(
        AccessibilityStatus.fromNativeReply({'x': 1}).state,
        AccessibilityState.unavailable,
      );
    });

    test('checker: channel reply, missing plugin, open settings', () async {
      const channel = MethodChannel('mm_freefall/accessibility');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'serviceEnabledInSettings' => {
            'accessibilityEnabled': true,
            'enabledServices': component,
            'component': component,
            'serviceBound': true,
          },
          'openAccessibilitySettings' => true,
          _ => null,
        };
      });
      final checker = AccessibilityChecker(channel: channel);
      expect((await checker.check()).state, AccessibilityState.enabled);
      expect(await checker.openSettings(), isTrue);

      messenger.setMockMethodCallHandler(channel, null);
      expect((await checker.check()).state, AccessibilityState.unavailable);
      expect(await checker.openSettings(), isFalse);
    });

    test('native side reads Settings.Secure and opens settings', () {
      final kt = File(
        'android/app/src/main/kotlin/net/arkaryan/mm_freefall/MainActivity.kt',
      ).readAsStringSync();
      expect(kt, contains('Settings.Secure.ACCESSIBILITY_ENABLED'));
      expect(kt, contains('Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES'));
      expect(kt, contains('Settings.ACTION_ACCESSIBILITY_SETTINGS'));
      expect(kt, contains('"serviceEnabledInSettings"'));
      expect(kt, contains('"openAccessibilitySettings"'));
    });
  });

  group('diagnostics export (v1.0.0)', () {
    StepLogEntry entry(String label, StepStatus status, String detail) =>
        StepLogEntry(
          action: AgentAction(kind: ActionKind.note, label: label),
          status: status,
          detail: detail,
          at: DateTime(2027, 1, 1, 10, 30, 5),
        );

    test('report has version/platform/mode/provider, never the key', () {
      final report = DiagnosticsReport.build(
        appVersion: '1.0.0',
        platformLabel: 'Android',
        mode: AgentMode.drive,
        provider: openAi.copyWith(
          baseUrl:
              'https://user:sk-secret-key-123@api.example.com/v1?key=sk-secret-key-123',
        ),
        sendScreenToModel: false,
        privateMode: true,
        accessibilityStatus: 'disabled (Drive/Background will fail)',
        voiceStatus:
            'recognizer not available; system voice dialog '
            'com.example.voice/.DialogActivity; microphone permission denied',
        lastError: 'Plan — provider said api_key=sk-secret-key-123 wrong',
        logTail: [
          entry('Newest', StepStatus.failed, 'Bearer sk-secret-key-123 boom'),
          entry('Older', StepStatus.executed, 'my password is hunter2'),
        ],
        generatedAt: DateTime(2027, 1, 1, 10, 31),
      );
      expect(report, contains('App version: 1.0.0'));
      expect(report, contains('Platform: Android'));
      expect(report, contains('Mode: Drive'));
      expect(report, contains('Provider: OpenAI-compatible'));
      expect(report, contains('Provider model: gpt-4o-mini'));
      expect(report, contains('API key: set (not shown)'));
      expect(report, contains('Android accessibility service: disabled'));
      expect(report, contains('Voice: recognizer not available'));
      expect(report, contains('microphone permission denied'));
      expect(report, contains('Last error:'));
      expect(report, isNot(contains('sk-secret-key-123')));
      expect(report, isNot(contains('hunter2')));
      expect(report, contains('[redacted]'));
      // Oldest first in the tail.
      expect(report.indexOf('Older'), lessThan(report.indexOf('Newest')));
      expect(report, contains('Not included: API key'));
    });

    test('demo + brain line + empty log + last error derivation', () {
      final report = DiagnosticsReport.build(
        appVersion: '1.0.0',
        platformLabel: 'Linux',
        mode: AgentMode.dryRun,
        provider: const ProviderSettings(),
        sendScreenToModel: false,
        privateMode: false,
        brainStatus: 'not running',
      );
      expect(report, contains('Provider: Demo (offline)'));
      expect(report, isNot(contains('API key:')));
      expect(report, contains('Desktop brain: not running'));
      expect(report, contains('Last error: none recorded'));
      expect(report, contains('(log is empty)'));

      final log = [
        entry('A', StepStatus.executed, 'ok'),
        entry('B', StepStatus.refused, 'risky'),
        entry('C', StepStatus.failed, 'older failure'),
      ];
      expect(DiagnosticsReport.lastErrorFromLog(log), 'B — risky');
      expect(DiagnosticsReport.lastErrorFromLog([log.first]), isNull);
      expect(
        DiagnosticsReport.safeBaseUrl('https://api.example.com/v1?k=1'),
        'https://api.example.com/v1',
      );
    });

    test('log tail capped at 20 lines', () {
      final report = DiagnosticsReport.build(
        appVersion: '1.0.0',
        platformLabel: 'Android',
        mode: AgentMode.guide,
        provider: const ProviderSettings(),
        sendScreenToModel: false,
        privateMode: false,
        logTail: [
          for (var i = 0; i < 30; i++)
            entry('Step$i', StepStatus.planned, 'd$i'),
        ],
      );
      expect(report, contains('last 20'));
      expect(report, contains('Step0'));
      expect(report, isNot(contains('Step29')));
    });
  });

  group('wizard + onboarding widgets (v1.0.0)', () {
    testWidgets('wizard: choose ollama, test, pick model, finish', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      ProviderSettings? chosen;
      await tester.pumpWidget(
        wrap(
          Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () async {
                  chosen = await Navigator.of(context).push<ProviderSettings>(
                    MaterialPageRoute(
                      builder: (_) => ProviderWizardScreen(
                        initial: const ProviderSettings(),
                        strings: const AppStrings(burmese: false),
                        tester: fakeTester(
                          (uri, headers) async => (
                            200,
                            '{"data":[{"id":"llama3.1"},{"id":"qwen2.5"}]}',
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Provider setup'), findsWidgets);
      await tester.scrollUntilVisible(
        find.text('Ollama (local)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.text('Ollama (local)'));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('wizard-next')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('wizard-next')));
      await tester.pumpAndSettle();
      // Back to the top of the configure step (scroll position is
      // kept across steps, so the fields may be above the fold).
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await tester.pump();
      // Defaults filled for Ollama; suggestions visible.
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is EditableText &&
              w.controller.text == 'http://127.0.0.1:11434/v1',
        ),
        findsOneWidget,
      );
      expect(find.text('Model suggestions (tap to use)'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('test-connection')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('test-connection')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Connected'), findsOneWidget);
      expect(
        find.text('Models your provider listed (tap to use)'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.widgetWithText(ActionChip, 'qwen2.5'));
      await tester.tap(find.widgetWithText(ActionChip, 'qwen2.5'));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('wizard-next')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const ValueKey('wizard-next')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Ollama (local) will be used'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('wizard-finish')));
      await tester.tap(find.byKey(const ValueKey('wizard-finish')));
      await tester.pumpAndSettle();
      expect(chosen?.kind, ProviderKind.ollama);
      expect(chosen?.model, 'qwen2.5');
      expect(chosen?.baseUrl, 'http://127.0.0.1:11434/v1');
      expect(tester.takeException(), isNull);
    });

    testWidgets('wizard MM: plain 401 error, key never shown', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        wrap(
          ProviderWizardScreen(
            initial: openAi,
            strings: const AppStrings(burmese: true),
            tester: fakeTester((uri, headers) async => (401, '{}')),
          ),
        ),
      );
      await tester.pump();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('wizard-next')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('wizard-next')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('test-connection')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('test-connection')));
      await tester.pumpAndSettle();
      expect(find.textContaining('key ကို ငြင်းပါတယ်'), findsOneWidget);
      // The key lives only in the obscured field, never in a
      // rendered Text (result message included).
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && (w.data ?? '').contains('sk-secret-key-123'),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('home android: accessibility OFF card + Drive warning', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final fake = FakeAccessibility(
        const AccessibilityStatus(state: AccessibilityState.disabled),
      );
      await tester.pumpWidget(
        wrap(
          HomeScreen(
            store: MemorySettingsStore(),
            voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
            capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
            accessibilityChecker: fake,
          ),
        ),
      );
      await tester.pump();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('accessibility-card')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.textContaining('OFF — Drive and Background'), findsOneWidget);
      expect(find.textContaining('Installed apps'), findsWidgets);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('open-accessibility-settings')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('open-accessibility-settings')),
      );
      await tester.pump();
      expect(fake.opened, isTrue);

      // Selecting Drive: consent first, then the OFF warning.
      await tester.scrollUntilVisible(
        find.text('Drive'),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.text('Drive'));
      await tester.pumpAndSettle();
      expect(find.textContaining('please confirm'), findsOneWidget);
      await tester.tap(find.text('I understand, use Drive'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('accessibility service is OFF'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('home android: accessibility ON, no Drive warning', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final fake = FakeAccessibility(
        const AccessibilityStatus(
          state: AccessibilityState.enabled,
          serviceBound: true,
        ),
      );
      await tester.pumpWidget(
        wrap(
          HomeScreen(
            store: MemorySettingsStore(),
            voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
            capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
            accessibilityChecker: fake,
          ),
        ),
      );
      await tester.pump();
      await tester.scrollUntilVisible(
        find.textContaining('ON — Android says'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.textContaining('ON — Android says'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Drive'),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.text('Drive'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('I understand, use Drive'));
      await tester.pumpAndSettle();
      expect(find.textContaining('accessibility service is OFF'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('home: copy diagnostics has no key', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final store = MemorySettingsStore();
      await store.save(const PersistedSettings(provider: openAi));
      await tester.pumpWidget(
        wrap(
          HomeScreen(
            store: store,
            voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
            capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
          ),
        ),
      );
      await tester.pump();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('copy-diagnostics')),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('copy-diagnostics')));
      await tester.pump();
      expect(copied, isNotNull);
      expect(copied, contains('Mm Freefall diagnostics'));
      expect(copied, contains('App version: 1.3.1'));
      expect(copied, contains('Platform: Linux'));
      expect(copied, contains('Desktop brain:'));
      expect(copied, isNot(contains('sk-secret-key-123')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('settings: wizard entry + test button + a11y card', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        wrap(
          SettingsScreen(
            initial: openAi,
            strings: const AppStrings(burmese: false),
            store: MemorySettingsStore(),
            capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
            accessibilityChecker: FakeAccessibility(
              const AccessibilityStatus(state: AccessibilityState.disabled),
            ),
            providerTester: fakeTester(
              (uri, headers) async => (200, '{"data":[{"id":"gpt-4o-mini"}]}'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('open-provider-wizard')),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('test-connection')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('test-connection')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Connected'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('accessibility-card')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.textContaining('OFF — Drive and Background'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('v1.1.0 version', () {
    test('app version is 1.3.1 and pubspec build is +16', () {
      expect(UpdateChecker.currentAppVersion, '1.3.1');
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 1.3.1+16'));
    });
  });

  // Overflow audit: phone 320/390 + desktop, light + dark,
  // EN + MM, every main surface scrolled end to end.
  group('UI audit 320/390/desktop light/dark EN/MM (v1.0.0)', () {
    for (final size in [
      const Size(320, 640),
      const Size(390, 844),
      const Size(1200, 900),
    ]) {
      for (final brightness in Brightness.values) {
        for (final burmese in [false, true]) {
          final label = '${size.width.toInt()} ${brightness.name} mm=$burmese';

          testWidgets('home android $label', (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);
            await tester.pumpWidget(
              wrap(
                HomeScreen(
                  store: MemorySettingsStore(),
                  voice: VoiceInput(
                    nativeSupported: false,
                    viaBrainWhisper: false,
                  ),
                  capabilities: PlatformCapabilities.forPlatform(
                    AppPlatform.android,
                  ),
                  accessibilityChecker: FakeAccessibility(
                    const AccessibilityStatus(
                      state: AccessibilityState.disabled,
                    ),
                  ),
                ),
                brightness: brightness,
              ),
            );
            await tester.pump();
            if (burmese) {
              await tester.tap(find.text('မြန်မာ'));
              await tester.pump();
            }
            await scrollAll(tester);
          });

          testWidgets('home desktop $label', (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);
            await tester.pumpWidget(
              wrap(
                HomeScreen(
                  store: MemorySettingsStore(),
                  voice: VoiceInput(
                    nativeSupported: false,
                    viaBrainWhisper: false,
                  ),
                  capabilities: PlatformCapabilities.forPlatform(
                    AppPlatform.linux,
                  ),
                ),
                brightness: brightness,
              ),
            );
            await tester.pump();
            if (burmese) {
              await tester.tap(find.text('မြန်မာ'));
              await tester.pump();
            }
            await scrollAll(tester);
          });

          testWidgets('settings $label', (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);
            await tester.pumpWidget(
              wrap(
                SettingsScreen(
                  initial: openAi,
                  strings: AppStrings(burmese: burmese),
                  store: MemorySettingsStore(),
                  capabilities: PlatformCapabilities.forPlatform(
                    AppPlatform.android,
                  ),
                  accessibilityChecker: FakeAccessibility(
                    const AccessibilityStatus(
                      state: AccessibilityState.disabled,
                    ),
                  ),
                ),
                brightness: brightness,
              ),
            );
            await tester.pump();
            await scrollAll(tester);
          });

          testWidgets('wizard $label', (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);
            await tester.pumpWidget(
              wrap(
                ProviderWizardScreen(
                  initial: openAi,
                  strings: AppStrings(burmese: burmese),
                  tester: fakeTester(
                    (uri, headers) async => (
                      200,
                      '{"data":[{"id":"gpt-4o-mini"},{"id":"gpt-4o"}]}',
                    ),
                  ),
                ),
                brightness: brightness,
              ),
            );
            await tester.pump();
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('wizard-next')),
              200,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pump();
            await tester.tap(find.byKey(const ValueKey('wizard-next')));
            await tester.pump();
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('test-connection')),
              200,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.tap(find.byKey(const ValueKey('test-connection')));
            await tester.pump();
            await scrollAll(tester);
          });

          testWidgets('history $label', (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);
            await tester.pumpWidget(
              wrap(
                HistoryScreen(
                  strings: AppStrings(burmese: burmese),
                  entries: [
                    RunHistoryEntry.fromRun(
                      request:
                          'open Chrome and search for a very long thing '
                          'in Yangon city center please',
                      modeLabel: 'Background',
                      resultSummary: 'Done. 12 executed, 0 skipped, 0 failed.',
                      stepsCount: 12,
                    ),
                  ],
                  savingEnabled: true,
                  onClear: () async {},
                ),
                brightness: brightness,
              ),
            );
            await tester.pump();
            await scrollAll(tester);
          });
        }
      }
    }

    testWidgets('home + settings at 320 with 1.3 text scale', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        wrap(
          HomeScreen(
            store: MemorySettingsStore(),
            voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
            capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
            accessibilityChecker: FakeAccessibility(
              const AccessibilityStatus(state: AccessibilityState.disabled),
            ),
          ),
        ),
      );
      await tester.pump();
      await scrollAll(tester);
      await tester.pumpWidget(
        wrap(
          SettingsScreen(
            initial: openAi,
            strings: const AppStrings(burmese: true),
            store: MemorySettingsStore(),
            capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
            accessibilityChecker: FakeAccessibility(
              const AccessibilityStatus(state: AccessibilityState.disabled),
            ),
          ),
        ),
      );
      await tester.pump();
      await scrollAll(tester);
    });
  });
}
