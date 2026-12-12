// Log JSON Lines do motor (spec 0002, R15; Erros e casos-limite: falha ao gravar o log).
// Nunca é usado no callback: quem escreve é a linha de controle (ou a do cliente, no dispositivo
// nulo e para os eventos da própria linha do cliente). As linhas se juntam na memória e vão
// para o arquivo a cada 10 s. Se o arquivo falha, o áudio não muda: as linhas perdidas são
// contadas, o motor avisa uma vez com ERROR e tenta de novo na janela seguinte; quando volta,
// grava uma linha "log_gap" com quantas se perderam, para o relatório mostrar o trecho sem log.
#pragma once
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <mutex>
#include <string>

#include "playvs/engine.h"

namespace playvs {

// "2026-12-12T05:30:00.123456Z"
std::string utcString(int64_t utcMicros);
// Texto entre aspas, com escape de JSON.
std::string jsonString(const std::string& text);
const char* eventTypeName(int32_t type);
const char* deviceTypeName(int32_t type);
// Uma linha "event" pronta (sem o \n).
std::string eventJson(const pv_event& ev);

class EventLog {
 public:
  ~EventLog() { close(); }

  // Guarda o caminho e tenta abrir para acrescentar. Caminho vazio desliga o log.
  void open(const std::string& path);
  bool enabled() const;
  // Acrescenta uma linha (sem o \n) à espera da próxima gravação.
  void line(const std::string& json);
  // Grava o que está esperando. Devolve true só na primeira falha desde a última gravação boa,
  // para quem chama avisar uma vez com ERROR.
  bool flush(int64_t utcMicros);
  void close();
  uint64_t lostLines() const;

 private:
  bool writeAll(const std::string& text);

  mutable std::mutex mutex_;
  std::string path_;
  std::ofstream file_;
  std::string pending_;
  uint64_t pendingLines_ = 0;
  uint64_t lostLines_ = 0;       // total
  uint64_t lostSinceGood_ = 0;   // desde a última gravação boa
  bool failing_ = false;
};

}  // namespace playvs
