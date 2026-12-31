import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/decider.dart';
import 'package:mm_freefall/engine/safety_gate.dart';
import 'package:mm_freefall/models/action.dart';

AgentAction action(
  ActionKind kind,
  String label, {
  String? text,
  double? x,
  double? y,
}) => AgentAction(kind: kind, label: label, text: text, x: x, y: y);

void main() {
  const heuristic = HeuristicDecider();
  const gate = SafetyGate();

  group('HeuristicDecider mirrors existing rules', () {
    test('plain step proceeds (for_me)', () {
      final d = heuristic.decide(action(ActionKind.scrollDown, 'Scroll down'));
      expect(d.verdict, DecisionVerdict.forMe);
      expect(d.source, DecisionSource.heuristic);
    });

    test('risky kinds are risky', () {
      for (final kind in [
        ActionKind.send,
        ActionKind.delete,
        ActionKind.pay,
        ActionKind.submit,
      ]) {
        expect(
          heuristic.decide(action(kind, kind.name)).verdict,
          DecisionVerdict.risky,
        );
      }
    });

    test('click on a risky control is risky, typing the word is not', () {
      expect(
        heuristic
            .decide(action(ActionKind.click, 'Click Send', text: 'Send button'))
            .verdict,
        DecisionVerdict.risky,
      );
      expect(
        heuristic
            .decide(action(ActionKind.typeText, 'Type "send"', text: 'send'))
            .verdict,
        DecisionVerdict.forMe,
      );
    });

    test('coordinate click from an old screen is stale', () {
      final click = action(ActionKind.click, 'Click at (10, 20)', x: 10, y: 20);
      expect(
        heuristic.decide(click, screenAgeMs: 6000).verdict,
        DecisionVerdict.stale,
      );
      expect(
        heuristic.decide(click, screenAgeMs: 1000).verdict,
        DecisionVerdict.forMe,
      );
      // No screen age known: not stale on a guess.
      expect(heuristic.decide(click).verdict, DecisionVerdict.forMe);
      // Non-coordinate steps do not go stale from screen age.
      expect(
        heuristic
            .decide(
              action(ActionKind.scrollDown, 'Scroll down'),
              screenAgeMs: 99999,
            )
            .verdict,
        DecisionVerdict.forMe,
      );
    });

    test('already-done wording is done; a Done button is not', () {
      expect(
        heuristic
            .decide(action(ActionKind.note, 'Message already sent'))
            .verdict,
        DecisionVerdict.done,
      );
      expect(
        heuristic
            .decide(action(ActionKind.click, 'Click Done', text: 'Done'))
            .verdict,
        DecisionVerdict.forMe,
      );
      expect(
        heuristic
            .decide(action(ActionKind.note, 'Not done yet, still loading'))
            .verdict,
        DecisionVerdict.forMe,
      );
    });

    test('risky beats done/stale (user decides)', () {
      expect(
        heuristic.decide(action(ActionKind.send, 'Send, already sent')).verdict,
        DecisionVerdict.risky,
      );
    });
  });

  group('resolveStepOutcome: gate authority', () {
    StepDecision verdict(DecisionVerdict v) =>
        StepDecision(verdict: v, reason: 'r', source: DecisionSource.provider);

    test('gate refusal wins over every verdict, even for_me', () {
      final refused = gate.evaluate(
        action(ActionKind.typeText, 'Type password', text: 'password'),
      );
      expect(refused.isRefused, isTrue);
      for (final v in DecisionVerdict.values) {
        expect(resolveStepOutcome(refused, verdict(v)), StepOutcome.refused);
      }
    });

    test('for_me never cancels a gate confirmation', () {
      final confirm = gate.evaluate(action(ActionKind.send, 'Send'));
      expect(
        resolveStepOutcome(confirm, verdict(DecisionVerdict.forMe)),
        StepOutcome.confirmFirst,
      );
    });

    test('risky verdict confirms; stale/done skip; for_me proceeds', () {
      final allowed = gate.evaluate(
        action(ActionKind.scrollDown, 'Scroll down'),
      );
      expect(
        resolveStepOutcome(allowed, verdict(DecisionVerdict.risky)),
        StepOutcome.confirmFirst,
      );
      expect(
        resolveStepOutcome(allowed, verdict(DecisionVerdict.stale)),
        StepOutcome.skip,
      );
      expect(
        resolveStepOutcome(allowed, verdict(DecisionVerdict.done)),
        StepOutcome.skip,
      );
      expect(
        resolveStepOutcome(allowed, verdict(DecisionVerdict.forMe)),
        StepOutcome.proceed,
      );
    });
  });

  group('strict provider JSON parsing', () {
    test('accepts exactly {verdict, reason}', () {
      final d = StepDecider.parseProviderReply(
        '{"verdict":"risky","reason":"sends a message"}',
      );
      expect(d!.verdict, DecisionVerdict.risky);
      expect(d.reason, 'sends a message');
      expect(d.source, DecisionSource.provider);
      expect(
        StepDecider.parseProviderReply(
          ' {"verdict":"for_me","reason":""} ',
        )!.verdict,
        DecisionVerdict.forMe,
      );
    });

    test('rejects prose, fences, extra keys, bad verdicts, wrong types', () {
      for (final raw in [
        'risky because it sends',
        '```json\n{"verdict":"risky","reason":"x"}\n```',
        '{"verdict":"risky","reason":"x","confidence":0.9}',
        '{"verdict":"maybe","reason":"x"}',
        '{"verdict":"risky"}',
        '{"verdict":1,"reason":"x"}',
        '{"verdict":"risky","reason":2}',
        '[{"verdict":"risky","reason":"x"}]',
        '',
      ]) {
        expect(
          StepDecider.parseProviderReply(raw),
          isNull,
          reason: 'should reject: $raw',
        );
      }
    });
  });

  group('StepDecider with fake provider', () {
    final scroll = action(ActionKind.scrollDown, 'Scroll down');

    test('toggle OFF (default): provider never asked', () async {
      var asked = false;
      final decider = StepDecider(
        providerConfigured: true,
        providerDecide: (s, u) async {
          asked = true;
          return '{"verdict":"done","reason":"x"}';
        },
      );
      final d = await decider.decide(scroll);
      expect(asked, isFalse);
      expect(d.verdict, DecisionVerdict.forMe);
      expect(d.source, DecisionSource.heuristic);
    });

    test('toggle ON but no provider configured: heuristic only', () async {
      final decider = StepDecider(
        askModel: true,
        providerDecide: (s, u) async => '{"verdict":"done","reason":"x"}',
      );
      final d = await decider.decide(scroll);
      expect(d.source, DecisionSource.heuristic);
    });

    test('valid provider verdict is used', () async {
      final decider = StepDecider(
        askModel: true,
        providerConfigured: true,
        providerDecide: (s, u) async {
          expect(s, contains('JSON'));
          expect(u, contains('Scroll down'));
          return '{"verdict":"stale","reason":"screen moved"}';
        },
      );
      final d = await decider.decide(scroll, requestText: 'scroll');
      expect(d.verdict, DecisionVerdict.stale);
      expect(d.source, DecisionSource.provider);
    });

    test('invalid reply falls back to heuristic with a log note', () async {
      final notes = <String>[];
      final decider = StepDecider(
        askModel: true,
        providerConfigured: true,
        providerDecide: (s, u) async => 'I think it is fine!',
      );
      final d = await decider.decide(scroll, onNote: notes.add);
      expect(d.verdict, DecisionVerdict.forMe);
      expect(d.source, DecisionSource.heuristicFallback);
      expect(notes.single, contains('not valid structured JSON'));
    });

    test('timeout falls back to heuristic with a log note', () async {
      final notes = <String>[];
      final decider = StepDecider(
        askModel: true,
        providerConfigured: true,
        timeout: const Duration(milliseconds: 20),
        providerDecide: (s, u) =>
            Future.delayed(const Duration(milliseconds: 200), () => '{}'),
      );
      final d = await decider.decide(scroll, onNote: notes.add);
      expect(d.source, DecisionSource.heuristicFallback);
      expect(notes.single, contains('timed out'));
    });

    test('provider error falls back to heuristic', () async {
      final notes = <String>[];
      final decider = StepDecider(
        askModel: true,
        providerConfigured: true,
        providerDecide: (s, u) async => throw Exception('boom'),
      );
      final d = await decider.decide(scroll, onNote: notes.add);
      expect(d.source, DecisionSource.heuristicFallback);
      expect(notes.single, contains('heuristic decided'));
    });

    test('model for_me cannot cancel heuristic risk', () async {
      final notes = <String>[];
      final decider = StepDecider(
        askModel: true,
        providerConfigured: true,
        providerDecide: (s, u) async =>
            '{"verdict":"for_me","reason":"looks safe"}',
      );
      final d = await decider.decide(
        action(ActionKind.send, 'Send'),
        onNote: notes.add,
      );
      expect(d.verdict, DecisionVerdict.risky);
      expect(notes.single, contains('confirmation is still required'));
    });
  });
}
