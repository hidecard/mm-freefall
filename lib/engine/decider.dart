import 'dart:async';
import 'dart:convert';

import '../models/action.dart';
import 'safety_gate.dart';

/// Per-step decision wiring (v0.3.0).
///
/// Before each planned step executes in Background/Drive mode, a
/// decider classifies the step into one verdict:
///
/// - [DecisionVerdict.forMe]  proceed with the step.
/// - [DecisionVerdict.risky]  ask the user to confirm first.
/// - [DecisionVerdict.stale]  skip: the step rests on an old screen.
/// - [DecisionVerdict.done]   skip: the step already looks done.
///
/// The heuristic runs first and mirrors the existing rules (the Go
/// brain / Rust core decider wording: risky words, done wording, and
/// a 5-second stale limit for screen descriptions). Only when the
/// user turned on "Ask model to decide" (default OFF) and a real
/// provider is configured does the model get asked for a structured
/// JSON verdict; an invalid reply or a timeout falls back to the
/// heuristic and says so in the log.
///
/// A decision can never override the safety gate: a gate refusal
/// stays refused whatever the verdict, and a gate confirmation is
/// still required even when the verdict is for_me. See
/// [resolveStepOutcome].
enum DecisionVerdict { forMe, done, risky, stale }

extension DecisionVerdictWire on DecisionVerdict {
  /// Wire name used in the provider JSON (`for_me`, ...).
  String get wire => switch (this) {
    DecisionVerdict.forMe => 'for_me',
    DecisionVerdict.done => 'done',
    DecisionVerdict.risky => 'risky',
    DecisionVerdict.stale => 'stale',
  };

  static DecisionVerdict? fromWire(String value) => switch (value) {
    'for_me' => DecisionVerdict.forMe,
    'done' => DecisionVerdict.done,
    'risky' => DecisionVerdict.risky,
    'stale' => DecisionVerdict.stale,
    _ => null,
  };
}

/// Where a decision came from, for honest log lines.
enum DecisionSource { heuristic, provider, heuristicFallback }

class StepDecision {
  const StepDecision({
    required this.verdict,
    required this.reason,
    required this.source,
  });

  final DecisionVerdict verdict;
  final String reason;
  final DecisionSource source;

  String get logLine => 'Decider (${source.name}): ${verdict.wire} — $reason';
}

/// What the run loop should do with a step after gate + decider.
enum StepOutcome {
  /// Execute the step.
  proceed,

  /// Ask the user first (gate confirmation and/or risky verdict).
  confirmFirst,

  /// Skip the step (stale/done verdict); log the reason.
  skip,

  /// The safety gate refused the step. Nothing overrides this.
  refused,
}

/// Combines the safety gate with a decider verdict.
///
/// Order of authority: gate refusal > gate confirmation = risky
/// verdict > stale/done skip > proceed. A for_me verdict therefore
/// never cancels a gate confirmation, and no verdict resurrects a
/// refused step.
StepOutcome resolveStepOutcome(GateDecision gate, StepDecision decision) {
  if (gate.isRefused) return StepOutcome.refused;
  if (gate.needsConfirm || decision.verdict == DecisionVerdict.risky) {
    return StepOutcome.confirmFirst;
  }
  if (decision.verdict == DecisionVerdict.stale ||
      decision.verdict == DecisionVerdict.done) {
    return StepOutcome.skip;
  }
  return StepOutcome.proceed;
}

/// Offline heuristic decider. Mirrors the Go brain `Decide` and the
/// Rust core `decider` wording so the app judges a step the same way
/// whether it came from here or from the brain.
class HeuristicDecider {
  const HeuristicDecider();

  /// Screen descriptions older than this are stale (Go: staleAfterMs).
  static const staleAfterMs = 5000;

  static const _riskyKinds = {
    ActionKind.send,
    ActionKind.delete,
    ActionKind.pay,
    ActionKind.submit,
    ActionKind.screenshot,
  };

  // Same risky wording family as the safety gate / Go riskyWords.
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

