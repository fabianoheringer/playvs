// Leitor de FLAC da importação (spec 0016, R3/R4). Só para o conversor, fora do show: o motor nunca
// toca FLAC; o arquivo baixado da nuvem vira WAV de 48 kHz na importação, como o MP3.
#pragma once
#include <cstdint>
#include <memory>
#include <string>

#include "playvs/engine.h"

namespace playvs::convert {

struct FlacInfo {
  uint32_t sample_rate = 0;
  uint32_t channels = 0;  // 1 ou 2
  int64_t frames = 0;
};

class FlacReader {
 public:
  FlacReader();
  ~FlacReader();
  FlacReader(const FlacReader&) = delete;
  FlacReader& operator=(const FlacReader&) = delete;

  // PV_ERR_IO: arquivo ausente. PV_ERR_FORMAT: não é FLAC, sem áudio, sem contagem de amostras
  // ou com mais de 2 canais.
  pv_result open(const std::string& utf8_path);
  void close();

  const FlacInfo& info() const { return info_; }
  const std::string& error() const { return error_; }

  // Lê até `frames` quadros em float intercalado; o que passa do fim sai como silêncio.
  // FLAC que acaba antes da contagem do cabeçalho (truncado) devolve PV_ERR_IO.
  pv_result read(float* dst, uint32_t frames, uint32_t* frames_read);

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
  FlacInfo info_{};
  std::string path_;
  std::string error_;
  int64_t position_ = 0;
};

bool isFlacPath(const std::string& utf8Path);

}  // namespace playvs::convert
