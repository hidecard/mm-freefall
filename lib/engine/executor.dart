import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/action.dart';
import 'platform_capabilities.dart';

class ExecutionResult {
  const ExecutionResult({required this.ok, required this.message});
  final bool ok;
  final String message;
}

/// Carries out one action in Drive/Background mode.
///
/// - Desktop (Windows/macOS/Linux): sends the action as JSON to the
///   local Go brain at `http://127.0.0.1:8765/v1/execute` (on Linux
///   the brain executes with xdotool; missing brain/tools are
///   reported plainly per step).
/// - Android: uses the `mm_freefall/accessibility` MethodChannel backed
///   by this app's AccessibilityService (coordinate click, named-target
///   click, typing into the focused field, swipe/scroll, and the
///   global back/home/recents actions). Named-target click reads the
///   visible labels on this device only to find the target; screen
///   content is never sent anywhere. Typing into a password field is
///   refused by the native side as a second line behind the safety
///   gate.
/// - iOS: guide-only (iOS cannot control other apps); executing modes
///   are disabled in the UI and refused here as a second line.
///
/// Dry-run and Guide never call this. Failures are reported plainly;
/// nothing here pretends an action happened when it did not.
class AgentExecutor {
  AgentExecutor({
    MethodChannel? accessibilityChannel,
    this.brainBaseUrl = 'http://127.0.0.1:8765',
    PlatformCapabilities? capabilities,
  }) : _accessibility =
           accessibilityChannel ??
           const MethodChannel('mm_freefall/accessibility'),
       capabilities = capabilities ?? PlatformCapabilities.current();

  final MethodChannel _accessibility;
  final String brainBaseUrl;

  /// The platform capability matrix this instance follows.
  final PlatformCapabilities capabilities;

  static const accessibilityInstructions =
      'Mm Freefall accessibility service is not enabled yet. '
      'On your phone open Settings > Accessibility > Installed apps > '
      'Mm Freefall, turn it on, then come back and try again. '
      'It reads visible button/label text on this device only to '
      'find a target you named; screen content is never sent '
      'anywhere. Nothing was executed.';

  Future<ExecutionResult> execute(
    AgentAction action,
    AgentMode mode, {
    bool confirmedRisky = false,
    String? requestText,
  }) async {
    if (action.kind == ActionKind.note || action.kind == ActionKind.find) {
      return const ExecutionResult(
        ok: true,
        message: 'Note/find step — nothing to execute on the device.',
      );
    }
    if (action.kind == ActionKind.wait) {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      return const ExecutionResult(ok: true, message: 'Waited.');
    }
    if (!capabilities.executionSupported) {
      // iOS/other (guide-only): plain message, nothing executed, no
      // pretending anything ran it.
      return ExecutionResult(
        ok: false,
        message: capabilities.executionUnavailableMessage(burmese: false),
      );
    }
    if (capabilities.platform == AppPlatform.android) {
      return _executeAndroid(action);
    }
    return _executeViaBrain(
      action,
      mode,
      confirmedRisky: confirmedRisky,
      requestText: requestText,
    );
  }

