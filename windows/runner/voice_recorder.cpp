#include "voice_recorder.h"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstring>

namespace {

// 0.1 s of 16 kHz mono 16-bit audio per buffer, 8 buffers in flight.
constexpr size_t kBufferBytes = 3200;
constexpr size_t kBufferCount = 8;
// Hard cap: 120 s. Audio past the cap is dropped and the result is
// flagged truncated; the brain caps one transcription at 10 MB and
// 120 s of this format is ~3.8 MB.
constexpr size_t kMaxPcmBytes = 16000 * 2 * 120;

VoiceRecorder::Result Error(const std::string& code,
                            const std::string& message) {
  VoiceRecorder::Result result;
  result.ok = false;
  result.code = code;
  result.message = message;
  return result;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  int size = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                                 static_cast<int>(wide.size()), nullptr, 0,
                                 nullptr, nullptr);
  if (size <= 0) return std::string();
  std::string out(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                      static_cast<int>(wide.size()), out.data(), size,
                      nullptr, nullptr);
  return out;
}

void AppendU16(std::vector<char>* out, uint16_t value) {
  out->push_back(static_cast<char>(value & 0xff));
  out->push_back(static_cast<char>((value >> 8) & 0xff));
}

void AppendU32(std::vector<char>* out, uint32_t value) {
  out->push_back(static_cast<char>(value & 0xff));
  out->push_back(static_cast<char>((value >> 8) & 0xff));
  out->push_back(static_cast<char>((value >> 16) & 0xff));
  out->push_back(static_cast<char>((value >> 24) & 0xff));
}

void AppendTag(std::vector<char>* out, const char* tag) {
  out->insert(out->end(), tag, tag + 4);
}

}  // namespace

VoiceRecorder::~VoiceRecorder() { Cancel(); }

bool VoiceRecorder::IsAvailable() { return waveInGetNumDevs() > 0; }

VoiceRecorder::Result VoiceRecorder::Start() {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (recording_) {
      return Error("ALREADY_RECORDING",
                   "Voice recording is already running.");
    }
  }
  if (waveInGetNumDevs() == 0) {
    return Error("NO_MIC",
                 "Windows reports no microphone. Nothing was recorded.");
  }

  WAVEFORMATEX format{};
  format.wFormatTag = WAVE_FORMAT_PCM;
  format.nChannels = kChannels;
  format.nSamplesPerSec = kSampleRate;
  format.wBitsPerSample = kBitsPerSample;
  format.nBlockAlign =
      static_cast<WORD>(format.nChannels * format.wBitsPerSample / 8);
  format.nAvgBytesPerSec = format.nSamplesPerSec * format.nBlockAlign;
  format.cbSize = 0;

  event_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  if (event_ == nullptr) {
    return Error("MIC_UNAVAILABLE",
                 "The microphone could not be opened. Nothing was "
                 "recorded.");
  }

  MMRESULT open_result =
      waveInOpen(&handle_, WAVE_MAPPER, &format,
                 reinterpret_cast<DWORD_PTR>(event_), 0, CALLBACK_EVENT);
  if (open_result != MMSYSERR_NOERROR) {
    CloseHandle(event_);
    event_ = nullptr;
    handle_ = nullptr;
    // MMSYSERR_ALLOCATED / NODRIVER here is also how a denied
    // Windows microphone privacy setting commonly surfaces.
    return Error("MIC_UNAVAILABLE",
                 "The microphone could not be opened (waveIn error " +
                     std::to_string(open_result) +
                     "). Permission may be denied or the device is in "
                     "use. Nothing was recorded.");
  }

  buffers_.clear();
  for (size_t i = 0; i < kBufferCount; ++i) {
    auto buffer = std::make_unique<Buffer>();
    buffer->data.assign(kBufferBytes, 0);
    buffer->header.lpData = buffer->data.data();
    buffer->header.dwBufferLength = static_cast<DWORD>(kBufferBytes);
    buffers_.push_back(std::move(buffer));
  }

  {
    std::lock_guard<std::mutex> lock(mutex_);
    pcm_.clear();
    truncated_ = false;
    stopping_ = false;
    buffers_out_ = 0;
  }

  for (auto& buffer : buffers_) {
    if (waveInPrepareHeader(handle_, &buffer->header, sizeof(WAVEHDR)) !=
        MMSYSERR_NOERROR) {
      Cancel();
      return Error("MIC_UNAVAILABLE",
                   "The microphone could not be prepared. Nothing was "
                   "recorded.");
    }
  }
  for (auto& buffer : buffers_) {
    if (waveInAddBuffer(handle_, &buffer->header, sizeof(WAVEHDR)) !=
        MMSYSERR_NOERROR) {
      Cancel();
      return Error("MIC_UNAVAILABLE",
                   "The microphone could not be prepared. Nothing was "
                   "recorded.");
    }
    std::lock_guard<std::mutex> lock(mutex_);
    ++buffers_out_;
  }

  {
    std::lock_guard<std::mutex> lock(mutex_);
    recording_ = true;
  }
  worker_stop_ = false;
  worker_ = std::thread(&VoiceRecorder::WorkerLoop, this);

  if (waveInStart(handle_) != MMSYSERR_NOERROR) {
    Cancel();
    return Error("MIC_UNAVAILABLE",
                 "The microphone could not be started. Nothing was "
                 "recorded.");
  }

  Result result;
  result.ok = true;
  return result;
}

