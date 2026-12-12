// Ganchos só para os testes: leem e mexem no estado interno sem mudar a API em C.
#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <string>

#include "playvs/engine.h"

namespace playvs::testing_hooks {

// Clock em que os buffers de todos os stems da música `song` ficaram cheios pela última vez
// (A6, R2); -1 se ela ainda não foi carregada como próxima.
int64_t readyClockOfSong(const pv_engine* engine, int32_t song);

// Bytes reservados para o buffer circular de um stem da lista atual (A6, R1).
std::size_t reservedBytesPerStem(const pv_engine* engine);

// Para a linha de disco do dispositivo nulo, como um disco travado (A16).
void setDiskPaused(pv_engine* engine, bool paused);

// FTZ e DAZ estavam ligados dentro do último bloco renderizado (A8).
bool flushToZeroSeenInCallback(const pv_engine* engine);

// Taxa que o dispositivo nulo informa (A18). Antes de abrir: a taxa concedida na abertura.
// Com o aparelho aberto: o aviso de que ele recomeçou com outra taxa.
void setNullDeviceSampleRate(pv_engine* engine, uint32_t rate);

}  // namespace playvs::testing_hooks

namespace playvs::diagnostics {

// As 10 medidas de latência do teste de retorno da última abertura (-1 = chirp não achado), para
// o `playvs-poc latency` mostrar a variação (A4). Todas -1 sem teste de retorno.
std::array<int32_t, 10> roundtripMeasures(const pv_engine* engine);

// Acrescenta uma linha (objeto JSON sem o \n) ao log do motor, para o programa de teste gravar
// o que o motor não sabe: sistema, processador, bateria (relatório da spec 0002, Métricas).
// Linha do cliente. Sem log_path, não faz nada.
void logLine(pv_engine* engine, const std::string& json);

}  // namespace playvs::diagnostics
