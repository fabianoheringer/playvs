// FTZ e DAZ (spec 0002, R8): números desnormalizados viram zero no callback, para uma cauda de
// reverb ou de rampa nunca deixar a CPU lenta. No x86 são os bits FTZ e DAZ do MXCSR; no ARM
// existe só o bit FZ do FPCR, que cobre os dois casos.
#pragma once
#include <cstdint>

#if defined(_M_X64) || defined(_M_IX86) || defined(__x86_64__) || defined(__i386__)
#include <xmmintrin.h>
#define PV_FPU_X86 1
#elif defined(__aarch64__) && !defined(_MSC_VER)
#define PV_FPU_ARM64 1
#endif

namespace playvs {

using FpuState = uint64_t;

inline FpuState readFpuState() noexcept {
#if defined(PV_FPU_X86)
  return _mm_getcsr();
#elif defined(PV_FPU_ARM64)
  uint64_t fpcr = 0;
  __asm__ __volatile__("mrs %0, fpcr" : "=r"(fpcr));
  return fpcr;
#else
  return 0;
#endif
}

inline void writeFpuState(FpuState s) noexcept {
#if defined(PV_FPU_X86)
  _mm_setcsr(static_cast<unsigned int>(s));
#elif defined(PV_FPU_ARM64)
  __asm__ __volatile__("msr fpcr, %0" : : "r"(s));
#else
  (void)s;
#endif
}

inline constexpr FpuState kFlushToZeroBits =
#if defined(PV_FPU_X86)
    0x8040;  // FTZ (bit 15) e DAZ (bit 6)
#elif defined(PV_FPU_ARM64)
    uint64_t{1} << 24;  // FZ
#else
    0;
#endif

// Liga FTZ e DAZ e devolve o estado anterior.
inline FpuState enableFlushToZero() noexcept {
  const FpuState before = readFpuState();
  writeFpuState(before | kFlushToZeroBits);
  return before;
}

inline bool flushToZeroEnabled() noexcept {
  return kFlushToZeroBits != 0 && (readFpuState() & kFlushToZeroBits) == kFlushToZeroBits;
}

// Liga no escopo e devolve o estado de antes ao sair (renderização offline na linha do cliente).
class ScopedFlushToZero {
 public:
  ScopedFlushToZero() noexcept : before_(enableFlushToZero()) {}
  ~ScopedFlushToZero() { writeFpuState(before_); }
  ScopedFlushToZero(const ScopedFlushToZero&) = delete;
  ScopedFlushToZero& operator=(const ScopedFlushToZero&) = delete;

 private:
  FpuState before_;
};

}  // namespace playvs
