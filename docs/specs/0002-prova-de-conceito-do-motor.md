# Spec: prova de conceito do motor de áudio

> Cópia em Markdown do Claude Doc "Spec: prova de conceito do motor de áudio", tirada em 11/12/2026. Daqui em diante, mudanças entram por pull request neste arquivo.

## Objetivo

A prova de conceito mostra que o motor C++ toca 24 stems por 4 h sem nenhuma falha no Windows com a Behringer UMC202HD pelo ASIO, e por 1 h no iPad com a mesma interface e com a saída de fone do próprio iPad. Se passar, o Portão 1 abre e a fase 2 começa; se não passar, a arquitetura é revista antes de qualquer tela.

O resultado é um relatório com números medidos no seu hardware: falhas, latência, CPU do callback e memória. Esses números viram a linha de base de todas as fases seguintes.

- **Arquivo no repositório:** `docs/specs/0002-prova-de-conceito-do-motor.md`
- **Status:** Aprovada em 12/12/2026, depois de duas revisões em sessões separadas e dos ajustes que elas pediram
- **Fase:** 1, prova de conceito do motor
- **Relacionadas:** Arquitetura técnica do app de playback de multitracks; Planejamento de desenvolvimento do app de playback; spec 0001 (padrões do repositório); ADR-001 (stack); ADR-002 (repositório); ADR-003 (como o app do iPad é compilado)

## Escopo e fora do escopo

A prova de conceito testa só o caminho que não pode falhar no show: ler os stems do disco, mixar, rotear e entregar à interface sem pausa. Tudo o que é conforto de uso fica para depois.

**Entra:**

- Motor C++20 sem telas, com a camada de dispositivo em JUCE (só os módulos de áudio).
- Programa de linha de comando `playvs-poc` no Windows, com ASIO como padrão e WASAPI exclusivo como comparação.
- App de teste no iPad com uma única tela de diagnóstico (tocar, parar, perfil de saída, contadores). Não é tela de produto.
- Leitura dos stems do disco com leitura antecipada, nunca o arquivo inteiro na memória.
- Lista de músicas em repetição com corte seco entre elas, carregando a próxima antes do fim da atual.
- Estéreo dividido em dois perfis: UMC202HD (click e guia na saída 1, banda em mono na saída 2) e saída de fone do iPad (click e guia de um lado, banda do outro).
- Medição de falhas, latência, CPU do callback e memória, com log e relatório.
- Teste de retorno: um cabo da saída 1 para a entrada 1 da UMC202HD confirma, de fora do motor, que nenhuma amostra se perdeu.
- Reação à desconexão da interface e à troca de rota do iPad: pausar, registrar e não travar.
- Gerador de 24 stems sintéticos de teste, para o teste ser repetível sem material com direitos autorais.

**Fica fora (vai para a fase indicada):**

- Pacote `.playvs`, FLAC, cache WAV e o `song.json` completo (fase 2). A prova de conceito usa uma pasta de WAVs com um manifesto mínimo.
- Mixer completo com pan, solo e limitador, seções, loop e contagem (fase 2).
- Reconexão automática em até 2 s com o mesmo roteamento (fase 2). Aqui só se mede quanto tempo a reabertura leva.
- Roteamento para 4 saídas ou mais (fase 2, com outra interface).
- Teste de 4 h na bateria do iPad e o roteiro de palco com pouca energia (fase 2). Aqui só a medida de 30 min de A17.
- Ponte FFI definitiva e telas de produto (fase 3).
- Transições, pads, MIDI, tom e andamento (fase 4).
- Mac e Android (depois da v1).

## Hardware e plataformas

Os testes rodam em três configurações, todas a 48 kHz e 24 bits, sem conversão de taxa durante a execução. O modelo exato do notebook e do iPad entra no relatório.

| Configuração | Saída | Driver ou API | Duração exigida |
| --- | --- | --- | --- |
| A. Notebook Windows + UMC202HD | Saída 1: click e guia em mono. Saída 2: banda em mono | ASIO da Behringer (padrão); WASAPI exclusivo só para comparar | 4 h sem falha |
| B. iPad + UMC202HD por USB | Igual à configuração A | Core Audio pelo AVAudioSession | 1 h sem falha |
| C. iPad sozinho | Fone do iPad: click e guia na esquerda, banda na direita | Core Audio pelo AVAudioSession | 1 h sem falha |

- **UMC202HD:** 2 saídas de linha, saída de fone, USB 2.0 tipo B, alimentada pela USB (até 2,5 W). A Behringer não diz se o fone repete as saídas 1 e 2; o teste confere. A Behringer também não fala de iPad, então reconhecer a interface no iPad é o primeiro teste da configuração B, com um adaptador ou hub que carrega se a interface não ligar.
- **Cabo de retorno:** um cabo P10 estéreo (TRS) da saída 1 para a entrada 1 da própria UMC202HD, com o botão INST desligado, o ganho da entrada baixo e o botão MIX todo para o lado do playback. Serve para medir a latência e para o teste de retorno.
- **Sistema no Windows:** notebook na tomada, plano de alto desempenho, suspensão desativada, suspensão seletiva de USB desligada, atualizações pausadas e notificações desligadas. O LatencyMon roda antes do teste longo como linha de base. A JUCE 9 já traz os cabeçalhos do ASIO, então não é preciso baixar o SDK da Steinberg para compilar.
- **Sistema no iPad:** sessão de áudio na categoria de tocar e gravar, no modo de medição (sem processamento de voz), sem Bluetooth nem AirPlay; permissão de microfone pedida pelo app, porque sem ela a entrada da UMC202HD vem em silêncio; modo avião e não perturbe, tela sem bloqueio automático e áudio em segundo plano ligado.

