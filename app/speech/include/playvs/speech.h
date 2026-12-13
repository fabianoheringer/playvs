/* playvs/speech.h - reconhecimento de fala para as seções da guia (spec 0006).
 *
 * Biblioteca separada da ponte do motor (playvs_speech, com o whisper.cpp dentro): não toca no
 * motor nem no áudio do show e pode ser chamada de qualquer linha, uma chamada por contexto de
 * cada vez. Textos em UTF-8; o char* devolvido é um JSON alocado aqui, liberado com pvs_free:
 * {"ok":true,"text":"Refrão","language":"pt"} ou {"ok":false,"error":"motivo"}. */
#pragma once
#include <stdint.h>

#if defined(_WIN32)
#if defined(PLAYVS_SPEECH_BUILD)
#define PVS_EXPORT __declspec(dllexport)
#else
#define PVS_EXPORT __declspec(dllimport)
#endif
#else
#define PVS_EXPORT __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define PVS_API_VERSION 1

PVS_EXPORT uint32_t pvs_api_version(void);

/* Carrega o modelo ggml do Whisper. Nulo se não abrir. */
PVS_EXPORT void* pvs_open(const char* model_path);
PVS_EXPORT void pvs_close(void* ctx);
PVS_EXPORT void pvs_free(char* text);

/* Reconhece um trecho curto de áudio mono, float, 16 kHz (até 30 s). language: "auto", "pt",
 * "en"... (nulo = "auto"). prompt: contexto inicial com as palavras esperadas (pode ser nulo). */
PVS_EXPORT char* pvs_transcribe(void* ctx, const float* samples, int32_t count, const char* language,
                                const char* prompt);

#ifdef __cplusplus
}
#endif
