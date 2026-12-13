#include "device.h"

#include <atomic>

namespace playvs {

namespace {
std::atomic<DeviceFactory> gFactory{nullptr};
std::atomic<DeviceThreadPoster> gPoster{nullptr};
}

void registerDeviceFactory(DeviceFactory factory) { gFactory.store(factory, std::memory_order_release); }

DeviceFactory deviceFactory() { return gFactory.load(std::memory_order_acquire); }

void registerDeviceThreadPoster(DeviceThreadPoster poster) { gPoster.store(poster, std::memory_order_release); }

DeviceThreadPoster deviceThreadPoster() { return gPoster.load(std::memory_order_acquire); }

}  // namespace playvs