### Como o app do iPad é compilado (ADR-003)

O Xcode Cloud só cria o primeiro fluxo de build a partir do Xcode num Mac; depois disso, tudo se edita pelo App Store Connect na web. Por isso a rota do iPad depende de você ter um Mac por uma tarde:

1. **Com um Mac uma vez (recomendado, segue o plano):** o app de teste do iPad é um app Flutter mínimo, que o Flutter gera em qualquer sistema, inclusive o projeto do Xcode. O motor entra como pacote FFI que só chama a API em C acima; a ponte definitiva continua na fase 3. O Xcode Cloud compila e entrega pelo TestFlight.
2. **Sem Mac nenhum:** o app de teste é um app JUCE gerado pelo CMake num executor macOS do GitHub Actions, assinado e enviado ao TestFlight com uma chave da API do App Store Connect.

O planejamento dizia que o iPad não precisava de Mac; isso vale só para a rota 2, e o ADR-003 corrige o plano.

A configuração A não depende dessa decisão e começa primeiro.

## Requisitos

Todo requisito tem uma meta medível e um critério de aceite na seção Critérios de aceite. Obrigatório trava o Portão 1; desejável gera dado para a fase 2.

| ID | Requisito | Meta | Peso |
| --- | --- | --- | --- |
| R1 | Tocar 24 stems WAV PCM de 48 kHz, mono ou estéreo, de até 8 min, lidos do disco com leitura antecipada | 2 s de áudio adiantado por stem; nunca o arquivo inteiro na memória e sem leitura mapeada em memória | Obrigatório |
| R2 | Lista de 3 músicas em repetição, com corte seco | Próxima música pronta 10 s antes do fim da atual; a primeira amostra dela sai logo depois da última da anterior | Obrigatório |
| R3 | Estéreo dividido por perfil de saída | Papéis click e guia no bus de click; os demais no bus da banda; stem estéreo somado em mono como (E+D)/2; cada bus ligado a um canal físico pelo perfil | Obrigatório |
| R4 | Zero falhas de áudio | Zero em cinco contadores: callback atrasado, buffer perdido, buffer de disco vazio, falha no teste de retorno e falha informada pelo driver; e zero amostras cortadas | Obrigatório |
| R5 | Latência medida com buffer de 256 amostras (5,3 ms) | Ida e volta medida pelo cabo por correlação de um chirp, variando no máximo 1 amostra entre 10 medidas e entre reaberturas do aparelho | Obrigatório |
| R6 | CPU do callback sob controle | Percentil 99,9 do teste inteiro abaixo de 50% do tempo do buffer com 24 stems e 256 amostras; média, percentil 99 e pico registrados. O pico fica só no relatório, porque num teste longo ele mede mais as pausas do sistema do que o motor; um callback que passa do período já conta como callback atrasado em R4 | Obrigatório |
| R7 | Memória plana | Bytes privados (Windows) ou phys\_footprint (iPad) crescem no máximo 16 MB, comparando o mesmo ponto de cada volta da lista do minuto 10 ao fim | Obrigatório |
| R8 | Regras de tempo real | Nenhuma alocação, trava, leitura de disco, log ou chamada bloqueante no callback, conferido pelo RealtimeSanitizer e na revisão; FTZ e DAZ ligados no callback | Obrigatório |
| R9 | Comandos com carimbo em amostras | Comando começa na amostra exata pedida, por fila sem travas; troca de ganho em rampa linear de 64 amostras a partir dessa amostra | Obrigatório |
| R10 | Áudio determinístico | Na mesma plataforma, saída idêntica com blocos de 64, 128 e 256 amostras; entre plataformas, diferença máxima de 0,00001 contra uma referência de modelo independente; posições de click e cortes exatas | Obrigatório |
| R11 | Desconexão da interface | Detectada em até 1 s; transporte para guardando a posição; evento no log; nada sai no alto-falante do iPad; sem travar nem fechar, em 10 de 10 tentativas | Obrigatório |
| R12 | Reabertura depois de reconectar | Motor reabre o mesmo aparelho e mede o tempo até o primeiro callback com som | Desejável |
| R13 | Rotas e interrupções do iPad | Perda de rota pausa e o som no alto-falante dura no máximo 50 ms (meta 0); chamada ou alarme pausa e registra; volta só por comando; taxa diferente de 48 kHz recusa tocar e avisa; reinício dos serviços de mídia reabre a sessão | Obrigatório |
| R14 | Troca do tamanho do buffer com música tocando | Sem travar; som volta em até 1 s | Desejável |
| R15 | Log e relatório | Log em JSON Lines com eventos e estatísticas a cada 10 s, gravado fora do callback; relatório final em JSON e Markdown | Obrigatório |
| R16 | Sem internet | Motor e app de teste não usam rede | Obrigatório |
| R17 | Buffer de 128 amostras (2,7 ms) | 1 h sem falha na configuração A | Desejável |

## Design

Só o callback de áudio é tempo real. Tudo o que pode demorar (disco, log, análise, abrir e fechar o aparelho) acontece fora dele e conversa com ele por filas e buffers sem travas. Na prova de conceito rodam cinco linhas de execução: o callback de áudio (prioridade do driver), o disco (prioridade alta), o controle do motor (log, estatísticas, eventos e vigia do aparelho), as mensagens da JUCE (onde acontecem todas as chamadas de dispositivo da JUCE, inclusive o pedido de reinício do ASIO) e o verificador do teste de retorno. A arquitetura conta três porque fala do produto: a de mensagens é da própria JUCE, e o verificador só existe na prova de conceito e nos testes.

