import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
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
      final voice = VoiceInput(nativeSupported: false, viaBrainWhisper: false);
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
        contains('type instead'),
      );
    });

    test('Android error 5 names causes in EN/MM, never just the code', () {
      final en = VoiceInput.friendlyError(
        'CLIENT_ERROR',
        burmese: false,
        locale: 'my-MM',
        nativeMessage: 'Voice input stopped with an error (5).',
      );
      expect(en, contains('microphone permission'));
      expect(en, contains('another app is using'));
      expect(en, contains('no Burmese voice'));
      expect(en, isNot('Voice input stopped with an error (5).'));
      final mm = VoiceInput.friendlyError(
        'CLIENT_ERROR',
        burmese: true,
        locale: 'my-MM',
      );
      expect(mm, contains('မိုက်ခရိုဖုန်း ခွင့်ပြုချက်'));
      expect(mm, contains('မြန်မာအသံ'));
      expect(
        VoiceInput.friendlyError('RECOGNIZER_BUSY', burmese: false),
        contains('busy'),
      );
      expect(
        VoiceInput.friendlyError('AUDIO_ERROR', burmese: true),
        contains('မိုက်ခရိုဖုန်း'),
      );
      expect(
        VoiceInput.friendlyError(
          'LANGUAGE_UNAVAILABLE',
          burmese: false,
          locale: 'my-MM',
        ),
        contains('No Burmese voice'),
      );
      expect(
        VoiceInput.friendlyError(
          'LANGUAGE_UNAVAILABLE',
          burmese: true,
          locale: 'my-MM',
        ),
        contains('my-MM'),
      );
    });

    test('first-open language: Burmese locale starts Burmese', () {
      expect(VoiceInput.initialBurmeseForLocale('my'), isTrue);
      expect(VoiceInput.initialBurmeseForLocale('my-MM'), isTrue);
      expect(VoiceInput.initialBurmeseForLocale('my_MM'), isTrue);
      expect(VoiceInput.initialBurmeseForLocale('en'), isFalse);
      expect(VoiceInput.initialBurmeseForLocale(null), isFalse);
    });

    group('system voice-dialog fallback (v1.0.1)', () {
      test('only CLIENT_ERROR / RECOGNIZER_BUSY fall back to dialog', () {
        expect(
          VoiceInput.shouldUseSystemDialogFallback('CLIENT_ERROR'),
          isTrue,
        );
        expect(
          VoiceInput.shouldUseSystemDialogFallback('RECOGNIZER_BUSY'),
          isTrue,
        );
        for (final code in [
          'PERMISSION_DENIED',
          'NO_SPEECH',
          'LANGUAGE_UNAVAILABLE',
          'NETWORK',
          'AUDIO_ERROR',
          'VOICE_DIALOG_CANCELLED',
          null,
        ]) {
          expect(
            VoiceInput.shouldUseSystemDialogFallback(code),
            isFalse,
            reason: '$code must not open the dialog',
          );
        }
      });

      test('SYSTEM_DIALOG started keeps partial, dialog final settles', () {
        final started = VoiceEvent.parse({
          'type': 'started',
          'code': 'SYSTEM_DIALOG',
          'message': 'The system voice dialog opened — speak there.',
        });
        expect(started.type, VoiceEventType.started);
        expect(started.code, VoiceInput.systemDialogCode);
        expect(started.message, contains('system voice dialog'));

        final t = VoiceTranscript();
        t.apply(const VoiceEvent(VoiceEventType.started));
        t.apply(const VoiceEvent(VoiceEventType.partial, text: 'open chrom'));
        // Error-5 takeover must not wipe what was already heard.
        t.apply(started);
        expect(t.listening, isTrue);
        expect(t.liveText, 'open chrom');
        final fin = VoiceEvent.parse({'type': 'final', 'text': 'open chrome'});
        t.apply(fin);
        expect(t.listening, isFalse);
        expect(t.finalText, 'open chrome');
      });

      test('dialog cancel / no-dialog errors are plain in EN and MM', () {
        final cancel = VoiceEvent.parse({
          'type': 'error',
          'code': 'VOICE_DIALOG_CANCELLED',
          'message': 'closed',
        });
        expect(cancel.code, 'VOICE_DIALOG_CANCELLED');
        expect(
          VoiceInput.friendlyError(cancel.code, burmese: false),
          contains('nothing was recorded'),
        );
        expect(
          VoiceInput.friendlyError(cancel.code, burmese: true),
          contains('System voice dialog'),
        );
        final noDialog = VoiceInput.friendlyError(
          'VOICE_DIALOG_UNAVAILABLE',
          burmese: false,
          locale: 'my-MM',
        );
        expect(noDialog, contains('error 5'));
        expect(noDialog, contains('no system voice dialog'));
        expect(noDialog, contains('microphone permission'));
        expect(noDialog, contains('no Burmese voice'));
        expect(
          VoiceInput.friendlyError(
            'VOICE_DIALOG_UNAVAILABLE',
            burmese: true,
            locale: 'my-MM',
          ),
          contains('မိုက်ခရိုဖုန်း'),
        );
        // Error 5 that reaches the user says the dialog was tried.
        expect(
          VoiceInput.friendlyError('CLIENT_ERROR', burmese: false),
          contains('system voice dialog was tried'),
        );
      });

      test('diagnostics parse + summary name component and mic state', () {
        final diag = VoiceDiagnostics.parse({
          'recognizerAvailable': true,
          'recognizerComponent':
              'com.google.android.googlequicksearchbox/'
              'com.google.android.voicesearch.serviceapi.GoogleRecognitionService',
          'dialogComponent':
              'com.google.android.googlequicksearchbox/'
              'com.google.android.voicesearch.intentapi.IntentApiActivity',
          'micPermission': 'granted',
          'micPermissionRationale': false,
        });
        expect(diag, isNotNull);
        expect(diag!.recognizerAvailable, isTrue);
        expect(diag.summaryLine, contains('recognizer available'));
        expect(diag.summaryLine, contains('GoogleRecognitionService'));
        expect(diag.summaryLine, contains('system voice dialog'));
        expect(diag.summaryLine, contains('microphone permission granted'));

        final broken = VoiceDiagnostics.parse({
          'recognizerAvailable': false,
          'micPermission': 'denied',
        })!;
        expect(broken.summaryLine, contains('recognizer not available'));
        expect(broken.summaryLine, contains('none found'));
        expect(broken.summaryLine, contains('microphone permission denied'));
        expect(VoiceDiagnostics.parse(null), isNull);
        expect(VoiceDiagnostics.parse('nope'), isNull);
      });

      test('diagnostics() goes through the voice channel', () async {
        const channel = MethodChannel('mm_freefall/voice');
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              return {
                'recognizerAvailable': false,
                'recognizerComponent': null,
                'dialogComponent': 'com.example.voice/.DialogActivity',
                'micPermission': 'denied',
                'micPermissionRationale': true,
              };
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );
        final voice = VoiceInput(channel: channel, nativeSupported: true);
        final diag = await voice.diagnostics();
        expect(calls.map((c) => c.method), ['diagnostics']);
        expect(diag!.recognizerAvailable, isFalse);
        expect(diag.dialogComponent, 'com.example.voice/.DialogActivity');
        expect(diag.micPermission, 'denied');
      });

      test('diagnostics() is null without a native handler', () async {
        const channel = MethodChannel('mm_freefall/voice_unwired_test');
        final voice = VoiceInput(channel: channel, nativeSupported: true);
        expect(await voice.diagnostics(), isNull);
        final recordRoute = VoiceInput(
          nativeSupported: false,
          viaBrainWhisper: true,
        );
        expect(await recordRoute.diagnostics(), isNull);
      });
    });

    test('native cancel discards via the cancel channel method', () async {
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
      await voice.start('en-US');
      await voice.cancel();
      expect(calls.map((c) => c.method), ['start', 'cancel']);
    });
  });
  group('Windows voice via brain whisper (v0.7.0)', () {
    const channel = MethodChannel('mm_freefall/voice');

    Uint8List fakeWav() {
      final bytes = Uint8List(44 + 3200);
      bytes.setRange(0, 4, 'RIFF'.codeUnits);
      bytes.setRange(8, 12, 'WAVE'.codeUnits);
      return bytes;
    }

    VoiceInput windowsVoice({
      required TranscribeFn transcribe,
      required List<MethodCall> calls,
      required String wavPath,
    }) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'isAvailable' => true,
              'stop' => {
                'path': wavPath,
                'bytes': 3244,
                'sampleRate': 16000,
                'channels': 1,
                'truncated': false,
              },
              _ => null,
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      return VoiceInput(
        channel: channel,
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.windows),
        transcribe: transcribe,
      );
    }

    test(
      'record -> transcribing -> final fills, no partials, temp deleted',
      () async {
        final dir = await Directory.systemTemp.createTemp('mm_voice_test');
        addTearDown(() => dir.delete(recursive: true));
        final wavFile = File('${dir.path}/rec.wav');
        await wavFile.writeAsBytes(fakeWav());
        final calls = <MethodCall>[];
        String? sentLanguage;
        Uint8List? sentWav;
        final voice = windowsVoice(
          calls: calls,
          wavPath: wavFile.path,
          transcribe: (wav, language) async {
            sentWav = wav;
            sentLanguage = language;
            return '  scroll down  ';
          },
        );
        expect(voice.supported, isTrue);
        expect(voice.nativeSupported, isFalse);
        expect(voice.viaBrainWhisper, isTrue);
        expect(await voice.isAvailable(), isTrue);

        final eventsFuture = voice.events.take(3).toList();
        final started = await voice.start('my-MM');
        expect(started.ok, isTrue);
        expect(voice.recording, isTrue);
        await voice.stop();
        final events = await eventsFuture;
        expect(events.map((e) => e.type), [
          VoiceEventType.started,
          VoiceEventType.transcribing,
          VoiceEventType.finalResult,
        ]);
        expect(events.last.text, 'scroll down');
        // Burmese UI -> brain language 'my'; WAV bytes sent as recorded.
        expect(sentLanguage, 'my');
        expect(sentWav, fakeWav());
        // Native start asked for whisper's format; temp file is gone.
        final startArgs =
            calls.firstWhere((c) => c.method == 'start').arguments as Map;
        expect(startArgs['sampleRate'], 16000);
        expect(startArgs['channels'], 1);
        expect(startArgs['bitsPerSample'], 16);
        expect(await wavFile.exists(), isFalse);
        expect(voice.recording, isFalse);
        expect(voice.transcribing, isFalse);
      },
    );

    test('brain/whisper missing is a plain error event, no final', () async {
      final dir = await Directory.systemTemp.createTemp('mm_voice_test');
      addTearDown(() => dir.delete(recursive: true));
      final wavFile = File('${dir.path}/rec.wav');
      await wavFile.writeAsBytes(fakeWav());
      final voice = windowsVoice(
        calls: [],
        wavPath: wavFile.path,
        transcribe: (_, _) async => throw TranscribeException(
          'WHISPER_UNAVAILABLE',
          'local whisper server is unreachable: start one first',
        ),
      );
      final eventsFuture = voice.events.take(3).toList();
      await voice.start('en-US');
      await voice.stop();
      final events = await eventsFuture;
      expect(events.last.type, VoiceEventType.error);
      expect(events.last.code, 'WHISPER_UNAVAILABLE');
      expect(
        VoiceInput.friendlyError(
          events.last.code,
          burmese: false,
          nativeMessage: events.last.message,
        ),
        contains('whisper'),
      );
      expect(
        VoiceInput.friendlyError('BRAIN_UNREACHABLE', burmese: true),
        contains('Go brain'),
      );
      expect(
        VoiceInput.friendlyError('MIC_UNAVAILABLE', burmese: false),
        contains('Privacy'),
      );
    });

    test(
      'cancel discards: native cancel, stopped event, no transcribe',
      () async {
        var transcribed = false;
        final calls = <MethodCall>[];
        final voice = windowsVoice(
          calls: calls,
          wavPath: '/nonexistent/rec.wav',
          transcribe: (_, _) async {
            transcribed = true;
            return 'nope';
          },
        );
        final eventsFuture = voice.events.take(2).toList();
        await voice.start('en-US');
        await voice.cancel();
        final events = await eventsFuture;
        expect(events.map((e) => e.type), [
          VoiceEventType.started,
          VoiceEventType.stopped,
        ]);
        expect(calls.map((c) => c.method), ['start', 'cancel']);
        expect(transcribed, isFalse);
      },
    );

    test('empty transcript is NO_SPEECH, not a blank final', () async {
      final dir = await Directory.systemTemp.createTemp('mm_voice_test');
      addTearDown(() => dir.delete(recursive: true));
      final wavFile = File('${dir.path}/rec.wav');
      await wavFile.writeAsBytes(fakeWav());
      final voice = windowsVoice(
        calls: [],
        wavPath: wavFile.path,
        transcribe: (_, _) async => '   ',
      );
      final eventsFuture = voice.events.take(3).toList();
      await voice.start('en-US');
      await voice.stop();
      final events = await eventsFuture;
      expect(events.last.type, VoiceEventType.error);
      expect(events.last.code, 'NO_SPEECH');
    });

    test('transcribe request/response shapes match the brain contract', () {
      final body = VoiceInput.transcribeRequestBody(fakeWav(), 'my');
      expect(body['format'], 'wav');
      expect(body['language'], 'my');
      expect(base64Decode(body['audio_base64']!), fakeWav());
      expect(VoiceInput.languageForLocale('my-MM'), 'my');
      expect(VoiceInput.languageForLocale('en-US'), 'en');
      expect(VoiceInput.isWavBytes(fakeWav()), isTrue);
      expect(VoiceInput.isWavBytes(Uint8List(10)), isFalse);

      expect(
        VoiceInput.parseTranscribeResponse(
          200,
          '{"text":" open chrome ","language":"en"}',
        ),
        'open chrome',
      );
      // Brain 502 = local whisper missing: surfaced with its reason.
      expect(
        () => VoiceInput.parseTranscribeResponse(
          502,
          '{"error":"local whisper server at http://127.0.0.1:8178 '
          'is unreachable: start a local whisper server first"}',
        ),
        throwsA(
          isA<TranscribeException>()
              .having((e) => e.code, 'code', 'WHISPER_UNAVAILABLE')
              .having((e) => e.message, 'message', contains('whisper')),
        ),
      );
      expect(
        () => VoiceInput.parseTranscribeResponse(200, '{"nope":1}'),
        throwsA(isA<TranscribeException>()),
      );
    });

    test('transcript tracks transcribing state', () {
      final t = VoiceTranscript();
      t.apply(const VoiceEvent(VoiceEventType.started));
      expect(t.listening, isTrue);
      t.apply(const VoiceEvent(VoiceEventType.transcribing));
      expect(t.listening, isFalse);
      expect(t.transcribing, isTrue);
      t.apply(const VoiceEvent(VoiceEventType.finalResult, text: 'zoom in'));
      expect(t.transcribing, isFalse);
      expect(t.finalText, 'zoom in');
    });
  });
}