  Future<ExecutionResult> _executeAndroid(AgentAction action) async {
    try {
      final enabled = await _accessibility.invokeMethod<bool>('isEnabled');
      if (enabled != true) {
        return const ExecutionResult(
          ok: false,
          message: accessibilityInstructions,
        );
      }
      switch (action.kind) {
        case ActionKind.click:
          if (action.x != null && action.y != null) {
            final ok = await _accessibility.invokeMethod<bool>('click', {
              'x': action.x,
              'y': action.y,
            });
            return ExecutionResult(
              ok: ok == true,
              message: ok == true
                  ? 'Clicked.'
                  : 'Accessibility click was refused by Android.',
            );
          }
          // Named target (v0.5.0): the native side searches the
          // visible labels on this device only (case-insensitive
          // contains, exact match preferred) and clicks the match or
          // its clickable ancestor. The code it returns says exactly
          // what happened; nothing is dressed up as a click.
          final target = (action.text ?? '').trim();
          if (target.isEmpty) {
            return const ExecutionResult(
              ok: false,
              message:
                  'Click step has no coordinates and no target name, '
                  'so nothing was clicked.',
            );
          }
          final code = await _accessibility.invokeMethod<String>(
            'clickTarget',
            {'target': target},
          );
          return switch (code) {
            'clicked' => ExecutionResult(
              ok: true,
              message: 'Clicked "$target".',
            ),
            'tapped' => ExecutionResult(
              ok: true,
              message:
                  'Found "$target" but it is not a clickable control, '
                  'so its on-screen location was tapped.',
            ),
            'not_found' => ExecutionResult(
              ok: false,
              message:
                  'Could not find "$target" on screen (visible labels '
                  'were checked on this device only). Nothing was clicked.',
            ),
            'disabled' => ExecutionResult(
              ok: false,
              message:
                  'Found "$target" but it is disabled, so it was not clicked.',
            ),
            'no_window' => const ExecutionResult(
              ok: false,
              message:
                  'Android gave no active window to search, so nothing '
                  'was clicked. Open the app you mean and try again.',
            ),
            _ => ExecutionResult(
              ok: false,
              message:
                  'Android could not click "$target" (${code ?? 'no reply'}). '
                  'Nothing was clicked.',
            ),
          };
        case ActionKind.typeText:
          // Typing (v0.5.0): set-text on the focused editable field.
          // The native side refuses password fields outright; the
          // safety gate already refused password requests upstream.
          final text = action.text ?? '';
          if (text.isEmpty) {
            return const ExecutionResult(
              ok: false,
              message: 'Type step has no text, so nothing was typed.',
            );
          }
          final code = await _accessibility.invokeMethod<String>('typeText', {
            'text': text,
          });
          return switch (code) {
            'typed' => const ExecutionResult(
              ok: true,
              message:
                  'Typed into the focused field (its previous text '
                  'was replaced).',
            ),
            'password' => const ExecutionResult(
              ok: false,
              message:
                  'The focused field is a password field, so typing '
                  'was refused. Type passwords yourself.',
            ),
            'no_field' => const ExecutionResult(
              ok: false,
              message:
                  'No text field is focused, so nothing was typed. '
                  'Tap the field you mean first, then try again.',
            ),
            'not_editable' => const ExecutionResult(
              ok: false,
              message:
                  'The focused item is not an editable text field, '
                  'so nothing was typed.',
            ),
            'no_window' => const ExecutionResult(
              ok: false,
              message:
                  'Android gave no active window, so nothing was typed. '
                  'Open the app you mean and tap its text field first.',
            ),
            _ => ExecutionResult(
              ok: false,
              message:
                  'Android refused to set the text (${code ?? 'no reply'}), '
                  'so nothing was typed. Tap the field and type it yourself.',
            ),
          };
        case ActionKind.scrollDown:
        case ActionKind.scrollUp:
          final ok = await _accessibility.invokeMethod<bool>('scroll', {
            'down': action.kind == ActionKind.scrollDown,
            'amount': action.amount,
          });
          return ExecutionResult(
            ok: ok == true,
            message: ok == true
                ? 'Scrolled.'
                : 'Accessibility swipe was refused by Android.',
          );
        case ActionKind.swipe:
          final ok = await _accessibility.invokeMethod<bool>('swipe', {
            'x1': action.x ?? 0,
            'y1': action.y ?? 0,
            // Planner drag (v0.6.0) carries its own end point,
            // already rescaled to display space; a plain swipe
            // derives its end from the amount as before.
            'x2': action.x2 ?? action.x ?? 0,
            'y2': action.y2 ?? (action.y ?? 0) - 400 * action.amount,
          });
          return ExecutionResult(
            ok: ok == true,
            message: ok == true
                ? 'Swiped.'
                : 'Accessibility swipe was refused by Android.',
          );
        case ActionKind.goBack:
        case ActionKind.goHome:
        case ActionKind.recents:
          final name = switch (action.kind) {
            ActionKind.goBack => 'back',
            ActionKind.goHome => 'home',
            _ => 'recents',
          };
          final ok = await _accessibility.invokeMethod<bool>('globalAction', {
            'action': name,
          });
          return ExecutionResult(
            ok: ok == true,
            message: ok == true
                ? 'Done ($name).'
                : 'Android refused the $name action.',
          );
        case ActionKind.openApp:
          final ok = await _accessibility.invokeMethod<bool>('openApp', {
            'app': action.app ?? '',
          });
          return ExecutionResult(
            ok: ok == true,
            message: ok == true
                ? 'Opened ${action.app}.'
                : 'Could not open "${action.app}" — on Android this needs the app\'s package name (e.g. com.android.chrome).',
          );
        default:
          return ExecutionResult(
            ok: false,
            message:
                '"${action.label}" is not supported through Android accessibility yet. Nothing was executed for this step.',
          );
      }
    } on MissingPluginException {
      return const ExecutionResult(
        ok: false,
        message:
            'Accessibility channel is not available in this build. Nothing was executed.',
      );
    } on PlatformException catch (e) {
      return ExecutionResult(
        ok: false,
        message:
            e.message ??
            'Android accessibility error (${e.code}). Nothing was executed.',
      );
    }
  }

