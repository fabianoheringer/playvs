// Partes internas da ponte (spec 0004, Design), usadas pela DLL e pelos testes.
#pragma once
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace playvs::bridge {

// A linha do cliente do motor: tudo o que chama pv_* roda numa só linha, na ordem em que chegou.
class Executor {
 public:
  virtual ~Executor() = default;
  // false se a linha já está parando: a tarefa não vai rodar.
  virtual bool post(std::function<void()> task) = 0;
  // Termina a linha depois das tarefas já postadas; volta só quando ela acabou.
  virtual void shutdown() = 0;
};

// Uma linha comum com fila de tarefas (testes e sistemas sem JUCE).
std::unique_ptr<Executor> makeThreadExecutor();

// Nomes dos aparelhos de um tipo PV_DEVICE_*; *defaultIndex recebe o padrão ou -1.
// Chamado na linha do cliente.
using DeviceLister = std::vector<std::string> (*)(int32_t type, int32_t* defaultIndex);

// Liga a ponte com o executor e o listador. Devolve false se já estava ligada.
bool start(std::unique_ptr<Executor> executor, DeviceLister lister);
// Fecha o motor (se aberto), para a leitura do estado e encerra o executor.
void stop();

// Prazo de uma chamada que espera a linha do cliente (driver travado não prende o app).
void setCallTimeoutForTests(int milliseconds);

// A1 (spec 0004): quantas chamadas pv_* aconteceram fora da linha do cliente. Deve ser 0.
uint64_t callsOffClientThread();

// Texto em JSON com aspas e escapes.
std::string jsonString(const std::string& text);

}  // namespace playvs::bridge
