import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/action.dart';
import 'command_line_parser.dart';
import 'demo_planner.dart';

class ProviderException implements Exception {
  ProviderException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Turns a request into a plan using the chosen provider.
///
/// - Demo: offline rules, nothing leaves the device.
/// - OpenAI-compatible / Ollama: POSTs to `{baseUrl}/chat/completions`
///   and asks for one command per line, then parses those lines.
///   Only the request text is sent — no screenshot is captured or sent
///   by this app in v0.1.0. The API key is used for the Authorization
///   header only; it is never logged or stored.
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

  Future<List<AgentAction>> plan(
    String request,
    ProviderSettings settings,
  ) async {
    if (settings.kind == ProviderKind.demo) {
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
      httpRequest.write(
        jsonEncode({
          'model': settings.model.trim(),
          'temperature': 0,
          'messages': [
            {'role': 'system', 'content': systemPrompt},
            {'role': 'user', 'content': request},
          ],
        }),
      );
      final response = await httpRequest.close().timeout(
        const Duration(seconds: 60),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ProviderException(
          'Provider replied HTTP ${response.statusCode}. '
          'Check the base URL, model and API key in Settings. '
          'Nothing was executed.',
        );
      }
      final decoded = jsonDecode(body);
      final content = _extractContent(decoded);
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
    } on ProviderException {
      rethrow;
    } on TimeoutException {
      throw ProviderException(
        'Provider took too long to reply. Nothing was executed.',
      );
    } on SocketException {
      throw ProviderException(
        settings.kind == ProviderKind.ollama
            ? 'Could not reach Ollama at $base. Is Ollama running on this device? Nothing was executed.'
            : 'Could not reach the provider at $base. Check your connection and base URL. Nothing was executed.',
      );
    } on FormatException {
      throw ProviderException(
        'Provider reply was not valid JSON. Nothing was executed.',
      );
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
