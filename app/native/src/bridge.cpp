// Ponte entre o app e o motor (spec 0004, Design). Não inclui a JUCE: a linha do cliente vem de
// um Executor (a linha de mensagens da JUCE no app, uma linha comum nos testes).
//
// Nada aqui roda no callback de áudio. As chamadas pv_* acontecem só dentro de tarefas do
// Executor; a leitura do estado (get_stats e poll_event) também, a cada 50 ms, e o resultado
// fica num cache que a tela lê sem esperar a linha do cliente.
#include "playvs/bridge.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <filesystem>
#include <future>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#endif

#include "bridge_internal.h"
#include "manifest.h"
#include "playvs/engine.h"
#include "playvs/stem_gen.h"
#include "resampler.h"
#include "flac_reader.h"
#include "mp3_reader.h"
#include "wav_reader.h"

namespace playvs::bridge {

namespace {

constexpr auto kPollPeriod = std::chrono::milliseconds(50);
constexpr const char* kNoLevels = "{\"song\":-1,\"stems\":[],\"bus\":[]}";
constexpr std::size_t kMaxCachedEvents = 4096;

struct GenStatus {
  bool running = false;
  bool done = false;
  int song = 0, stem = 0, stems = 0, songs = 0;
  std::string error;
};

struct State {
  ~State() {
    // O app deve chamar pvb_shutdown; se não chamou, o processo está saindo: solta as linhas
    // em vez de abortar no destrutor de std::thread.
    polling.store(false);
    if (poller.joinable()) poller.detach();
    convCancel.store(true);
    for (auto& t : convThreads)
      if (t.joinable()) t.join();  // a conversão confere o cancelamento a cada 4096 quadros
    if (genThread.joinable()) genThread.detach();
  }
  std::mutex lifeMu;  // start/stop
  std::mutex execMu;  // protege o ponteiro do executor (não a execução das tarefas)
  std::shared_ptr<Executor> executor;
  DeviceLister lister = nullptr;
  std::atomic<bool> started{false};
  std::thread::id clientThread;
  std::atomic<int> callTimeoutMs{10000};
  std::atomic<int64_t> lastPollUs{0};
  std::atomic<uint64_t> offClient{0};

  // Só na linha do cliente.
  pv_engine* engine = nullptr;
  std::string deviceName;
  bool keepAwake = false;

  // Cache lido pela tela.
  std::mutex cacheMu;
  std::string statsJson = "{\"open\":false}";
  std::string levelsJson = kNoLevels;
  std::deque<std::string> events;
  std::string lastError;  // detalhe do último evento ERROR

  // Leitura periódica do estado.
  std::thread poller;
  std::atomic<bool> polling{false};
  std::atomic<bool> pollPending{false};
  std::mutex pollMu;
  std::condition_variable pollCv;

  // Conversão de taxa da importação.
  std::mutex convMu;
  bool convRunning = false;
  int convTotal = 0;
  std::atomic<int> convFinished{0};
  std::vector<std::string> convErrors;
  std::vector<std::thread> convThreads;
  std::atomic<bool> convCancel{false};

