import 'dart:convert';

import '../models/action.dart';
import 'demo_planner.dart';
import 'instant_commands.dart';
import 'safety_gate.dart';

/// Routines (v1.1.0; daily reminder v1.2.0; templates v1.3.0): a named, saved list
/// of command lines the user can run again with one tap.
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
///     remind: 07:30
///     - open Chrome
///     - အောက်ဆင်း
///     ---
///     name: Reading
///     - scroll down
class Routine {
  const Routine({
    required this.name,
    required this.steps,
    this.reminderMinutes,
    this.reminderLastShownDay,
  });

  /// User-chosen name, English and/or Burmese.
  final String name;

  /// Command lines, in run order. One instant/Demo request per line.
  final List<String> steps;

  /// Daily reminder time as minutes since local midnight
  /// (v1.2.0), or null for no reminder. A reminder only ever
  /// *asks*: on Android a notification (AlarmManager, inexact)
  /// and/or an in-app due banner invite the user to tap Run.
  /// Nothing runs by itself at the scheduled time.
  final int? reminderMinutes;

  /// Local day (`yyyy-mm-dd`) the due banner was last dismissed
  /// or run from, so it shows at most once a day. Null = never.
  final String? reminderLastShownDay;

  Routine copyWith({
    String? name,
    List<String>? steps,
    int? reminderMinutes,
    bool clearReminder = false,
    String? reminderLastShownDay,
    bool clearReminderLastShownDay = false,
  }) => Routine(
    name: name ?? this.name,
    steps: steps ?? this.steps,
    reminderMinutes: clearReminder
        ? null
        : reminderMinutes ?? this.reminderMinutes,
    reminderLastShownDay: clearReminderLastShownDay
        ? null
        : reminderLastShownDay ?? this.reminderLastShownDay,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'steps': steps,
    if (reminderMinutes != null) 'reminderMinutes': reminderMinutes,
    if (reminderLastShownDay != null)
      'reminderLastShownDay': reminderLastShownDay,
  };

  @override
  bool operator ==(Object other) =>
      other is Routine &&
      other.name == name &&
      other.reminderMinutes == reminderMinutes &&
      other.reminderLastShownDay == reminderLastShownDay &&
      other.steps.length == steps.length &&
      List.generate(
        steps.length,
        (i) => steps[i] == other.steps[i],
      ).every((same) => same);

  @override
  int get hashCode => Object.hash(
    name,
    reminderMinutes,
    reminderLastShownDay,
    Object.hashAll(steps),
  );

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

/// One ready-made routine template (v1.3.0), in English and
/// Burmese. Every step in both languages is an instant command,
/// so a template routine runs fully offline and no step needs a
/// safety confirmation. Adding a template only saves it — it
/// never runs, and it carries no reminder until the user edits
/// one in.
class RoutineTemplate {
  const RoutineTemplate({
    required this.id,
    required this.nameEn,
    required this.nameMm,
    required this.descriptionEn,
    required this.descriptionMm,
    required this.stepsEn,
    required this.stepsMm,
  });

  final String id;
  final String nameEn;
  final String nameMm;
  final String descriptionEn;
  final String descriptionMm;
  final List<String> stepsEn;
  final List<String> stepsMm;

  String name({required bool burmese}) => burmese ? nameMm : nameEn;
  String description({required bool burmese}) =>
      burmese ? descriptionMm : descriptionEn;
  List<String> steps({required bool burmese}) => burmese ? stepsMm : stepsEn;

  /// The routine this template adds, in the UI language. When the
  /// name is already saved it gets a number suffix (same rule as
  /// import), so tapping a template twice never overwrites or
  /// duplicates a name.
  Routine toRoutine({
    required bool burmese,
    Iterable<String> existingNames = const [],
  }) {
    final base = name(burmese: burmese);
    var candidate = base;
    var suffix = 2;
    while (existingNames.any(
      (n) =>
          InstantCommands.normalize(n) == InstantCommands.normalize(candidate),
    )) {
      candidate = '$base ($suffix)';
      suffix++;
    }
    return Routine(
      name: candidate,
      steps: steps(burmese: burmese),
    );
  }
}

class Routines {
  const Routines();

