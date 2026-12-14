// playvs-poc: comandos "devices", "gen-stems", "play", "latency", "listen" e "report" (spec 0002).
#if defined(_WIN32)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>  // GetSystemPowerStatus: bateria no relatório
#endif

#include <juce_audio_devices/juce_audio_devices.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <map>
#include <iterator>
#include <memory>
#include <string>
#include <vector>

#include "device.h"
#include "engine_internal.h"
#include "event_log.h"
#include "juce_device.h"
#include "loopback_checker.h"
#include "playvs/engine.h"
#include "playvs/stem_gen.h"

namespace {

int listDevices() {
  juce::AudioDeviceManager manager;
  juce::OwnedArray<juce::AudioIODeviceType> types;
  manager.createAudioDeviceTypes(types);
  for (auto* type : types) {
    type->scanForDevices();
    std::printf("%s\n", type->getTypeName().toRawUTF8());
    const auto outputs = type->getDeviceNames(false);
    for (const auto& name : outputs) {
      std::unique_ptr<juce::AudioIODevice> device(type->createDevice(name, name));
      if (device == nullptr) continue;
      std::printf("  %s: %d saidas, %d entradas\n", name.toRawUTF8(),
                  device->getOutputChannelNames().size(), device->getInputChannelNames().size());
    }
  }
  return 0;
}

// playvs-poc gen-stems --out testes/stems [--songs 3] [--minutes 5]
int genStems(int argc, char* argv[]) {
  playvs::stemgen::Options options;
  for (int i = 2; i < argc; ++i) {
    const std::string arg = argv[i];
    if (i + 1 >= argc) {
      std::fprintf(stderr, "falta o valor de %s\n", arg.c_str());
      return 1;
    }
    const char* value = argv[++i];
    char* end = nullptr;
    if (arg == "--out") {
      options.out = value;  // caminho na codificação do sistema, como veio da linha de comando
    } else if (arg == "--songs") {
      options.songs = static_cast<int>(std::strtol(value, &end, 10));
    } else if (arg == "--minutes") {
      options.minutes = std::strtod(value, &end);
    } else {
      std::fprintf(stderr, "opcao desconhecida: %s\n", arg.c_str());
      return 1;
    }
    if (end != nullptr && *end != '\0') {
      std::fprintf(stderr, "valor invalido para %s: %s\n", arg.c_str(), value);
      return 1;
    }
  }
  if (const std::string why = playvs::stemgen::validate(options); !why.empty()) {
    std::fprintf(stderr, "%s\n", why.c_str());
    return 1;
  }
  const double gb = static_cast<double>(playvs::stemgen::expectedBytes(options)) / 1e9;
  std::printf("Gerando %d musica(s) de %.2f min com 24 stems em %s (%.2f GB)\n", options.songs, options.minutes,
              options.out.string().c_str(), gb);
  std::string error;
  const bool ok = playvs::stemgen::generate(options, &error, [](int song, int stem, int stems) {
    std::printf("\r  musica %d: stem %d de %d", song, stem, stems);
    if (stem == stems) std::printf("\n");
    std::fflush(stdout);
  });
  if (!ok) {
    std::fprintf(stderr, "\nerro: %s\n", error.c_str());
    return 1;
  }
  std::printf("Pronto. Um poc-manifest.json em cada pasta musica-N.\n");
  return 0;
}

std::atomic<bool> gInterrupted{false};
extern "C" void onSignal(int) { gInterrupted.store(true); }

int64_t utcMicrosNow() {
  using namespace std::chrono;
  return duration_cast<microseconds>(system_clock::now().time_since_epoch()).count();
}

// Energia do notebook (A17). No iPad entra com o app de teste (fase 2).
std::string powerJson() {
#if defined(_WIN32)
  SYSTEM_POWER_STATUS ps{};
  if (GetSystemPowerStatus(&ps) != 0) {
    const std::string ac = ps.ACLineStatus == 1 ? "true" : ps.ACLineStatus == 0 ? "false" : "null";
    const std::string pct = ps.BatteryLifePercent == 255 ? "null" : std::to_string(ps.BatteryLifePercent);
    return "{\"on_ac\":" + ac + ",\"battery_percent\":" + pct + "}";
  }
#endif
  return "null";
}

// Cada execução grava o seu log: acrescentar a um arquivo antigo misturava execuções no
// relatório (visto no notebook em 12/12/2026).
bool logPathFree(const std::string& path) {
  if (path.empty() || !juce::File(juce::File::getCurrentWorkingDirectory().getChildFile(juce::String::fromUTF8(path.c_str()))).exists())
    return true;
  std::fprintf(stderr, "o log %s ja existe; use outro nome (cada execucao grava o seu)\n", path.c_str());
  return false;
}

// Linha "host" (ou "power") do log: o que o motor não sabe sobre o sistema.
std::string hostJson(const char* type, const std::string& program) {
  const int64_t now = utcMicrosNow();
  std::string j = "{\"type\":\"" + std::string(type) + "\",\"utc\":" + playvs::jsonString(playvs::utcString(now)) +
                  ",\"utc_us\":" + std::to_string(now);
  if (std::string(type) == "host") {
    j += ",\"program\":" + playvs::jsonString(program) +
         ",\"os\":" + playvs::jsonString(juce::SystemStats::getOperatingSystemName().toStdString()) +
         ",\"cpu\":" + playvs::jsonString(juce::SystemStats::getCpuModel().toStdString()) +
         ",\"machine\":" +
         playvs::jsonString((juce::SystemStats::getDeviceManufacturer() + " " + juce::SystemStats::getDeviceDescription())
                                .trim()
                                .toStdString());
  }
  return j + ",\"power\":" + powerJson() + "}";
}

const char* eventName(int32_t type) {
  static const char* const names[] = {
      "DEVICE_OPENED",     "DEVICE_LOST",          "DEVICE_REOPENED",     "ROUTE_LOST",      "ROUTE_RESTORED",
      "INTERRUPTION_BEGAN", "INTERRUPTION_ENDED",  "MEDIA_SERVICES_RESET", "SONG_STARTED",   "SONG_ENDED",
      "LATE_CALLBACK",     "MISSED_CALLBACK",      "DISK_UNDERRUN",       "LOOPBACK_GLITCH", "DRIVER_XRUN",
      "LATE_COMMAND",      "BUFFER_SIZE_CHANGED",  "SAMPLE_RATE_CHANGED", "ERROR", "JUMP", "JUMP_MISSED"};
  return type >= 0 && type < static_cast<int32_t>(std::size(names)) ? names[type] : "?";
}

bool parseDeviceType(const std::string& v, int32_t& out) {
  if (v == "asio") out = PV_DEVICE_ASIO;
  else if (v == "wasapi") out = PV_DEVICE_WASAPI_EXCLUSIVE;
  else if (v == "ios") out = PV_DEVICE_IOS;
  else return false;
  return true;
}

bool makeProfile(const std::string& name, pv_output_profile& p) {
  p = pv_output_profile{};
  p.struct_size = sizeof(p);
  // Os dois perfis da prova de conceito: click e guia no canal 0 (saída 1 da UMC202HD, ou lado
  // esquerdo do fone do iPad) e a banda no canal 1 (saída 2, ou lado direito).
  if (name != "umc202hd-split" && name != "ipad-fone-split") return false;
  std::memcpy(p.name, name.c_str(), name.size() + 1);
  p.channel_for_bus[PV_BUS_CLICK] = 0;
  p.channel_for_bus[PV_BUS_BAND] = 1;
  return true;
}

void printStats(const pv_stats& s, double elapsedSeconds) {
  if (s.input_channels > 0)
    std::printf("[%7.0f s] teste de retorno: ida e volta %d amostras, falhas %llu, atrasos do verificador %llu\n",
                elapsedSeconds, s.roundtrip_frames_measured, static_cast<unsigned long long>(s.loopback_glitches),
                static_cast<unsigned long long>(s.loopback_verifier_overruns));
  std::printf("[%7.0f s] musica %d pos %.1f s | callbacks %llu atrasados %llu perdidos %llu disco %llu xruns %lld "
              "cortes %llu/%llu | CPU media %.1f%% p99 %.1f%% pico %.1f%% (total %.1f%%) | memoria %.1f MB\n",
              elapsedSeconds, s.song_index + 1, static_cast<double>(s.song_position_sample) / 48000.0,
              static_cast<unsigned long long>(s.callbacks), static_cast<unsigned long long>(s.late_callbacks),
              static_cast<unsigned long long>(s.missed_callbacks), static_cast<unsigned long long>(s.disk_underruns),
              static_cast<long long>(s.driver_xruns), static_cast<unsigned long long>(s.clipped_samples[0]),
              static_cast<unsigned long long>(s.clipped_samples[1]), 100.0 * s.cpu_mean_10s, 100.0 * s.cpu_p99_10s,
              100.0 * s.cpu_peak_10s, 100.0 * s.cpu_peak_total, static_cast<double>(s.private_bytes) / 1e6);
  std::fflush(stdout);
}

// playvs-poc play --device-type asio --buffer 256 --profile umc202hd-split [--device NOME]
//                 [--hours H | --minutes M] [--loopback-input N] [--log ARQUIVO] manifestos...
int play(int argc, char* argv[]) {
  pv_config cfg{};
  cfg.struct_size = sizeof(cfg);
  cfg.sample_rate = 48000;
  cfg.buffer_frames = 256;
  cfg.read_ahead_ms = 2000;
  cfg.device_type = PV_DEVICE_ASIO;
  cfg.loopback_input = -1;
  std::string deviceName, profileName = "umc202hd-split", logPath;
  double seconds = 0;  // 0 = até Ctrl+C
  std::vector<std::string> manifests;
  for (int i = 2; i < argc; ++i) {
    const std::string arg = argv[i];
    auto value = [&]() -> const char* {
      if (i + 1 >= argc) {
        std::fprintf(stderr, "falta o valor de %s\n", arg.c_str());
        std::exit(1);
      }
      return argv[++i];
    };
    if (arg == "--device-type") {
      if (!parseDeviceType(value(), cfg.device_type)) {
        std::fprintf(stderr, "--device-type aceita asio, wasapi ou ios\n");
        return 1;
      }
    } else if (arg == "--device") {
      deviceName = value();
    } else if (arg == "--buffer") {
      cfg.buffer_frames = static_cast<uint32_t>(std::strtoul(value(), nullptr, 10));
    } else if (arg == "--profile") {
      profileName = value();
    } else if (arg == "--hours") {
      seconds = std::strtod(value(), nullptr) * 3600.0;
    } else if (arg == "--minutes") {
      seconds = std::strtod(value(), nullptr) * 60.0;
    } else if (arg == "--loopback-input") {
      cfg.loopback_input = static_cast<int32_t>(std::strtol(value(), nullptr, 10));
    } else if (arg == "--log") {
      logPath = value();
    } else if (arg.rfind("--", 0) == 0) {
      std::fprintf(stderr, "opcao desconhecida: %s\n", arg.c_str());
      return 1;
    } else {
      manifests.push_back(arg);
    }
  }
  if (manifests.empty()) {
    std::fprintf(stderr, "falta a lista de poc-manifest.json\n");
    return 1;
  }
  if (!logPathFree(logPath)) return 1;
  pv_output_profile profile{};
  if (!makeProfile(profileName, profile)) {
    std::fprintf(stderr, "perfil desconhecido: %s (umc202hd-split ou ipad-fone-split)\n", profileName.c_str());
    return 1;
  }
  if (cfg.loopback_input >= 0)
    std::printf("Teste de retorno na entrada %d: a saida do click toca chirps e depois o tom piloto.\n",
                cfg.loopback_input + 1);
  cfg.device_name = deviceName.empty() ? nullptr : deviceName.c_str();
  cfg.log_path = logPath.empty() ? nullptr : logPath.c_str();

  playvs::juce_device::registerJuceDevices();
  pv_engine* engine = nullptr;
  pv_result r = pv_engine_create(&cfg, &engine);
  if (r != PV_OK) {
    std::fprintf(stderr, "pv_engine_create: %s\n", pv_result_name(r));
    return 1;
  }
  auto drainEvents = [&] {
    pv_event ev{};
    while (pv_engine_poll_event(engine, &ev) == 1)
      std::printf("  evento %s valor %lld amostra %lld %s\n", eventName(ev.type), static_cast<long long>(ev.value),
                  static_cast<long long>(ev.clock_sample), ev.detail);
    std::fflush(stdout);
  };

  r = pv_engine_open_device(engine);
  playvs::diagnostics::logLine(engine, hostJson("host", "playvs-poc play"));
  drainEvents();
  if (r != PV_OK) {
    std::fprintf(stderr, "pv_engine_open_device: %s\n", pv_result_name(r));
    pv_engine_destroy(engine);
    return 1;
  }
  std::vector<const char*> paths;
  for (const auto& m : manifests) paths.push_back(m.c_str());
  r = pv_engine_set_playlist(engine, paths.data(), static_cast<uint32_t>(paths.size()), 1);
  if (r == PV_OK) r = pv_engine_set_output_profile(engine, &profile);
  if (r == PV_OK) r = pv_engine_play(engine, PV_NOW);
  drainEvents();
  if (r != PV_OK) {
    std::fprintf(stderr, "erro ao preparar a lista: %s\n", pv_result_name(r));
    pv_engine_destroy(engine);
    return 1;
  }

  std::signal(SIGINT, onSignal);
  std::printf("Tocando %zu musica(s) em repeticao. Ctrl+C para parar.\n", manifests.size());
  const auto start = std::chrono::steady_clock::now();
  auto nextPrint = start + std::chrono::seconds(10);
  pv_stats s{};
  s.struct_size = sizeof(s);
  while (!gInterrupted.load()) {
    // A linha principal é a de mensagens da JUCE: troca de buffer e reinício do ASIO passam por aqui.
    juce::MessageManager::getInstance()->runDispatchLoopUntil(100);
    drainEvents();
    const auto now = std::chrono::steady_clock::now();
    const double elapsed = std::chrono::duration<double>(now - start).count();
    if (now >= nextPrint) {
      nextPrint += std::chrono::seconds(10);
      pv_engine_get_stats(engine, &s);
      printStats(s, elapsed);
    }
    if (seconds > 0 && elapsed >= seconds) break;
  }
  pv_engine_stop(engine, PV_NOW);
  playvs::diagnostics::logLine(engine, hostJson("power", ""));
  pv_engine_get_stats(engine, &s);
  const double total = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
  pv_engine_close_device(engine);
  drainEvents();
  pv_engine_destroy(engine);

  std::printf("\nResumo (%.0f s):\n", total);
  printStats(s, total);
  const uint64_t failures = s.late_callbacks + s.missed_callbacks + s.disk_underruns + s.loopback_glitches +
                            static_cast<uint64_t>(s.driver_xruns > 0 ? s.driver_xruns : 0) + s.clipped_samples[0] +
                            s.clipped_samples[1];
  std::printf("%s\n", failures == 0 ? "Zero falhas." : "HOUVE FALHAS: veja os contadores acima.");
  return failures == 0 ? 0 : 2;
}

// Opções comuns de aparelho de latency e listen.
struct DeviceOptions {
  int32_t type = PV_DEVICE_ASIO;
  std::string name;
  uint32_t buffer = 256;
  int32_t input = 0;
  double seconds = 0;
  std::string log;
};

bool parseDeviceOptions(int argc, char* argv[], DeviceOptions& o, const char* inputFlag) {
  for (int i = 2; i < argc; ++i) {
    const std::string arg = argv[i];
    if (i + 1 >= argc) {
      std::fprintf(stderr, "falta o valor de %s\n", arg.c_str());
      return false;
    }
    const std::string v = argv[++i];
    if (arg == "--device-type") {
      if (!parseDeviceType(v, o.type)) {
        std::fprintf(stderr, "--device-type aceita asio, wasapi ou ios\n");
        return false;
      }
    } else if (arg == "--device") {
      o.name = v;
    } else if (arg == "--buffer") {
      o.buffer = static_cast<uint32_t>(std::strtoul(v.c_str(), nullptr, 10));
    } else if (arg == inputFlag) {
      o.input = static_cast<int32_t>(std::strtol(v.c_str(), nullptr, 10));
    } else if (arg == "--hours") {
      o.seconds = std::strtod(v.c_str(), nullptr) * 3600.0;
    } else if (arg == "--minutes") {
      o.seconds = std::strtod(v.c_str(), nullptr) * 60.0;
    } else if (arg == "--log") {
      o.log = v;
    } else {
      std::fprintf(stderr, "opcao desconhecida: %s\n", arg.c_str());
      return false;
    }
  }
  return true;
}

// playvs-poc latency --device-type asio --buffer 256 --loopback-input 0
// Abre o aparelho, mede a ida e volta 10 vezes pelo cabo, fecha, reabre e mede de novo (A4, R5).
int latency(int argc, char* argv[]) {
  DeviceOptions o;
  if (!parseDeviceOptions(argc, argv, o, "--loopback-input") || !logPathFree(o.log)) return 1;
  pv_config cfg{};
  cfg.struct_size = sizeof(cfg);
  cfg.sample_rate = 48000;
  cfg.buffer_frames = o.buffer;
  cfg.read_ahead_ms = 2000;
  cfg.device_type = o.type;
  cfg.device_name = o.name.empty() ? nullptr : o.name.c_str();
  cfg.loopback_input = o.input;
  cfg.log_path = o.log.empty() ? nullptr : o.log.c_str();
  playvs::juce_device::registerJuceDevices();

  int32_t results[2] = {-1, -1};
  for (int round = 0; round < 2; ++round) {
    pv_engine* engine = nullptr;
    pv_result r = pv_engine_create(&cfg, &engine);
    if (r == PV_OK) r = pv_engine_open_device(engine);
    if (engine != nullptr && round == 0) playvs::diagnostics::logLine(engine, hostJson("host", "playvs-poc latency"));
    pv_event ev{};
    auto drain = [&] {
      while (engine != nullptr && pv_engine_poll_event(engine, &ev) == 1)
        std::printf("  evento %s valor %lld %s\n", eventName(ev.type), static_cast<long long>(ev.value), ev.detail);
    };
    drain();
    if (r != PV_OK) {
      std::fprintf(stderr, "nao abriu o aparelho: %s\n", pv_result_name(r));
      pv_engine_destroy(engine);
      return 1;
    }
    pv_stats s{};
    s.struct_size = sizeof(s);
    const auto start = std::chrono::steady_clock::now();
    bool failed = false;
    for (;;) {
      juce::MessageManager::getInstance()->runDispatchLoopUntil(50);
      while (pv_engine_poll_event(engine, &ev) == 1) {
        std::printf("  evento %s valor %lld %s\n", eventName(ev.type), static_cast<long long>(ev.value), ev.detail);
        if (ev.type == PV_EV_ERROR) failed = true;
      }
      pv_engine_get_stats(engine, &s);
      if (s.roundtrip_frames_measured >= 0 || failed) break;
      if (std::chrono::steady_clock::now() - start > std::chrono::seconds(20)) {
        std::fprintf(stderr, "a medida nao terminou em 20 s\n");
        failed = true;
        break;
      }
    }
    const auto m = playvs::diagnostics::roundtripMeasures(engine);
    std::printf("Abertura %d (buffer %u): medidas", round + 1, s.buffer_frames);
    for (int32_t v : m) std::printf(" %d", v);
    std::printf("\n  ida e volta medida %d amostras (%.2f ms); informada pelo driver %d + %d = %d amostras\n",
                s.roundtrip_frames_measured, s.roundtrip_frames_measured / 48.0, s.output_latency_frames,
                s.input_latency_frames, s.output_latency_frames + s.input_latency_frames);
    results[round] = s.roundtrip_frames_measured;
    pv_engine_close_device(engine);
    drain();
    pv_engine_destroy(engine);
    if (failed) return 2;
  }
  const int32_t diff = std::abs(results[0] - results[1]);
  std::printf("Entre aberturas: %d amostra(s) de diferenca. %s\n", diff, diff <= 1 ? "OK (R5)." : "FALHOU (R5).");
  return diff <= 1 ? 0 : 2;
}

// Callback do listen: só guarda a entrada e cala as saídas.
class ListenCallback final : public playvs::DeviceCallback {
 public:
  ListenCallback(playvs::LoopbackChecker& checker, int32_t input) : checker_(checker), input_(input) {}
  void deviceAudio(const float* const* inputs, int32_t numInputs, float* const* outputs, int32_t numOutputs,
                   uint32_t frames) noexcept override {
    for (int32_t ch = 0; ch < numOutputs; ++ch) std::fill_n(outputs[ch], frames, 0.0f);
    if (inputs != nullptr && input_ < numInputs && inputs[input_] != nullptr) checker_.capture(pos_, inputs[input_], frames);
    pos_ += frames;
    frames_.store(pos_, std::memory_order_relaxed);
  }
  void deviceStarting(uint32_t rate, uint32_t) noexcept override {
    rate_.store(rate);
    checker_.requestResync();
  }
  void deviceError(const char*) noexcept override { error_.store(true); }
  int64_t frames() const { return frames_.load(std::memory_order_relaxed); }
  uint32_t rate() const { return rate_.load(); }
  bool error() const { return error_.load(); }

