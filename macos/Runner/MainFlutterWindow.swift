import AVFoundation
import Cocoa
import FlutterMacOS
import Speech

class MainFlutterWindow: NSWindow {
  // Kept alive for the life of the window; registers the voice channels.
  private var voiceInput: VoiceInputPlugin?
  // Kept alive for the life of the window; registers the TTS channel.
  private var speechOutput: SpeechOutputPlugin?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    voiceInput = VoiceInputPlugin(
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    speechOutput = SpeechOutputPlugin(
      binaryMessenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// Push-to-talk voice input (v0.2.0) with SFSpeechRecognizer.
///
/// Channels match Android/Dart:
///  - MethodChannel "mm_freefall/voice": start(locale) / stop / isAvailable
///  - EventChannel "mm_freefall/voice_events": partial / final / error /
///    started / stopped events.
///
/// Recognition is real or honestly unavailable — never faked. Depending on
/// the Mac and language, Apple's speech service may process audio
/// off-device; the Dart UI says so plainly.
class VoiceInputPlugin: NSObject, FlutterStreamHandler {
  private var eventSink: FlutterEventSink?
  private let audioEngine = AVAudioEngine()
  private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
  private var recognitionTask: SFSpeechRecognitionTask?
  private var recognizer: SFSpeechRecognizer?

  init(binaryMessenger: FlutterBinaryMessenger) {
    super.init()
    let methodChannel = FlutterMethodChannel(
      name: "mm_freefall/voice", binaryMessenger: binaryMessenger)
    methodChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(
          code: "UNAVAILABLE",
          message: "Voice input is not available — type instead.",
          details: nil))
        return
      }
      switch call.method {
      case "isAvailable":
        result(SFSpeechRecognizer.authorizationStatus() != .restricted)
      case "start":
        let args = call.arguments as? [String: Any]
        let locale = args?["locale"] as? String ?? "en-US"
        self.start(localeIdentifier: locale, result: result)
      case "stop":
        self.stop()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let eventChannel = FlutterEventChannel(
      name: "mm_freefall/voice_events", binaryMessenger: binaryMessenger)
    eventChannel.setStreamHandler(self)
  }

  // MARK: FlutterStreamHandler

  func onListen(
    withArguments arguments: Any?,
    eventSink events: @escaping FlutterEventSink
  ) -> FlutterError? {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  // MARK: Recognition

  private func start(localeIdentifier: String, result: @escaping FlutterResult) {
    // Speech-recognition permission first, then microphone.
    SFSpeechRecognizer.requestAuthorization { [weak self] status in
      DispatchQueue.main.async {
        guard let self = self else { return }
        switch status {
        case .authorized:
          AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
              if granted {
                self.beginRecognition(
                  localeIdentifier: localeIdentifier, result: result)
              } else {
                result(FlutterError(
                  code: "PERMISSION_DENIED",
                  message: "Microphone permission was denied, so voice "
                    + "input cannot run. Allow the microphone for "
                    + "Mm Freefall, or type instead.",
                  details: nil))
              }
            }
          }
        case .denied, .restricted:
          result(FlutterError(
            code: "PERMISSION_DENIED",
            message: "Speech recognition permission was denied, so voice "
              + "input cannot run. Allow it for Mm Freefall in System "
              + "Settings, or type instead.",
            details: nil))
        case .notDetermined:
          result(FlutterError(
            code: "PERMISSION_DENIED",
            message: "Speech recognition permission was not granted — "
              + "type instead.",
            details: nil))
        @unknown default:
          result(FlutterError(
            code: "UNAVAILABLE",
            message: "Voice input is not available — type instead.",
            details: nil))
        }
      }
    }
  }

  private func beginRecognition(
    localeIdentifier: String, result: @escaping FlutterResult
  ) {
    stopInternal(sendStopped: false)

    guard let speechRecognizer = SFSpeechRecognizer(
      locale: Locale(identifier: localeIdentifier))
    else {
      result(FlutterError(
        code: "LANGUAGE_UNAVAILABLE",
        message: "That language is not available for voice input on "
          + "this Mac. Try the other UI language, or type instead.",
        details: nil))
      return
    }
    guard speechRecognizer.isAvailable else {
      result(FlutterError(
        code: "UNAVAILABLE",
        message: "Speech recognition is not available right now — "
          + "type instead.",
        details: nil))
      return
    }
    recognizer = speechRecognizer

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    recognitionRequest = request

    let inputNode = audioEngine.inputNode
    let format = inputNode.outputFormat(forBus: 0)
    inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) {
      [weak self] buffer, _ in
      self?.recognitionRequest?.append(buffer)
    }

    recognitionTask = speechRecognizer.recognitionTask(with: request) {
      [weak self] recognitionResult, error in
      guard let self = self else { return }
      if let recognitionResult = recognitionResult {
        let text = recognitionResult.bestTranscription.formattedString
        if recognitionResult.isFinal {
          self.sendEvent(type: "final", text: text)
          self.stopInternal(sendStopped: false)
        } else {
          self.sendEvent(type: "partial", text: text)
        }
      }
      if let error = error {
        // Cancellation after a final result / user stop is normal.
        let nsError = error as NSError
        if nsError.code != 216 {  // kAFAssistantErrorDomain cancelled
          self.sendEvent(
            type: "error",
            code: "RECOGNIZER_ERROR",
            message: "Voice input stopped with an error. Type instead.")
        }
        self.stopInternal(sendStopped: false)
      }
    }

    audioEngine.prepare()
    do {
      try audioEngine.start()
    } catch {
      stopInternal(sendStopped: false)
      result(FlutterError(
        code: "UNAVAILABLE",
        message: "The microphone could not be started — type instead.",
        details: nil))
      return
    }
    sendEvent(type: "started")
    result(nil)
  }

