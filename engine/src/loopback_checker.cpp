#include "loopback_checker.h"

#include <algorithm>

namespace playvs {

LoopbackChecker::LoopbackChecker() : notices_(256) {}

void LoopbackChecker::prepare(bool measureLatency) {
  pilot_ = makePilotTable();
  chirp_ = makeChirp();
  ring_.allocate(48000);  // 1 s (spec, Design: Teste de retorno)
  scratch_.assign(static_cast<std::size_t>(kReadChunk), 0.0f);
  verifier_.reset();
  LoopbackNotice drop{};
  while (notices_.pop(drop)) {
  }
  measureLatency_ = measureLatency;
  nextChirp_ = 0;
  copied_ = 0;
  measureInput_.assign(measureLatency ? static_cast<std::size_t>(kPilotStart) : 0, 0.0f);
  roundtrip_.store(-1, std::memory_order_relaxed);
  glitches_.store(0, std::memory_order_relaxed);
  overruns_.store(0, std::memory_order_relaxed);
  resync_.store(false, std::memory_order_relaxed);
  for (auto& m : measures_) m.store(-1, std::memory_order_relaxed);
  if (measureLatency) {
    pos_ = 0;
    phase_.store(kMeasuring, std::memory_order_release);
  } else {
    pos_ = kSettleFrames;
    verifierBase_ = pos_;
    phase_.store(kVerifying, std::memory_order_release);
  }
}

std::array<int32_t, LoopbackChecker::kChirps> LoopbackChecker::measures() const noexcept {
  std::array<int32_t, kChirps> out{};
  for (int i = 0; i < kChirps; ++i) out[static_cast<std::size_t>(i)] = measures_[static_cast<std::size_t>(i)].load(std::memory_order_relaxed);
  return out;
}

void LoopbackChecker::notify(const LoopbackNotice& n) {
  notices_.push(n);  // fila cheia: o contador atômico continua certo; só o evento se perde
}

void LoopbackChecker::step() {
  const int64_t end = ring_.end();
  if (end < 0) return;
  switch (phase_.load(std::memory_order_relaxed)) {
    case kMeasuring: measureStep(end); break;
    case kVerifying: verifyStep(end); break;
    default: break;
  }
}

// Copia a entrada da fase dos chirps para um buffer próprio logo que ela chega (cópia é barata) e
// analisa no máximo um chirp por passo: a correlação, que é lenta, não deixa o buffer de 1 s
// passar por cima de amostras ainda não copiadas.
void LoopbackChecker::measureStep(int64_t end) {
  const int64_t limit = std::min<int64_t>(end, kPilotStart);
  while (copied_ < limit) {
    const auto n = static_cast<uint32_t>(std::min(limit - copied_, kReadChunk));
    float* dst = measureInput_.data() + copied_;
    if (!ring_.read(copied_, dst, n)) {
      // Atraso do verificador: o trecho se perdeu; o chirp dele vai dar -1.
      overruns_.fetch_add(1, std::memory_order_relaxed);
      std::fill_n(dst, n, 0.0f);
    }
    copied_ += n;
  }
  if (nextChirp_ < kChirps) {
    const int64_t start = kFirstChirp + nextChirp_ * kChirpSpacing;
    if (copied_ < start + kChirpSpacing) return;
    const int32_t delay = findChirpDelay(chirp_, measureInput_.data() + start, static_cast<uint32_t>(kChirpSpacing));
    measures_[static_cast<std::size_t>(nextChirp_)].store(delay, std::memory_order_relaxed);
    ++nextChirp_;
  }
  if (nextChirp_ == kChirps) finishMeasuring();
}

// R5: 10 medidas variando no máximo 1 amostra. Senão o teste de retorno não começa, para não
// contar falhas falsas (sem cabo, sem permissão de microfone no iPad).
void LoopbackChecker::finishMeasuring() {
  std::array<int32_t, kChirps> m = measures();
  std::sort(m.begin(), m.end());
  if (m.front() < 0) {
    notify({LoopbackNotice::Failed, 0, kPilotStart, -1});
    phase_.store(kFailed, std::memory_order_release);
    return;
  }
  const int32_t spread = m.back() - m.front();
  if (spread > 1) {
    notify({LoopbackNotice::Failed, 0, kPilotStart, spread});
    phase_.store(kFailed, std::memory_order_release);
    return;
  }
  const int32_t rt = m[kChirps / 2];
  roundtrip_.store(rt, std::memory_order_release);
  notify({LoopbackNotice::Measured, 0, kPilotStart, rt});
  resync_.store(false, std::memory_order_relaxed);  // a primeira partida do aparelho não conta
  pos_ = kPilotStart + rt + kSettleFrames;
  verifierBase_ = pos_;
  verifier_.reset();
  phase_.store(kVerifying, std::memory_order_release);
}

void LoopbackChecker::verifyStep(int64_t end) {
  if (resync_.exchange(false, std::memory_order_acq_rel)) {
    verifier_.reset();
    pos_ = std::max(pos_, end + kSettleFrames);
    verifierBase_ = pos_;
  }
  while (pos_ < end) {
    const auto n = static_cast<uint32_t>(std::min(end - pos_, kReadChunk));
    if (!ring_.read(pos_, scratch_.data(), n)) {
      // O próprio verificador ficou para trás: conta à parte e recomeça (não é falha de áudio).
      overruns_.fetch_add(1, std::memory_order_relaxed);
      verifier_.reset();
      pos_ = std::max(pos_, ring_.end() - static_cast<int64_t>(ring_.capacity()) / 2);
      verifierBase_ = pos_;
      continue;
    }
    verifier_.process(scratch_.data(), n);
    pos_ += n;
    auto& found = verifier_.glitches();
    if (!found.empty()) {
      glitches_.fetch_add(found.size(), std::memory_order_relaxed);
      for (const PilotVerifier::Glitch& g : found)
        notify({LoopbackNotice::Glitch, g.kind, verifierBase_ + g.position, 0});
      found.clear();
    }
  }
}

}  // namespace playvs
