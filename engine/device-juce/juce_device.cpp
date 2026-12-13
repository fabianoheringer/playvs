// Camada de dispositivo JUCE. Usa o AudioIODevice direto, sem o AudioDeviceManager, porque o
// AudioDeviceManager põe uma trava no caminho do callback (revisão da spec 0002, item 8).
//
// Linhas: open, start, stop e close vêm da linha do cliente, que no playvs-poc é a linha de
// mensagens da JUCE (spec, Design). O fechamento do aparelho perdido, que o motor pede da linha
// de controle, também vai para a linha de mensagens (postToDeviceThread). O callback do driver chega em audioDeviceIOCallbackWithContext
// e só repassa ponteiros para o motor: nada de alocação, trava ou chamada de sistema aqui.
#include "juce_device.h"

#include <juce_audio_devices/juce_audio_devices.h>

#include <algorithm>
#include <functional>
#include <memory>
#include <string>

#include "device.h"
#include "juce_message_thread.h"

namespace playvs::juce_device {

namespace {

juce::AudioIODeviceType* createType(int32_t type) {
  switch (type) {
#if JUCE_WINDOWS
    case PV_DEVICE_ASIO: return juce::AudioIODeviceType::createAudioIODeviceType_ASIO();
    case PV_DEVICE_WASAPI_EXCLUSIVE:
      return juce::AudioIODeviceType::createAudioIODeviceType_WASAPI(juce::WASAPIDeviceMode::exclusive);
#endif
#if JUCE_IOS
    case PV_DEVICE_IOS: return juce::AudioIODeviceType::createAudioIODeviceType_iOSAudio();
#endif
    default: return nullptr;
  }
}

class JuceDevice final : public Device, private juce::AudioIODeviceCallback {
 public:
  explicit JuceDevice(int32_t type) : type_(createType(type)) {}
  ~JuceDevice() override { close(); }

  pv_result open(const DeviceRequest& req, DeviceInfo& info, std::string* error) override {
    if (type_ == nullptr) return fail(error, PV_ERR_DEVICE, "tipo de aparelho não existe neste sistema");
    type_->scanForDevices();
    const juce::StringArray names = type_->getDeviceNames(false);
    juce::String name = juce::String::fromUTF8(req.name.c_str());
    if (name.isEmpty()) {
      const int idx = type_->getDefaultDeviceIndex(false);
      if (idx >= 0 && idx < names.size()) name = names[idx];
    }
    if (name.isEmpty() || !names.contains(name))
      return fail(error, PV_ERR_DEVICE, "aparelho não encontrado: " + req.name);

    // Entrada e saída no mesmo aparelho (o teste de retorno usa a entrada da mesma interface).
    device_.reset(type_->createDevice(name, req.inputChannels > 0 ? name : juce::String()));
    if (device_ == nullptr) return fail(error, PV_ERR_DEVICE, "a JUCE não criou o aparelho " + name.toStdString());

    juce::BigInteger outs, ins;
    outs.setRange(0, req.outputChannels, true);
    if (req.inputChannels > 0) ins.setRange(0, req.inputChannels, true);
    const juce::String err = device_->open(ins, outs, req.sampleRate, static_cast<int>(req.bufferFrames));
    if (err.isNotEmpty()) {
      device_.reset();
      return fail(error, PV_ERR_DEVICE, name.toStdString() + ": " + err.toStdString());
    }

    info.name = name.toStdString();
    info.sampleRate = static_cast<uint32_t>(device_->getCurrentSampleRate() + 0.5);
    info.bufferFrames = static_cast<uint32_t>(device_->getCurrentBufferSizeSamples());
    int maxBuffer = 0;
    for (int b : device_->getAvailableBufferSizes()) maxBuffer = std::max(maxBuffer, b);
    info.maxBufferFrames = static_cast<uint32_t>(std::max(maxBuffer, device_->getCurrentBufferSizeSamples()));
    info.outputChannels = device_->getActiveOutputChannels().countNumberOfSetBits();
    info.inputChannels = device_->getActiveInputChannels().countNumberOfSetBits();
    info.outputLatencyFrames = device_->getOutputLatencyInSamples();
    info.inputLatencyFrames = device_->getInputLatencyInSamples();
    return PV_OK;
  }

  pv_result start(DeviceCallback* callback) override {
    if (device_ == nullptr || callback == nullptr) return PV_ERR_STATE;
    callback_ = callback;
    device_->start(this);
    return device_->isPlaying() ? PV_OK : PV_ERR_DEVICE;
  }

  void stop() override {
    if (device_ != nullptr) device_->stop();
  }

  void close() override {
    if (device_ == nullptr) return;
    device_->stop();
    device_->close();
    device_.reset();
  }

  int64_t xruns() const override { return device_ != nullptr ? device_->getXRunCount() : -1; }

 private:
  static pv_result fail(std::string* error, pv_result code, const std::string& why) {
    if (error != nullptr) *error = why;
    return code;
  }

  // Tempo real: só repassa para o motor.
  void audioDeviceIOCallbackWithContext(const float* const* inputs, int numInputs, float* const* outputs,
                                        int numOutputs, int numSamples,
                                        const juce::AudioIODeviceCallbackContext&) override {
    callback_->deviceAudio(inputs, numInputs, outputs, numOutputs, static_cast<uint32_t>(numSamples));
  }

  // Começo e recomeço (o ASIO recomeça quando o buffer muda no painel da Behringer).
  void audioDeviceAboutToStart(juce::AudioIODevice* device) override {
    callback_->deviceStarting(static_cast<uint32_t>(device->getCurrentSampleRate() + 0.5),
                              static_cast<uint32_t>(device->getCurrentBufferSizeSamples()));
  }

  void audioDeviceStopped() override {}

  void audioDeviceError(const juce::String& message) override { callback_->deviceError(message.toRawUTF8()); }

  std::unique_ptr<juce::AudioIODeviceType> type_;
  std::unique_ptr<juce::AudioIODevice> device_;
  DeviceCallback* callback_ = nullptr;
};

std::unique_ptr<Device> make(int32_t type) { return std::make_unique<JuceDevice>(type); }

// O aparelho perdido fecha na linha de mensagens: o ASIO da JUCE fecha e reabre o driver nela
// (timerCallback, depois de um kAsioResetRequest), e um close() de outra linha ao mesmo tempo
// lia asioObject já nulo (fechamento por erro 0xc0000005 com o ASIO4ALL).
bool postToDeviceThread(std::function<void()> task) {
  if (messageThreadRunning()) return postToMessageThread(std::move(task));  // app (ponte)
  if (juce::MessageManager::getInstanceWithoutCreating() == nullptr) return false;
  return juce::MessageManager::callAsync(std::move(task));  // playvs-poc: linha principal
}

}  // namespace

void registerJuceDevices() {
  registerDeviceFactory(&make);
  registerDeviceThreadPoster(&postToDeviceThread);
}

}  // namespace playvs::juce_device
