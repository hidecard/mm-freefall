import '../models/action.dart';

/// Instant commands: small, fixed phrases that need no model and no key.
///
/// English and Burmese phrases map to the same structured [AgentAction]s.
/// Returns `null` when the input is not an instant command, so the caller
/// can hand it to a planner instead.
class InstantCommands {
  const InstantCommands();

  static String normalize(String input) {
    var s = input.trim().toLowerCase();
    // Drop trailing sentence punctuation (ASCII and Burmese full stop).
    s = s.replaceAll(RegExp(r'[.!?။]+$'), '').trim();
    s = s.replaceAll(RegExp(r'\s+'), ' ');
    return s;
  }

  /// Parse [input]. [last] is the previous action, used by "again" and
  /// "a little more / less".
  List<AgentAction>? parse(String input, {AgentAction? last}) {
    final raw = input.trim();
    if (raw.isEmpty) return null;
    final s = normalize(raw);

    // --- repeat / adjust -------------------------------------------------
    if (_again.contains(s)) {
      if (last == null) {
        return const [
          AgentAction(
            kind: ActionKind.note,
            label:
                'Nothing to repeat yet — do something first, then say "again".',
          ),
        ];
      }
      return [last.copyWith(label: '${last.label} (again)')];
    }
    if (_aLittleMore.contains(s) || _aLittleLess.contains(s)) {
      final more = _aLittleMore.contains(s);
      if (last == null) {
        return const [
          AgentAction(
            kind: ActionKind.note,
            label: 'Nothing to adjust yet — do something first.',
          ),
        ];
      }
      final factor = more ? 0.5 : 0.25;
      return [
        last.copyWith(
          amount: factor,
          label: '${last.label} (${more ? 'a little more' : 'a little less'})',
        ),
      ];
    }

    // --- prefixed commands with an argument ------------------------------
    // press <keys>  /  key <keys>
    for (final prefix in ['press ', 'key ']) {
      if (s.startsWith(prefix)) {
        final keys = raw.substring(prefix.length).trim().toLowerCase();
        if (keys.isEmpty) return null;
        return [
          AgentAction(
            kind: ActionKind.pressKeys,
            label: 'Press $keys',
            keys: keys.replaceAll(' ', '+'),
          ),
        ];
      }
    }
    // type <text>  (keep the user's original casing for the text)
    if (s.startsWith('type ')) {
      final text = raw.substring(5).trim();
      if (text.isEmpty) return null;
      return [
        AgentAction(
          kind: ActionKind.typeText,
          label: 'Type "$text"',
          text: text,
        ),
      ];
    }
    for (final prefix in ['ရိုက်ထည့်ပါ ', 'ရိုက်ထည့် ', 'ရိုက်ပါ ']) {
      if (raw.startsWith(prefix)) {
        final text = raw.substring(prefix.length).trim();
        if (text.isEmpty) return null;
        return [
          AgentAction(
            kind: ActionKind.typeText,
            label: 'Type "$text"',
            text: text,
          ),
        ];
      }
    }
    // open <app>  /  ဖွင့် <app>  /  <app> ဖွင့်
    if (s.startsWith('open ')) {
      final app = raw.substring(5).trim();
      // Only a short app name is instant. "open Chrome and search for ..."
      // is a multi-step request and belongs to the planner.
      if (app.isEmpty ||
          app.split(' ').length > 3 ||
          s.contains(' and ') ||
          s.contains(' then ')) {
        return null;
      }
      return [
        AgentAction(kind: ActionKind.openApp, label: 'Open $app', app: app),
      ];
    }
    if (raw.startsWith('ဖွင့်ပါ ') || raw.startsWith('ဖွင့် ')) {
      final app = raw.replaceFirst(RegExp(r'^ဖွင့်ပါ\s+|^ဖွင့်\s+'), '').trim();
      if (app.isEmpty) return null;
      return [
        AgentAction(kind: ActionKind.openApp, label: 'Open $app', app: app),
      ];
    }
    if (raw.endsWith(' ဖွင့်ပါ') || raw.endsWith(' ဖွင့်')) {
      final app = raw.replaceFirst(RegExp(r'\s+ဖွင့်ပါ$|\s+ဖွင့်$'), '').trim();
      if (app.isNotEmpty && app.split(' ').length <= 3) {
        return [
          AgentAction(kind: ActionKind.openApp, label: 'Open $app', app: app),
        ];
      }
    }
    // click <target>
    if (s.startsWith('click ') || s.startsWith('tap ')) {
      final target = raw.substring(raw.indexOf(' ') + 1).trim();
      if (target.isEmpty) return null;
      return [
        AgentAction(
          kind: ActionKind.click,
          label: 'Click $target',
          text: target,
        ),
      ];
    }

    // --- fixed phrases -----------------------------------------------------
    final fixed = _fixed[s];
    if (fixed != null) return [fixed];

    return null;
  }

  static const _again = {
    'again',
    'repeat',
    'ထပ်လုပ်',
    'ထပ်လုပ်ပါ',
    'နောက်တစ်ခါ',
  };
  static const _aLittleMore = {
    'a little more',
    'a bit more',
    'little more',
    'နည်းနည်းပို',
    'နည်းနည်းထပ်',
  };
  static const _aLittleLess = {
    'a little less',
    'a bit less',
    'little less',
    'နည်းနည်းလျှော့',
  };

