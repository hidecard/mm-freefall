import '../models/action.dart';
import 'instant_commands.dart';

/// Parses a planner's reply — one command per line — into actions.
///
/// Accepted line shapes (case-insensitive, bullets/numbers allowed):
///   open: Chrome          click: Search field     click at 120, 340
///   type: hello world     press: ctrl+l           scroll_down
///   open_app Gmail        type_text hello         press_keys ctrl+l
///   scroll down           back   home   zoom in   next tab
///   send / delete / pay / submit
/// The underscore space forms are the action-line grammar custom
/// instant packs use (see packs.dart); both forms parse the same.
/// Unknown lines become harmless `note` steps so the user can see them
/// instead of the app silently guessing.
class CommandLineParser {
  const CommandLineParser();

  List<AgentAction> parse(String reply) {
    final actions = <AgentAction>[];
    for (final rawLine in reply.split('\n')) {
      final action = parseLine(rawLine);
      if (action != null) actions.add(action);
    }
    return actions;
  }

  AgentAction? parseLine(String rawLine) {
    var line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('```')) {
      return null;
    }
    // Strip bullets and numbering: "- ", "* ", "1. ", "2) "
    line = line.replaceFirst(RegExp(r'^([-*•]|\d+[.)])\s+'), '').trim();
    if (line.isEmpty) return null;
    final lower = line.toLowerCase();

    // click at x, y
    final coord = RegExp(
      r'^click\s+(?:at\s+)?(\d+(?:\.\d+)?)\s*,\s*(\d+(?:\.\d+)?)$',
    ).firstMatch(lower);
    if (coord != null) {
      final x = double.parse(coord.group(1)!);
      final y = double.parse(coord.group(2)!);
      return AgentAction(
        kind: ActionKind.click,
        label: 'Click at (${x.toStringAsFixed(0)}, ${y.toStringAsFixed(0)})',
        x: x,
        y: y,
      );
    }

    // underscore space forms: open_app Gmail / type_text hello /
    // press_keys ctrl+l (custom pack action lines)
    final spaceForm = RegExp(
      r'^(open_app|type_text|press_keys)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(line);
    if (spaceForm != null) {
      final verb = spaceForm.group(1)!.toLowerCase();
      final value = spaceForm.group(2)!.trim();
      switch (verb) {
        case 'open_app':
          return AgentAction(
            kind: ActionKind.openApp,
            label: 'Open $value',
            app: value,
          );
        case 'type_text':
          return AgentAction(
            kind: ActionKind.typeText,
            label: 'Type "$value"',
            text: value,
          );
        case 'press_keys':
          final keys = value.toLowerCase().replaceAll(' ', '+');
          return AgentAction(
            kind: ActionKind.pressKeys,
            label: 'Press $keys',
            keys: keys,
          );
      }
    }

    // key: value forms
    final kv = RegExp(r'^([a-z_ ]+?)\s*:\s*(.+)$').firstMatch(line);
    if (kv != null) {
      final key = kv.group(1)!.trim().toLowerCase().replaceAll(' ', '_');
      final value = kv.group(2)!.trim();
      switch (key) {
        case 'open':
        case 'open_app':
          return AgentAction(
            kind: ActionKind.openApp,
            label: 'Open $value',
            app: value,
          );
        case 'click':
        case 'tap':
          return AgentAction(
            kind: ActionKind.click,
            label: 'Click $value',
            text: value,
          );
        case 'type':
        case 'type_text':
          return AgentAction(
            kind: ActionKind.typeText,
            label: 'Type "$value"',
            text: value,
          );
        case 'press':
        case 'press_keys':
        case 'key':
          final keys = value.toLowerCase().replaceAll(' ', '+');
          return AgentAction(
            kind: ActionKind.pressKeys,
            label: 'Press $keys',
            keys: keys,
          );
        case 'find':
          return AgentAction(
            kind: ActionKind.find,
            label: 'Find $value',
            text: value,
          );
        case 'note':
          return AgentAction(kind: ActionKind.note, label: value);
      }
    }

    // underscore / plain forms, via the instant-command table first
    final underscored = lower.replaceAll('_', ' ');
    final instant = const InstantCommands().parse(underscored);
    if (instant != null && instant.length == 1) return instant.first;

    switch (underscored) {
      case 'wait':
        return const AgentAction(kind: ActionKind.wait, label: 'Wait');
      case 'scroll down':
        return const AgentAction(
          kind: ActionKind.scrollDown,
          label: 'Scroll down',
        );
      case 'scroll up':
        return const AgentAction(kind: ActionKind.scrollUp, label: 'Scroll up');
    }

    return AgentAction(
      kind: ActionKind.note,
      label: 'Unrecognised planner line (not executed): "$line"',
    );
  }
}
