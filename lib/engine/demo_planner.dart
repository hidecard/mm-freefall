import '../models/action.dart';

/// Offline demo planner: turns a request into a visible step plan with
/// simple, deterministic rules. No model, no key, nothing leaves the
/// device. Every plan is clearly labelled "Demo" in the UI and in its
/// first step, so nobody mistakes it for a real model plan.
class DemoPlanner {
  const DemoPlanner();

  List<AgentAction> plan(String request) {
    final raw = request.trim();
    final lower = raw.toLowerCase();
    final steps = <AgentAction>[
      const AgentAction(
        kind: ActionKind.note,
        label: 'Demo plan (offline rules, no model). Review each step.',
      ),
    ];
    if (raw.isEmpty) {
      steps.add(
        const AgentAction(
          kind: ActionKind.note,
          label: 'Demo: nothing to plan yet — type what you want done.',
        ),
      );
      return steps;
    }

    final app = _extractApp(raw, lower);
    final typed = _extractTypedText(raw, lower);
    final wantsSearch = lower.contains('search') || lower.contains('ရှာ');
    final wantsSend = lower.contains('send') || lower.contains('ပို့');
    final wantsDelete = lower.contains('delete') || lower.contains('ဖျက်');
    final wantsPay = lower.contains('pay') || lower.contains('ငွေပေး');

    if (app != null) {
      steps.add(
        AgentAction(kind: ActionKind.openApp, label: 'Open $app', app: app),
      );
      steps.add(
        const AgentAction(
          kind: ActionKind.wait,
          label: 'Wait for the app to load',
        ),
      );
    } else if (wantsSearch) {
      steps.add(
        const AgentAction(
          kind: ActionKind.openApp,
          label: 'Open your browser',
          app: 'browser',
        ),
      );
      steps.add(
        const AgentAction(
          kind: ActionKind.wait,
          label: 'Wait for the browser to load',
        ),
      );
    }

    if (typed != null && typed.isNotEmpty) {
      steps.add(
        AgentAction(
          kind: ActionKind.find,
          label: wantsSearch ? 'Find the search field' : 'Find the text field',
          text: wantsSearch ? 'search field' : 'text field',
        ),
      );
      steps.add(
        AgentAction(
          kind: ActionKind.click,
          label: wantsSearch
              ? 'Click the search field'
              : 'Click the text field',
          text: wantsSearch ? 'search field' : 'text field',
        ),
      );
      steps.add(
        AgentAction(
          kind: ActionKind.typeText,
          label: 'Type "$typed"',
          text: typed,
        ),
      );
      if (wantsSearch || lower.contains('enter')) {
        steps.add(
          const AgentAction(
            kind: ActionKind.pressKeys,
            label: 'Press enter',
            keys: 'enter',
          ),
        );
      }
    } else if (app == null && !wantsSend && !wantsDelete && !wantsPay) {
      // Nothing concrete recognised: show an honest generic outline.
      steps.add(
        AgentAction(
          kind: ActionKind.find,
          label: 'Find the right place on screen for: "$raw"',
          text: raw,
        ),
      );
      steps.add(
        const AgentAction(
          kind: ActionKind.note,
          label:
              'Demo planner cannot do this for real. Pick a provider in Settings for model plans, or use an instant command.',
        ),
      );
    }

    if (wantsSend) {
      steps.add(const AgentAction(kind: ActionKind.send, label: 'Send'));
    }
    if (wantsDelete) {
      steps.add(const AgentAction(kind: ActionKind.delete, label: 'Delete'));
    }
    if (wantsPay) {
      steps.add(const AgentAction(kind: ActionKind.pay, label: 'Pay'));
    }
    return steps;
  }

  String? _extractApp(String raw, String lower) {
    final openMatch = RegExp(
      r'open\s+([A-Za-z][A-Za-z0-9 ]*?)(?:\s+and\b|\s+then\b|$)',
    ).firstMatch(lower);
    if (openMatch != null) {
      final name = openMatch.group(1)!.trim();
      if (name.isNotEmpty) return _titleCase(name);
    }
    for (final known in [
      'chrome',
      'firefox',
      'telegram',
      'viber',
      'youtube',
      'settings',
      'notepad',
    ]) {
      if (lower.contains(known)) return _titleCase(known);
    }
    return null;
  }

  String? _extractTypedText(String raw, String _) {
    final quoted = RegExp(r'"([^"]+)"').firstMatch(raw);
    if (quoted != null) return quoted.group(1)!.trim();

    final searchFor = RegExp(
      r'search(?:\s+for)?\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (searchFor != null) {
      return _stripTail(searchFor.group(1)!.trim());
    }
    final typeMatch = RegExp(
      r'type\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (typeMatch != null) {
      return _stripTail(typeMatch.group(1)!.trim());
    }
    final saying = RegExp(
      r'saying\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (saying != null) {
      return _stripTail(saying.group(1)!.trim());
    }
    return null;
  }

  String _stripTail(String s) {
    var out = s;
    for (final tail in [' and send it', ' then send', ' and press enter']) {
      if (out.toLowerCase().endsWith(tail)) {
        out = out.substring(0, out.length - tail.length);
      }
    }
    return out.trim();
  }

  String _titleCase(String s) => s
      .split(' ')
      .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');
}
