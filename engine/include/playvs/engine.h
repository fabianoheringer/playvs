/* playvs/engine.h - API do motor, versão 0 (prova de conceito).
 * Fonte da verdade: docs/specs/0002-prova-de-conceito-do-motor.md
 * Regras: todas as funções pv_* vêm de uma única linha do cliente, nunca do callback.
 * Enums dentro de structs são int32_t, para o layout ser o mesmo em MSVC, Clang e Dart FFI. */
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

#define PV_API_VERSION 0
#define PV_NOW (-1)

typedef struct pv_engine pv_engine;

typedef enum pv_result {
  PV_OK = 0,
  PV_ERR_INVALID_ARG = 1,
  PV_ERR_STATE = 2,       /* comando fora de hora (ex.: set_playlist tocando) */
  PV_ERR_DEVICE = 3,      /* aparelho não abriu ou sumiu */
  PV_ERR_FORMAT = 4,      /* WAV fora de 48 kHz ou taxa concedida diferente de 48 kHz */
  PV_ERR_IO = 5,          /* arquivo ausente, ilegível ou corrompido */
  PV_ERR_QUEUE_FULL = 6   /* fila de comandos ou lista de comandos futuros cheia */
} pv_result;

enum { PV_BUS_CLICK = 0, PV_BUS_BAND = 1, PV_BUS_COUNT = 2 };

enum {
  PV_DEVICE_NULL = 0,          /* renderização offline, testes */
  PV_DEVICE_ASIO = 1,          /* Windows, padrão */
  PV_DEVICE_WASAPI_EXCLUSIVE = 2, /* Windows, só para comparar */
  PV_DEVICE_IOS = 3            /* AVAudioSession */
};

enum { PV_TRANSPORT_STOPPED = 0, PV_TRANSPORT_PREPARING = 1, PV_TRANSPORT_PLAYING = 2 };

typedef struct pv_config {
  uint32_t struct_size;     /* sizeof(pv_config) */
  uint32_t sample_rate;     /* 48000 */
  uint32_t buffer_frames;   /* pedido: 128 ou 256 */
  uint32_t read_ahead_ms;   /* 2000 */
  int32_t device_type;      /* PV_DEVICE_* */
  int32_t loopback_input;   /* entrada do teste de retorno; -1 desliga */
  const char* device_name;  /* NULL = padrão do tipo; o motor copia */
  const char* log_path;     /* arquivo JSON Lines; o motor copia */
} pv_config;

typedef struct pv_output_profile {
  uint32_t struct_size;
  char name[32];                         /* "umc202hd-split", "ipad-fone-split" */
  int32_t channel_for_bus[PV_BUS_COUNT]; /* canal físico, 0 = primeiro */
  float gain_db_for_bus[PV_BUS_COUNT];
} pv_output_profile;

/* Instantâneo consistente (seqlock no motor): nunca sai com campos de momentos diferentes. */
typedef struct pv_stats {
  uint32_t struct_size;
  uint32_t sample_rate;                 /* concedida pelo sistema */
  uint32_t buffer_frames;               /* concedido pelo sistema */
  int32_t output_channels;              /* concedidos pelo sistema */
  int32_t input_channels;
  int32_t output_latency_frames;        /* informada pelo driver */
  int32_t input_latency_frames;         /* informada pelo driver */
  int32_t roundtrip_frames_measured;    /* pelo cabo de retorno; -1 = não medido */
  int32_t transport;                    /* PV_TRANSPORT_* */
  int32_t song_index;
  int64_t clock_sample;                 /* amostras renderizadas; parado com o aparelho fechado */
  int64_t song_position_sample;
  uint64_t callbacks;
  uint64_t late_callbacks;              /* processamento maior que o período do buffer */
  uint64_t missed_callbacks;            /* buffers faltando contra o relógio monotônico */
  uint64_t disk_underruns;
  uint64_t loopback_glitches;
  uint64_t loopback_verifier_overruns;  /* atraso do verificador; não é falha de áudio */
  int64_t driver_xruns;                 /* -1 = o driver não informa */
  uint64_t clipped_samples[PV_BUS_COUNT];
  uint64_t late_commands;               /* at_sample já passado */
  uint64_t dropped_events;
  float cpu_mean_10s, cpu_p99_10s, cpu_peak_10s; /* fração do período, última janela de 10 s */
  float cpu_peak_total;                 /* desde open_device */
  uint64_t private_bytes;               /* Windows: bytes privados; iOS: phys_footprint */
} pv_stats;

