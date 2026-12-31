import 'dart:io';

import 'package:flutter/services.dart';

import 'platform_capabilities.dart';

/// Outcome of asking the platform to speak one short summary.
class TtsResult {
  const TtsResult({required this.ok, this.code, this.message});
  final bool ok;
  final String? code;
  final String? message;
}

/// Starts an external speech process (Linux). Returns null when the
/// executable is not installed / cannot be started. Injectable for
/// tests so no real espeak-ng is needed.
typedef TtsProcessStarter =
    Future<Process?> Function(String executable, List<String> args);

Future<Process?> _startProcess(String executable, List<String> args) async {
  try {
    return await Process.start(executable, args);
  } on ProcessException {
    return null;
  }
}

/// "Speak results" text-to-speech (v0.5.0), off by default.
///
/// Only the final summary of a run / live turn is spoken — never step
/// by step, never screen content, never anything the user typed as a
/// password (passwords are refused long before this). The locale
/// follows the UI language toggle (EN/MM).
///
/// Routes, per [PlatformCapabilities.ttsWired]:
/// - Android: MethodChannel `mm_freefall/tts` (`speak`/`stop`) backed
///   by the system TextToSpeech engine.
/// - macOS: same channel backed by AVSpeechSynthesizer.
/// - Linux: `espeak-ng` if installed, else `spd-say` (speech-dispatcher);
///   if neither exists the result says so plainly.
/// - Windows / iOS / other: not wired in this version; [speak] returns
///   the plain unavailable message and nothing is spoken.
///
/// Speech is never faked: a missing engine, missing language voice or
/// missing Linux tool is reported, and the summary stays in the log.
class SpeechOutput {
  SpeechOutput({
    MethodChannel? channel,
    PlatformCapabilities? capabilities,
    TtsProcessStarter? processStarter,
  }) : _channel = channel ?? const MethodChannel('mm_freefall/tts'),
       capabilities = capabilities ?? PlatformCapabilities.current(),
       _processStarter = processStarter ?? _startProcess;

  final MethodChannel _channel;
  final PlatformCapabilities capabilities;
  final TtsProcessStarter _processStarter;

  /// The Linux speech process currently speaking, so Esc/Stop can
  /// kill it. Null on channel platforms (native stop instead).
  Process? _linuxProcess;

  bool get wired => capabilities.ttsWired;

  /// Speech locale follows the UI language toggle, like voice input.
  static String localeFor({required bool burmese}) =>
      burmese ? 'my-MM' : 'en-US';

  /// The short final summary that is spoken (and logged) after a run.
  /// Pure, so the exact wording is unit-tested in both languages.
  static String runSummary({
    required bool executes,
    required String modeLabel,
    required int executed,
    required int planned,
    required int skipped,
    required int failed,
    required bool burmese,
  }) {
    if (burmese) {
      return executes
          ? 'ပြီးပါပြီ။ $executed ခု လုပ်ပြီး၊ $skipped ခု ကျော်ပြီး၊ '
                '$failed ခု မအောင်မြင်ပါ။'
          : 'ပြီးပါပြီ။ $planned ခု အစီအစဉ်ချပြီး ($modeLabel၊ '
                'ဘာမှ မလုပ်ပါ)၊ $skipped ခု ကျော်ပါတယ်။';
    }
    return executes
        ? 'Done. $executed executed, $skipped skipped, $failed failed.'
        : 'Done. $planned planned ($modeLabel, nothing executed), '
              '$skipped skipped.';
  }

  static String planningFailedSummary({
    required String message,
    required bool burmese,
  }) =>
      burmese ? 'အစီအစဉ် မအောင်မြင်ပါ။ $message' : 'Planning failed. $message';

  /// Speaks [text] (trimmed, capped) in the UI language. Returns a
  /// plain failure instead of pretending when speech is unavailable.
  Future<TtsResult> speak(String text, {required bool burmese}) async {
    final spoken = text.trim();
    if (spoken.isEmpty) {
      return const TtsResult(
        ok: false,
        code: 'EMPTY',
        message: 'Nothing to speak.',
      );
    }
    // Summaries are short by construction; cap defensively so a long
    // error message cannot talk for minutes.
    final capped = spoken.length > 500 ? spoken.substring(0, 500) : spoken;
    if (!wired) {
      return TtsResult(
        ok: false,
        code: 'UNSUPPORTED_PLATFORM',
        message: capabilities.ttsUnavailableMessage(burmese: burmese),
      );
    }
    if (capabilities.platform == AppPlatform.linux) {
      return _speakLinux(capped, burmese: burmese);
    }
    try {
      final ok = await _channel.invokeMethod<bool>('speak', {
        'text': capped,
        'locale': localeFor(burmese: burmese),
      });
      if (ok == true) return const TtsResult(ok: true);
      return TtsResult(
        ok: false,
        code: 'UNAVAILABLE',
        message: capabilities.ttsUnavailableMessage(burmese: burmese),
      );
    } on MissingPluginException {
      return TtsResult(
        ok: false,
        code: 'NOT_WIRED',
        message: capabilities.ttsUnavailableMessage(burmese: burmese),
      );
    } on PlatformException catch (e) {
      return TtsResult(
        ok: false,
        code: e.code,
        message:
            e.message ??
            'Speech output failed (${e.code}). Nothing was spoken.',
      );
    }
  }

  Future<TtsResult> _speakLinux(String text, {required bool burmese}) async {
    await stop();
    final lang = burmese ? 'my' : 'en';
    // espeak-ng first (direct, killable), speech-dispatcher second.
    var process = await _processStarter('espeak-ng', ['-v', lang, text]);
    process ??= await _processStarter('spd-say', ['-l', lang, text]);
    if (process == null) {
      return TtsResult(
        ok: false,
        code: 'UNAVAILABLE',
        message: capabilities.ttsUnavailableMessage(burmese: burmese),
      );
    }
    _linuxProcess = process;
    // Clear the handle when it finishes on its own. A missing voice
    // (e.g. no Burmese espeak-ng voice) can still make it exit early;
    // the summary is in the log either way.
    process.exitCode.then((_) {
      if (identical(_linuxProcess, process)) _linuxProcess = null;
    });
    return const TtsResult(ok: true);
  }

  /// Stops any speech in progress (Esc / Stop / toggle off).
  /// Best-effort: stopping must never throw into the UI.
  Future<void> stop() async {
    final process = _linuxProcess;
    _linuxProcess = null;
    process?.kill();
    if (!wired || capabilities.platform == AppPlatform.linux) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // Nothing native to stop.
    } on PlatformException {
      // Best effort.
    }
  }
}
