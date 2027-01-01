import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/app.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/engine/voice_input.dart';
import 'package:mm_freefall/models/action.dart';
import 'package:mm_freefall/models/strings.dart';
import 'package:mm_freefall/screens/home_screen.dart';
import 'package:mm_freefall/engine/app_notes.dart';
import 'package:mm_freefall/screens/settings_screen.dart';
import 'package:mm_freefall/widgets/companion_overlay.dart';

void main() {
  testWidgets('home shows modes, Talk and onboarding at phone width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MmFreefallApp());
    await tester.pump();

    expect(find.text('Mm Freefall'), findsWidgets);
    expect(find.text('Dry-run'), findsWidgets);
    expect(find.text('Guide'), findsOneWidget);
    expect(find.text('Background'), findsOneWidget);
    expect(find.text('Drive'), findsOneWidget);
    expect(find.textContaining('Talk'), findsWidgets);
    expect(find.textContaining('See it work'), findsOneWidget);
    // First-open (v0.9.1): Demo preselected, no API key needed.
    expect(
      find.textContaining('Demo (offline) is already selected'),
      findsOneWidget,
    );
    expect(find.textContaining('no API key'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('See it work runs a dry-run demo plan into the log', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MmFreefallApp());
    await tester.pump();

    await tester.ensureVisible(find.textContaining('See it work'));
    await tester.pump();
    await tester.tap(find.textContaining('See it work'));
    // Demo plan has several steps with 300ms pacing in dry-run.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    // The step log is below the fold at phone width; scroll to it.
    await tester.scrollUntilVisible(
      find.textContaining('Demo plan (offline').first,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('Demo plan (offline'), findsWidgets);
    expect(find.textContaining('planned'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Drive asks for consent before it can be selected', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MmFreefallApp());
    await tester.pump();

    await tester.ensureVisible(find.text('Drive'));
    await tester.pump();
    await tester.tap(find.text('Drive'));
    await tester.pumpAndSettle();
    expect(find.textContaining('please confirm'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.textContaining('please confirm'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home shows Attach screen and shortcut hint, no overflow '
      'at desktop width', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: MemorySettingsStore(),
          voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Attach screen'), findsOneWidget);
    expect(find.textContaining('Ctrl+Space'), findsOneWidget);
    expect(find.textContaining('Send screen to model: OFF'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Talk on an unsupported platform explains and typing stays', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: MemorySettingsStore(),
          voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
        ),
      ),
    );
    await tester.pump();

    await tester.ensureVisible(find.text('Talk · Push to talk'));
    await tester.pump();
    await tester.tap(find.text('Talk · Push to talk'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('type'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings: send-screen defaults OFF, clear key present', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          initial: const ProviderSettings(
            kind: ProviderKind.openAiCompatible,
            apiKey: 'sk-test-not-real',
          ),
          strings: const AppStrings(burmese: false),
          store: MemorySettingsStore(),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('secure storage'), findsWidgets);

    await tester.scrollUntilVisible(
      find.text('Clear saved key'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('Clear saved key'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Send screen to model'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    // Send-screen defaults OFF; continuous/private (v0.6.0) too.
    final sendToggle = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Send screen to model'),
    );
    expect(sendToggle.value, isFalse);
    await tester.scrollUntilVisible(
      find.text('Continuous screen in Live'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Continuous screen in Live'),
          )
          .value,
      isFalse,
    );
    await tester.scrollUntilVisible(
      find.text('Ask model to decide'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('Ask model to decide'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings: per-app notes add/edit/delete list', (tester) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          initial: const ProviderSettings(kind: ProviderKind.openAiCompatible),
          strings: const AppStrings(burmese: false),
          initialAppNotes: const [
            AppNote(app: 'Chrome', note: 'Search box is at the top.'),
          ],
          store: MemorySettingsStore(),
        ),
      ),
    );
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('Per-app notes'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('Chrome'), findsOneWidget);
    expect(find.textContaining('never disable'), findsWidgets);

    // Add a note.
    await tester.ensureVisible(find.text('Add note'));
    await tester.tap(find.text('Add note'));
    await tester.pumpAndSettle();
    final dialogFields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dialogFields.first, 'Telegram');
    await tester.enterText(dialogFields.last, 'Work chats are pinned.');
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Save'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Work chats are pinned.'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('Telegram'), findsOneWidget);
    expect(find.text('Work chats are pinned.'), findsOneWidget);

    // Delete it again.
    await tester.tap(find.byTooltip('Delete note').last);
    await tester.pump();
    expect(find.text('Telegram'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('companion overlay: dot flies to target, Guide ring shows', (
    tester,
  ) async {
    const click = AgentAction(
      kind: ActionKind.click,
      label: 'Click at (800, 100)',
      x: 800,
      y: 100,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CompanionOverlay(
            action: click,
            mode: AgentMode.guide,
            referenceWidth: 1000,
            referenceHeight: 1000,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('companion-dot')), findsOneWidget);
    expect(find.byKey(const ValueKey('companion-target-ring')), findsOneWidget);
    // Scaled target: 800/1000 across, 100/1000 down the preview.
    final fraction = CompanionOverlay.targetFraction(
      click,
      referenceWidth: 1000,
      referenceHeight: 1000,
    );
    expect(fraction.dx, closeTo(0.8, 0.001));
    expect(fraction.dy, closeTo(0.1, 0.001));
    // Normalised coordinates pass through; out-of-range clamps.
    expect(
      CompanionOverlay.targetFraction(
        const AgentAction(kind: ActionKind.click, label: 'c', x: 0.25, y: 0.75),
      ),
      const Offset(0.25, 0.75),
    );
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isNull);
  });

  testWidgets('live card: Demo live starts offline, typed turn runs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: MemorySettingsStore(),
          voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
        ),
      ),
    );
    await tester.pump();

    await tester.scrollUntilVisible(
      find.text('Start live session'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('not a realtime streaming API'), findsOneWidget);
    // Clearly labelled Demo offline, no refusal.
    expect(find.textContaining('Demo live session (offline)'), findsWidgets);
    expect(find.textContaining('cannot run a live session'), findsNothing);
    await tester.tap(find.text('Start live session'));
    await tester.pumpAndSettle();
    expect(find.textContaining('no API key'), findsWidgets);
    await tester.tap(find.text('Start live session').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Stop live session'), findsOneWidget);
    expect(find.text('Send turn'), findsOneWidget);

    // Typed instant-command turn runs inside the Demo session.
    await tester.ensureVisible(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'scroll down');
    await tester.ensureVisible(find.text('Send turn'));
    await tester.tap(find.text('Send turn'));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    await tester.scrollUntilVisible(
      find.textContaining('Turn 1').first,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('Turn 1'), findsWidgets);
    expect(find.textContaining('scroll down'), findsWidgets);

    await tester.ensureVisible(find.text('Stop live session'));
    await tester.pump();
    await tester.tap(find.text('Stop live session'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.scrollUntilVisible(
      find.text('Start live session'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.text('Start live session'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Demo live: voice turn, error 5 falls back to typed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final voice = _FakeVoice();
    addTearDown(voice.controller.close);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(store: MemorySettingsStore(), voice: voice),
      ),
    );
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Start live session'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(find.text('Start live session'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start live session').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(voice.starts, greaterThanOrEqualTo(1));
    // Typed alternative is offered while listening.
    expect(find.text('Send turn'), findsOneWidget);

    // Voice turn: final transcript runs as turn 1.
    voice.controller.add(
      const VoiceEvent(VoiceEventType.finalResult, text: 'scroll down'),
    );
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    expect(voice.starts, greaterThanOrEqualTo(2));

    // Android error 5 on the next listen: session stays open,
    // plain cause shown, turn falls back to typing.
    voice.controller.add(
      const VoiceEvent(
        VoiceEventType.error,
        code: 'CLIENT_ERROR',
        message: 'Voice input stopped with an error (5).',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Stop live session'), findsOneWidget);
    expect(find.textContaining('microphone permission'), findsWidgets);
    expect(find.text('Send turn'), findsOneWidget);

    await tester.ensureVisible(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'zoom in');
    await tester.ensureVisible(find.text('Send turn'));
    await tester.tap(find.text('Send turn'));
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    await tester.scrollUntilVisible(
      find.textContaining('Turn 2').first,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('Turn 2'), findsWidgets);

    await tester.ensureVisible(find.text('Stop live session'));
    await tester.tap(find.text('Stop live session'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });

  testWidgets('bench card appears after a dry-run, with copy and replay', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: MemorySettingsStore(),
          voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
        ),
      ),
    );
    await tester.pump();

    await tester.ensureVisible(find.text('scroll down').first);
    await tester.pump();
    await tester.tap(find.text('scroll down').first);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    // Bench card is below the companion in the right pane list.
    await tester.drag(find.text('Companion preview'), const Offset(0, -700));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Last run bench'), findsOneWidget);
    expect(find.text('Copy bench'), findsOneWidget);
    expect(find.text('Replay last request'), findsOneWidget);
    expect(find.text('Plan'), findsOneWidget);
    expect(find.text('Decide'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Esc pauses a run with Resume/Stop bar, Resume continues', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: MemorySettingsStore(),
          voice: VoiceInput(nativeSupported: false, viaBrainWhisper: false),
        ),
      ),
    );
    await tester.pump();

    // Demo dry-run has several steps with 300ms pacing. (ensureVisible:
    // the Linux platform-limit note pushes this below the fold on a
    // Linux test host.)
    await tester.ensureVisible(find.textContaining('See it work'));
    await tester.pump();
    await tester.tap(find.textContaining('See it work'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.textContaining('Paused'), findsWidgets);
    expect(find.text('Resume'), findsOneWidget);

    await tester.tap(find.text('Resume'));
    await tester.pump();
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 350));
    }
    expect(find.text('Resume'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

/// Native-voice fake: scripted events, no platform channel.
class _FakeVoice extends VoiceInput {
  _FakeVoice() : super(nativeSupported: true, viaBrainWhisper: false);

  final controller = StreamController<VoiceEvent>.broadcast();
  int starts = 0;
  int cancels = 0;

  @override
  Stream<VoiceEvent> get events => controller.stream;

  @override
  Future<VoiceStartResult> start(String locale) async {
    starts++;
    controller.add(const VoiceEvent(VoiceEventType.started));
    return const VoiceStartResult(ok: true);
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> cancel() async {
    cancels++;
    controller.add(const VoiceEvent(VoiceEventType.stopped));
  }
}
