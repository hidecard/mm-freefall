#ifndef RUNNER_VOICE_RECORDER_H_
#define RUNNER_VOICE_RECORDER_H_

#include <windows.h>
#include <mmsystem.h>

#include <atomic>
#include <condition_variable>
#include <cstddef>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

// Microphone recorder for Windows voice input (v0.7.0).
//
// Deliberately conservative Win32 waveIn code: 16 kHz mono 16-bit PCM
// (what local whisper wants), a small ring of buffers fed by a worker
// thread waiting on the waveIn event (no API calls from a driver
// callback), and a hard 120-second cap. Stop writes a plain WAV file
// into the temp folder and returns its path; Dart reads it, deletes
// it, and sends it to the local Go brain's /v1/transcribe. Cancel
// discards the recording — nothing is written or sent.
class VoiceRecorder {
 public:
  struct Result {
    bool ok = false;
    // Stable error code for Dart (NO_MIC, MIC_UNAVAILABLE, ...).
    std::string code;
    std::string message;
    // Stop only: temp WAV path (UTF-8) and its size.
    std::string path;
    size_t bytes = 0;
    bool truncated = false;
  };

  VoiceRecorder() = default;
  ~VoiceRecorder();

  VoiceRecorder(const VoiceRecorder&) = delete;
  VoiceRecorder& operator=(const VoiceRecorder&) = delete;

  // True when Windows reports at least one waveform input device.
  // (Permission can still be denied at Start; that is reported there.)
  bool IsAvailable();

  Result Start();
  // Stops and writes the temp WAV. Fails plainly if not recording.
  Result StopToFile();
  // Stops and discards. Safe when not recording.
  void Cancel();

  static constexpr int kSampleRate = 16000;
  static constexpr int kChannels = 1;
  static constexpr int kBitsPerSample = 16;

 private:
  struct Buffer {
    WAVEHDR header{};
    std::vector<char> data;
  };

  void WorkerLoop();
  // Shared stop path. Caller must hold no lock. Returns false only
  // when buffers did not come back in time (best-effort cleanup has
  // still run).
  bool StopInternal();
  Result WriteWavFile();

  HWAVEIN handle_ = nullptr;
  HANDLE event_ = nullptr;
  std::vector<std::unique_ptr<Buffer>> buffers_;
  std::thread worker_;
  std::atomic<bool> worker_stop_{false};

  std::mutex mutex_;
  std::condition_variable buffers_cv_;
  std::vector<char> pcm_;
  bool recording_ = false;
  bool stopping_ = false;
  bool truncated_ = false;
  int buffers_out_ = 0;
};

#endif  // RUNNER_VOICE_RECORDER_H_
