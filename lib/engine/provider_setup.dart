import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/action.dart';

/// Provider setup help (v1.0.0): a plain-language connection test,
/// model suggestions, and pre-flight validation for the setup
/// wizard and Provider settings.
///
/// The test is one `GET {baseUrl}/models` — the standard
/// OpenAI-compatible model list, which Ollama also serves at
/// `/v1/models`. It proves the address answers and the key (sent
/// only as the Authorization header to the address the user chose,
/// never logged) is accepted, spends no tokens, and returns the
/// provider's own model names to offer as suggestions. Demo never
/// touches the network. Every failure is a plain sentence saying
/// what to fix; nothing here pretends a broken setup works.
enum ProviderTestKind {
  /// Demo: offline by design, ready with no key and no network.
  demoReady,

  /// The provider answered and accepted the key.
  ok,

  /// Address/model missing or not a usable URL — no request sent.
  invalidInput,

  /// 401/403: key missing, wrong, or not allowed for this address.
  unauthorized,

  /// 404: something answered, but not an OpenAI-compatible API at
  /// that address (usually the base URL is missing `/v1`).
  notFound,

  /// Any other HTTP status (429, 5xx, …).
  httpError,

  /// Nothing answered at that address (connection refused / DNS).
  unreachable,

  /// Answered too slowly.
  timeout,

  /// Answered 200 but not with a model list we can read.
  unreadableReply,
}

class ProviderTestResult {
  const ProviderTestResult({
    required this.kind,
    this.httpStatus,
    this.models = const [],
    this.modelListed,
    this.detail,
  });

  final ProviderTestKind kind;
  final int? httpStatus;

  /// Model ids the provider itself listed (may be empty when the
  /// provider does not list models — that alone is not a failure).
  final List<String> models;

  /// Whether the configured model was in [models]; null when the
  /// provider listed none, so "unknown", never guessed.
  final bool? modelListed;

  /// Short plain detail for [ProviderTestKind.invalidInput].
  final String? detail;

  bool get isOk =>
      kind == ProviderTestKind.ok || kind == ProviderTestKind.demoReady;