```text
 Linha do cliente (CLI ou app) ──comandos──▶ [fila SPSC 256] ──▶ Callback de áudio (tempo real)
            ▲                                                     │  lê buffers circulares dos stems
            │ poll_event / get_stats                              │  mixa: bus click, bus banda
            │                                                     │  rota por perfil ──▶ driver ──▶ saídas 1 e 2
 Controle do motor ◀── [fila de eventos interna] ◀────────────────┤
   log JSON Lines a cada 10 s, UTC, vigia do aparelho             │ copia a entrada 1
                                                                  ▼
 Disco (a cada 10 ms) ──completa──▶ buffers de 2 s       Verificador do teste de retorno (só PoC/testes)
 Mensagens da JUCE: abrir, fechar, reiniciar o aparelho
```

O núcleo do motor não inclui a JUCE: ele fala com uma interface de dispositivo própria, com duas implementações. A JUCE serve ASIO, WASAPI e iOS; o dispositivo nulo renderiza offline nos testes. A camada JUCE registra o callback direto no `AudioIODevice`, sem passar pelo `AudioDeviceManager`, que segura uma trava em volta de cada callback. Avisos de rota e de interrupção do iPad chegam fora do callback e mudam uma flag atômica de mudo que o callback lê no começo de cada buffer.

- **Memória:** tudo é alocado em `set_playlist` e preenchido com zeros na hora, para nenhuma página ser tocada pela primeira vez dentro do callback: buffers circulares de 2 s por stem para a música atual e a próxima, fila de comandos (256), lista de comandos futuros (256) e filas de eventos (1.024). Evento que não cabe é descartado e contado. `set_playlist` monta a lista nova inteira na linha do cliente (manifestos lidos, leitores de WAV abertos, buffers alocados e zerados) e a publica por um ponteiro atômico. O callback passa para ela no começo do próximo buffer e a linha de disco na próxima vez que acorda; cada uma confirma que largou a antiga gravando o número da geração nova num contador atômico próprio. A lista antiga só é liberada fora do callback, no próximo `set_playlist` ou no `pv_engine_destroy`, depois das duas confirmações; o callback nunca libera memória nem espera pela troca. O tom piloto e o chirp também são gerados aqui, fora do callback. Os buffers de saída e de entrada são reservados na abertura do aparelho para o maior tamanho que o driver informa; se o ASIO reiniciar com um buffer maior que o reservado, a realocação acontece na reabertura, com o aparelho parado.
- **Disco:** a linha de disco acorda a cada 10 ms por conta própria, sem sinal vindo do callback, e completa os buffers que estão abaixo de 75%, com a música atual antes da próxima. Converte inteiro para float. A próxima música começa a carregar 10 s antes do fim da atual. No dispositivo nulo, o preenchimento roda junto, antes de cada bloco, para a renderização offline não depender do tempo.
- **Mixagem:** stem estéreo vira mono como (E+D)/2, com o ganho calculado em double fora do callback e a soma sempre na mesma ordem. Troca de ganho é uma rampa linear de 64 amostras que começa na amostra pedida. Antes de ir ao driver, cada amostra é limitada a ±1 e o corte é contado por bus. FTZ e DAZ são ligados no começo de cada callback (no ARM existe só o bit FZ, que cobre os dois casos) e também no `pv_engine_render_offline`, para a renderização offline valer como referência.
- **Medição:** o callback grava contadores em variáveis atômicas, o tempo de cada chamada num histograma pré-alocado e os eventos numa fila interna. A linha de controle repassa os eventos da fila interna para a fila que o cliente lê com `poll_event` a cada 10 ms, com o horário UTC calculado a partir do `clock_sample` do evento, para DEVICE\_LOST e ROUTE\_LOST chegarem ao cliente bem antes de 1 s. Só o log e as estatísticas ficam a cada 10 s; o log leva também o histograma acumulado do tempo do callback, para o relatório calcular o percentil 99,9 do teste inteiro. As estatísticas saem como um instantâneo consistente (seqlock), nunca misturando momentos.
- **Buffer perdido:** a linha de controle compara as amostras entregues com o tempo do relógio monotônico, com correção da deriva do relógio da interface, e conta falha quando falta um buffer ou mais. O intervalo maior que 1,5 período entre callbacks fica só como diagnóstico, porque drivers USB entregam callbacks em rajadas. No iPad, usa os saltos do contador de amostras do horário do callback.
- **Teste de retorno:** o callback copia a entrada 1 para um buffer de 1 s; o verificador compara a entrada, amostra por amostra, com o tom que saiu atrasado pela latência medida, e conta falha quando o resíduo passa do limiar. Um tom puro esconde quedas de quase um período inteiro (48, 96 ou 241 amostras a 997 Hz mudam a fase em menos de 0,2 amostra), então essas quedas entram de propósito no A16; se o tom puro não as pegar, o piloto ganha uma sequência pseudoaleatória de período maior que 1 s somada ao tom. Atraso do próprio verificador em ler o buffer conta à parte e não é falha de áudio.
- **Desconexão:** o aparelho é fechado numa linha descartável com limite de 2 s, porque um driver ASIO pode travar ao fechar. No Windows, a volta da interface é percebida pelo aviso de aparelhos do sistema, sem carregar o driver ASIO a cada tentativa.

