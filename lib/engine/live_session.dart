import '../models/action.dart';

/// Turn-based live session state (v0.3.0).
///
/// A live session is opt-in and turn-based — listen (or type) → plan
/// → act per mode rules → log the result → listen again. It is NOT a
/// realtime streaming API, and the UI labels it that way. Demo runs
/// a live session fully offline (v0.9.1): instant commands first,
/// then the scripted Demo planner, typed or voice turns, and an
/// attached screen is preview-only, never sent. On platforms
/// without voice (Linux, iOS) live turns are typed. On Windows a
/// live turn records, then local whisper transcribes it (v0.7.0).
enum LivePhase { idle, listening, waitingTyped, planning, acting, paused }

/// One finished live turn, for the session log.
class LiveTurnLog {
  const LiveTurnLog({
    required this.turn,
    required this.request,
    required this.elapsedMs,
    required this.outcome,
  });

  final int turn;
  final String request;
  final int elapsedMs;
  final String outcome;

  String get line => 'Turn $turn (${elapsedMs}ms): "$request" — $outcome';
}

class LiveSession {
  bool active = false;
  LivePhase phase = LivePhase.idle;
  int turn = 0;
  final List<LiveTurnLog> log = [];

  /// Every provider can hold a live session, Demo included: Demo
  /// turns are planned offline on this device (v0.9.1).
  static bool canStart(ProviderKind kind) => true;

  /// True when this session must stay fully offline (Demo).
  static bool isOfflineDemo(ProviderKind kind) => kind == ProviderKind.demo;

  void start() {
    active = true;
    phase = LivePhase.idle;
    turn = 0;
    log.clear();
  }

  void stop() {
    active = false;
    phase = LivePhase.idle;
  }

  int beginTurn() => ++turn;

  void recordTurn({
    required String request,
    required int elapsedMs,
    required String outcome,
  }) {
    log.add(
      LiveTurnLog(
        turn: turn,
        request: request,
        elapsedMs: elapsedMs,
        outcome: outcome,
      ),
    );
  }

  /// Words that end a live session when spoken/typed as a turn.
  static bool isStopPhrase(String text) {
    final lower = text.trim().toLowerCase();
    return lower == 'stop' ||
        lower == 'stop live' ||
        lower == 'end session' ||
        lower == 'ရပ်ပါ' ||
        lower == 'ရပ်လိုက်ပါ';
  }
}

/// What an Esc press should do right now.
enum EscAction {
  /// Nothing is running; Esc keeps its old meaning (stop listening).
  none,

  /// First Esc during a run/session: pause.
  pause,

  /// Second Esc within the window: stop fully.
  stop,
}

/// Esc-twice tracker (v0.3.0): first Esc pauses a run/session, a
/// second Esc within [window] stops it fully. Time is injected so
/// the 800ms window is unit-testable without real delays. This is
/// in-app only — there is no global OS hotkey or tray icon.
class EscTwiceTracker {
  EscTwiceTracker({this.window = const Duration(milliseconds: 800)});

  final Duration window;
  int? _lastPauseEscMs;

  /// Registers an Esc press at [nowMs] while [busy] (a run or live
  /// session is active). [alreadyPaused] distinguishes "pause now"
  /// from "still paused, waiting for a possible second Esc".
  EscAction registerEsc({
    required int nowMs,
    required bool busy,
    required bool alreadyPaused,
  }) {
    if (!busy) {
      _lastPauseEscMs = null;
      return EscAction.none;
    }
    final last = _lastPauseEscMs;
    if (alreadyPaused &&
        last != null &&
        nowMs - last <= window.inMilliseconds) {
      _lastPauseEscMs = null;
      return EscAction.stop;
    }
    _lastPauseEscMs = nowMs;
    return EscAction.pause;
  }

  void reset() => _lastPauseEscMs = null;
}
