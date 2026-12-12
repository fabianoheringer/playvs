// Buffer perdido (spec 0002, Métricas): compara as amostras entregues pelo aparelho com o
// relógio monotônico, corrigindo a deriva do relógio da interface. Roda na linha de controle a
// cada 10 ms.
//
// déficit = tempo * taxa - amostras entregues. Drivers USB entregam callbacks com atraso
// irregular e em rajadas, então o déficit oscila; o piso dele (o momento mais adiantado) é
// estável, a não ser pela deriva: o relógio da interface anda algumas centenas de ppm diferente
// do monotônico, e o piso escorrega numa reta. Um buffer perdido de verdade é um degrau
// permanente de um buffer nesse piso; um driver que atrasa e depois põe em dia não é. O detector:
//   1. guarda o piso de cada segundo e estima a deriva pela mediana das inclinações entre pares
//      de pisos dos últimos 60 s (Theil-Sen: um degrau ou um segundo estranho não puxa a reta);
//   2. tira a deriva e compara o piso dos últimos 3 s com a mediana dos pisos dos 10 s antes;
//   3. se o piso ficou 0,75 buffer ou mais acima pelos 3 s inteiros, conta os buffers que
//      faltaram e passa a contar essas amostras como entregues, para não contar de novo.
// Defeitos corrigidos (12/12/2026, UMC202HD): sem a deriva, um buffer perdido falso a cada
// ~20 s; com janela de 0,5 s e reta por mínimos quadrados, um atraso temporário do driver
// contava, e o crédito falso entortava a reta e fazia contar de novo.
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
  static constexpr double kJudgeSeconds = 3.0;   // o piso tem de ficar acima por todo este tempo
  static constexpr int kFitSeconds = 60;         // pisos usados na deriva
  static constexpr int kMinFitBuckets = 5;       // antes disso, sem correção de deriva
  static constexpr int kMinBaselineBuckets = 3;  // antes disso, não julga

  void reset(uint32_t sampleRate, uint32_t bufferFrames) {
    rate_ = sampleRate;
    buffer_ = bufferFrames;
    credited_ = 0;
    slope_ = 0.0;
    samples_.clear();
    buckets_.clear();
    curSec_ = std::numeric_limits<int64_t>::min();
  }

  // t: segundos no relógio monotônico desde a abertura; delivered: amostras entregues até agora.
  // Devolve quantos buffers faltaram nesta chamada.
  uint64_t update(double t, int64_t delivered) {
    if (buffer_ == 0) return 0;
    const double d = t * rate_ - static_cast<double>(delivered + credited_);
    const auto sec = static_cast<int64_t>(std::floor(t));
    if (sec != curSec_) {
      if (curSec_ != std::numeric_limits<int64_t>::min()) {
        buckets_.emplace_back(curSec_, floorOf(curSec_));
        while (!buckets_.empty() && buckets_.front().first < sec - kFitSeconds) buckets_.pop_front();
        slope_ = theilSen();
      }
      curSec_ = sec;
    }
    samples_.emplace_back(t, d);
    while (!samples_.empty() && samples_.front().first < t - kJudgeSeconds - 2.0) samples_.pop_front();

    // Linha de base: mediana dos pisos sem a deriva, de segundos inteiros antes da janela julgada.
    base_.clear();
    for (const auto& [s, floor] : buckets_) {
      const double end = static_cast<double>(s + 1);
      if (end <= t - kJudgeSeconds && end > t - kJudgeSeconds - kLongSeconds)
        base_.push_back(floor - slope_ * (static_cast<double>(s) + 0.5));
    }
    if (static_cast<int>(base_.size()) < kMinBaselineBuckets) return 0;
    const auto mid = base_.begin() + static_cast<std::ptrdiff_t>(base_.size() / 2);
    std::nth_element(base_.begin(), mid, base_.end());
    const double baseline = *mid;

    double judged = std::numeric_limits<double>::max();
    for (const auto& [ts, ds] : samples_)
      if (ts >= t - kJudgeSeconds) judged = std::min(judged, ds - slope_ * ts);
    const double rise = judged - baseline;
    if (rise < 0.75 * buffer_) return 0;

    const auto missed = static_cast<uint64_t>(std::llround(rise / buffer_));
    const double credit = static_cast<double>(missed) * buffer_;
    credited_ += static_cast<int64_t>(missed) * buffer_;
    // O que foi medido na janela julgada (depois do buraco) passa a valer com o crédito, e os
    // pisos dos segundos que ela cobre são refeitos.
    for (auto& [ts, ds] : samples_)
      if (ts >= t - kJudgeSeconds) ds -= credit;
    for (auto& [s, floor] : buckets_)
      if (static_cast<double>(s + 1) > t - kJudgeSeconds) floor = floorOf(s);
    return missed;
  }

  // Deriva estimada, em amostras por segundo (positiva: a interface anda mais devagar).
  double driftSlope() const { return slope_; }

 private:
  double floorOf(int64_t s) const {
    double f = std::numeric_limits<double>::max();
    for (const auto& [ts, ds] : samples_)
      if (static_cast<int64_t>(std::floor(ts)) == s) f = std::min(f, ds);
    return f;
  }

  // Mediana das inclinações entre todos os pares de pisos (no máximo 60, uma vez por segundo).
  double theilSen() {
    if (static_cast<int>(buckets_.size()) < kMinFitBuckets) return 0.0;
    pairSlopes_.clear();
    for (std::size_t i = 0; i < buckets_.size(); ++i)
      for (std::size_t j = i + 1; j < buckets_.size(); ++j)
        pairSlopes_.push_back((buckets_[j].second - buckets_[i].second) /
                              static_cast<double>(buckets_[j].first - buckets_[i].first));
    const auto mid = pairSlopes_.begin() + static_cast<std::ptrdiff_t>(pairSlopes_.size() / 2);
    std::nth_element(pairSlopes_.begin(), mid, pairSlopes_.end());
    return *mid;
  }

  uint32_t rate_ = 48000;
  uint32_t buffer_ = 0;
  int64_t credited_ = 0;
  double slope_ = 0.0;
  std::deque<std::pair<double, double>> samples_;   // (t, déficit) dos últimos 5 s
  std::deque<std::pair<int64_t, double>> buckets_;  // (segundo, piso) dos segundos completos
  int64_t curSec_ = std::numeric_limits<int64_t>::min();
  std::vector<double> base_, pairSlopes_;           // reaproveitados entre chamadas
};

}  // namespace playvs