## API do motor

O motor expõe uma API em C, a mesma que o programa de linha de comando, o app de teste do iPad e, mais tarde, a ponte FFI do Flutter vão chamar. Esta é a versão 0, só para a prova de conceito; a spec da API da fase 2 pode mudar tudo, sem compromisso de compatibilidade.

### Regras de uso

- **Quem chama:** todas as funções `pv_*` vêm de uma única linha do cliente (o programa de linha de comando ou o app), nunca de dentro do callback. Ações do próprio motor, como parar ao perder o aparelho, usam uma fila interna separada, então a fila de comandos tem um produtor só.
- **Relógio:** `clock_sample` conta as amostras renderizadas desde a criação do motor. Fica parado com o aparelho fechado e continua de onde estava depois de reabrir. `PV_NOW` aplica no início do próximo buffer.
- **Comandos** (`play`, `stop`, `next_song`, `set_stem_gain`, `set_output_profile`): entram numa fila sem travas e voltam na hora. Comandos para o futuro esperam numa lista ordenada de 256, que pertence ao callback. O cliente sabe na hora se ela está cheia por um contador atômico de comandos pendentes, que ele soma ao enfileirar e o callback subtrai ao aplicar. Fila ou lista cheia devolve `PV_ERR_QUEUE_FULL`. Comando do motor (fila interna) e do cliente na mesma amostra: o do motor vale primeiro. Um `at_sample` que já passou aplica no próximo buffer e gera LATE\_COMMAND.
- **Transporte:** `play` entra no estado preparando até os buffers da posição guardada encherem e então gera SONG\_STARTED com o `clock_sample` real. `next_song` antes de a próxima estar carregada espera e corta no primeiro buffer pronto. `set_playlist` com música tocando ou preparando devolve `PV_ERR_STATE`.
- **Ganho por stem:** `set_stem_gain` vale só para a música atual. O cliente traduz o `stem_id` para o índice do stem antes de enfileirar, então o callback nunca procura texto; um id que não existe na música atual devolve `PV_ERR_INVALID_ARG`. Cada música começa com o `gainDb` do seu manifesto, e um comando cujo `at_sample` cai depois do fim da música é descartado com LATE\_COMMAND.
- **Textos:** o motor copia as strings de `pv_config` e do perfil, e quem chamou pode liberá-las logo depois.
- **Estruturas:** toda estrutura começa com `struct_size` e usa `int32_t` no lugar de enum, para o layout ser o mesmo no MSVC, no Clang e no FFI do Dart; o teste confere tamanhos e posições com `static_assert`.
- **Manifesto:** cada música da prova de conceito é uma pasta com WAVs e um `poc-manifest.json`. Os nomes dos campos são os do `song.json` da arquitetura, para a fase 2 aproveitar. O `"format": 0` marca um manifesto descartável: não é o `.playvs` e não tem compromisso de compatibilidade.

```c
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

enum {
  PV_EV_DEVICE_OPENED = 0, PV_EV_DEVICE_LOST, PV_EV_DEVICE_REOPENED,
  PV_EV_ROUTE_LOST, PV_EV_ROUTE_RESTORED,
  PV_EV_INTERRUPTION_BEGAN, PV_EV_INTERRUPTION_ENDED, PV_EV_MEDIA_SERVICES_RESET,
  PV_EV_SONG_STARTED, PV_EV_SONG_ENDED,
  PV_EV_LATE_CALLBACK, PV_EV_MISSED_CALLBACK, PV_EV_DISK_UNDERRUN,
  PV_EV_LOOPBACK_GLITCH, PV_EV_DRIVER_XRUN, PV_EV_LATE_COMMAND,
  PV_EV_BUFFER_SIZE_CHANGED, PV_EV_SAMPLE_RATE_CHANGED, PV_EV_ERROR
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

pv_result pv_engine_set_output_profile(pv_engine* engine, const pv_output_profile* profile);
pv_result pv_engine_play(pv_engine* engine, int64_t at_sample);
pv_result pv_engine_stop(pv_engine* engine, int64_t at_sample);
pv_result pv_engine_next_song(pv_engine* engine, int64_t at_sample);
/* Rampa linear de 64 amostras que começa exatamente em at_sample. stem_id = "id" do manifesto. */
pv_result pv_engine_set_stem_gain(pv_engine* engine, const char* stem_id,
                                  float gain_db, int64_t at_sample);

pv_result pv_engine_get_stats(const pv_engine* engine, pv_stats* out_stats);
int32_t pv_engine_poll_event(pv_engine* engine, pv_event* out_event); /* 1 = leu, 0 = vazia */

/* Só com PV_DEVICE_NULL: renderiza em blocos de buffer_frames, com o disco síncrono,
 * para a saída ser igual com qualquer tamanho de bloco. */
pv_result pv_engine_render_offline(pv_engine* engine, float* const* out_channels,
                                   uint32_t num_channels, uint32_t num_frames);
const char* pv_result_name(pv_result result);

#ifdef __cplusplus
}
#endif
```

### Manifesto de uma música

```json
{
  "format": 0,
  "title": "Teste 1",
  "sampleRate": 48000,
  "stems": [
    { "id": "click", "file": "click.wav", "role": "click", "gainDb": 0 },
    { "id": "guia", "file": "guia.wav", "role": "guide", "gainDb": 0 },
    { "id": "bateria", "file": "bateria.wav", "role": "drums", "gainDb": -3 }
  ]
}
```