  /// One plain sentence (EN/MM) saying what happened and, on
  /// failure, what to fix. Never contains the API key.
  String message(ProviderSettings settings, {required bool burmese}) {
    String pick(String en, String mm) => burmese ? mm : en;
    final base = settings.baseUrl.trim();
    final model = settings.model.trim();
    return switch (kind) {
      ProviderTestKind.demoReady => pick(
        'Demo (offline) is ready. No key, no internet, nothing '
            'leaves this device.',
        'Demo (offline) အဆင်သင့်ပါ။ key မလို၊ အင်တာနက် မလို၊ '
            'ဒီစက်က ဘာမှ မထွက်ပါ။',
      ),
      ProviderTestKind.ok => _okMessage(settings, pick, model),
      ProviderTestKind.invalidInput =>
        detail ??
            pick(
              'Check the base URL and model first — nothing was sent.',
              'Base URL နဲ့ model ကို အရင် စစ်ပါ — ဘာမှ မပို့ပါ။',
            ),
      ProviderTestKind.unauthorized => pick(
        'The provider answered but refused the key (HTTP '
            '$httpStatus). The API key is missing, wrong, or not '
            'allowed at $base. Paste the key again, or check it '
            'belongs to this provider. Nothing else was sent.',
        'Provider က ဖြေပေမယ့် key ကို ငြင်းပါတယ် (HTTP '
            '$httpStatus)။ API key မရှိတာ၊ မှားတာ၊ သို့မဟုတ် '
            '$base မှာ သုံးခွင့် မရှိတာ ဖြစ်နိုင်ပါတယ်။ key ကို '
            'ပြန်ကူးထည့်ပါ၊ သို့မဟုတ် ဒီ provider ရဲ့ key '
            'ဟုတ်မဟုတ် စစ်ပါ။ တခြား ဘာမှ မပို့ပါ။',
      ),
      ProviderTestKind.notFound => pick(
        'Something answered at $base, but there is no model list '
            'there (HTTP 404). The base URL is probably missing '
            '"/v1" at the end, or this is not an OpenAI-compatible '
            'address. Fix the base URL and test again.',
        '$base မှာ တစ်ခုခု ဖြေပေမယ့် model စာရင်း မရှိပါ '
            '(HTTP 404)။ Base URL အဆုံးမှာ "/v1" လိုနေတာ '
            'သို့မဟုတ် OpenAI-compatible လိပ်စာ မဟုတ်တာ '
            'ဖြစ်နိုင်ပါတယ်။ Base URL ကို ပြင်ပြီး ပြန်စမ်းပါ။',
      ),
      ProviderTestKind.httpError => pick(
        'The provider answered with HTTP $httpStatus, so the '
            'connection itself works but the provider refused or '
            'failed the request. '
            '${httpStatus == 429 ? 'That usually means too many requests or no credit left — wait a little or check your provider account. ' : 'Wait a little and test again, or check the provider status. '}'
            'Your settings were not changed.',
        'Provider က HTTP $httpStatus နဲ့ ဖြေပါတယ် — '
            'ချိတ်ဆက်မှု ရပေမယ့် provider က တောင်းဆိုချက်ကို '
            'ငြင်းတာ သို့မဟုတ် မအောင်မြင်တာပါ။ '
            '${httpStatus == 429 ? 'ပုံမှန်အားဖြင့် တောင်းဆိုချက် များလွန်းတာ သို့မဟုတ် credit ကုန်တာ ဖြစ်တတ်ပါတယ် — ခဏစောင့်ပါ သို့မဟုတ် provider account စစ်ပါ။ ' : 'ခဏစောင့်ပြီး ပြန်စမ်းပါ၊ သို့မဟုတ် provider အခြေအနေ စစ်ပါ။ '}'
            'ဆက်တင် မပြောင်းပါ။',
      ),
      ProviderTestKind.unreachable =>
        settings.kind == ProviderKind.ollama
            ? pick(
                'Could not reach Ollama at $base. Is Ollama running '
                    'on this device? Start Ollama, check the model '
                    'is downloaded ("ollama pull $model"), then test '
                    'again. Nothing was sent anywhere else.',
                '$base မှာ Ollama ကို မချိတ်နိုင်ပါ။ ဒီစက်မှာ '
                    'Ollama run နေလား? Ollama ကို စပါ၊ model '
                    'download လုပ်ထားလား စစ်ပါ '
                    '("ollama pull $model")၊ ပြီးရင် ပြန်စမ်းပါ။ '
                    'တခြားနေရာ ဘာမှ မပို့ပါ။',
              )
            : pick(
                'Could not reach $base. Check your internet '
                    'connection and that the base URL is spelled '
                    'right, then test again. Nothing was executed.',
                '$base ကို မချိတ်နိုင်ပါ။ အင်တာနက် ချိတ်ဆက်မှုနဲ့ '
                    'base URL စာလုံးပေါင်း မှန်မမှန် စစ်ပြီး '
                    'ပြန်စမ်းပါ။ ဘာမှ မလုပ်ပါ။',
              ),
      ProviderTestKind.timeout => pick(
        '$base took too long to answer. The provider may be busy '
            'or the connection slow — test again in a moment. '
            'Nothing was executed.',
        '$base က ဖြေဖို့ ကြာလွန်းပါတယ်။ Provider အလုပ်များတာ '
            'သို့မဟုတ် ချိတ်ဆက်မှု နှေးတာ ဖြစ်နိုင်ပါတယ် — '
            'ခဏနေ ပြန်စမ်းပါ။ ဘာမှ မလုပ်ပါ။',
      ),
      ProviderTestKind.unreadableReply => pick(
        '$base answered, but not with a model list this app can '
            'read, so it may not be an OpenAI-compatible address. '
            'Check the base URL ends with "/v1". Your settings '
            'were not changed.',
        '$base က ဖြေပေမယ့် ဒီ app ဖတ်နိုင်တဲ့ model စာရင်း '
            'မဟုတ်ပါ — OpenAI-compatible လိပ်စာ မဟုတ်နိုင်ပါ။ '
            'Base URL အဆုံးမှာ "/v1" ပါမပါ စစ်ပါ။ ဆက်တင် '
            'မပြောင်းပါ။',
      ),
    };
  }

