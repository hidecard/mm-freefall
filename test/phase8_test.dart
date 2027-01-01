import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/brain_status.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/run_history.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/engine/voice_input.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/models/strings.dart';
import 'package:mm_freefall/screens/home_screen.dart';
import 'package:mm_freefall/screens/settings_screen.dart';

Uint8List fakeWav() {
  final bytes = Uint8List(44 + 3200);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  bytes.setRange(8, 12, 'WAVE'.codeUnits);
  return bytes;
}

class FakeRecorder implements VoiceRecorderProcess {
  final _exit = Completer<int>();
  final _stderr = StreamController<String>();
  final signals = <ProcessSignal>[];

  @override
  Future<int> get exitCode => _exit.future;
  @override
  Stream<String> get stderrText => _stderr.stream;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    if (!_exit.isCompleted) _exit.complete(0);
    return true;
  }

  void failEarly(String message) {
    _stderr.add(message);
    if (!_exit.isCompleted) _exit.complete(1);
  }
}

class FakeBrainProcess implements BrainProcessHandle {
  final _exit = Completer<int>();
  final signals = <ProcessSignal>[];
  @override
  Future<int> get exitCode => _exit.future;
  @override
  Stream<String> get stderrText => const Stream.empty();
  @override
  Stream<String> get stdoutText => const Stream.empty();
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    if (!_exit.isCompleted) _exit.complete(0);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Linux voice via arecord/parecord (v0.8.0)', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('mm_p8'));
    tearDown(() => dir.delete(recursive: true));

    VoiceInput linuxVoice({
      required VoiceRecorderStarter starter,
      TranscribeFn? transcribe,
      Duration maxDuration = const Duration(seconds: 120),
      VoiceToolProbe? probe,
    }) => VoiceInput(
      capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
      recorderStarter: starter,
      recorderTempDir: dir,
      recorderStartGrace: const Duration(milliseconds: 20),
      maxRecordingDuration: maxDuration,
      toolProbe: probe,
      transcribe: transcribe ?? (_, _) async => 'scroll down',
    );

    test('arecord args are 16k mono wav; parecord fallback shape', () {
      expect(VoiceInput.linuxRecorderArgs('arecord', '/tmp/x.wav'), [
        '-q',
        '-f',
        'S16_LE',
        '-r',
        '16000',
        '-c',
        '1',
        '-t',
        'wav',
        '-d',
        '120',
        '/tmp/x.wav',
      ]);
      expect(VoiceInput.linuxRecorderArgs('parecord', '/tmp/x.wav'), [
        '--format=s16le',
        '--rate=16000',
        '--channels=1',
        '--file-format=wav',
        '/tmp/x.wav',
      ]);
    });

    test(
      'arecord missing -> parecord records, stop transcribes, temp gone',
      () async {
        final tried = <String>[];
        FakeRecorder? recorder;
        String? wavPath;
        final voice = linuxVoice(
          starter: (tool, args) async {
            tried.add(tool);
            if (tool == 'arecord') {
              throw ProcessException(tool, args, 'No such file');
            }
            wavPath = args.last;
            await File(wavPath!).writeAsBytes(fakeWav());
            return recorder = FakeRecorder();
          },
          transcribe: (wav, language) async {
            expect(wav, fakeWav());
            expect(language, 'my');
            return 'အောက်ဆင်း';
          },
        );
        final eventsFuture = voice.events.take(3).toList();
        final started = await voice.start('my-MM');
        expect(started.ok, isTrue);
        expect(tried, ['arecord', 'parecord']);
        expect(voice.recording, isTrue);
        await voice.stop();
        final events = await eventsFuture;
        expect(events.map((e) => e.type), [
          VoiceEventType.started,
          VoiceEventType.transcribing,
          VoiceEventType.finalResult,
        ]);
        expect(events.last.text, 'အောက်ဆင်း');
        expect(recorder!.signals, [ProcessSignal.sigint]);
        expect(await File(wavPath!).exists(), isFalse);
      },
    );

    test('arecord mic failure falls back to parecord', () async {
      final voice = linuxVoice(
        starter: (tool, args) async {
          final recorder = FakeRecorder();
          if (tool == 'arecord') {
            recorder.failEarly('arecord: audio open error: Device busy');
          } else {
            await File(args.last).writeAsBytes(fakeWav());
          }
          return recorder;
        },
      );
      final eventsFuture = voice.events.take(3).toList();
      expect((await voice.start('en-US')).ok, isTrue);
      await voice.stop();
      expect((await eventsFuture).last.text, 'scroll down');
    });

