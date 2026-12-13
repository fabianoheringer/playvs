// Conversor de taxa da importação (spec 0004, R18). Roda fora do show, numa linha própria:
// aloca, lê e grava disco à vontade. Nunca entra no callback de áudio.
#pragma once
#include <atomic>
#include <cstdint>
#include <string>
#include <vector>

#include "playvs/engine.h"

namespace playvs::convert {

inline constexpr uint32_t kTargetRate = 48000;
inline constexpr uint32_t kMinRate = 22050;
inline constexpr uint32_t kMaxRate = 192000;
inline constexpr uint32_t kMaxPhases = 1024;  // L máximo da razão L/M

// Filtro polifásico com razão racional L/M = saída/entrada (sinc com janela de Kaiser).
class Resampler {
 public:
  // Em erro (taxa fora da faixa ou sem razão simples), ok() é false e error() diz o motivo.
  Resampler(uint32_t inRate, uint32_t outRate);

  bool ok() const { return error_.empty(); }
  const std::string& error() const { return error_; }
  uint32_t up() const { return up_; }      // L
  uint32_t down() const { return down_; }  // M
  int taps() const { return taps_; }       // coeficientes por fase

  // Quadros de saída para `inFrames` de entrada: round(inFrames * out / in).
  int64_t outputFrames(int64_t inFrames) const;

  // Converte um canal inteiro que está na memória (testes e arquivos pequenos).
  std::vector<float> process(const std::vector<float>& in) const;

  // Coeficientes da fase p (0..L-1): pesos de x[i0 - taps/2 + 1 + k], k = 0..taps-1.
  const double* phase(uint32_t p) const { return &table_[static_cast<std::size_t>(p) * taps_]; }

 private:
  uint32_t in_ = 0, out_ = 0, up_ = 1, down_ = 1;
  int taps_ = 0;
  std::vector<double> table_;
  std::string error_;
};

// Arquivo com extensão .mp3 (sem diferença de maiúsculas): vai pelo leitor de MP3 (R33).
bool isMp3Path(const std::string& utf8Path);

// Converte um WAV (16, 24 ou 32 float, mono ou estéreo, qualquer taxa de 22,05 a 192 kHz) ou um MP3
// (R33; mono ou estéreo, de 22,05 a 48 kHz; em 48 kHz só decodifica) para um WAV float de 32 bits
// a 48 kHz. Lê e grava aos pedaços. Grava num .tmp e renomeia no fim; em
// erro apaga o .tmp e não toca no destino. `cancel` (pode ser nulo) interrompe.
pv_result convertFile(const std::string& srcUtf8, const std::string& dstUtf8, std::string* error,
                      const std::atomic<bool>* cancel = nullptr);

}  // namespace playvs::convert
