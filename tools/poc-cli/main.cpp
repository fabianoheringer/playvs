// playvs-poc: comandos "devices" e "gen-stems". Os outros (play, latency, listen, report)
// entram conforme a spec 0002 avança.
#include <juce_audio_devices/juce_audio_devices.h>

#include <cstdio>
#include <cstdlib>
#include <string>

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

void usage() {
  std::printf("playvs-poc (API do motor %u)\n", pv_api_version());
  std::printf("uso: playvs-poc devices\n");
  std::printf("     playvs-poc gen-stems --out PASTA [--songs 3] [--minutes 5]\n");
}

}  // namespace

int main(int argc, char* argv[]) {
  juce::ScopedJuceInitialiser_GUI juce;  // a JUCE precisa da linha de mensagens (spec 0002, Design)
  if (argc >= 2 && juce::String(argv[1]) == "devices") return listDevices();
  if (argc >= 2 && juce::String(argv[1]) == "gen-stems") return genStems(argc, argv);
  usage();
  return argc >= 2 ? 1 : 0;
}
