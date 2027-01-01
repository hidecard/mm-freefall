import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/executor.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/screen_capture.dart';
import 'package:mm_freefall/engine/voice_input.dart';
import 'package:mm_freefall/models/action.dart';

void main() {
  group('capability matrix', () {
    test('android and macos keep voice, screen and execution', () {
      for (final platform in [AppPlatform.android, AppPlatform.macos]) {
        final caps = PlatformCapabilities.forPlatform(platform);
        expect(caps.voiceNativeWired, isTrue, reason: '$platform voice');
        expect(caps.screenAttachSupported, isTrue, reason: '$platform screen');
        expect(caps.executionSupported, isTrue, reason: '$platform exec');
        expect(caps.guideOnly, isFalse);
        expect(caps.allowedModes, AgentMode.values);
        expect(caps.platformLimitNote(burmese: false), isNull);
      }
    });

    test('windows: voice via brain whisper, screen/exec via brain', () {
      final caps = PlatformCapabilities.forPlatform(AppPlatform.windows);
      // v0.7.0: no native recognizer, but Talk records the mic and
      // the local brain + whisper transcribe it (final text only).
      expect(caps.voiceNativeWired, isFalse);
      expect(caps.voiceViaBrainWhisper, isTrue);
      expect(caps.voiceSupported, isTrue);
      expect(caps.voiceUnavailableMessage(burmese: false), contains('whisper'));
      expect(caps.voiceUnavailableMessage(burmese: true), contains('whisper'));
      expect(caps.screenAttachSupported, isTrue);
      expect(caps.screenViaBrain, isTrue);
      expect(caps.executionSupported, isTrue);
      expect(caps.guideOnly, isFalse);
    });

    test('linux: screen/exec via brain, voice via brain whisper', () {
      final caps = PlatformCapabilities.forPlatform(AppPlatform.linux);
      // v0.8.0: no native recognizer, but Talk records with
      // arecord/parecord and local whisper transcribes via brain.
      expect(caps.voiceNativeWired, isFalse);
      expect(caps.voiceViaBrainWhisper, isTrue);
      expect(caps.voiceSupported, isTrue);
      // v0.5.0 flip: the brain now has a Linux capturer (scrot) and
      // executor (xdotool), so both are supported through it.
      expect(caps.screenAttachSupported, isTrue);
      expect(caps.screenViaBrain, isTrue);
      expect(caps.screenAttachAttemptable, isTrue);
      expect(caps.executionSupported, isTrue);
      expect(caps.guideOnly, isFalse);
      expect(caps.allowedModes, AgentMode.values);
      expect(caps.ttsWired, isTrue); // espeak-ng / spd-say if installed
      expect(caps.voiceUnavailableMessage(burmese: false), contains('arecord'));
      expect(caps.voiceUnavailableMessage(burmese: false), contains('whisper'));
      expect(caps.voiceUnavailableMessage(burmese: true), contains('arecord'));
      expect(caps.screenUnavailableMessage(burmese: false), contains('scrot'));
      expect(
        caps.executionUnavailableMessage(burmese: false),
        contains('xdotool'),
      );
      expect(caps.platformLimitNote(burmese: false), contains('Dry-run'));
      expect(caps.platformLimitNote(burmese: false), contains('xdotool'));
      expect(caps.platformLimitNote(burmese: false), contains('arecord'));
      expect(caps.platformLimitNote(burmese: true), contains('Linux'));
      expect(caps.ttsUnavailableMessage(burmese: false), contains('espeak-ng'));
    });

    test('speak-results matrix: android/macos/linux wired, rest plain', () {
      for (final platform in [
        AppPlatform.android,
        AppPlatform.macos,
        AppPlatform.linux,
      ]) {
        expect(
          PlatformCapabilities.forPlatform(platform).ttsWired,
          isTrue,
          reason: '$platform tts',
        );
      }
      for (final platform in [
        AppPlatform.windows,
        AppPlatform.ios,
        AppPlatform.other,
      ]) {
        final caps = PlatformCapabilities.forPlatform(platform);
        expect(caps.ttsWired, isFalse, reason: '$platform tts');
        expect(
          caps.ttsUnavailableMessage(burmese: false),
          contains('Nothing was spoken'),
        );
        expect(caps.ttsUnavailableMessage(burmese: true), isNotEmpty);
      }
    });

    test('ios is guide-only: executing modes disabled and coerced', () {
      final caps = PlatformCapabilities.forPlatform(AppPlatform.ios);
      expect(caps.guideOnly, isTrue);
      expect(caps.voiceNativeWired, isFalse);
      expect(caps.screenAttachSupported, isFalse);
      expect(caps.screenAttachAttemptable, isFalse);
      expect(caps.executionSupported, isFalse);
      expect(caps.allowedModes, [AgentMode.dryRun, AgentMode.guide]);
      expect(caps.modeAllowed(AgentMode.background), isFalse);
      expect(caps.modeAllowed(AgentMode.drive), isFalse);
      expect(caps.coerceMode(AgentMode.drive), AgentMode.guide);
      expect(caps.coerceMode(AgentMode.background), AgentMode.guide);
      expect(caps.coerceMode(AgentMode.dryRun), AgentMode.dryRun);
      expect(
        caps.modeDisabledReason(AgentMode.drive, burmese: false),
        contains('cannot control other apps'),
      );
      expect(
        caps.modeDisabledReason(AgentMode.drive, burmese: true),
        contains('iOS'),
      );
      expect(caps.modeDisabledReason(AgentMode.guide, burmese: false), isNull);
      expect(caps.platformLimitNote(burmese: false), contains('guide-only'));
      expect(caps.platformLimitNote(burmese: true), contains('iOS'));
    });

    test('unknown platform defaults to guide-only, never executes', () {
      final caps = PlatformCapabilities.forPlatform(AppPlatform.other);
      expect(caps.guideOnly, isTrue);
      expect(caps.executionSupported, isFalse);
      expect(caps.coerceMode(AgentMode.drive), AgentMode.guide);
    });
  });

  group('voice route per platform', () {
    test('linux records via arecord/parecord process, no channel', () {
      final voice = VoiceInput(
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
      );
      expect(voice.nativeSupported, isFalse);
      expect(voice.viaBrainWhisper, isTrue);
      expect(voice.linuxProcessRecorder, isTrue);
      expect(voice.supported, isTrue);
      expect(VoiceInput.linuxRecorderTools, ['arecord', 'parecord']);
    });

    test('ios', () async {
      final voice = VoiceInput(
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.ios),
      );
      expect(voice.nativeSupported, isFalse);
      final result = await voice.start('my-MM');
      expect(result.ok, isFalse);
      expect(result.message, contains('iOS'));
      expect(
        VoiceInput.friendlyError(
          result.code,
          burmese: true,
          nativeMessage: result.message,
        ),
        contains('ရိုက်ပြီး'),
      );
    });
  });

  group('screen capture platform limits', () {
    test('ios capture throws plain unavailable, captures nothing', () {
      final capture = ScreenCapture(
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.ios),
      );
      expect(
        capture.capture,
        throwsA(
          isA<ScreenCaptureException>()
              .having((e) => e.code, 'code', 'UNSUPPORTED_PLATFORM')
              .having((e) => e.message, 'message', contains('iOS')),
        ),
      );
    });

    test('brain error body is surfaced (linux 501 wording)', () {
      expect(
        ScreenCapture.parseBrainError(
          '{"error":"screen capture is not supported on this platform"}',
        ),
        'screen capture is not supported on this platform',
      );
      expect(ScreenCapture.parseBrainError('not json'), isNull);
      expect(ScreenCapture.parseBrainError('{"error":""}'), isNull);
    });
  });

  group('executor platform limits', () {
    const scroll = AgentAction(
      kind: ActionKind.scrollDown,
      label: 'Scroll down',
    );

    test('linux drive step goes to the brain, unreachable is plain', () async {
      // v0.5.0: Linux executes through the brain (xdotool). With no
      // brain listening the step fails plainly and executes nothing —
      // it is no longer refused as unsupported.
      final executor = AgentExecutor(
        brainBaseUrl: 'http://127.0.0.1:1',
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
      );
      final result = await executor.execute(scroll, AgentMode.drive);
      expect(result.ok, isFalse);
      expect(result.message, contains('not reachable'));
      expect(result.message, contains('Nothing was executed'));
    });

    test('ios drive step is refused guide-only even if requested', () async {
      final executor = AgentExecutor(
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.ios),
      );
      final result = await executor.execute(scroll, AgentMode.background);
      expect(result.ok, isFalse);
      expect(result.message, contains('guide-only'));
      expect(result.message, contains('Nothing was executed'));
    });
  });
}