#define PV_MAX_STEMS 64 /* stems por música */

/* Medidores de nível (spec 0004, R34), lineares (1 = 0 dBFS). Pico com queda de 20 dB/s e RMS
 * com constante de tempo de 300 ms, calculados no callback a cada bloco. Stem: depois do fader e
 * da soma estéreo para mono, ou seja, o que ele entrega ao bus. Bus: depois do ganho do perfil e
 * antes de limitar a ±1 (pico acima de 1 = corte). Parado, tudo cai até zero.
 * Os índices dos stems seguem a ordem do manifesto da música song_index. */
typedef struct pv_levels {
  uint32_t struct_size;
  int32_t song_index;  /* -1 = nenhuma */
  uint32_t stem_count;
  uint32_t reserved;
  float stem_peak[PV_MAX_STEMS];
  float stem_rms[PV_MAX_STEMS];
  float bus_peak[PV_BUS_COUNT];
  float bus_rms[PV_BUS_COUNT];
} pv_levels;

enum {
  PV_EV_DEVICE_OPENED = 0, PV_EV_DEVICE_LOST, PV_EV_DEVICE_REOPENED,
  PV_EV_ROUTE_LOST, PV_EV_ROUTE_RESTORED,
  PV_EV_INTERRUPTION_BEGAN, PV_EV_INTERRUPTION_ENDED, PV_EV_MEDIA_SERVICES_RESET,
  PV_EV_SONG_STARTED, PV_EV_SONG_ENDED,
  PV_EV_LATE_CALLBACK, PV_EV_MISSED_CALLBACK, PV_EV_DISK_UNDERRUN,
  PV_EV_LOOPBACK_GLITCH, PV_EV_DRIVER_XRUN, PV_EV_LATE_COMMAND,
  PV_EV_BUFFER_SIZE_CHANGED, PV_EV_SAMPLE_RATE_CHANGED, PV_EV_ERROR,
  PV_EV_JUMP,        /* pulo feito: clock_sample = amostra do pulo, value = quadro de destino */
  PV_EV_JUMP_MISSED  /* pulo programado não feito: o buffer reserva não ficou pronto a tempo */
};

typedef struct pv_event {
  uint32_t struct_size;
  int32_t type;           /* PV_EV_* */
  int64_t clock_sample;
  int64_t wall_time_us;   /* UTC, posto pela linha de controle, nunca pelo callback */
  int64_t value;
  char detail[128];       /* ex.: id do stem, nome do arquivo */
} pv_event;

uint32_t pv_api_version(void); /* devolve PV_API_VERSION da biblioteca compilada */

pv_result pv_engine_create(const pv_config* config, pv_engine** out_engine);
void pv_engine_destroy(pv_engine* engine);
pv_result pv_engine_open_device(pv_engine* engine);
pv_result pv_engine_close_device(pv_engine* engine);
pv_result pv_engine_set_playlist(pv_engine* engine, const char* const* manifest_paths,
                                 uint32_t count, int32_t repeat);
/* Igual a set_playlist, mas a primeira música começa em start_sample (quadro da música, 48 kHz),
 * já com os buffers cheios a partir dali; as outras começam do zero. Só com o transporte parado.
 * start_sample negativo ou >= duração da primeira música: PV_ERR_INVALID_ARG. Usado pela
 * Montagem para tocar a partir de qualquer ponto (spec 0004, R20). */
pv_result pv_engine_set_playlist_at(pv_engine* engine, const char* const* manifest_paths,
                                    uint32_t count, int32_t repeat, int64_t start_sample);