    test('both tools missing is RECORDER_MISSING, plain EN/MM', () async {
      final voice = linuxVoice(
        starter: (tool, args) async =>
            throw ProcessException(tool, args, 'No such file'),
        probe: (_) async => false,
      );
      expect(await voice.isAvailable(), isFalse);
      final result = await voice.start('en-US');
      expect(result.ok, isFalse);
      expect(result.code, 'RECORDER_MISSING');
      expect(result.message, contains('alsa-utils'));
      expect(result.message, contains('Nothing was recorded'));
      expect(
        VoiceInput.friendlyError(result.code, burmese: true),
        contains('alsa-utils'),
      );
      expect(dir.listSync(), isEmpty);
    });

    test(
      'both tools fail to open mic is MIC_UNAVAILABLE with detail',
      () async {
        final voice = linuxVoice(
          starter: (tool, args) async {
            final recorder = FakeRecorder();
            recorder.failEarly('$tool: no such device');
            return recorder;
          },
        );
        final result = await voice.start('en-US');
        expect(result.ok, isFalse);
        expect(result.code, 'MIC_UNAVAILABLE');
        expect(result.message, contains('no such device'));
        expect(result.message, contains('Nothing was recorded'));
        expect(
          VoiceInput.friendlyError(
            result.code,
            burmese: false,
            nativeMessage: result.message,
          ),
          contains('microphone could not be opened'),
        );
        expect(dir.listSync(), isEmpty);
      },
    );

    test('cancel kills recorder, deletes temp, never transcribes', () async {
      var transcribed = false;
      String? wavPath;
      FakeRecorder? recorder;
      final voice = linuxVoice(
        starter: (tool, args) async {
          wavPath = args.last;
          await File(wavPath!).writeAsBytes(fakeWav());
          return recorder = FakeRecorder();
        },
        transcribe: (_, _) async {
          transcribed = true;
          return 'nope';
        },
      );
      final eventsFuture = voice.events.take(2).toList();
      await voice.start('en-US');
      await voice.cancel();
      expect((await eventsFuture).map((e) => e.type), [
        VoiceEventType.started,
        VoiceEventType.stopped,
      ]);
      expect(transcribed, isFalse);
      expect(recorder!.signals, [ProcessSignal.sigint]);
      expect(await File(wavPath!).exists(), isFalse);
    });

    test('cap auto-stops, transcribes, and says it was capped', () async {
      final voice = linuxVoice(
        maxDuration: const Duration(milliseconds: 80),
        starter: (tool, args) async {
          await File(args.last).writeAsBytes(fakeWav());
          return FakeRecorder();
        },
      );
      final eventsFuture = voice.events.take(3).toList();
      await voice.start('en-US');
      final events = await eventsFuture.timeout(const Duration(seconds: 5));
      expect(events.last.type, VoiceEventType.finalResult);
      expect(events.last.message, contains('capped'));
      expect(voice.recording, isFalse);
    });

