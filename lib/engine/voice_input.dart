import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'platform_capabilities.dart';

/// Push-to-talk voice input.
///
/// Two real routes, per [PlatformCapabilities]:
///
/// - Android / macOS (native recognizer): MethodChannel
///   `mm_freefall/voice` `start {locale}` / `stop` / `isAvailable`,
///   EventChannel `mm_freefall/voice_events` with partial + final
///   transcripts. The platform speech service may process the audio
///   depending on the device — the UI says so plainly.
/// - Windows (v0.7.0, via brain whisper): the runner records the
///   microphone with Win32 waveIn to a temp WAV (16 kHz mono 16-bit)
///   behind the same MethodChannel (`start` / `stop` returns
///   `{path, ...}` / `cancel` / `isAvailable`). On stop, Dart reads
///   the WAV, deletes the temp file, and POSTs it to the local Go
///   brain's `/v1/transcribe`, which forwards it only to a whisper
///   server on this same machine. There are no partials on this
///   route: a `transcribing` event, then one final (or a plain
///   error when the brain/whisper/mic is missing). The final text
///   fills the ask field; nothing ever auto-runs.
///
/// Linux and iOS have no recognizer wired, so [start] explains that
/// plainly and the user types. No transcription is ever faked.
enum VoiceEventType {
  started,
  partial,
  finalResult,
  error,
  stopped,

