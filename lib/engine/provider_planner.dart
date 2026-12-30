import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/action.dart';
import '../models/screen_frame.dart';
import 'command_line_parser.dart';
import 'demo_planner.dart';

class ProviderException implements Exception {
  ProviderException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _HttpStatusException implements Exception {
  _HttpStatusException(this.statusCode);
  final int statusCode;
}

/// Turns a request into a plan using the chosen provider.
///
/// - Demo: offline rules, nothing leaves the device. A screen frame is
///   never captured or sent for Demo (the UI enforces this too).
/// - OpenAI-compatible / Ollama: POSTs to `{baseUrl}/chat/completions`
///   and asks for one command per line, then parses those lines.
///   Only the request text is sent, plus — only when the user attached a
///   screen frame, turned on "Send screen to model", and tapped Run —
///   that one PNG as an OpenAI-compatible vision `image_url` part.
///   If the provider rejects the image, planning retries once text-only
///   and reports that through `onNote`. The API key is used for the
///   Authorization header only; it is never logged.
class ProviderPlanner {
  const ProviderPlanner();

  static const systemPrompt =
      'You plan small on-screen actions for a phone/desktop agent. '
      'Reply with ONE command per line and nothing else. '
      'Allowed commands: "open: <app>", "click: <target>", '
      '"click at <x>, <y>", "type: <text>", "press: <keys>", '
      '"scroll down", "scroll up", "next tab", "zoom in", "zoom out", '
      '"back", "home", "wait", "send", "delete", "pay", "submit". '
      'Never plan typing a password. Keep the plan under 12 lines.';

  static const visionSystemSuffix =
      ' A screenshot of the user\'s current screen is attached; use it to '
      'choose targets, and give click coordinates as "click at <x>, <y>" '
      'in image pixels when you can see the target.';

  /// Pure request-body builder (unit-tested). With [screen] the user
  /// message becomes OpenAI-compatible content parts: text + image_url
  /// data URI. Without it, plain text exactly as in v0.1.0.
  static Map<String, Object?> buildRequestBody({
    required String model,
    required String request,
    ScreenFrame? screen,
  }) {
    return {
      'model': model,
      'temperature': 0,
      'messages': [
        {
          'role': 'system',
          'content': screen == null
              ? systemPrompt
              : systemPrompt + visionSystemSuffix,
        },
        {
          'role': 'user',
          'content': screen == null
              ? request
              : [
                  {'type': 'text', 'text': request},
                  {
                    'type': 'image_url',
                    'image_url': {
                      'url':
                          'data:image/png;base64,'
                          '${base64Encode(screen.pngBytes)}',
                    },
                  },
                ],
        },
      ],
    };
  }

  Future<List<AgentAction>> plan(
    String request,
    ProviderSettings settings, {
    ScreenFrame? screen,
    void Function(String note)? onNote,
  }) async {
    if (settings.kind == ProviderKind.demo) {
      // Demo never sends anything, screen included.
      return const DemoPlanner().plan(request);
    }
    final base = settings.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) {
      throw ProviderException(
        'No base URL set. Open Provider settings and add one.',
      );
    }
    if (settings.model.trim().isEmpty) {
      throw ProviderException(
        'No model set. Open Provider settings and add one.',
      );
    }
    final uri = Uri.tryParse('$base/chat/completions');
    if (uri == null || !uri.hasScheme) {
      throw ProviderException('That base URL does not look valid: "$base"');
    }

    try {
      final content = await _postPlan(
        uri,
        settings,
        buildRequestBody(
          model: settings.model.trim(),
          request: request,
          screen: screen,
        ),
      );
      return _parsePlan(content);
    } on _HttpStatusException catch (e) {
      if (screen == null) {
        throw ProviderException(
          'Provider replied HTTP ${e.statusCode}. '
          'Check the base URL, model and API key in Settings. '
          'Nothing was executed.',
        );
      }
      // The model/endpoint likely cannot take images: retry text-only
      // once and say so plainly instead of failing the whole run.
      onNote?.call(
        'Provider replied HTTP ${e.statusCode} with the screen attached '
        '(this model may not accept images), so the request was retried '
        'text-only. The screen image was not used.',
      );
      try {
        final content = await _postPlan(
          uri,
          settings,
          buildRequestBody(model: settings.model.trim(), request: request),
        );
        return _parsePlan(content);
      } on _HttpStatusException catch (retryError) {
        throw ProviderException(
          'Provider replied HTTP ${retryError.statusCode} even without '
          'the screen. Check the base URL, model and API key in '
          'Settings. Nothing was executed.',
        );
      } on ProviderException {
        rethrow;
      } on TimeoutException {
        throw ProviderException(
          'Provider took too long to reply. Nothing was executed.',
        );
      } on SocketException {
        throw ProviderException(_unreachableMessage(settings, base));
      } on FormatException {
        throw ProviderException(
          'Provider reply was not valid JSON. Nothing was executed.',
        );
      }
    } on ProviderException {
      rethrow;
    } on TimeoutException {
      throw ProviderException(
        'Provider took too long to reply. Nothing was executed.',
      );
    } on SocketException {
      throw ProviderException(_unreachableMessage(settings, base));
    } on FormatException {
      throw ProviderException(
        'Provider reply was not valid JSON. Nothing was executed.',
      );
    }
  }

  String _unreachableMessage(ProviderSettings settings, String base) =>
      settings.kind == ProviderKind.ollama
      ? 'Could not reach Ollama at $base. Is Ollama running on this device? Nothing was executed.'
      : 'Could not reach the provider at $base. Check your connection and base URL. Nothing was executed.';

  List<AgentAction> _parsePlan(String? content) {
    if (content == null || content.trim().isEmpty) {
      throw ProviderException(
        'Provider replied, but with no plan text. Nothing was executed.',
      );
    }
    final actions = const CommandLineParser().parse(content);
    if (actions.isEmpty) {
      throw ProviderException(
        'Provider plan had no usable commands. Nothing was executed.',
      );
    }
    return actions;
  }

  Future<String?> _postPlan(
    Uri uri,
    ProviderSettings settings,
    Map<String, Object?> body,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final httpRequest = await client.postUrl(uri);
      httpRequest.headers.contentType = ContentType.json;
      if (settings.apiKey.trim().isNotEmpty) {
        httpRequest.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer ${settings.apiKey.trim()}',
        );
      }
      httpRequest.write(jsonEncode(body));
      final response = await httpRequest.close().timeout(
        const Duration(seconds: 60),
      );
      final responseBody = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw _HttpStatusException(response.statusCode);
      }
      return _extractContent(jsonDecode(responseBody));
    } finally {
      client.close(force: true);
    }
  }

  String? _extractContent(Object? decoded) {
    if (decoded is! Map) return null;
    final choices = decoded['choices'];
    if (choices is! List || choices.isEmpty) return null;
    final first = choices.first;
    if (first is! Map) return null;
    final message = first['message'];
    if (message is Map && message['content'] is String) {
      return message['content'] as String;
    }
    if (first['text'] is String) return first['text'] as String;
    return null;
  }
}
