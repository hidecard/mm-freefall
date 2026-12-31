import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/command_line_parser.dart';
import 'package:mm_freefall/engine/continuous_screen.dart';
import 'package:mm_freefall/engine/coordinate_scaler.dart';
import 'package:mm_freefall/engine/screen_capture.dart';
import 'package:mm_freefall/engine/screen_privacy.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/models/screen_frame.dart';

ScreenFrame frame(
  List<int> bytes, {
  int width = 1280,
  int height = 720,
  String source = 'brain',
  int? displayWidth,
  int? displayHeight,
}) => ScreenFrame(
  pngBytes: Uint8List.fromList(bytes),
  width: width,
  height: height,
  source: source,
  displayWidth: displayWidth,
  displayHeight: displayHeight,
);

Uint8List pngHeader(int width, int height) {
  final bytes = Uint8List(33);
  bytes.setAll(0, [137, 80, 78, 71, 13, 10, 26, 10]);
  bytes.setAll(8, [0, 0, 0, 13]);
  bytes.setAll(12, [0x49, 0x48, 0x44, 0x52]); // IHDR
  void be32(int offset, int value) {
    bytes[offset] = (value >> 24) & 0xff;
    bytes[offset + 1] = (value >> 16) & 0xff;
    bytes[offset + 2] = (value >> 8) & 0xff;
    bytes[offset + 3] = value & 0xff;
  }

  be32(16, width);
  be32(20, height);
  return bytes;
}

