import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/bench.dart';
import 'package:mm_freefall/engine/frame_signature.dart';
import 'package:mm_freefall/engine/live_session.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/models/screen_frame.dart';

ScreenFrame frame(List<int> bytes, {int width = 800, int height = 600}) =>
    ScreenFrame(
      pngBytes: Uint8List.fromList(bytes),
      width: width,
      height: height,
      source: 'brain',
    );

void main() {
  group('BenchRecorder with fake clock', () {
    test('plan time rides on first row; totals add up; export text', () {
      var now = 0;
      final clock = BenchClock(nowMs: () => now);
      final recorder = BenchRecorder(clock: clock)
        ..startRun(request: 'scroll down', modeLabel: 'Drive');

      now += 120; // planning
      recorder.recordPlan(120);
      recorder.recordStep(label: 'Scroll down', decideMs: 5, executeMs: 40);
      recorder.recordStep(label: 'Wait', decideMs: 3, executeMs: 800);

      final bench = recorder.finish();
      expect(bench.steps[0].planMs, 120);
      expect(bench.steps[1].planMs, 0);
      expect(bench.steps[0].totalMs, 165);
      expect(bench.totalMs, 165 + 803);

      final text = bench.exportText();
      expect(text, contains('Mm Freefall bench'));
      expect(text, contains('Request: scroll down'));
      expect(text, contains('1. Scroll down | 120 | 5 | 40 | 165'));
      expect(text, contains('Total | | | | 968'));
    });

    test('measure uses the injected clock', () async {
      var now = 1000;
      final clock = BenchClock(nowMs: () => now);
      final (result, elapsed) = await clock.measure(() async {
        now += 42;
        return 'done';
      });
      expect(result, 'done');
      expect(elapsed, 42);
    });

    test('a new run replaces the old bench (last run only)', () {
      final recorder = BenchRecorder(clock: BenchClock(nowMs: () => 0))
        ..startRun(request: 'first', modeLabel: 'Dry-run')
        ..recordPlan(10)
        ..recordStep(label: 'A', decideMs: 0, executeMs: 0);
      expect(recorder.finish().request, 'first');
      recorder
        ..startRun(request: 'second', modeLabel: 'Dry-run')
        ..recordPlan(20);
      final bench = recorder.finish();
      expect(bench.request, 'second');
      expect(bench.steps, isEmpty);
    });
  });

  group('FrameSignature change-gate', () {
    final base = List<int>.generate(4096, (i) => (i * 7) % 251);

    test('identical frames are unchanged (>98% similar)', () {
      final a = FrameSignature.of(frame(base));
      final b = FrameSignature.of(frame(List.of(base)));
      expect(a.similarityTo(b), 1.0);
      expect(a.isUnchangedFrom(b), isTrue);
    });

    test('a tiny change still counts as unchanged', () {
      final tweaked = List.of(base);
      tweaked[0] = (tweaked[0] + 1) % 256; // 1 sampled byte of 256
      final a = FrameSignature.of(frame(base));
      final b = FrameSignature.of(frame(tweaked));
      expect(b.similarityTo(a), greaterThan(0.98));
      expect(b.isUnchangedFrom(a), isTrue);
    });

    test('a different screen is changed and gets re-sent', () {
      final other = List<int>.generate(4096, (i) => (i * 13 + 5) % 251);
      final gate = FrameChangeGate();
      expect(gate.shouldSend(frame(base)), isTrue, reason: 'first send');
      gate.markSent(frame(base));
      expect(gate.shouldSend(frame(List.of(base))), isFalse);
      expect(gate.shouldSend(frame(other)), isTrue);
      gate.reset();
      expect(gate.shouldSend(frame(base)), isTrue);
    });

    test('different dimensions count as changed', () {
      final a = FrameSignature.of(frame(base, width: 800, height: 600));
      final b = FrameSignature.of(frame(base, width: 400, height: 600));
      expect(a.similarityTo(b), 0);
    });
  });

  group('LiveSession', () {
    test('Demo live is allowed offline; real providers can too', () {
      expect(LiveSession.canStart(ProviderKind.demo), isTrue);
      expect(LiveSession.canStart(ProviderKind.openAiCompatible), isTrue);
      expect(LiveSession.canStart(ProviderKind.ollama), isTrue);
      expect(LiveSession.isOfflineDemo(ProviderKind.demo), isTrue);
      expect(LiveSession.isOfflineDemo(ProviderKind.ollama), isFalse);
    });

    test('turns and log with timing', () {
      final live = LiveSession()..start();
      expect(live.beginTurn(), 1);
      live.recordTurn(request: 'scroll down', elapsedMs: 900, outcome: 'ok');
      expect(live.beginTurn(), 2);
      expect(live.log.single.line, contains('Turn 1 (900ms)'));
      live.stop();
      expect(live.active, isFalse);
      live.start();
      expect(live.turn, 0);
      expect(live.log, isEmpty);
    });

    test('stop phrases EN/MM', () {
      expect(LiveSession.isStopPhrase('stop'), isTrue);
      expect(LiveSession.isStopPhrase(' Stop '), isTrue);
      expect(LiveSession.isStopPhrase('ရပ်ပါ'), isTrue);
      expect(LiveSession.isStopPhrase('stop the music'), isFalse);
      expect(LiveSession.isStopPhrase('scroll down'), isFalse);
    });
  });

  group('EscTwiceTracker (800ms window)', () {
    test('first Esc pauses, second within 800ms stops', () {
      final tracker = EscTwiceTracker();
      expect(
        tracker.registerEsc(nowMs: 1000, busy: true, alreadyPaused: false),
        EscAction.pause,
      );
      expect(
        tracker.registerEsc(nowMs: 1700, busy: true, alreadyPaused: true),
        EscAction.stop,
      );
    });

    test('second Esc after the window is a fresh pause, not a stop', () {
      final tracker = EscTwiceTracker();
      tracker.registerEsc(nowMs: 1000, busy: true, alreadyPaused: false);
      expect(
        tracker.registerEsc(nowMs: 2000, busy: true, alreadyPaused: true),
        EscAction.pause,
      );
      // ...and a quick third Esc now stops.
      expect(
        tracker.registerEsc(nowMs: 2400, busy: true, alreadyPaused: true),
        EscAction.stop,
      );
    });

    test('Esc with nothing running does nothing here', () {
      final tracker = EscTwiceTracker();
      expect(
        tracker.registerEsc(nowMs: 0, busy: false, alreadyPaused: false),
        EscAction.none,
      );
    });
  });
}
