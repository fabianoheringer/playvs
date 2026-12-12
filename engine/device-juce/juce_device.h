// Camada de dispositivo JUCE (spec 0002, Design): ASIO e WASAPI exclusivo no Windows, Core
// Audio no iOS. É a única parte do motor que inclui a JUCE; o núcleo fala só com device.h.
#pragma once

namespace playvs::juce_device {

// Registra a JUCE como fábrica de aparelhos do motor. Chamar uma vez, na linha de mensagens da
// JUCE, antes de pv_engine_create.
void registerJuceDevices();

}  // namespace playvs::juce_device
