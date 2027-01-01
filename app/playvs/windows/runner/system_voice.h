#ifndef RUNNER_SYSTEM_VOICE_H_
#define RUNNER_SYSTEM_VOICE_H_

#include <string>
#include <utility>
#include <vector>

// Voz pt-BR do Windows (SAPI), sem internet (spec 0020). Fala [text] e grava um WAV PCM 16 bits mono
// em [path]. Devolve "" se deu certo, "sem_voz" se não há voz em português do Brasil instalada, ou
// a mensagem do erro.
std::string SpeakToWav(const std::wstring& text, const std::wstring& path,
                       const std::wstring& voice_id = L"", bool excited = true);

// Fala no alto, para ouvir a voz antes de gerar. Mesmos códigos de SpeakToWav.
std::string SpeakAloud(const std::wstring& text, const std::wstring& voice_id, bool excited);

// Vozes pt-BR instaladas: (id, nome).
std::vector<std::pair<std::wstring, std::wstring>> ListVoices();

#endif  // RUNNER_SYSTEM_VOICE_H_