### Programa de linha de comando

```text
playvs-poc devices
playvs-poc gen-stems --out testes/stems --songs 3 --minutes 5
playvs-poc play --device-type asio --buffer 256 --profile umc202hd-split
               --loopback-input 0 --hours 4 --log logs/a-4h.jsonl testes/stems/*/poc-manifest.json
playvs-poc latency --device-type asio --buffer 256 --loopback-input 0
playvs-poc listen --device-type asio --input 0 --hours 1 --log logs/c-escuta.jsonl
playvs-poc report logs/a-4h.jsonl
```

`listen` só escuta: recebe na UMC202HD o tom piloto que sai do fone do iPad e confere, com tolerância à diferença entre os relógios dos dois aparelhos, que nada se perdeu (configuração C). Na configuração C, o tom piloto sai no lado esquerdo do fone do iPad (no lugar de click e guia) e o `listen` lê a entrada 1 da UMC202HD; o lado direito continua com a banda. No iPad, a tela de diagnóstico tem os mesmos comandos, inclusive gerar os stems no próprio aparelho.

## Erros e casos-limite

Nenhum erro faz o motor esperar dentro do callback: o callback entrega o que tem (ou silêncio) e o problema vira contador e evento.

| Situação | O que o motor faz |
| --- | --- |
| Cabo USB puxado (Windows) | O controle percebe que faltam buffers por mais de 500 ms, ou recebe o erro do driver; para o transporte guardando a posição, gera DEVICE\_LOST e fecha o aparelho numa linha descartável com limite de 2 s. Espera o aviso de aparelho conectado do sistema para tentar reabrir |
| Interface USB sai (iPad) | É troca de rota para o sistema: o aviso põe a saída em mudo na hora, para o transporte e gera ROUTE\_LOST. Volta só com novo tocar |
| Driver ASIO pede para reiniciar (troca de buffer no painel da Behringer) | Reabre na linha de mensagens da JUCE com o novo tamanho, gera BUFFER\_SIZE\_CHANGED e segue tocando |
| Aparelho abre com menos de 2 saídas, ou sem a entrada do teste de retorno | Recusa abrir com `PV_ERR_DEVICE` e diz quantos canais o sistema liberou |
| Disco atrasado e buffer de um stem vazio | Aquele stem sai em silêncio pelas amostras que faltam; DISK\_UNDERRUN com o id do stem; a música não para e o stem volta quando o disco alcança |
| WAV que não é 48 kHz | A lista é recusada antes de tocar, com `PV_ERR_FORMAT` e o nome do arquivo. O leitor aceita 16 e 24 bits inteiros e 32 bits float; o conjunto de teste é de 24 bits |
| WAV corrompido ou truncado | Cabeçalho ruim: recusa no carregamento com `PV_ERR_IO`. Erro no meio da leitura: silêncio no stem e evento ERROR, sem parar a música |
| Música com mais de 8 min | Toca normalmente; o teste com uma música de 9 min confere que nada muda |
| Stems com durações diferentes | A música dura o stem mais longo; os outros completam com silêncio |
| Soma acima de 0 dBFS | Limita a ±1 antes do driver e conta as amostras cortadas por bus; não há limitador na prova de conceito |
| Taxa concedida diferente de 48 kHz, na abertura ou depois de uma troca de rota | Não toca; `PV_ERR_FORMAT`, SAMPLE\_RATE\_CHANGED e ERROR |
| Callback do iPad com número de amostras diferente do pedido | Processa o que veio, sem alocar; o tamanho máximo é reservado na abertura |
| Fila de comandos ou lista de comandos futuros cheia | `PV_ERR_QUEUE_FULL` na hora; quem chamou tenta de novo |
| iPad: fone ou adaptador sai | Mudo na hora pelo aviso de troca de rota, ROUTE\_LOST e pausa; volta só com novo tocar |
| iPad: rota nova aparece (Bluetooth, AirPlay) | A sessão não permite Bluetooth nem AirPlay; o evento fica no log e o som continua na rota atual |
| iPad: chamada, alarme ou Siri | INTERRUPTION\_BEGAN e pausa; INTERRUPTION\_ENDED registrado; volta só com novo tocar |
| iPad: outro app de áudio toma a sessão | Tratado como interrupção |
| iPad: serviços de mídia reiniciam | MEDIA\_SERVICES\_RESET; o motor recria a sessão e o aparelho e fica parado esperando tocar |
| iPad: sem permissão de microfone | A entrada da UMC202HD vem em silêncio, então o teste de retorno é recusado com ERROR antes de começar, sem contar falhas falsas |
| iPad: tela bloqueada, notificação ou app em segundo plano | Continua tocando, pelo modo de áudio em segundo plano |
| Aparelho com pouca energia (notebook na bateria, iPad no modo de pouca energia) | Continua tocando; o relatório marca o estado de energia, e A17 mede a diferença |
| Falha ao gravar o log (disco cheio, pasta sem permissão) | O som não muda: a linha de controle conta as linhas perdidas, gera ERROR uma vez e tenta de novo a cada 10 s; o relatório mostra o trecho sem log |

## Critérios de aceite

Cada critério vira teste automático ou item do roteiro de hardware. O conjunto padrão é o de 3 músicas sintéticas de 5 min com 24 stems (12 mono e 12 estéreo), com níveis que deixam o bus da banda no máximo em -3 dBFS. Ele soma cerca de 4,7 GB, então é gerado no próprio aparelho pelo `gen-stems` (no iPad, pela tela de diagnóstico) e nunca vai para o repositório nem para o TestFlight.