 private:
  playvs::LoopbackChecker& checker_;
  int32_t input_;
  int64_t pos_ = 0;
  std::atomic<int64_t> frames_{0};
  std::atomic<uint32_t> rate_{0};
  std::atomic<bool> error_{false};
};

// playvs-poc listen --device-type asio --input 0 --hours 1
// Configuração C: confere de fora o tom piloto que sai do fone do iPad, com tolerância à
// diferença entre os relógios dos dois aparelhos (o verificador acompanha a fase com uma reta).
int listen(int argc, char* argv[]) {
  DeviceOptions o;
  if (!parseDeviceOptions(argc, argv, o, "--input") || !logPathFree(o.log)) return 1;
  playvs::juce_device::registerJuceDevices();
  std::unique_ptr<playvs::Device> device = playvs::deviceFactory()(o.type);
  if (device == nullptr) {
    std::fprintf(stderr, "tipo de aparelho indisponivel\n");
    return 1;
  }
  playvs::DeviceRequest req;
  req.type = o.type;
  req.name = o.name;
  req.bufferFrames = o.buffer;
  req.inputChannels = o.input + 1;
  req.outputChannels = 2;
  playvs::DeviceInfo info;
  std::string error;
  if (device->open(req, info, &error) != PV_OK || info.inputChannels < req.inputChannels || info.sampleRate != 48000) {
    std::fprintf(stderr, "nao abriu o aparelho: %s (taxa %u, %d entradas)\n", error.c_str(), info.sampleRate,
                 info.inputChannels);
    return 1;
  }
  // O listen não usa o motor: grava o log no mesmo formato, para o report ler igual.
  playvs::EventLog log;
  log.open(o.log);
  log.line(hostJson("host", "playvs-poc listen"));
  {
    const int64_t now = utcMicrosNow();
    log.line("{\"type\":\"open\",\"utc\":" + playvs::jsonString(playvs::utcString(now)) + ",\"utc_us\":" +
             std::to_string(now) + ",\"device\":" + playvs::jsonString(info.name) + ",\"api\":" +
             playvs::jsonString(playvs::deviceTypeName(o.type)) + ",\"sample_rate_requested\":48000" +
             ",\"sample_rate_granted\":" + std::to_string(info.sampleRate) + ",\"buffer_requested\":" +
             std::to_string(o.buffer) + ",\"buffer_granted\":" + std::to_string(info.bufferFrames) +
             ",\"input_channels\":" + std::to_string(info.inputChannels) + ",\"input_latency_frames\":" +
             std::to_string(info.inputLatencyFrames) + ",\"listen_input\":" + std::to_string(o.input) + "}");
  }
  playvs::LoopbackChecker checker;
  checker.prepare(false);
  ListenCallback cb(checker, o.input);
  auto logStats = [&](const char* type) {
    const int64_t now = utcMicrosNow();
    log.line("{\"type\":\"" + std::string(type) + "\",\"utc\":" + playvs::jsonString(playvs::utcString(now)) +
             ",\"utc_us\":" + std::to_string(now) + ",\"clock_sample\":" + std::to_string(cb.frames()) +
             ",\"loopback_glitches\":" + std::to_string(checker.glitches()) + ",\"loopback_verifier_overruns\":" +
             std::to_string(checker.overruns()) + ",\"driver_xruns\":" + std::to_string(device->xruns()) + "}");
    if (log.flush(now)) std::printf("aviso: nao consegui gravar o log; tento de novo a cada 10 s\n");
  };
  if (device->start(&cb) != PV_OK) {
    std::fprintf(stderr, "o aparelho nao comecou\n");
    return 1;
  }
  std::signal(SIGINT, onSignal);
  std::printf("Escutando o tom piloto na entrada %d de %s. Ctrl+C para parar.\n", o.input + 1, info.name.c_str());
  const auto start = std::chrono::steady_clock::now();
  auto nextPrint = start + std::chrono::seconds(10);
  uint64_t reported = 0;
  playvs::LoopbackNotice n{};
  auto report = [&](double elapsed) {
    std::printf("[%7.0f s] %.0f s recebidos | falhas %llu | atrasos do verificador %llu | xruns %lld\n", elapsed,
                static_cast<double>(cb.frames()) / 48000.0, static_cast<unsigned long long>(checker.glitches()),
                static_cast<unsigned long long>(checker.overruns()), static_cast<long long>(device->xruns()));
    std::fflush(stdout);
  };
  while (!gInterrupted.load() && !cb.error()) {
    juce::MessageManager::getInstance()->runDispatchLoopUntil(10);
    checker.step();
    while (checker.notices().pop(n)) {
      if (n.kind != playvs::LoopbackNotice::Glitch) continue;
      std::printf("  falha no retorno na amostra %lld (tipo %d)\n", static_cast<long long>(n.position), n.glitchKind);
      const int64_t now = utcMicrosNow();
      log.line("{\"type\":\"event\",\"utc\":" + playvs::jsonString(playvs::utcString(now)) + ",\"utc_us\":" +
               std::to_string(now) + ",\"event\":\"LOOPBACK_GLITCH\",\"clock_sample\":" +
               std::to_string(n.position) + ",\"value\":" + std::to_string(n.glitchKind) + ",\"detail\":\"\"}");
    }
    const auto now = std::chrono::steady_clock::now();
    const double elapsed = std::chrono::duration<double>(now - start).count();
    if (now >= nextPrint) {
      nextPrint += std::chrono::seconds(10);
      report(elapsed);
      logStats("stats");
    }
    if (o.seconds > 0 && elapsed >= o.seconds) break;
  }
  reported = checker.glitches();
  log.line(hostJson("power", ""));
  logStats("close");
  log.close();
  device->stop();
  device->close();
  if (cb.error()) std::printf("O driver avisou erro: o aparelho sumiu.\n");
  std::printf("\nResumo:\n");
  report(std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count());
  const bool ok = reported == 0 && !cb.error();
  std::printf("%s\n", ok ? "Zero falhas." : "HOUVE FALHAS.");
  return ok ? 0 : 2;
}

// ---------- report ----------

juce::int64 num(const juce::var& o, const char* key, juce::int64 fallback = 0) {
  const juce::var v = o.getProperty(key, juce::var());
  if (v.isVoid() || v.isUndefined()) return fallback;
  return static_cast<juce::int64>(v);
}
double dbl(const juce::var& o, const char* key) { return static_cast<double>(o.getProperty(key, 0.0)); }
std::string str(const juce::var& o, const char* key) { return o.getProperty(key, "").toString().toStdString(); }

std::string powerText(const juce::var& p) {
  if (!p.isObject()) return "não medida";
  const juce::var ac = p.getProperty("on_ac", juce::var());
  const juce::var pct = p.getProperty("battery_percent", juce::var());
  std::string t = ac.isVoid() ? "fonte desconhecida" : static_cast<bool>(ac) ? "na tomada" : "na bateria";
  if (!pct.isVoid()) t += ", bateria " + std::to_string(static_cast<int>(pct)) + "%";
  return t;
}

std::string fmtBytes(juce::int64 b) {
  char buf[32];
  std::snprintf(buf, sizeof(buf), "%.1f MB", static_cast<double>(b) / 1e6);
  return buf;
}

// Contadores de uma instância do motor (os valores do log são acumulados desde a criação).
struct Counters {
  juce::int64 callbacks = 0, late = 0, missed = 0, disk = 0, loopback = 0, overruns = 0, xruns = 0, clipClick = 0,
          clipBand = 0, lateCommands = 0, dropped = 0;
  std::map<int, juce::int64> histogram;
  void add(const Counters& o) {
    callbacks += o.callbacks;
    late += o.late;
    missed += o.missed;
    disk += o.disk;
    loopback += o.loopback;
    overruns += o.overruns;
    xruns += o.xruns;
    clipClick += o.clipClick;
    clipBand += o.clipBand;
    lateCommands += o.lateCommands;
    dropped += o.dropped;
    for (const auto& [bin, n] : o.histogram) histogram[bin] += n;
  }
};

Counters countersOf(const juce::var& line) {
  Counters c;
  c.callbacks = num(line, "callbacks");
  c.late = num(line, "late_callbacks");
  c.missed = num(line, "missed_callbacks");
  c.disk = num(line, "disk_underruns");
  c.loopback = num(line, "loopback_glitches");
  c.overruns = num(line, "loopback_verifier_overruns");
  c.xruns = std::max<juce::int64>(num(line, "driver_xruns"), juce::int64{0});
  c.clipClick = num(line, "clipped_click");
  c.clipBand = num(line, "clipped_band");
  c.lateCommands = num(line, "late_commands");
  c.dropped = num(line, "dropped_events");
  if (const auto* h = line.getProperty("cpu_histogram", juce::var()).getArray())
    for (const auto& pair : *h)
      if (pair.size() == 2) c.histogram[static_cast<int>(pair[0])] += static_cast<juce::int64>(pair[1]);
  return c;
}

// playvs-poc report logs/a-4h.jsonl [--out PREFIXO]: relatório em JSON e Markdown (R15, A14).
int report(int argc, char* argv[]) {
  if (argc < 3) {
    std::fprintf(stderr, "uso: playvs-poc report ARQUIVO.jsonl [--out PREFIXO]\n");
    return 1;
  }
  const std::string logPath = argv[2];
  std::string prefix = logPath;
  if (prefix.size() > 6 && prefix.substr(prefix.size() - 6) == ".jsonl") prefix.resize(prefix.size() - 6);
  for (int i = 3; i + 1 < argc; i += 2)
    if (std::string(argv[i]) == "--out") prefix = argv[i + 1];

  std::ifstream in(juce::File(juce::String::fromUTF8(logPath.c_str())).getFullPathName().toStdString(), std::ios::binary);
  if (!in) {
    std::fprintf(stderr, "nao consegui abrir %s\n", logPath.c_str());
    return 1;
  }
  std::vector<juce::var> opens, events, stats, memory, gaps, hosts, powers;
  juce::int64 firstUtc = -1, lastUtc = -1, badLines = 0;
  Counters total, segment;
  juce::int64 lastCallbacks = -1;
  bool segmentOpen = false;
  for (std::string text; std::getline(in, text);) {
    if (text.empty()) continue;
    juce::var line;
    if (juce::JSON::parse(juce::String::fromUTF8(text.c_str()), line).failed() || !line.isObject()) {
      ++badLines;
      continue;
    }
    const std::string type = str(line, "type");
    const juce::int64 utc = num(line, "utc_us", -1);
    if (utc >= 0) {
      if (firstUtc < 0) firstUtc = utc;
      lastUtc = std::max(lastUtc, utc);
    }
    if (type == "open") {
      // Abertura nova: os contadores do que veio antes ficam fechados (latency cria um motor por
      // abertura, e os contadores de cada motor começam do zero).
      opens.push_back(line);
      if (segmentOpen) total.add(segment);
      segment = Counters{};
      segmentOpen = false;
      lastCallbacks = -1;
    }
    else if (type == "event") events.push_back(line);
    else if (type == "memory") memory.push_back(line);
    else if (type == "log_gap") gaps.push_back(line);
    else if (type == "host") hosts.push_back(line);
    else if (type == "power") powers.push_back(line);
    else if (type == "stats" || type == "close") {
      stats.push_back(line);
      // Os contadores acumulam por instância do motor: quando voltam a ser menores, começou outra.
      const juce::int64 cb = num(line, "callbacks", num(line, "clock_sample"));
      if (segmentOpen && cb < lastCallbacks) total.add(segment);
      segment = countersOf(line);
      segmentOpen = true;
      lastCallbacks = cb;
    }
  }
  if (segmentOpen) total.add(segment);
  if (opens.empty() && stats.empty()) {
    std::fprintf(stderr, "o log nao tem linhas do motor\n");
    return 1;
  }

  // CPU: média das janelas, maior p99 de janela, pico total e p99,9 do teste inteiro.
  double cpuMeanSum = 0, cpuP99Max = 0, cpuPeakTotal = 0;
  int cpuWindows = 0;
  juce::int64 memFirst = -1, memLast = -1, memPeak = -1;
  std::vector<int32_t> roundtrips;
  for (const auto& st : stats) {
    if (str(st, "type") == "stats" && st.hasProperty("cpu_mean_10s")) {
      cpuMeanSum += dbl(st, "cpu_mean_10s");
      cpuP99Max = std::max(cpuP99Max, dbl(st, "cpu_p99_10s"));
      ++cpuWindows;
    }
    cpuPeakTotal = std::max(cpuPeakTotal, dbl(st, "cpu_peak_total"));
    const juce::int64 mem = num(st, "private_bytes", -1);
    if (mem > 0) {
      if (memFirst < 0) memFirst = mem;
      memLast = mem;
      memPeak = std::max(memPeak, mem);
    }
    const auto rt = static_cast<int32_t>(num(st, "roundtrip_frames_measured", -1));
    if (rt >= 0 && (roundtrips.empty() || roundtrips.back() != rt)) roundtrips.push_back(rt);
  }
  juce::int64 histTotal = 0;
  for (const auto& [bin, n] : total.histogram) histTotal += n;
  double p999 = -1;
  if (histTotal > 0) {
    const juce::int64 target = (histTotal * 999 + 999) / 1000;
    juce::int64 acc = 0;
    for (const auto& [bin, n] : total.histogram) {
      acc += n;
      if (acc >= target) {
        p999 = static_cast<double>(bin + 1) / 1000.0;
        break;
      }
    }
  }
  // Memória a cada volta, depois do minuto 10 (A1: crescimento de no máximo 16 MB).
  juce::int64 loopMemFirst = -1, loopMemMax = -1;
  for (const auto& m : memory) {
    if (firstUtc < 0 || num(m, "utc_us") - firstUtc < 600LL * 1000000) continue;
    const juce::int64 b = num(m, "private_bytes");
    if (loopMemFirst < 0) loopMemFirst = b;
    loopMemMax = std::max(loopMemMax, b);
  }
  int songs = 0, errors = 0;
  for (const auto& e : events) {
    if (str(e, "event") == "SONG_STARTED") ++songs;
    if (str(e, "event") == "ERROR") ++errors;
  }
  juce::int64 lostLines = 0;
  for (const auto& g : gaps) lostLines += num(g, "lost_lines");

  const double seconds = firstUtc >= 0 ? static_cast<double>(lastUtc - firstUtc) / 1e6 : 0;
  const juce::int64 engineFailures = total.late;
  const juce::int64 externalFailures = total.missed + total.loopback + total.xruns;
  const juce::int64 failures = engineFailures + externalFailures + total.disk + total.clipClick + total.clipBand;
  const juce::var open = opens.empty() ? juce::var() : opens.front();
  const juce::var host = hosts.empty() ? juce::var() : hosts.front();

  // ----- JSON -----
  auto* r = new juce::DynamicObject();
  juce::var rv(r);
  r->setProperty("log", juce::String::fromUTF8(logPath.c_str()));
  r->setProperty("engine_commit", open.getProperty("engine_commit", ""));
  r->setProperty("api_version", open.getProperty("api_version", juce::var()));
  r->setProperty("host", host);
  r->setProperty("opens", juce::Array<juce::var>(opens.data(), static_cast<int>(opens.size())));
  r->setProperty("start_utc", firstUtc >= 0 ? juce::String(playvs::utcString(firstUtc)) : juce::String());
  r->setProperty("end_utc", lastUtc >= 0 ? juce::String(playvs::utcString(lastUtc)) : juce::String());
  r->setProperty("duration_s", seconds);
  r->setProperty("songs_started", songs);
  auto* c = new juce::DynamicObject();
  c->setProperty("late_callbacks", total.late);
  c->setProperty("missed_callbacks", total.missed);
  c->setProperty("disk_underruns", total.disk);
  c->setProperty("loopback_glitches", total.loopback);
  c->setProperty("driver_xruns", total.xruns);
  c->setProperty("clipped_click", total.clipClick);
  c->setProperty("clipped_band", total.clipBand);
  c->setProperty("loopback_verifier_overruns", total.overruns);
  c->setProperty("late_commands", total.lateCommands);
  c->setProperty("dropped_events", total.dropped);
  c->setProperty("callbacks", total.callbacks);
  c->setProperty("engine_failures", engineFailures);
  c->setProperty("external_failures", externalFailures);
  r->setProperty("counters", juce::var(c));
  auto* cpu = new juce::DynamicObject();
  cpu->setProperty("mean", cpuWindows > 0 ? cpuMeanSum / cpuWindows : 0.0);
  cpu->setProperty("p99_window_max", cpuP99Max);
  cpu->setProperty("p999_total", p999);
  cpu->setProperty("peak_total", cpuPeakTotal);
  r->setProperty("cpu", juce::var(cpu));
  auto* mem = new juce::DynamicObject();
  mem->setProperty("start_bytes", memFirst);
  mem->setProperty("end_bytes", memLast);
  mem->setProperty("peak_bytes", memPeak);
  mem->setProperty("loop_growth_after_10min_bytes", loopMemFirst >= 0 ? juce::var(loopMemMax - loopMemFirst) : juce::var());
  r->setProperty("memory", juce::var(mem));
  juce::Array<juce::var> rts;
  for (int32_t v : roundtrips) rts.add(v);
  r->setProperty("roundtrip_frames_measured", rts);
  r->setProperty("power_start", host.getProperty("power", juce::var()));
  r->setProperty("power_end", powers.empty() ? juce::var() : powers.back().getProperty("power", juce::var()));
  r->setProperty("log_lost_lines", lostLines);
  r->setProperty("log_unreadable_lines", badLines);
  r->setProperty("events", juce::Array<juce::var>(events.data(), static_cast<int>(events.size())));
  r->setProperty("errors", errors);
  r->setProperty("zero_failures", failures == 0);

  const std::string jsonPath = prefix + ".report.json";
  const std::string mdPath = prefix + ".report.md";
  juce::File(juce::String::fromUTF8(jsonPath.c_str())).replaceWithText(juce::JSON::toString(rv));

  // ----- Markdown -----
  std::string md;
  auto line = [&md](const std::string& t) { md += t + "\n"; };
  auto pct = [](double v) {
    char b[32];
    std::snprintf(b, sizeof(b), "%.1f%%", 100.0 * v);
    return std::string(b);
  };
  line("# Relatório do playvs-poc");
  line("");
  line("Log: `" + logPath + "`. Motor: commit `" + str(open, "engine_commit") + "`, API " +
       open.getProperty("api_version", "?").toString().toStdString() + ".");
  line("");
  line(failures == 0 ? "**Resultado: zero falhas.**" : "**Resultado: houve falhas (veja os contadores).**");
  if (errors > 0)
    line("**Houve " + std::to_string(errors) + " evento(s) ERROR: veja a lista de eventos.**");
  line("");
  line("## Sistema");
  line("");
  auto orDash = [](const std::string& t) { return t.empty() ? std::string("-") : t; };
  line("- Máquina: " + orDash(str(host, "machine")) + "; processador: " + orDash(str(host, "cpu")));
  line("- Sistema: " + orDash(str(host, "os")));
  line("- Programa: " + orDash(str(host, "program")));
  line("- Energia no início: " + powerText(host.getProperty("power", juce::var())) + "; no fim: " +
       (powers.empty() ? std::string("não medida") : powerText(powers.back().getProperty("power", juce::var()))));
  line("");
  line("## Aparelho");
  line("");
  line("| Abertura | Aparelho | API | Taxa pedida / concedida | Buffer pedido / concedido | Latência informada (saída + entrada) |");
  line("| --- | --- | --- | --- | --- | --- |");
  for (std::size_t i = 0; i < opens.size(); ++i) {
    const auto& o = opens[i];
    line("| " + str(o, "utc") + " | " + str(o, "device") + " | " + str(o, "api") + " | " +
         std::to_string(num(o, "sample_rate_requested")) + " / " + std::to_string(num(o, "sample_rate_granted")) + " | " +
         std::to_string(num(o, "buffer_requested")) + " / " + std::to_string(num(o, "buffer_granted")) + " | " +
         std::to_string(num(o, "output_latency_frames")) + " + " + std::to_string(num(o, "input_latency_frames")) +
         " amostras |");
  }
  std::string rtText = roundtrips.empty() ? "não medida" : "";
  for (std::size_t i = 0; i < roundtrips.size(); ++i)
    rtText += (i > 0 ? ", " : "") + std::to_string(roundtrips[i]) + " amostras";
  line("");
  line("Latência de ida e volta medida pelo cabo: " + rtText + ".");
  line("");
  line("## Duração");
  line("");
  char dur[64];
  std::snprintf(dur, sizeof(dur), "%.0f s (%.2f h)", seconds, seconds / 3600.0);
  line("- " + std::string(dur) + ", de " + (firstUtc >= 0 ? playvs::utcString(firstUtc) : "-") + " a " +
       (lastUtc >= 0 ? playvs::utcString(lastUtc) : "-") + " (UTC)");
  line("- Músicas tocadas: " + std::to_string(songs));
  line("");
  line("## Falhas (R4)");
  line("");
  line("| Contador | Valor | Origem |");
  line("| --- | --- | --- |");
  line("| Callback atrasado | " + std::to_string(total.late) + " | motor |");
  line("| Buffer perdido | " + std::to_string(total.missed) + " | externa |");
  line("| Buffer de disco vazio | " + std::to_string(total.disk) + " | motor/disco |");
  line("| Falha no teste de retorno | " + std::to_string(total.loopback) + " | externa |");
  line("| Falha informada pelo driver | " + std::to_string(total.xruns) + " | externa |");
  line("| Amostras cortadas (click / banda) | " + std::to_string(total.clipClick) + " / " + std::to_string(total.clipBand) + " | conteúdo |");
  line("");
  line("Atrasos do verificador (não são falha de áudio, mas invalidam o trecho): " + std::to_string(total.overruns) +
       ". Comandos atrasados: " + std::to_string(total.lateCommands) + ". Eventos descartados: " +
       std::to_string(total.dropped) + ".");
  line("");
  line("## CPU do callback (R6)");
  line("");
  line("- Média: " + pct(cpuWindows > 0 ? cpuMeanSum / cpuWindows : 0.0) + "; maior p99 de janela de 10 s: " + pct(cpuP99Max));
  line("- Percentil 99,9 do teste inteiro: " + (p999 >= 0 ? pct(p999) : std::string("-")) + " (meta: abaixo de 50%)");
  line("- Pico total: " + pct(cpuPeakTotal) + " (mede mais as pausas do sistema que o motor)");
  line("");
  line("## Memória");
  line("");
  line("- Início " + (memFirst > 0 ? fmtBytes(memFirst) : "-") + ", fim " + (memLast > 0 ? fmtBytes(memLast) : "-") +
       ", pico " + (memPeak > 0 ? fmtBytes(memPeak) : "-"));
  line("- Crescimento entre voltas da lista depois do minuto 10: " +
       (loopMemFirst >= 0 ? fmtBytes(loopMemMax - loopMemFirst) : std::string("sem voltas depois do minuto 10")) +
       " (meta A1: até 16 MB)");
  line("");
  line("## Log");
  line("");
  line("- Linhas perdidas por falha ao gravar: " + std::to_string(lostLines) + " em " + std::to_string(gaps.size()) + " trecho(s)");
  for (const auto& g : gaps) line("  - até " + str(g, "utc") + ": " + std::to_string(num(g, "lost_lines")) + " linhas");
  if (badLines > 0) line("- Linhas ilegíveis: " + std::to_string(badLines));
  line("");
  line("## Eventos");
  line("");
  line("| Horário (UTC) | Evento | Valor | Detalhe |");
  line("| --- | --- | --- | --- |");
  for (const auto& e : events)
    line("| " + str(e, "utc") + " | " + str(e, "event") + " | " + std::to_string(num(e, "value")) + " | " +
         juce::String::fromUTF8(str(e, "detail").c_str()).replace("|", "/").toStdString() + " |");
  juce::File(juce::String::fromUTF8(mdPath.c_str())).replaceWithText(juce::String::fromUTF8(md.c_str()));

  std::printf("%s", md.c_str());
  std::printf("\nGravado em %s e %s\n", jsonPath.c_str(), mdPath.c_str());
  return 0;
}

void usage() {
  std::printf("playvs-poc (API do motor %u)\n", pv_api_version());
  std::printf("uso: playvs-poc devices\n");
  std::printf("     playvs-poc gen-stems --out PASTA [--songs 3] [--minutes 5]\n");
  std::printf("     playvs-poc play [--device-type asio|wasapi] [--device NOME] [--buffer 256]\n");
  std::printf("                     [--profile umc202hd-split|ipad-fone-split] [--hours H|--minutes M]\n");
  std::printf("                     [--loopback-input N] PASTA/musica-*/poc-manifest.json\n");
  std::printf("     playvs-poc latency [--device-type asio|wasapi] [--buffer 256] --loopback-input 0\n");
  std::printf("     playvs-poc listen [--device-type asio|wasapi] --input 0 [--hours H|--minutes M] [--log ARQ]\n");
  std::printf("     playvs-poc report ARQUIVO.jsonl [--out PREFIXO]\n");
}

}  // namespace

int main(int argc, char* argv[]) {
  juce::ScopedJuceInitialiser_GUI juce;  // a JUCE precisa da linha de mensagens (spec 0002, Design)
  if (argc >= 2 && juce::String(argv[1]) == "devices") return listDevices();
  if (argc >= 2 && juce::String(argv[1]) == "gen-stems") return genStems(argc, argv);
  if (argc >= 2 && juce::String(argv[1]) == "play") return play(argc, argv);
  if (argc >= 2 && juce::String(argv[1]) == "latency") return latency(argc, argv);
  if (argc >= 2 && juce::String(argv[1]) == "listen") return listen(argc, argv);
  if (argc >= 2 && juce::String(argv[1]) == "report") return report(argc, argv);
  usage();
  return argc >= 2 ? 1 : 0;
}
