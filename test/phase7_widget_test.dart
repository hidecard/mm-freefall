import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/engine/update_check.dart';
import 'package:mm_freefall/engine/voice_input.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/screens/home_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Windows Talk records, transcribes, fills ask — never auto-runs',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // Real temp WAV the mocked native stop will point at.
      final wavFile = File(
        '${Directory.systemTemp.path}/mm_freefall_phase7_test.wav',
      );
      final wav = Uint8List(44 + 3200);
      wav.setRange(0, 4, 'RIFF'.codeUnits);
      wav.setRange(8, 12, 'WAVE'.codeUnits);
      // Sync IO: widget tests run in a fake-async zone.
      wavFile.writeAsBytesSync(wav);
      addTearDown(() {
        if (wavFile.existsSync()) wavFile.deleteSync();
      });

      const channel = MethodChannel('mm_freefall/voice');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            return switch (call.method) {
              'isAvailable' => true,
              'stop' => {'path': wavFile.path, 'bytes': wav.length},
              _ => null,
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final caps = PlatformCapabilities.forPlatform(AppPlatform.windows);
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            store: MemorySettingsStore(),
            capabilities: caps,
            voice: VoiceInput(
              channel: channel,
              capabilities: caps,
              transcribe: (_, _) async => 'scroll down',
            ),
          ),
        ),
      );
      await tester.pump();

      // Tap Talk to start recording.
      await tester.scrollUntilVisible(
        find.text('Talk · Push to talk'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Talk · Push to talk'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Listening'), findsWidgets);

      // Tap again (now labelled Listening…) to stop: transcribing,
      // then final fills the box. runAsync lets the real temp-file
      // read inside stop() complete.
      await tester.runAsync(() async {
        await tester.tap(find.text('Listening…'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final askField = tester.widget<TextField>(find.byType(TextField).first);
      expect(askField.controller!.text, 'scroll down');
      expect(find.textContaining('Check the text, then tap Run'), findsWidgets);
      // Filled only: no plan/step log entry was produced by itself.
      expect(find.textContaining('Demo plan (offline'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('auto update check: silent when OFF (default), dialog when ON', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var fetches = 0;
    UpdateChecker countingChecker() => UpdateChecker(
      fetch: (_) async {
        fetches++;
        return (
          200,
          '{"tag_name":"v1.4.0","html_url":'
              '"https://github.com/hidecard/mm-freefall/releases/tag/v1.4.0"}',
        );
      },
    );

    // Default OFF: no request at all on start.
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: MemorySettingsStore(),
          voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
          updateChecker: countingChecker(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(fetches, 0);
    expect(find.textContaining('Update available'), findsNothing);

    // Toggle ON in saved settings: one check, dialog for the update.
    final store = MemorySettingsStore();
    await store.save(
      const PersistedSettings(
        provider: ProviderSettings(),
        autoCheckUpdates: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          key: UniqueKey(),
          store: store,
          voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
          updateChecker: countingChecker(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(fetches, 1);
    expect(find.text('Update available: 1.4.0'), findsOneWidget);
    expect(find.text('Copy link'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
