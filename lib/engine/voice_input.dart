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
///   depending on the device — the UI says so plainly. Android
///   v1.0.1: only standard recognizer extras are sent, and if the
///   recognition service still returns ERROR_CLIENT (5) /
///   RECOGNIZER_BUSY after one retry (or no service exists), the
///   native side automatically opens the system voice dialog
///   (`ACTION_RECOGNIZE_SPEECH`) and returns its transcript — or a
///   plain cancel / no-dialog error — on the same event channel.
///   A `started` event with code `SYSTEM_DIALOG` marks that path.
///   The channel also answers `diagnostics` (recognizer available
///   + component, dialog component, mic permission) for bug
///   reports; see [VoiceDiagnostics].
/// - Windows (v0.7.0, via brain whisper): the runner records the
///   microphone with Win32 waveIn to a temp WAV (16 kHz mono 16-bit)
///   behind the same MethodChannel (`start` / `stop` returns
///   `{path, ...}` / `cancel` / `isAvailable`).
/// - Linux (v0.8.0, via brain whisper): Dart records the microphone
///   with a plain [Process] — `arecord` (alsa-utils) first, falling
///   back to `parecord` (PulseAudio/PipeWire) when arecord is
///   missing or cannot open the mic — to a temp WAV (16 kHz mono
///   16-bit). No native code. A missing recorder tool or mic is a
///   plain error, never a faked transcript.
///
/// On stop (either record route), Dart reads the WAV, deletes the
/// temp file, and POSTs it to the local Go brain's
/// `/v1/transcribe`, which forwards it only to a whisper server on
/// this same machine. There are no partials on this route: a
/// `transcribing` event, then one final (or a plain error when the
/// brain/whisper/mic/recorder is missing). The final text fills the
/// ask field; nothing ever auto-runs. Recordings cap at 2 minutes
/// and say so when capped.
///
/// iOS has no recognizer wired, so [start] explains that plainly
/// and the user types. No transcription is ever faked.
enum VoiceEventType {
  started,
  partial,
  finalResult,
  error,
  stopped,

  /// Record route only (Windows/Linux): recording stopped, local
  /// whisper is working.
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
        // Code/message survive on started/final: a SYSTEM_DIALOG
        // started event tells the UI to say "speak in the system
        // voice dialog" instead of the usual listening line.
        'started' => VoiceEvent(
          VoiceEventType.started,
          code: code,
          message: message,
        ),
        'partial' => VoiceEvent(VoiceEventType.partial, text: text),
        'final' => VoiceEvent(
          VoiceEventType.finalResult,
          text: text,
          code: code,
          message: message,
        ),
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
        // A system-dialog takeover mid-listen keeps any partial
        // already heard, so cancelling the dialog does not wipe it.
        if (event.code != VoiceInput.systemDialogCode) liveText = '';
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

/// One running Linux recorder process (`arecord` / `parecord`).
/// Abstracted so tests drive a fake instead of a real microphone.
abstract class VoiceRecorderProcess {
  Future<int> get exitCode;
  Stream<String> get stderrText;

  /// Sends [signal]; false when the process had already exited.
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]);
}

class _RealRecorderProcess implements VoiceRecorderProcess {
  _RealRecorderProcess(this._process);
  final Process _process;
  @override
  Future<int> get exitCode => _process.exitCode;
  @override
  Stream<String> get stderrText =>
      _process.stderr.transform(const Utf8Decoder(allowMalformed: true));
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) =>
      _process.kill(signal);
}

/// Starts one recorder tool. Throws [ProcessException] when the
/// executable is not installed. Injectable for tests.
typedef VoiceRecorderStarter =
    Future<VoiceRecorderProcess> Function(String executable, List<String> args);

Future<VoiceRecorderProcess> _startRecorderProcess(
  String executable,
  List<String> args,
) async => _RealRecorderProcess(await Process.start(executable, args));

/// Whether one recorder tool is installed (Linux `isAvailable`).
typedef VoiceToolProbe = Future<bool> Function(String executable);

