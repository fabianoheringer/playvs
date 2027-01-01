// Codificador de FLAC 24 bits sem perda para o envio à nuvem (spec 0016, R1/R2/R4). Fora do show.
// Próprio e pequeno (predição fixa de ordem 0 a 4, estéreo L/R, L/S, S/R ou M/S, Rice com
// partições), sem dependência nova; o decodificador de conferência é o dr_flac (ADR-011).
#pragma once
#include <atomic>
#include <string>

#include "playvs/engine.h"

namespace playvs::convert {

// Lê um WAV de 48 kHz (PCM 16/24 ou float, mono ou estéreo) e grava `dst` em FLAC de 24 bits.
// Float vira inteiro com arredondamento e limite em [-8388608, 8388607] (sem dither); o erro
// máximo é meio degrau de 24 bits. Grava em dst.tmp e renomeia no fim. `cancel` pode ser nulo.
pv_result encodeFlacFile(const std::string& srcWavUtf8, const std::string& dstUtf8, std::string* error,
                         const std::atomic<bool>* cancel);

}  // namespace playvs::convert
