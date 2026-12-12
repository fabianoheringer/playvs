// Ganchos só para os testes: leem e mexem no estado interno sem mudar a API em C.
#pragma once
#include <cstddef>
#include <cstdint>

#include "playvs/engine.h"

namespace playvs::testing_hooks {

// Clock em que os buffers de todos os stems da música `song` ficaram cheios pela última vez
// (A6, R2); -1 se ela ainda não foi carregada como próxima.
int64_t readyClockOfSong(const pv_engine* engine, int32_t song);

// Bytes reservados para o buffer circular de um stem da lista atual (A6, R1).
std::size_t reservedBytesPerStem(const pv_engine* engine);

// Para a linha de disco do dispositivo nulo, como um disco travado (A16).
void setDiskPaused(pv_engine* engine, bool paused);

}  // namespace playvs::testing_hooks
