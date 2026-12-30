import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/demo_planner.dart';
import 'package:mm_freefall/models/action.dart';

void main() {
  const planner = DemoPlanner();

  test('search request becomes a labelled demo step plan', () {
    final plan = planner.plan('open Chrome and search for weather in Yangon');
    expect(plan.first.kind, ActionKind.note);
    expect(plan.first.label, contains('Demo'));
    final kinds = plan.map((a) => a.kind).toList();
    expect(kinds, contains(ActionKind.openApp));
    expect(kinds, contains(ActionKind.find));
    expect(kinds, contains(ActionKind.typeText));
    expect(kinds, contains(ActionKind.pressKeys));
    final typed = plan.firstWhere((a) => a.kind == ActionKind.typeText);
    expect(typed.text, 'weather in Yangon');
    final opened = plan.firstWhere((a) => a.kind == ActionKind.openApp);
    expect(opened.app, 'Chrome');
  });

  test('quoted text is typed as-is', () {
    final plan = planner.plan('type "mingalaba" in the box');
    final typed = plan.firstWhere((a) => a.kind == ActionKind.typeText);
    expect(typed.text, 'mingalaba');
  });

  test('send request ends with an explicit send step for the gate', () {
    final plan = planner.plan('send a message saying hello friend');
    expect(plan.last.kind, ActionKind.send);
    final typed = plan.firstWhere((a) => a.kind == ActionKind.typeText);
    expect(typed.text, 'hello friend');
  });

  test('unrecognised request is honest, not fake', () {
    final plan = planner.plan('organise my whole life please');
    expect(plan.first.label, contains('Demo'));
    expect(
      plan.any((a) => a.label.contains('cannot do this for real')),
      isTrue,
    );
  });

  test('empty request still returns a labelled demo note', () {
    final plan = planner.plan('   ');
    expect(plan.first.label, contains('Demo'));
  });
}
