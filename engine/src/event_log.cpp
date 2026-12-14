#include "event_log.h"

#include <ctime>
#include <filesystem>
#include <iterator>

namespace playvs {

namespace {

// Caminho UTF-8 (como vem da API) para o sistema; no Windows vira texto largo.
std::filesystem::path pathFromUtf8(const std::string& utf8) {
  const auto* begin = reinterpret_cast<const char8_t*>(utf8.data());
  return std::filesystem::path(std::u8string(begin, begin + utf8.size()));
}

bool openAppend(std::ofstream& f, const std::string& utf8) {
  f.clear();
  f.open(pathFromUtf8(utf8), std::ios::binary | std::ios::app);
  return f.is_open();
}

}  // namespace

std::string utcString(int64_t utcMicros) {
  const std::time_t secs = static_cast<std::time_t>(utcMicros / 1000000);
  const auto micros = static_cast<long>(utcMicros % 1000000);
  std::tm tm{};
#if defined(_WIN32)
  gmtime_s(&tm, &secs);
#else
  gmtime_r(&secs, &tm);
#endif
  char buf[96];
  std::snprintf(buf, sizeof(buf), "%04d-%02d-%02dT%02d:%02d:%02d.%06ldZ", tm.tm_year + 1900, tm.tm_mon + 1,
                tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec, micros);
  return buf;
}

std::string jsonString(const std::string& text) {
  std::string out = "\"";
  for (const char ch : text) {
    const auto c = static_cast<unsigned char>(ch);
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (c < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out += ch;  // UTF-8 passa como está
        }
    }
  }
  out += '"';
  return out;
}

const char* eventTypeName(int32_t type) {
  static const char* const names[] = {
      "DEVICE_OPENED",      "DEVICE_LOST",        "DEVICE_REOPENED",      "ROUTE_LOST",          "ROUTE_RESTORED",
      "INTERRUPTION_BEGAN", "INTERRUPTION_ENDED", "MEDIA_SERVICES_RESET", "SONG_STARTED",        "SONG_ENDED",
      "LATE_CALLBACK",      "MISSED_CALLBACK",    "DISK_UNDERRUN",        "LOOPBACK_GLITCH",     "DRIVER_XRUN",
      "LATE_COMMAND",       "BUFFER_SIZE_CHANGED", "SAMPLE_RATE_CHANGED", "ERROR",
      "JUMP",               "JUMP_MISSED"};
  static_assert(std::size(names) == PV_EV_JUMP_MISSED + 1, "nome faltando para algum PV_EV_*");
  return type >= 0 && type < static_cast<int32_t>(std::size(names)) ? names[type] : "?";
}

const char* deviceTypeName(int32_t type) {
  switch (type) {
    case PV_DEVICE_NULL: return "nulo";
    case PV_DEVICE_ASIO: return "asio";
    case PV_DEVICE_WASAPI_EXCLUSIVE: return "wasapi-exclusivo";
    case PV_DEVICE_IOS: return "ios";
    default: return "?";
  }
}

std::string eventJson(const pv_event& ev) {
  return "{\"type\":\"event\",\"utc\":" + jsonString(utcString(ev.wall_time_us)) +
         ",\"utc_us\":" + std::to_string(ev.wall_time_us) + ",\"event\":" + jsonString(eventTypeName(ev.type)) +
         ",\"clock_sample\":" + std::to_string(ev.clock_sample) + ",\"value\":" + std::to_string(ev.value) +
         ",\"detail\":" + jsonString(ev.detail) + "}";
}

void EventLog::open(const std::string& path) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (file_.is_open()) return;
  path_ = path;
  if (path_.empty()) return;
  openAppend(file_, path_);
}

bool EventLog::enabled() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return !path_.empty();
}

void EventLog::line(const std::string& json) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (path_.empty()) return;
  pending_ += json;
  pending_ += '\n';
  ++pendingLines_;
}

bool EventLog::writeAll(const std::string& text) {
  if (!file_.is_open() && !openAppend(file_, path_)) return false;
  file_.write(text.data(), static_cast<std::streamsize>(text.size()));
  file_.flush();
  const bool ok = file_.good();
  if (!ok) file_.close();  // reabre na próxima tentativa (disco cheio, pendrive que saiu)
  return ok;
}

bool EventLog::flush(int64_t utcMicros) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (path_.empty() || pendingLines_ == 0) return false;
  std::string text;
  if (lostSinceGood_ > 0)
    text = "{\"type\":\"log_gap\",\"utc\":" + jsonString(utcString(utcMicros)) + ",\"utc_us\":" +
           std::to_string(utcMicros) + ",\"lost_lines\":" + std::to_string(lostSinceGood_) + "}\n";
  text += pending_;
  const bool ok = writeAll(text);
  if (ok) {
    lostSinceGood_ = 0;
    failing_ = false;
  } else {
    lostLines_ += pendingLines_;
    lostSinceGood_ += pendingLines_;
  }
  pending_.clear();
  pendingLines_ = 0;
  if (ok) return false;
  const bool first = !failing_;
  failing_ = true;
  return first;
}

void EventLog::close() {
  std::lock_guard<std::mutex> lock(mutex_);
  if (file_.is_open()) file_.close();
}

uint64_t EventLog::lostLines() const {
  std::lock_guard<std::mutex> lock(mutex_);
  return lostLines_;
}

}  // namespace playvs