Future<bool> _probeTool(String executable) async {
  try {
    final result = await Process.run('which', [executable]);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// Native voice diagnostics (Android v1.0.1), for the copyable
/// bug report: is a recognition service available, which
/// component provides it, which activity would handle the system
/// voice dialog, and the microphone permission state. Pure parse
/// + summary so the mapping is unit-tested without a phone.
class VoiceDiagnostics {
  const VoiceDiagnostics({
    required this.recognizerAvailable,
    this.recognizerComponent,
    this.dialogComponent,
    this.micPermission,
    this.micPermissionRationale,
  });

  final bool recognizerAvailable;
  final String? recognizerComponent;
  final String? dialogComponent;

  /// 'granted' / 'denied' as reported natively, when known.
  final String? micPermission;
  final bool? micPermissionRationale;

  static VoiceDiagnostics? parse(Object? raw) {
    if (raw is! Map) return null;
    String? text(Object? v) {
      final t = v?.toString().trim() ?? '';
      return t.isEmpty ? null : t;
    }

    return VoiceDiagnostics(
      recognizerAvailable: raw['recognizerAvailable'] == true,
      recognizerComponent: text(raw['recognizerComponent']),
      dialogComponent: text(raw['dialogComponent']),
      micPermission: text(raw['micPermission']),
      micPermissionRationale: raw['micPermissionRationale'] is bool
          ? raw['micPermissionRationale'] as bool
          : null,
    );
  }

  /// One plain line for diagnostics export. Unknown parts say so
  /// instead of being guessed.
  String get summaryLine {
    final recognizer = recognizerAvailable
        ? 'available${recognizerComponent == null ? '' : ' ($recognizerComponent)'}'
        : 'not available';
    final dialog = dialogComponent ?? 'none found';
    final mic = micPermission ?? 'unknown';
    return 'recognizer $recognizer; system voice dialog $dialog; '
        'microphone permission $mic';
  }
}

/// One-tap voice diagnostics test outcome (v1.2.0): what was
/// checked (locale, recognizer/dialog/mic from [VoiceDiagnostics]
/// when the platform reports them) and what the single test
/// listen heard. Pure formatting so EN/MM wording is unit-tested;
/// the home screen owns the actual listen. A test never fills
/// the ask box and never runs anything.
class VoiceTestReport {
  const VoiceTestReport({
    required this.locale,
    this.diagnostics,
    this.transcript,
    this.error,
  });

  final String locale;
  final VoiceDiagnostics? diagnostics;

  /// Final heard text; empty/null when nothing was heard.
  final String? transcript;

  /// Plain error line when the test could not listen/hear.
  final String? error;

  bool get heard => transcript != null && transcript!.trim().isNotEmpty;

  /// Plain multi-line result for the diagnostics card.
  String summary({required bool burmese}) {
    final lines = <String>[
      burmese ? 'အသံစမ်းတာ ($locale):' : 'Voice test ($locale):',
      if (diagnostics != null)
        burmese
            ? 'Recognizer: ${diagnostics!.summaryLine}'
            : 'Recognizer: ${diagnostics!.summaryLine}',
      if (heard)
        burmese
            ? 'ကြားပါတယ်: "${transcript!.trim()}" — အသံ အလုပ်လုပ်ပါတယ်။ ဘာမှ မလုပ်ပါ။'
            : 'Heard: "${transcript!.trim()}" — voice works. Nothing was run.'
      else if (error != null && error!.trim().isNotEmpty)
        error!.trim()
      else
        burmese
            ? 'ဘာမှ မကြားပါ။ မိုက်ခရိုဖုန်း ခွင့်ပြုချက်ကို စစ်ပြီး ပြန် စမ်းပါ။'
            : 'Heard nothing. Check the microphone permission and test again.',
    ];
    return lines.join('\n');
  }

  /// One line for the copyable diagnostics export (no transcript:
  /// what the user said in a test stays out of bug reports).
  String get exportLine =>
      'voice test $locale: ${heard ? 'heard speech OK' : 'no speech heard'}'
      '${diagnostics == null ? '' : '; ${diagnostics!.summaryLine}'}';
}

class VoiceInput {
  VoiceInput({
    MethodChannel? channel,
    EventChannel? eventChannel,
    bool? nativeSupported,
    bool? viaBrainWhisper,
    PlatformCapabilities? capabilities,
    this.brainBaseUrl = 'http://127.0.0.1:8765',
    TranscribeFn? transcribe,
    VoiceRecorderStarter? recorderStarter,
    VoiceToolProbe? toolProbe,
    Directory? recorderTempDir,
    this.maxRecordingDuration = const Duration(seconds: 120),
    this.recorderStartGrace = const Duration(milliseconds: 250),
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
       _transcribeOverride = transcribe,
       _recorderStarter = recorderStarter ?? _startRecorderProcess,
       _toolProbe = toolProbe ?? _probeTool,
       _recorderTempDir = recorderTempDir;

  final MethodChannel _channel;
  final EventChannel _eventChannel;
  final bool _nativeSupported;
  final bool _viaBrainWhisper;
  final TranscribeFn? _transcribeOverride;
  final VoiceRecorderStarter _recorderStarter;
  final VoiceToolProbe _toolProbe;
  final Directory? _recorderTempDir;

  /// Recording cap on the Linux route (Windows caps natively at the
  /// same 2 minutes). Hitting it stops and transcribes what was
  /// recorded, with a plain note — never silently.
  final Duration maxRecordingDuration;

  /// How long a Linux recorder must survive after starting before
  /// it counts as recording. A tool that exits inside this window
  /// (no mic, device busy) falls back to the next tool.
  final Duration recorderStartGrace;

  /// Local Go brain base URL for the record-then-whisper route.
  final String brainBaseUrl;

  /// The platform capability matrix this instance follows.
  final PlatformCapabilities capabilities;

  /// True with a native recognizer wired (Android, macOS).
  bool get nativeSupported => _nativeSupported;

  /// True on the record-then-local-whisper route (Windows, Linux).
  bool get viaBrainWhisper => _viaBrainWhisper;

  /// True when recording is a Dart [Process] (`arecord`/`parecord`)
  /// rather than a native channel: the Linux route (v0.8.0).
  bool get linuxProcessRecorder =>
      _viaBrainWhisper && !_nativeSupported && capabilities.isLinux;

  /// True when Talk can really listen here, by either route.
  bool get supported => _nativeSupported || _viaBrainWhisper;

  // Record-route state (the native route keeps its own).
  bool _recording = false;
  bool _transcribing = false;
  String _locale = 'en-US';
  final _localEvents = StreamController<VoiceEvent>.broadcast();

  bool get recording => _recording;
  bool get transcribing => _transcribing;

  // Linux recorder process state.
  VoiceRecorderProcess? _linuxProcess;
  String? _linuxWavPath;
  String _linuxTool = '';
  bool _linuxTruncated = false;
  Timer? _capTimer;
  StreamSubscription<String>? _linuxStderrSub;
  final _linuxStderr = StringBuffer();

  static const windowsMessage =
      'Windows voice records the microphone and transcribes it with '
      'a local whisper server through the Go brain (127.0.0.1:8765). '
      'Start the brain and whisper first, or type instead. '
      'Audio never leaves this machine.';

  static const linuxMessage =
      'Linux voice records the microphone with arecord (alsa-utils) '
      'or parecord, and transcribes it with a local whisper server '
      'through the Go brain (127.0.0.1:8765). Install alsa-utils if '
      'neither recorder is present, start the brain and whisper '
      'first, or type instead. Audio never leaves this machine.';

  /// Linux recorder tools, in fallback order.
  static const linuxRecorderTools = ['arecord', 'parecord'];

  /// Recorder arguments for one tool: 16 kHz mono 16-bit WAV, the
  /// format whisper wants. [path] is the temp file to write.
  static List<String> linuxRecorderArgs(
    String tool,
    String path, {
    int maxSeconds = 120,
  }) => switch (tool) {
    'arecord' => [
      '-q',
      '-f',
      'S16_LE',
      '-r',
      '16000',
      '-c',
      '1',
      '-t',
      'wav',
      '-d',
      '$maxSeconds',
      path,
    ],
    _ => [
      '--format=s16le',
      '--rate=16000',
      '--channels=1',
      '--file-format=wav',
      path,
    ],
  };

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

  /// Code on the `started` event when Android opened the system
  /// voice dialog as the ERROR_CLIENT (5) / busy fallback.
  static const systemDialogCode = 'SYSTEM_DIALOG';

  /// Whether a native voice error code is one the Android side
  /// answers by opening the system voice dialog (after one
  /// fresh-recognizer retry) instead of failing the Talk press.
  /// Mirrors MainActivity; kept pure for tests.
  static bool shouldUseSystemDialogFallback(String? code) =>
      code == 'CLIENT_ERROR' || code == 'RECOGNIZER_BUSY';

  /// First-open UI language (v0.9.1): a Burmese device locale
  /// (`my`, `my-MM`, `my_MM`) starts in Burmese; anything else
  /// starts in English. The app-bar toggle still switches freely.
  static bool initialBurmeseForLocale(String? languageCode) {
    final code = languageCode?.trim().toLowerCase() ?? '';
    return code == 'my' || code.startsWith('my-') || code.startsWith('my_');
  }

  /// Brain `/v1/transcribe` language for a UI locale: 'my' or 'en'.
  static String languageForLocale(String locale) =>
      locale.toLowerCase().startsWith('my') ? 'my' : 'en';

  Stream<VoiceEvent> get events {
    if (_viaBrainWhisper && !_nativeSupported) {
      // The record route has no native event channel; started /
      // transcribing / final / error are produced here around the
      // recording.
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
    if (linuxProcessRecorder) {
      for (final tool in linuxRecorderTools) {
        if (await _toolProbe(tool)) return true;
      }
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Native voice diagnostics for bug reports (Android). Null on
  /// routes with no native recognizer diagnostics (record route,
  /// macOS runner without the method, unsupported platform) —
  /// omitted from the report rather than faked.
  Future<VoiceDiagnostics?> diagnostics() async {
    if (!_nativeSupported) return null;
    try {
      final raw = await _channel.invokeMethod<Object?>('diagnostics');
      return VoiceDiagnostics.parse(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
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
    if (linuxProcessRecorder) return _startLinuxRecording();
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

  /// Linux start: try `arecord`, then `parecord`. A tool that is not
  /// installed, or that exits at once (no mic / device busy), falls
  /// back to the next tool. Only a recorder that survives
  /// [recorderStartGrace] counts as recording.
  Future<VoiceStartResult> _startLinuxRecording() async {
    final dir = _recorderTempDir ?? Directory.systemTemp;
    final path =
        '${dir.path}/mm_freefall_voice_'
        '${DateTime.now().microsecondsSinceEpoch}.wav';
    var anyInstalled = false;
    final failures = <String>[];
    for (final tool in linuxRecorderTools) {
      final VoiceRecorderProcess process;
      try {
        process = await _recorderStarter(
          tool,
          linuxRecorderArgs(
            tool,
            path,
            maxSeconds: maxRecordingDuration.inSeconds,
          ),
        );
      } on ProcessException {
        failures.add('$tool is not installed');
        continue;
      }
      anyInstalled = true;
      _linuxStderr.clear();
      final stderrSub = process.stderrText.listen(
        _linuxStderr.write,
        onError: (_) {},
      );
      final earlyExit = await Future.any<int?>([
        process.exitCode,
        Future<int?>.delayed(recorderStartGrace, () => null),
      ]);
      if (earlyExit != null) {
        // Exited during the grace window: no mic, busy device, or a
        // bad default source. Try the next recorder tool.
        await stderrSub.cancel();
        final detail = _linuxStderr.toString().trim();
        failures.add(
          detail.isEmpty
              ? '$tool stopped at once (exit $earlyExit)'
              : '$tool: ${_shorten(detail)}',
        );
        await _deleteQuietly(path);
        continue;
      }
      _linuxProcess = process;
      _linuxWavPath = path;
      _linuxTool = tool;
      _linuxTruncated = false;
      _linuxStderrSub = stderrSub;
      _recording = true;
      _capTimer?.cancel();
      _capTimer = Timer(maxRecordingDuration, () {
        // Cap reached: stop and transcribe what was recorded, with
        // a plain note on the final event.
        _linuxTruncated = true;
        unawaited(stop());
      });
      _localEvents.add(const VoiceEvent(VoiceEventType.started));
      return const VoiceStartResult(ok: true);
    }
    await _deleteQuietly(path);
    if (!anyInstalled) {
      return const VoiceStartResult(
        ok: false,
        code: 'RECORDER_MISSING',
        message:
            'No microphone recorder was found on this Linux '
            'machine: install alsa-utils (for arecord) or '
            'pulseaudio-utils (for parecord), then hold Talk again. '
            'Or type instead. Nothing was recorded.',
      );
    }
    return VoiceStartResult(
      ok: false,
      code: 'MIC_UNAVAILABLE',
      message:
          'The microphone could not be opened on this Linux '
          'machine (${failures.join('; ')}). Check that a '
          'microphone is connected and not muted, or type instead. '
          'Nothing was recorded.',
    );
  }

  static String _shorten(String text) {
    final oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return oneLine.length <= 160 ? oneLine : '${oneLine.substring(0, 160)}…';
  }

  Future<void> _deleteQuietly(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      // Already gone, or never created.
    }
  }

  /// Stops listening. Native route: the recognizer still delivers its
  /// final on [events]. Record route (Windows/Linux): stops the
  /// recording, sends the WAV to the brain's local whisper, and emits
  /// transcribing, then final or a plain error. The final only fills
  /// the ask field.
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

  /// Discards the current listening without transcribing (record
  /// route: the recording is dropped and its temp file deleted,
  /// nothing is sent anywhere). On the native route this is the
  /// same best-effort stop as before.
  Future<void> cancel() async {
    if (_viaBrainWhisper && !_nativeSupported) {
      if (!_recording) return;
      _recording = false;
      _capTimer?.cancel();
      if (linuxProcessRecorder) {
        await _discardLinuxRecording();
      } else {
        try {
          await _channel.invokeMethod<void>('cancel');
        } on MissingPluginException {
          // Nothing native to cancel.
        } on PlatformException {
          // Best-effort; the recording is abandoned either way.
        }
      }
      _localEvents.add(const VoiceEvent(VoiceEventType.stopped));
      return;
    }
    if (!_nativeSupported) return;
    try {
      await _channel.invokeMethod<void>('cancel');
    } on MissingPluginException {
      // Native side has no cancel (older macOS runner): stop instead.
      await stop();
    } on PlatformException {
      // Best-effort; the listening is abandoned either way.
    }
  }

  Future<void> _discardLinuxRecording() async {
    final process = _linuxProcess;
    final path = _linuxWavPath;
    _linuxProcess = null;
    _linuxWavPath = null;
    if (process != null) {
      // Kill first: cancelling the stderr subscription must never
      // delay stopping the recorder.
      process.kill(ProcessSignal.sigint);
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
      }
    }
    await _linuxStderrSub?.cancel();
    _linuxStderrSub = null;
    if (path != null) await _deleteQuietly(path);
  }

  /// Stops the Linux recorder and returns its WAV path. SIGINT lets
  /// arecord/parecord finalize the WAV header; SIGKILL is the
  /// fallback if a tool ignores it. Throws [TranscribeException]
  /// with a plain message when no usable audio was produced.
  Future<({String path, bool truncated})> _stopLinuxRecording() async {
    final process = _linuxProcess;
    final path = _linuxWavPath;
    final truncated = _linuxTruncated;
    _linuxProcess = null;
    _linuxWavPath = null;
    if (process == null || path == null) {
      throw TranscribeException(
        'NO_RECORDING',
        'The microphone recording produced no audio file. '
            'Nothing was sent anywhere — type instead.',
      );
    }
    process.kill(ProcessSignal.sigint);
    int exitCode;
    try {
      exitCode = await process.exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      try {
        exitCode = await process.exitCode.timeout(const Duration(seconds: 1));
      } on TimeoutException {
        exitCode = -1;
      }
    }
    await _linuxStderrSub?.cancel();
    _linuxStderrSub = null;
    final file = File(path);
    final length = await file.exists() ? await file.length() : 0;
    if (length <= 44) {
      await _deleteQuietly(path);
      final detail = _shorten(_linuxStderr.toString());
      throw TranscribeException(
        'MIC_UNAVAILABLE',
        'The microphone recording produced no audio'
            '${detail.isEmpty ? '' : ' ($_linuxTool: $detail)'}'
            ' (exit $exitCode). Check that a microphone is '
            'connected and not muted, or type instead. '
            'Nothing was sent anywhere.',
      );
    }
    return (path: path, truncated: truncated);
  }

  Future<({String path, bool truncated})> _stopChannelRecording() async {
    final Object? result;
    try {
      result = await _channel.invokeMethod<Object?>('stop');
    } on MissingPluginException {
      throw TranscribeException('NOT_WIRED', notWiredMessage);
    } on PlatformException catch (e) {
      throw TranscribeException(
        e.code,
        e.message ?? 'Recording could not stop (${e.code}).',
      );
    }
    final path = result is Map ? result['path']?.toString() : null;
    final truncated = result is Map && result['truncated'] == true;
    if (path == null || path.isEmpty) {
      throw TranscribeException(
        'NO_RECORDING',
        'The microphone recording produced no audio file. '
            'Nothing was sent anywhere — type instead.',
      );
    }
    return (path: path, truncated: truncated);
  }

  Future<void> _stopAndTranscribe() async {
    if (!_recording || _transcribing) return;
    _recording = false;
    _capTimer?.cancel();
    final ({String path, bool truncated}) stopped;
    try {
      stopped = linuxProcessRecorder
          ? await _stopLinuxRecording()
          : await _stopChannelRecording();
    } on TranscribeException catch (e) {
      _emitError(e.code, e.message);
      return;
    }
    _transcribing = true;
    _localEvents.add(const VoiceEvent(VoiceEventType.transcribing));
    try {
      final file = File(stopped.path);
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
            // Recording caps at 2 minutes; say so, never silently.
            message: stopped.truncated
                ? 'The recording was capped at '
                      '${maxRecordingDuration.inSeconds} seconds; only '
                      'the first part was transcribed.'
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

  /// Releases the Linux recorder (if any) without transcribing.
  /// Safe to call when nothing is recording.
  Future<void> dispose() async {
    _capTimer?.cancel();
    if (linuxProcessRecorder && _linuxProcess != null) {
      _recording = false;
      await _discardLinuxRecording();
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
  /// [locale] is the recognition locale that was requested (e.g.
  /// 'my-MM'), so a missing Burmese voice can be named as a cause.
  /// Known codes always get the localized text here — a raw native
  /// message (English, or just a number like Android error 5) is
  /// never shown on its own.
  static String friendlyError(
    String? code, {
    required bool burmese,
    String? nativeMessage,
    String? locale,
  }) {
    String pick(String en, String mm) => burmese ? mm : en;
    final burmeseVoice = burmese || languageForLocale(locale ?? '') == 'my';
    return switch (code) {
      // Android ERROR_CLIENT (5): the recognizer client failed —
      // usually mic permission, a busy recognizer, or no voice
      // pack for the requested language. On Android it is retried
      // once and then the system voice dialog takes over, so this
      // text only surfaces if that path also could not run (or on
      // an older native side). Name the causes, not just "5".
      'CLIENT_ERROR' || 'RECOGNIZER_ERROR' => pick(
        'Voice input could not start on this device (Android '
            'recognizer error 5). Usual causes: microphone '
            'permission is off for Mm Freefall, another app is '
            'using the microphone or voice recognizer, or '
            '${burmeseVoice ? 'no Burmese voice is installed for the speech service' : 'no voice is installed for that language'}. '
            'The system voice dialog was tried as a fallback and '
            'could not take over either. Check Settings > Apps > '
            'Mm Freefall > Permissions > Microphone, close other '
            'voice apps, then hold Talk again — or type instead. '
            'Nothing was recorded.',
        'ဒီစက်မှာ အသံထည့်တာ စလို့ မရပါ (Android recognizer '
            'error 5)။ အဖြစ်များတဲ့ အကြောင်းရင်းတွေ: Mm Freefall '
            'အတွက် မိုက်ခရိုဖုန်း ခွင့်ပြုချက် ပိတ်ထားတာ၊ တခြား '
            'app က မိုက်ခရိုဖုန်း သို့မဟုတ် အသံမှတ်သားမှုကို '
            'သုံးနေတာ၊ သို့မဟုတ် မြန်မာအသံ (Burmese voice) '
            'မထည့်ထားတာ ဖြစ်နိုင်ပါတယ်။ Settings > Apps > Mm '
            'Freefall > Permissions > Microphone စစ်ပါ၊ တခြား '
            'အသံ app တွေ ပိတ်ပြီး Talk ကို ပြန်ဖိပါ — သို့မဟုတ် '
            'ရိုက်ပါ။ အသံကို မှတ်တမ်းမတင်ပါ။',
      ),
      // System voice-dialog fallback outcomes (v1.0.1): a cancel
      // is the user's own close, plainly said; no dialog app at
      // all names the disabled/missing voice service.
      'VOICE_DIALOG_CANCELLED' || 'CANCELLED' => pick(
        'The system voice dialog was closed before any speech '
            'was recognized, so nothing was recorded. Hold Talk '
            'to try again, or type instead.',
        'System voice dialog ကို အသံ မမှတ်မိခင် ပိတ်လိုက်လို့ '
            'ဘာမှ မှတ်တမ်းမတင်ပါ။ Talk ကို ပြန်ဖိပြီး စမ်းပါ၊ '
            'သို့မဟုတ် ရိုက်ပါ။',
      ),
      'VOICE_DIALOG_UNAVAILABLE' || 'NO_VOICE_DIALOG' => pick(
        'Voice input could not start on this device: the speech '
            'recognizer failed (Android recognizer error 5) and '
            'no system voice dialog app could open either. Usual '
            'causes: microphone permission is off for Mm '
            'Freefall, another app is using the microphone, '
            '${burmeseVoice ? 'no Burmese voice is installed for the speech service' : 'no voice is installed for that language'}, '
            'or the phone\'s voice/speech service is disabled. '
            'Check Settings > Apps > Mm Freefall > Permissions > '
            'Microphone, enable the phone\'s voice app, then hold '
            'Talk again — or type instead. Nothing was recorded.',
        'ဒီစက်မှာ အသံထည့်တာ စလို့ မရပါ: recognizer က '
            'အလုပ်မလုပ်ဘဲ (Android recognizer error 5) system '
            'voice dialog app လည်း ဖွင့်လို့ မရပါ။ အဖြစ်များတဲ့ '
            'အကြောင်းရင်းတွေ: Mm Freefall အတွက် မိုက်ခရိုဖုန်း '
            'ခွင့်ပြုချက် ပိတ်ထားတာ၊ တခြား app က မိုက်ခရိုဖုန်း '
            'သုံးနေတာ၊ မြန်မာအသံ (Burmese voice) မထည့်ထားတာ၊ '
            'သို့မဟုတ် ဖုန်းရဲ့ voice/speech service ပိတ်ထားတာ '
            'ဖြစ်နိုင်ပါတယ်။ Settings > Apps > Mm Freefall > '
            'Permissions > Microphone စစ်ပါ၊ ဖုန်းရဲ့ voice app '
            'ကို ဖွင့်ပြီး Talk ကို ပြန်ဖိပါ — သို့မဟုတ် ရိုက်ပါ။ '
            'အသံကို မှတ်တမ်းမတင်ပါ။',
      ),
      'BUSY' || 'RECOGNIZER_BUSY' || 'TOO_MANY_REQUESTS' => pick(
        'The voice recognizer is busy — another app or an earlier '
            'listening is still using the microphone. Wait a '
            'moment, close other voice apps, then hold Talk '
            'again. Or type instead. Nothing was recorded.',
        'အသံမှတ်သားမှု အလုပ်ရှုပ်နေပါတယ် — တခြား app သို့မဟုတ် '
            'အရင် နားထောင်မှုက မိုက်ခရိုဖုန်းကို သုံးနေဆဲပါ။ '
            'ခဏ စောင့်ပါ၊ တခြား အသံ app တွေ ပိတ်ပြီး Talk ကို '
            'ပြန်ဖိပါ။ သို့မဟုတ် ရိုက်ပါ။ အသံကို မှတ်တမ်းမတင်ပါ။',
      ),
      'AUDIO_ERROR' => pick(
        'The microphone could not be read — it may be busy in '
            'another app, muted, or microphone permission is off '
            'for Mm Freefall. Check the permission, close other '
            'voice apps, then hold Talk again. Or type instead.',
        'မိုက်ခရိုဖုန်းကို ဖတ်လို့ မရပါ — တခြား app မှာ '
            'သုံးနေတာ၊ mute ဖြစ်နေတာ၊ သို့မဟုတ် Mm Freefall '
            'အတွက် မိုက်ခရိုဖုန်း ခွင့်ပြုချက် ပိတ်ထားတာ '
            'ဖြစ်နိုင်ပါတယ်။ ခွင့်ပြုချက် စစ်ပါ၊ တခြား အသံ app '
            'တွေ ပိတ်ပြီး Talk ကို ပြန်ဖိပါ။ သို့မဟုတ် ရိုက်ပါ။',
      ),
      'PERMISSION_DENIED' || 'MIC_UNAVAILABLE' || 'NO_MIC' => pick(
        nativeMessage ??
            'Microphone permission was denied, or no microphone was '
                'found, so voice input cannot run. On Windows check '
                'Settings > Privacy & security > Microphone and allow '
                'Mm Freefall. On Linux check that a microphone is '
                'connected, not muted, and the default input. '
                'Or type instead. Nothing was recorded.',
        'မိုက်ခရိုဖုန်းကို ဖွင့်လို့ မရပါ — ခွင့်ပြုချက် မပေးထားတာ '
        'သို့မဟုတ် မိုက်ခရိုဖုန်း မရှိတာ ဖြစ်နိုင်ပါတယ်။ Windows မှာ '
        'Settings > Privacy & security > Microphone မှာ Mm Freefall '
        'ကို ခွင့်ပြုပါ။ Linux မှာ မိုက်ခရိုဖုန်း ချိတ်ထားပြီး '
        'mute မဖြစ်ဘဲ default input ဖြစ်တာ စစ်ပါ။ '
        'သို့မဟုတ် ရိုက်ပါ။ အသံကို မှတ်တမ်းမတင်ပါ။',
      ),
      'RECORDER_MISSING' => pick(
        nativeMessage ??
            'No microphone recorder was found on this Linux '
                'machine: install alsa-utils (arecord) or '
                'pulseaudio-utils (parecord), then hold Talk again. '
                'Or type instead. Nothing was recorded.',
        'ဒီ Linux စက်မှာ အသံမှတ်တမ်းတင်တဲ့ tool မတွေ့ပါ: '
        'alsa-utils (arecord) သို့မဟုတ် pulseaudio-utils '
        '(parecord) ထည့်ပြီး Talk ကို ပြန်ဖိပါ။ သို့မဟုတ် '
        'ရိုက်ပါ။ အသံကို မှတ်တမ်းမတင်ပါ။',
      ),
      'NO_RECORDING' || 'BAD_RECORDING' => pick(
        nativeMessage ??
            'The microphone recording produced no usable audio. '
                'Nothing was sent anywhere — type instead.',
        'မိုက်ခရိုဖုန်း မှတ်တမ်းက သုံးလို့ရတဲ့ အသံ မထွက်ပါ။ '
        'ဘယ်ကိုမှ မပို့ပါ — ရိုက်ပြီး ပြောပါ။',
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
        burmeseVoice
            ? 'No Burmese voice is available for voice input on '
                  'this device — the speech service has no my-MM '
                  'voice pack installed. Install/download the '
                  'Burmese voice in your speech service settings, '
                  'switch the UI to English to speak English, or '
                  'type instead.'
            : 'That language is not available for voice input on '
                  'this device — no voice pack for it is '
                  'installed. Try the other UI language, or type '
                  'instead.',
        'ဒီစက်မှာ မြန်မာအသံ မရပါ — အသံဝန်ဆောင်မှုမှာ my-MM '
        'Burmese voice pack မထည့်ထားပါ။ အသံဝန်ဆောင်မှု '
        'ဆက်တင်မှာ မြန်မာအသံ download လုပ်ပါ၊ အင်္ဂလိပ်လို '
        'ပြောဖို့ UI ကို English ပြောင်းပါ၊ သို့မဟုတ် '
        'ရိုက်ပါ။',
      ),
      _ => pick(
        nativeMessage ??
            'Voice input stopped with an error. Usual causes: '
                'microphone permission, a busy recognizer, or no '
                'voice for that language on this device. Hold '
                'Talk to try again, or type instead.',
        'အသံထည့်တာ အမှားနဲ့ ရပ်သွားပါတယ်။ အဖြစ်များတဲ့ '
        'အကြောင်းရင်းတွေ: မိုက်ခရိုဖုန်း ခွင့်ပြုချက်၊ '
        'recognizer အလုပ်ရှုပ်နေတာ၊ သို့မဟုတ် ဒီစက်မှာ '
        'အဲဒီဘာသာ အသံ မရှိတာ ဖြစ်နိုင်ပါတယ်။ Talk ကို '
        'ပြန်ဖိပြီး စမ်းပါ၊ သို့မဟုတ် ရိုက်ပါ။',
      ),
    };
  }
}
