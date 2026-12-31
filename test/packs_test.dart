import 'package:flutter_test/flutter_test.dart';
import 'package:mm_freefall/engine/packs.dart';
import 'package:mm_freefall/engine/settings_store.dart';
import 'package:mm_freefall/models/action.dart';

void main() {
  const parser = CustomPackParser();

  group('bundled packs', () {
    test('the five bundled packs are listed with EN/MM descriptions', () {
      expect(bundledPacks.map((p) => p.fileName), [
        'instant-commands.zp',
        'safety-policy.zp',
        'voice-screen.zp',
        'live-notes.zp',
        'app-notes.example.zp',
      ]);
      for (final pack in bundledPacks) {
        expect(pack.description(burmese: false), isNotEmpty);
        expect(pack.description(burmese: true), isNotEmpty);
        expect(
          pack.description(burmese: true),
          isNot(pack.description(burmese: false)),
        );
      }
    });
  });

  group('custom pack parser', () {
    test('parses EN/MM phrases, comments and blank lines', () {
      final result = parser.parse('''
# my phrases
open gmail => open_app Gmail

mail ဖွင့် => open_app Gmail
reading mode => scroll_down
ရှာပါ => press ctrl+f
greet => type_text မင်္ဂလာပါ
''');
      expect(result.isOk, isTrue, reason: '${result.errors}');
      final pack = result.pack!;
      expect(pack.length, 5);
      expect(pack.entries.first.action.kind, ActionKind.openApp);
      expect(pack.entries.first.action.app, 'Gmail');
      expect(pack.entries[2].action.kind, ActionKind.scrollDown);
      expect(pack.entries[3].action.keys, 'ctrl+f');
      expect(pack.entries[4].action.text, 'မင်္ဂလာပါ');
    });

    test('colon action lines from the planner grammar also work', () {
      final result = parser.parse('open mail => open: Gmail');
      expect(result.isOk, isTrue, reason: '${result.errors}');
      expect(result.pack!.entries.single.action.app, 'Gmail');
    });

    test('matching is normalised: case and trailing punctuation', () {
      final pack = parser.parse('open gmail => open_app Gmail').pack!;
      expect(pack.match('Open Gmail!')?.action.app, 'Gmail');
      expect(pack.match('  open   gmail  '), isNotNull);
      expect(pack.match('open chrome'), isNull);
      expect(pack.match(''), isNull);
    });

    test('burmese phrase matches', () {
      final pack = parser.parse('မေးလ် ဖွင့် => open_app Gmail').pack!;
      expect(pack.match('မေးလ် ဖွင့်။')?.action.app, 'Gmail');
    });

    test('missing arrow, empty sides and duplicates are plain errors', () {
      expect(parser.parse('open gmail').isOk, isFalse);
      expect(parser.parse('=> scroll_down').isOk, isFalse);
      expect(parser.parse('go =>').isOk, isFalse);
      final dup = parser.parse('go down => scroll_down\nGo Down => scroll_up');
      expect(dup.isOk, isFalse);
      expect(dup.errors.join(), contains('already in the pack'));
      expect(parser.parse('# only a comment\n').isOk, isFalse);
      expect(parser.parse('').isOk, isFalse);
    });

    test('unknown action lines are rejected, not guessed', () {
      final result = parser.parse('dance => frobnicate the widget');
      expect(result.isOk, isFalse);
      expect(result.errors.join(), contains('not a known action'));
      // A note step is not an action a pack may run.
      expect(parser.parse('hi => note: hello').isOk, isFalse);
    });

    test('risky actions are rejected at import', () {
      for (final line in [
        'send it => send',
        'ပို့ပါ => send',
        'remove => delete',
        'checkout => pay',
        'finish => submit',
        'snap => screenshot',
        'tap send => click: Send button',
        'confirm => press enter',
        'confirm => press_keys enter',
      ]) {
        final result = parser.parse(line);
        expect(result.isOk, isFalse, reason: line);
        expect(result.errors.join(), contains('rejected'), reason: line);
      }
    });

    test('password actions are rejected at import', () {
      for (final line in [
        'login => type_text my password is hunter2',
        'login => type: password',
        'password field => click: Password',
        'စကားဝှက် => type_text abc',
      ]) {
        final result = parser.parse(line);
        expect(result.isOk, isFalse, reason: line);
        expect(result.errors.join(), contains('password'), reason: line);
      }
    });

    test('one bad line rejects the whole pack (all-or-nothing)', () {
      final result = parser.parse(
        'open gmail => open_app Gmail\nsend it => send',
      );
      expect(result.isOk, isFalse);
      expect(result.pack, isNull);
    });

    test('cap is 100 entries', () {
      String packOf(int n) =>
          [for (var i = 0; i < n; i++) 'phrase $i => scroll_down'].join('\n');
      expect(parser.parse(packOf(100)).isOk, isTrue);
      final over = parser.parse(packOf(101));
      expect(over.isOk, isFalse);
      expect(over.errors.join(), contains('limit is 100'));
    });
  });

  group('pack persistence in secure settings', () {
    const packText = 'open gmail => open_app Gmail';

    test('encode/decode round-trips the pack text', () {
      const saved = PersistedSettings(
        provider: ProviderSettings(),
        customPackText: packText,
      );
      final decoded = SecureSettingsStore.decode(
        SecureSettingsStore.encode(saved),
      );
      expect(decoded!.customPackText, packText);
      // And what comes back still validates and matches.
      final pack = parser.parse(decoded.customPackText).pack!;
      expect(pack.match('open gmail')?.action.app, 'Gmail');
    });

    test('old saves without a pack default to none', () {
      final decoded = SecureSettingsStore.decode({'provider_kind': 'demo'});
      expect(decoded!.customPackText, '');
    });

    test('memory store keeps the pack when the key is cleared', () async {
      final store = MemorySettingsStore();
      await store.save(
        const PersistedSettings(
          provider: ProviderSettings(apiKey: 'secret'),
          customPackText: packText,
        ),
      );
      await store.clearSavedKey();
      final loaded = await store.load();
      expect(loaded!.provider.apiKey, isEmpty);
      expect(loaded.customPackText, packText);
      // Deleting the pack is saving with empty text.
      await store.save(loaded.copyWith(customPackText: ''));
      expect((await store.load())!.customPackText, '');
    });
  });
}