  String _okMessage(
    ProviderSettings settings,
    String Function(String, String) pick,
    String model,
  ) {
    final listed = modelListed;
    final modelNote = listed == null
        ? pick(
            'The provider did not list its models, so check the '
                'model name "$model" yourself.',
            'Provider က model စာရင်း မပြလို့ model နာမည် '
                '"$model" ကို ကိုယ်တိုင် စစ်ပါ။',
          )
        : listed
        ? pick(
            'Model "$model" is in the provider\'s list.',
            'Model "$model" က provider စာရင်းထဲမှာ ရှိပါတယ်။',
          )
        : pick(
            'Careful: model "$model" is NOT in the provider\'s '
                'list — pick one of the suggested models below, '
                'or fix the name, or runs will fail.',
            'သတိထားပါ: model "$model" က provider စာရင်းထဲမှာ '
                'မရှိပါ — အောက်က အကြံပြုထားတဲ့ model တစ်ခု '
                'ရွေးပါ၊ သို့မဟုတ် နာမည် ပြင်ပါ၊ မဟုတ်ရင် '
                'run တွေ မအောင်မြင်ပါဘူး။',
          );
    return pick(
      'Connected. ${settings.baseUrl.trim()} answered and '
          'accepted the key. $modelNote',
      'ချိတ်ဆက်ပြီးပါပြီ။ ${settings.baseUrl.trim()} က ဖြေပြီး '
          'key ကို လက်ခံပါတယ်။ $modelNote',
    );
  }
}

/// One HTTP GET with headers, injectable so tests never touch the
/// network. Returns (statusCode, body).
typedef ProviderFetchFn =
    Future<(int, String)> Function(Uri uri, Map<String, String> headers);

class ProviderConnectionTester {
  ProviderConnectionTester({
    ProviderFetchFn? fetch,
    this.timeout = const Duration(seconds: 10),
  }) : _fetch = fetch ?? _httpGet;

  final ProviderFetchFn _fetch;
  final Duration timeout;