  static const maxRoutines = 20;
  static const maxStepsPerRoutine = 20;
  static const maxNameChars = 60;
  static const maxStepChars = 200;
  static const exportHeader = '# Mm Freefall routines v1';

  /// Ready-made templates (v1.3.0), shown in the routines card.
  /// EN and MM steps are the same instant commands in each
  /// language; both forms are validated by the phase-13 tests
  /// (parse as instant, no confirmation step, no password word).
  static const templates = <RoutineTemplate>[
    RoutineTemplate(
      id: 'morning',
      nameEn: 'Morning start',
      nameMm: 'မနက် စတင်ပါ',
      descriptionEn: 'Open Chrome and scroll down',
      descriptionMm: 'Chrome ဖွင့်ပြီး အောက်ဆင်းပါ',
      stepsEn: ['open Chrome', 'scroll down'],
      stepsMm: ['Chrome ဖွင့်', 'အောက်ဆင်း'],
    ),
    RoutineTemplate(
      id: 'reading',
      nameEn: 'Reading',
      nameMm: 'ဖတ်ပါ',
      descriptionEn: 'Scroll down twice, then zoom in',
      descriptionMm: 'အောက်နှစ်ခါဆင်းပြီး ကြီးအောင်လုပ်ပါ',
      stepsEn: ['scroll down', 'scroll down', 'zoom in'],
      stepsMm: ['အောက်ဆင်း', 'အောက်ဆင်း', 'ကြီးအောင်လုပ်'],
    ),
    RoutineTemplate(
      id: 'browsing',
      nameEn: 'Browsing',
      nameMm: 'ဝက်ဘ်ကြည့်ပါ',
      descriptionEn: 'Next tab, scroll down, go back',
      descriptionMm: 'နောက် tab၊ အောက်ဆင်း၊ နောက်ပြန်',
      stepsEn: ['next tab', 'scroll down', 'go back'],
      stepsMm: ['နောက် tab', 'အောက်ဆင်း', 'နောက်ပြန်'],
    ),
    RoutineTemplate(
      id: 'study',
      nameEn: 'Study',
      nameMm: 'စာကျက်ပါ',
      descriptionEn: 'Zoom in for larger text, then scroll down',
      descriptionMm: 'စာကြီးအောင်လုပ်ပြီး အောက်ဆင်းပါ',
      stepsEn: ['zoom in', 'scroll down'],
      stepsMm: ['ကြီးအောင်လုပ်', 'အောက်ဆင်း'],
    ),
    RoutineTemplate(
      id: 'reset',
      nameEn: 'Back home',
      nameMm: 'ပင်မသို့ ပြန်ပါ',
      descriptionEn: 'Go back, then go home',
      descriptionMm: 'နောက်ပြန်ပြီး ပင်မစာမျက်နှာသို့ သွားပါ',
      stepsEn: ['go back', 'go home'],
      stepsMm: ['နောက်ပြန်', 'ပင်မစာမျက်နှာ'],
    ),
    RoutineTemplate(
      id: 'top',
      nameEn: 'Back to top',
      nameMm: 'အပေါ်သို့ ပြန်ပါ',
      descriptionEn: 'Scroll up twice and zoom out',
      descriptionMm: 'အပေါ်နှစ်ခါတက်ပြီး သေးအောင်လုပ်ပါ',
      stepsEn: ['scroll up', 'scroll up', 'zoom out'],
      stepsMm: ['အပေါ်တက်', 'အပေါ်တက်', 'သေးအောင်လုပ်'],
    ),
  ];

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
    int? reminderMinutes,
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
    if (reminderMinutes != null &&
        (reminderMinutes < 0 || reminderMinutes > 1439)) {
      errors.add('Reminder time must be a time of day (00:00-23:59).');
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

  // ------------------------------------------------- daily reminder

  /// `07:30` for a reminder time (minutes since local midnight).
  static String formatReminderTime(int minutes) {
    final m = minutes.clamp(0, 1439);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(m ~/ 60)}:${two(m % 60)}';
  }

