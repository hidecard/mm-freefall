/// Replay + bench timings (v0.3.0).
///
/// Each run records, per step, how long planning, deciding and
/// executing took. Only the last run is kept, in memory — nothing is
/// written to disk. The bench card shows the table and can copy a
/// plain-text export to the clipboard; "Replay" re-runs the same
/// request through the normal consent/gate path.
///
/// Planning happens once per run, so the plan time is attributed to
/// the first step's row (and labelled as such in the export) rather
/// than repeated on every row.
class StepTiming {
  const StepTiming({
    required this.label,
    required this.planMs,
    required this.decideMs,
    required this.executeMs,
  });

  final String label;
  final int planMs;
  final int decideMs;
  final int executeMs;

  int get totalMs => planMs + decideMs + executeMs;
}

/// Timings for one finished run (the last run only).
class RunBench {
  const RunBench({
    required this.request,
    required this.modeLabel,
    required this.planMs,
    required this.steps,
  });

  final String request;
  final String modeLabel;

  /// Whole-plan time (attributed to the first step row).
  final int planMs;
  final List<StepTiming> steps;

  int get totalMs => steps.fold(0, (sum, s) => sum + s.totalMs);

  /// Plain-text export for the clipboard.
  String exportText() {
    final buffer = StringBuffer()
      ..writeln('Mm Freefall bench — last run')
      ..writeln('Request: $request')
      ..writeln('Mode: $modeLabel')
      ..writeln(
        'Plan time (${planMs}ms) is shown on the first step row; '
        'planning happens once per run.',
      )
      ..writeln('Step | Plan ms | Decide ms | Execute ms | Total ms');
    for (var i = 0; i < steps.length; i++) {
      final s = steps[i];
      buffer.writeln(
        '${i + 1}. ${s.label} | ${s.planMs} | ${s.decideMs} | '
        '${s.executeMs} | ${s.totalMs}',
      );
    }
    buffer.writeln('Total | | | | $totalMs');
    return buffer.toString().trimRight();
  }
}

/// Millisecond clock, injectable so tests can use a fake clock.
/// The real clock is a [Stopwatch] started at construction.
class BenchClock {
  BenchClock({int Function()? nowMs})
    : _nowMs = nowMs ?? _stopwatchNow(Stopwatch()..start());

  final int Function() _nowMs;

  static int Function() _stopwatchNow(Stopwatch watch) =>
      () => watch.elapsedMilliseconds;

  int nowMs() => _nowMs();

  /// Runs [body] and returns its result with the elapsed milliseconds.
  Future<(T, int)> measure<T>(Future<T> Function() body) async {
    final start = nowMs();
    final result = await body();
    return (result, nowMs() - start);
  }
}

/// Accumulates one run's timings, then hands over a [RunBench].
class BenchRecorder {
  BenchRecorder({BenchClock? clock}) : clock = clock ?? BenchClock();

  final BenchClock clock;

  String _request = '';
  String _modeLabel = '';
  int _planMs = 0;
  final List<StepTiming> _steps = [];

  void startRun({required String request, required String modeLabel}) {
    _request = request;
    _modeLabel = modeLabel;
    _planMs = 0;
    _steps.clear();
  }

  void recordPlan(int planMs) => _planMs = planMs;

  void recordStep({
    required String label,
    required int decideMs,
    required int executeMs,
  }) {
    _steps.add(
      StepTiming(
        label: label,
        // Plan time rides on the first row only.
        planMs: _steps.isEmpty ? _planMs : 0,
        decideMs: decideMs,
        executeMs: executeMs,
      ),
    );
  }

  RunBench finish() => RunBench(
    request: _request,
    modeLabel: _modeLabel,
    planMs: _planMs,
    steps: List.unmodifiable(_steps),
  );
}
