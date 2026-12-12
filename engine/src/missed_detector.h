// Buffer perdido (spec 0002, Métricas): compara as amostras entregues pelo aparelho com o
// relógio monotônico, corrigindo a deriva do relógio da interface. Roda na linha de controle a
// cada 10 ms.
//
// déficit = tempo * taxa - amostras entregues. Drivers USB entregam callbacks com atraso
// irregular e em rajadas, então o déficit oscila; o piso dele (o momento mais adiantado) é
// estável, a não ser pela deriva: o relógio da interface anda algumas centenas de ppm diferente
// do monotônico, e o piso escorrega devagar numa reta. O detector:
//   1. guarda o piso de cada segundo e ajusta uma reta neles (últimos 60 s): é a deriva;
//   2. tira a reta de tudo e compara o piso dos últimos 0,5 s com a mediana dos pisos dos 10 s
//      anteriores (a mediana não liga para um callback isolado que chegou adiantado);
//   3. se subiu 0,75 buffer ou mais, conta os buffers que faltaram e passa a contar essas
//      amostras como entregues, para não contar de novo.
// Defeito corrigido (12/12/2026, UMC202HD): sem a reta, a deriva somada ao atraso irregular do
// USB contava um buffer perdido falso a cada ~20 s.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <deque>
#include <limits>
#include <utility>
#include <vector>

namespace playvs {

class MissedBufferDetector {
 public:
  static constexpr double kLongSeconds = 10.0;   // linha de base
  static constexpr double kShortSeconds = 0.5;   // o que está sendo julgado
  static constexpr int kFitSeconds = 60;         // pisos usados na reta da deriva
  static constexpr int kMinFitBuckets = 5;       // antes disso, sem correção de deriva
  static constexpr int kMinBaselineBuckets = 3;  // antes disso, não julga

  void reset(uint32_t sampleRate, uint32_t bufferFrames) {
    rate_ = sampleRate;
    buffer_ = bufferFrames;
    credited_ = 0;
    samples_.clear();
    buckets_.clear();
    curSec_ = std::numeric_limits<int64_t>::min();
    curFloor_ = std::numeric_limits<double>::max();
  }

  // t: segundos no relógio monotônico desde a abertura; delivered: amostras entregues até agora.
  // Devolve quantos buffers faltaram nesta chamada.
  uint64_t update(double t, int64_t delivered) {
    if (buffer_ == 0) return 0;
    const double d = t * rate_ - static_cast<double>(delivered + credited_);
    const auto sec = static_cast<int64_t>(std::floor(t));
    if (sec != curSec_) {
      if (curSec_ != std::numeric_limits<int64_t>::min()) buckets_.emplace_back(curSec_, curFloor_);
      while (!buckets_.empty() && buckets_.front().first < sec - kFitSeconds) buckets_.pop_front();
      curSec_ = sec;
      curFloor_ = std::numeric_limits<double>::max();
    }
    curFloor_ = std::min(curFloor_, d);
    samples_.emplace_back(t, d);
    while (!samples_.empty() && samples_.front().first < t - 2.0) samples_.pop_front();

    const double slope = driftSlope();
    // Linha de base: mediana dos pisos sem a deriva, de segundos inteiros antes da janela curta.
    std::vector<double> base;
    for (const auto& [s, floor] : buckets_) {
      const double end = static_cast<double>(s + 1);
      if (end <= t - kShortSeconds && end > t - kShortSeconds - kLongSeconds)
        base.push_back(floor - slope * (static_cast<double>(s) + 0.5));
    }
    if (static_cast<int>(base.size()) < kMinBaselineBuckets) return 0;
    std::nth_element(base.begin(), base.begin() + static_cast<std::ptrdiff_t>(base.size() / 2), base.end());
    const double baseline = base[base.size() / 2];

    double shortMin = std::numeric_limits<double>::max();
    for (const auto& [ts, ds] : samples_)
      if (ts >= t - kShortSeconds) shortMin = std::min(shortMin, ds - slope * ts);
    const double rise = shortMin - baseline;
    if (rise < 0.75 * buffer_) return 0;

    const auto missed = static_cast<uint64_t>(std::llround(rise / buffer_));
    const double credit = static_cast<double>(missed) * buffer_;
    credited_ += static_cast<int64_t>(missed) * buffer_;
    // O que já foi medido depois do buraco passa a valer com as amostras creditadas.
    curFloor_ = std::numeric_limits<double>::max();
    for (auto& [ts, ds] : samples_) {
      if (ts >= t - kShortSeconds) ds -= credit;
      if (static_cast<int64_t>(std::floor(ts)) == curSec_) curFloor_ = std::min(curFloor_, ds);
    }
    return missed;
  }

  // Deriva estimada, em amostras por segundo (positiva: a interface anda mais devagar).
  double driftSlope() const {
    if (static_cast<int>(buckets_.size()) < kMinFitBuckets) return 0.0;
    double sx = 0, sy = 0, sxx = 0, sxy = 0;
    const double n = static_cast<double>(buckets_.size());
    const double x0 = static_cast<double>(buckets_.front().first);
    for (const auto& [s, floor] : buckets_) {
      const double x = static_cast<double>(s) - x0;
      sx += x;
      sy += floor;
      sxx += x * x;
      sxy += x * floor;
    }
    const double den = n * sxx - sx * sx;
    return den > 0 ? (n * sxy - sx * sy) / den : 0.0;
  }

 private:
  uint32_t rate_ = 48000;
  uint32_t buffer_ = 0;
  int64_t credited_ = 0;
  std::deque<std::pair<double, double>> samples_;   // (t, déficit) dos últimos 2 s
  std::deque<std::pair<int64_t, double>> buckets_;  // (segundo, piso) dos segundos completos
  int64_t curSec_ = std::numeric_limits<int64_t>::min();
  double curFloor_ = std::numeric_limits<double>::max();
};

}  // namespace playvs
