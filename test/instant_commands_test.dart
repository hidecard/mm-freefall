import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/instant_commands.dart';
import 'package:mm_freefall/models/action.dart';

void main() {
  const instant = InstantCommands();

  ActionKind kindOf(String input, {AgentAction? last}) {
    final result = instant.parse(input, last: last);
    expect(result, isNotNull, reason: '"$input" should be an instant command');
    expect(result, hasLength(1));
    return result!.first.kind;
  }

  group('instant commands (English)', () {
    test('scroll, tab, zoom, click, navigation', () {
      expect(kindOf('scroll down'), ActionKind.scrollDown);
      expect(kindOf('scroll up'), ActionKind.scrollUp);
      expect(kindOf('next tab'), ActionKind.nextTab);
      expect(kindOf('zoom in'), ActionKind.zoomIn);
      expect(kindOf('zoom out'), ActionKind.zoomOut);
      expect(kindOf('click'), ActionKind.click);
      expect(kindOf('go back'), ActionKind.goBack);
      expect(kindOf('back'), ActionKind.goBack);
      expect(kindOf('go home'), ActionKind.goHome);
      expect(kindOf('Scroll Down!'), ActionKind.scrollDown);
    });

    test('press / type / open / click target carry their argument', () {
      final press = instant.parse('press ctrl+l')!.first;
      expect(press.kind, ActionKind.pressKeys);
      expect(press.keys, 'ctrl+l');

      final type = instant.parse('type Hello Yangon')!.first;
      expect(type.kind, ActionKind.typeText);
      expect(type.text, 'Hello Yangon');

      final open = instant.parse('open Chrome')!.first;
      expect(open.kind, ActionKind.openApp);
      expect(open.app, 'Chrome');

      final click = instant.parse('click the Search button')!.first;
      expect(click.kind, ActionKind.click);
      expect(click.text, 'the Search button');
    });

    test('risky verbs become explicit actions for the safety gate', () {
      expect(kindOf('send'), ActionKind.send);
      expect(kindOf('delete'), ActionKind.delete);
      expect(kindOf('pay'), ActionKind.pay);
      expect(kindOf('submit'), ActionKind.submit);
    });

    test('again repeats the last action; a little more/less adjusts it', () {
      const last = AgentAction(
        kind: ActionKind.scrollDown,
        label: 'Scroll down',
      );
      final again = instant.parse('again', last: last)!.first;
      expect(again.kind, ActionKind.scrollDown);

      final more = instant.parse('a little more', last: last)!.first;
      expect(more.kind, ActionKind.scrollDown);
      expect(more.amount, lessThan(1.0));

      final less = instant.parse('a little less', last: last)!.first;
      expect(less.amount, lessThan(more.amount));
    });

    test('again with no history explains instead of guessing', () {
      final result = instant.parse('again')!.first;
      expect(result.kind, ActionKind.note);
    });

    test('non-instant requests return null for the planner', () {
      expect(instant.parse('write an essay about the river'), isNull);
      // Multi-step requests belong to the planner, not instant "open".
      expect(
        instant.parse('open Chrome and search for weather in Yangon'),
        isNull,
      );
      expect(instant.parse(''), isNull);
    });
  });

  group('instant commands (Burmese)', () {
    test('common Burmese phrases map to the same actions', () {
      expect(kindOf('အောက်ဆင်း'), ActionKind.scrollDown);
      expect(kindOf('အပေါ်တက်'), ActionKind.scrollUp);
      expect(kindOf('နောက်ပြန်'), ActionKind.goBack);
      expect(kindOf('ပင်မစာမျက်နှာ'), ActionKind.goHome);
      expect(kindOf('နှိပ်ပါ'), ActionKind.click);
      expect(kindOf('ပို့ပါ'), ActionKind.send);
      expect(kindOf('ဖျက်ပါ'), ActionKind.delete);
    });

    test('Burmese type/open prefixes and suffix', () {
      final type = instant.parse('ရိုက်ပါ မင်္ဂလာပါ')!.first;
      expect(type.kind, ActionKind.typeText);
      expect(type.text, 'မင်္ဂလာပါ');

      final open = instant.parse('ဖွင့် Chrome')!.first;
      expect(open.kind, ActionKind.openApp);
      expect(open.app, 'Chrome');

      final openSuffix = instant.parse('Chrome ဖွင့်')!.first;
      expect(openSuffix.kind, ActionKind.openApp);
      expect(openSuffix.app, 'Chrome');
    });

    test('Burmese again / a little more', () {
      const last = AgentAction(
        kind: ActionKind.scrollDown,
        label: 'Scroll down',
      );
      expect(kindOf('ထပ်လုပ်', last: last), ActionKind.scrollDown);
      expect(kindOf('နည်းနည်းပို', last: last), ActionKind.scrollDown);
    });
  });
}
