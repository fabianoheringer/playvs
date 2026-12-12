#include "loopback.h"

#include <algorithm>
#include <cmath>
#include <complex>
#include <limits>
#include <numbers>

namespace playvs {

namespace {

constexpr double kTwoPi = 2.0 * std::numbers::pi;
constexpr double kRate = 48000.0;

double wrap(double a) {
  while (a > std::numbers::pi) a -= kTwoPi;
  while (a < -std::numbers::pi) a += kTwoPi;
  return a;
}

// FFT iterativa de raiz 2, no lugar. inverse = true faz a inversa sem dividir por n.
void fft(std::vector<std::complex<double>>& a, bool inverse) {
  const std::size_t n = a.size();
  for (std::size_t i = 1, j = 0; i < n; ++i) {
    std::size_t bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) std::swap(a[i], a[j]);
  }
  for (std::size_t len = 2; len <= n; len <<= 1) {
    const double ang = (inverse ? kTwoPi : -kTwoPi) / static_cast<double>(len);
    const std::complex<double> wl(std::cos(ang), std::sin(ang));
    for (std::size_t i = 0; i < n; i += len) {
      std::complex<double> w(1.0, 0.0);
      for (std::size_t k = 0; k < len / 2; ++k) {
        const std::complex<double> u = a[i + k];
        const std::complex<double> v = a[i + k + len / 2] * w;
        a[i + k] = u + v;
        a[i + k + len / 2] = u - v;
        w *= wl;
      }
    }
  }
}

}  // namespace

std::vector<float> makePilotTable() {
  std::vector<float> t(kPilotTableFrames);
  for (uint32_t i = 0; i < kPilotTableFrames; ++i)
    t[i] = static_cast<float>(kPilotAmplitude * std::sin(kTwoPi * kPilotHz * i / kRate));
  return t;
}

std::vector<float> makeChirp() {
  std::vector<float> c(kChirpFrames);
  const double n = kChirpFrames;
  for (uint32_t k = 0; k < kChirpFrames; ++k) {
    const double t = k / kRate;
    const double dur = n / kRate;
    const double phase = kTwoPi * (kChirpFromHz * t + (kChirpToHz - kChirpFromHz) * t * t / (2.0 * dur));
    const double hann = 0.5 - 0.5 * std::cos(kTwoPi * k / (n - 1));
    c[k] = static_cast<float>(kPilotAmplitude * hann * std::sin(phase));
  }
  return c;
}

int32_t findChirpDelay(const std::vector<float>& chirp, const float* input, uint32_t frames) {
  const std::size_t need = static_cast<std::size_t>(kMaxLatencyFrames) + chirp.size();
  if (frames < need) return -1;
  std::size_t n = 1;
  while (n < need + chirp.size()) n <<= 1;
  std::vector<std::complex<double>> a(n), b(n);
  for (std::size_t i = 0; i < need; ++i) a[i] = input[i];
  for (std::size_t i = 0; i < chirp.size(); ++i) b[i] = chirp[i];
  fft(a, false);
  fft(b, false);
  for (std::size_t i = 0; i < n; ++i) a[i] *= std::conj(b[i]);
  fft(a, true);

  double chirpEnergy = 0;
  for (float v : chirp) chirpEnergy += static_cast<double>(v) * v;
  int32_t best = -1;
  double bestScore = 0;
  for (uint32_t lag = 0; lag < kMaxLatencyFrames; ++lag) {
    const double c = std::abs(a[lag].real()) / static_cast<double>(n);
    if (c > bestScore) {
      bestScore = c;
      best = static_cast<int32_t>(lag);
    }
  }
  if (best < 0) return -1;
  // Correlação normalizada no melhor atraso: o chirp tem de estar lá, com forma parecida.
  double inEnergy = 0;
  for (std::size_t i = 0; i < chirp.size(); ++i) {
    const double v = input[static_cast<std::size_t>(best) + i];
    inEnergy += v * v;
  }
  const double norm = std::sqrt(chirpEnergy * inEnergy);
  if (norm <= 0 || bestScore / norm < 0.5) return -1;
  return best;
}

PilotVerifier::PilotVerifier()
    : window_(kWindow), cosTable_(kPilotTableFrames), sinTable_(kPilotTableFrames), history_(kWindow) {
  for (int k = 0; k < kWindow; ++k) window_[static_cast<std::size_t>(k)] = 0.5 - 0.5 * std::cos(kTwoPi * k / kWindow);
  for (uint32_t i = 0; i < kPilotTableFrames; ++i) {
    cosTable_[i] = std::cos(kTwoPi * kPilotHz * i / kRate);
    sinTable_[i] = std::sin(kTwoPi * kPilotHz * i / kRate);
  }
  reset();
}

void PilotVerifier::reset() {
  std::fill(history_.begin(), history_.end(), 0.0f);
  count_ = 0;
  centers_.clear();
  phases_.clear();
  amps_.clear();
  locked_ = false;
  signalLost_ = false;
  holdoff_ = 0;
  ampRef_ = 0;
  slope_ = intercept_ = 0;
  sampleCheckFrom_ = std::numeric_limits<int64_t>::max();
  cachedAt_ = std::numeric_limits<int64_t>::min() / 2;
}

void PilotVerifier::predict(double center, double& phase) const { phase = intercept_ + slope_ * center; }

