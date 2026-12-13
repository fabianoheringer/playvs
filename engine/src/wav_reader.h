// Leitor de WAV do motor (spec 0002, R1 e Erros e casos-limite).
// Roda só na linha de disco, nunca no callback: abre arquivo, lê do disco e pode demorar.
// Lê aos pedaços, sem carregar o arquivo inteiro e sem mapear em memória.
// Aceita PCM de 16 e 24 bits e float de 32 bits, mono ou estéreo, só a 48 kHz.
#pragma once
#include <cstdint>
#include <fstream>
#include <string>
#include <vector>

#include "playvs/engine.h"

namespace playvs {

enum class WavSampleFormat : int32_t { Pcm16 = 0, Pcm24 = 1, Float32 = 2 };

struct WavInfo {
  uint32_t sample_rate = 0;
  uint32_t channels = 0;  // 1 ou 2
  WavSampleFormat format = WavSampleFormat::Pcm16;
  uint32_t bytes_per_frame = 0;
  int64_t frames = 0;
  int64_t data_offset = 0;  // posição do primeiro byte de áudio no arquivo
};

class WavReader {
 public:
  static constexpr uint32_t kRequiredSampleRate = 48000;
  static constexpr uint32_t kMaxChannels = 2;
  // Tamanho do pedaço lido do disco por vez; o espaço de trabalho é reservado no construtor.
  static constexpr uint32_t kChunkFrames = 4096;

  WavReader();
  WavReader(const WavReader&) = delete;
  WavReader& operator=(const WavReader&) = delete;

  // Abre e confere o cabeçalho. utf8_path é UTF-8 em todas as plataformas.
  // PV_ERR_IO: arquivo ausente, ilegível, corrompido ou truncado (dados declarados além do fim).
  // PV_ERR_FORMAT: WAV válido fora do que o motor toca (taxa diferente de 48 kHz, mais de
  // 2 canais, PCM de 8 ou 32 bits, float de 64 bits, compressão).
  // Em erro, error() diz o motivo e o nome do arquivo.
  pv_result open(const char* utf8_path) { return open(utf8_path, false); }
  // anyRate: aceita qualquer taxa de 8 a 384 kHz. Só para o conversor da importação (spec 0004,
  // R18), fora do show; o motor sempre abre com a taxa exigida.
  pv_result open(const char* utf8_path, bool anyRate);
  void close();

  bool isOpen() const { return open_; }
  const WavInfo& info() const { return info_; }
  const std::string& error() const { return error_; }
  int64_t position() const { return position_; }

  // Vai para o quadro pedido (0 a frames). Além do fim devolve PV_ERR_INVALID_ARG.
  pv_result seek(int64_t frame);

  // Lê até `frames` quadros em float intercalado (frames * channels valores) em dst.
  // O que passa do fim do arquivo sai como silêncio. *frames_read recebe quantos quadros
  // vieram do arquivo. Se o disco falhar no meio, o resto sai em silêncio e a função
  // devolve PV_ERR_IO (spec: silêncio no stem e evento ERROR, sem parar a música).
  // Valores float que não são números finitos viram 0, para não contaminarem a mixagem.
  pv_result read(float* dst, uint32_t frames, uint32_t* frames_read);

 private:
  pv_result fail(pv_result code, const std::string& why);

  std::ifstream file_;
  std::vector<unsigned char> scratch_;
  WavInfo info_{};
  std::string path_;
  std::string error_;
  int64_t position_ = 0;
  bool open_ = false;
};

}  // namespace playvs
