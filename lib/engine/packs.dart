import '../models/action.dart';
import 'command_line_parser.dart';
import 'instant_commands.dart';
import 'safety_gate.dart';

/// Zepa packs (v0.4.0): the bundled readable rule packs, plus one
/// custom instant-command pack the user can import by pasting text.
///
/// Bundled packs live in `zepa/*.zp` in the repository and mirror the
/// rules that actually run (Rust core / Go brain / this app). They are
/// listed in Settings so the user can see what rules exist; listing a
/// pack does not change behaviour.
///
/// A custom pack is plain text, one entry per line:
///
///     # comments start with #
///     open gmail => open_app Gmail
///     mail ဖွင့် => open_app Gmail
///     reading mode => scroll_down
///
/// The left side is the phrase (English or Burmese); the right side is
/// one action line in the same grammar the planner uses, validated by
/// [CommandLineParser] at import. Risky actions (send/delete/pay/
/// submit/screenshot, clicks on risky controls, pressing Enter) and
/// anything mentioning a password are rejected at import with a plain
/// error — a pack can never smuggle a step past the safety gate, and
/// matched steps still pass through the gate when they run.
class BundledPack {
  const BundledPack({
    required this.id,
    required this.fileName,
    required this.descriptionEn,
    required this.descriptionMm,
  });

  final String id;
  final String fileName;
  final String descriptionEn;
  final String descriptionMm;

  String description({required bool burmese}) =>
      burmese ? descriptionMm : descriptionEn;
}

/// The packs bundled with this version, in Settings list order.
const bundledPacks = <BundledPack>[
  BundledPack(
    id: 'instant-commands',
    fileName: 'instant-commands.zp',
    descriptionEn:
        'The built-in instant phrases (English and Burmese) and the '
        'action line each one produces. No model, no key.',
    descriptionMm:
        'ပါဝင်ပြီးသား အမြန်အမိန့် စကားစုများ (အင်္ဂလိပ်နဲ့ မြန်မာ) '
        'နဲ့ တစ်ခုချင်းရဲ့ action line။ Model/key မလိုပါ။',
  ),
  BundledPack(
    id: 'safety-policy',
    fileName: 'safety-policy.zp',
    descriptionEn:
        'The safety gate rules: send, delete, pay and submit always '
        'ask first, and typing a password is always refused.',
    descriptionMm:
        'လုံခြုံရေး စစ်ဆေးမှု စည်းမျဉ်းများ: send, delete, pay, '
        'submit က အမြဲ အရင် မေးပြီး စကားဝှက် ရိုက်တာကို အမြဲ '
        'ငြင်းပါတယ်။',
  ),
  BundledPack(
    id: 'voice-screen',
    fileName: 'voice-screen.zp',
    descriptionEn:
        'Wake/stop phrases and the screen-consent rules: one still '
        'image, previewed first, sent only when you allow it.',
    descriptionMm:
        'နှိုးစကား/ရပ်စကားနဲ့ မျက်နှာပြင် ခွင့်ပြုချက် စည်းမျဉ်းများ: '
        'ပုံတစ်ပုံပဲ၊ အရင် အကြိုမြင်ရပြီး ခွင့်ပြုမှသာ ပို့ပါတယ်။',
  ),
  BundledPack(
    id: 'live-notes',
    fileName: 'live-notes.zp',
    descriptionEn:
        'Live-session consent, pause/stop rules, decision verdicts '
        'and the per-app notes policy.',
    descriptionMm:
        'Live session ခွင့်ပြုချက်၊ ခဏရပ်/ရပ် စည်းမျဉ်း၊ '
        'ဆုံးဖြတ်ချက်နဲ့ app အလိုက် မှတ်စု မူဝါဒ။',
  ),
  BundledPack(
    id: 'app-notes-example',
    fileName: 'app-notes.example.zp',
    descriptionEn:
        'Example per-app notes. Notes guide style only — they can '
        'never override the safety policy.',
    descriptionMm:
        'App အလိုက် မှတ်စု ဥပမာ။ မှတ်စုက ပုံစံလမ်းညွှန်ပဲ — '
        'လုံခြုံရေး မူဝါဒကို ဘယ်တော့မှ မကျော်နိုင်ပါ။',
  ),
];

/// One validated custom-pack entry: [phrase] runs [action].
class PackEntry {
  const PackEntry({
    required this.phrase,
    required this.actionLine,
    required this.action,
  });

  /// The phrase as the user wrote it (English or Burmese).
  final String phrase;

  /// The action line as written, e.g. `open_app Gmail`.
  final String actionLine;

  /// The parsed, gate-checked action.
  final AgentAction action;

  @override
  bool operator ==(Object other) =>
      other is PackEntry &&
      other.phrase == phrase &&
      other.actionLine == actionLine;

  @override
  int get hashCode => Object.hash(phrase, actionLine);

  @override
  String toString() => 'PackEntry($phrase => $actionLine)';
}

/// A phrase from a [CustomInstantPack] matched the user's request.
class PackMatch {
  const PackMatch(this.entry);
  final PackEntry entry;
  AgentAction get action => entry.action;
}

