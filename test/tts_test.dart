import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/tts.dart';

class FakeProcess implements Process {
  final _exit = Completer<int>();
  bool killed = false;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  int get pid => 4242;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    if (!_exit.isCompleted) _exit.complete(-15);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('mm_freefall/tts');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  group('summary wording (what gets spoken)', () {
    test('english executing and plan-only', () {
      expect(
        SpeechOutput.runSummary(
          executes: true,
          modeLabel: 'Drive',
          executed: 3,
          planned: 0,
          skipped: 1,
          failed: 0,
          burmese: false,
        ),
        'Done. 3 executed, 1 skipped, 0 failed.',
      );
      expect(
        SpeechOutput.runSummary(
          executes: false,
          modeLabel: 'Dry-run',
          executed: 0,
          planned: 4,
          skipped: 0,
          failed: 0,
          burmese: false,
        ),
        'Done. 4 planned (Dry-run, nothing executed), 0 skipped.',
      );
    });

    test('burmese summary and locale follow the UI toggle', () {
      final mm = SpeechOutput.runSummary(
        executes: true,
        modeLabel: 'Drive',
        executed: 2,
        planned: 0,
        skipped: 0,
        failed: 1,
        burmese: true,
      );
      expect(mm, contains('2'));
      expect(mm, contains('ပြီးပါပြီ'));
      expect(SpeechOutput.localeFor(burmese: true), 'my-MM');
      expect(SpeechOutput.localeFor(burmese: false), 'en-US');
    });
  });

  group('unavailable platforms explain plainly, speak nothing', () {
    for (final platform in [AppPlatform.windows, AppPlatform.ios]) {
      test('$platform', () async {
        final tts = SpeechOutput(
          capabilities: PlatformCapabilities.forPlatform(platform),
        );
        expect(tts.wired, isFalse);
        final result = await tts.speak('Done.', burmese: false);
        expect(result.ok, isFalse);
        expect(result.code, 'UNSUPPORTED_PLATFORM');
        expect(result.message, contains('Nothing was spoken'));
        await tts.stop(); // must not throw
      });
    }

    test('empty text is refused before any platform call', () async {
      final tts = SpeechOutput(
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
      );
      final result = await tts.speak('   ', burmese: false);
      expect(result.ok, isFalse);
      expect(result.code, 'EMPTY');
    });
  });

  group('channel platforms (android/macos)', () {
    test('speak passes text and locale, stop reaches native', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'speak' ? true : null;
      });
      final tts = SpeechOutput(
        channel: channel,
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
      );
      final result = await tts.speak('Done. 1 executed.', burmese: true);
      expect(result.ok, isTrue);
      expect(calls.single.method, 'speak');
      expect(calls.single.arguments['text'], 'Done. 1 executed.');
      expect(calls.single.arguments['locale'], 'my-MM');
      await tts.stop();
      expect(calls.last.method, 'stop');
    });

    test('missing native plugin is plain unavailable, not faked', () async {
      messenger.setMockMethodCallHandler(channel, null);
      final tts = SpeechOutput(
        channel: channel,
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.macos),
      );
      final result = await tts.speak('Done.', burmese: false);
      expect(result.ok, isFalse);
      expect(result.message, contains('Nothing was spoken'));
    });

    test('native language error is surfaced as-is', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(
          code: 'LANGUAGE_UNAVAILABLE',
          message: 'No speech voice for my-MM is installed.',
        );
      });
      final tts = SpeechOutput(
        channel: channel,
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.macos),
      );
      final result = await tts.speak('ပြီးပါပြီ။', burmese: true);
      expect(result.ok, isFalse);
      expect(result.code, 'LANGUAGE_UNAVAILABLE');
      expect(result.message, contains('my-MM'));
    });
  });

  group('linux espeak-ng / spd-say', () {
    SpeechOutput linuxTts(TtsProcessStarter starter) => SpeechOutput(
      capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
      processStarter: starter,
    );

    test('espeak-ng is used first with the UI language', () async {
      final started = <(String, List<String>)>[];
      final tts = linuxTts((exe, args) async {
        started.add((exe, args));
        return FakeProcess();
      });
      final result = await tts.speak('ပြီးပါပြီ။', burmese: true);
      expect(result.ok, isTrue);
      expect(started.single.$1, 'espeak-ng');
      expect(started.single.$2, ['-v', 'my', 'ပြီးပါပြီ။']);
    });

    test('falls back to spd-say when espeak-ng is missing', () async {
      final tried = <String>[];
      final tts = linuxTts((exe, args) async {
        tried.add(exe);
        return exe == 'spd-say' ? FakeProcess() : null;
      });
      final result = await tts.speak('Done.', burmese: false);
      expect(result.ok, isTrue);
      expect(tried, ['espeak-ng', 'spd-say']);
    });

    test('neither tool installed: plain unavailable', () async {
      final tts = linuxTts((exe, args) async => null);
      final result = await tts.speak('Done.', burmese: false);
      expect(result.ok, isFalse);
      expect(result.message, contains('espeak-ng'));
      expect(result.message, contains('Nothing was spoken'));
    });

    test('stop kills the speaking process (Esc)', () async {
      final process = FakeProcess();
      final tts = linuxTts((exe, args) async => process);
      await tts.speak('Done.', burmese: false);
      await tts.stop();
      expect(process.killed, isTrue);
    });
  });
}
