// Linha de vida longa guardada numa variável global ou estática. O destrutor de um std::thread
// que ainda roda chama std::terminate; numa DLL isso acontece quando o processo sai sem ter
// parado a linha (o app fechou sem pvb_shutdown), e o Windows mostra um fechamento por erro
// (0xc0000409 em ucrtbase!abort). Na saída do processo o sistema já encerrou a linha: aqui ela só
// é solta. Quem quer esperar a linha continua chamando join() antes.
#pragma once
#include <thread>

namespace playvs {

class ExitSafeThread {
 public:
  ExitSafeThread() = default;
  ExitSafeThread(const ExitSafeThread&) = delete;
  ExitSafeThread& operator=(const ExitSafeThread&) = delete;
  ~ExitSafeThread() {
    if (thread.joinable()) thread.detach();
  }

  std::thread thread;
};

}  // namespace playvs
