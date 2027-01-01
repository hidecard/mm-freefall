import 'dart:convert';

import '../models/action.dart';
import 'demo_planner.dart';
import 'instant_commands.dart';
import 'safety_gate.dart';

/// Routines (v1.1.0): a named, saved list of command lines the user
/// can run again with one tap.
///
/// Each line is an instant command (English or Burmese) or a Demo
/// planner request — routines never call a provider and never send a
/// screen, whatever provider is configured. Running a routine feeds
/// the expanded plan through exactly the same path as a typed
/// request: the current mode rules (Dry-run/Guide plan only,
/// Background/Drive execute after consent), the safety gate on
/// *every* expanded step, the per-step decider in executing modes,
/// and Stop/pause. Saving a routine therefore never pre-approves
/// anything: a send/delete/pay/submit/screenshot step still asks
/// for confirmation on every run, and a step that mentions typing
/// a password is rejected at save/import time so it is never even
/// persisted (the gate would refuse it at run time too).
///
/// Routines live in OS secure storage with the rest of the settings
/// (see SettingsStore). Import/export is plain text the user can
/// copy, share and paste back:
///
///     # Mm Freefall routines v1
///     name: Morning / မနက်
///     - open Chrome
///     - အောက်ဆင်း
///     ---
///     name: Reading
///     - scroll down
class Routine {
  const Routine({required this.name, required this.steps});

  /// User-chosen name, English and/or Burmese.
  final String name;

  /// Command lines, in run order. One instant/Demo request per line.
  final List<String> steps;

  Routine copyWith({String? name, List<String>? steps}) =>
      Routine(name: name ?? this.name, steps: steps ?? this.steps);

  Map<String, Object?> toJson() => {'name': name, 'steps': steps};

  @override
  bool operator ==(Object other) =>
      other is Routine &&
      other.name == name &&
      other.steps.length == steps.length &&
      List.generate(
        steps.length,
        (i) => steps[i] == other.steps[i],
      ).every((same) => same);

  @override
  int get hashCode => Object.hash(name, Object.hashAll(steps));

  @override
  String toString() => 'Routine("$name", ${steps.length} steps)';
}

/// Outcome of parsing imported routine text: validated routines, or
/// plain per-line errors. Import is all-or-nothing.
class RoutineImportResult {
  const RoutineImportResult({this.routines = const [], this.errors = const []});

  final List<Routine> routines;
  final List<String> errors;

  bool get isOk => errors.isEmpty && routines.isNotEmpty;
}

class Routines {
  const Routines();

  static const maxRoutines = 20;
  static const maxStepsPerRoutine = 20;
  static const maxNameChars = 60;
  static const maxStepChars = 200;
  static const exportHeader = '# Mm Freefall routines v1';

  static const _passwordWords = ['password', 'passcode', 'စကားဝှက်'];

  /// Trims and drops blank lines; the stored form of a step list.
  static List<String> cleanSteps(Iterable<String> steps) => [
    for (final step in steps)
      if (step.trim().isNotEmpty) step.trim(),
  ];