  // Gerador de músicas de teste.
  std::mutex genMu;
  GenStatus gen;
  std::thread genThread;
};

State& st() {
  static State s;
  return s;
}

std::shared_ptr<Executor> currentExecutor() {
  std::lock_guard<std::mutex> lock(st().execMu);
  return st().executor;
}

int64_t nowUs() {
  return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

// Corta o texto numa fronteira de caractere UTF-8 (o motor corta detail em 127 bytes).
std::string utf8Safe(const char* text, std::size_t len) {
  std::size_t end = len;
  std::size_t i = len;
  while (i > 0 && (static_cast<unsigned char>(text[i - 1]) & 0xC0) == 0x80) --i;  // bytes de continuação
  if (i > 0) {
    const auto lead = static_cast<unsigned char>(text[i - 1]);
    const std::size_t need = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 1;
    if (len - (i - 1) < need) end = i - 1;
  }
  return std::string(text, end);
}

// Toda chamada pv_* passa por aqui: confere a linha (A1 da spec 0004).
void onClient() {
  if (std::this_thread::get_id() != st().clientThread) st().offClient.fetch_add(1);
}

char* dup(const std::string& s) {
  char* out = static_cast<char*>(std::malloc(s.size() + 1));
  if (out == nullptr) return nullptr;
  std::memcpy(out, s.data(), s.size());
  out[s.size()] = '\0';
  return out;
}

std::string num(double v) {
  char buf[64];
  std::snprintf(buf, sizeof buf, "%.6g", v);
  return buf;
}

std::string okJson(const std::string& extra = {}) { return "{\"ok\":true" + extra + "}"; }

std::string errJson(pv_result code, const std::string& why) {
  return std::string("{\"ok\":false,\"code\":") + jsonString(pv_result_name(code)) + ",\"error\":" + jsonString(why) +
         "}";
}

std::string errJson(const std::string& code, const std::string& why) {
  return "{\"ok\":false,\"code\":" + jsonString(code) + ",\"error\":" + jsonString(why) + "}";
}

const char* eventName(int32_t type) {
  switch (type) {
    case PV_EV_DEVICE_OPENED: return "DEVICE_OPENED";
    case PV_EV_DEVICE_LOST: return "DEVICE_LOST";
    case PV_EV_DEVICE_REOPENED: return "DEVICE_REOPENED";
    case PV_EV_ROUTE_LOST: return "ROUTE_LOST";
    case PV_EV_ROUTE_RESTORED: return "ROUTE_RESTORED";
    case PV_EV_INTERRUPTION_BEGAN: return "INTERRUPTION_BEGAN";
    case PV_EV_INTERRUPTION_ENDED: return "INTERRUPTION_ENDED";
    case PV_EV_MEDIA_SERVICES_RESET: return "MEDIA_SERVICES_RESET";
    case PV_EV_SONG_STARTED: return "SONG_STARTED";
    case PV_EV_SONG_ENDED: return "SONG_ENDED";
    case PV_EV_LATE_CALLBACK: return "LATE_CALLBACK";
    case PV_EV_MISSED_CALLBACK: return "MISSED_CALLBACK";
    case PV_EV_DISK_UNDERRUN: return "DISK_UNDERRUN";
    case PV_EV_LOOPBACK_GLITCH: return "LOOPBACK_GLITCH";
    case PV_EV_DRIVER_XRUN: return "DRIVER_XRUN";
    case PV_EV_LATE_COMMAND: return "LATE_COMMAND";
    case PV_EV_BUFFER_SIZE_CHANGED: return "BUFFER_SIZE_CHANGED";
    case PV_EV_SAMPLE_RATE_CHANGED: return "SAMPLE_RATE_CHANGED";
    case PV_EV_ERROR: return "ERROR";
    case PV_EV_JUMP: return "JUMP";
    case PV_EV_JUMP_MISSED: return "JUMP_MISSED";
    default: return "UNKNOWN";
  }
}

std::string eventJson(const pv_event& e) {
  const std::size_t len = strnlen(e.detail, sizeof e.detail);
  return std::string("{\"type\":") + jsonString(eventName(e.type)) + ",\"clock\":" + std::to_string(e.clock_sample) +
         ",\"wall_us\":" + std::to_string(e.wall_time_us) + ",\"value\":" + std::to_string(e.value) +
         ",\"detail\":" + jsonString(utf8Safe(e.detail, len)) + "}";
}

std::string statsJson(const pv_stats& s) {
  std::string o = "{";
  auto add = [&o](const char* key, const std::string& value) {
    if (o.size() > 1) o += ',';
    o += '"';
    o += key;
    o += "\":";
    o += value;
  };
  auto i = [](auto v) { return std::to_string(v); };
  add("sample_rate", i(s.sample_rate));
  add("buffer_frames", i(s.buffer_frames));
  add("output_channels", i(s.output_channels));
  add("input_channels", i(s.input_channels));
  add("output_latency_frames", i(s.output_latency_frames));
  add("input_latency_frames", i(s.input_latency_frames));
  add("roundtrip_frames_measured", i(s.roundtrip_frames_measured));
  add("transport", i(s.transport));
  add("song_index", i(s.song_index));
  add("clock_sample", i(s.clock_sample));
  add("song_position_sample", i(s.song_position_sample));
  add("callbacks", i(s.callbacks));
  add("late_callbacks", i(s.late_callbacks));
  add("missed_callbacks", i(s.missed_callbacks));
  add("disk_underruns", i(s.disk_underruns));
  add("loopback_glitches", i(s.loopback_glitches));
  add("loopback_verifier_overruns", i(s.loopback_verifier_overruns));
  add("driver_xruns", i(s.driver_xruns));
  add("clipped_click", i(s.clipped_samples[PV_BUS_CLICK]));
  add("clipped_band", i(s.clipped_samples[PV_BUS_BAND]));
  add("late_commands", i(s.late_commands));
  add("dropped_events", i(s.dropped_events));
  add("cpu_mean_10s", num(s.cpu_mean_10s));
  add("cpu_p99_10s", num(s.cpu_p99_10s));
  add("cpu_peak_10s", num(s.cpu_peak_10s));
  add("cpu_peak_total", num(s.cpu_peak_total));
  add("private_bytes", i(s.private_bytes));
  o += '}';
  return o;
}

// Medidores (spec 0004, R34): [pico, rms] lineares por stem, na ordem do manifesto, e por bus.
std::string levelsJson(const pv_levels& l) {
  std::string o = "{\"song\":" + std::to_string(l.song_index) + ",\"stems\":[";
  const uint32_t n = std::min<uint32_t>(l.stem_count, PV_MAX_STEMS);
  for (uint32_t i = 0; i < n; ++i)
    o += (i ? ",[" : "[") + num(l.stem_peak[i]) + "," + num(l.stem_rms[i]) + "]";
  o += "],\"bus\":[";
  for (int b = 0; b < PV_BUS_COUNT; ++b) o += (b ? ",[" : "[") + num(l.bus_peak[b]) + "," + num(l.bus_rms[b]) + "]";
  o += "]}";
  return o;
}

// Linha do cliente: lê o estado e os eventos do motor para o cache.
void pollOnClient() {
  State& s = st();
  std::vector<std::string> fresh;
  std::string stats = "{\"open\":false}";
  std::string levels = kNoLevels;
  if (s.engine != nullptr) {
    pv_levels pl{};
    pl.struct_size = sizeof pl;
    onClient();
    if (pv_engine_get_levels(s.engine, &pl) == PV_OK) levels = levelsJson(pl);
    pv_stats ps{};
    ps.struct_size = sizeof ps;
    onClient();
    if (pv_engine_get_stats(s.engine, &ps) == PV_OK)
      stats = "{\"open\":true,\"device\":" + jsonString(s.deviceName) + ",\"stats\":" + statsJson(ps) + "}";
    pv_event ev{};
    ev.struct_size = sizeof ev;
    onClient();
    while (pv_engine_poll_event(s.engine, &ev) == 1) {
      fresh.push_back(eventJson(ev));
      if (ev.type == PV_EV_ERROR) {
        std::lock_guard<std::mutex> lock(s.cacheMu);
        s.lastError = utf8Safe(ev.detail, strnlen(ev.detail, sizeof ev.detail));
      }
    }
  }
  std::lock_guard<std::mutex> lock(s.cacheMu);
  s.statsJson = std::move(stats);
  s.levelsJson = std::move(levels);
  s.lastPollUs.store(nowUs());
  for (auto& e : fresh) {
    if (s.events.size() >= kMaxCachedEvents) s.events.pop_front();
    s.events.push_back(std::move(e));
  }
}

void pollerLoop() {
  State& s = st();
  while (s.polling.load()) {
    if (!s.pollPending.exchange(true)) {
      const auto ex = currentExecutor();
      const bool posted = ex != nullptr && ex->post([] {
        pollOnClient();
        st().pollPending.store(false);
      });
      if (!posted) s.pollPending.store(false);
    }
    std::unique_lock<std::mutex> lock(s.pollMu);
    s.pollCv.wait_for(lock, kPollPeriod, [&s] { return !s.polling.load(); });
  }
}

// Roda fn na linha do cliente e espera o texto que ela devolve.
template <typename Fn>
std::string onClientThread(Fn fn) {
  State& s = st();
  if (!s.started.load()) return errJson("NOT_STARTED", "a ponte não foi iniciada (pvb_init)");
  if (std::this_thread::get_id() == s.clientThread) return fn();
  auto task = std::make_shared<std::packaged_task<std::string()>>(std::move(fn));
  std::future<std::string> result = task->get_future();
  const auto ex = currentExecutor();
  if (ex == nullptr || !ex->post([task] { (*task)(); }))
    return errJson("NOT_STARTED", "a linha do cliente já parou");
  // Com prazo: um driver travado não prende quem chamou. A tarefa segue na fila e roda depois.
  if (result.wait_for(std::chrono::milliseconds(s.callTimeoutMs.load())) != std::future_status::ready)
    return errJson("TIMEOUT", "a linha do motor não respondeu a tempo (driver travado?)");
  try {
    return result.get();
  } catch (const std::exception& e) {
    return errJson("EXCEPTION", e.what());
  }
}

void setKeepAwake(bool on) {
  State& s = st();
  if (s.keepAwake == on) return;
  s.keepAwake = on;
#if defined(_WIN32)
  SetThreadExecutionState(on ? (ES_CONTINUOUS | ES_DISPLAY_REQUIRED | ES_SYSTEM_REQUIRED) : ES_CONTINUOUS);
#endif
}

// Na linha do cliente.
std::string closeOnClient() {
  State& s = st();
  if (s.engine == nullptr) return okJson();
  onClient();
  pv_engine_stop(s.engine, PV_NOW);
  onClient();
  pv_engine_close_device(s.engine);
  pollOnClient();  // os últimos eventos vão para o cache antes de o motor sumir
  onClient();
  pv_engine_destroy(s.engine);
  s.engine = nullptr;
  s.deviceName.clear();
  setKeepAwake(false);
  std::lock_guard<std::mutex> lock(s.cacheMu);
  s.statsJson = "{\"open\":false}";
  s.levelsJson = kNoLevels;
  return okJson();
}

// Motivo do ERROR que a última operação gerou (o evento fica também no cache).
std::string lastErrorDetail() {
  State& s = st();
  pollOnClient();
  std::lock_guard<std::mutex> lock(s.cacheMu);
  return s.lastError;
}

// Esquece o motivo antigo antes de uma operação que pode falhar.
void clearLastError() {
  State& s = st();
  pollOnClient();
  std::lock_guard<std::mutex> lock(s.cacheMu);
  s.lastError.clear();
}

std::string commandResult(pv_result r) { return r == PV_OK ? okJson() : errJson(r, pv_result_name(r)); }

std::filesystem::path fromUtf8(const char* s) {
  return std::filesystem::path(std::u8string(reinterpret_cast<const char8_t*>(s)));
}

std::string toUtf8(const std::filesystem::path& p) {
  const std::u8string u = p.u8string();
  return std::string(u.begin(), u.end());
}

}  // namespace

std::string jsonString(const std::string& text) {
  std::string o = "\"";
  for (const char ch : text) {
    const auto c = static_cast<unsigned char>(ch);
    switch (c) {
      case '"': o += "\\\""; break;
      case '\\': o += "\\\\"; break;
      case '\n': o += "\\n"; break;
      case '\r': o += "\\r"; break;
      case '\t': o += "\\t"; break;
      default:
        if (c < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof buf, "\\u%04x", c);
          o += buf;
        } else {
          o += ch;
        }
    }
  }
  o += '"';
  return o;
}

bool start(std::unique_ptr<Executor> executor, DeviceLister lister) {
  State& s = st();
  std::lock_guard<std::mutex> life(s.lifeMu);
  if (s.started.load() || executor == nullptr) return false;
  {
    std::lock_guard<std::mutex> lock(s.execMu);
    s.executor = std::move(executor);
  }
  s.lister = lister;
  s.offClient.store(0);
  s.lastPollUs.store(nowUs());
  {
    std::lock_guard<std::mutex> lock(s.cacheMu);
    s.statsJson = "{\"open\":false}";
    s.levelsJson = kNoLevels;
    s.events.clear();
  }
  std::promise<std::thread::id> id;
  currentExecutor()->post([&id] { id.set_value(std::this_thread::get_id()); });
  s.clientThread = id.get_future().get();
  s.started.store(true);
  s.polling.store(true);
  s.pollPending.store(false);
  s.poller = std::thread(pollerLoop);
  return true;
}

void stop() {
  State& s = st();
  std::lock_guard<std::mutex> life(s.lifeMu);
  if (!s.started.load()) return;
  {
    std::lock_guard<std::mutex> lock(s.pollMu);
    s.polling.store(false);
  }
  s.pollCv.notify_all();
  if (s.poller.joinable()) s.poller.join();
  onClientThread([] { return closeOnClient(); });
  s.started.store(false);
  std::shared_ptr<Executor> ex;
  {
    std::lock_guard<std::mutex> lock(s.execMu);
    ex = std::move(s.executor);
  }
  ex->shutdown();
  // O gerador não tem como cancelar: se ainda estiver gravando, segue até o fim sozinho.
  if (s.genThread.joinable()) s.genThread.detach();
}

uint64_t callsOffClientThread() { return st().offClient.load(); }

void setCallTimeoutForTests(int milliseconds) { st().callTimeoutMs.store(milliseconds); }

}  // namespace playvs::bridge

