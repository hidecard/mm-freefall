import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/executor.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/models/action.dart';

/// Android named-target click + typing (v0.5.0) through a mocked
/// accessibility channel: the Dart side must map every native code
/// to an honest result and never dress a refusal up as success.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('mm_freefall/accessibility');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final calls = <MethodCall>[];
  Object? Function(MethodCall call)? responder;

  setUp(() {
    calls.clear();
    responder = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'isEnabled') return true;
      return responder?.call(call);
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  AgentExecutor android() => AgentExecutor(
    accessibilityChannel: channel,
    capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
  );

  const clickSearch = AgentAction(
    kind: ActionKind.click,
    label: 'Click Search',
    text: 'Search',
  );
  const typeWeather = AgentAction(
    kind: ActionKind.typeText,
    label: 'Type "weather"',
    text: 'weather',
  );

  group('named-target click', () {
    test('clicked code maps to success with the target name', () async {
      responder = (_) => 'clicked';
      final result = await android().execute(clickSearch, AgentMode.drive);
      expect(result.ok, isTrue);
      expect(result.message, 'Clicked "Search".');
      final call = calls.firstWhere((c) => c.method == 'clickTarget');
      expect(call.arguments['target'], 'Search');
    });

    test('tapped fallback is reported as a tap, not a click', () async {
      responder = (_) => 'tapped';
      final result = await android().execute(clickSearch, AgentMode.drive);
      expect(result.ok, isTrue);
      expect(result.message, contains('tapped'));
      expect(result.message, contains('not a clickable control'));
    });

    test('not_found / disabled / no_window are plain failures', () async {
      for (final code in ['not_found', 'disabled', 'no_window']) {
        responder = (_) => code;
        final result = await android().execute(clickSearch, AgentMode.drive);
        expect(result.ok, isFalse, reason: code);
        expect(
          result.message,
          code == 'no_window'
              ? contains('no active window')
              : contains('Search'),
          reason: code,
        );
      }
      responder = (_) => 'not_found';
      final missing = await android().execute(clickSearch, AgentMode.drive);
      expect(missing.message, contains('Nothing was clicked'));
    });

    test('click with neither coordinates nor name clicks nothing', () async {
      const bare = AgentAction(kind: ActionKind.click, label: 'Click');
      final result = await android().execute(bare, AgentMode.drive);
      expect(result.ok, isFalse);
      expect(calls.where((c) => c.method == 'clickTarget'), isEmpty);
      expect(calls.where((c) => c.method == 'click'), isEmpty);
    });

    test('coordinate click still uses the gesture path', () async {
      responder = (_) => true;
      const at = AgentAction(
        kind: ActionKind.click,
        label: 'Click at point',
        x: 120,
        y: 340,
      );
      final result = await android().execute(at, AgentMode.drive);
      expect(result.ok, isTrue);
      expect(calls.any((c) => c.method == 'click'), isTrue);
      expect(calls.any((c) => c.method == 'clickTarget'), isFalse);
    });
  });

  group('typing into the focused field', () {
    test('typed code maps to success', () async {
      responder = (_) => 'typed';
      final result = await android().execute(typeWeather, AgentMode.drive);
      expect(result.ok, isTrue);
      final call = calls.firstWhere((c) => c.method == 'typeText');
      expect(call.arguments['text'], 'weather');
    });

    test('password field refusal is plain and final', () async {
      responder = (_) => 'password';
      final result = await android().execute(typeWeather, AgentMode.drive);
      expect(result.ok, isFalse);
      expect(result.message, contains('password field'));
      expect(result.message, contains('refused'));
    });

    test('no focused field / not editable / refused are plain', () async {
      for (final code in ['no_field', 'not_editable', 'set_text_refused']) {
        responder = (_) => code;
        final result = await android().execute(typeWeather, AgentMode.drive);
        expect(result.ok, isFalse, reason: code);
        expect(result.message, contains('nothing was typed'), reason: code);
      }
    });

    test('empty type step types nothing', () async {
      const empty = AgentAction(kind: ActionKind.typeText, label: 'Type');
      final result = await android().execute(empty, AgentMode.drive);
      expect(result.ok, isFalse);
      expect(calls.where((c) => c.method == 'typeText'), isEmpty);
    });
  });

  test('service not enabled: instructions carry the privacy note', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'isEnabled' ? false : null;
    });
    final result = await android().execute(clickSearch, AgentMode.drive);
    expect(result.ok, isFalse);
    expect(result.message, contains('not enabled'));
    expect(result.message, contains('never sent'));
    expect(result.message, contains('Nothing was executed'));
  });
}