  static const Map<String, AgentAction> _fixed = {
    // scroll
    'scroll down': AgentAction(
      kind: ActionKind.scrollDown,
      label: 'Scroll down',
    ),
    'scroll': AgentAction(kind: ActionKind.scrollDown, label: 'Scroll down'),
    'down': AgentAction(kind: ActionKind.scrollDown, label: 'Scroll down'),
    'အောက်ဆင်း': AgentAction(
      kind: ActionKind.scrollDown,
      label: 'Scroll down (အောက်ဆင်း)',
    ),
    'အောက်ကိုဆင်း': AgentAction(
      kind: ActionKind.scrollDown,
      label: 'Scroll down (အောက်ဆင်း)',
    ),
    'အောက်ဆင်းပါ': AgentAction(
      kind: ActionKind.scrollDown,
      label: 'Scroll down (အောက်ဆင်း)',
    ),
    'scroll up': AgentAction(kind: ActionKind.scrollUp, label: 'Scroll up'),
    'up': AgentAction(kind: ActionKind.scrollUp, label: 'Scroll up'),
    'အပေါ်တက်': AgentAction(
      kind: ActionKind.scrollUp,
      label: 'Scroll up (အပေါ်တက်)',
    ),
    'အပေါ်ကိုတက်': AgentAction(
      kind: ActionKind.scrollUp,
      label: 'Scroll up (အပေါ်တက်)',
    ),
    'အပေါ်တက်ပါ': AgentAction(
      kind: ActionKind.scrollUp,
      label: 'Scroll up (အပေါ်တက်)',
    ),
    // tabs / zoom
    'next tab': AgentAction(kind: ActionKind.nextTab, label: 'Next tab'),
    'နောက် tab': AgentAction(kind: ActionKind.nextTab, label: 'Next tab'),
    'zoom in': AgentAction(kind: ActionKind.zoomIn, label: 'Zoom in'),
    'ကြီးအောင်လုပ်': AgentAction(kind: ActionKind.zoomIn, label: 'Zoom in'),
    'zoom out': AgentAction(kind: ActionKind.zoomOut, label: 'Zoom out'),
    'သေးအောင်လုပ်': AgentAction(kind: ActionKind.zoomOut, label: 'Zoom out'),
    // screenshot (gate always confirms: capturing to show/send is sensitive)
    'screenshot': AgentAction(
      kind: ActionKind.screenshot,
      label: 'Take a screenshot',
    ),
    'take a screenshot': AgentAction(
      kind: ActionKind.screenshot,
      label: 'Take a screenshot',
    ),
    'capture the screen': AgentAction(
      kind: ActionKind.screenshot,
      label: 'Take a screenshot',
    ),
    'screenshot ရိုက်ပါ': AgentAction(
      kind: ActionKind.screenshot,
      label: 'Take a screenshot (screenshot ရိုက်ပါ)',
    ),
    'စခရင်ရှော့ ရိုက်ပါ': AgentAction(
      kind: ActionKind.screenshot,
      label: 'Take a screenshot (စခရင်ရှော့ ရိုက်ပါ)',
    ),
    'မျက်နှာပြင် ရိုက်ပါ': AgentAction(
      kind: ActionKind.screenshot,
      label: 'Take a screenshot (မျက်နှာပြင် ရိုက်ပါ)',
    ),
    // click
    'click': AgentAction(kind: ActionKind.click, label: 'Click'),
    'tap': AgentAction(kind: ActionKind.click, label: 'Click'),
    'နှိပ်': AgentAction(kind: ActionKind.click, label: 'Click (နှိပ်)'),
    'နှိပ်ပါ': AgentAction(kind: ActionKind.click, label: 'Click (နှိပ်)'),
    // navigation
    'go back': AgentAction(kind: ActionKind.goBack, label: 'Go back'),
    'back': AgentAction(kind: ActionKind.goBack, label: 'Go back'),
    'နောက်ပြန်': AgentAction(
      kind: ActionKind.goBack,
      label: 'Go back (နောက်ပြန်)',
    ),
    'နောက်ပြန်ပါ': AgentAction(
      kind: ActionKind.goBack,
      label: 'Go back (နောက်ပြန်)',
    ),
    'ပြန်သွား': AgentAction(
      kind: ActionKind.goBack,
      label: 'Go back (နောက်ပြန်)',
    ),
    'go home': AgentAction(kind: ActionKind.goHome, label: 'Go home'),
    'home': AgentAction(kind: ActionKind.goHome, label: 'Go home'),
    'ပင်မစာမျက်နှာ': AgentAction(
      kind: ActionKind.goHome,
      label: 'Go home (ပင်မ)',
    ),
    'အိမ်ပြန်': AgentAction(kind: ActionKind.goHome, label: 'Go home (ပင်မ)'),
    'recents': AgentAction(kind: ActionKind.recents, label: 'Show recent apps'),
    'recent apps': AgentAction(
      kind: ActionKind.recents,
      label: 'Show recent apps',
    ),
    // risky verbs become explicit actions so the safety gate can ask first
    'send': AgentAction(kind: ActionKind.send, label: 'Send'),
    'send it': AgentAction(kind: ActionKind.send, label: 'Send'),
    'ပို့ပါ': AgentAction(kind: ActionKind.send, label: 'Send (ပို့ပါ)'),
    'delete': AgentAction(kind: ActionKind.delete, label: 'Delete'),
    'delete it': AgentAction(kind: ActionKind.delete, label: 'Delete'),
    'ဖျက်ပါ': AgentAction(kind: ActionKind.delete, label: 'Delete (ဖျက်ပါ)'),
    'pay': AgentAction(kind: ActionKind.pay, label: 'Pay'),
    'ငွေပေးပါ': AgentAction(kind: ActionKind.pay, label: 'Pay (ငွေပေးပါ)'),
    'submit': AgentAction(kind: ActionKind.submit, label: 'Submit'),
    'တင်သွင်းပါ': AgentAction(
      kind: ActionKind.submit,
      label: 'Submit (တင်သွင်းပါ)',
    ),
  };
}