1. **A1 (R1, R2, R4, R6, R7), configuração A:** com buffer de 256 amostras e teste de retorno ligado, 4 h em repetição terminam com os cinco contadores de falha e as amostras cortadas em zero, percentil 99,9 da CPU abaixo de 50% e memória crescendo no máximo 16 MB depois do minuto 10.
2. **A2 (R1, R2, R4, R6, R7), configuração B:** o mesmo, por 1 h.
3. **A3 (R4, R6, R7), configuração C:** o mesmo, por 1 h. O fone do iPad vai para as entradas da UMC202HD no notebook, e o `playvs-poc listen` confere de fora que nada se perdeu.
4. **A4 (R5):** o comando de latência mede a ida e volta 10 vezes com 256 e com 128 amostras, e de novo depois de fechar e reabrir o aparelho, variando no máximo 1 amostra; o relatório mostra o valor medido ao lado do informado pelo driver.
5. **A5 (R17, desejável):** 1 h na configuração A com 128 amostras e zero falhas. Se passar, 128 vira o padrão do Windows.
6. **A6 (R1, R2):** no teste determinístico, a primeira amostra da música 2 sai na amostra seguinte à última da música 1, sem buraco e sem sobreposição. No mesmo teste, um contador interno, lido pelo teste sem mudar a API em C, registra a amostra em que os buffers de todos os stems da próxima música ficam cheios, e ela vem pelo menos 10 s antes do fim da atual. Com uma música de 9 min e outra de 1 min, a memória reservada por stem é a mesma (2 s de áudio), e o leitor lê o arquivo aos pedaços por leitura comum, sem mapear em memória (conferido pelo tamanho reservado e na revisão do leitor).
7. **A7 (R9, R10):** a renderização offline de 30 s do conjunto de teste é idêntica com blocos de 64, 128 e 256 amostras; bate com a referência de um modelo independente escrito em Python (diferença máxima de 0,00001); e um ganho pedido para a amostra N começa a rampa exatamente em N e chega ao valor final em N+64.
8. **A8 (R8):** os testes rodados com o RealtimeSanitizer acusam zero violações; o tempo do callback com 24 stems e 256 amostras é medido no CI no dispositivo nulo, com o percentil 99 abaixo de 50% do período do buffer; um teste lê o registro de ponto flutuante (MXCSR no x86, FPCR no ARM) dentro do callback do dispositivo nulo e confere FTZ e DAZ (no ARM, FZ) ligados; a revisão linha a linha do caminho do callback, inclusive o da JUCE no ASIO e no iOS, que o sanitizador não alcança, não acha chamada proibida.
9. **A9 (R11), configurações A e B:** em 10 de 10 vezes que o cabo USB é puxado, DEVICE\_LOST (Windows) ou ROUTE\_LOST (iPad) aparece em até 1 s, o programa continua respondendo, a posição fica guardada e, no iPad, nada sai no alto-falante.
10. **A10 (R12, desejável):** nas mesmas 10 vezes, o tempo do cabo recolocado (DEVICE\_REOPENED) até o primeiro callback com som fica registrado.
11. **A11 (R13), configuração C:** ao tirar o fone, o som no alto-falante dura no máximo 50 ms, medido gravando o iPad com outro aparelho (meta 0); ROUTE\_LOST é registrado; recolocar e tocar retoma da posição. Um alarme no meio da música gera INTERRUPTION\_BEGAN e pausa. Apertar os botões de volume muda o volume e não gera falha. Redefinir os serviços de mídia (Ajustes > Desenvolvedor, quando o iPad tiver o menu; senão, pela notificação simulada no app de teste) gera MEDIA\_SERVICES\_RESET, recria a sessão e deixa o motor parado esperando tocar.
12. **A12 (R14, desejável):** trocar o buffer no painel da Behringer 5 vezes com música tocando não trava o programa, e o tempo de BUFFER\_SIZE\_CHANGED até o primeiro callback com som fica abaixo de 1 s.
13. **A13 (R3):** com o tom de teste, o click sai só na saída 1 e a banda só na saída 2; no iPad, o click só na esquerda. O aparelho aparece com 2 saídas e 2 entradas. O que o fone da UMC202HD toca fica anotado.
14. **A14 (R15):** o relatório sai do log com todos os campos da seção Métricas.
15. **A15 (R16):** A1, A2 e A3 rodam com Wi-Fi e rede desligados.
16. **A16 (erros):** com falhas provocadas no teste automático, um disco parado por 3 s gera DISK\_UNDERRUN e a música continua e se recupera; um WAV truncado é recusado ou gera ERROR sem parar; a fila cheia devolve `PV_ERR_QUEUE_FULL`; e o detector do teste de retorno pega 10 de 10 quedas provocadas de 1 a 256 amostras, incluindo quedas de 48, 96 e 241 amostras, quase múltiplas do período do tom piloto; uma falha ao gravar o log não muda o áudio renderizado.
17. **A17 (desejável):** 30 min na configuração A com o notebook na bateria e 30 min na configuração C com o iPad no modo de pouca energia, com o número de falhas e a CPU anotados. Não trava o portão; vira dado para o roteiro de palco.
18. **A18 (R13), teste automático:** com o dispositivo nulo informando 44,1 kHz na abertura, e depois mudando para 44,1 kHz com o motor aberto, o motor não toca, devolve `PV_ERR_FORMAT` e gera SAMPLE\_RATE\_CHANGED e ERROR.