void PilotVerifier::glitch(int32_t kind) {
  ++glitchCount_;
  glitches_.push_back(Glitch{count_, kind});
  // As janelas que ainda contêm a falha são ignoradas, e a fase é reaprendida do zero.
  holdoff_ = kWindow / kHop;
  centers_.clear();
  phases_.clear();
  amps_.clear();
  locked_ = false;
  sampleCheckFrom_ = std::numeric_limits<int64_t>::max();
}

void PilotVerifier::process(const float* x, uint32_t n) {
  for (uint32_t i = 0; i < n; ++i) {
    const int64_t m = count_;
    history_[static_cast<std::size_t>(m % kWindow)] = x[i];
    // Amostra por amostra contra o tom esperado (pega um buraco curto de silêncio).
    if (locked_ && m >= sampleCheckFrom_) {
      // A fase prevista anda devagar (só a deriva): recalcula a cada 48 amostras.
      if (m - cachedAt_ >= 48) {
        double phase = 0;
        predict(static_cast<double>(m), phase);
        cachedCos_ = std::cos(phase);
        cachedSin_ = std::sin(phase);
        cachedAt_ = m;
      }
      const auto idx = static_cast<std::size_t>(m % kPilotTableFrames);
      // x = A sin(wm + phase) = A (sin wm cos phase + cos wm sin phase)
      const double expected = ampRef_ * (sinTable_[idx] * cachedCos_ + cosTable_[idx] * cachedSin_);
      if (std::abs(x[i] - expected) > kSampleThreshold) {
        ++count_;
        glitch(2);
        continue;
      }
    }
    ++count_;
    if (count_ >= kWindow && count_ % kHop == 0) analyseWindow();
  }
}

void PilotVerifier::analyseWindow() {
  // Demodulação na janela [count_ - kWindow, count_).
  double re = 0, im = 0, wsum = 0;
  for (int k = 0; k < kWindow; ++k) {
    const int64_t m = count_ - kWindow + k;
    const double v = history_[static_cast<std::size_t>(m % kWindow)] * window_[static_cast<std::size_t>(k)];
    const auto idx = static_cast<std::size_t>(m % kPilotTableFrames);
    re += v * sinTable_[idx];  // ~ (A/2) cos(phase)
    im += v * cosTable_[idx];  // ~ (A/2) sin(phase)
    wsum += window_[static_cast<std::size_t>(k)];
  }
  const double amp = 2.0 * std::sqrt(re * re + im * im) / wsum;
  const double phase = std::atan2(im, re);
  const double center = static_cast<double>(count_) - kWindow / 2.0;

  if (holdoff_ > 0) {
    --holdoff_;
    return;
  }
  if (amp < kMinAmplitude) {
    if (locked_ && !signalLost_) {
      signalLost_ = true;
      glitch(3);
    }
    return;
  }
  signalLost_ = false;

  if (locked_) {
    double predicted = 0;
    predict(center, predicted);
    const double err = wrap(phase - predicted);
    if (std::abs(err) > kPhaseThreshold) {
      glitch(0);
      return;
    }
    if (std::abs(amp / ampRef_ - 1.0) > kAmplitudeTolerance) {
      glitch(1);
      return;
    }
  }

  // Ainda aprendendo (no começo ou depois de uma falha): só aceita janelas coerentes com as
  // anteriores. Uma janela que mistura o fim de um buraco com o tom de volta recomeça o
  // aprendizado, sem contar falha.
  if (!locked_ && centers_.size() >= 2) {
    double predicted = 0;
    predict(center, predicted);
    if (std::abs(wrap(phase - predicted)) > kPhaseThreshold || std::abs(amp / ampRef_ - 1.0) > kAmplitudeTolerance) {
      centers_.clear();
      phases_.clear();
      amps_.clear();
    }
  }

  // Fase desenrolada perto da anterior.
  double unwrapped = phase;
  if (!phases_.empty()) unwrapped = phases_.back() + wrap(phase - phases_.back());
  centers_.push_back(center);
  phases_.push_back(unwrapped);
  amps_.push_back(amp);
  if (static_cast<int>(centers_.size()) > kHistory) {
    centers_.erase(centers_.begin());
    phases_.erase(phases_.begin());
    amps_.erase(amps_.begin());
  }

  // Reta da fase por mínimos quadrados (centrada, para não perder precisão).
  const auto h = static_cast<double>(centers_.size());
  double mc = 0, mp = 0, ma = 0;
  for (std::size_t i = 0; i < centers_.size(); ++i) {
    mc += centers_[i];
    mp += phases_[i];
    ma += amps_[i];
  }
  mc /= h;
  mp /= h;
  ma /= h;
  double sxy = 0, sxx = 0;
  for (std::size_t i = 0; i < centers_.size(); ++i) {
    sxy += (centers_[i] - mc) * (phases_[i] - mp);
    sxx += (centers_[i] - mc) * (centers_[i] - mc);
  }
  slope_ = sxx > 0 ? sxy / sxx : 0.0;
  intercept_ = mp - slope_ * mc;
  ampRef_ = ma;
  cachedAt_ = std::numeric_limits<int64_t>::min() / 2;  // a reta mudou: recalcula na próxima amostra
  if (!locked_ && static_cast<int>(centers_.size()) >= kMinHistory) {
    locked_ = true;
    sampleCheckFrom_ = count_;
  }
}

}  // namespace playvs