  // "Already finished" phrasing in a step label. A step that merely
  // mentions a Done button ("Click Done") must NOT be skipped, so
  // done requires completion phrasing, not the bare word.
  static const _donePhrases = [
    'already done',
    'already sent',
    'already saved',
    'already completed',
    'already finished',
    'already submitted',
    'task complete',
    'completed successfully',
    'finished successfully',
    'ပြီးပြီ',
    'ပြီးသွားပြီ',
  ];

  static const _notDoneWords = [
    'not done',
    'not yet',
    'still loading',
    'waiting',
    'failed',
    'error',
    'မပြီးသေး',
  ];

  /// Classifies one [action]. [screenAgeMs] is how old the screen
  /// image the plan was made from is, when known; coordinate clicks
  /// based on an old screen are stale. [requestText] is accepted for
  /// parity with the provider prompt and future rules.
  StepDecision decide(
    AgentAction action, {
    String requestText = '',
    int? screenAgeMs,
  }) {
    final label = action.label.toLowerCase();
    final target = (action.text ?? '').toLowerCase();

    // Risky first: a consequential step asks, even if it also looks
    // done or stale — the user decides.
    if (_riskyKinds.contains(action.kind)) {
      return StepDecision(
        verdict: DecisionVerdict.risky,
        reason: '"${action.label}" is a ${action.kind.name} step.',
        source: DecisionSource.heuristic,
      );
    }
    if (action.kind == ActionKind.click || action.kind == ActionKind.find) {
      final haystack = '$label $target';
      for (final word in _riskyWords) {
        if (haystack.contains(word)) {
          return StepDecision(
            verdict: DecisionVerdict.risky,
            reason: 'step mentions "$word", a side-effect control.',
            source: DecisionSource.heuristic,
          );
        }
      }
    }

    final hasCoordinates = action.x != null && action.y != null;
    if (hasCoordinates && screenAgeMs != null && screenAgeMs > staleAfterMs) {
      return StepDecision(
        verdict: DecisionVerdict.stale,
        reason:
            'click coordinates come from a screen image '
            '${screenAgeMs}ms old (limit ${staleAfterMs}ms).',
        source: DecisionSource.heuristic,
      );
    }

    final notDone = _notDoneWords.any(label.contains);
    if (!notDone) {
      for (final phrase in _donePhrases) {
        if (label.contains(phrase)) {
          return StepDecision(
            verdict: DecisionVerdict.done,
            reason: 'step wording says it already finished ("$phrase").',
            source: DecisionSource.heuristic,
          );
        }
      }
    }

    return const StepDecision(
      verdict: DecisionVerdict.forMe,
      reason: 'no risky, stale or already-done signs; proceed.',
      source: DecisionSource.heuristic,
    );
  }
}

/// Asks a provider for one structured decision and returns its raw
/// reply text. Injected so tests use a fake provider; the real one
/// is `ProviderPlanner.decideRaw`.
typedef ProviderDecideFn =
    Future<String> Function(String systemPrompt, String userPrompt);

/// The decider the run loop uses: heuristic first, optional provider
/// decision when [askModel] is on and a provider is configured.
class StepDecider {
  StepDecider({
    this.askModel = false,
    this.providerConfigured = false,
    this.providerDecide,
    this.timeout = const Duration(seconds: 8),
    this.heuristic = const HeuristicDecider(),
  });

  /// Settings toggle "Ask model to decide". Default OFF.
  final bool askModel;

  /// True when a non-Demo provider with a base URL + model is set.
  final bool providerConfigured;

  final ProviderDecideFn? providerDecide;
  final Duration timeout;
  final HeuristicDecider heuristic;

  bool get usesProvider =>
      askModel && providerConfigured && providerDecide != null;

  static const systemPrompt =
      'You classify ONE planned on-screen step for an agent. Reply with '
      'ONLY a JSON object, no other text: '
      '{"verdict":"for_me|done|risky|stale","reason":"short reason"}. '
      'for_me = proceed with this step. risky = it can send, delete, '
      'pay, submit or otherwise change things outside the app, so a '
      'human must confirm first. stale = the step relies on an old '
      'screen description. done = the step already looks completed. '
      'When unsure between for_me and risky, choose risky.';

