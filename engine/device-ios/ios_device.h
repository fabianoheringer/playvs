// Camada de dispositivo do iPad (ADR-008): AVAudioSession + AudioUnit RemoteIO, sem JUCE.
// Fala só com device.h; o app liga isto pelo pvb_init de app/native/src/bridge_ios.mm.
#pragma once
#include <cstdint>
#include <string>
#include <vector>

namespace playvs::ios_device {

// Registra o aparelho do iOS como fábrica do motor. Chamar antes de pv_engine_create.
void registerIosDevice();

// Nomes das saídas da rota atual (a interface USB, quando ligada). *defaultIndex = 0.
std::vector<std::string> listDevices(int32_t type, int32_t* defaultIndex);

}  // namespace playvs::ios_device
