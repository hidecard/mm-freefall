import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/models/strings.dart';
import 'package:mm_freefall/screens/home_screen.dart';
import 'package:mm_freefall/screens/settings_screen.dart';
import 'package:mm_freefall/models/action.dart';

Widget home(AppPlatform platform, {SettingsStore? store}) => MaterialApp(
  home: HomeScreen(
    store: store ?? MemorySettingsStore(),
    capabilities: PlatformCapabilities.forPlatform(platform),
  ),
);

void main() {
  testWidgets('iOS home is guide-only: modes disabled, limits explained', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(home(AppPlatform.ios));
    await tester.pump();

    expect(find.textContaining('guide-only'), findsWidgets);
    expect(find.textContaining('cannot control other apps'), findsWidgets);
    final segmented = tester.widget<SegmentedButton<AgentMode>>(
      find.byType(SegmentedButton<AgentMode>),
    );
    final enabled = {
      for (final segment in segmented.segments) segment.value: segment.enabled,
    };
    expect(enabled[AgentMode.dryRun], isTrue);
    expect(enabled[AgentMode.guide], isTrue);
    expect(enabled[AgentMode.background], isFalse);
    expect(enabled[AgentMode.drive], isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iOS Attach screen and Talk explain plainly', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(home(AppPlatform.ios));
    await tester.pump();

    await tester.ensureVisible(find.text('Attach screen'));
    await tester.pump();
    await tester.tap(find.text('Attach screen'));
    await tester.pump();
    expect(
      find.textContaining('Screen attach is not available on iOS'),
      findsWidgets,
    );
    // No consent dialog for a capture that cannot happen.
    expect(find.textContaining('Attach one screen image?'), findsNothing);
    await tester.pump(const Duration(seconds: 5));

    await tester.ensureVisible(find.text('Talk · Push to talk'));
    await tester.pump();
    await tester.tap(find.text('Talk · Push to talk'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.textContaining('Voice input is not available on iOS'),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Linux home shows the platform limit note', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(home(AppPlatform.linux));
    await tester.pump();

    expect(find.textContaining('Linux: Dry-run, Guide'), findsOneWidget);
    // Modes stay selectable on Linux; execution reports unsupported.
    final segmented = tester.widget<SegmentedButton<AgentMode>>(
      find.byType(SegmentedButton<AgentMode>),
    );
    expect(segmented.segments.every((s) => s.enabled), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings lists bundled packs and imports a custom pack', (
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
      find.text('instant-commands.zp'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('safety-policy.zp'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('app-notes.example.zp'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('No custom pack imported yet'), findsOneWidget);

    // Risky pack is rejected with a plain error.
    await tester.scrollUntilVisible(
      find.text('Import pack'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    final packField = find.widgetWithText(TextField, 'phrase => action');
    await tester.enterText(packField, 'send it => send');
    await tester.tap(find.text('Import pack'));
    await tester.pump();
    expect(find.textContaining('rejected'), findsWidgets);

    // Valid pack imports, lists entries, and can be deleted.
    await tester.enterText(
      packField,
      'open gmail => open_app Gmail\nmail ဖွင့် => open_app Gmail',
    );
    await tester.ensureVisible(find.text('Import pack'));
    await tester.pumpAndSettle();
    // ensureVisible parks it under the app bar; nudge it into view.
    await tester.drag(find.byType(ListView), const Offset(0, 200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import pack'));
    await tester.pump();
    expect(find.textContaining('Imported 2 phrases'), findsOneWidget);
    expect(find.text('open gmail'), findsWidgets);

    await tester.scrollUntilVisible(
      find.text('Delete imported pack'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Delete imported pack'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete imported pack'));
    await tester.pump();
    expect(find.textContaining('Pack deleted'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('imported pack phrase matches before the planner and logs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = MemorySettingsStore();
    await store.save(
      const PersistedSettings(
        provider: ProviderSettings(),
        customPackText: 'open gmail => open_app Gmail',
      ),
    );
    await tester.pumpWidget(home(AppPlatform.linux, store: store));
    await tester.pump();
    await tester.pump();

    final askField = find.byType(TextField).first;
    await tester.ensureVisible(askField);
    await tester.enterText(askField, 'open gmail');
    // Submit from the keyboard action (Run button sits under the
    // test keyboard overlay after enterText).
    await tester.testTextInput.receiveAction(TextInputAction.send);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    await tester.scrollUntilVisible(
      find.textContaining('pack phrase matched'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('pack phrase matched'), findsWidgets);
    expect(find.textContaining('Open Gmail'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
