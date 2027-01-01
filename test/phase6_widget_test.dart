import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/app_notes.dart';
import 'package:mm_freefall/engine/platform_capabilities.dart';
import 'package:mm_freefall/engine/screen_capture.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/engine/voice_input.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/models/screen_frame.dart';
import 'package:mm_freefall/models/strings.dart';
import 'package:mm_freefall/screens/home_screen.dart';
import 'package:mm_freefall/screens/settings_screen.dart';

/// A real 1x1 PNG (preview decodes) padded with a pattern so the
/// change-gate signature differs between frame variants.
Uint8List frameBytes(int seed) {
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
  );
  return Uint8List.fromList([
    ...png,
    ...List<int>.generate(4096, (i) => (i * seed + seed) % 251),
  ]);
}

ScreenFrame fakeFrame(int seed) => ScreenFrame(
  pngBytes: frameBytes(seed),
  width: 1280,
  height: 720,
  source: 'brain',
  displayWidth: 2560,
  displayHeight: 1440,
);

class FakeScreenCapture extends ScreenCapture {
  FakeScreenCapture(this.seeds)
    : super(
        capabilities: PlatformCapabilities.forPlatform(AppPlatform.windows),
      );

  /// Frame seeds returned in order (last one repeats).
  final List<int> seeds;
  int index = 0;
  int sessionStarts = 0;
  int sessionStops = 0;
  int frames = 0;

  ScreenFrame _next() {
    frames++;
    final seed = seeds[index < seeds.length ? index : seeds.length - 1];
    index++;
    return fakeFrame(seed);
  }

  @override
  Future<ScreenFrame> capture() async => _next();

  @override
  Future<void> startContinuousSession() async => sessionStarts++;

  @override
  Future<ScreenFrame> captureContinuousFrame() async => _next();

  @override
  Future<void> stopContinuousSession() async => sessionStops++;
}

Future<MemorySettingsStore> storeWith(PersistedSettings settings) async {
  final store = MemorySettingsStore();
  await store.save(settings);
  return store;
}

/// Scrolls [finder] into the viewport (scrollUntilVisible alone
/// stops at the cache extent, which is not tappable).
Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(finder);
  // Let the scroll animation finish so the tap hit-tests.
  await tester.pumpAndSettle();
}

const ollama = ProviderSettings(
  kind: ProviderKind.ollama,
  baseUrl: 'http://127.0.0.1:11434/v1',
  model: 'llama3.1',
);