void VoiceRecorder::WorkerLoop() {
  while (!worker_stop_) {
    WaitForSingleObject(event_, 50);
    for (auto& buffer : buffers_) {
      if ((buffer->header.dwFlags & WHDR_DONE) == 0) {
        continue;
      }
      std::lock_guard<std::mutex> lock(mutex_);
      if (recording_ && !stopping_) {
        size_t recorded = std::min<size_t>(buffer->header.dwBytesRecorded,
                                           buffer->data.size());
        size_t room = pcm_.size() < kMaxPcmBytes
                          ? kMaxPcmBytes - pcm_.size()
                          : 0;
        size_t take = std::min(recorded, room);
        pcm_.insert(pcm_.end(), buffer->data.begin(),
                    buffer->data.begin() + static_cast<std::ptrdiff_t>(take));
        if (take < recorded) {
          truncated_ = true;
        }
        buffer->header.dwBytesRecorded = 0;
        buffer->header.dwFlags &= ~WHDR_DONE;
        // Requeue while holding the lock so StopInternal cannot set
        // stopping_ and reset the device between the decision and
        // the add (that buffer would then never come back).
        if (waveInAddBuffer(handle_, &buffer->header, sizeof(WAVEHDR)) !=
            MMSYSERR_NOERROR) {
          --buffers_out_;
          buffers_cv_.notify_all();
        }
      } else {
        buffer->header.dwBytesRecorded = 0;
        buffer->header.dwFlags &= ~WHDR_DONE;
        --buffers_out_;
        buffers_cv_.notify_all();
      }
    }
  }
}

bool VoiceRecorder::StopInternal() {
  if (handle_ == nullptr) {
    return true;
  }
  {
    std::lock_guard<std::mutex> lock(mutex_);
    stopping_ = true;
    recording_ = false;
  }
  waveInStop(handle_);
  // Returns every queued buffer to the worker as WHDR_DONE.
  waveInReset(handle_);

  bool all_back = true;
  if (worker_.joinable()) {
    std::unique_lock<std::mutex> lock(mutex_);
    all_back = buffers_cv_.wait_for(lock, std::chrono::seconds(5), [this] {
      return buffers_out_ <= 0;
    });
  }
  // With no worker (Start failed before it launched) the reset above
  // has already returned any queued buffers; unprepare directly.

  worker_stop_ = true;
  if (event_ != nullptr) {
    SetEvent(event_);
  }
  if (worker_.joinable()) {
    worker_.join();
  }

  for (auto& buffer : buffers_) {
    if ((buffer->header.dwFlags & WHDR_PREPARED) != 0) {
      waveInUnprepareHeader(handle_, &buffer->header, sizeof(WAVEHDR));
    }
  }
  buffers_.clear();
  waveInClose(handle_);
  handle_ = nullptr;
  if (event_ != nullptr) {
    CloseHandle(event_);
    event_ = nullptr;
  }
  {
    std::lock_guard<std::mutex> lock(mutex_);
    stopping_ = false;
    buffers_out_ = 0;
  }
  return all_back;
}

