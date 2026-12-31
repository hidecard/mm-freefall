import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/engine/tts.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/models/strings.dart';
import 'package:mm_freefall/screens/home_screen.dart';
import 'package:mm_freefall/screens/settings_screen.dart';

class RecordingTts extends SpeechOutput {
  RecordingTts()
    : super(
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
      );

  final spoken = <String>[];
  int stops = 0;

  @override
  Future<TtsResult> speak(String text, {required bool burmese}) async {
    spoken.add(text);
    return const TtsResult(ok: true);
  }

  @override
  Future<void> stop() async => stops++;
}

void main() {
  testWidgets('settings: Speak results defaults OFF, privacy note shown', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          initial: const ProviderSettings(),
          strings: const AppStrings(burmese: false),
          store: MemorySettingsStore(),
        ),
      ),
    );
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('Speak results'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    final tile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Speak results'),
    );
    expect(tile.value, isFalse);
    expect(find.textContaining('final summary'), findsWidgets);
    // Android accessibility privacy note sits with the toggles.
    expect(
      find.textContaining('Screen content is never sent anywhere'),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('run summary is spoken only when the toggle is on', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // Toggle OFF (default): demo run speaks nothing.
    final offTts = RecordingTts();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          key: const ValueKey('off'),
          store: MemorySettingsStore(),
          capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
          tts: offTts,
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.textContaining('See it work'));
    await tester.pump();
    await tester.tap(find.textContaining('See it work'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    expect(offTts.spoken, isEmpty);

    // Toggle ON (saved): the final dry-run summary is spoken once.
    final onTts = RecordingTts();
    final store = MemorySettingsStore();
    await store.save(
      const PersistedSettings(provider: ProviderSettings(), speakResults: true),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          key: const ValueKey('on'),
          store: store,
          capabilities: PlatformCapabilities.forPlatform(AppPlatform.android),
          tts: onTts,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.ensureVisible(find.textContaining('See it work'));
    await tester.pump();
    await tester.tap(find.textContaining('See it work'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    expect(onTts.spoken, hasLength(1));
    expect(onTts.spoken.single, contains('planned'));
    expect(onTts.spoken.single, contains('nothing executed'));
    expect(tester.takeException(), isNull);
  });
}
