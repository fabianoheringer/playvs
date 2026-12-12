// Teste de retorno do motor (spec 0002, Design: Teste de retorno; Métricas: latência de ida e
// volta). O cabo liga a saída do click à entrada do teste; as posições são contadas em amostras
// do aparelho, iguais para a saída e a entrada do mesmo callback.
//
// Roteiro da saída, sempre igual a cada abertura do aparelho:
//   0 a 0,5 s        silêncio
//   10 chirps        um a cada 0,6 s (100 ms de chirp e 500 ms de espera pelo retorno)
//   depois           tom piloto de 997 Hz, -12 dBFS, sem parar
//
// Linhas: render() e capture() rodam no callback (sem alocar nem travar); step() roda na linha
// do verificador, a cada 10 ms; os resultados saem por atômicos e por uma fila sem travas.
#pragma once
#include <array>
#include <atomic>
#include <cstdint>
#include <vector>

#include "capture_ring.h"
#include "loopback.h"
#include "spsc_queue.h"

namespace playvs {

struct LoopbackNotice {
  enum Kind : int32_t { Glitch = 0, Measured = 1, Failed = 2 };
  int32_t kind;
  int32_t glitchKind;  // PilotVerifier::Glitch::kind
  int64_t position;    // amostra do aparelho
  int64_t value;       // Measured: ida e volta em amostras; Failed: espalhamento (-1 sem chirp)
};

class LoopbackChecker {
 public:
  static constexpr int kChirps = 10;
  static constexpr int64_t kFirstChirp = 24000;
  static constexpr int64_t kChirpSpacing = kMaxLatencyFrames + kChirpFrames;  // 28.800
  static constexpr int64_t kPilotStart = kFirstChirp + kChirps * kChirpSpacing;
  static constexpr int64_t kSettleFrames = 4800;  // 100 ms de tom antes de começar a julgar
  static constexpr int64_t kReadChunk = 4800;

  LoopbackChecker();

  // Fora do callback, com o aparelho parado. measureLatency = false (listen): só o tom piloto,
  // verificado desde o começo, sem chirps.
  void prepare(bool measureLatency);

  // Callback: escreve o sinal de teste nas posições [t, t + n) do aparelho. No cabeçalho para o
  // RealtimeSanitizer enxergar o corpo a partir do callback.
  void render(int64_t t, float* dst, uint32_t n) const noexcept {
    const int64_t pilotFrom = measureLatency_ ? kPilotStart : 0;
    for (uint32_t k = 0; k < n; ++k) {
      const int64_t p = t + k;
      float v = 0.0f;
      if (p >= pilotFrom) {
        v = pilot_[static_cast<std::size_t>(p % kPilotTableFrames)];
      } else if (p >= kFirstChirp) {
        const int64_t off = (p - kFirstChirp) % kChirpSpacing;
        if (off < kChirpFrames) v = chirp_[static_cast<std::size_t>(off)];
      }
      dst[k] = v;
    }
  }
  // Callback: guarda a entrada do teste.
  void capture(int64_t t, const float* src, uint32_t n) noexcept { ring_.write(t, src, n); }
  // Qualquer linha: o aparelho recomeçou (troca de buffer no painel do driver). O verificador
  // reaprende a fase em vez de contar a descontinuidade como falha.
  void requestResync() noexcept { resync_.store(true, std::memory_order_release); }

  // Linha do verificador.
  void step();

  // Leituras de qualquer linha.
  int32_t roundtrip() const noexcept { return roundtrip_.load(std::memory_order_acquire); }
  uint64_t glitches() const noexcept { return glitches_.load(std::memory_order_relaxed); }
  uint64_t overruns() const noexcept { return overruns_.load(std::memory_order_relaxed); }
  bool verifying() const noexcept { return phase_.load(std::memory_order_acquire) == kVerifying; }
  bool failed() const noexcept { return phase_.load(std::memory_order_acquire) == kFailed; }
  // As 10 medidas (-1 = chirp não achado). Válidas depois que roundtrip() ou failed() mudam.
  std::array<int32_t, kChirps> measures() const noexcept;

  // Consumidor: a linha de controle.
  SpscQueue<LoopbackNotice>& notices() { return notices_; }

 private:
  enum Phase : int32_t { kMeasuring = 0, kVerifying = 1, kFailed = 2 };

  void measureStep(int64_t end);
  void verifyStep(int64_t end);
  void finishMeasuring();
  void notify(const LoopbackNotice& n);

  std::vector<float> pilot_;
  std::vector<float> chirp_;
  CaptureRing ring_;
  PilotVerifier verifier_;
  std::vector<float> scratch_;
  std::vector<float> measureInput_;  // entrada de 0 até kPilotStart (6,5 s), só na medida
  SpscQueue<LoopbackNotice> notices_;

  std::atomic<int32_t> phase_{kMeasuring};
  std::atomic<int32_t> roundtrip_{-1};
  std::atomic<uint64_t> glitches_{0};
  std::atomic<uint64_t> overruns_{0};
  std::atomic<bool> resync_{false};
  std::array<std::atomic<int32_t>, kChirps> measures_{};

  bool measureLatency_ = true;
  int nextChirp_ = 0;          // linha do verificador
  int64_t copied_ = 0;         // entrada já copiada para measureInput_
  int64_t pos_ = 0;            // próxima amostra a verificar
  int64_t verifierBase_ = 0;   // posição do aparelho em que o verificador recomeçou
};

}  // namespace playvs
