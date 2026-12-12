// Memória do processo (spec 0002, R7): bytes privados no Windows, phys_footprint no macOS e no
// iOS, memória residente no Linux. Só fora do callback.
#pragma once
#include <cstdint>

namespace playvs {
uint64_t processPrivateBytes();
}