  /// Windows route only: recording stopped, local whisper is working.
  transcribing,
}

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
        'transcribing' => const VoiceEvent(VoiceEventType.transcribing),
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
  bool transcribing = false;
  String? errorCode;
  String? errorMessage;

  /// The text to show in the ask field right now.
  String get displayText => listening ? liveText : finalText;

  void apply(VoiceEvent event) {
    switch (event.type) {
      case VoiceEventType.started:
        listening = true;
        transcribing = false;
        liveText = '';
        errorCode = null;
        errorMessage = null;
      case VoiceEventType.partial:
        listening = true;
        if (event.text.isNotEmpty) liveText = event.text;
      case VoiceEventType.transcribing:
        listening = false;
        transcribing = true;
      case VoiceEventType.finalResult:
        listening = false;
        transcribing = false;
        finalText = event.text.trim().isNotEmpty
            ? event.text.trim()
            : liveText.trim();
        liveText = finalText;
      case VoiceEventType.error:
        listening = false;
        transcribing = false;
        errorCode = event.code;
        errorMessage = event.message;
        // Keep whatever partial text was heard so the user can fix it.
        if (liveText.trim().isNotEmpty) finalText = liveText.trim();
      case VoiceEventType.stopped:
        listening = false;
        transcribing = false;
        if (finalText.isEmpty && liveText.trim().isNotEmpty) {
          finalText = liveText.trim();
        }
    }
  }

  void reset() {
    liveText = '';
    finalText = '';
    listening = false;
    transcribing = false;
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

/// A transcription failure with a stable code for [VoiceInput.friendlyError].
class TranscribeException implements Exception {
  TranscribeException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}

/// Sends one WAV to the brain and returns the transcript text.
/// Injectable so tests never need a brain or whisper.
typedef TranscribeFn =
    Future<String> Function(Uint8List wavBytes, String language);

class VoiceInput {
  VoiceInput({
    MethodChannel? channel,
    EventChannel? eventChannel,
    bool? nativeSupported,
    bool? viaBrainWhisper,
    PlatformCapabilities? capabilities,
    this.brainBaseUrl = 'http://127.0.0.1:8765',
    TranscribeFn? transcribe,
  }) : _channel = channel ?? const MethodChannel('mm_freefall/voice'),
       _eventChannel =
           eventChannel ?? const EventChannel('mm_freefall/voice_events'),
       capabilities = capabilities ?? PlatformCapabilities.current(),
       _nativeSupported =
           nativeSupported ??
           (capabilities ?? PlatformCapabilities.current()).voiceNativeWired,
       _viaBrainWhisper =
           viaBrainWhisper ??
           (capabilities ?? PlatformCapabilities.current())
               .voiceViaBrainWhisper,
       _transcribeOverride = transcribe;

  final MethodChannel _channel;
  final EventChannel _eventChannel;
  final bool _nativeSupported;
  final bool _viaBrainWhisper;
  final TranscribeFn? _transcribeOverride;

  /// Local Go brain base URL for the Windows whisper route.
  final String brainBaseUrl;

  /// The platform capability matrix this instance follows.
  final PlatformCapabilities capabilities;

  /// True with a native recognizer wired (Android, macOS).
  bool get nativeSupported => _nativeSupported;

  /// True on the Windows record-then-local-whisper route.
  bool get viaBrainWhisper => _viaBrainWhisper;

  /// True when Talk can really listen here, by either route.
  bool get supported => _nativeSupported || _viaBrainWhisper;

  // Windows recording state (the native route keeps its own).
  bool _recording = false;
  bool _transcribing = false;
  String _locale = 'en-US';
  final _localEvents = StreamController<VoiceEvent>.broadcast();

  bool get recording => _recording;
  bool get transcribing => _transcribing;

  static const windowsMessage =
      'Windows voice records the microphone and transcribes it with '
      'a local whisper server through the Go brain (127.0.0.1:8765). '
      'Start the brain and whisper first, or type instead. '
      'Audio never leaves this machine.';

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

  /// Brain `/v1/transcribe` language for a UI locale: 'my' or 'en'.
  static String languageForLocale(String locale) =>
      locale.toLowerCase().startsWith('my') ? 'my' : 'en';

  Stream<VoiceEvent> get events {
    if (_viaBrainWhisper && !_nativeSupported) {
      // Windows has no native event channel; started / transcribing /
      // final / error are produced here around the recording.
      return _localEvents.stream;
    }
    return _nativeEvents();
  }

  Stream<VoiceEvent> _nativeEvents() async* {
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
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Starts listening in [locale] (e.g. 'my-MM' or 'en-US'). Partial and
  /// final transcripts arrive on [events] (Windows: final only, after
  /// [stop]); this only reports whether listening actually started.
  Future<VoiceStartResult> start(String locale) async {
    if (!supported) {
      return VoiceStartResult(
        ok: false,
        code: 'UNSUPPORTED_PLATFORM',
        message: capabilities.voiceUnavailableMessage(burmese: false),
      );
    }
    if (_recording || _transcribing) {
      return const VoiceStartResult(
        ok: false,
        code: 'BUSY',
        message:
            'Voice input is already busy. Wait for it to finish, '
            'or type instead.',
      );
    }
    _locale = locale;
    try {
      await _channel.invokeMethod<void>('start', {
        'locale': locale,
        if (_viaBrainWhisper) ...{
          'sampleRate': 16000,
          'channels': 1,
          'bitsPerSample': 16,
        },
      });
      if (_viaBrainWhisper) {
        _recording = true;
        _localEvents.add(const VoiceEvent(VoiceEventType.started));
      }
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

  /// Stops listening. Native route: the recognizer still delivers its
  /// final on [events]. Windows route: stops the recording, sends the
  /// WAV to the brain's local whisper, and emits transcribing, then
  /// final or a plain error. The final only fills the ask field.
  Future<void> stop() async {
    if (_viaBrainWhisper && !_nativeSupported) {
      await _stopAndTranscribe();
      return;
    }
    if (!_nativeSupported) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Nothing native to stop.
    } on PlatformException {
      // Stopping is best-effort; the UI state is reset by the caller.
    }
  }

  /// Discards the current listening without transcribing (Windows:
  /// the recording is dropped, nothing is sent anywhere). On the
  /// native route this is the same best-effort stop as before.
  Future<void> cancel() async {
    if (_viaBrainWhisper && !_nativeSupported) {
      if (!_recording) return;
      _recording = false;
      try {
        await _channel.invokeMethod<void>('cancel');
      } on MissingPluginException {
        // Nothing native to cancel.
      } on PlatformException {
        // Best-effort; the recording is abandoned either way.
      }
      _localEvents.add(const VoiceEvent(VoiceEventType.stopped));
      return;
    }
    await stop();
  }

  Future<void> _stopAndTranscribe() async {
    if (!_recording || _transcribing) return;
    _recording = false;
    final Object? result;
    try {
      result = await _channel.invokeMethod<Object?>('stop');
    } on MissingPluginException {
      _emitError('NOT_WIRED', notWiredMessage);
      return;
    } on PlatformException catch (e) {
      _emitError(e.code, e.message ?? 'Recording could not stop (${e.code}).');
      return;
    }
    final path = result is Map ? result['path']?.toString() : null;
    final truncated = result is Map && result['truncated'] == true;
    if (path == null || path.isEmpty) {
      _emitError(
        'NO_RECORDING',
        'The microphone recording produced no audio file. '
            'Nothing was sent anywhere — type instead.',
      );
      return;
    }
    _transcribing = true;
    _localEvents.add(const VoiceEvent(VoiceEventType.transcribing));
    try {
      final file = File(path);
      final wav = await file.readAsBytes();
      // The temp recording is deleted as soon as it is read, before
      // any network step, so audio never lingers on disk.
      try {
        await file.delete();
      } on FileSystemException {
        // Best-effort cleanup; transcription still proceeds.
      }
      if (!isWavBytes(wav)) {
        throw TranscribeException(
          'BAD_RECORDING',
          'The microphone recording was not a usable WAV file. '
              'Nothing was sent anywhere — type instead.',
        );
      }
      final text = await (_transcribeOverride ?? _transcribeViaBrain)(
        wav,
        languageForLocale(_locale),
      );
      if (text.trim().isEmpty) {
        _emitError(
          'NO_SPEECH',
          'Local whisper heard no speech in that recording. '
              'Hold Talk and speak, or type instead.',
        );
      } else {
        _localEvents.add(
          VoiceEvent(
            VoiceEventType.finalResult,
            text: text.trim(),
            // Native recording caps at 120 s; say so, never silently.
            message: truncated
                ? 'The recording was capped at 2 minutes; only the '
                      'first part was transcribed.'
                : null,
          ),
        );
      }
    } on TranscribeException catch (e) {
      _emitError(e.code, e.message);
    } on FileSystemException {
      _emitError(
        'NO_RECORDING',
        'The microphone recording could not be read back. '
            'Nothing was sent anywhere — type instead.',
      );
    } finally {
      _transcribing = false;
    }
  }

  void _emitError(String code, String message) {
    _localEvents.add(
      VoiceEvent(VoiceEventType.error, code: code, message: message),
    );
  }

  /// RIFF/WAVE header check, so a truncated or wrong file is refused
  /// before it is sent to the brain.
  static bool isWavBytes(Uint8List bytes) =>
      bytes.length > 44 &&
      bytes[0] == 0x52 && // R
      bytes[1] == 0x49 && // I
      bytes[2] == 0x46 && // F
      bytes[3] == 0x46 && // F
      bytes[8] == 0x57 && // W
      bytes[9] == 0x41 && // A
      bytes[10] == 0x56 && // V
      bytes[11] == 0x45; // E

  /// Brain request body for one WAV (unit-tested shape).
  static Map<String, String> transcribeRequestBody(
    Uint8List wavBytes,
    String language,
  ) => {
    'audio_base64': base64Encode(wavBytes),
    'format': 'wav',
    'language': language,
  };

  /// Parses the brain's `/v1/transcribe` reply. Throws
  /// [TranscribeException] with a plain message on any failure —
  /// including the brain's own `{"error": ...}` reason, e.g. when no
  /// local whisper server is running.
  static String parseTranscribeResponse(int statusCode, String body) {
    if (statusCode < 200 || statusCode >= 300) {
      String? brainError;
      try {
        final decoded = jsonDecode(body);
        if (decoded is Map && decoded['error'] is String) {
          final text = (decoded['error'] as String).trim();
          if (text.isNotEmpty) brainError = text;
        }
      } on FormatException {
        // Fall through to the status message.
      }
      final whisperMissing =
          statusCode == 502 ||
          (brainError?.toLowerCase().contains('whisper') ?? false);
      throw TranscribeException(
        whisperMissing ? 'WHISPER_UNAVAILABLE' : 'BRAIN_HTTP',
        brainError == null
            ? 'The Go brain could not transcribe the recording '
                  '(HTTP $statusCode). Type instead.'
            : 'The Go brain could not transcribe the recording: '
                  '$brainError',
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException {
      throw TranscribeException(
        'BRAIN_BAD_REPLY',
        'The Go brain transcription reply was not understood. '
            'Type instead.',
      );
    }
    if (decoded is Map && decoded['text'] is String) {
      return (decoded['text'] as String).trim();
    }
    throw TranscribeException(
      'BRAIN_BAD_REPLY',
      'The Go brain transcription reply had no text. Type instead.',
    );
  }

  Future<String> _transcribeViaBrain(
    Uint8List wavBytes,
    String language,
  ) async {
    final uri = Uri.parse('$brainBaseUrl/v1/transcribe');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(transcribeRequestBody(wavBytes, language)));
      // Local whisper on CPU can take a while for a long recording;
      // the brain itself allows up to 180 s.
      final response = await request.close().timeout(
        const Duration(seconds: 170),
      );
      final body = await response.transform(utf8.decoder).join();
      return parseTranscribeResponse(response.statusCode, body);
    } on TranscribeException {
      rethrow;
    } on TimeoutException {
      throw TranscribeException(
        'WHISPER_TIMEOUT',
        'Local whisper did not reply in time. Try a shorter '
            'recording, or type instead.',
      );
    } on SocketException {
      throw TranscribeException(
        'BRAIN_UNREACHABLE',
        'The Go brain is not reachable at $brainBaseUrl — start it '
            'first (it forwards the audio only to a whisper server on '
            'this machine), then hold Talk again. Or type instead.',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Plain-language explanation of a voice error code, EN/MM.
  static String friendlyError(
    String? code, {
    required bool burmese,
    String? nativeMessage,
  }) {
    String pick(String en, String mm) => burmese ? mm : en;
    return switch (code) {
      'PERMISSION_DENIED' || 'MIC_UNAVAILABLE' || 'NO_MIC' => pick(
        'Microphone permission was denied, or no microphone was '
            'found, so voice input cannot run. On Windows check '
            'Settings > Privacy & security > Microphone and allow '
            'Mm Freefall, or type instead. Nothing was recorded.',
        'မိုက်ခရိုဖုန်းကို ဖွင့်လို့ မရပါ — ခွင့်ပြုချက် မပေးထားတာ '
            'သို့မဟုတ် မိုက်ခရိုဖုန်း မရှိတာ ဖြစ်နိုင်ပါတယ်။ Windows မှာ '
            'Settings > Privacy & security > Microphone မှာ Mm Freefall '
            'ကို ခွင့်ပြုပါ၊ သို့မဟုတ် ရိုက်ပါ။ အသံကို မှတ်တမ်းမတင်ပါ။',
      ),
      'BRAIN_UNREACHABLE' => pick(
        nativeMessage ??
            'The Go brain is not reachable at 127.0.0.1:8765 — start '
                'it first, then hold Talk again. Or type instead.',
        'Go brain (127.0.0.1:8765) ကို မရောက်ပါ — အရင် စပြီး Talk '
        'ကို ပြန်ဖိပါ။ သို့မဟုတ် ရိုက်ပါ။',
      ),
      'WHISPER_UNAVAILABLE' || 'WHISPER_TIMEOUT' => pick(
        nativeMessage ??
            'No local whisper server answered, so the recording '
                'could not be transcribed on this machine. Start '
                'whisper first, or type instead. The audio was not '
                'sent anywhere else.',
        'ဒီစက်ထဲက whisper server က မဖြေလို့ အသံကို စာသား '
        'ပြောင်းလို့ မရပါ။ Whisper ကို အရင် စပါ၊ သို့မဟုတ် '
        'ရိုက်ပါ။ အသံကို တခြားနေရာ မပို့ပါ။',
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