  static Future<(int, String)> _httpGet(
    Uri uri,
    Map<String, String> headers,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(uri);
      headers.forEach(request.headers.set);
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      return (response.statusCode, body);
    } finally {
      client.close(force: true);
    }
  }

  /// Well-known starting points offered as tappable suggestions.
  /// Suggestions only — any model name the provider offers can be
  /// typed, and a successful test replaces these with the
  /// provider's own list.
  static List<String> suggestedModels(ProviderKind kind) => switch (kind) {
    ProviderKind.demo => const [],
    ProviderKind.openAiCompatible => const [
      'gpt-4o-mini',
      'gpt-4o',
      'gpt-4.1-mini',
    ],
    ProviderKind.ollama => const [
      'llama3.1',
      'qwen2.5',
      'mistral',
      'gemma3',
      'phi4',
    ],
  };

  /// Plain pre-flight problems with [settings] (EN/MM), checked
  /// before any request is sent. Empty means ready to test/save.
  /// A missing key for an OpenAI-compatible provider is a warning
  /// the caller may show, not a blocker: some local servers need
  /// no key, and the test itself will say if one is required.
  static List<String> validate(
    ProviderSettings settings, {
    required bool burmese,
  }) {
    String pick(String en, String mm) => burmese ? mm : en;
    if (settings.kind == ProviderKind.demo) return const [];
    final problems = <String>[];
    final base = settings.baseUrl.trim();
    if (base.isEmpty) {
      problems.add(
        pick(
          'Base URL is empty. Add the provider address, for '
              'example https://api.openai.com/v1 — nothing was sent.',
          'Base URL အလွတ်ပါ။ Provider လိပ်စာ ထည့်ပါ၊ ဥပမာ '
              'https://api.openai.com/v1 — ဘာမှ မပို့ပါ။',
        ),
      );
    } else {
      final uri = Uri.tryParse(base);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        problems.add(
          pick(
            'That base URL does not look like a web address: '
                '"$base". It should start with https:// (or '
                'http://127.0.0.1 for Ollama on this device) — '
                'nothing was sent.',
            'Base URL က web လိပ်စာ မတူပါ: "$base"။ https:// '
                'နဲ့ စသင့်ပါတယ် (ဒီစက်က Ollama ဆို '
                'http://127.0.0.1) — ဘာမှ မပို့ပါ။',
          ),
        );
      }
    }
    if (settings.model.trim().isEmpty) {
      problems.add(
        pick(
          'Model is empty. Type a model name or tap a suggestion '
              'below — nothing was sent.',
          'Model အလွတ်ပါ။ Model နာမည် ရိုက်ပါ သို့မဟုတ် '
              'အောက်က အကြံပြုချက် နှိပ်ပါ — ဘာမှ မပို့ပါ။',
        ),
      );
    }
    return problems;
  }

  /// True when the key would travel over plain http to somewhere
  /// other than this device — worth one plain warning line.
  static bool sendsKeyInClear(ProviderSettings settings) {
    if (settings.apiKey.trim().isEmpty) return false;
    final uri = Uri.tryParse(settings.baseUrl.trim());
    if (uri == null || uri.scheme != 'http') return false;
    const localHosts = {'127.0.0.1', 'localhost', '::1'};
    return !localHosts.contains(uri.host.toLowerCase());
  }

  /// Parses an OpenAI-compatible `/models` reply into model ids.
  /// Returns null when the body is not that shape at all.
  static List<String>? parseModels(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final data = decoded['data'];
    if (data is! List) return null;
    final models = <String>[];
    for (final entry in data) {
      if (entry is Map && entry['id'] is String) {
        final id = (entry['id'] as String).trim();
        if (id.isNotEmpty && !models.contains(id)) models.add(id);
      }
    }
    models.sort();
    return models;
  }

  /// Runs the test. Never throws: every outcome is a
  /// [ProviderTestResult] with a plain message.
  Future<ProviderTestResult> test(
    ProviderSettings settings, {
    required bool burmese,
  }) async {
    if (settings.kind == ProviderKind.demo) {
      return const ProviderTestResult(kind: ProviderTestKind.demoReady);
    }
    final problems = validate(settings, burmese: burmese);
    if (problems.isNotEmpty) {
      return ProviderTestResult(
        kind: ProviderTestKind.invalidInput,
        detail: problems.join(' '),
      );
    }
    final base = settings.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/models');
    final headers = <String, String>{
      if (settings.apiKey.trim().isNotEmpty)
        HttpHeaders.authorizationHeader: 'Bearer ${settings.apiKey.trim()}',
    };
    try {
      final (statusCode, body) = await _fetch(uri, headers).timeout(timeout);
      if (statusCode == 401 || statusCode == 403) {
        return ProviderTestResult(
          kind: ProviderTestKind.unauthorized,
          httpStatus: statusCode,
        );
      }
      if (statusCode == 404) {
        return ProviderTestResult(
          kind: ProviderTestKind.notFound,
          httpStatus: statusCode,
        );
      }
      if (statusCode < 200 || statusCode >= 300) {
        return ProviderTestResult(
          kind: ProviderTestKind.httpError,
          httpStatus: statusCode,
        );
      }
      final models = parseModels(body);
      if (models == null) {
        return ProviderTestResult(
          kind: ProviderTestKind.unreadableReply,
          httpStatus: statusCode,
        );
      }
      return ProviderTestResult(
        kind: ProviderTestKind.ok,
        httpStatus: statusCode,
        models: models,
        modelListed: models.isEmpty
            ? null
            : models.contains(settings.model.trim()),
      );
    } on TimeoutException {
      return const ProviderTestResult(kind: ProviderTestKind.timeout);
    } on SocketException {
      return const ProviderTestResult(kind: ProviderTestKind.unreachable);
    } on HttpException {
      return const ProviderTestResult(kind: ProviderTestKind.unreachable);
    } on HandshakeException {
      // TLS failure: the address answered but the secure
      // connection could not be verified — say so via the
      // unreadable-reply wording would be wrong, so reuse
      // unreachable with no status; the message tells the user
      // to check the address.
      return const ProviderTestResult(kind: ProviderTestKind.unreachable);
    }
  }
}
