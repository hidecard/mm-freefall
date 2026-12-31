#include "flutter_window.h"

#include <cstdint>
#include <optional>

#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  // Windows voice channel (v0.7.0). Same channel name as the
  // Android/macOS recognizers, different contract: start begins a
  // waveIn recording, stop returns {path, bytes, sampleRate,
  // channels, truncated} for a temp WAV Dart transcribes through
  // the local brain + whisper, cancel discards it.
  voice_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "mm_freefall/voice",
          &flutter::StandardMethodCodec::GetInstance());
  voice_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "isAvailable") {
          result->Success(flutter::EncodableValue(
              voice_recorder_.IsAvailable()));
        } else if (method == "start") {
          VoiceRecorder::Result started = voice_recorder_.Start();
          if (started.ok) {
            result->Success();
          } else {
            result->Error(started.code, started.message);
          }
        } else if (method == "stop") {
          VoiceRecorder::Result stopped = voice_recorder_.StopToFile();
          if (stopped.ok) {
            result->Success(flutter::EncodableValue(
                flutter::EncodableMap{
                    {flutter::EncodableValue("path"),
                     flutter::EncodableValue(stopped.path)},
                    {flutter::EncodableValue("bytes"),
                     flutter::EncodableValue(
                         static_cast<int64_t>(stopped.bytes))},
                    {flutter::EncodableValue("sampleRate"),
                     flutter::EncodableValue(VoiceRecorder::kSampleRate)},
                    {flutter::EncodableValue("channels"),
                     flutter::EncodableValue(VoiceRecorder::kChannels)},
                    {flutter::EncodableValue("truncated"),
                     flutter::EncodableValue(stopped.truncated)},
                }));
          } else {
            result->Error(stopped.code, stopped.message);
          }
        } else if (method == "cancel") {
          voice_recorder_.Cancel();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // Discard any in-flight recording before the engine goes away.
  voice_recorder_.Cancel();
  voice_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