  static String userPrompt(
    AgentAction action, {
    String requestText = '',
    int? screenAgeMs,
  }) {
    final buffer = StringBuffer()
      ..writeln('User request: $requestText')
      ..writeln('Planned step: ${action.label}')
      ..writeln('Step kind: ${action.kind.name}');
    if (action.text != null) buffer.writeln('Step text: ${action.text}');
    if (action.app != null) buffer.writeln('Step app: ${action.app}');
    if (action.x != null && action.y != null) {
      buffer.writeln('Step coordinates: ${action.x}, ${action.y}');
    }
    if (screenAgeMs != null) {
      buffer.writeln('Screen image age: ${screenAgeMs}ms');
    }
    return buffer.toString().trim();
  }

  /// Strictly parses a provider reply. Anything that is not exactly
  /// a JSON object with a known `verdict` string and a `reason`
  /// string (no extra keys, no code fences, no surrounding prose)
  /// returns null, and the caller falls back to the heuristic.
  static StepDecision? parseProviderReply(String raw) {
    final text = raw.trim();
    if (!text.startsWith('{') || !text.endsWith('}')) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final keys = decoded.keys.map((k) => k.toString()).toSet();
    if (keys.length != 2 ||
        !keys.contains('verdict') ||
        !keys.contains('reason')) {
      return null;
    }
    final verdictRaw = decoded['verdict'];
    final reasonRaw = decoded['reason'];
    if (verdictRaw is! String || reasonRaw is! String) return null;
    final verdict = DecisionVerdictWire.fromWire(verdictRaw.trim());
    if (verdict == null) return null;
    final reason = reasonRaw.trim();
    return StepDecision(
      verdict: verdict,
      reason: reason.isEmpty ? 'model gave no reason.' : reason,
      source: DecisionSource.provider,
    );
  }

  /// Decides one step. [onNote] receives a log note when the provider
  /// path was attempted but fell back to the heuristic.
  Future<StepDecision> decide(
    AgentAction action, {
    String requestText = '',
    int? screenAgeMs,
    void Function(String note)? onNote,
  }) async {
    final fallback = heuristic.decide(
      action,
      requestText: requestText,
      screenAgeMs: screenAgeMs,
    );
    if (!usesProvider) return fallback;
    try {
      final raw = await providerDecide!(
        systemPrompt,
        userPrompt(action, requestText: requestText, screenAgeMs: screenAgeMs),
      ).timeout(timeout);
      final parsed = parseProviderReply(raw);
      if (parsed == null) {
        onNote?.call(
          'Model decision reply was not valid structured JSON, so the '
          'offline heuristic decided this step instead.',
        );
        return StepDecision(
          verdict: fallback.verdict,
          reason: fallback.reason,
          source: DecisionSource.heuristicFallback,
        );
      }
      // A model verdict may add caution, never remove it: if the
      // heuristic already sees risk, a model for_me does not cancel
      // the confirmation.
      if (fallback.verdict == DecisionVerdict.risky &&
          parsed.verdict == DecisionVerdict.forMe) {
        onNote?.call(
          'Model said for_me but the heuristic sees a risky step, so '
          'confirmation is still required.',
        );
        return StepDecision(
          verdict: DecisionVerdict.risky,
          reason: fallback.reason,
          source: DecisionSource.heuristicFallback,
        );
      }
      return parsed;
    } on TimeoutException {
      onNote?.call(
        'Model decision timed out after ${timeout.inSeconds}s, so the '
        'offline heuristic decided this step instead.',
      );
      return StepDecision(
        verdict: fallback.verdict,
        reason: fallback.reason,
        source: DecisionSource.heuristicFallback,
      );
    } catch (e) {
      onNote?.call(
        'Model decision failed ($e), so the offline heuristic decided '
        'this step instead.',
      );
      return StepDecision(
        verdict: fallback.verdict,
        reason: fallback.reason,
        source: DecisionSource.heuristicFallback,
      );
    }
  }
}