  private func stop() {
    // End the audio so a final transcript can still arrive, then tell
    // Dart listening stopped; a late final event updates the text.
    if audioEngine.isRunning {
      audioEngine.stop()
      audioEngine.inputNode.removeTap(onBus: 0)
    }
    recognitionRequest?.endAudio()
    sendEvent(type: "stopped")
  }

  private func stopInternal(sendStopped: Bool) {
    if audioEngine.isRunning {
      audioEngine.stop()
      audioEngine.inputNode.removeTap(onBus: 0)
    }
    recognitionRequest?.endAudio()
    recognitionRequest = nil
    recognitionTask?.cancel()
    recognitionTask = nil
    recognizer = nil
    if sendStopped {
      sendEvent(type: "stopped")
    }
  }

  private func sendEvent(
    type: String, text: String = "", code: String? = nil,
    message: String? = nil
  ) {
    var event: [String: Any] = ["type": type, "text": text]
    if let code = code { event["code"] = code }
    if let message = message { event["message"] = message }
    DispatchQueue.main.async { [weak self] in
      self?.eventSink?(event)
    }
  }
}


/// "Speak results" text-to-speech (v0.5.0) with AVSpeechSynthesizer.
///
/// Channel matches Android/Dart: MethodChannel "mm_freefall/tts",
/// speak(text, locale) / stop. Only the final run summary is spoken
/// (Dart decides; off by default). A missing voice for the locale
/// (e.g. no Burmese voice installed) is a plain error, never faked.
class SpeechOutputPlugin: NSObject {
  private let synthesizer = AVSpeechSynthesizer()

  init(binaryMessenger: FlutterBinaryMessenger) {
    super.init()
    let methodChannel = FlutterMethodChannel(
      name: "mm_freefall/tts", binaryMessenger: binaryMessenger)
    methodChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(
          code: "UNAVAILABLE",
          message: "Speech output is not available. The result is in the log.",
          details: nil))
        return
      }
      switch call.method {
      case "speak":
        let args = call.arguments as? [String: Any]
        let text = (args?["text"] as? String ?? "")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let locale = args?["locale"] as? String ?? "en-US"
        self.speak(text: text, locale: locale, result: result)
      case "stop":
        self.synthesizer.stopSpeaking(at: .immediate)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func speak(text: String, locale: String, result: FlutterResult) {
    guard !text.isEmpty else {
      result(FlutterError(
        code: "BAD_ARGS", message: "Nothing to speak.", details: nil))
      return
    }
    guard let voice = AVSpeechSynthesisVoice(language: locale) else {
      result(FlutterError(
        code: "LANGUAGE_UNAVAILABLE",
        message: "No speech voice for \(locale) is installed on this "
          + "Mac, so the result was not spoken. It is in the log.",
        details: nil))
      return
    }
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = voice
    synthesizer.stopSpeaking(at: .immediate)
    synthesizer.speak(utterance)
    result(true)
  }
}