/// The user's imported instant-command pack. Matching uses the same
/// normalisation as built-in instant commands (case-insensitive,
/// trailing punctuation ignored), so Burmese and English phrases both
/// work, typed or spoken.
class CustomInstantPack {
  const CustomInstantPack(this.entries);

  final List<PackEntry> entries;

  static const maxEntries = 100;
  static const maxPhraseChars = 80;
  static const maxActionLineChars = 200;

  bool get isEmpty => entries.isEmpty;
  int get length => entries.length;

  PackMatch? match(String input) {
    final needle = InstantCommands.normalize(input);
    if (needle.isEmpty) return null;
    for (final entry in entries) {
      if (InstantCommands.normalize(entry.phrase) == needle) {
        return PackMatch(entry);
      }
    }
    return null;
  }
}

/// Outcome of importing pack text: either a validated pack, or plain
/// per-line errors. Import is all-or-nothing — a pack with one bad
/// line is not half-imported.
class PackImportResult {
  const PackImportResult({this.pack, this.errors = const []});

  final CustomInstantPack? pack;
  final List<String> errors;

  bool get isOk => pack != null && errors.isEmpty;
}

/// Parses and validates custom pack text. Pure; no I/O.
class CustomPackParser {
  const CustomPackParser({
    CommandLineParser actionParser = const CommandLineParser(),
    SafetyGate gate = const SafetyGate(),
  }) : _actionParser = actionParser,
       _gate = gate;

  final CommandLineParser _actionParser;
  final SafetyGate _gate;

  static const _passwordWords = ['password', 'passcode', 'စကားဝှက်'];

  PackImportResult parse(String text) {
    final entries = <PackEntry>[];
    final errors = <String>[];
    final seenPhrases = <String>{};
    final lines = text.split('\n');

    for (var i = 0; i < lines.length; i++) {
      final lineNo = i + 1;
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#')) continue;

      final arrow = line.indexOf('=>');
      if (arrow < 0) {
        errors.add(
          'Line $lineNo: write it as "phrase => action", '
          'for example "open gmail => open_app Gmail".',
        );
        continue;
      }
      final phrase = line.substring(0, arrow).trim();
      final actionLine = line.substring(arrow + 2).trim();
      if (phrase.isEmpty || actionLine.isEmpty) {
        errors.add('Line $lineNo: both a phrase and an action are needed.');
        continue;
      }
      if (phrase.length > CustomInstantPack.maxPhraseChars) {
        errors.add(
          'Line $lineNo: phrase is too long '
          '(max ${CustomInstantPack.maxPhraseChars} characters).',
        );
        continue;
      }
      if (actionLine.length > CustomInstantPack.maxActionLineChars) {
        errors.add(
          'Line $lineNo: action is too long '
          '(max ${CustomInstantPack.maxActionLineChars} characters).',
        );
        continue;
      }
      final normalizedPhrase = InstantCommands.normalize(phrase);
      if (!seenPhrases.add(normalizedPhrase)) {
        errors.add('Line $lineNo: phrase "$phrase" is already in the pack.');
        continue;
      }

      final rejection = _validateAction(phrase, actionLine);
      if (rejection != null) {
        errors.add('Line $lineNo: $rejection');
        continue;
      }
      entries.add(
        PackEntry(
          phrase: phrase,
          actionLine: actionLine,
          action: _actionParser.parseLine(actionLine)!,
        ),
      );
    }

    if (entries.length > CustomInstantPack.maxEntries) {
      errors.add(
        'Pack has ${entries.length} entries; the limit is '
        '${CustomInstantPack.maxEntries}. Remove some and import again.',
      );
    }
    if (errors.isEmpty && entries.isEmpty) {
      errors.add(
        'No entries found. Write one per line, for example '
        '"open gmail => open_app Gmail".',
      );
    }
    if (errors.isNotEmpty) return PackImportResult(errors: errors);
    return PackImportResult(pack: CustomInstantPack(entries));
  }

  /// Null when the action may be imported, else the plain reason not.
  String? _validateAction(String phrase, String actionLine) {
    final haystack = '$phrase $actionLine'.toLowerCase();
    if (_passwordWords.any(haystack.contains)) {
      return 'packs may not mention passwords. Mm Freefall never '
          'types a password, so this entry was rejected.';
    }
    final action = _actionParser.parseLine(actionLine);
    if (action == null || action.kind == ActionKind.note) {
      return '"$actionLine" is not a known action. Use lines like '
          '"open_app Gmail", "scroll_down", "press ctrl+l", '
          '"click Search" or "type hello".';
    }
    // Pressing Enter submits whatever is focused; that is exactly the
    // kind of step the gate asks about, so it cannot hide in a pack.
    if (action.kind == ActionKind.pressKeys) {
      final keys = (action.keys ?? '').toLowerCase().split('+');
      if (keys.contains('enter') || keys.contains('return')) {
        return 'packs may not press Enter, because that can send or '
            'submit. This entry was rejected.';
      }
    }
    final decision = _gate.evaluate(action);
    if (!decision.isAllowed) {
      return '"$actionLine" is a risky action (${action.label}). '
          'Packs may only contain safe steps; send, delete, pay, '
          'submit and screenshot always stay explicit and confirmed. '
          'This entry was rejected.';
    }
    return null;
  }
}