    test('brain missing after recording is a plain error event', () async {
      final voice = linuxVoice(
        starter: (tool, args) async {
          await File(args.last).writeAsBytes(fakeWav());
          return FakeRecorder();
        },
        transcribe: (_, _) async => throw TranscribeException(
          'BRAIN_UNREACHABLE',
          'The Go brain is not reachable at http://127.0.0.1:8765',
        ),
      );
      final eventsFuture = voice.events.take(3).toList();
      await voice.start('en-US');
      await voice.stop();
      final events = await eventsFuture;
      expect(events.last.type, VoiceEventType.error);
      expect(events.last.code, 'BRAIN_UNREACHABLE');
    });
  });

  group('run history (v0.8.0, opt-in)', () {
    test('redacts password-ish values and key shapes', () {
      expect(
        RunHistoryEntry.redact('type my password is hunter2 please'),
        isNot(contains('hunter2')),
      );
      expect(
        RunHistoryEntry.redact('api_key=abc123secret scroll'),
        isNot(contains('abc123secret')),
      );
      expect(
        RunHistoryEntry.redact('Authorization: Bearer tok123456'),
        isNot(contains('tok123456')),
      );
      expect(
        RunHistoryEntry.redact('use sk-1234567890abcdef now'),
        isNot(contains('sk-1234567890abcdef')),
      );
      expect(
        RunHistoryEntry.redact('စကားဝှက် hunter2'),
        isNot(contains('hunter2')),
      );
      expect(RunHistoryEntry.redact('scroll down'), 'scroll down');
    });

    test('fromRun redacts, caps text, keeps only run fields', () {
      final entry = RunHistoryEntry.fromRun(
        request: 'password is hunter2 ${'x' * 600}',
        modeLabel: 'Dry-run',
        resultSummary: '1 planned',
        stepsCount: 1,
        timestamp: DateTime(2027, 1, 1, 6, 36),
      );
      expect(entry.request, isNot(contains('hunter2')));
      expect(entry.request.length, lessThanOrEqualTo(501));
      expect(entry.timestampLabel, '2027-01-01 06:36');
      expect(entry.toJson().keys, {
        'request',
        'mode',
        'summary',
        'timestamp',
        'steps',
      });
    });

    test('last 20 only, newest first; encode/decode tolerant', () {
      var entries = <RunHistoryEntry>[];
      for (var i = 0; i < 25; i++) {
        entries = RunHistoryEntry.addTo(
          entries,
          RunHistoryEntry.fromRun(
            request: 'run $i',
            modeLabel: 'Guide',
            resultSummary: 'ok',
            stepsCount: i,
          ),
        );
      }
      expect(entries, hasLength(20));
      expect(entries.first.request, 'run 24');
      expect(entries.last.request, 'run 5');
      final decoded = RunHistoryEntry.decodeList(
        RunHistoryEntry.encodeList(entries),
      );
      expect(decoded.first.request, 'run 24');
      expect(RunHistoryEntry.decodeList('not json'), isEmpty);
      expect(RunHistoryEntry.decodeList('[{"bad":1}]'), isEmpty);
      // Tampered storage is re-redacted on decode.
      final tampered = RunHistoryEntry.decodeList(
        '[{"request":"password is hunter2","mode":"Drive",'
        '"summary":"ok","timestamp":"2027-01-01T00:00:00","steps":2}]',
      );
      expect(tampered.single.request, isNot(contains('hunter2')));
    });

    test('export text carries fields, never the secret', () {
      final text = RunHistoryEntry.exportText([
        RunHistoryEntry.fromRun(
          request: 'open Chrome, password is hunter2',
          modeLabel: 'Dry-run',
          resultSummary: '1 planned (Dry-run, nothing executed), 0 skipped',
          stepsCount: 1,
          timestamp: DateTime(2027, 1, 1, 6, 36),
        ),
      ], burmese: false);
      expect(text, contains('2027-01-01 06:36'));
      expect(text, contains('Dry-run'));
      expect(text, contains('[redacted]'));
      expect(text, isNot(contains('hunter2')));
    });

    test('toggles default OFF and round-trip; old saves default OFF', () {
      const defaults = PersistedSettings(provider: ProviderSettings());
      expect(defaults.saveRunHistory, isFalse);
      expect(defaults.autoStartBrain, isFalse);
      final decoded = SecureSettingsStore.decode(
        SecureSettingsStore.encode(
          defaults.copyWith(saveRunHistory: true, autoStartBrain: true),
        ),
      );
      expect(decoded!.saveRunHistory, isTrue);
      expect(decoded.autoStartBrain, isTrue);
      final old = SecureSettingsStore.decode({'provider_kind': 'demo'});
      expect(old!.saveRunHistory, isFalse);
      expect(old.autoStartBrain, isFalse);
    });

    test('memory store save/load/clear', () async {
      final store = MemoryRunHistoryStore();
      await store.save([
        RunHistoryEntry.fromRun(
          request: 'scroll down',
          modeLabel: 'Dry-run',
          resultSummary: 'ok',
          stepsCount: 1,
        ),
      ]);
      expect(await store.load(), hasLength(1));
      await store.clear();
      expect(await store.load(), isEmpty);
    });
  });

  group('desktop brain status (v0.8.0)', () {
    test('parseHealth distinguishes ok from wrong response', () {
      final ok = BrainStatusChecker.parseHealth(
        200,
        '{"ok":true,"service":"mm-freefall-brain","version":"0.9.0"}',
      );
      expect(ok.status, BrainHealthStatus.ok);
      expect(ok.version, '0.9.0');
      for (final (code, body) in [
        (404, 'not found'),
        (200, 'hello'),
        (200, '{"ok":false,"error":"broken"}'),
        (200, '{"ok":true,"service":"something-else"}'),
      ]) {
        expect(
          BrainStatusChecker.parseHealth(code, body).status,
          BrainHealthStatus.wrongResponse,
          reason: '$code $body',
        );
      }
    });

    test('check: refused is notRunning, slow is timeout', () async {
      final refused = BrainStatusChecker(
        fetch: (_) async => throw const SocketException('refused'),
      );
      expect((await refused.check()).status, BrainHealthStatus.notRunning);
      final slow = BrainStatusChecker(
        timeout: const Duration(milliseconds: 20),
        fetch: (_) => Future.delayed(
          const Duration(milliseconds: 200),
          () => (200, '{"ok":true}'),
        ),
      );
      expect((await slow.check()).status, BrainHealthStatus.timeout);
    });

    test('start command per OS', () {
      expect(
        BrainStatusChecker.startCommand(AppPlatform.windows),
        'mm-freefall-brain.exe serve',
      );
      expect(
        BrainStatusChecker.startCommand(AppPlatform.linux),
        './mm-freefall-brain serve',
      );
      expect(
        BrainStatusChecker.startCommand(AppPlatform.macos),
        './mm-freefall-brain serve',
      );
    });

    test(
      'launcher: not found, launch + stop, early exit fails plain',
      () async {
        final missing = BrainLauncher(
          capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
          executableDir: '/app',
          fileExists: (_) => false,
        );
        expect(
          (await missing.startIfBundled()).outcome,
          BrainLaunchOutcome.notFound,
        );

        final process = FakeBrainProcess();
        String? startedPath;
        List<String>? startedArgs;
        final launcher = BrainLauncher(
          capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
          executableDir: '/app',
          fileExists: (path) => path == '/app/mm-freefall-brain',
          startGrace: const Duration(milliseconds: 10),
          starter: (exe, args, {workingDirectory}) async {
            startedPath = exe;
            startedArgs = args;
            return process;
          },
        );
        final launched = await launcher.startIfBundled();
        expect(launched.outcome, BrainLaunchOutcome.launched);
        expect(startedPath, '/app/mm-freefall-brain');
        expect(startedArgs, ['serve']);
        expect(launcher.launchedByUs, isTrue);
        await launcher.stop();
        expect(process.signals, [ProcessSignal.sigterm]);
        expect(launcher.launchedByUs, isFalse);

        final dying = BrainLauncher(
          capabilities: PlatformCapabilities.forPlatform(AppPlatform.windows),
          executableDir: r'C:\app',
          fileExists: (_) => true,
          startGrace: const Duration(milliseconds: 50),
          starter: (exe, args, {workingDirectory}) async {
            expect(exe, contains('mm-freefall-brain.exe'));
            final p = FakeBrainProcess();
            p.kill();
            return p;
          },
        );
        final failed = await dying.startIfBundled();
        expect(failed.outcome, BrainLaunchOutcome.failed);
        expect(failed.detail, contains('exited'));
      },
    );
  });

  group('phase8 widgets', () {
    String? clipboardText;
    setUp(() {
      clipboardText = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboardText = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    Future<MemorySettingsStore> storeWith(PersistedSettings settings) async {
      final store = MemorySettingsStore();
      await store.save(settings);
      return store;
    }

    Future<void> pumpHome(
      WidgetTester tester, {
      required AppPlatform platform,
      PersistedSettings settings = const PersistedSettings(
        provider: ProviderSettings(),
      ),
      MemoryRunHistoryStore? historyStore,
      BrainStatusChecker? brainChecker,
      BrainLauncher? brainLauncher,
    }) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            store: await storeWith(settings),
            historyStore: historyStore ?? MemoryRunHistoryStore(),
            capabilities: PlatformCapabilities.forPlatform(platform),
            brainChecker:
                brainChecker ??
                BrainStatusChecker(
                  fetch: (_) async => throw const SocketException('down'),
                ),
            brainLauncher:
                brainLauncher ??
                BrainLauncher(
                  capabilities: PlatformCapabilities.forPlatform(platform),
                  executableDir: '/app',
                  fileExists: (_) => false,
                ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('brain not running: plain card, command, copy, toggle OFF', (
      tester,
    ) async {
      await pumpHome(tester, platform: AppPlatform.linux);
      expect(find.text('Desktop brain'), findsOneWidget);
      expect(find.textContaining('Brain is not running'), findsOneWidget);
      expect(find.text('./mm-freefall-brain serve'), findsOneWidget);
      expect(
        find.textContaining('No brain program was found beside this app'),
        findsOneWidget,
      );
      final toggle = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Start brain automatically'),
      );
      expect(toggle.value, isFalse);
      await tester.ensureVisible(find.text('Copy command'));
      await tester.tap(find.text('Copy command'));
      await tester.pumpAndSettle();
      expect(clipboardText, './mm-freefall-brain serve');
      expect(find.text('Start command copied.'), findsOneWidget);
    });

    testWidgets('brain ok and wrong response read differently', (tester) async {
      await pumpHome(
        tester,
        platform: AppPlatform.windows,
        brainChecker: BrainStatusChecker(
          fetch: (_) async => (
            200,
            '{"ok":true,"service":"mm-freefall-brain","version":"0.9.0"}',
          ),
        ),
      );
      expect(
        find.textContaining('Brain is running (version 0.9.0)'),
        findsOneWidget,
      );
      expect(find.textContaining('mm-freefall-brain.exe serve'), findsNothing);
    });

    testWidgets('brain wrong response is not "not running"', (tester) async {
      await pumpHome(
        tester,
        platform: AppPlatform.windows,
        brainChecker: BrainStatusChecker(
          fetch: (_) async => (200, '{"ok":true,"service":"other"}'),
        ),
      );
      expect(
        find.textContaining('not a healthy Mm Freefall brain'),
        findsOneWidget,
      );
      expect(
        find.textContaining('mm-freefall-brain.exe serve'),
        findsOneWidget,
      );
      expect(find.text('Start brain'), findsNothing);
    });

    testWidgets('auto-start toggle launches bundled brain, off stops it', (
      tester,
    ) async {
      var fetches = 0;
      final process = FakeBrainProcess();
      await pumpHome(
        tester,
        platform: AppPlatform.linux,
        brainChecker: BrainStatusChecker(
          fetch: (_) async {
            fetches++;
            if (fetches == 1) throw const SocketException('down');
            return (
              200,
              '{"ok":true,"service":"mm-freefall-brain","version":"0.9.0"}',
            );
          },
        ),
        brainLauncher: BrainLauncher(
          capabilities: PlatformCapabilities.forPlatform(AppPlatform.linux),
          executableDir: '/app',
          fileExists: (_) => true,
          startGrace: const Duration(milliseconds: 10),
          starter: (exe, args, {workingDirectory}) async => process,
        ),
      );
      expect(find.textContaining('Brain is not running'), findsOneWidget);
      expect(find.text('Start brain'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Start brain automatically'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(find.text('Start brain automatically'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start brain automatically'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Brain is running'), findsOneWidget);
      expect(process.signals, isEmpty);
      final toggle = find.descendant(
        of: find.widgetWithText(SwitchListTile, 'Start brain automatically'),
        matching: find.byType(Switch),
      );
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(process.signals, [ProcessSignal.sigterm]);
    });

    testWidgets('history opt-in: run is saved, shown, exported, cleared', (
      tester,
    ) async {
      final historyStore = MemoryRunHistoryStore();
      await pumpHome(
        tester,
        platform: AppPlatform.android,
        settings: const PersistedSettings(
          provider: ProviderSettings(),
          saveRunHistory: true,
        ),
        historyStore: historyStore,
      );
      final chip = find.widgetWithText(ActionChip, 'scroll down');
      await tester.scrollUntilVisible(
        chip,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(await historyStore.load(), hasLength(1));
      await tester.tap(find.byTooltip('Run history'));
      await tester.pumpAndSettle();
      expect(find.text('scroll down'), findsOneWidget);
      expect(find.text('Dry-run'), findsOneWidget);
      expect(find.textContaining('1 planned'), findsOneWidget);
      await tester.tap(find.text('Copy history'));
      await tester.pumpAndSettle();
      expect(clipboardText, contains('Request: scroll down'));
      await tester.tap(find.text('Clear history'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Clear history'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No saved runs yet'), findsOneWidget);
      expect(await historyStore.load(), isEmpty);
    });

    testWidgets('history default OFF: run saves nothing, screen says so', (
      tester,
    ) async {
      final historyStore = MemoryRunHistoryStore();
      await pumpHome(
        tester,
        platform: AppPlatform.android,
        historyStore: historyStore,
      );
      final chip = find.widgetWithText(ActionChip, 'scroll down');
      await tester.scrollUntilVisible(
        chip,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(await historyStore.load(), isEmpty);
      await tester.tap(find.byTooltip('Run history'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No saved runs yet'), findsOneWidget);
      expect(find.textContaining('Saving is currently OFF'), findsOneWidget);
    });

    testWidgets('settings save-history toggle defaults OFF', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SettingsScreen(
            initial: ProviderSettings(),
            strings: AppStrings(burmese: false),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(SwitchListTile, 'Save run history');
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(tester.widget<SwitchListTile>(tile).value, isFalse);
      expect(find.textContaining('Off by default'), findsWidgets);
    });
  });
}
