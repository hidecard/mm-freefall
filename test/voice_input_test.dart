import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/voice_input.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VoiceEvent.parse', () {
    test('parses partial, final, error, started, stopped', () {
      expect(
        VoiceEvent.parse({'type': 'partial', 'text': 'scroll'}).type,
        VoiceEventType.partial,
      );
      final fin = VoiceEvent.parse({'type': 'final', 'text': 'scroll down'});
      expect(fin.type, VoiceEventType.finalResult);
      expect(fin.text, 'scroll down');
      final err = VoiceEvent.parse({
        'type': 'error',
        'code': 'NO_SPEECH',
        'message': 'none',
      });
      expect(err.type, VoiceEventType.error);
      expect(err.code, 'NO_SPEECH');
      expect(
        VoiceEvent.parse({'type': 'started'}).type,
        VoiceEventType.started,
      );
      expect(
        VoiceEvent.parse({'type': 'stopped'}).type,
        VoiceEventType.stopped,
      );
    });

    test('unknown shapes become errors, never silent drops', () {
      expect(VoiceEvent.parse({'type': 'wat'}).type, VoiceEventType.error);
      expect(VoiceEvent.parse('nope').type, VoiceEventType.error);
      expect(VoiceEvent.parse(null).type, VoiceEventType.error);
    });
  });

  group('VoiceTranscript', () {
    test('partials show live, final settles, nothing auto-runs', () {
      final t = VoiceTranscript();
      t.apply(const VoiceEvent(VoiceEventType.started));
      expect(t.listening, isTrue);
      t.apply(const VoiceEvent(VoiceEventType.partial, text: 'scroll'));
      expect(t.displayText, 'scroll');
      t.apply(const VoiceEvent(VoiceEventType.partial, text: 'scroll down'));
      expect(t.displayText, 'scroll down');
      t.apply(
        const VoiceEvent(VoiceEventType.finalResult, text: 'scroll down'),
      );
      expect(t.listening, isFalse);
      expect(t.finalText, 'scroll down');
      expect(t.displayText, 'scroll down');
    });

    test('error keeps heard partial text for fixing', () {
      final t = VoiceTranscript();
      t.apply(const VoiceEvent(VoiceEventType.started));
      t.apply(const VoiceEvent(VoiceEventType.partial, text: 'open chrom'));
      t.apply(
        const VoiceEvent(
          VoiceEventType.error,
          code: 'NETWORK',
          message: 'down',
        ),
      );
      expect(t.listening, isFalse);
      expect(t.finalText, 'open chrom');
      expect(t.errorCode, 'NETWORK');
    });

    test('empty final falls back to last partial', () {
      final t = VoiceTranscript();
      t.apply(const VoiceEvent(VoiceEventType.partial, text: 'zoom in'));
      t.apply(const VoiceEvent(VoiceEventType.finalResult));
      expect(t.finalText, 'zoom in');
    });
  });

  group('VoiceInput', () {
    test('locale follows the UI language toggle', () {
      expect(VoiceInput.localeFor(burmese: true), 'my-MM');
      expect(VoiceInput.localeFor(burmese: false), 'en-US');
    });

    test('unsupported platform explains plainly and records nothing', () async {
      final voice = VoiceInput(nativeSupported: false);
      final result = await voice.start('en-US');
      expect(result.ok, isFalse);
      expect(result.code, 'UNSUPPORTED_PLATFORM');
      expect(result.message, contains('type'));
      expect(await voice.isAvailable(), isFalse);
    });

    test('start/stop go through the method channel with locale', () async {
      const channel = MethodChannel('mm_freefall/voice');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final voice = VoiceInput(channel: channel, nativeSupported: true);
      final result = await voice.start('my-MM');
      expect(result.ok, isTrue);
      await voice.stop();
      expect(calls.map((c) => c.method), ['start', 'stop']);
      expect((calls.first.arguments as Map)['locale'], 'my-MM');
    });

    test('native start error is surfaced with its code', () async {
      const channel = MethodChannel('mm_freefall/voice');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(
              code: 'PERMISSION_DENIED',
              message: 'no mic',
            );
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final voice = VoiceInput(channel: channel, nativeSupported: true);
      final result = await voice.start('en-US');
      expect(result.ok, isFalse);
      expect(result.code, 'PERMISSION_DENIED');
    });

    test('events stream parses platform events', () async {
      const eventChannel = EventChannel('mm_freefall/voice_events');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
            eventChannel,
            MockStreamHandler.inline(
              onListen: (arguments, events) {
                events.success({'type': 'partial', 'text': 'scroll'});
                events.success({'type': 'final', 'text': 'scroll down'});
                events.endOfStream();
              },
            ),
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockStreamHandler(eventChannel, null),
      );
      final voice = VoiceInput(
        eventChannel: eventChannel,
        nativeSupported: true,
      );
      final events = await voice.events.take(2).toList();
      expect(events[0].type, VoiceEventType.partial);
      expect(events[1].type, VoiceEventType.finalResult);
      expect(events[1].text, 'scroll down');
    });

    test('friendly errors are plain in EN and MM', () {
      expect(
        VoiceInput.friendlyError('PERMISSION_DENIED', burmese: false),
        contains('Microphone permission'),
      );
      expect(
        VoiceInput.friendlyError('PERMISSION_DENIED', burmese: true),
        contains('မိုက်ခရိုဖုန်း'),
      );
      expect(
        VoiceInput.friendlyError('NO_SPEECH', burmese: false),
        contains('No speech'),
      );
      expect(
        VoiceInput.friendlyError('WHATEVER', burmese: false),
        contains('Type instead'),
      );
    });
  });
}
