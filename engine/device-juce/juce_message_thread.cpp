// Linha de mensagens da JUCE dentro de uma biblioteca (spec 0004, Design). O ASIO da JUCE quer a
// linha de mensagens para abrir, fechar e recomeçar o aparelho; aqui ela é uma linha própria,
// que também é a linha do cliente do motor (todas as chamadas pv_* da ponte rodam nela).
#include "juce_message_thread.h"

#include <juce_audio_devices/juce_audio_devices.h>

#include <future>
#include <memory>
#include <mutex>
#include <thread>

#include "exit_safe_thread.h"
#include "playvs/engine.h"

namespace playvs::juce_device {

namespace {

std::mutex gMu;
// Global: se o processo sair com a linha rodando, solta em vez de abortar (ver exit_safe_thread.h).
playvs::ExitSafeThread gThread;
bool gRunning = false;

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

}  // namespace

bool startMessageThread() {
  std::lock_guard<std::mutex> lock(gMu);
  if (gRunning) return false;
  std::promise<void> ready;
  gThread.thread = std::thread([&ready] {
    juce::initialiseJuce_GUI();
    auto* mm = juce::MessageManager::getInstance();
    mm->setCurrentThreadAsMessageThread();
    ready.set_value();
    mm->runDispatchLoop();
    juce::shutdownJuce_GUI();
  });
  ready.get_future().wait();
  gRunning = true;
  return true;
}

void stopMessageThread() {
  std::lock_guard<std::mutex> lock(gMu);
  if (!gRunning) return;
  if (std::this_thread::get_id() == gThread.thread.get_id()) return;  // a própria linha não se espera
  // A parada entra na fila depois das tarefas já postadas.
  juce::MessageManager::callAsync([] { juce::MessageManager::getInstance()->stopDispatchLoop(); });
  if (gThread.thread.joinable()) gThread.thread.join();
  gRunning = false;
}

bool messageThreadRunning() {
  std::lock_guard<std::mutex> lock(gMu);
  return gRunning;
}

bool postToMessageThread(std::function<void()> task) {
  {
    std::lock_guard<std::mutex> lock(gMu);
    if (!gRunning) return false;
  }
  return juce::MessageManager::callAsync(std::move(task));
}

std::vector<std::string> listDevices(int32_t type, int32_t* defaultIndex) {
  std::vector<std::string> out;
  if (defaultIndex != nullptr) *defaultIndex = -1;
  std::unique_ptr<juce::AudioIODeviceType> t(createType(type));
  if (t == nullptr) return out;
  t->scanForDevices();
  for (const auto& n : t->getDeviceNames(false)) out.push_back(n.toStdString());
  if (defaultIndex != nullptr) *defaultIndex = t->getDefaultDeviceIndex(false);
  return out;
}

}  // namespace playvs::juce_device
