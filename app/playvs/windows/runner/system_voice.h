#ifndef RUNNER_SYSTEM_VOICE_H_
#define RUNNER_SYSTEM_VOICE_H_

#include <string>

// Voz pt-BR do Windows (SAPI), sem internet (spec 0020). Fala [text] e grava um WAV PCM 16 bits mono
// em [path]. Devolve "" se deu certo, "sem_voz" se não há voz em português do Brasil instalada, ou
// a mensagem do erro.
std::string SpeakToWav(const std::wstring& text, const std::wstring& path);

#endif  // RUNNER_SYSTEM_VOICE_H_
