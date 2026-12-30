import '../models/action.dart';

/// Safety gate: decides, for every planned step, whether it may run
/// straight away, needs the user's explicit confirmation first, or is
/// refused outright. This mirrors the rules of the Rust core so the app
/// behaves the same whether a plan came from here or from the brain.
enum GateVerdict { allowed, needsConfirm, refused }

class GateDecision {
  const GateDecision(this.verdict, this.reason);
  final GateVerdict verdict;
  final String reason;

  bool get isAllowed => verdict == GateVerdict.allowed;
  bool get needsConfirm => verdict == GateVerdict.needsConfirm;
  bool get isRefused => verdict == GateVerdict.refused;
}

class SafetyGate {
  const SafetyGate();

  static const _passwordWords = ['password', 'passcode', 'စကားဝှက်'];
  static const _riskyWords = [
    'send',
    'delete',
    'pay',
    'payment',
    'purchase',
    'buy now',
    'transfer',
    'submit',
    'ပို့ပါ',
    'ဖျက်ပါ',
    'ငွေပေး',
    'တင်သွင်း',
  ];
  static const _riskyKinds = {
    ActionKind.screenshot,
    ActionKind.send,
    ActionKind.delete,
    ActionKind.pay,
    ActionKind.submit,
  };

  GateDecision evaluate(AgentAction action) {
    final haystack = '${action.label} ${action.text ?? ''} ${action.keys ?? ''}'
        .toLowerCase();

    // Passwords are always refused, in every mode. The user types their
    // own password; the agent never does, and never asks for one.
    final mentionsPassword = _passwordWords.any(haystack.contains);
    if (mentionsPassword &&
        (action.kind == ActionKind.typeText ||
            action.kind == ActionKind.pressKeys ||
            action.kind == ActionKind.note)) {
      return const GateDecision(
        GateVerdict.refused,
        'Refused: Mm Freefall never types a password. Please type it yourself.',
      );
    }
    if (action.kind == ActionKind.typeText && mentionsPassword) {
      return const GateDecision(
        GateVerdict.refused,
        'Refused: Mm Freefall never types a password. Please type it yourself.',
      );
    }

    if (_riskyKinds.contains(action.kind)) {
      return GateDecision(
        GateVerdict.needsConfirm,
        '"${action.label}" can change things outside this app, so it needs your confirmation first.',
      );
    }

    // A click/find aimed at a risky control (e.g. "Click the Send button")
    // also asks first. Typing the word "send" into a field is harmless,
    // so typeText is deliberately not checked for risky words.
    if (action.kind == ActionKind.click || action.kind == ActionKind.find) {
      final target = (action.text ?? action.label).toLowerCase();
      if (_riskyWords.any(target.contains)) {
        return GateDecision(
          GateVerdict.needsConfirm,
          '"${action.label}" looks like a send/delete/pay/submit control, so it needs your confirmation first.',
        );
      }
    }

    return const GateDecision(GateVerdict.allowed, 'Allowed.');
  }
}
