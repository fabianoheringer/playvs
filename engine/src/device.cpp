#include "device.h"

#include <atomic>

namespace playvs {

namespace {
std::atomic<DeviceFactory> gFactory{nullptr};
}

void registerDeviceFactory(DeviceFactory factory) { gFactory.store(factory, std::memory_order_release); }

DeviceFactory deviceFactory() { return gFactory.load(std::memory_order_acquire); }

}  // namespace playvs