void main() {
  testWidgets('settings: continuous/private/exclusions default OFF, '
      'editable and saved', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SettingsResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                result = await Navigator.of(context).push<SettingsResult>(
                  MaterialPageRoute(
                    builder: (_) => SettingsScreen(
                      initial: ollama,
                      strings: const AppStrings(burmese: false),
                      store: MemorySettingsStore(),
                    ),
                  ),
                );
              },
              child: const Text('open settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open settings'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Continuous screen in Live'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    final continuousTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Continuous screen in Live'),
    );
    expect(continuousTile.value, isFalse);
    expect(
      find.textContaining('never sent by itself without a request'),
      findsWidgets,
    );
    await tester.tap(
      find.widgetWithText(SwitchListTile, 'Continuous screen in Live'),
    );
    await tester.pump();
    await tester.tap(find.text('10s'));
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('Private mode'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    final privateTile = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Private mode'),
    );
    expect(privateTile.value, isFalse);
    await tester.tap(find.widgetWithText(SwitchListTile, 'Private mode'));
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('Never attach screen for these apps'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('No excluded apps yet.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'App name'), 'Bank');
    await tester.tap(find.text('Add app'));
    await tester.pump();
    expect(find.text('Bank'), findsWidgets);

    await tester.scrollUntilVisible(
      find.text('Save'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.continuousScreenInLive, isTrue);
    expect(result!.continuousIntervalSeconds, 10);
    expect(result!.privateMode, isTrue);
    expect(result!.excludedApps, ['Bank']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('private mode: banner, attach blocked, instant still works', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = await storeWith(
      const PersistedSettings(provider: ProviderSettings(), privateMode: true),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
          capabilities: PlatformCapabilities.forPlatform(AppPlatform.windows),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('Private mode is ON'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('Attach screen'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    final attachButton = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Attach screen'),
        matching: find.byWidgetPredicate((w) => w is OutlinedButton),
      ),
    );
    expect(attachButton.onPressed, isNull);

    await tester.scrollUntilVisible(
      find.byType(TextField),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.byType(TextField).first, 'scroll down');
    // Submit from the keyboard: the Run button can sit under the
    // app bar after scrolling back up in this tall layout.
    await tester.testTextInput.receiveAction(TextInputAction.send);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    await tester.scrollUntilVisible(
      find.textContaining('Dry-run: planned only'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Dry-run: planned only'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('excluded open_app: screen never attached (two-pass), '
      'allowed turn scales coordinates', (tester) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = await storeWith(
      const PersistedSettings(
        provider: ollama,
        sendScreenToModel: true,
        screenConsentGiven: true,
        excludedApps: ['Bank'],
      ),
    );
    final capture = FakeScreenCapture([7, 7]);
    final plannerScreens = <ScreenFrame?>[];
    var plannerCalls = 0;
    Future<List<AgentAction>> planner(
      String request,
      ProviderSettings settings, {
      ScreenFrame? screen,
      List<AppNote> notes = const [],
      void Function(String note)? onNote,
    }) async {
      plannerCalls++;
      plannerScreens.add(screen);
      if (request.contains('my app')) {
        return const [
          AgentAction(
            kind: ActionKind.openApp,
            label: 'Open Bank',
            app: 'Bank',
          ),
        ];
      }
      if (screen == null) {
        return const [
          AgentAction(
            kind: ActionKind.openApp,
            label: 'Open Chrome',
            app: 'Chrome',
          ),
        ];
      }
      return const [
        AgentAction(
          kind: ActionKind.click,
          label: 'Click at (640, 360)',
          x: 640,
          y: 360,
        ),
      ];
    }

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
          screenCapture: capture,
          plannerOverride: planner,
          capabilities: PlatformCapabilities.forPlatform(AppPlatform.windows),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // Turn 1: plan opens excluded Bank -> image never sent.
    await tester.scrollUntilVisible(
      find.text('Attach screen'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(find.text('Attach screen'));
    await tester.pump();
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byType(TextField).first,
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byType(TextField).first,
      'please open my app for me',
    );
    await tester.ensureVisible(find.text('Run'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    expect(plannerCalls, 1);
    expect(plannerScreens.single, isNull);
    await tester.scrollUntilVisible(
      find.textContaining('never-attach list, so no screen was attached'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.textContaining('never-attach list, so no screen was attached'),
      findsWidgets,
    );

    // Turn 2: allowed app -> text-only check, then screen plan,
    // coordinates scaled 1280x720 frame -> 2560x1440 display.
    await tester.scrollUntilVisible(
      find.text('Attach screen'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Attach screen'));
    await tester.pump();
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byType(TextField).first,
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byType(TextField).first,
      'please open my browser and show the news',
    );
    await tester.ensureVisible(find.text('Run'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Run'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    expect(plannerCalls, 3);
    expect(plannerScreens[1], isNull);
    expect(plannerScreens[2], isNotNull);
    await tester.scrollUntilVisible(
      find.textContaining('Scaled coordinates'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Scaled coordinates'), findsWidgets);
    expect(find.textContaining('(1280, 720)'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous Live: interval frames change-gated, attached '
      'to next turn only, excluded turn discards, stop logs counts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = await storeWith(
      const PersistedSettings(
        provider: ollama,
        sendScreenToModel: true,
        screenConsentGiven: true,
        continuousScreenInLive: true,
        continuousIntervalSeconds: 3,
        excludedApps: ['Bank'],
      ),
    );
    // Frame seeds: kept, unchanged, changed, changed-again.
    final capture = FakeScreenCapture([7, 7, 13, 21]);
    final plannerScreens = <ScreenFrame?>[];
    Future<List<AgentAction>> planner(
      String request,
      ProviderSettings settings, {
      ScreenFrame? screen,
      List<AppNote> notes = const [],
      void Function(String note)? onNote,
    }) async {
      plannerScreens.add(screen);
      return const [
        AgentAction(kind: ActionKind.scrollDown, label: 'Scroll down'),
      ];
    }

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: store,
          voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
          screenCapture: capture,
          plannerOverride: planner,
          capabilities: PlatformCapabilities.forPlatform(AppPlatform.windows),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await reveal(tester, find.text('Start live session'));
    await tester.tap(find.text('Start live session'));
    await tester.pumpAndSettle();
    // Consent dialog explains continuous capture.
    expect(
      find.textContaining('never sent by itself without a request'),
      findsWidgets,
    );
    await tester.tap(find.text('Start live session').last);
    await tester.pump();
    await tester.pump();
    expect(capture.sessionStarts, 1);
    expect(capture.frames, 1); // immediate first frame, kept

    // One interval: unchanged frame skipped.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(capture.frames, 2);
    expect(plannerScreens, isEmpty); // never sent alone

    // Turn 1 gets the pending changed frame.
    await reveal(tester, find.byType(TextField).first);
    await tester.enterText(
      find.byType(TextField).first,
      'please look at this page and scroll',
    );
    await reveal(tester, find.text('Send turn'));
    await tester.tap(find.text('Send turn'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    // Exclusions are set, so the turn is planned text-only first
    // (open_app check), then with the pending continuous frame.
    expect(plannerScreens, hasLength(2));
    expect(plannerScreens.first, isNull);
    expect(plannerScreens.last, isNotNull);

    // Next interval captures a changed frame; an excluded turn
    // discards it instead of attaching.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    await reveal(tester, find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'open Bank');
    await reveal(tester, find.text('Send turn'));
    await tester.tap(find.text('Send turn'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    expect(plannerScreens, hasLength(2)); // instant, no planner/screen
    await reveal(
      tester,
      find.textContaining('never-attach list, so no screen was attached').first,
    );
    expect(
      find.textContaining('never-attach list, so no screen was attached'),
      findsWidgets,
    );

    // Backgrounded: interval ticks capture nothing. Foregrounded:
    // capture resumes.
    final framesBeforePause = capture.frames;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(seconds: 7));
    await tester.pump();
    expect(capture.frames, framesBeforePause);
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(capture.frames, greaterThan(framesBeforePause));

    // Stop: native session closed, counts logged.
    await reveal(tester, find.text('Stop live session'));
    await tester.tap(find.text('Stop live session'));
    await tester.pump();
    await tester.pump();
    expect(capture.sessionStops, greaterThanOrEqualTo(1));
    await reveal(tester, find.textContaining('continuous screen:').first);
    expect(find.textContaining('frame(s) kept'), findsWidgets);
    expect(find.textContaining('unchanged skipped'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
