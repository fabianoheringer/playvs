/* playvs/bridge.h - ponte entre o app (Dart, por FFI) e o motor. Spec 0004, Design.
 *
 * Provisória: o contrato definitivo da ponte é da fase 3 (ADR-004).
 * - Toda chamada pv_* acontece numa só linha, a linha do cliente (no app, a linha de mensagens
 *   da JUCE). As funções abaixo levam o trabalho até lá e esperam a resposta, exceto
 *   pvb_stats_json, pvb_levels_json e pvb_poll_events_json, que leem um cache e voltam na hora.
 * - Por isso o app chama as funções que esperam num isolate de trabalho, nunca no da tela.
 * - Textos de entrada e saída em UTF-8. Toda função que devolve char* devolve um JSON alocado
 *   pela ponte, que o chamador libera com pvb_free. Resposta de comando:
 *   {"ok":true,...} ou {"ok":false,"code":"PV_ERR_DEVICE","error":"motivo"}. */
#pragma once
#include <stdint.h>

#if defined(_WIN32)
#if defined(PLAYVS_BRIDGE_BUILD)
#define PVB_EXPORT __declspec(dllexport)
#else
#define PVB_EXPORT __declspec(dllimport)
#endif
#else
#define PVB_EXPORT __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define PVB_API_VERSION 3

PVB_EXPORT uint32_t pvb_api_version(void);

/* Cria a linha do cliente e registra os aparelhos reais. 0 = ok. Chamar uma vez. */
PVB_EXPORT int32_t pvb_init(void);
/* Fecha o aparelho, destrói o motor e encerra a linha do cliente. */
PVB_EXPORT void pvb_shutdown(void);
PVB_EXPORT void pvb_free(char* text);

/* {"ok":true,"devices":["UMC ASIO Driver",...],"default":0} para PV_DEVICE_*. */
PVB_EXPORT char* pvb_devices_json(int32_t device_type);

/* Cria o motor e abre o aparelho. name vazio = padrão. loopback_input -1 desliga o teste de
 * retorno. log_path vazio = sem log. Resposta com o que o sistema concedeu. */
PVB_EXPORT char* pvb_open(int32_t device_type, const char* name, uint32_t buffer_frames,
                          int32_t loopback_input, const char* log_path);
PVB_EXPORT char* pvb_close(void);

/* Caminhos dos manifestos separados por '\n', sem repetição (spec 0004, Música atual). */
PVB_EXPORT char* pvb_set_playlist(const char* manifest_paths);
/* Igual, mas a primeira música começa no quadro start_sample (48 kHz). Só parado (spec 0004, R20). */
PVB_EXPORT char* pvb_set_playlist_at(const char* manifest_paths, int64_t start_sample);
PVB_EXPORT char* pvb_set_output_profile(const char* name, int32_t click_channel, int32_t band_channel,
                                        float click_gain_db, float band_gain_db);
PVB_EXPORT char* pvb_play(void);
PVB_EXPORT char* pvb_stop(void);
PVB_EXPORT char* pvb_next_song(void);
PVB_EXPORT char* pvb_set_stem_gain(const char* stem_id, float gain_db);
/* Pulo programado na música atual (loop, troca de seção): ao chegar ao quadro from_frame, segue em
 * to_frame, sem corte. repeat != 0 repete a cada volta até pvb_clear_jump. Ver pv_engine_set_jump. */
PVB_EXPORT char* pvb_set_jump(int64_t from_frame, int64_t to_frame, int32_t repeat);
PVB_EXPORT char* pvb_clear_jump(void);
/* Pausa com fade: a saída cai a zero em duration_ms e o transporte para, guardando a posição. */
PVB_EXPORT char* pvb_fade_stop(uint32_t duration_ms);
/* Mantém a tela acesa e o Windows acordado (1) ou libera (0). */
/* Camadas de pad (spec 0018; ver pv_engine_pad_*): loops em RAM somados ao bus do click, com a
 * música parada ou tocando. pvb_pad_load lê o WAV (48 kHz, até 120 s) na linha do cliente. */
PVB_EXPORT char* pvb_pad_load(int32_t layer, const char* wav_path, uint32_t fade_ms);
PVB_EXPORT char* pvb_pad_set(int32_t layer, int32_t on, uint32_t fade_ms);
PVB_EXPORT char* pvb_pad_set_gain(int32_t layer, float gain_db);
PVB_EXPORT char* pvb_keep_awake(int32_t on);

/* Do cache, sem esperar: {"open":false} ou {"open":true,"device":"...","stats":{...}}. */
PVB_EXPORT char* pvb_stats_json(void);
/* Do cache, sem esperar: medidores (spec 0004, R34), [pico, rms] lineares (1 = 0 dBFS) por stem
 * na ordem do manifesto da música "song" e por bus (click, banda):
 * {"song":0,"stems":[[0.5,0.35],...],"bus":[[...],[...]]}; fechado: {"song":-1,"stems":[],"bus":[]}. */
PVB_EXPORT char* pvb_levels_json(void);
/* Do cache, sem esperar: [{"type":"SONG_STARTED","clock":...,"wall_us":...,"value":...,"detail":"..."}]. */
PVB_EXPORT char* pvb_poll_events_json(void);

/* Sem motor, em qualquer linha. */
/* Manifesto: {"ok":true,"title":"...","frames":N,"stems":[{"id","file","role","bus","gainDb","channels","frames"}]}. */
PVB_EXPORT char* pvb_song_info(const char* manifest_path);
/* WAVs e MP3 da pasta (sem subpastas): {"ok":true,"files":[{"file","ok","channels","sampleRate","frames","error",
 * "convertible"}]}. ok=false com convertible=true: WAV bom em outra taxa ou MP3 (R33), que pvb_convert_start
 * converte para WAV a 48 kHz. */
PVB_EXPORT char* pvb_scan_folder(const char* folder);
/* Gera músicas de teste numa linha própria; acompanhar com pvb_gen_stems_status. */
PVB_EXPORT char* pvb_gen_stems_start(const char* out_folder, int32_t songs, double minutes);
/* {"running":bool,"song":n,"stem":n,"stems":n,"songs":n,"error":"","done":bool} */
PVB_EXPORT char* pvb_gen_stems_status(void);

/* Converte WAVs e MP3 para WAV a 48 kHz (spec 0004, R18 e R33) em até 4 linhas próprias. jobs: linhas
 * "origem\tdestino" separadas por '\n'. Acompanhar com pvb_convert_status. */
PVB_EXPORT char* pvb_convert_start(const char* jobs);
/* {"running":bool,"total":n,"finished":n,"errors":["motivo",...]} */
PVB_EXPORT char* pvb_convert_status(void);

#ifdef __cplusplus
}
#endif