## Plano de teste

O que dá para testar sem hardware roda no CI a cada pull request; o hardware fica para o roteiro abaixo, feito por você.

| Camada | O que cobre | Critérios | Onde |
| --- | --- | --- | --- |
| Unitários | Registro de FTZ e DAZ no callback, taxa concedida diferente de 48 kHz, fila sem travas, leitor de WAV (16, 24 e 32 float, truncado, corrompido), soma em mono, rampa de ganho, roteador, histograma de CPU, tamanhos e posições das estruturas da API | Base de A7, A8, A16 e A18 | CI Windows e macOS |
| Determinístico | Renderização offline de 30 s no dispositivo nulo, com o disco síncrono, em blocos de 64, 128 e 256; comparação com a referência do modelo independente em Python; corte entre músicas, prontidão da próxima e memória por stem; comando na amostra exata. Compilado com `/fp:precise` no MSVC e `-ffp-contract=off` no Clang | A6, A7 | CI Windows e macOS |
| Falhas provocadas | Disco parado por 3 s, WAV truncado, fila cheia, quedas de 1 a 256 amostras no teste de retorno | A16 | CI Windows e macOS |
| Tempo real | Os mesmos testes com o RealtimeSanitizer (LLVM 20 no executor macOS 26) | A8 | CI macOS, tarefa própria |
| Estresse | Comandos aleatórios enquanto o motor renderiza, e `set_playlist` repetido com a linha de disco rodando, com o ThreadSanitizer | A8 | CI Ubuntu 24.04, tarefa própria |
| Hardware | Roteiro abaixo, com log e relatório de cada execução | A1 a A5, A9 a A15, A17 | Você |

A referência de A7 é um arquivo pequeno (30 s) gerado pelo modelo em Python, que não usa o código do motor. Assim o teste não compara o motor com ele mesmo, e o Git LFS não gasta a cota.

### Roteiro de testes em hardware

**Windows, configuração A**

- [ ] Instalar o driver ASIO da Behringer e anotar a versão; ligar a UMC202HD direto no notebook, sem hub.
- [ ] Preparar o Windows: plano de alto desempenho, suspensão e desligamento de tela desativados, suspensão seletiva de USB desligada, atualizações pausadas, notificações desligadas. O `playvs-poc` também impede a suspensão enquanto toca.
- [ ] Rodar o LatencyMon por 10 min sem o motor e guardar o resultado como linha de base do notebook.
- [ ] Rodar `playvs-poc devices` e conferir o driver ASIO com 2 saídas e 2 entradas.
- [ ] Tocar o tom de teste canal por canal e anotar o que o fone da UMC202HD toca (A13).
- [ ] Ligar o cabo de retorno da saída 1 na entrada 1 e medir a latência com 256 e 128 amostras (A4).
- [ ] Gerar os stems de teste com `playvs-poc gen-stems`.
- [ ] Rodar 15 min de aquecimento com 256 amostras; qualquer falha para o roteiro e vira registro.
- [ ] Rodar 4 h com 256 amostras e teste de retorno, sem usar o notebook (A1).
- [ ] Rodar 1 h com 128 amostras (A5).
- [ ] Puxar e recolocar o cabo USB 10 vezes com música tocando (A9, A10).
- [ ] Trocar o buffer no painel da Behringer 5 vezes com música tocando (A12).
- [ ] Rodar 30 min na bateria (A17).
- [ ] Rodar 1 h com WASAPI exclusivo e 256 amostras, só para comparar.

**iPad, configuração B**

- [ ] Instalar o app de teste pelo TestFlight e permitir o microfone quando ele pedir (sem isso a entrada da UMC202HD vem em silêncio).
- [ ] Ligar a UMC202HD direto; se não ligar, por adaptador ou hub com carregamento. Anotar o que funcionou.
- [ ] Conferir na tela de diagnóstico 2 saídas, 2 entradas e a taxa de 48 kHz.
- [ ] Gerar os stems de teste pela tela de diagnóstico.
- [ ] Medir a latência com o cabo de retorno (A4).
- [ ] Rodar 1 h com teste de retorno (A2).
- [ ] Puxar e recolocar o cabo 10 vezes, ouvindo se algo sai no alto-falante (A9, A10).

**iPad, configuração C**

- [ ] Ligar o fone do iPad (ou o adaptador USB-C para P2) nas entradas da UMC202HD no notebook, com `playvs-poc listen` rodando, e anotar a bateria.
- [ ] Rodar 1 h e anotar a bateria no fim (A3).
- [ ] Com outro aparelho gravando o alto-falante do iPad, tirar e recolocar o fone 10 vezes (A11).
- [ ] Apertar os botões de volume, bloquear a tela, receber uma notificação e disparar um alarme no meio da música (A11).
- [ ] Rodar 30 min no modo de pouca energia (A17).

**Fechamento**

- [ ] Gerar o relatório de cada log com `playvs-poc report` e montar o relatório da prova de conceito.
- [ ] Escrever a ata do Portão 1 com os números e a decisão de seguir, ajustar ou voltar.

## Métricas

O motor mede a si mesmo, mas a medida mais confiável é a de fora: o teste de retorno pega uma falha do driver ou da USB que nenhum contador interno vê.

