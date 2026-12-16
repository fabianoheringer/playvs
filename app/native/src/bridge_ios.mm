// pvb_init do iPad (ADR-008): linha do cliente comum, aparelho RemoteIO, sem JUCE.
#include <memory>

#include "bridge_internal.h"
#include "ios_device.h"
#include "playvs/bridge.h"

extern "C" int32_t pvb_init(void) {
  playvs::ios_device::registerIosDevice();
  return playvs::bridge::start(playvs::bridge::makeThreadExecutor(), &playvs::ios_device::listDevices) ? 0 : 1;
}