pv_result pv_engine_set_output_profile(pv_engine* engine, const pv_output_profile* profile);
pv_result pv_engine_play(pv_engine* engine, int64_t at_sample);
pv_result pv_engine_stop(pv_engine* engine, int64_t at_sample);
pv_result pv_engine_next_song(pv_engine* engine, int64_t at_sample);
/* Rampa linear de 64 amostras que começa exatamente em at_sample. stem_id = "id" do manifesto. */
pv_result pv_engine_set_stem_gain(pv_engine* engine, const char* stem_id,
                                  float gain_db, int64_t at_sample);

/* Pulo programado dentro da música atual (loop, troca de seção). Quando a posição da música chegar
 * a from_frame, o som continua em to_frame, na amostra exata e sem corte, porque o disco já
 * deixou o áudio de to_frame pronto num buffer reserva. Com repeat != 0 o pulo se repete a cada
 * volta, até pv_engine_clear_jump. Só um pulo vale por vez: um novo troca o anterior. O comando
 * vale a partir de at_sample; from_frame precisa estar uns 100 ms à frente da posição, senão o
 * pulo perde a vez (PV_EV_JUMP_MISSED). Frames em 48 kHz da música; to_frame < duração e
 * from_frame > to_frame - ou qualquer um, desde que dentro da música. */
pv_result pv_engine_set_jump(pv_engine* engine, int64_t from_frame, int64_t to_frame, int32_t repeat,
                             int64_t at_sample);
/* Cancela o pulo programado (e a repetição). O que já está tocando continua normalmente. */
pv_result pv_engine_clear_jump(pv_engine* engine, int64_t at_sample);

/* Pausa com fade: o som de saída cai a zero em duration_frames a partir de at_sample e o
 * transporte para ao fim, guardando a posição (play continua dali, com uma subida rápida de
 * 150 ms). Rampa linear de ganho na soma final, igual em qualquer tamanho de bloco. */
pv_result pv_engine_fade_stop(pv_engine* engine, uint32_t duration_frames, int64_t at_sample);

/* Camadas de pad (spec 0018): até PV_MAX_PAD_LAYERS loops independentes da playlist, somados ao bus
 * do click (fora do mudo da banda e da pausa com fade). Tocam com a música parada, tocando ou
 * trocando de música. Cada camada é um WAV 48 kHz (mono, ou estéreo mixado em mono) de 0,1 a 120 s,
 * que o motor carrega inteiro na RAM aqui, na linha do cliente, e repete em loop sem emenda (o
 * arquivo já vem costurado). Os comandos de pad valem no começo do próximo bloco (não têm carimbo). */
#define PV_MAX_PAD_LAYERS 4
/* Carrega (ou troca) o loop da camada. Camada ligada: crossfade de fade_frames para o novo, que
 * entra na mesma posição relativa. Desligada: só deixa pronto. PV_ERR_IO / PV_ERR_FORMAT no arquivo. */
pv_result pv_engine_pad_load(pv_engine* engine, int32_t layer, const char* utf8_wav_path, uint32_t fade_frames);
/* Liga (on != 0) ou desliga a camada com fade linear de fade_frames (0 = na hora). Sem loop
 * carregado: PV_ERR_STATE. */
pv_result pv_engine_pad_set(pv_engine* engine, int32_t layer, int32_t on, uint32_t fade_frames);
/* Ganho da camada em dB, com rampa de 64 amostras. */
pv_result pv_engine_pad_set_gain(pv_engine* engine, int32_t layer, float gain_db);

pv_result pv_engine_get_stats(const pv_engine* engine, pv_stats* out_stats);
/* Instantâneo consistente dos medidores (seqlock), como get_stats. */
pv_result pv_engine_get_levels(const pv_engine* engine, pv_levels* out_levels);
int32_t pv_engine_poll_event(pv_engine* engine, pv_event* out_event); /* 1 = leu, 0 = vazia */

/* Só com PV_DEVICE_NULL: renderiza em blocos de buffer_frames, com o disco síncrono,
 * para a saída ser igual com qualquer tamanho de bloco. */
pv_result pv_engine_render_offline(pv_engine* engine, float* const* out_channels,
                                   uint32_t num_channels, uint32_t num_frames);
const char* pv_result_name(pv_result result);

#ifdef __cplusplus
}
#endif