| Métrica | Como medir |
| --- | --- |
| Callback atrasado | Relógio monotônico no começo e no fim do callback; duração maior que o período do buffer conta uma falha |
| Buffer perdido | Amostras entregues contra o tempo do relógio monotônico, com correção da deriva do relógio da interface; falta de um buffer ou mais conta falha. O intervalo maior que 1,5 período entre callbacks fica só como diagnóstico. No iPad, saltos no contador de amostras do horário do callback |
| Falha informada pelo driver | Contador de xruns da JUCE onde existe: no ASIO só quando o driver avisa sobrecarga; no iOS por buracos no horário do host; no WASAPI só sai com entrada aberta |
| Teste de retorno | A saída 1 toca um tom piloto de 997 Hz a -12 dBFS no lugar de click e guia (o bus de click continua sendo mixado, para a carga ser a mesma). Fora do callback, a entrada 1 é comparada amostra por amostra com o tom esperado, atrasado pela latência medida; resíduo acima do limiar conta falha. Os limiares são calibrados com quedas provocadas de 1 a 256 amostras, que precisam ser pegas 10 de 10 vezes. Cabo P10 estéreo (TRS), botão INST desligado, ganho baixo e o botão MIX todo para o lado do playback |
| Atraso do verificador | Conta à parte quando o verificador não lê o buffer de 1 s a tempo; não é falha de áudio, mas invalida o trecho |
| Latência de ida e volta | Chirp na saída 1, achado na entrada 1 por correlação, 10 medidas, repetidas depois de reabrir o aparelho |
| CPU do callback | Duração dividida pelo período do buffer; média, percentil 99 e pico por janela de 10 s, pico total e percentil 99,9 do teste inteiro, calculado pelo histograma acumulado do log |
| Memória | Windows: bytes privados; iPad: phys\_footprint. A cada 10 s e no mesmo ponto de cada volta da lista; o critério é o crescimento entre voltas |
| Amostras cortadas | Por bus, depois da soma e antes de limitar a ±1 |

O relatório traz: aparelho, sistema e versão, driver e versão, API, taxa e buffer pedidos e concedidos, latências informadas e medida, duração, músicas tocadas, os cinco contadores, CPU, memória no início, no fim e no pico, eventos com horário, bateria no início e no fim (iPad) e o commit do motor.

## Riscos e alternativas

| Risco | O que muda se acontecer |
| --- | --- |
| A UMC202HD não liga no iPad só pela energia da USB | Adaptador ou hub com carregamento; se nem assim, a configuração B usa outra interface que funcione no iPad sem driver |
| O driver ASIO da Behringer trava o programa quando o cabo sai | Fica registrado; WASAPI exclusivo vira a reserva no Windows, e a fase 2 avalia o motor num processo separado da interface |
| Falhas no Windows causadas pelo sistema, não pelo motor (drivers de rede, economia de energia) | O relatório separa falha do motor (callback atrasado) de falha externa (buffer perdido ou teste de retorno); a causa externa vira item do roteiro de palco |
| Sem Mac para o primeiro fluxo do Xcode Cloud | Rota 2 do ADR-003: GitHub Actions no macOS e TestFlight pela API do App Store Connect |
| O pacote FFI do Flutter não compila a JUCE para o iOS sem esforço grande | Teste de compilação é o primeiro passo do app do iPad; se travar, o app de teste vira um app JUCE (rota 2), e a ponte Flutter fica para a fase 3 como planejado |
| Falso alarme no teste de retorno (ruído, ganho alto) | Limiares calibrados com falhas provocadas e com 15 min sem música antes do teste longo |
| Disco do iPad lento para 24 stems estéreo | Leitura antecipada sobe de 2 s para 4 s e o teste se repete; o resultado entra na spec do leitor da fase 2 |
| RealtimeSanitizer sem suporte no Clang da Apple | O CI usa o LLVM 20 do Homebrew no executor macOS 26 |

## Perguntas abertas

1. Você tem acesso a um Mac por uma tarde para criar o primeiro fluxo do Xcode Cloud deste app? Isso decide a rota do ADR-003. Se o Xcode Cloud que você já usa foi configurado num Mac, essa é a resposta.
2. Qual é o modelo do iPad (conector USB-C ou Lightning, tem saída P2?) e do notebook (processador, memória, tipo de disco)?
3. Você tem uma música real com muitos stems para um teste de ouvido extra, além dos sintéticos? É opcional.

## Fontes

Páginas lidas em 11/12/2026, além dos documentos de arquitetura e de planejamento do mesmo dia.

- JUCE: página de licenças e preços; anúncio do JUCE 9 no fórum (21/07/2026); arquivo de build do JUCE na versão 9.0.7 (CMake 3.22 no mínimo); cabeçalho do módulo de dispositivos de áudio (ASIO embutido); código dos dispositivos ASIO, WASAPI, Core Audio e iOS (contagem de xruns e horário do host).
- Steinberg: perguntas frequentes sobre a licença proprietária do SDK do ASIO (outubro de 2026) e anúncio da licença dupla com GPLv3 (outubro de 2025).
- Apple: configuração do primeiro fluxo do Xcode Cloud; página de início do Xcode Cloud (25 h de computação por mês no programa de desenvolvedor).
- Flutter e Dart: implantação contínua com Xcode Cloud; build hooks e o modelo `package_ffi`; Flutter 3.50 estável (novembro de 2026).
- GitHub: imagens dos executores do Actions (Windows 2025, macOS 26, Git LFS 3.8.1 instalado); cota do Git LFS em contas pessoais (10 GiB de armazenamento e 10 GiB de banda por mês).
- LLVM: notas da versão 20.1.0 (RealtimeSanitizer).
- Behringer: manual da UMC202HD.
