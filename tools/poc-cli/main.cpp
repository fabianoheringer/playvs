// playvs-poc: hoje só o comando "devices". Os outros (gen-stems, play, latency, listen, report)
// entram conforme a spec 0002 avança.
#include <juce_audio_devices/juce_audio_devices.h>

#include <cstdio>

#include "playvs/engine.h"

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

void usage() {
  std::printf("playvs-poc (API do motor %u)\n", pv_api_version());
  std::printf("uso: playvs-poc devices\n");
}

}  // namespace

int main(int argc, char* argv[]) {
  juce::ScopedJuceInitialiser_GUI juce;  // a JUCE precisa da linha de mensagens (spec 0002, Design)
  if (argc >= 2 && juce::String(argv[1]) == "devices") return listDevices();
  usage();
  return argc >= 2 ? 1 : 0;
}