  /// Translates an app action into the Go brain's wire protocol
  /// (same kinds as the Rust core: click/type/press/scroll/drag/
  /// open_app/wait/say).
  Map<String, Object?> _brainAction(AgentAction a) {
    switch (a.kind) {
      case ActionKind.scrollDown:
        return {'kind': 'scroll', 'text': 'down'};
      case ActionKind.scrollUp:
        return {'kind': 'scroll', 'text': 'up'};
      case ActionKind.nextTab:
        return {'kind': 'press', 'keys': 'ctrl+tab'};
      case ActionKind.zoomIn:
        return {'kind': 'press', 'keys': 'ctrl+='};
      case ActionKind.zoomOut:
        return {'kind': 'press', 'keys': 'ctrl+-'};
      case ActionKind.pressKeys:
        return {'kind': 'press', 'keys': a.keys ?? ''};
      case ActionKind.click:
        return {
          'kind': 'click',
          'x': a.x?.round() ?? -1,
          'y': a.y?.round() ?? -1,
          if (a.text != null) 'text': a.text,
        };
      case ActionKind.typeText:
        return {'kind': 'type', 'text': a.text ?? ''};
      case ActionKind.openApp:
        return {'kind': 'open_app', 'app': a.app ?? ''};
      case ActionKind.goBack:
        return {'kind': 'press', 'keys': 'alt+left'};
      case ActionKind.goHome:
        return {'kind': 'press', 'keys': 'cmd+d', 'text': a.label};
      case ActionKind.recents:
        return {'kind': 'press', 'keys': 'alt+tab'};
      case ActionKind.swipe:
        return {
          'kind': 'drag',
          'x': a.x?.round() ?? 0,
          'y': a.y?.round() ?? 0,
          'x2': a.x2?.round() ?? a.x?.round() ?? 0,
          'y2': a.y2?.round() ?? ((a.y ?? 0) - 400 * a.amount).round(),
        };
      case ActionKind.wait:
        return {'kind': 'wait', 'ms': 800};
      case ActionKind.send:
      case ActionKind.delete:
      case ActionKind.pay:
      case ActionKind.submit:
        // Explicit risky step: pressing Enter on the focused control,
        // with the label as context so the brain gate sees the risk.
        return {'kind': 'press', 'keys': 'enter', 'text': a.label};
      case ActionKind.screenshot:
        return {'kind': 'screenshot'};
      case ActionKind.find:
      case ActionKind.note:
        return {'kind': 'say', 'text': a.label};
    }
  }

  Future<ExecutionResult> _executeViaBrain(
    AgentAction action,
    AgentMode mode, {
    bool confirmedRisky = false,
    String? requestText,
  }) async {
    final uri = Uri.parse('$brainBaseUrl/v1/execute');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.write(
        jsonEncode({
          'mode': mode == AgentMode.dryRun ? 'dry-run' : mode.name,
          'actions': [_brainAction(action)],
          'confirmed_risky': confirmedRisky,
          if (requestText != null) 'text': requestText,
        }),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return ExecutionResult(
          ok: false,
          message:
              'Go brain replied HTTP ${response.statusCode} for "${action.label}". The step may not have run — check the brain log.',
        );
      }
      var message = 'Sent to Go brain.';
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map && decoded['results'] is List) {
          final results = decoded['results'] as List;
          if (results.isNotEmpty && results.first is Map) {
            final r = results.first as Map;
            final status = r['status'] as String? ?? '';
            final detail = r['detail'] as String?;
            if (detail != null && detail.isNotEmpty) message = detail;
            const okStatuses = {'executed', 'dry-run', 'guide'};
            if (!okStatuses.contains(status)) {
              return ExecutionResult(
                ok: false,
                message: detail ?? 'Go brain did not run this step ($status).',
              );
            }
            return ExecutionResult(ok: true, message: message);
          }
        }
      } on FormatException {
        // A plain-text 2xx reply is fine; keep the default message.
      }
      return ExecutionResult(ok: true, message: message);
    } on TimeoutException {
      return const ExecutionResult(
        ok: false,
        message: 'Go brain did not reply in time. The step may not have run.',
      );
    } on SocketException {
      return ExecutionResult(
        ok: false,
        message:
            'Go brain is not reachable at $brainBaseUrl — start it first, then try again. Nothing was executed.',
      );
    } finally {
      client.close(force: true);
    }
  }
}
