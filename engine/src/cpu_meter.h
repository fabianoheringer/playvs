// CPU do callback (spec 0002, R6 e Métricas): duração de cada callback dividida pelo período do
// buffer. O callback só soma num histograma pré-alocado; a linha de controle tira a média, o
// percentil 99 e o pico de cada janela de 10 s comparando com o instantâneo anterior.
#pragma once
#include <algorithm>
#include <array>
#include <atomic>
#include <cstdint>

namespace playvs {

class CpuMeter {
 public:
  static constexpr int kBinsPerUnit = 1000;     // 0,1% do período por faixa
  static constexpr int kBins = 2 * kBinsPerUnit + 1;  // até 200%; a última junta o resto

  struct Window {
    uint64_t callbacks = 0;
    float mean = 0, p99 = 0, peak = 0;
  };

  // --- Callback: nunca aloca nem trava ---
  void record(double fraction) noexcept {
    if (!(fraction >= 0.0)) fraction = 0.0;
    const int bin = std::min(static_cast<int>(fraction * kBinsPerUnit), kBins - 1);
    counts_[static_cast<std::size_t>(bin)].fetch_add(1, std::memory_order_relaxed);
    const auto micro = static_cast<uint64_t>(std::min(fraction, 1000.0) * 1e6);
    sumMicro_.fetch_add(micro, std::memory_order_relaxed);
    raiseMax(windowPeakMicro_, micro);
    raiseMax(totalPeakMicro_, micro);
  }

  // --- Linha de controle ---
  Window takeWindow() noexcept {
    Window w;
    std::array<uint64_t, kBins> now{};
    uint64_t n = 0;
    for (std::size_t i = 0; i < now.size(); ++i) {
      now[i] = counts_[i].load(std::memory_order_relaxed);
      n += now[i] - last_[i];
    }
    const uint64_t sum = sumMicro_.load(std::memory_order_relaxed);
    const uint64_t peak = windowPeakMicro_.exchange(0, std::memory_order_relaxed);
    w.callbacks = n;
    if (n > 0) {
      w.mean = static_cast<float>(static_cast<double>(sum - lastSum_) / 1e6 / static_cast<double>(n));
      w.peak = static_cast<float>(static_cast<double>(peak) / 1e6);
      const uint64_t target = (n * 99 + 99) / 100;  // primeiro callback do 1% mais lento
      uint64_t acc = 0;
      for (std::size_t i = 0; i < now.size(); ++i) {
        acc += now[i] - last_[i];
        if (acc >= target) {
          w.p99 = static_cast<float>(static_cast<double>(i + 1) / kBinsPerUnit);
          break;
        }
      }
      w.p99 = std::min(w.p99, std::max(w.peak, 0.0f) + 1.0f / kBinsPerUnit);
    }
    last_ = now;
    lastSum_ = sum;
    return w;
  }

  float peakTotal() const noexcept {
    return static_cast<float>(static_cast<double>(totalPeakMicro_.load(std::memory_order_relaxed)) / 1e6);
  }

  // Histograma acumulado desde a criação (para o log calcular o percentil 99,9 do teste).
  uint64_t count(int bin) const noexcept { return counts_[static_cast<std::size_t>(bin)].load(std::memory_order_relaxed); }

 private:
  static void raiseMax(std::atomic<uint64_t>& a, uint64_t v) noexcept {
    uint64_t cur = a.load(std::memory_order_relaxed);
    while (v > cur && !a.compare_exchange_weak(cur, v, std::memory_order_relaxed)) {
    }
  }

  std::array<std::atomic<uint64_t>, kBins> counts_{};
  std::atomic<uint64_t> sumMicro_{0};
  std::atomic<uint64_t> windowPeakMicro_{0};
  std::atomic<uint64_t> totalPeakMicro_{0};
  // Só a linha de controle.
  std::array<uint64_t, kBins> last_{};
  uint64_t lastSum_ = 0;
};

}  // namespace playvs