  /// Parses `7:30` / `07:30` (24-hour) to minutes since midnight,
  /// or null for anything else. No am/pm guessing.
  static int? parseReminderTime(String text) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(text.trim());
    if (match == null) return null;
    final hour = int.parse(match.group(1)!);
    final minute = int.parse(match.group(2)!);
    if (hour > 23 || minute > 59) return null;
    return hour * 60 + minute;
  }

  /// Local day key `yyyy-mm-dd` for [when].
  static String dayKey(DateTime when) {
    final local = when.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)}';
  }

  /// Whether [routine]'s reminder is due at [now]: today's time
  /// has passed and the banner was not already dismissed/run
  /// today. Due only means "ask" — never auto-run.
  static bool isDue(Routine routine, DateTime now) {
    final minutes = routine.reminderMinutes;
    if (minutes == null) return false;
    final local = now.toLocal();
    if (local.hour * 60 + local.minute < minutes) return false;
    return routine.reminderLastShownDay != dayKey(local);
  }

  static List<Routine> dueRoutines(List<Routine> routines, DateTime now) => [
    for (final routine in routines)
      if (isDue(routine, now)) routine,
  ];

  /// Next local instant [routine]'s reminder fires after [now]
  /// (today if still ahead, else tomorrow), or null with no
  /// reminder. Used for the in-app due timer and, mirrored
  /// natively, the Android AlarmManager schedule.
  static DateTime? nextReminderAt(Routine routine, DateTime now) {
    final minutes = routine.reminderMinutes;
    if (minutes == null) return null;
    final local = now.toLocal();
    var next = DateTime(
      local.year,
      local.month,
      local.day,
      minutes ~/ 60,
      minutes % 60,
    );
    if (!next.isAfter(local)) {
      next = DateTime(
        local.year,
        local.month,
        local.day + 1,
        minutes ~/ 60,
        minutes % 60,
      );
    }
    return next;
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
      final rawReminder = entry['reminderMinutes'];
      final reminderMinutes = rawReminder is num ? rawReminder.toInt() : null;
      final rawShown = entry['reminderLastShownDay'];
      final lastShown =
          rawShown is String &&
              RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(rawShown)
          ? rawShown
          : null;
      if (validate(
        name,
        steps,
        existingNames: routines.map((r) => r.name),
        reminderMinutes: reminderMinutes,
      ).isNotEmpty) {
        continue;
      }
      routines.add(
        Routine(
          name: name.trim(),
          steps: steps,
          reminderMinutes: reminderMinutes,
          reminderLastShownDay: reminderMinutes == null ? null : lastShown,
        ),
      );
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
      buffer.write('\nname: ${routines[i].name}');
      final reminder = routines[i].reminderMinutes;
      if (reminder != null) {
        buffer.write('\nremind: ${formatReminderTime(reminder)}');
      }
      buffer.write('\n${routines[i].steps.map((s) => '- $s').join('\n')}');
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
    int? reminderMinutes;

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
          reminderMinutes: reminderMinutes,
        );
        if (problems.isEmpty) {
          routines.add(
            Routine(
              name: currentName.trim(),
              steps: cleanSteps(steps),
              reminderMinutes: reminderMinutes,
            ),
          );
        } else {
          errors.addAll(problems.map((p) => 'Line $nameLine: $p'));
        }
      }
      name = null;
      steps = <String>[];
      reminderMinutes = null;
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
      if (lower.startsWith('remind:') ||
          lower.startsWith('reminder:') ||
          lower.startsWith('schedule:')) {
        final value = line.substring(line.indexOf(':') + 1).trim();
        final parsed = parseReminderTime(value);
        if (name == null) {
          errors.add(
            'Line ${i + 1}: reminder time without a "name: ..." '
            'line before it.',
          );
        } else if (parsed == null) {
          errors.add(
            'Line ${i + 1}: reminder time "$value" is not a '
            '24-hour time like 07:30.',
          );
        } else {
          reminderMinutes = parsed;
        }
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
