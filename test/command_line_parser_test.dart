import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/command_line_parser.dart';
import 'package:mm_freefall/models/action.dart';

void main() {
  const parser = CommandLineParser();

  test('parses one-command-per-line planner replies', () {
    final actions = parser.parse('''
open: Chrome
click: Search field
type: weather in Yangon
press: enter
scroll_down
back
''');
    expect(actions.map((a) => a.kind).toList(), [
      ActionKind.openApp,
      ActionKind.click,
      ActionKind.typeText,
      ActionKind.pressKeys,
      ActionKind.scrollDown,
      ActionKind.goBack,
    ]);
    expect(actions[0].app, 'Chrome');
    expect(actions[2].text, 'weather in Yangon');
    expect(actions[3].keys, 'enter');
  });

  test('strips bullets, numbering and code fences', () {
    final actions = parser.parse('''
```
1. open: Telegram
- click: New message
* type: hello
```
''');
    expect(actions, hasLength(3));
    expect(actions.first.kind, ActionKind.openApp);
    expect(actions.last.text, 'hello');
  });

  test('click coordinates are parsed', () {
    final action = parser.parseLine('click at 120, 340')!;
    expect(action.kind, ActionKind.click);
    expect(action.x, 120);
    expect(action.y, 340);
  });

  test('risky lines become explicit risky actions', () {
    final actions = parser.parse('send\ndelete\npay\nsubmit');
    expect(actions.map((a) => a.kind).toList(), [
      ActionKind.send,
      ActionKind.delete,
      ActionKind.pay,
      ActionKind.submit,
    ]);
  });

  test('unknown lines become harmless notes, never guesses', () {
    final action = parser.parseLine('frobnicate the widget')!;
    expect(action.kind, ActionKind.note);
    expect(action.label, contains('not executed'));
  });

  test('blank and comment lines are ignored', () {
    expect(parser.parse('\n# a comment\n\n'), isEmpty);
  });
}
