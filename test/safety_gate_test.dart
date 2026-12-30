import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/safety_gate.dart';
import 'package:mm_freefall/models/action.dart';

void main() {
  const gate = SafetyGate();

  test('ordinary actions are allowed', () {
    for (final action in const [
      AgentAction(kind: ActionKind.scrollDown, label: 'Scroll down'),
      AgentAction(
        kind: ActionKind.click,
        label: 'Click the Search field',
        text: 'Search field',
      ),
      AgentAction(
        kind: ActionKind.typeText,
        label: 'Type "hello"',
        text: 'hello',
      ),
      AgentAction(
        kind: ActionKind.openApp,
        label: 'Open Chrome',
        app: 'Chrome',
      ),
      AgentAction(kind: ActionKind.goBack, label: 'Go back'),
    ]) {
      expect(gate.evaluate(action).isAllowed, isTrue, reason: action.label);
    }
  });

  test('send / delete / pay / submit need confirmation', () {
    for (final kind in [
      ActionKind.send,
      ActionKind.delete,
      ActionKind.pay,
      ActionKind.submit,
    ]) {
      final decision = gate.evaluate(AgentAction(kind: kind, label: kind.name));
      expect(decision.needsConfirm, isTrue, reason: kind.name);
      expect(decision.isRefused, isFalse);
    }
  });

  test('clicking a risky control needs confirmation', () {
    final decision = gate.evaluate(
      const AgentAction(
        kind: ActionKind.click,
        label: 'Click the Send button',
        text: 'the Send button',
      ),
    );
    expect(decision.needsConfirm, isTrue);
  });

  test('typing the word "send" is harmless and allowed', () {
    final decision = gate.evaluate(
      const AgentAction(
        kind: ActionKind.typeText,
        label: 'Type "please send it tomorrow"',
        text: 'please send it tomorrow',
      ),
    );
    expect(decision.isAllowed, isTrue);
  });

  test('typing a password is always refused, EN and MM', () {
    final en = gate.evaluate(
      const AgentAction(
        kind: ActionKind.typeText,
        label: 'Type "my password is hunter2"',
        text: 'my password is hunter2',
      ),
    );
    expect(en.isRefused, isTrue);
    expect(en.reason, contains('never types a password'));

    final mm = gate.evaluate(
      const AgentAction(
        kind: ActionKind.typeText,
        label: 'Type စကားဝှက်',
        text: 'စကားဝှက် 1234',
      ),
    );
    expect(mm.isRefused, isTrue);
  });
}
