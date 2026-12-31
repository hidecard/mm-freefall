import 'dart:async';

import 'package:flutter/services.dart';

import 'platform_capabilities.dart';

/// Push-to-talk voice input (v0.2.0: real recognition).
///
/// Native contract:
/// - MethodChannel `mm_freefall/voice`: `start` with `{locale: 'my-MM'}`,
///   `stop`, `isAvailable`.
/// - EventChannel `mm_freefall/voice_events`: maps like
///   `{type: 'partial'|'final'|'error'|'started'|'stopped', text, code,
///   message}`.
///
/// Android uses the system SpeechRecognizer and macOS uses
/// SFSpeechRecognizer; both may send audio to the platform speech service
/// depending on the device — the UI says so plainly. Windows, Linux and
/// iOS have no native recognizer wired, so [start] explains that plainly
/// (per [PlatformCapabilities]) and the user types. No transcription is
/// ever faked.
enum VoiceEventType { started, partial, finalResult, error, stopped }

class VoiceEvent {
  const VoiceEvent(this.type, {this.text = '', this.code, this.message});

  final VoiceEventType type;
  final String text;
  final String? code;
  final String? message;

  /// Parses one raw event from the platform channel. Unknown shapes become
  /// an error event rather than being silently dropped.
  static VoiceEvent parse(Object? raw) {
    if (raw is Map) {
      final type = raw['type']?.toString();
      final text = raw['text']?.toString() ?? '';
      final code = raw['code']?.toString();
      final message = raw['message']?.toString();
      return switch (type) {
        'started' => const VoiceEvent(VoiceEventType.started),
        'partial' => VoiceEvent(VoiceEventType.partial, text: text),
        'final' => VoiceEvent(VoiceEventType.finalResult, text: text),
        'stopped' => const VoiceEvent(VoiceEventType.stopped),
        'error' => VoiceEvent(
          VoiceEventType.error,
          text: text,
          code: code,
          message: message,
        ),
        _ => VoiceEvent(
          VoiceEventType.error,
          code: 'BAD_EVENT',
          message: 'Voice recognizer sent an unknown event ($type).',
        ),
      };
    }
    return const VoiceEvent(
      VoiceEventType.error,
      code: 'BAD_EVENT',
      message: 'Voice recognizer sent an unreadable event.',
    );
  }
}

/// Pure transcript state, kept separate from the channels so it is easy
/// to unit-test: partials replace the live text, a final result settles
/// it, errors stop listening without wiping what was heard.
class VoiceTranscript {
  String liveText = '';
  String finalText = '';
  bool listening = false;
  String? errorCode;
  String? errorMessage;

  /// The text to show in the ask field right now.
  String get displayText => listening ? liveText : finalText;

  void apply(VoiceEvent event) {
    switch (event.type) {
      case VoiceEventType.started:
        listening = true;
        liveText = '';
        errorCode = null;
        errorMessage = null;
      case VoiceEventType.partial:
        listening = true;
        if (event.text.isNotEmpty) liveText = event.text;
      case VoiceEventType.finalResult:
        listening = false;
        finalText = event.text.trim().isNotEmpty
            ? event.text.trim()
            : liveText.trim();
        liveText = finalText;
      case VoiceEventType.error:
        listening = false;
        errorCode = event.code;
        errorMessage = event.message;
        // Keep whatever partial text was heard so the user can fix it.
        if (liveText.trim().isNotEmpty) finalText = liveText.trim();
      case VoiceEventType.stopped:
        listening = false;
        if (finalText.isEmpty && liveText.trim().isNotEmpty) {
          finalText = liveText.trim();
        }
    }
  }

  void reset() {
    liveText = '';
    finalText = '';
    listening = false;
    errorCode = null;
    errorMessage = null;
  }
}

/// Outcome of asking the native side to start listening.
class VoiceStartResult {
  const VoiceStartResult({required this.ok, this.code, this.message});
  final bool ok;
  final String? code;
  final String? message;
}

class VoiceInput {
  VoiceInput({
    MethodChannel? channel,
    EventChannel? eventChannel,
    bool? nativeSupported,
    PlatformCapabilities? capabilities,
  }) : _channel = channel ?? const MethodChannel('mm_freefall/voice'),
       _eventChannel =
           eventChannel ?? const EventChannel('mm_freefall/voice_events'),
       capabilities = capabilities ?? PlatformCapabilities.current(),
       _nativeSupported =
           nativeSupported ??
           (capabilities ?? PlatformCapabilities.current()).voiceNativeWired;

  final MethodChannel _channel;
  final EventChannel _eventChannel;
  final bool _nativeSupported;

  /// The platform capability matrix this instance follows.
  final PlatformCapabilities capabilities;

  /// True on platforms with a native recognizer wired (Android, macOS).
  bool get nativeSupported => _nativeSupported;

  static const windowsMessage =
      'Voice input is not available on Windows in this version — '
      'type your request instead. Nothing was recorded.';

