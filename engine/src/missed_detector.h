// Buffer perdido (spec 0002, Métricas): compara as amostras entregues pelo aparelho com o
// relógio monotônico. Roda na linha de controle a cada 10 ms.
//
// déficit = tempo * taxa - amostras entregues. Drivers USB entregam callbacks em rajadas, então
// o déficit oscila; e o relógio da interface anda um pouco diferente do monotônico (deriva),
// então ele escorrega devagar. O piso do déficit (o mínimo, o momento mais adiantado) é estável:
// só sobe quando faltam amostras de verdade. O detector compara o piso dos últimos 0,5 s com o
// dos 10 s anteriores; se subiu um buffer ou mais (com 25% de folga para a deriva), conta os
// buffers que faltaram e passa a contar essas amostras como entregues.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <deque>
#include <limits>
#include <utility>

namespace playvs {

class MissedBufferDetector {
 public:
  static constexpr double kLongSeconds = 10.0;
  static constexpr double kShortSeconds = 0.5;
  static constexpr double kWarmupSeconds = 1.0;

  void reset(uint32_t sampleRate, uint32_t bufferFrames) {
    rate_ = sampleRate;
    buffer_ = bufferFrames;
    credited_ = 0;
    window_.clear();
  }

  // t: segundos no relógio monotônico desde a abertura; delivered: amostras entregues até agora.
  // Devolve quantos buffers faltaram nesta chamada.
  uint64_t update(double t, int64_t delivered) {
    if (buffer_ == 0) return 0;
    window_.emplace_back(t, t * rate_ - static_cast<double>(delivered + credited_));
    while (!window_.empty() && window_.front().first < t - kLongSeconds - kShortSeconds) window_.pop_front();
    if (window_.front().first > t - kShortSeconds - kWarmupSeconds) return 0;  // pouco histórico ainda

    double longMin = std::numeric_limits<double>::max();
    double shortMin = std::numeric_limits<double>::max();
    for (const auto& w : window_) {
      if (w.first < t - kShortSeconds) longMin = std::min(longMin, w.second);
      else shortMin = std::min(shortMin, w.second);
    }
    const double rise = shortMin - longMin;
    if (rise < 0.75 * buffer_) return 0;
    const auto missed = static_cast<uint64_t>(std::llround(rise / buffer_));
    credited_ += static_cast<int64_t>(missed) * buffer_;
    // O histórico passa a valer com as amostras creditadas, para não contar de novo.
    for (auto& w : window_) {
      if (w.first >= t - kShortSeconds) w.second -= static_cast<double>(missed) * buffer_;
    }
    return missed;
  }

 private:
  uint32_t rate_ = 48000;
  uint32_t buffer_ = 0;
  int64_t credited_ = 0;
  std::deque<std::pair<double, double>> window_;
};

}  // namespace playvs
