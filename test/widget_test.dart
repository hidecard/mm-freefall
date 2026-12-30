import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/app.dart';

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
      find.textContaining('Demo plan'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('Demo plan'), findsWidgets);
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

    await tester.tap(find.text('Drive'));
    await tester.pumpAndSettle();
    expect(find.textContaining('please confirm'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.textContaining('please confirm'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
