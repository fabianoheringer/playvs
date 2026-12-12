// pvb_init do app: a linha do cliente é a linha de mensagens da JUCE, criada pela camada de
// dispositivo. Este arquivo não inclui a JUCE; só fala com juce_device.h e juce_message_thread.h.
#include <memory>

#include "bridge_internal.h"
#include "juce_device.h"
#include "juce_message_thread.h"
#include "playvs/bridge.h"

namespace {

class JuceExecutor final : public playvs::bridge::Executor {
 public:
  bool post(std::function<void()> task) override { return playvs::juce_device::postToMessageThread(std::move(task)); }
  void shutdown() override { playvs::juce_device::stopMessageThread(); }
};

}  // namespace

extern "C" int32_t pvb_init(void) {
  playvs::juce_device::startMessageThread();
  playvs::juce_device::registerJuceDevices();
  return playvs::bridge::start(std::make_unique<JuceExecutor>(), &playvs::juce_device::listDevices) ? 0 : 1;
}
