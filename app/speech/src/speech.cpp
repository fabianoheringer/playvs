// Reconhecimento de fala (spec 0006): casca fina sobre o whisper.cpp.
#include "playvs/speech.h"

#include <whisper.h>

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>

namespace {

char* dup(const std::string& s) {
  char* out = static_cast<char*>(std::malloc(s.size() + 1));
  if (out == nullptr) return nullptr;
  std::memcpy(out, s.c_str(), s.size() + 1);
  return out;
}

std::string json_string(const std::string& s) {
  std::string out = "\"";
  for (unsigned char c : s) {
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (c < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof buf, "\\u%04x", c);
          out += buf;
        } else {
          out += static_cast<char>(c);
        }
    }
  }
  return out + "\"";
}

char* error(const std::string& why) { return dup("{\"ok\":false,\"error\":" + json_string(why) + "}"); }

void quiet_log(enum ggml_log_level, const char*, void*) {}

}  // namespace

extern "C" {

uint32_t pvs_api_version(void) { return PVS_API_VERSION; }

void* pvs_open(const char* model_path) {
  if (model_path == nullptr) return nullptr;
  whisper_log_set(quiet_log, nullptr);
  whisper_context_params cp = whisper_context_default_params();
  cp.use_gpu = false;
  return whisper_init_from_file_with_params(model_path, cp);
}

void pvs_close(void* ctx) {
  if (ctx != nullptr) whisper_free(static_cast<whisper_context*>(ctx));
}

void pvs_free(char* text) { std::free(text); }

char* pvs_transcribe(void* ctx, const float* samples, int32_t count, const char* language, const char* prompt) {
  if (ctx == nullptr) return error("contexto nulo");
  if (samples == nullptr || count <= 0) return dup("{\"ok\":true,\"text\":\"\",\"language\":\"\"}");
  auto* w = static_cast<whisper_context*>(ctx);
  whisper_full_params p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
  const unsigned hw = std::thread::hardware_concurrency();
  p.n_threads = static_cast<int>(std::clamp(hw == 0 ? 2u : hw, 1u, 4u));
  p.no_context = true;
  p.single_segment = true;
  p.no_timestamps = true;
  p.print_progress = false;
  p.print_realtime = false;
  p.print_special = false;
  p.print_timestamps = false;
  p.suppress_blank = true;
  p.temperature = 0.0f;
  p.max_tokens = 24;
  p.language = (language == nullptr || *language == '\0') ? "auto" : language;
  p.detect_language = false;
  p.initial_prompt = prompt;
  if (whisper_full(w, p, samples, count) != 0) return error("whisper_full falhou");
  std::string text;
  const int n = whisper_full_n_segments(w);
  for (int i = 0; i < n; i++) {
    const char* t = whisper_full_get_segment_text(w, i);
    if (t != nullptr) text += t;
  }
  const char* lang = whisper_lang_str(whisper_full_lang_id(w));
  return dup("{\"ok\":true,\"text\":" + json_string(text) + ",\"language\":" + json_string(lang ? lang : "") + "}");
}

}  // extern "C"
