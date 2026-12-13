// Leitor de MP3 da importação (spec 0004, R33). Só para o conversor, fora do show: o motor nunca
// toca MP3. Decodifica com o dr_mp3 aos pedaços, sem carregar o arquivo inteiro. Tira o atraso e
// o enchimento do codificador quando o arquivo tem a marca Info/LAME (MP3 sem ela fica com o
// atraso do decodificador, perto de 529 amostras).
#pragma once
#include <cstdint>
#include <memory>
#include <string>

#include "playvs/engine.h"

namespace playvs::convert {

struct Mp3Info {
  uint32_t sample_rate = 0;
  uint32_t channels = 0;  // 1 ou 2
  int64_t frames = 0;     // quadros de áudio, já sem atraso e enchimento
};

class Mp3Reader {
 public:
  Mp3Reader();
  ~Mp3Reader();
  Mp3Reader(const Mp3Reader&) = delete;
  Mp3Reader& operator=(const Mp3Reader&) = delete;

  // Abre e conta os quadros. utf8_path é UTF-8 em todas as plataformas.
  // PV_ERR_IO: arquivo ausente ou ilegível. PV_ERR_FORMAT: não é MP3 ou não tem áudio.
  pv_result open(const std::string& utf8_path);
  void close();

  const Mp3Info& info() const { return info_; }
  const std::string& error() const { return error_; }

  // Lê até `frames` quadros em float intercalado. O que passa do fim sai como silêncio e
  // *frames_read recebe quantos vieram do arquivo. Se o arquivo acabar antes do que a contagem
  // prometeu (MP3 truncado ou corrompido no meio), devolve PV_ERR_IO com o motivo.
  pv_result read(float* dst, uint32_t frames, uint32_t* frames_read);

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
  Mp3Info info_{};
  std::string path_;
  std::string error_;
  int64_t position_ = 0;
};

}  // namespace playvs::convert