using namespace playvs::bridge;

extern "C" {

uint32_t pvb_api_version(void) { return PVB_API_VERSION; }

void pvb_free(char* text) { std::free(text); }

void pvb_shutdown(void) { stop(); }

char* pvb_devices_json(int32_t device_type) {
  return dup(onClientThread([device_type]() -> std::string {
    State& s = st();
    if (s.lister == nullptr) return okJson(",\"devices\":[],\"default\":-1");
    int32_t def = -1;
    const std::vector<std::string> names = s.lister(device_type, &def);
    std::string list = "[";
    for (std::size_t i = 0; i < names.size(); ++i) list += (i ? "," : "") + jsonString(names[i]);
    list += "]";
    return okJson(",\"devices\":" + list + ",\"default\":" + std::to_string(def));
  }));
}

char* pvb_open(int32_t device_type, const char* name, uint32_t buffer_frames, int32_t loopback_input,
               const char* log_path) {
  const std::string dev = name != nullptr ? name : "";
  const std::string log = log_path != nullptr ? log_path : "";
  return dup(onClientThread([=]() -> std::string {
    State& s = st();
    closeOnClient();
    pv_config cfg{};
    cfg.struct_size = sizeof cfg;
    cfg.sample_rate = 48000;
    cfg.buffer_frames = buffer_frames;
    cfg.read_ahead_ms = 2000;
    cfg.device_type = device_type;
    cfg.loopback_input = loopback_input;
    cfg.device_name = dev.empty() ? nullptr : dev.c_str();
    cfg.log_path = log.empty() ? nullptr : log.c_str();
    pv_engine* e = nullptr;
    onClient();
    pv_result r = pv_engine_create(&cfg, &e);
    if (r != PV_OK) return errJson(r, "o motor não foi criado: " + std::string(pv_result_name(r)));
    s.engine = e;
    clearLastError();
    onClient();
    r = pv_engine_open_device(e);
    if (r != PV_OK) {
      const std::string why = lastErrorDetail();
      onClient();
      pv_engine_destroy(e);
      s.engine = nullptr;
      std::lock_guard<std::mutex> lock(s.cacheMu);
      s.statsJson = "{\"open\":false}";
      s.levelsJson = kNoLevels;
      return errJson(r, why.empty() ? std::string("o aparelho não abriu: ") + pv_result_name(r) : why);
    }
    s.deviceName = dev;
    pv_stats ps{};
    ps.struct_size = sizeof ps;
    onClient();
    pv_engine_get_stats(e, &ps);
    pollOnClient();
    return okJson(",\"stats\":" + statsJson(ps));
  }));
}

char* pvb_close(void) {
  return dup(onClientThread([] { return closeOnClient(); }));
}

char* pvb_set_playlist(const char* manifest_paths) { return pvb_set_playlist_at(manifest_paths, 0); }

char* pvb_set_playlist_at(const char* manifest_paths, int64_t start_sample) {
  const std::string joined = manifest_paths != nullptr ? manifest_paths : "";
  return dup(onClientThread([joined, start_sample]() -> std::string {
    State& s = st();
    if (s.engine == nullptr) return errJson(PV_ERR_STATE, "aparelho fechado");
    std::vector<std::string> paths;
    std::size_t at = 0;
    while (at <= joined.size()) {
      const std::size_t end = std::min(joined.find('\n', at), joined.size());
      if (end > at) paths.push_back(joined.substr(at, end - at));
      at = end + 1;
    }
    if (paths.empty()) return errJson(PV_ERR_INVALID_ARG, "lista vazia");
    std::vector<const char*> ptrs;
    for (const auto& p : paths) ptrs.push_back(p.c_str());
    clearLastError();
    onClient();
    const pv_result r =
        pv_engine_set_playlist_at(s.engine, ptrs.data(), static_cast<uint32_t>(ptrs.size()), 0, start_sample);
    if (r != PV_OK) {
      const std::string why = lastErrorDetail();
      return errJson(r, why.empty() ? pv_result_name(r) : why);
    }
    return okJson();
  }));
}

char* pvb_set_output_profile(const char* name, int32_t click_channel, int32_t band_channel, float click_gain_db,
                             float band_gain_db) {
  const std::string n = name != nullptr ? name : "";
  return dup(onClientThread([=]() -> std::string {
    State& s = st();
    if (s.engine == nullptr) return errJson(PV_ERR_STATE, "aparelho fechado");
    pv_output_profile p{};
    p.struct_size = sizeof p;
    std::snprintf(p.name, sizeof p.name, "%s", n.c_str());
    p.channel_for_bus[PV_BUS_CLICK] = click_channel;
    p.channel_for_bus[PV_BUS_BAND] = band_channel;
    p.gain_db_for_bus[PV_BUS_CLICK] = click_gain_db;
    p.gain_db_for_bus[PV_BUS_BAND] = band_gain_db;
    onClient();
    return commandResult(pv_engine_set_output_profile(s.engine, &p));
  }));
}

static char* transportCommand(pv_result (*fn)(pv_engine*, int64_t), bool awake) {
  return dup(onClientThread([fn, awake]() -> std::string {
    State& s = st();
    if (s.engine == nullptr) return errJson(PV_ERR_STATE, "aparelho fechado");
    onClient();
    const pv_result r = fn(s.engine, PV_NOW);
    if (r == PV_OK) setKeepAwake(awake);
    return commandResult(r);
  }));
}

char* pvb_play(void) { return transportCommand(&pv_engine_play, true); }
char* pvb_stop(void) { return transportCommand(&pv_engine_stop, false); }
char* pvb_next_song(void) { return transportCommand(&pv_engine_next_song, true); }

char* pvb_set_stem_gain(const char* stem_id, float gain_db) {
  const std::string id = stem_id != nullptr ? stem_id : "";
  return dup(onClientThread([=]() -> std::string {
    State& s = st();
    if (s.engine == nullptr) return errJson(PV_ERR_STATE, "aparelho fechado");
    onClient();
    return commandResult(pv_engine_set_stem_gain(s.engine, id.c_str(), gain_db, PV_NOW));
  }));
}

char* pvb_set_jump(int64_t from_frame, int64_t to_frame, int32_t repeat) {
  return dup(onClientThread([=]() -> std::string {
    State& s = st();
    if (s.engine == nullptr) return errJson(PV_ERR_STATE, "aparelho fechado");
    onClient();
    return commandResult(pv_engine_set_jump(s.engine, from_frame, to_frame, repeat, PV_NOW));
  }));
}

char* pvb_fade_stop(uint32_t duration_ms) {
  return dup(onClientThread([=]() -> std::string {
    State& s = st();
    if (s.engine == nullptr) return errJson(PV_ERR_STATE, "aparelho fechado");
    onClient();
    const pv_result r = pv_engine_fade_stop(s.engine, duration_ms * 48u, PV_NOW);
    if (r == PV_OK) setKeepAwake(false);
    return commandResult(r);
  }));
}

char* pvb_clear_jump(void) { return transportCommand(&pv_engine_clear_jump, true); }

char* pvb_pad_load(int32_t layer, const char* wav_path, uint32_t fade_ms) {
  const std::string path = wav_path != nullptr ? wav_path : "";
  return dup(onClientThread([=]() -> std::string {
    State& s = st();
    if (s.engine == nullptr) return errJson(PV_ERR_STATE, "aparelho fechado");
    onClient();
    return commandResult(pv_engine_pad_load(s.engine, layer, path.c_str(), fade_ms * 48u));
  }));
}

char* pvb_pad_set(int32_t layer, int32_t on, uint32_t fade_ms) {
  return dup(onClientThread([=]() -> std::string {
    State& s = st();
    if (s.engine == nullptr) return errJson(PV_ERR_STATE, "aparelho fechado");
    onClient();
    return commandResult(pv_engine_pad_set(s.engine, layer, on, fade_ms * 48u));
  }));
}

char* pvb_pad_set_gain(int32_t layer, float gain_db) {
  return dup(onClientThread([=]() -> std::string {
    State& s = st();
    if (s.engine == nullptr) return errJson(PV_ERR_STATE, "aparelho fechado");
    onClient();
    return commandResult(pv_engine_pad_set_gain(s.engine, layer, gain_db));
  }));
}

char* pvb_keep_awake(int32_t on) {
  return dup(onClientThread([on]() -> std::string {
    setKeepAwake(on != 0);
    return okJson();
  }));
}

char* pvb_stats_json(void) {
  State& s = st();
  std::lock_guard<std::mutex> lock(s.cacheMu);
  // "stale": a linha do cliente não lê o motor há mais de 1 s (driver travado nela).
  const int64_t last = s.lastPollUs.load();
  const bool stale = s.started.load() && nowUs() - last > 1000000;
  if (!stale || s.statsJson.size() < 2) return dup(s.statsJson);
  return dup(s.statsJson.substr(0, s.statsJson.size() - 1) + ",\"stale\":true}");
}

char* pvb_levels_json(void) {
  State& s = st();
  std::lock_guard<std::mutex> lock(s.cacheMu);
  return dup(s.levelsJson);
}

char* pvb_poll_events_json(void) {
  State& s = st();
  std::deque<std::string> taken;
  {
    std::lock_guard<std::mutex> lock(s.cacheMu);
    taken.swap(s.events);
  }
  std::string o = "[";
  for (std::size_t i = 0; i < taken.size(); ++i) o += (i ? "," : "") + taken[i];
  o += "]";
  return dup(o);
}

char* pvb_song_info(const char* manifest_path) {
  if (manifest_path == nullptr) return dup(errJson(PV_ERR_INVALID_ARG, "caminho vazio"));
  playvs::SongManifest m;
  std::string error;
  const pv_result r = playvs::loadManifest(manifest_path, m, &error);
  if (r != PV_OK) return dup(errJson(r, error));
  int64_t frames = 0;
  std::string stems = "[";
  for (std::size_t i = 0; i < m.stems.size(); ++i) {
    const auto& stem = m.stems[i];
    playvs::WavReader reader;
    const pv_result wr = reader.open(stem.path.c_str());
    if (wr != PV_OK) return dup(errJson(wr, reader.error()));
    frames = std::max(frames, reader.info().frames);
    stems += (i ? "," : "") + std::string("{\"id\":") + jsonString(stem.id) + ",\"file\":" + jsonString(stem.file) +
             ",\"role\":" + jsonString(stem.role) + ",\"bus\":" + std::to_string(stem.bus) +
             ",\"gainDb\":" + num(stem.gain_db) + ",\"channels\":" + std::to_string(reader.info().channels) +
             ",\"frames\":" + std::to_string(reader.info().frames) + "}";
  }
  stems += "]";
  return dup(okJson(",\"title\":" + jsonString(m.title) + ",\"frames\":" + std::to_string(frames) +
                    ",\"stems\":" + stems));
}

char* pvb_scan_folder(const char* folder) {
  if (folder == nullptr) return dup(errJson(PV_ERR_INVALID_ARG, "pasta vazia"));
  namespace fs = std::filesystem;
  std::error_code ec;
  const fs::path dir = fromUtf8(folder);
  if (!fs::is_directory(dir, ec)) return dup(errJson(PV_ERR_IO, "pasta não encontrada: " + std::string(folder)));
  std::vector<fs::path> wavs;
  for (fs::directory_iterator it(dir, ec), end; !ec && it != end; it.increment(ec)) {
    if (!it->is_regular_file(ec)) continue;
    std::string ext = toUtf8(it->path().extension());
    std::transform(ext.begin(), ext.end(), ext.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    if (ext == ".wav" || ext == ".mp3" || ext == ".flac") wavs.push_back(it->path());
  }
  if (ec) return dup(errJson(PV_ERR_IO, "não consegui ler a pasta: " + ec.message()));
  std::sort(wavs.begin(), wavs.end());
  std::string files = "[";
  for (std::size_t i = 0; i < wavs.size(); ++i) {
    const std::string path = toUtf8(wavs[i]);
    files += (i ? "," : "") + std::string("{\"file\":") + jsonString(toUtf8(wavs[i].filename()));
    if (playvs::convert::isMp3Path(path)) {
      // MP3: sempre decodificado para WAV a 48 kHz na importação (spec 0004, R33).
      playvs::convert::Mp3Reader mp3;
      if (mp3.open(path) != PV_OK) {
        files += ",\"ok\":false,\"convertible\":false,\"channels\":0,\"sampleRate\":0,\"frames\":0,\"error\":" +
                 jsonString(mp3.error()) + "}";
        continue;
      }
      const playvs::convert::Resampler rs(mp3.info().sample_rate, playvs::convert::kTargetRate);
      files += ",\"ok\":false,\"convertible\":" + std::string(rs.ok() ? "true" : "false") +
               ",\"channels\":" + std::to_string(mp3.info().channels) +
               ",\"sampleRate\":" + std::to_string(mp3.info().sample_rate) +
               ",\"frames\":" + std::to_string(mp3.info().frames) +
               ",\"error\":" + jsonString(rs.ok() ? path + ": MP3, vira WAV de 48 kHz na importação" : path + ": " + rs.error()) +
               "}";
      continue;
    }
    if (playvs::convert::isFlacPath(path)) {
      // FLAC (stems da nuvem): sempre decodificado para WAV a 48 kHz na importação (spec 0016, R3).
      playvs::convert::FlacReader flac;
      if (flac.open(path) != PV_OK) {
        files += ",\"ok\":false,\"convertible\":false,\"channels\":0,\"sampleRate\":0,\"frames\":0,\"error\":" +
                 jsonString(flac.error()) + "}";
        continue;
      }
      const playvs::convert::Resampler rs(flac.info().sample_rate, playvs::convert::kTargetRate);
      files += ",\"ok\":false,\"convertible\":" + std::string(rs.ok() ? "true" : "false") +
               ",\"channels\":" + std::to_string(flac.info().channels) +
               ",\"sampleRate\":" + std::to_string(flac.info().sample_rate) +
               ",\"frames\":" + std::to_string(flac.info().frames) +
               ",\"error\":" + jsonString(rs.ok() ? path + ": FLAC, vira WAV de 48 kHz na importação" : path + ": " + rs.error()) +
               "}";
      continue;
    }
    playvs::WavReader reader;
    const pv_result r = reader.open(path.c_str());
    if (r == PV_OK) {
      files += ",\"ok\":true,\"convertible\":false,\"channels\":" + std::to_string(reader.info().channels) +
               ",\"sampleRate\":" + std::to_string(reader.info().sample_rate) +
               ",\"frames\":" + std::to_string(reader.info().frames) + ",\"error\":\"\"}";
      continue;
    }
    // Fora de 48 kHz: confere se o conversor da importação aceita (spec 0004, R18).
    const std::string why = reader.error();
    playvs::WavReader any;
    bool convertible = false;
    if (r == PV_ERR_FORMAT && any.open(path.c_str(), true) == PV_OK) {
      const playvs::convert::Resampler rs(any.info().sample_rate, playvs::convert::kTargetRate);
      convertible = rs.ok();
      files += ",\"ok\":false,\"convertible\":" + std::string(convertible ? "true" : "false") +
               ",\"channels\":" + std::to_string(any.info().channels) +
               ",\"sampleRate\":" + std::to_string(any.info().sample_rate) +
               ",\"frames\":" + std::to_string(any.info().frames) +
               ",\"error\":" + jsonString(convertible ? why : path + ": " + rs.error()) + "}";
    } else {
      files += ",\"ok\":false,\"convertible\":false,\"channels\":0,\"sampleRate\":0,\"frames\":0,\"error\":" +
               jsonString(why) + "}";
    }
  }
  files += "]";
  return dup(okJson(",\"files\":" + files));
}

char* pvb_gen_stems_start(const char* out_folder, int32_t songs, double minutes) {
  State& s = st();
  if (out_folder == nullptr) return dup(errJson(PV_ERR_INVALID_ARG, "pasta vazia"));
  playvs::stemgen::Options options;
  options.out = fromUtf8(out_folder);
  options.songs = songs;
  options.minutes = minutes;
  if (const std::string why = playvs::stemgen::validate(options); !why.empty())
    return dup(errJson(PV_ERR_INVALID_ARG, why));
  std::lock_guard<std::mutex> lock(s.genMu);
  if (s.gen.running) return dup(errJson(PV_ERR_STATE, "o gerador já está rodando"));
  if (s.genThread.joinable()) s.genThread.join();
  s.gen = GenStatus{};
  s.gen.running = true;
  s.gen.songs = songs;
  s.genThread = std::thread([options] {
    std::string error;
    const bool ok = playvs::stemgen::generate(options, &error, [](int song, int stem, int stems) {
      std::lock_guard<std::mutex> l(st().genMu);
      st().gen.song = song;
      st().gen.stem = stem;
      st().gen.stems = stems;
    });
    std::lock_guard<std::mutex> l(st().genMu);
    st().gen.running = false;
    st().gen.done = ok;
    st().gen.error = ok ? std::string() : error;
  });
  return dup(okJson(",\"bytes\":" + std::to_string(playvs::stemgen::expectedBytes(options))));
}

char* pvb_gen_stems_status(void) {
  State& s = st();
  std::lock_guard<std::mutex> lock(s.genMu);
  const GenStatus& g = s.gen;
  return dup(std::string("{\"running\":") + (g.running ? "true" : "false") + ",\"done\":" + (g.done ? "true" : "false") +
             ",\"song\":" + std::to_string(g.song) + ",\"stem\":" + std::to_string(g.stem) +
             ",\"stems\":" + std::to_string(g.stems) + ",\"songs\":" + std::to_string(g.songs) +
             ",\"error\":" + jsonString(g.error) + "}");
}

char* pvb_convert_start(const char* jobs) {
  State& s = st();
  if (jobs == nullptr) return dup(errJson(PV_ERR_INVALID_ARG, "lista vazia"));
  std::vector<std::pair<std::string, std::string>> list;
  const std::string text = jobs;
  std::size_t at = 0;
  while (at < text.size()) {
    const std::size_t end = std::min(text.find('\n', at), text.size());
    const std::string line = text.substr(at, end - at);
    at = end + 1;
    if (line.empty()) continue;
    const std::size_t tab = line.find('\t');
    if (tab == std::string::npos) return dup(errJson(PV_ERR_INVALID_ARG, "linha sem tab: " + line));
    list.emplace_back(line.substr(0, tab), line.substr(tab + 1));
  }
  if (list.empty()) return dup(errJson(PV_ERR_INVALID_ARG, "lista vazia"));
  std::lock_guard<std::mutex> lock(s.convMu);
  if (s.convRunning) return dup(errJson(PV_ERR_STATE, "a conversão já está rodando"));
  for (auto& t : s.convThreads)
    if (t.joinable()) t.join();
  s.convThreads.clear();
  s.convRunning = true;
  s.convTotal = static_cast<int>(list.size());
  s.convFinished.store(0);
  s.convErrors.clear();
  s.convCancel.store(false);
  auto shared = std::make_shared<std::vector<std::pair<std::string, std::string>>>(std::move(list));
  auto next = std::make_shared<std::atomic<std::size_t>>(0);
  auto alive = std::make_shared<std::atomic<int>>(0);
  const unsigned hw = std::max(1u, std::thread::hardware_concurrency());
  const int workers = static_cast<int>(std::min<std::size_t>({4u, hw, shared->size()}));
  alive->store(workers);
  auto work = [shared, next, alive] {
    State& st2 = st();
    for (;;) {
      if (st2.convCancel.load()) break;
      const std::size_t i = next->fetch_add(1);
      if (i >= shared->size()) break;
      std::string why;
      const auto& job = (*shared)[i];
      pv_result r = PV_ERR_IO;
      try {
        r = playvs::convert::convertFile(job.first, job.second, &why, &st2.convCancel);
      } catch (const std::exception& e) {
        why = job.first + ": " + e.what();
      } catch (...) {
        why = job.first + ": erro inesperado na conversão";
      }
      if (r != PV_OK) {
        std::lock_guard<std::mutex> l(st2.convMu);
        st2.convErrors.push_back(why);
      }
      st2.convFinished.fetch_add(1);
    }
    if (alive->fetch_sub(1) == 1) {
      std::lock_guard<std::mutex> l(st2.convMu);
      st2.convRunning = false;
    }
  };
  int started = 0;
  try {
    for (; started < workers; ++started) s.convThreads.emplace_back(work);
  } catch (...) {
    // Linhas que não nasceram: tira da conta para o "running" voltar a false.
    if (started == 0) {
      s.convRunning = false;
      return dup(errJson(PV_ERR_IO, "não consegui criar a linha da conversão"));
    }
    alive->fetch_sub(workers - started);
  }
  return dup(okJson(",\"workers\":" + std::to_string(workers)));
}

char* pvb_convert_status(void) {
  State& s = st();
  std::lock_guard<std::mutex> lock(s.convMu);
  std::string errors = "[";
  for (std::size_t i = 0; i < s.convErrors.size(); ++i) errors += (i ? "," : "") + jsonString(s.convErrors[i]);
  errors += "]";
  return dup(std::string("{\"running\":") + (s.convRunning ? "true" : "false") +
             ",\"total\":" + std::to_string(s.convTotal) + ",\"finished\":" + std::to_string(s.convFinished.load()) +
             ",\"errors\":" + errors + "}");
}

}  // extern "C"