  static const linuxMessage =
      'Voice input is not available on Linux in this version — '
      'type your request instead. Nothing was recorded.';

  static const iosMessage =
      'Voice input is not available on iOS in this version — '
      'type your request instead. Nothing was recorded.';

  static const notWiredMessage =
      'Voice input is not available on this platform yet — type instead. '
      'Your words were not recorded or sent anywhere.';

  /// The recognition locale follows the UI language toggle:
  /// Burmese UI listens in Burmese, English UI in English.
  static String localeFor({required bool burmese}) =>
      burmese ? 'my-MM' : 'en-US';

  Stream<VoiceEvent> get events async* {
    try {
      await for (final raw in _eventChannel.receiveBroadcastStream()) {
        yield VoiceEvent.parse(raw);
      }
    } on PlatformException catch (e) {
      yield VoiceEvent(
        VoiceEventType.error,
        code: e.code,
        message: e.message ?? 'Voice channel error (${e.code}).',
      );
    } on MissingPluginException {
      yield const VoiceEvent(
        VoiceEventType.error,
        code: 'NOT_WIRED',
        message: notWiredMessage,
      );
    }
  }

  Future<bool> isAvailable() async {
    if (!_nativeSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Starts listening in [locale] (e.g. 'my-MM' or 'en-US'). Partial and
  /// final transcripts arrive on [events]; this only reports whether
  /// listening actually started.
  Future<VoiceStartResult> start(String locale) async {
    if (!_nativeSupported) {
      return VoiceStartResult(
        ok: false,
        code: 'UNSUPPORTED_PLATFORM',
        message: capabilities.voiceUnavailableMessage(burmese: false),
      );
    }
    try {
      await _channel.invokeMethod<void>('start', {'locale': locale});
      return const VoiceStartResult(ok: true);
    } on MissingPluginException {
      return const VoiceStartResult(
        ok: false,
        code: 'NOT_WIRED',
        message: notWiredMessage,
      );
    } on PlatformException catch (e) {
      return VoiceStartResult(
        ok: false,
        code: e.code,
        message: e.message ?? 'Voice input could not start (${e.code}).',
      );
    }
  }

  Future<void> stop() async {
    if (!_nativeSupported) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Nothing native to stop.
    } on PlatformException {
      // Stopping is best-effort; the UI state is reset by the caller.
    }
  }

  /// Plain-language explanation of a native error code, EN/MM.
  static String friendlyError(
    String? code, {
    required bool burmese,
    String? nativeMessage,
  }) {
    String pick(String en, String mm) => burmese ? mm : en;
    return switch (code) {
      'PERMISSION_DENIED' => pick(
        'Microphone permission was denied, so voice input cannot run. '
            'Allow the microphone for Mm Freefall, or type instead.',
        'မိုက်ခရိုဖုန်း ခွင့်ပြုချက် မပေးထားလို့ အသံနဲ့ ပြောလို့ မရပါ။ '
            'Mm Freefall အတွက် မိုက်ခရိုဖုန်း ခွင့်ပြုပါ၊ သို့မဟုတ် ရိုက်ပါ။',
      ),
      'UNAVAILABLE' || 'NOT_WIRED' || 'UNSUPPORTED_PLATFORM' => pick(
        nativeMessage ?? notWiredMessage,
        'ဒီစက်မှာ အသံမှတ်သားမှု မရသေးပါ — ရိုက်ပြီး ပြောပါ။ '
        'အသံကို မှတ်တမ်းတင်ခြင်း၊ ပို့ခြင်း မလုပ်ပါ။',
      ),
      'NO_SPEECH' || 'SPEECH_TIMEOUT' => pick(
        'No speech was heard. Hold Talk and speak, or type instead.',
        'အသံ မကြားရပါ။ Talk ကို ဖိပြီး ပြောပါ၊ သို့မဟုတ် ရိုက်ပါ။',
      ),
      'NETWORK' => pick(
        'The speech service could not be reached. Check the connection, '
            'or type instead.',
        'အသံဝန်ဆောင်မှုဆီ မရောက်ပါ။ အင်တာနက် စစ်ပါ၊ သို့မဟုတ် ရိုက်ပါ။',
      ),
      'LANGUAGE_UNAVAILABLE' => pick(
        'That language is not available for voice input on this device. '
            'Try the other UI language, or type instead.',
        'ဒီစက်မှာ အဲဒီဘာသာစကား အသံထည့်လို့ မရပါ။ '
            'တခြား UI ဘာသာ စမ်းပါ၊ သို့မဟုတ် ရိုက်ပါ။',
      ),
      _ => pick(
        nativeMessage ?? 'Voice input stopped with an error. Type instead.',
        'အသံထည့်တာ အမှားနဲ့ ရပ်သွားပါတယ်။ ရိုက်ပြီး ပြောပါ။',
      ),
    };
  }
}
