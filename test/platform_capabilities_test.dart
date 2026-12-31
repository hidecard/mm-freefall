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

    test('windows: no voice, screen and execution via brain', () {
      final caps = PlatformCapabilities.forPlatform(AppPlatform.windows);
      expect(caps.voiceNativeWired, isFalse);
      expect(caps.screenAttachSupported, isTrue);
      expect(caps.screenViaBrain, isTrue);
      expect(caps.executionSupported, isTrue);
      expect(caps.guideOnly, isFalse);
    });

    test('linux: dry-run/guide/planner work, voice/screen/exec plain', () {
      final caps = PlatformCapabilities.forPlatform(AppPlatform.linux);
      expect(caps.voiceNativeWired, isFalse);
      expect(caps.screenAttachSupported, isFalse);
      // The route exists (brain), the brain capturer does not yet.
      expect(caps.screenViaBrain, isTrue);
      expect(caps.screenAttachAttemptable, isTrue);
      expect(caps.executionSupported, isFalse);
      expect(caps.guideOnly, isFalse);
      expect(caps.allowedModes, AgentMode.values);
      expect(caps.voiceUnavailableMessage(burmese: false), contains('Linux'));
      expect(
        caps.screenUnavailableMessage(burmese: false),
        contains('not supported on Linux'),
      );
      expect(
        caps.executionUnavailableMessage(burmese: false),
        contains('not supported on Linux'),
      );
      expect(caps.platformLimitNote(burmese: false), contains('Dry-run'));
      expect(caps.platformLimitNote(burmese: true), contains('Linux'));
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

  group('voice on linux/ios explains plainly, records nothing', () {
    test('linux', () async {
      final voice = VoiceInput(
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
      );
      expect(voice.nativeSupported, isFalse);
      final result = await voice.start('en-US');
      expect(result.ok, isFalse);
      expect(result.code, 'UNSUPPORTED_PLATFORM');
      expect(result.message, contains('Linux'));
      expect(result.message, contains('Nothing was recorded'));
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

    test('linux drive step reports unsupported, executes nothing', () async {
      final executor = AgentExecutor(
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
      );
      final result = await executor.execute(scroll, AgentMode.drive);
      expect(result.ok, isFalse);
      expect(result.message, contains('not supported on Linux'));
      expect(result.message, contains('nothing was executed'));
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