VoiceRecorder::Result VoiceRecorder::StopToFile() {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!recording_) {
      return Error("NO_RECORDING", "Voice recording is not running.");
    }
  }
  bool all_back = StopInternal();
  if (!all_back) {
    std::lock_guard<std::mutex> lock(mutex_);
    pcm_.clear();
    return Error("RECORDING_STUCK",
                 "The microphone recording did not finish cleanly, so "
                 "it was discarded. Nothing was sent anywhere.");
  }
  return WriteWavFile();
}

void VoiceRecorder::Cancel() {
  bool was_recording;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    was_recording = recording_;
  }
  if (was_recording || handle_ != nullptr) {
    StopInternal();
  }
  std::lock_guard<std::mutex> lock(mutex_);
  pcm_.clear();
  truncated_ = false;
}

VoiceRecorder::Result VoiceRecorder::WriteWavFile() {
  std::vector<char> pcm;
  bool truncated;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    pcm.swap(pcm_);
    truncated = truncated_;
    truncated_ = false;
  }
  if (pcm.empty()) {
    return Error("NO_RECORDING",
                 "The microphone recording was empty. Nothing was "
                 "sent anywhere.");
  }

  wchar_t temp_dir[MAX_PATH];
  DWORD dir_len = GetTempPathW(MAX_PATH, temp_dir);
  if (dir_len == 0 || dir_len > MAX_PATH) {
    return Error("NO_RECORDING",
                 "A temp folder for the recording could not be found. "
                 "Nothing was sent anywhere.");
  }
  static std::atomic<unsigned long long> counter{0};
  std::wstring path =
      std::wstring(temp_dir) + L"mm_freefall_voice_" +
      std::to_wstring(GetCurrentProcessId()) + L"_" +
      std::to_wstring(GetTickCount64()) + L"_" +
      std::to_wstring(counter.fetch_add(1)) + L".wav";

  // 44-byte canonical WAV header: RIFF / fmt (PCM) / data.
  std::vector<char> header;
  AppendTag(&header, "RIFF");
  AppendU32(&header, static_cast<uint32_t>(36 + pcm.size()));
  AppendTag(&header, "WAVE");
  AppendTag(&header, "fmt ");
  AppendU32(&header, 16);
  AppendU16(&header, WAVE_FORMAT_PCM);
  AppendU16(&header, kChannels);
  AppendU32(&header, kSampleRate);
  AppendU32(&header, kSampleRate * kChannels * kBitsPerSample / 8);
  AppendU16(&header, kChannels * kBitsPerSample / 8);
  AppendU16(&header, kBitsPerSample);
  AppendTag(&header, "data");
  AppendU32(&header, static_cast<uint32_t>(pcm.size()));

  HANDLE file = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                            CREATE_ALWAYS, FILE_ATTRIBUTE_TEMPORARY,
                            nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return Error("NO_RECORDING",
                 "The recording file could not be created. Nothing "
                 "was sent anywhere.");
  }
  auto write_all = [file](const char* data, size_t size) {
    while (size > 0) {
      DWORD written = 0;
      DWORD chunk = static_cast<DWORD>(
          std::min<size_t>(size, 1u << 20));
      if (!WriteFile(file, data, chunk, &written, nullptr) ||
          written == 0) {
        return false;
      }
      data += written;
      size -= written;
    }
    return true;
  };
  bool wrote = write_all(header.data(), header.size()) &&
               write_all(pcm.data(), pcm.size());
  CloseHandle(file);
  if (!wrote) {
    DeleteFileW(path.c_str());
    return Error("NO_RECORDING",
                 "The recording file could not be written. Nothing "
                 "was sent anywhere.");
  }

  Result result;
  result.ok = true;
  result.path = WideToUtf8(path);
  result.bytes = header.size() + pcm.size();
  result.truncated = truncated;
  if (result.path.empty()) {
    DeleteFileW(path.c_str());
    return Error("NO_RECORDING",
                 "The recording path could not be read. Nothing was "
                 "sent anywhere.");
  }
  return result;
}
