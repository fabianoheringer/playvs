// Interface de dispositivo do motor (spec 0002, Design). O núcleo não inclui a JUCE: a camada
// JUCE (engine/device-juce) implementa esta interface para ASIO, WASAPI exclusivo e iOS, e se
// registra com registerDeviceFactory. O dispositivo nulo não passa por aqui: renderiza offline.
#pragma once
#include <cstdint>
#include <functional>
#include <memory>
#include <string>

#include "playvs/engine.h"

namespace playvs {

struct DeviceRequest {
  int32_t type = PV_DEVICE_NULL;  // PV_DEVICE_*
  std::string name;               // vazio = padrão do tipo
  uint32_t sampleRate = 48000;
  uint32_t bufferFrames = 256;
  int32_t inputChannels = 0;      // 0 sem entrada; 1 ou mais para o teste de retorno
  int32_t outputChannels = 2;
};

// O que o sistema concedeu.
struct DeviceInfo {
  std::string name;
  uint32_t sampleRate = 0;
  uint32_t bufferFrames = 0;      // concedido; o callback pode vir com outro tamanho
  uint32_t maxBufferFrames = 0;   // maior tamanho que o driver informa, para reservar
  int32_t outputChannels = 0;
  int32_t inputChannels = 0;
  int32_t outputLatencyFrames = 0;
  int32_t inputLatencyFrames = 0;
};

// Quem recebe o áudio e os avisos do aparelho (o motor).
class DeviceCallback {
 public:
  virtual ~DeviceCallback() = default;
  // Linha de áudio do driver: tempo real. inputs pode ter 0 canais.
  virtual void deviceAudio(const float* const* inputs, int32_t numInputs, float* const* outputs, int32_t numOutputs,
                           uint32_t frames) noexcept = 0;
  // O aparelho vai começar ou recomeçar (troca de buffer ou de taxa no painel do driver).
  virtual void deviceStarting(uint32_t sampleRate, uint32_t bufferFrames) noexcept = 0;
  // O driver avisou um erro (aparelho sumiu). Qualquer linha.
  virtual void deviceError(const char* message) noexcept = 0;
};

class Device {
 public:
  virtual ~Device() = default;
  virtual pv_result open(const DeviceRequest& request, DeviceInfo& granted, std::string* error) = 0;
  virtual pv_result start(DeviceCallback* callback) = 0;
  virtual void stop() = 0;
  virtual void close() = 0;
  // Falhas informadas pelo driver; -1 se o driver não informa.
  virtual int64_t xruns() const { return -1; }
};

using DeviceFactory = std::unique_ptr<Device> (*)(int32_t type);

// Registra quem cria os aparelhos reais (a camada JUCE, ou um aparelho falso nos testes).
// Chamar antes de pv_engine_create, na linha do cliente.
void registerDeviceFactory(DeviceFactory factory);
DeviceFactory deviceFactory();

// Linha dona dos aparelhos. Na JUCE é a linha de mensagens: o ASIO da JUCE fecha e reabre o
// driver nela quando o driver pede reset, e fechar o mesmo aparelho por outra linha ao mesmo
// tempo derruba o processo. Com a linha registrada, o fechamento do aparelho perdido roda nela,
// e não numa linha solta; o motor continua esperando no máximo 2 s. O posto devolve false se a
// linha não roda mais (aí o fechamento volta para a linha solta).
using DeviceThreadPoster = bool (*)(std::function<void()> task);
void registerDeviceThreadPoster(DeviceThreadPoster poster);
DeviceThreadPoster deviceThreadPoster();

}  // namespace playvs