void main() {
  group('ScreenPrivacy exclusion matching', () {
    test('request mention matches (fail-safe substring)', () {
      expect(ScreenPrivacy.requestMatches('Bank', 'open my bank app'), isTrue);
      expect(ScreenPrivacy.requestMatches('Bank', 'scroll down'), isFalse);
      expect(
        ScreenPrivacy.requestMatches('Google Chrome', 'open google chrome'),
        isTrue,
      );
    });

    test('open_app target matches by equality/containment/package', () {
      expect(ScreenPrivacy.openTargetMatches('Chrome', 'Chrome'), isTrue);
      expect(
        ScreenPrivacy.openTargetMatches('Chrome', 'Google Chrome'),
        isTrue,
      );
      expect(
        ScreenPrivacy.openTargetMatches('Chrome', 'com.android.chrome'),
        isTrue,
      );
      expect(ScreenPrivacy.openTargetMatches('Bank', 'Chrome'), isFalse);
    });

    test('matchingExcludedApp checks request and open_app steps', () {
      const excluded = ['Bank', 'Mail'];
      expect(
        ScreenPrivacy.matchingExcludedApp(excluded, request: 'check mail'),
        'Mail',
      );
      expect(
        ScreenPrivacy.matchingExcludedApp(
          excluded,
          request: 'open my app',
          actions: const [
            AgentAction(
              kind: ActionKind.openApp,
              label: 'Open Bank',
              app: 'Bank',
            ),
          ],
        ),
        'Bank',
      );
      expect(
        ScreenPrivacy.matchingExcludedApp(excluded, request: 'scroll'),
        isNull,
      );
    });

    test('sanitize dedupes, trims, caps; encode/decode round-trips', () {
      expect(ScreenPrivacy.sanitizeList([' Bank ', 'bank', '', 'Mail']), [
        'Bank',
        'Mail',
      ]);
      final encoded = ScreenPrivacy.encodeList(['Bank', 'Mail']);
      expect(ScreenPrivacy.decodeList(encoded), ['Bank', 'Mail']);
      expect(ScreenPrivacy.decodeList('not json'), isEmpty);
      expect(ScreenPrivacy.decodeList(null), isEmpty);
    });
  });

  group('ContinuousScreenCapture', () {
    final base = List<int>.generate(4096, (i) => (i * 7) % 251);
    final other = List<int>.generate(4096, (i) => (i * 13 + 5) % 251);

    test('interval sanitize: only 3/5/10, default 5', () {
      expect(ContinuousScreenCapture.sanitizeIntervalSeconds(3), 3);
      expect(ContinuousScreenCapture.sanitizeIntervalSeconds(10), 10);
      expect(ContinuousScreenCapture.sanitizeIntervalSeconds(7), 5);
      expect(ContinuousScreenCapture.sanitizeIntervalSeconds(null), 5);
    });

    test('changed kept for next turn, unchanged skipped, counts', () async {
      final frames = [frame(base), frame(List.of(base)), frame(other)];
      var index = 0;
      final continuous = ContinuousScreenCapture(
        capture: () async => frames[index++],
        canCapture: () => true,
      );
      continuous.start(const Duration(days: 1));
      // Immediate first tick.
      await Future<void>.delayed(Duration.zero);
      expect(continuous.keptCount, 1);
      expect(continuous.hasPending, isTrue);

      await continuous.tick(); // unchanged
      expect(continuous.skippedCount, 1);
      expect(continuous.keptCount, 1);

      await continuous.tick(); // changed, replaces pending
      expect(continuous.keptCount, 2);
      final pending = continuous.takePending();
      expect(pending, isNotNull);
      expect(pending!.frame.pngBytes, other);
      expect(continuous.takePending(), isNull);
      continuous.stop();
      expect(continuous.hasPending, isFalse);
    });

    test('paused ticks never capture (private/backgrounded)', () async {
      var captures = 0;
      var allowed = false;
      final continuous = ContinuousScreenCapture(
        capture: () async {
          captures++;
          return frame(base);
        },
        canCapture: () => allowed,
      );
      continuous.start(const Duration(days: 1));
      await Future<void>.delayed(Duration.zero);
      await continuous.tick();
      expect(captures, 0);
      expect(continuous.pausedTickCount, 2);
      allowed = true;
      await continuous.tick();
      expect(captures, 1);
      expect(continuous.keptCount, 1);
      continuous.stop();
    });

    test('discardPending resets gate so same screen is kept again', () async {
      final continuous = ContinuousScreenCapture(
        capture: () async => frame(base),
        canCapture: () => true,
      );
      continuous.start(const Duration(days: 1));
      await Future<void>.delayed(Duration.zero);
      expect(continuous.keptCount, 1);
      continuous.discardPending(); // e.g. excluded turn
      await continuous.tick();
      expect(continuous.keptCount, 2);
      expect(continuous.skippedCount, 0);
      continuous.stop();
    });

    test('capture error stops continuous and reports once', () async {
      var errors = 0;
      final continuous = ContinuousScreenCapture(
        capture: () async => throw ScreenCaptureException('denied'),
        canCapture: () => true,
        onError: (_) => errors++,
      );
      continuous.start(const Duration(days: 1));
      await Future<void>.delayed(Duration.zero);
      expect(continuous.failed, isTrue);
      expect(continuous.running, isFalse);
      await continuous.tick();
      expect(errors, 1);
    });

    test('stop drops pending frame', () async {
      final continuous = ContinuousScreenCapture(
        capture: () async => frame(base),
        canCapture: () => true,
      );
      continuous.start(const Duration(days: 1));
      await Future<void>.delayed(Duration.zero);
      expect(continuous.hasPending, isTrue);
      continuous.stop();
      expect(continuous.hasPending, isFalse);
      expect(continuous.takePending(), isNull);
    });
  });

  group('CoordinateScaler', () {
    test('pure scaler: frame -> display, unknown dims -> null', () {
      final scaled = CoordinateScaler.scalePoint(
        x: 640,
        y: 360,
        frameWidth: 1280,
        frameHeight: 720,
        displayWidth: 2560,
        displayHeight: 1440,
      );
      expect(scaled!.x, 1280);
      expect(scaled.y, 720);
      expect(
        CoordinateScaler.scalePoint(
          x: 1,
          y: 1,
          frameWidth: 0,
          frameHeight: 720,
          displayWidth: 2560,
          displayHeight: 1440,
        ),
        isNull,
      );
    });

    test('known display: reported dims, android identity, brain < cap', () {
      expect(
        CoordinateScaler.knownDisplaySize(
          frame([1], displayWidth: 2560, displayHeight: 1440),
        ),
        (width: 2560, height: 1440),
      );
      expect(
        CoordinateScaler.knownDisplaySize(
          frame([1], width: 1080, height: 2400, source: 'android'),
        ),
        (width: 1080, height: 2400),
      );
      expect(
        CoordinateScaler.knownDisplaySize(frame([1], width: 1024, height: 768)),
        (width: 1024, height: 768),
      );
    });

    test('brain frame at 1280 cap: display unknown, no guessing', () {
      final atCap = frame([1], width: 1280, height: 720);
      expect(CoordinateScaler.knownDisplaySize(atCap), isNull);
      expect(CoordinateScaler.unscalableReason(atCap), contains('unknown'));
      final result = CoordinateScaler.scalePlan(const [
        AgentAction(
          kind: ActionKind.click,
          label: 'Click at (640, 360)',
          x: 640,
          y: 360,
        ),
      ], atCap);
      expect(result.plan.single.x, 640); // unchanged
      expect(result.logLines.single, contains('no'));
      expect(result.logLines.single, contains('scaling was guessed'));
    });

    test('scalePlan scales click and drag, logs both spaces', () {
      final f = frame([1], displayWidth: 2560, displayHeight: 1440);
      final result = CoordinateScaler.scalePlan(const [
        AgentAction(
          kind: ActionKind.click,
          label: 'Click at (640, 360)',
          x: 640,
          y: 360,
        ),
        AgentAction(
          kind: ActionKind.swipe,
          label: 'Drag from (100, 600) to (100, 200)',
          x: 100,
          y: 600,
          x2: 100,
          y2: 200,
        ),
        AgentAction(kind: ActionKind.scrollDown, label: 'Scroll down'),
      ], f);
      expect(result.plan[0].x, 1280);
      expect(result.plan[0].y, 720);
      expect(result.plan[0].label, 'Click at (1280, 720)');
      expect(result.plan[1].x2, 200);
      expect(result.plan[1].y2, 400);
      expect(result.plan[1].label, contains('(200, 1200)'));
      expect(result.logLines, hasLength(2));
      expect(result.logLines.first, contains('1280x720'));
      expect(result.logLines.first, contains('2560x1440'));
    });

    test('identity case logs already-in-display-space', () {
      final f = frame([1], width: 1080, height: 2400, source: 'android');
      final result = CoordinateScaler.scalePlan(const [
        AgentAction(
          kind: ActionKind.click,
          label: 'Click at (10, 20)',
          x: 10,
          y: 20,
        ),
      ], f);
      expect(result.plan.single.x, 10);
      expect(result.logLines.single, contains('already in display space'));
    });
  });

  group('PNG header dimensions', () {
    test('parses IHDR, rejects non-PNG', () {
      expect(ScreenFrame.pngDimensions(pngHeader(1920, 1080)), (
        width: 1920,
        height: 1080,
      ));
      expect(ScreenFrame.pngDimensions(Uint8List.fromList([1, 2, 3])), isNull);
      final f = ScreenFrame(
        pngBytes: pngHeader(800, 600),
        width: 0,
        height: 0,
        source: 'brain',
      );
      expect(f.effectiveWidth, 800);
      expect(f.sizeLabel, '800×600');
    });

    test('brain reply display dims read when present', () {
      final parsed = ScreenCapture.parseBrainResponse({
        'png_base64': base64Encode(pngHeader(1280, 720)),
        'width': 1280,
        'height': 720,
        'display_width': 2560,
        'display_height': 1440,
      });
      expect(parsed.displayWidth, 2560);
      expect(parsed.displayHeight, 1440);
      final noDims = ScreenCapture.parseBrainResponse({
        'png_base64': base64Encode([1, 2, 3]),
        'width': 0,
        'height': 0,
      });
      expect(noDims.displayWidth, isNull);
      expect(noDims.hasKnownSize, isFalse);
    });
  });

  group('drag planner line', () {
    test('drag from x, y to x2, y2 parses with endpoints', () {
      final action = const CommandLineParser().parseLine(
        'drag from 100, 600 to 100, 200',
      );
      expect(action!.kind, ActionKind.swipe);
      expect(action.x, 100);
      expect(action.y2, 200);
      expect(action.hasCoordinates, isTrue);
    });
  });

  group('settings persistence v0.6.0', () {
    test('defaults OFF/5s/empty, round-trips new fields', () {
      final defaults = SecureSettingsStore.decode(
        SecureSettingsStore.encode(
          const PersistedSettings(provider: ProviderSettings()),
        ),
      )!;
      expect(defaults.continuousScreenInLive, isFalse);
      expect(defaults.continuousIntervalSeconds, 5);
      expect(defaults.privateMode, isFalse);
      expect(defaults.excludedApps, isEmpty);

      final saved = SecureSettingsStore.decode(
        SecureSettingsStore.encode(
          const PersistedSettings(
            provider: ProviderSettings(),
            continuousScreenInLive: true,
            continuousIntervalSeconds: 10,
            privateMode: true,
            excludedApps: ['Bank', 'Mail'],
          ),
        ),
      )!;
      expect(saved.continuousScreenInLive, isTrue);
      expect(saved.continuousIntervalSeconds, 10);
      expect(saved.privateMode, isTrue);
      expect(saved.excludedApps, ['Bank', 'Mail']);

      // Old saves / bad interval default safely.
      final old = SecureSettingsStore.decode({
        'provider_kind': 'demo',
        'continuous_interval_seconds': '7',
      })!;
      expect(old.continuousScreenInLive, isFalse);
      expect(old.continuousIntervalSeconds, 5);
      expect(old.privateMode, isFalse);
    });
  });

  group('ScreenAttachState private mode', () {
    test('private mode blocks willSend even with toggle on', () {
      final state = ScreenAttachState(sendEnabled: true, privateMode: true)
        ..attach(frame([1]));
      expect(state.willSend, isFalse);
      state.privateMode = false;
      expect(state.willSend, isTrue);
    });
  });
}