  /// Plain validation errors for one routine (empty = valid).
  /// [existingNames] are the names already saved (normalised
  /// comparison); pass the routine's own old name in [replacingName]
  /// when editing so keeping the name is not a duplicate.
  static List<String> validate(
    String name,
    List<String> steps, {
    Iterable<String> existingNames = const [],
    String? replacingName,
  }) {
    final errors = <String>[];
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      errors.add('Give the routine a name (English or Burmese).');
    } else if (cleanName.length > maxNameChars) {
      errors.add('Name is too long (max $maxNameChars characters).');
    } else if (cleanName.contains('\n')) {
      errors.add('Name must be one line.');
    }
    final key = InstantCommands.normalize(cleanName);
    final replacingKey = replacingName == null
        ? null
        : InstantCommands.normalize(replacingName);
    if (key.isNotEmpty &&
        key != replacingKey &&
        existingNames.any((n) => InstantCommands.normalize(n) == key)) {
      errors.add('A routine named "$cleanName" already exists.');
    }
    final clean = cleanSteps(steps);
    if (clean.isEmpty) {
      errors.add(
        'Add at least one step, one command per line — for example '
        '"scroll down", "အောက်ဆင်း" or "open Chrome".',
      );
    }
    if (clean.length > maxStepsPerRoutine) {
      errors.add(
        'Too many steps (${clean.length}); the limit is '
        '$maxStepsPerRoutine per routine.',
      );
    }
    for (var i = 0; i < clean.length; i++) {
      final step = clean[i];
      if (step.length > maxStepChars) {
        errors.add('Step ${i + 1} is too long (max $maxStepChars characters).');
      }
      if (_passwordWords.any(step.toLowerCase().contains)) {
        errors.add(
          'Step ${i + 1} mentions a password. Routines may not '
          'contain passwords — Mm Freefall never types one, so this '
          'step was rejected and nothing was saved.',
        );
      }
    }
    return errors;
  }

  /// Expands a routine into the action plan the run loop executes.
  /// Instant lines expand to their instant action(s) ("again" refers
  /// to the previous expanded action, seeded by [last]); any other
  /// line expands through the offline Demo planner. A note step
  /// heads each line so the log shows which routine line produced
  /// which actions. Every returned action still goes through the
  /// safety gate in the run loop.
  static List<AgentAction> plan(Routine routine, {AgentAction? last}) {
    const instant = InstantCommands();
    const demo = DemoPlanner();
    final actions = <AgentAction>[
      AgentAction(
        kind: ActionKind.note,
        label:
            'Routine "${routine.name}" '
            '(${routine.steps.length} step'
            '${routine.steps.length == 1 ? '' : 's'}, instant/Demo '
            'only — no provider, no screen sent).',
      ),
    ];
    var previous = last;
    for (var i = 0; i < routine.steps.length; i++) {
      final line = routine.steps[i];
      actions.add(
        AgentAction(
          kind: ActionKind.note,
          label: 'Routine step ${i + 1}/${routine.steps.length}: $line',
        ),
      );
      final expanded = instant.parse(line, last: previous) ?? demo.plan(line);
      for (final action in expanded) {
        // The Demo planner's own header note would repeat per line;
        // the routine-step note above already labels the line.
        if (action.kind == ActionKind.note &&
            action.label.startsWith('Demo plan (offline')) {
          continue;
        }
        actions.add(action);
        if (action.kind != ActionKind.note) previous = action;
      }
    }
    return actions;
  }

  /// Whether any expanded step would need the safety-gate
  /// confirmation dialog (send/delete/pay/submit/screenshot, or a
  /// click on a risky control). Used to keep the app in front when
  /// a confirmation must be reachable (auto-minimize, v1.1.0).
  static bool planNeedsConfirmation(List<AgentAction> plan) {
    const gate = SafetyGate();
    return plan.any((action) => gate.evaluate(action).needsConfirm);
  }

  // ------------------------------------------------------- persistence

  /// Secure-storage form: one JSON list. Re-validated on decode, so
  /// tampered stored text cannot smuggle in a password step or an
  /// over-limit routine.
  static String encodeList(List<Routine> routines) =>
      jsonEncode([for (final routine in routines) routine.toJson()]);

  static List<Routine> decodeList(String? text) {
    if (text == null || text.trim().isEmpty) return const [];
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      return const [];
    }
    if (decoded is! List) return const [];
    final routines = <Routine>[];
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final name = entry['name'];
      final rawSteps = entry['steps'];
      if (name is! String || rawSteps is! List) continue;
      final steps = cleanSteps([
        for (final step in rawSteps)
          if (step is String) step,
      ]);
      if (validate(
        name,
        steps,
        existingNames: routines.map((r) => r.name),
      ).isNotEmpty) {
        continue;
      }
      routines.add(Routine(name: name.trim(), steps: steps));
      if (routines.length >= maxRoutines) break;
    }
    return routines;
  }

  // ----------------------------------------------------- import/export

  /// Plain-text export of [routines] (see the format at the top).
  static String exportText(List<Routine> routines) {
    final buffer = StringBuffer(exportHeader);
    for (var i = 0; i < routines.length; i++) {
      if (i > 0) buffer.write('\n---');
      buffer
        ..write('\nname: ${routines[i].name}')
        ..write('\n${routines[i].steps.map((s) => '- $s').join('\n')}');
    }
    return buffer.toString();
  }

  /// Parses exported text back. Tolerant about the header/comment
  /// lines, the `- ` step prefix and blank lines; strict about the
  /// same validation as saving (limits, duplicates within the
  /// import, no password steps). All-or-nothing.
  static RoutineImportResult importText(String text) {
    final routines = <Routine>[];
    final errors = <String>[];
    String? name;
    var steps = <String>[];
    var nameLine = 0;

    void finish() {
      final currentName = name;
      if (currentName == null && steps.isEmpty) return;
      if (currentName == null) {
        errors.add(
          'Steps without a "name: ..." line before them. Start each '
          'routine with "name: My routine".',
        );
      } else {
        final problems = validate(
          currentName,
          steps,
          existingNames: routines.map((r) => r.name),
        );
        if (problems.isEmpty) {
          routines.add(
            Routine(name: currentName.trim(), steps: cleanSteps(steps)),
          );
        } else {
          errors.addAll(problems.map((p) => 'Line $nameLine: $p'));
        }
      }
      name = null;
      steps = <String>[];
    }

    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line == '---') {
        finish();
        continue;
      }
      final lower = line.toLowerCase();
      if (lower.startsWith('name:') || lower.startsWith('routine:')) {
        finish();
        name = line.substring(line.indexOf(':') + 1).trim();
        nameLine = i + 1;
        continue;
      }
      // A step line, with or without the "- " / "* " prefix.
      steps.add(
        (line.startsWith('- ') || line.startsWith('* '))
            ? line.substring(2).trim()
            : line,
      );
    }
    finish();

    if (routines.length > maxRoutines) {
      errors.add(
        'Import has ${routines.length} routines; the limit is '
        '$maxRoutines saved routines.',
      );
    }
    if (errors.isEmpty && routines.isEmpty) {
      errors.add(
        'No routine found. Paste text like:\n'
        'name: Morning\n- open Chrome\n- scroll down',
      );
    }
    if (errors.isNotEmpty) return RoutineImportResult(errors: errors);
    return RoutineImportResult(routines: routines);
  }
}
