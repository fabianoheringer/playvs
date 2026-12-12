// playvs-poc: comandos "devices", "gen-stems" e "play". Os outros (latency, listen, report)
// entram conforme a spec 0002 avança.
#include <juce_audio_devices/juce_audio_devices.h>

#include <atomic>
#include <chrono>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iterator>
#include <string>
#include <vector>

#include "juce_device.h"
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

const char* eventName(int32_t type) {
  static const char* const names[] = {
      "DEVICE_OPENED",     "DEVICE_LOST",          "DEVICE_REOPENED",     "ROUTE_LOST",      "ROUTE_RESTORED",
      "INTERRUPTION_BEGAN", "INTERRUPTION_ENDED",  "MEDIA_SERVICES_RESET", "SONG_STARTED",   "SONG_ENDED",
      "LATE_CALLBACK",     "MISSED_CALLBACK",      "DISK_UNDERRUN",       "LOOPBACK_GLITCH", "DRIVER_XRUN",
      "LATE_COMMAND",      "BUFFER_SIZE_CHANGED",  "SAMPLE_RATE_CHANGED", "ERROR"};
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
  pv_output_profile profile{};
  if (!makeProfile(profileName, profile)) {
    std::fprintf(stderr, "perfil desconhecido: %s (umc202hd-split ou ipad-fone-split)\n", profileName.c_str());
    return 1;
  }
  if (cfg.loopback_input >= 0)
    std::printf("aviso: o teste de retorno ainda nao existe; --loopback-input so abre a entrada\n");
  if (!logPath.empty()) std::printf("aviso: o log JSON Lines ainda nao existe; --log ignorado\n");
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

void usage() {
  std::printf("playvs-poc (API do motor %u)\n", pv_api_version());
  std::printf("uso: playvs-poc devices\n");
  std::printf("     playvs-poc gen-stems --out PASTA [--songs 3] [--minutes 5]\n");
  std::printf("     playvs-poc play [--device-type asio|wasapi] [--device NOME] [--buffer 256]\n");
  std::printf("                     [--profile umc202hd-split|ipad-fone-split] [--hours H|--minutes M]\n");
  std::printf("                     PASTA/musica-*/poc-manifest.json\n");
}

}  // namespace

int main(int argc, char* argv[]) {
  juce::ScopedJuceInitialiser_GUI juce;  // a JUCE precisa da linha de mensagens (spec 0002, Design)
  if (argc >= 2 && juce::String(argv[1]) == "devices") return listDevices();
  if (argc >= 2 && juce::String(argv[1]) == "gen-stems") return genStems(argc, argv);
  if (argc >= 2 && juce::String(argv[1]) == "play") return play(argc, argv);
  usage();
  return argc >= 2 ? 1 : 0;
}
