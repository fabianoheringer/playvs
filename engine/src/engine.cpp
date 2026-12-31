// Motor (spec 0002): lista de músicas lida do disco com buffers de 2 s por stem (playlist.h),
// transporte play/stop/next_song com carimbo em amostras, corte seco entre músicas, ganho por
// stem com rampa, soma por bus, roteamento por perfil e contagem de corte.
//
// Linhas de execução com aparelho real (device.h): o callback do driver (deviceAudio), a linha
// de disco (DiskThread, a cada 10 ms) e a de controle (a cada 10 ms: repassa eventos, mede a CPU
// e os buffers perdidos, percebe o aparelho sumindo). No dispositivo nulo tudo roda na linha do
// cliente, dentro de pv_engine_render_offline.
// Com loopback_input >= 0, a saída do click vira o sinal do teste de retorno (chirps e depois o
// tom piloto) e uma quinta linha, a do verificador, mede a latência e confere a entrada
// (loopback_checker.h).
// Com log_path, a linha de controle grava o log JSON Lines (event_log.h): abertura, cada evento,
// estatísticas a cada 10 s com o histograma acumulado da CPU, memória a cada volta da lista e o
// fechamento.
#include "playvs/engine.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstring>
#include <functional>
#include <limits>
#include <memory>
#include <new>
#include <string>
#include <vector>

#include <thread>

#include "cpu_meter.h"
#include "device.h"
#include "engine_internal.h"
#include "event_log.h"
#include "fpu.h"
#include "loopback_checker.h"
#include "missed_detector.h"
#include "playlist.h"
#include "process_memory.h"
#include "seqlock.h"
#include "spsc_queue.h"

// Marca o caminho do callback para o RealtimeSanitizer (LLVM 20+). Em outros compiladores some.
#include "playvs_commit.h"  // gerado a cada build (engine/cmake/write_commit.cmake)

#if defined(__clang__) && __clang_major__ >= 20
#define PV_REALTIME [[clang::nonblocking]]
#else
#define PV_REALTIME
#endif

namespace {

constexpr uint32_t kSampleRate = 48000;
constexpr std::size_t kCommandQueueSize = 256;
constexpr std::size_t kPendingCommands = 256;
constexpr std::size_t kEventQueueSize = 1024;

constexpr uint32_t kMaxBlockFrames = 4096;  // maior buffer_frames aceito em pv_engine_create

enum class CommandType : int32_t {
  Play, Stop, NextSong, SetStemGain, SetProfile, SetJump, ClearJump, FadeStop, PadLoad, PadSet, PadGain
};

constexpr int32_t kMaxPadLayers = PV_MAX_PAD_LAYERS;

// Loop de uma camada de pad: criado e liberado só pela linha do cliente; o callback só lê.
struct PadBuffer {
  std::vector<float> data;
  uint64_t id = 0;
};

struct Command {
  CommandType type;
  int64_t at_sample;
  pv_output_profile profile;
  double bus_gain[PV_BUS_COUNT];  // convertido de dB fora do callback
  int32_t song;                   // SetStemGain: música para a qual o cliente traduziu o id
  int32_t stem;                   // SetStemGain: índice do stem nessa música
  double gain;                    // SetStemGain: linear, convertido de dB fora do callback
  int64_t jump_from;              // SetJump
  int64_t jump_to;
  int32_t jump_repeat;
  uint32_t fade_frames;           // FadeStop, PadLoad, PadSet
  int32_t layer;                  // Pad*
  int32_t on;                     // PadSet
  const PadBuffer* pad;           // PadLoad
};

// Ganho de um stem no callback (R9): rampa linear de kRampFrames que começa no carimbo.
// Na amostra start + k (0 <= k <= 64) o ganho é from + (to - from) * k / 64: vale `from`
// exatamente em start e `to` exatamente em start + 64. Tudo em double, sem depender do bloco.
constexpr int64_t kRampFrames = 64;

struct StemGain {
  double from = 1.0;
  double to = 1.0;
  int64_t start = 0;
  bool ramping = false;

  double at(int64_t t) const noexcept {
    if (!ramping || t >= start + kRampFrames) return to;
    if (t <= start) return from;
    return from + (to - from) * static_cast<double>(t - start) / static_cast<double>(kRampFrames);
  }
  void set(double g) noexcept {
    from = to = g;
    ramping = false;
  }
};

struct InternalEvent {
  int32_t type;
  int64_t clock_sample;
  int64_t value;
  int32_t song;  // -1 = nenhuma
  int32_t stem;  // -1 = nenhum
};

using playvs::Playlist;
using playvs::SlotState;
using playvs::SongSlot;

void copyDetail(char (&dst)[128], const std::string& text) {
  playvs::copyDetailTail(dst, text);
}

pv_output_profile defaultProfile() {
  pv_output_profile p{};
  p.struct_size = sizeof(pv_output_profile);
  // memcpy com o terminador incluído: o MSVC rejeita strncpy (C4996) com /WX.
  constexpr char kDefaultName[] = "padrao-split";
  static_assert(sizeof(kDefaultName) <= sizeof(p.name), "nome do perfil padrão não cabe");
  std::memcpy(p.name, kDefaultName, sizeof(kDefaultName));
  p.channel_for_bus[PV_BUS_CLICK] = 0;
  p.channel_for_bus[PV_BUS_BAND] = 1;
  return p;
}

int64_t nowUtcMicros() {
  using namespace std::chrono;
  return duration_cast<microseconds>(system_clock::now().time_since_epoch()).count();
}

// O que o callback publica no fim de cada bloco (seqlock), para get_stats.
struct AudioSnapshot {
  int64_t clock;
  int64_t songPosition;
  uint64_t callbacks;
  uint64_t lateCallbacks;
  uint64_t diskUnderruns;
  uint64_t clipped[PV_BUS_COUNT];
  uint64_t lateCommands;
  uint64_t droppedEvents;
  int32_t transport;
  int32_t song;
};

// Medidores de nível (spec 0004, R34): o callback publica no fim de cada bloco (seqlock).
static_assert(playvs::kMaxStemsPerSong == PV_MAX_STEMS, "PV_MAX_STEMS diferente do limite do manifesto");
struct LevelsSnapshot {
  int32_t song;
  uint32_t stemCount;
  float stemPeak[PV_MAX_STEMS];
  float stemRms[PV_MAX_STEMS];
  float busPeak[PV_BUS_COUNT];
  float busRms[PV_BUS_COUNT];
};
constexpr double kPeakFallDbPerSecond = 20.0;
constexpr double kRmsTimeConstantSeconds = 0.3;

// O que a linha de controle publica a cada janela de 10 s.
struct ControlSnapshot {
  uint64_t missedCallbacks;
  uint64_t droppedEvents;
  int64_t driverXruns;
  uint64_t privateBytes;
  float cpuMean, cpuP99, cpuPeak;
  float pad;
};

constexpr int64_t kStatsWindowFrames = 10 * 48000;   // janela de 10 s
constexpr auto kControlPeriod = std::chrono::milliseconds(10);
constexpr auto kDeviceLostAfter = std::chrono::milliseconds(500);
constexpr auto kCloseTimeout = std::chrono::seconds(2);

}  // namespace

struct pv_engine final : playvs::DeviceCallback {
  explicit pv_engine(const pv_config& c)
      : config(c), commands(kCommandQueueSize), internalEvents(kEventQueueSize),
        clientEvents(kEventQueueSize), engineCommands(16), stemScratch(std::make_unique<float[]>(kMaxBlockFrames)),
        busAcc(std::make_unique<double[]>(static_cast<std::size_t>(PV_BUS_COUNT) * kMaxBlockFrames)) {
    config.device_name = nullptr;  // o motor não guarda ponteiros de quem chamou
    config.log_path = nullptr;
    readAheadFrames = static_cast<uint32_t>(static_cast<uint64_t>(kSampleRate) * c.read_ahead_ms / 1000);
    profile = defaultProfile();
    busGain.fill(1.0);
    underrunActive.fill(false);
    LevelsSnapshot none{};
    none.song = -1;
    levels.store(none);
  }

  pv_config config;
  std::string deviceName;  // cópia de config.device_name
  std::string logPath;     // cópia de config.log_path
  playvs::EventLog log;
  uint32_t readAheadFrames = 0;
  bool deviceOpen = false;

  playvs::SpscQueue<Command> commands;          // cliente -> áudio
  playvs::SpscQueue<InternalEvent> internalEvents;  // áudio -> controle
  playvs::SpscQueue<pv_event> clientEvents;     // controle -> cliente
  playvs::SpscQueue<Command> engineCommands;    // controle -> áudio (o motor vale primeiro)
  std::vector<pv_event> clientLocalEvents;      // linha do cliente (erros de set_playlist, abertura)

  // Aparelho real (camada JUCE ou um falso nos testes).
  std::unique_ptr<playvs::Device> device;
  playvs::DeviceInfo deviceInfo;
  playvs::DiskThread diskThread;
  std::thread controlThread;
  std::atomic<bool> controlStop{false};
  std::atomic<int64_t> deviceFrames{0};          // amostras entregues pelo aparelho
  std::atomic<bool> rateOk{true};                // taxa concedida é 48 kHz
  std::atomic<uint32_t> noticeRate{0};           // aparelho recomeçou com esta taxa (aviso)
  std::atomic<uint32_t> noticeBuffer{0};         // ... e este buffer
  std::atomic<bool> noticeError{false};          // driver avisou erro
  std::atomic<bool> deviceLost{false};
  uint32_t nullDeviceRate = kSampleRate;         // só testes (A18)

  // Teste de retorno (só com aparelho real e loopback_input >= 0).
  std::unique_ptr<playvs::LoopbackChecker> loopback;
  std::thread verifierThread;
  std::atomic<bool> verifierStop{false};
  std::atomic<bool> loopbackActive{false};       // o cliente liga antes de começar e desliga depois de fechar

  // Medição.
  playvs::CpuMeter cpu;
  std::atomic<bool> ftzSeen{false};              // FTZ/DAZ ligados no último bloco (A8)
  playvs::Seqlock<AudioSnapshot> audioStats;
  playvs::Seqlock<ControlSnapshot> controlStats;
  uint64_t lateCallbacks = 0;                    // callback
  // Linha de controle (ou do cliente, no dispositivo nulo).
  playvs::MissedBufferDetector missed;
  uint64_t missedCallbacks = 0;
  uint64_t controlDroppedEvents = 0;
  int64_t lastWindowClock = 0;

  // Lista de músicas: o cliente monta e publica; o callback e a linha de disco adotam e
  // confirmam pela geração; a antiga só é liberada depois das duas confirmações.
  std::unique_ptr<Playlist> clientPlaylist;              // linha do cliente
  std::vector<std::unique_ptr<Playlist>> retired;        // linha do cliente
  uint64_t nextGeneration = 1;                           // linha do cliente
  std::atomic<Playlist*> published{nullptr};
  Playlist* audioPlaylist = nullptr;                     // callback
  std::atomic<uint64_t> audioAck{0};
  Playlist* diskPlaylist = nullptr;                      // linha de disco
  std::atomic<uint64_t> diskAck{0};
  Playlist* controlPlaylist = nullptr;                   // linha de controle
  std::atomic<uint64_t> controlAck{0};
  std::atomic<bool> diskPaused{false};                   // só testes (A16)

  // Estado do lado do áudio.
  std::array<Command, kPendingCommands> pending{};
  std::size_t pendingCount = 0;
  pv_output_profile profile{};
  std::array<double, PV_BUS_COUNT> busGain{};
  int32_t transport = PV_TRANSPORT_STOPPED;
  bool waitingNext = false;    // corta para a próxima assim que ela ficar pronta
  bool playlistEnded = false;  // tocou a última música sem repetição
  int64_t clock = 0;
  int64_t songPosition = 0;
  std::array<bool, playvs::kMaxStemsPerSong> underrunActive{};
  // Ganho final (pausa com fade): rampa linear de mgFrom a mgTo em mgLen amostras desde mgStart.
  double mgFrom = 1.0, mgTo = 1.0;
  int64_t mgStart = 0, mgLen = 0;
  double masterAt(int64_t t) const noexcept {
    if (mgLen <= 0 || t >= mgStart + mgLen) return mgTo;
    if (t <= mgStart) return mgFrom;
    return mgFrom + (mgTo - mgFrom) * static_cast<double>(t - mgStart) / static_cast<double>(mgLen);
  }
  void setMaster(double to, int64_t start, int64_t len) noexcept {
    mgFrom = masterAt(start);
    mgTo = to;
    mgStart = start;
    mgLen = len;
  }
  static constexpr int64_t kPlayFadeInFrames = 7200;  // 150 ms
  playvs::JumpPlan jp{-1, 0, 0, -1, 0, 0};  // pulo programado, do lado do áudio; cópia publicada em Playlist::jump
  uint32_t jumpGen = 0;
  std::array<StemGain, playvs::kMaxStemsPerSong> stemGain{};
  // Medidores (R34): acumulados do bloco e valores com queda; tudo do callback.
  std::array<double, PV_MAX_STEMS> stemBlockPeak{}, stemBlockSq{}, stemPeak{}, stemMs{};
  std::array<double, PV_BUS_COUNT> busBlockPeak{}, busBlockSq{}, busPeak{}, busMs{};
  playvs::Seqlock<LevelsSnapshot> levels;
  std::unique_ptr<float[]> stemScratch;  // um stem, um trecho
  std::unique_ptr<double[]> busAcc;      // soma por bus, um trecho

  // Camadas de pad (spec 0018). Estado do lado do áudio; a linha do cliente só mexe em padClient.
  struct PadLayerState {
    const PadBuffer* cur = nullptr;
    const PadBuffer* old = nullptr;
    int64_t curPos = 0, oldPos = 0;
    double level = 0.0, levelTarget = 0.0, levelStep = 0.0;  // fade de entrada e saída (0..1)
    double xfade = 1.0, xfadeStep = 0.0;                      // 1 = só o loop atual
    double gain = 1.0, gainTarget = 1.0, gainStep = 0.0;
    bool active() const noexcept { return cur != nullptr && (level > 0.0 || levelTarget > 0.0); }
  };
  std::array<PadLayerState, PV_MAX_PAD_LAYERS> pads{};
  std::array<std::atomic<uint64_t>, PV_MAX_PAD_LAYERS> padCurId{}, padOldId{}, padApplied{};
  struct PadClient {
    std::vector<std::unique_ptr<PadBuffer>> owned;
    uint64_t latest = 0, sent = 0;
    bool loaded = false;
  };
  std::array<PadClient, PV_MAX_PAD_LAYERS> padClient{};
  uint64_t nextPadId = 1;

  // Espelhos para a linha do cliente (o callback escreve no fim de cada bloco).
  std::atomic<int32_t> transportMirror{PV_TRANSPORT_STOPPED};
  std::atomic<int64_t> clockMirror{0};  // para a linha de disco marcar quando a próxima ficou pronta
  std::atomic<int32_t> songMirror{-1};  // música atual, para o cliente traduzir o id do stem

  // Contadores.
  uint64_t callbacks = 0;
  uint64_t lateCommands = 0;
  uint64_t droppedEvents = 0;
  uint64_t droppedCommands = 0;
  uint64_t diskUnderruns = 0;
  std::array<uint64_t, PV_BUS_COUNT> clipped{};

  void emit(int32_t type, int64_t at, int64_t value = 0, int32_t song = -1, int32_t stem = -1) noexcept {
    if (!internalEvents.push(InternalEvent{type, at, value, song, stem})) ++droppedEvents;
  }

  // ---------- Lado do áudio: nunca aloca, nunca trava ----------

  SongSlot* currentSlot() noexcept {
    if (audioPlaylist == nullptr) return nullptr;
    return &audioPlaylist->slots[static_cast<std::size_t>(audioPlaylist->currentSlot.load(std::memory_order_relaxed))];
  }
  SongSlot* otherSlot() noexcept {
    if (audioPlaylist == nullptr) return nullptr;
    return &audioPlaylist->slots[static_cast<std::size_t>(1 - audioPlaylist->currentSlot.load(std::memory_order_relaxed))];
  }
  static SlotState stateOf(const SongSlot& s) noexcept {
    return static_cast<SlotState>(s.state.load(std::memory_order_acquire));
  }
  static void setState(SongSlot& s, SlotState st) noexcept {
    s.state.store(static_cast<int32_t>(st), std::memory_order_release);
  }

  // Cada música começa com o gainDb do seu manifesto (spec, Ganho por stem).
  void resetGains() noexcept {
    const SongSlot* c = currentSlot();
    if (c == nullptr) return;
    for (uint32_t i = 0; i < c->stemCount; ++i) stemGain[i].set(c->stems[i].gain);
    stemPeak.fill(0.0);  // os medidores da música anterior não passam para esta
    stemMs.fill(0.0);
    stemBlockPeak.fill(0.0);
    stemBlockSq.fill(0.0);
    songMirror.store(c->song, std::memory_order_release);
  }

  // Lista nova publicada pelo cliente (só com o transporte parado): começa na posição pedida.
  void adoptPlaylist() noexcept {
    Playlist* p = published.load(std::memory_order_acquire);
    if (p == audioPlaylist) return;
    audioPlaylist = p;
    transport = PV_TRANSPORT_STOPPED;
    waitingNext = false;
    playlistEnded = false;
    songPosition = p != nullptr ? p->startFrame : 0;  // set_playlist_at: a primeira começa no meio
    jp = playvs::JumpPlan{-1, 0, 0, -1, 0, 0};
    mgFrom = mgTo = 1.0;
    mgLen = 0;
    underrunActive.fill(false);
    songMirror.store(-1, std::memory_order_release);
    resetGains();
    audioAck.store(p != nullptr ? p->generation : 0, std::memory_order_release);
  }

  // Todos os stems da música atual têm o buffer cheio a partir da posição (pelo menos o nível
  // em que a linha de disco completa, 75%, ou até o fim da música).
  bool currentBuffered() noexcept {
    SongSlot* c = currentSlot();
    if (c == nullptr) return false;
    const int64_t need = std::min<int64_t>(audioPlaylist->lowWaterFrames(), c->frames - songPosition);
    for (uint32_t i = 0; i < c->stemCount; ++i)
      if (static_cast<int64_t>(c->stems[i].ring().readable()) < need) return false;
    return true;
  }

  void startPlaying(int64_t at) noexcept {
    transport = PV_TRANSPORT_PLAYING;
    const SongSlot* c = currentSlot();
    emit(PV_EV_SONG_STARTED, at, c->song, c->song);
  }

  void endCurrent(int64_t at) noexcept {
    SongSlot* c = currentSlot();
    setState(*c, SlotState::Done);
    if (transport != PV_TRANSPORT_STOPPED) emit(PV_EV_SONG_ENDED, at, c->song, c->song);
  }

  // Passa para a próxima, que já está pronta, exatamente na amostra `at`.
  void switchToOther(int64_t at) noexcept {
    const int32_t other = 1 - audioPlaylist->currentSlot.load(std::memory_order_relaxed);
    SongSlot& o = audioPlaylist->slots[static_cast<std::size_t>(other)];
    setState(o, SlotState::Active);
    audioPlaylist->currentSlot.store(other, std::memory_order_release);
    audioPlaylist->nextRequested.store(false, std::memory_order_release);
    songPosition = 0;
    jp = playvs::JumpPlan{-1, 0, 0, -1, 0, 0};
    o.playPosition.store(0, std::memory_order_release);
    underrunActive.fill(false);
    resetGains();
    waitingNext = false;
    if (transport != PV_TRANSPORT_STOPPED) startPlaying(at);
  }

  // A posição chegou ao ponto do pulo programado: troca para o buffer reserva de cada stem, que o
  // disco deixou cheio a partir do destino. Sem ele pronto, o pulo perde a vez e a música segue.
  void doJump(int64_t at) noexcept {
    SongSlot* c = currentSlot();
    if (c == nullptr) return;
    const int64_t to = jp.to;
    bool ready = c->altGen.load(std::memory_order_acquire) == jp.gen;
    const int64_t need = std::min<int64_t>(2048, c->frames - to);
    for (uint32_t i = 0; ready && i < c->stemCount; ++i) {
      playvs::StemStream& s = c->stems[i];
      if (static_cast<int64_t>(s.rings[1 - (s.active.load(std::memory_order_relaxed) & 1)].readable()) < need) ready = false;
    }
    if (!ready) {
      emit(PV_EV_JUMP_MISSED, at, to, c->song);
      jp = playvs::JumpPlan{-1, 0, 0, -1, ++jumpGen, 0};
      audioPlaylist->jump.store(jp);
      return;
    }
    for (uint32_t i = 0; i < c->stemCount; ++i) {
      playvs::StemStream& s = c->stems[i];
      s.active.store(1 - (s.active.load(std::memory_order_relaxed) & 1), std::memory_order_release);
    }
    songPosition = to;
    underrunActive.fill(false);
    emit(PV_EV_JUMP, at, to, c->song);
    if (jp.repeat != 0) {
      jp.gen = ++jumpGen;  // o disco prepara de novo o buffer reserva para a próxima volta
    } else {
      jp = playvs::JumpPlan{-1, 0, 0, -1, ++jumpGen, 0};
    }
    audioPlaylist->jump.store(jp);
  }

  void endOfSong(int64_t at) noexcept {
    const int32_t next = audioPlaylist->nextSongAfter(currentSlot()->song);
    endCurrent(at);
    if (next < 0) {
      transport = PV_TRANSPORT_STOPPED;
      playlistEnded = true;
      return;
    }
    SongSlot* o = otherSlot();
    if (stateOf(*o) == SlotState::Ready && o->song == next) {
      switchToOther(at);
      return;
    }
    // R2 falhou: a próxima não ficou pronta a tempo. Silêncio até ela ficar.
    transport = PV_TRANSPORT_PREPARING;
    waitingNext = true;
    audioPlaylist->nextRequested.store(true, std::memory_order_release);
    ++diskUnderruns;
    emit(PV_EV_DISK_UNDERRUN, at, 0, next, -1);
  }

  // No começo de cada trecho: corta para a próxima pedida e sai do estado preparando.
  void resolvePending(int64_t at) noexcept {
    if (waitingNext) {
      SongSlot* o = otherSlot();
      if (stateOf(*o) == SlotState::Ready) {
        // next_song esperando: a atual ainda toca e termina aqui. Fim natural: já terminou.
        if (stateOf(*currentSlot()) != SlotState::Done) endCurrent(at);
        switchToOther(at);
      }
    }
    if (transport == PV_TRANSPORT_PREPARING && !waitingNext && currentBuffered()) startPlaying(at);
  }

  void apply(const Command& c, int64_t at) noexcept {
    switch (c.type) {
      case CommandType::Play: {
        if (transport == PV_TRANSPORT_PLAYING) break;
        if (audioPlaylist == nullptr || playlistEnded) {
          emit(PV_EV_ERROR, at, PV_ERR_STATE);
          break;
        }
        SongSlot* cur = currentSlot();
        if (stateOf(*cur) == SlotState::Ready) setState(*cur, SlotState::Active);
        transport = PV_TRANSPORT_PREPARING;
        if (masterAt(at) < 1.0) setMaster(1.0, at, kPlayFadeInFrames);  // veio de uma pausa com fade
        resolvePending(at);
        break;
      }
      case CommandType::FadeStop: {
        if (transport == PV_TRANSPORT_STOPPED || pendingCount >= pending.size()) break;
        setMaster(0.0, at, c.fade_frames);
        Command stop{};
        stop.type = CommandType::Stop;
        stop.at_sample = at + c.fade_frames;
        pending[pendingCount++] = stop;
        break;
      }
      case CommandType::Stop:
        transport = PV_TRANSPORT_STOPPED;
        break;
      case CommandType::NextSong: {
        if (audioPlaylist == nullptr || playlistEnded) break;
        SongSlot* cur = currentSlot();
        const int32_t next = audioPlaylist->nextSongAfter(cur->song);
        if (next < 0) break;
        if (stateOf(*cur) == SlotState::Ready) setState(*cur, SlotState::Active);
        SongSlot* o = otherSlot();
        if (stateOf(*o) == SlotState::Ready) {
          endCurrent(at);
          switchToOther(at);
        } else {
          // Espera a próxima carregar e corta no primeiro buffer pronto.
          waitingNext = true;
          audioPlaylist->nextRequested.store(true, std::memory_order_release);
        }
        break;
      }
      case CommandType::SetStemGain: {
        const SongSlot* cur = currentSlot();
        // Vale só para a música em que o cliente traduziu o id; depois do fim dela, descarta.
        if (cur == nullptr || cur->song != c.song || c.stem < 0 || static_cast<uint32_t>(c.stem) >= cur->stemCount) {
          ++lateCommands;
          emit(PV_EV_LATE_COMMAND, at, c.at_sample, c.song, c.stem);
          break;
        }
        StemGain& g = stemGain[static_cast<std::size_t>(c.stem)];
        g.from = g.at(at);  // no meio de outra rampa, parte do valor de agora
        g.to = c.gain;
        g.start = at;
        g.ramping = true;
        break;
      }
      case CommandType::SetJump: {
        const SongSlot* cur = currentSlot();
        if (cur == nullptr || c.jump_from < 0 || c.jump_from >= cur->frames || c.jump_to < 0 || c.jump_to >= cur->frames) {
          emit(PV_EV_ERROR, at, PV_ERR_INVALID_ARG);
          break;
        }
        jp = playvs::JumpPlan{c.jump_from, c.jump_to, c.jump_repeat, cur->song, ++jumpGen, 0};
        audioPlaylist->jump.store(jp);
        break;
      }
      case CommandType::ClearJump:
        if (audioPlaylist != nullptr) {
          jp = playvs::JumpPlan{-1, 0, 0, -1, ++jumpGen, 0};
          audioPlaylist->jump.store(jp);
        }
        break;
      case CommandType::PadLoad:
      case CommandType::PadSet:
      case CommandType::PadGain:
        applyPad(c);  // (chega por aqui só se vier de pending; hoje o callback aplica direto)
        break;
      case CommandType::SetProfile:
        profile = c.profile;
        busGain = {c.bus_gain[PV_BUS_CLICK], c.bus_gain[PV_BUS_BAND]};
        break;
    }
  }

  void applyPad(const Command& c) noexcept {
    PadLayerState& p = pads[static_cast<std::size_t>(c.layer)];
    const auto li = static_cast<std::size_t>(c.layer);
    switch (c.type) {
      case CommandType::PadLoad: {
        const bool running = p.cur != nullptr && p.level > 0.0 && c.fade_frames > 0;
        if (running) {
          // O que ainda estava em crossfade é descartado: o loop atual vira o antigo.
          p.old = p.cur;
          p.oldPos = p.curPos;
          p.xfade = 0.0;
          p.xfadeStep = 1.0 / static_cast<double>(c.fade_frames);
          p.curPos = p.oldPos % static_cast<int64_t>(c.pad->data.size());
          padOldId[li].store(p.old->id, std::memory_order_release);
        } else {
          p.old = nullptr;
          p.xfade = 1.0;
          p.curPos = 0;
          padOldId[li].store(0, std::memory_order_release);
        }
        p.cur = c.pad;
        padCurId[li].store(c.pad->id, std::memory_order_release);
        padApplied[li].fetch_add(1, std::memory_order_release);
        break;
      }
      case CommandType::PadSet:
        if (p.cur == nullptr) break;
        p.levelTarget = c.on != 0 ? 1.0 : 0.0;
        if (c.fade_frames == 0) {
          p.level = p.levelTarget;
          p.levelStep = 0.0;
        } else {
          p.levelStep = (p.levelTarget - p.level) / static_cast<double>(c.fade_frames);
        }
        break;
      case CommandType::PadGain:
        p.gainTarget = c.gain;
        p.gainStep = (c.gain - p.gain) / static_cast<double>(kRampFrames);
        break;
      default:
        break;
    }
  }

  // Soma as camadas de pad ao bus do click, depois de a música ser mixada no bloco todo. O pad não
  // segue a pausa com fade da música. Sem alocação: usa o acumulador de bus (livre neste ponto).
  void mixPads(float* const* out, uint32_t numChannels, uint32_t offset, uint32_t frames) noexcept {
    bool any = false;
    for (const auto& p : pads) any = any || p.active();
    if (!any) return;
    double* acc = busAcc.get();
    std::fill_n(acc, frames, 0.0);
    for (std::size_t li = 0; li < pads.size(); ++li) {
      PadLayerState& p = pads[li];
      if (!p.active()) continue;
      const float* cur = p.cur->data.data();
      const auto curLen = static_cast<int64_t>(p.cur->data.size());
      for (uint32_t k = 0; k < frames; ++k) {
        if (p.level != p.levelTarget) {
          p.level += p.levelStep;
          if ((p.levelStep >= 0.0 && p.level >= p.levelTarget) || (p.levelStep < 0.0 && p.level <= p.levelTarget) ||
              p.levelStep == 0.0)
            p.level = p.levelTarget;
        }
        if (p.gain != p.gainTarget) {
          p.gain += p.gainStep;
          if ((p.gainStep >= 0.0 && p.gain >= p.gainTarget) || (p.gainStep < 0.0 && p.gain <= p.gainTarget))
            p.gain = p.gainTarget;
        }
        double sample = static_cast<double>(cur[p.curPos]);
        if (++p.curPos >= curLen) p.curPos = 0;
        if (p.old != nullptr) {
          const double w = p.xfade;
          const double o = static_cast<double>(p.old->data[static_cast<std::size_t>(p.oldPos)]);
          if (++p.oldPos >= static_cast<int64_t>(p.old->data.size())) p.oldPos = 0;
          constexpr double kHalfPi = 1.57079632679489661923;
          sample = sample * std::sin(w * kHalfPi) + o * std::cos(w * kHalfPi);
          p.xfade += p.xfadeStep;
          if (p.xfade >= 1.0) {
            p.xfade = 1.0;
            p.old = nullptr;
            padOldId[li].store(0, std::memory_order_release);
          }
        }
        acc[k] += sample * p.level * p.gain;
      }
    }
    const int32_t ch = profile.channel_for_bus[PV_BUS_CLICK];
    if (ch < 0 || static_cast<uint32_t>(ch) >= numChannels) return;
    float* dst = out[ch] + offset;
    double peak = busBlockPeak[PV_BUS_CLICK], sq = busBlockSq[PV_BUS_CLICK];
    for (uint32_t k = 0; k < frames; ++k) {
      const double v = acc[k] * busGain[PV_BUS_CLICK];
      peak = std::max(peak, std::abs(v));
      sq += v * v;
      double sum = static_cast<double>(dst[k]) + v;
      if (sum > 1.0 || sum < -1.0) {
        ++clipped[PV_BUS_CLICK];
        sum = std::clamp(sum, -1.0, 1.0);
      }
      dst[k] = static_cast<float>(sum);
    }
    busBlockPeak[PV_BUS_CLICK] = peak;
    busBlockSq[PV_BUS_CLICK] = sq;
  }

  int64_t nextDue() const noexcept {
    int64_t best = std::numeric_limits<int64_t>::max();
    for (std::size_t k = 0; k < pendingCount; ++k) best = std::min(best, pending[k].at_sample);
    return best;
  }

  // Mixa n amostras da música atual, somando os stems sempre na mesma ordem (R10).
  void mixSegment(float* const* out, uint32_t numChannels, uint32_t offset, uint32_t n, int64_t at) noexcept {
    SongSlot* c = currentSlot();
    double* acc = busAcc.get();
    for (std::size_t b = 0; b < PV_BUS_COUNT; ++b) std::fill_n(acc + b * kMaxBlockFrames, n, 0.0);
    float* tmp = stemScratch.get();
    for (uint32_t st = 0; st < c->stemCount; ++st) {
      playvs::StemStream& s = c->stems[st];
      const uint32_t missing = s.ring().read(tmp, n);
      if (missing > 0) {
        if (!underrunActive[st]) {
          underrunActive[st] = true;
          ++diskUnderruns;
          emit(PV_EV_DISK_UNDERRUN, at, missing, c->song, static_cast<int32_t>(st));
        }
      } else {
        underrunActive[st] = false;
      }
      double* a = acc + static_cast<std::size_t>(s.bus) * kMaxBlockFrames;
      StemGain& g = stemGain[st];
      double peak = stemBlockPeak[st], sq = stemBlockSq[st];
      if (!g.ramping || g.start + kRampFrames <= at) {
        g.ramping = false;
        const double gain = g.to;
        for (uint32_t k = 0; k < n; ++k) {
          const double v = static_cast<double>(tmp[k]) * gain;
          a[k] += v;
          peak = std::max(peak, std::abs(v));
          sq += v * v;
        }
      } else {
        for (uint32_t k = 0; k < n; ++k) {
          const double v = static_cast<double>(tmp[k]) * g.at(at + k);
          a[k] += v;
          peak = std::max(peak, std::abs(v));
          sq += v * v;
        }
      }
      stemBlockPeak[st] = peak;
      stemBlockSq[st] = sq;
    }
    for (std::size_t b = 0; b < PV_BUS_COUNT; ++b) {
      const int32_t ch = profile.channel_for_bus[b];
      if (ch < 0 || static_cast<uint32_t>(ch) >= numChannels) continue;
      const double* a = acc + b * kMaxBlockFrames;
      float* dst = out[ch] + offset;
      double peak = busBlockPeak[b], sq = busBlockSq[b];
      const bool fading = mgLen > 0 && at < mgStart + mgLen;
      const double steady = mgTo;
      for (uint32_t k = 0; k < n; ++k) {
        double v = a[k] * busGain[b];
        if (fading) v *= masterAt(at + k);
        else if (steady != 1.0) v *= steady;
        peak = std::max(peak, std::abs(v));
        sq += v * v;
        if (v > 1.0 || v < -1.0) {
          ++clipped[b];
          v = std::clamp(v, -1.0, 1.0);
        }
        dst[k] += static_cast<float>(v);
      }
      busBlockPeak[b] = peak;
      busBlockSq[b] = sq;
    }
    songPosition += n;
  }

  // Equivale a um callback do aparelho: nunca aloca, nunca trava.
  void processBlock(float* const* out, uint32_t numChannels, uint32_t offset, uint32_t frames) noexcept PV_REALTIME {
    ++callbacks;
    const int64_t blockStart = clock;
    ftzSeen.store(playvs::flushToZeroEnabled(), std::memory_order_relaxed);
    adoptPlaylist();

    // Comandos do próprio motor (parar ao perder o aparelho) valem antes dos do cliente.
    Command ec{};
    while (engineCommands.pop(ec)) apply(ec, blockStart);

    Command c{};
    while (commands.pop(c)) {
      if (c.type == CommandType::PadLoad || c.type == CommandType::PadSet || c.type == CommandType::PadGain) {
        applyPad(c);  // sem carimbo: vale já no começo do bloco
        continue;
      }
      if (c.at_sample == PV_NOW) c.at_sample = blockStart;
      if (c.at_sample < blockStart) {
        ++lateCommands;
        emit(PV_EV_LATE_COMMAND, blockStart, c.at_sample);
        c.at_sample = blockStart;
      }
      if (pendingCount < pending.size()) pending[pendingCount++] = c;
      else ++droppedCommands;
    }

    for (uint32_t ch = 0; ch < numChannels; ++ch)
      std::fill_n(out[ch] + offset, frames, 0.0f);
    stemBlockPeak.fill(0.0);
    stemBlockSq.fill(0.0);
    busBlockPeak.fill(0.0);
    busBlockSq.fill(0.0);

    // O bloco é dividido em trechos nos carimbos dos comandos e no fim da música, para o
    // corte e os comandos caírem na amostra exata com qualquer tamanho de bloco.
    uint32_t i = 0;
    while (i < frames) {
      const int64_t s = blockStart + i;
      if (pendingCount > 0) applyDue(s);
      if (waitingNext || transport == PV_TRANSPORT_PREPARING) resolvePending(s);

      uint32_t n = frames - i;
      const int64_t due = nextDue();
      if (due - s < static_cast<int64_t>(n)) n = static_cast<uint32_t>(due - s);
      if (transport == PV_TRANSPORT_PLAYING) {
        const SongSlot* cs = currentSlot();
        const int64_t left = cs->frames - songPosition;
        if (left < static_cast<int64_t>(n)) n = static_cast<uint32_t>(left);
        const bool jumpArmed = jp.from >= 0 && jp.song == cs->song;
        if (jumpArmed) {
          const int64_t toJump = jp.from - songPosition;
          if (toJump < 0) {  // passou do ponto (comando atrasado): cancela
            emit(PV_EV_JUMP_MISSED, s, jp.to, cs->song);
            jp = playvs::JumpPlan{-1, 0, 0, -1, ++jumpGen, 0};
            audioPlaylist->jump.store(jp);
          } else if (toJump < static_cast<int64_t>(n)) {
            n = static_cast<uint32_t>(toJump);
          }
        }
        if (n > 0) mixSegment(out, numChannels, offset + i, n, s);
        i += n;
        if (transport == PV_TRANSPORT_PLAYING && jp.from >= 0 && jp.song == cs->song && songPosition == jp.from)
          doJump(blockStart + i);
        if (transport == PV_TRANSPORT_PLAYING && songPosition >= currentSlot()->frames) endOfSong(blockStart + i);
        continue;
      }
      i += n;
      if (transport == PV_TRANSPORT_PLAYING && songPosition >= currentSlot()->frames) endOfSong(blockStart + i);
    }
    mixPads(out, numChannels, offset, frames);
    clock += frames;
    if (SongSlot* cur = currentSlot()) {
      cur->playPosition.store(songPosition, std::memory_order_release);
      songMirror.store(cur->song, std::memory_order_release);
    }
    transportMirror.store(transport, std::memory_order_release);
    clockMirror.store(clock, std::memory_order_release);
    publishAudioStats();
    publishLevels(frames);
  }

  // Medidores (R34): pico com queda fixa em dB por segundo e RMS exponencial, por bloco. Um
  // trecho parado conta como silêncio, então tudo cai até zero com o transporte parado.
  void publishLevels(uint32_t frames) noexcept {
    const double seconds = static_cast<double>(frames) / kSampleRate;
    const double fall = std::pow(10.0, -kPeakFallDbPerSecond * seconds / 20.0);
    const double keep = std::exp(-seconds / kRmsTimeConstantSeconds);
    const double inv = frames > 0 ? 1.0 / frames : 0.0;
    auto update = [&](double& peak, double& ms, double blockPeak, double blockSq) {
      peak = std::max(blockPeak, peak * fall);
      ms = ms * keep + blockSq * inv * (1.0 - keep);
      if (peak < 1e-9) peak = 0.0;  // abaixo de -180 dBFS: zero, sem subnormais
      if (ms < 1e-18) ms = 0.0;
    };
    LevelsSnapshot l{};
    const SongSlot* cur = currentSlot();
    l.song = cur != nullptr ? cur->song : -1;
    l.stemCount = cur != nullptr ? cur->stemCount : 0;
    for (std::size_t i = 0; i < PV_MAX_STEMS; ++i) {
      update(stemPeak[i], stemMs[i], stemBlockPeak[i], stemBlockSq[i]);
      l.stemPeak[i] = static_cast<float>(stemPeak[i]);
      l.stemRms[i] = static_cast<float>(std::sqrt(stemMs[i]));
    }
    for (std::size_t b = 0; b < PV_BUS_COUNT; ++b) {
      update(busPeak[b], busMs[b], busBlockPeak[b], busBlockSq[b]);
      l.busPeak[b] = static_cast<float>(busPeak[b]);
      l.busRms[b] = static_cast<float>(std::sqrt(busMs[b]));
    }
    levels.store(l);
  }

  void publishAudioStats() noexcept {
    AudioSnapshot a{};
    a.clock = clock;
    a.songPosition = songPosition;
    a.callbacks = callbacks;
    a.lateCallbacks = lateCallbacks;
    a.diskUnderruns = diskUnderruns;
    a.clipped[PV_BUS_CLICK] = clipped[PV_BUS_CLICK];
    a.clipped[PV_BUS_BAND] = clipped[PV_BUS_BAND];
    a.lateCommands = lateCommands;
    a.droppedEvents = droppedEvents;
    a.transport = transport;
    const SongSlot* cur = currentSlot();
    a.song = cur != nullptr ? cur->song : -1;
    audioStats.store(a);
  }

  // Um bloco medido: a duração dividida pelo período vai para o histograma de CPU (R6).
  void timedBlock(float* const* out, uint32_t numChannels, uint32_t offset, uint32_t frames) noexcept PV_REALTIME {
    const auto t0 = std::chrono::steady_clock::now();
    processBlock(out, numChannels, offset, frames);
    const auto t1 = std::chrono::steady_clock::now();
    const double seconds = std::chrono::duration<double>(t1 - t0).count();
    const double fraction = seconds * kSampleRate / static_cast<double>(frames);
    cpu.record(fraction);
    if (fraction > 1.0) ++lateCallbacks;
  }

  // ---------- Callback do aparelho real (DeviceCallback) ----------

  void deviceAudio(const float* const* inputs, int32_t numInputs, float* const* outputs, int32_t numOutputs,
                   uint32_t frames) noexcept PV_REALTIME override {
    playvs::enableFlushToZero();  // ligado no começo de cada callback (R8)
    const auto channels = static_cast<uint32_t>(std::max(numOutputs, 0));
    // Só o callback escreve deviceFrames: a posição do aparelho no começo deste buffer.
    const int64_t devicePos = deviceFrames.load(std::memory_order_relaxed);
    const int32_t loopIn = config.loopback_input;
    if (loopbackActive && inputs != nullptr && loopIn < numInputs && inputs[loopIn] != nullptr)
      loopback->capture(devicePos, inputs[loopIn], frames);
    if (!rateOk.load(std::memory_order_relaxed)) {
      // Taxa diferente de 48 kHz: não toca (R13).
      for (uint32_t ch = 0; ch < channels; ++ch) std::fill_n(outputs[ch], frames, 0.0f);
    } else {
      // O driver pode mandar mais que o reservado: processa em pedaços, sem alocar.
      for (uint32_t done = 0; done < frames;) {
        const uint32_t n = std::min(frames - done, kMaxBlockFrames);
        timedBlock(outputs, channels, done, n);
        done += n;
      }
    }
    if (loopbackActive) {
      // A saída do click toca o sinal de teste; o bus de click foi mixado do mesmo jeito, para a
      // carga ser a mesma (spec, Métricas: teste de retorno).
      const int32_t ch = profile.channel_for_bus[PV_BUS_CLICK];
      if (ch >= 0 && static_cast<uint32_t>(ch) < channels) loopback->render(devicePos, outputs[ch], frames);
    }
    deviceFrames.fetch_add(frames, std::memory_order_release);
  }

  void deviceStarting(uint32_t sampleRate, uint32_t bufferFrames) noexcept override {
    rateOk.store(sampleRate == kSampleRate, std::memory_order_release);
    if (loopbackActive) loopback->requestResync();
    noticeBuffer.store(bufferFrames, std::memory_order_relaxed);
    noticeRate.store(sampleRate, std::memory_order_release);
  }

  void deviceError(const char* /*message*/) noexcept override { noticeError.store(true, std::memory_order_release); }

  // ---------- Linha de controle ----------

  void controlEmit(int32_t type, int64_t value, const std::string& detail = {}) {
    pv_event ev{};
    ev.struct_size = sizeof(pv_event);
    ev.type = type;
    ev.clock_sample = audioStats.load().clock;
    ev.wall_time_us = nowUtcMicros();
    ev.value = value;
    copyDetail(ev.detail, detail);
    deliver(ev);
  }

  // Todo evento que vai para o cliente vai também para o log (linha de controle, ou a do cliente
  // quando não há linha de controle).
  void deliver(const pv_event& ev) {
    if (!clientEvents.push(ev)) ++controlDroppedEvents;
    logEvent(ev);
  }

  void logEvent(const pv_event& ev) {
    if (!log.enabled()) return;
    log.line(playvs::eventJson(ev));
    // Memória no mesmo ponto de cada volta da lista: o começo da primeira música (Métricas).
    if (ev.type == PV_EV_SONG_STARTED && ev.value == 0)
      log.line("{\"type\":\"memory\",\"utc\":" + playvs::jsonString(playvs::utcString(ev.wall_time_us)) +
               ",\"utc_us\":" + std::to_string(ev.wall_time_us) +
               ",\"private_bytes\":" + std::to_string(playvs::processPrivateBytes()) + "}");
  }

  // Estatísticas (instantâneo de get_stats) e histograma acumulado da CPU.
  void logStats(const char* type) {
    if (!log.enabled()) return;
    pv_stats st{};
    st.struct_size = sizeof(st);
    pv_engine_get_stats(this, &st);
    const int64_t now = nowUtcMicros();
    std::string j = "{\"type\":\"" + std::string(type) + "\",\"utc\":" + playvs::jsonString(playvs::utcString(now)) +
                    ",\"utc_us\":" + std::to_string(now);
    auto add = [&j](const char* key, auto value) { j += ",\"" + std::string(key) + "\":" + std::to_string(value); };
    add("sample_rate", st.sample_rate);
    add("buffer_frames", st.buffer_frames);
    add("transport", st.transport);
    add("song_index", st.song_index);
    add("clock_sample", st.clock_sample);
    add("song_position_sample", st.song_position_sample);
    add("callbacks", st.callbacks);
    add("late_callbacks", st.late_callbacks);
    add("missed_callbacks", st.missed_callbacks);
    add("disk_underruns", st.disk_underruns);
    add("loopback_glitches", st.loopback_glitches);
    add("loopback_verifier_overruns", st.loopback_verifier_overruns);
    add("driver_xruns", st.driver_xruns);
    add("clipped_click", st.clipped_samples[PV_BUS_CLICK]);
    add("clipped_band", st.clipped_samples[PV_BUS_BAND]);
    add("late_commands", st.late_commands);
    add("dropped_events", st.dropped_events);
    add("roundtrip_frames_measured", st.roundtrip_frames_measured);
    add("cpu_mean_10s", st.cpu_mean_10s);
    add("cpu_p99_10s", st.cpu_p99_10s);
    add("cpu_peak_10s", st.cpu_peak_10s);
    add("cpu_peak_total", st.cpu_peak_total);
    add("private_bytes", st.private_bytes);
    add("log_lost_lines", log.lostLines());
    j += ",\"cpu_bin_width\":0.001,\"cpu_histogram\":[";
    bool first = true;
    for (int b = 0; b < playvs::CpuMeter::kBins; ++b) {
      const uint64_t n = cpu.count(b);
      if (n == 0) continue;
      if (!first) j += ',';
      first = false;
      j += "[" + std::to_string(b) + "," + std::to_string(n) + "]";
    }
    j += "]}";
    log.line(j);
  }

  // Grava o que está esperando; na primeira falha, avisa uma vez com ERROR (o som não muda).
  void flushLog() {
    if (log.flush(nowUtcMicros()))
      controlEmit(PV_EV_ERROR, PV_ERR_IO, "não consegui gravar o log; tento de novo a cada 10 s");
  }

  // Avisos do aparelho: taxa ou buffer mudaram (troca no painel do driver, rota do iPad).
  void handleDeviceNotices() {
    const uint32_t rate = noticeRate.exchange(0, std::memory_order_acquire);
    if (rate == 0) return;
    const uint32_t buffer = noticeBuffer.load(std::memory_order_relaxed);
    if (rate != deviceInfo.sampleRate) {
      deviceInfo.sampleRate = rate;
      controlEmit(PV_EV_SAMPLE_RATE_CHANGED, rate);
      if (rate != kSampleRate) {
        controlEmit(PV_EV_ERROR, PV_ERR_FORMAT, "taxa de " + std::to_string(rate) + " Hz: o motor toca só 48000 Hz");
        Command stop{};
        stop.type = CommandType::Stop;
        engineCommands.push(stop);
      }
    }
    if (buffer != 0 && buffer != deviceInfo.bufferFrames) {
      deviceInfo.bufferFrames = buffer;
      missed.reset(kSampleRate, buffer);
      controlEmit(PV_EV_BUFFER_SIZE_CHANGED, buffer);
    }
  }

  // Janela de 10 s: CPU, memória e falhas do driver.
  void publishControlStats(bool newWindow) {
    ControlSnapshot c = controlStats.load();
    if (newWindow) {
      const playvs::CpuMeter::Window w = cpu.takeWindow();
      c.cpuMean = w.mean;
      c.cpuP99 = w.p99;
      c.cpuPeak = w.peak;
      c.privateBytes = playvs::processPrivateBytes();
      c.driverXruns = (device != nullptr && !deviceLost.load()) ? device->xruns() : -1;
    }
    c.missedCallbacks = missedCallbacks;
    c.droppedEvents = controlDroppedEvents;
    controlStats.store(c);
    if (newWindow) {
      logStats("stats");
      flushLog();
    }
  }

  // Aparelho sumiu: para o transporte guardando a posição e fecha fora desta linha com limite de
  // 2 s, porque um driver ASIO pode travar ao fechar (spec, Erros e casos-limite). O fechamento
  // roda na linha dona do aparelho, se houver (a linha de mensagens da JUCE no app); senão, numa
  // linha descartável.
  void onDeviceLost(const char* why) {
    if (deviceLost.exchange(true)) return;
    Command stop{};
    stop.type = CommandType::Stop;
    engineCommands.push(stop);
    controlEmit(PV_EV_DEVICE_LOST, 0, why);
    closeDeviceDetached();
  }

  void closeDeviceDetached() {
    if (device == nullptr) return;
    auto done = std::make_shared<std::atomic<bool>>(false);
    // shared_ptr porque std::function precisa ser copiável; o aparelho morre com a última cópia.
    auto owned = std::make_shared<std::unique_ptr<playvs::Device>>(std::move(device));
    std::function<void()> job = [owned, done] {
      if (*owned != nullptr) {
        (*owned)->stop();
        (*owned)->close();
        owned->reset();
      }
      done->store(true, std::memory_order_release);
    };
    const playvs::DeviceThreadPoster post = playvs::deviceThreadPoster();
    if (post == nullptr || !post(job)) std::thread(std::move(job)).detach();
    const auto deadline = std::chrono::steady_clock::now() + kCloseTimeout;
    while (!done->load(std::memory_order_acquire) && std::chrono::steady_clock::now() < deadline)
      std::this_thread::sleep_for(std::chrono::milliseconds(5));
    if (!done->load(std::memory_order_acquire)) controlEmit(PV_EV_ERROR, PV_ERR_DEVICE, "o driver não fechou em 2 s");
  }

  void controlLoop() {
    using steady = std::chrono::steady_clock;
    const auto start = steady::now();
    auto lastWindow = start;
    auto lastProgress = start;
    int64_t lastFrames = deviceFrames.load(std::memory_order_acquire);
    while (!controlStop.load(std::memory_order_acquire)) {
      std::this_thread::sleep_for(kControlPeriod);
      const auto now = steady::now();
      pumpEvents();
      handleDeviceNotices();
      if (!deviceLost.load()) {
        const int64_t frames = deviceFrames.load(std::memory_order_acquire);
        if (frames != lastFrames) {
          lastFrames = frames;
          lastProgress = now;
        }
        if (noticeError.exchange(false)) onDeviceLost("o driver avisou erro");
        else if (now - lastProgress > kDeviceLostAfter) onDeviceLost("sem callbacks por mais de 500 ms");
        else {
          const uint64_t n = missed.update(std::chrono::duration<double>(now - start).count(), frames);
          if (n > 0) {
            missedCallbacks += n;
            controlEmit(PV_EV_MISSED_CALLBACK, static_cast<int64_t>(n));
          }
        }
      }
      const bool window = now - lastWindow >= std::chrono::seconds(10);
      if (window) lastWindow = now;
      publishControlStats(window);
    }
    pumpEvents();
  }

  void applyDue(int64_t s) noexcept {
    // Aplica em ordem de carimbo; empates na ordem de chegada.
    for (;;) {
      std::size_t best = pendingCount;
      for (std::size_t k = 0; k < pendingCount; ++k)
        if (pending[k].at_sample <= s && (best == pendingCount || pending[k].at_sample < pending[best].at_sample))
          best = k;
      if (best == pendingCount) return;
      const Command c = pending[best];
      for (std::size_t k = best + 1; k < pendingCount; ++k) pending[k - 1] = pending[k];
      --pendingCount;
      apply(c, s);
    }
  }

  // ---------- Linha de disco (no dispositivo nulo, a do cliente antes de cada bloco) ----------

  void diskStep() {
    Playlist* p = published.load(std::memory_order_acquire);
    if (p != diskPlaylist) {
      diskPlaylist = p;
      diskAck.store(p != nullptr ? p->generation : 0, std::memory_order_release);
    }
    if (diskPlaylist != nullptr && !diskPaused.load(std::memory_order_relaxed))
      playvs::fillPlaylist(*diskPlaylist, clockMirror.load(std::memory_order_acquire));
  }

  // ---------- Linha de controle (no dispositivo nulo, a do cliente) ----------

  // Libera as listas antigas que o callback, a linha de disco e a de controle já largaram.
  void collectRetired() {
    const uint64_t acked = std::min({audioAck.load(std::memory_order_acquire), diskAck.load(std::memory_order_acquire),
                                     controlAck.load(std::memory_order_acquire)});
    std::erase_if(retired, [acked](const std::unique_ptr<Playlist>& p) { return p->generation < acked; });
  }

  std::string detailFor(const InternalEvent& e) const {
    const Playlist* p = controlPlaylist;
    if (p == nullptr || e.song < 0 || static_cast<std::size_t>(e.song) >= p->songs.size()) return {};
    const playvs::SongInfo& song = p->songs[static_cast<std::size_t>(e.song)];
    if (e.stem >= 0 && static_cast<std::size_t>(e.stem) < song.stems.size())
      return song.stems[static_cast<std::size_t>(e.stem)].id;
    return song.title;
  }

  void pumpDiskEvents(Playlist* p) {
    if (p == nullptr) return;
    playvs::DiskEvent d{};
    while (p->diskEvents.pop(d)) {
      pv_event out{};
      out.struct_size = sizeof(pv_event);
      out.type = d.type;
      out.clock_sample = d.clock_sample;
      out.wall_time_us = nowUtcMicros();
      std::memcpy(out.detail, d.detail, sizeof(out.detail));
      deliver(out);
    }
  }

  static const char* glitchName(int32_t kind) {
    switch (kind) {
      case 0: return "pulo de fase";
      case 1: return "amplitude mudou";
      case 2: return "amostra fora do tom";
      default: return "sinal sumiu";
    }
  }

  void pumpLoopbackNotices() {
    if (!loopbackActive) return;
    playvs::LoopbackNotice n{};
    while (loopback->notices().pop(n)) {
      pv_event out{};
      out.struct_size = sizeof(pv_event);
      out.clock_sample = n.position;
      out.wall_time_us = nowUtcMicros();
      const std::string input = "entrada " + std::to_string(config.loopback_input + 1);
      if (n.kind == playvs::LoopbackNotice::Glitch) {
        out.type = PV_EV_LOOPBACK_GLITCH;
        out.value = n.glitchKind;
        copyDetail(out.detail, glitchName(n.glitchKind));
      } else if (n.kind == playvs::LoopbackNotice::Failed) {
        out.type = PV_EV_ERROR;
        out.value = PV_ERR_DEVICE;
        copyDetail(out.detail, n.value < 0 ? "teste de retorno desligado: o chirp não chegou na " + input
                                           : "teste de retorno desligado: a latência variou " +
                                                 std::to_string(n.value) + " amostras entre 10 medidas");
      } else {
        continue;  // latência medida: vai para get_stats
      }
      deliver(out);
    }
  }

  // Papel da linha de controle: põe o horário e republica para o cliente.
  void pumpEvents() {
    InternalEvent e{};
    while (internalEvents.pop(e)) {
      pv_event out{};
      out.struct_size = sizeof(pv_event);
      out.type = e.type;
      out.clock_sample = e.clock_sample;
      out.wall_time_us = nowUtcMicros();
      out.value = e.value;
      copyDetail(out.detail, detailFor(e));
      deliver(out);
    }
    pumpDiskEvents(controlPlaylist);
    pumpLoopbackNotices();
    // Lista nova: a de controle adota depois de esvaziar os eventos da antiga, e confirma.
    Playlist* p = published.load(std::memory_order_acquire);
    if (p != controlPlaylist) {
      controlPlaylist = p;
      pumpDiskEvents(controlPlaylist);
      controlAck.store(p != nullptr ? p->generation : 0, std::memory_order_release);
    }
  }
};

namespace playvs::testing_hooks {

int64_t readyClockOfSong(const pv_engine* engine, int32_t song) {
  const Playlist* p = engine->clientPlaylist.get();
  if (p == nullptr || song < 0 || static_cast<std::size_t>(song) >= p->songs.size()) return -1;
  return p->readyClock[static_cast<std::size_t>(song)].load(std::memory_order_relaxed);
}

std::size_t reservedBytesPerStem(const pv_engine* engine) {
  const Playlist* p = engine->clientPlaylist.get();
  if (p == nullptr || p->maxStems == 0) return 0;
  return p->slots[0].stems[0].ring().reservedBytes();
}

void setDiskPaused(pv_engine* engine, bool paused) { engine->diskPaused.store(paused, std::memory_order_relaxed); }

bool flushToZeroSeenInCallback(const pv_engine* engine) { return engine->ftzSeen.load(std::memory_order_relaxed); }

void setNullDeviceSampleRate(pv_engine* engine, uint32_t rate) {
  engine->nullDeviceRate = rate;
  // Com o aparelho aberto, é o aviso de que ele recomeçou com outra taxa.
  if (engine->deviceOpen) engine->deviceStarting(rate, engine->config.buffer_frames);
}

}  // namespace playvs::testing_hooks

namespace playvs::diagnostics {

std::array<int32_t, 10> roundtripMeasures(const pv_engine* engine) {
  static_assert(playvs::LoopbackChecker::kChirps == 10);
  if (engine->loopback == nullptr) {
    std::array<int32_t, 10> none{};
    none.fill(-1);
    return none;
  }
  return engine->loopback->measures();
}

void logLine(pv_engine* engine, const std::string& json) { engine->log.line(json); }

}  // namespace playvs::diagnostics

extern "C" {

uint32_t pv_api_version(void) { return PV_API_VERSION; }

pv_result pv_engine_create(const pv_config* config, pv_engine** out_engine) {
  if (config == nullptr || out_engine == nullptr) return PV_ERR_INVALID_ARG;
  if (config->struct_size < sizeof(pv_config)) return PV_ERR_INVALID_ARG;
  if (config->sample_rate != kSampleRate) return PV_ERR_FORMAT;
  if (config->buffer_frames < 16 || config->buffer_frames > kMaxBlockFrames) return PV_ERR_INVALID_ARG;
  if (config->read_ahead_ms < 100 || config->read_ahead_ms > 60000) return PV_ERR_INVALID_ARG;
  if (config->device_type != PV_DEVICE_NULL && playvs::deviceFactory() == nullptr)
    return PV_ERR_DEVICE;  // nenhuma camada de dispositivo registrada (a JUCE fica fora do núcleo)
  auto* e = new (std::nothrow) pv_engine(*config);
  if (e == nullptr) return PV_ERR_STATE;
  if (config->device_name != nullptr) e->deviceName = config->device_name;
  if (config->log_path != nullptr) e->logPath = config->log_path;
  *out_engine = e;
  return PV_OK;
}

void pv_engine_destroy(pv_engine* engine) {
  if (engine == nullptr) return;
  if (engine->deviceOpen) pv_engine_close_device(engine);
  delete engine;
}

pv_result pv_engine_open_device(pv_engine* engine) {
  if (engine == nullptr) return PV_ERR_INVALID_ARG;
  if (engine->deviceOpen) return PV_ERR_STATE;
  auto localEvent = [engine](int32_t type, int64_t value, const std::string& detail) {
    pv_event ev{};
    ev.struct_size = sizeof(pv_event);
    ev.type = type;
    ev.clock_sample = engine->clock;
    ev.wall_time_us = nowUtcMicros();
    ev.value = value;
    copyDetail(ev.detail, detail);
    engine->clientLocalEvents.push_back(ev);
    engine->logEvent(ev);
    if (type == PV_EV_ERROR) engine->flushLog();  // a abertura pode parar aqui
  };
  engine->log.open(engine->logPath);

  playvs::DeviceInfo info;
  if (engine->config.device_type == PV_DEVICE_NULL) {
    info.name = "nulo";
    info.sampleRate = engine->nullDeviceRate;
    info.bufferFrames = engine->config.buffer_frames;
    info.maxBufferFrames = engine->config.buffer_frames;
    info.outputChannels = 2;
  } else {
    std::unique_ptr<playvs::Device> device = playvs::deviceFactory()(engine->config.device_type);
    if (device == nullptr) return PV_ERR_DEVICE;
    playvs::DeviceRequest req;
    req.type = engine->config.device_type;
    req.name = engine->deviceName;
    req.sampleRate = kSampleRate;
    req.bufferFrames = engine->config.buffer_frames;
    req.inputChannels = engine->config.loopback_input >= 0 ? engine->config.loopback_input + 1 : 0;
    req.outputChannels = 2;
    std::string error;
    const pv_result r = device->open(req, info, &error);
    if (r != PV_OK) {
      localEvent(PV_EV_ERROR, r, error);
      return r;
    }
    // Menos de 2 saídas, ou sem a entrada do teste de retorno: recusa e diz o que veio.
    if (info.outputChannels < 2 || info.inputChannels < req.inputChannels) {
      device->close();
      localEvent(PV_EV_ERROR, PV_ERR_DEVICE,
                 info.name + ": o sistema liberou " + std::to_string(info.outputChannels) + " saídas e " +
                     std::to_string(info.inputChannels) + " entradas");
      return PV_ERR_DEVICE;
    }
    engine->device = std::move(device);
  }
  if (info.sampleRate != kSampleRate) {
    // R13: taxa concedida diferente de 48 kHz não toca.
    if (engine->device != nullptr) {
      engine->device->close();
      engine->device.reset();
    }
    localEvent(PV_EV_SAMPLE_RATE_CHANGED, info.sampleRate, info.name);
    localEvent(PV_EV_ERROR, PV_ERR_FORMAT,
               info.name + ": taxa de " + std::to_string(info.sampleRate) + " Hz (o motor toca só 48000 Hz)");
    return PV_ERR_FORMAT;
  }

  engine->deviceInfo = info;
  engine->rateOk.store(true);
  engine->deviceLost.store(false);
  engine->noticeError.store(false);
  engine->noticeRate.store(0);
  engine->deviceOpen = true;
  localEvent(PV_EV_DEVICE_OPENED, info.bufferFrames, info.name);
  if (engine->log.enabled()) {
    const int64_t now = nowUtcMicros();
    const pv_config& c = engine->config;
    engine->log.line(
        "{\"type\":\"open\",\"utc\":" + playvs::jsonString(playvs::utcString(now)) + ",\"utc_us\":" +
        std::to_string(now) + ",\"engine_commit\":" + playvs::jsonString(PLAYVS_COMMIT) +
        ",\"api_version\":" + std::to_string(PV_API_VERSION) + ",\"device\":" + playvs::jsonString(info.name) +
        ",\"api\":" + playvs::jsonString(playvs::deviceTypeName(c.device_type)) +
        ",\"sample_rate_requested\":" + std::to_string(c.sample_rate) +
        ",\"sample_rate_granted\":" + std::to_string(info.sampleRate) +
        ",\"buffer_requested\":" + std::to_string(c.buffer_frames) +
        ",\"buffer_granted\":" + std::to_string(info.bufferFrames) +
        ",\"output_channels\":" + std::to_string(info.outputChannels) +
        ",\"input_channels\":" + std::to_string(info.inputChannels) +
        ",\"output_latency_frames\":" + std::to_string(info.outputLatencyFrames) +
        ",\"input_latency_frames\":" + std::to_string(info.inputLatencyFrames) +
        ",\"loopback_input\":" + std::to_string(c.loopback_input) +
        ",\"read_ahead_ms\":" + std::to_string(c.read_ahead_ms) + "}");
  }
  engine->flushLog();
  engine->publishAudioStats();
  engine->publishControlStats(false);

  if (engine->device != nullptr) {
    // Aparelho real: a linha de disco e a de controle começam antes do primeiro callback.
    engine->missed.reset(kSampleRate, info.bufferFrames);
    engine->deviceFrames.store(0);
    engine->diskThread.start([engine] { engine->diskStep(); });
    engine->controlStop.store(false);
    engine->controlThread = std::thread([engine] { engine->controlLoop(); });
    if (engine->config.loopback_input >= 0) {
      if (engine->loopback == nullptr) engine->loopback = std::make_unique<playvs::LoopbackChecker>();
      engine->loopback->prepare(true);
      engine->loopbackActive = true;
      engine->verifierStop.store(false);
      engine->verifierThread = std::thread([engine] {
        while (!engine->verifierStop.load(std::memory_order_acquire)) {
          std::this_thread::sleep_for(kControlPeriod);
          engine->loopback->step();
        }
      });
    }
    const pv_result r = engine->device->start(engine);
    if (r != PV_OK) {
      pv_engine_close_device(engine);
      localEvent(PV_EV_ERROR, r, info.name + ": o aparelho não começou");
      return r;
    }
  }
  return PV_OK;
}

pv_result pv_engine_close_device(pv_engine* engine) {
  if (engine == nullptr) return PV_ERR_INVALID_ARG;
  if (!engine->deviceOpen) return PV_ERR_STATE;
  if (engine->controlThread.joinable()) {
    engine->controlStop.store(true, std::memory_order_release);
    engine->controlThread.join();
  }
  if (engine->device != nullptr) {
    engine->device->stop();
    engine->device->close();
    engine->device.reset();
  }
  engine->diskThread.stop();
  if (engine->verifierThread.joinable()) {
    engine->verifierStop.store(true, std::memory_order_release);
    engine->verifierThread.join();
  }
  engine->deviceOpen = false;
  if (engine->deviceLost.exchange(false)) {
    // O comando de parar do motor pode não ter chegado ao callback antes do aparelho sumir.
    engine->transport = PV_TRANSPORT_STOPPED;
    engine->transportMirror.store(PV_TRANSPORT_STOPPED);
    engine->publishAudioStats();
  }
  // Sem callback nem linha de controle: o cliente assume os dois papéis daqui em diante.
  engine->pumpEvents();
  engine->loopbackActive = false;
  engine->logStats("close");
  engine->flushLog();
  engine->log.close();
  engine->collectRetired();
  return PV_OK;
}

pv_result pv_engine_set_playlist(pv_engine* engine, const char* const* manifest_paths, uint32_t count,
                                 int32_t repeat) {
  return pv_engine_set_playlist_at(engine, manifest_paths, count, repeat, 0);
}

pv_result pv_engine_set_playlist_at(pv_engine* engine, const char* const* manifest_paths, uint32_t count,
                                    int32_t repeat, int64_t start_sample) {
  if (engine == nullptr || manifest_paths == nullptr || count == 0 || start_sample < 0) return PV_ERR_INVALID_ARG;
  // Tocando ou preparando: recusa. O espelho vem do fim do último bloco.
  if (engine->transportMirror.load(std::memory_order_acquire) != PV_TRANSPORT_STOPPED) return PV_ERR_STATE;

  std::unique_ptr<Playlist> fresh;
  std::string error;
  const pv_result r = playvs::buildPlaylist(manifest_paths, count, repeat != 0, engine->readAheadFrames,
                                            engine->nextGeneration, fresh, &error, start_sample);
  if (r != PV_OK) {
    // O motivo vai para o cliente como evento ERROR, com o nome do arquivo.
    pv_event ev{};
    ev.struct_size = sizeof(pv_event);
    ev.type = PV_EV_ERROR;
    // O relógio pertence ao callback, que pode estar rodando: lê o espelho atômico.
    ev.clock_sample = engine->clockMirror.load(std::memory_order_acquire);
    ev.wall_time_us = nowUtcMicros();
    ev.value = r;
    copyDetail(ev.detail, error);
    engine->clientLocalEvents.push_back(ev);
    engine->logEvent(ev);
    return r;
  }
  ++engine->nextGeneration;

  engine->published.store(fresh.get(), std::memory_order_release);
  if (engine->clientPlaylist != nullptr) engine->retired.push_back(std::move(engine->clientPlaylist));
  engine->clientPlaylist = std::move(fresh);
  engine->songMirror.store(0, std::memory_order_release);  // a lista nova começa na primeira
  // Sem aparelho aberto não há callback: o cliente adota no lugar dele. No dispositivo nulo a
  // linha de disco é a do cliente, então adota aqui também.
  if (!engine->deviceOpen) engine->adoptPlaylist();
  if (!engine->diskThread.running()) engine->diskStep();
  if (!engine->controlThread.joinable()) engine->pumpEvents();
  engine->collectRetired();
  return PV_OK;
}

static pv_result enqueue(pv_engine* engine, const Command& c) {
  if (engine == nullptr) return PV_ERR_INVALID_ARG;
  if (c.at_sample < 0 && c.at_sample != PV_NOW) return PV_ERR_INVALID_ARG;
  return engine->commands.push(c) ? PV_OK : PV_ERR_QUEUE_FULL;
}

pv_result pv_engine_set_output_profile(pv_engine* engine, const pv_output_profile* profile) {
  if (profile == nullptr || profile->struct_size < sizeof(pv_output_profile)) return PV_ERR_INVALID_ARG;
  Command c{};
  c.type = CommandType::SetProfile;
  c.at_sample = PV_NOW;
  c.profile = *profile;
  for (int b = 0; b < PV_BUS_COUNT; ++b) c.bus_gain[b] = std::pow(10.0, profile->gain_db_for_bus[b] / 20.0);
  return enqueue(engine, c);
}

pv_result pv_engine_play(pv_engine* engine, int64_t at_sample) {
  if (engine != nullptr && !engine->rateOk.load(std::memory_order_acquire)) return PV_ERR_FORMAT;  // R13
  if (engine != nullptr && engine->deviceLost.load(std::memory_order_acquire)) return PV_ERR_DEVICE;
  Command c{};
  c.type = CommandType::Play;
  c.at_sample = at_sample;
  return enqueue(engine, c);
}

pv_result pv_engine_stop(pv_engine* engine, int64_t at_sample) {
  Command c{};
  c.type = CommandType::Stop;
  c.at_sample = at_sample;
  return enqueue(engine, c);
}

pv_result pv_engine_next_song(pv_engine* engine, int64_t at_sample) {
  if (engine == nullptr) return PV_ERR_INVALID_ARG;
  if (engine->clientPlaylist == nullptr) return PV_ERR_STATE;
  Command c{};
  c.type = CommandType::NextSong;
  c.at_sample = at_sample;
  return enqueue(engine, c);
}

pv_result pv_engine_set_jump(pv_engine* engine, int64_t from_frame, int64_t to_frame, int32_t repeat,
                             int64_t at_sample) {
  if (engine == nullptr || from_frame < 0 || to_frame < 0 || from_frame == to_frame) return PV_ERR_INVALID_ARG;
  const Playlist* p = engine->clientPlaylist.get();
  const int32_t song = engine->songMirror.load(std::memory_order_acquire);
  if (p == nullptr || song < 0 || static_cast<std::size_t>(song) >= p->songs.size()) return PV_ERR_STATE;
  const int64_t frames = p->songs[static_cast<std::size_t>(song)].frames;
  if (from_frame >= frames || to_frame >= frames) return PV_ERR_INVALID_ARG;
  Command c{};
  c.type = CommandType::SetJump;
  c.at_sample = at_sample;
  c.jump_from = from_frame;
  c.jump_to = to_frame;
  c.jump_repeat = repeat != 0 ? 1 : 0;
  return enqueue(engine, c);
}

pv_result pv_engine_fade_stop(pv_engine* engine, uint32_t duration_frames, int64_t at_sample) {
  if (engine == nullptr || duration_frames == 0) return PV_ERR_INVALID_ARG;
  Command c{};
  c.type = CommandType::FadeStop;
  c.at_sample = at_sample;
  c.fade_frames = duration_frames;
  return enqueue(engine, c);
}

pv_result pv_engine_clear_jump(pv_engine* engine, int64_t at_sample) {
  Command c{};
  c.type = CommandType::ClearJump;
  c.at_sample = at_sample;
  return enqueue(engine, c);
}

pv_result pv_engine_set_stem_gain(pv_engine* engine, const char* stem_id, float gain_db, int64_t at_sample) {
  if (engine == nullptr || stem_id == nullptr || !std::isfinite(gain_db)) return PV_ERR_INVALID_ARG;
  const Playlist* p = engine->clientPlaylist.get();
  const int32_t song = engine->songMirror.load(std::memory_order_acquire);
  if (p == nullptr || song < 0 || static_cast<std::size_t>(song) >= p->songs.size()) return PV_ERR_STATE;
  // O cliente traduz o id para o índice: o callback nunca procura texto.
  const auto& stems = p->songs[static_cast<std::size_t>(song)].stems;
  int32_t index = -1;
  for (std::size_t i = 0; i < stems.size(); ++i)
    if (stems[i].id == stem_id) index = static_cast<int32_t>(i);
  if (index < 0) return PV_ERR_INVALID_ARG;
  Command c{};
  c.type = CommandType::SetStemGain;
  c.at_sample = at_sample;
  c.song = song;
  c.stem = index;
  c.gain = std::pow(10.0, static_cast<double>(gain_db) / 20.0);
  return enqueue(engine, c);
}

pv_result pv_engine_pad_load(pv_engine* engine, int32_t layer, const char* utf8_wav_path, uint32_t fade_frames) {
  if (engine == nullptr || utf8_wav_path == nullptr || layer < 0 || layer >= kMaxPadLayers) return PV_ERR_INVALID_ARG;
  playvs::WavReader reader;
  pv_result rc = reader.open(utf8_wav_path);
  if (rc != PV_OK) return rc;
  const playvs::WavInfo info = reader.info();
  constexpr int64_t kMinFrames = 4800, kMaxFrames = 120LL * 48000;
  if (info.frames < kMinFrames) return PV_ERR_INVALID_ARG;
  if (info.frames > kMaxFrames) return PV_ERR_FORMAT;
  auto buf = std::make_unique<PadBuffer>();
  buf->data.resize(static_cast<std::size_t>(info.frames));
  std::vector<float> chunk(static_cast<std::size_t>(playvs::WavReader::kChunkFrames) * info.channels);
  int64_t done = 0;
  while (done < info.frames) {
    const auto want = static_cast<uint32_t>(std::min<int64_t>(playvs::WavReader::kChunkFrames, info.frames - done));
    uint32_t got = 0;
    rc = reader.read(chunk.data(), want, &got);
    if (rc != PV_OK) return rc;
    if (got == 0) break;
    for (uint32_t k = 0; k < got; ++k) {
      float v = chunk[static_cast<std::size_t>(k) * info.channels];
      if (info.channels == 2) v = 0.5f * (v + chunk[static_cast<std::size_t>(k) * 2 + 1]);
      buf->data[static_cast<std::size_t>(done) + k] = v;
    }
    done += got;
  }
  const auto li = static_cast<std::size_t>(layer);
  pv_engine::PadClient& pc = engine->padClient[li];
  // Libera os loops que o callback já largou: só quando ele aplicou tudo o que foi enviado.
  if (pc.sent == engine->padApplied[li].load(std::memory_order_acquire)) {
    const uint64_t cur = engine->padCurId[li].load(std::memory_order_acquire);
    const uint64_t old = engine->padOldId[li].load(std::memory_order_acquire);
    std::erase_if(pc.owned, [&](const std::unique_ptr<PadBuffer>& b) { return b->id != cur && b->id != old && b->id != pc.latest; });
  }
  buf->id = engine->nextPadId++;
  Command c{};
  c.type = CommandType::PadLoad;
  c.at_sample = PV_NOW;
  c.layer = layer;
  c.fade_frames = fade_frames;
  c.pad = buf.get();
  const pv_result q = enqueue(engine, c);
  if (q != PV_OK) return q;
  pc.latest = buf->id;
  ++pc.sent;
  pc.loaded = true;
  pc.owned.push_back(std::move(buf));
  return PV_OK;
}

pv_result pv_engine_pad_set(pv_engine* engine, int32_t layer, int32_t on, uint32_t fade_frames) {
  if (engine == nullptr || layer < 0 || layer >= kMaxPadLayers) return PV_ERR_INVALID_ARG;
  if (!engine->padClient[static_cast<std::size_t>(layer)].loaded) return PV_ERR_STATE;
  Command c{};
  c.type = CommandType::PadSet;
  c.at_sample = PV_NOW;
  c.layer = layer;
  c.on = on;
  c.fade_frames = fade_frames;
  return enqueue(engine, c);
}

pv_result pv_engine_pad_set_gain(pv_engine* engine, int32_t layer, float gain_db) {
  if (engine == nullptr || layer < 0 || layer >= kMaxPadLayers || !std::isfinite(gain_db)) return PV_ERR_INVALID_ARG;
  Command c{};
  c.type = CommandType::PadGain;
  c.at_sample = PV_NOW;
  c.layer = layer;
  c.gain = std::pow(10.0, static_cast<double>(gain_db) / 20.0);
  return enqueue(engine, c);
}

pv_result pv_engine_get_stats(const pv_engine* engine, pv_stats* out) {
  if (engine == nullptr || out == nullptr || out->struct_size < sizeof(pv_stats)) return PV_ERR_INVALID_ARG;
  // Instantâneos consistentes: um do callback e um da linha de controle (seqlock).
  const AudioSnapshot a = engine->audioStats.load();
  const ControlSnapshot c = engine->controlStats.load();
  pv_stats s{};
  s.struct_size = sizeof(pv_stats);
  s.sample_rate = engine->deviceOpen ? engine->deviceInfo.sampleRate : engine->config.sample_rate;
  s.buffer_frames = engine->deviceOpen ? engine->deviceInfo.bufferFrames : engine->config.buffer_frames;
  s.output_channels = engine->deviceOpen ? engine->deviceInfo.outputChannels : 0;
  s.input_channels = engine->deviceOpen ? engine->deviceInfo.inputChannels : 0;
  s.output_latency_frames = engine->deviceInfo.outputLatencyFrames;
  s.input_latency_frames = engine->deviceInfo.inputLatencyFrames;
  const bool lb = engine->loopback != nullptr && engine->config.loopback_input >= 0 && engine->config.device_type != PV_DEVICE_NULL;
  s.roundtrip_frames_measured = lb ? engine->loopback->roundtrip() : -1;
  s.loopback_glitches = lb ? engine->loopback->glitches() : 0;
  s.loopback_verifier_overruns = lb ? engine->loopback->overruns() : 0;
  // Aparelho perdido: o callback parou de rodar, então o transporte está parado na posição guardada.
  s.transport = engine->deviceLost.load(std::memory_order_acquire) ? PV_TRANSPORT_STOPPED : a.transport;
  s.song_index = a.song;
  s.clock_sample = a.clock;
  s.song_position_sample = a.songPosition;
  s.callbacks = a.callbacks;
  s.late_callbacks = a.lateCallbacks;
  s.missed_callbacks = c.missedCallbacks;
  s.disk_underruns = a.diskUnderruns;
  s.driver_xruns = c.driverXruns;
  s.clipped_samples[PV_BUS_CLICK] = a.clipped[PV_BUS_CLICK];
  s.clipped_samples[PV_BUS_BAND] = a.clipped[PV_BUS_BAND];
  s.late_commands = a.lateCommands;
  s.dropped_events = a.droppedEvents + c.droppedEvents;
  s.cpu_mean_10s = c.cpuMean;
  s.cpu_p99_10s = c.cpuP99;
  s.cpu_peak_10s = c.cpuPeak;
  s.cpu_peak_total = engine->cpu.peakTotal();
  s.private_bytes = c.privateBytes;
  *out = s;
  return PV_OK;
}

pv_result pv_engine_get_levels(const pv_engine* engine, pv_levels* out) {
  if (engine == nullptr || out == nullptr || out->struct_size < sizeof(pv_levels)) return PV_ERR_INVALID_ARG;
  const LevelsSnapshot l = engine->levels.load();
  pv_levels v{};
  v.struct_size = sizeof(pv_levels);
  v.song_index = l.song;
  v.stem_count = l.stemCount;
  for (std::size_t i = 0; i < PV_MAX_STEMS; ++i) {
    v.stem_peak[i] = l.stemPeak[i];
    v.stem_rms[i] = l.stemRms[i];
  }
  for (std::size_t b = 0; b < PV_BUS_COUNT; ++b) {
    v.bus_peak[b] = l.busPeak[b];
    v.bus_rms[b] = l.busRms[b];
  }
  *out = v;
  return PV_OK;
}

int32_t pv_engine_poll_event(pv_engine* engine, pv_event* out_event) {
  if (engine == nullptr || out_event == nullptr) return 0;
  if (!engine->clientLocalEvents.empty()) {
    *out_event = engine->clientLocalEvents.front();
    engine->clientLocalEvents.erase(engine->clientLocalEvents.begin());
    return 1;
  }
  return engine->clientEvents.pop(*out_event) ? 1 : 0;
}

pv_result pv_engine_render_offline(pv_engine* engine, float* const* out_channels, uint32_t num_channels,
                                   uint32_t num_frames) {
  if (engine == nullptr || out_channels == nullptr || num_channels == 0) return PV_ERR_INVALID_ARG;
  if (engine->config.device_type != PV_DEVICE_NULL || !engine->deviceOpen) return PV_ERR_STATE;
  // A linha do cliente faz o papel do callback, do disco e do controle.
  engine->handleDeviceNotices();
  if (!engine->rateOk.load()) {
    engine->pumpEvents();
    return PV_ERR_FORMAT;
  }
  const playvs::ScopedFlushToZero ftz;  // como no callback (R8); volta ao estado de antes no fim
  const uint32_t block = engine->config.buffer_frames;
  for (uint32_t done = 0; done < num_frames;) {
    const uint32_t n = std::min(block, num_frames - done);
    // Disco síncrono antes de cada bloco: a saída não depende do tempo (spec, Design: Disco).
    engine->diskStep();
    engine->timedBlock(out_channels, num_channels, done, n);
    done += n;
    if (engine->clock - engine->lastWindowClock >= kStatsWindowFrames) {
      engine->lastWindowClock = engine->clock;
      engine->publishControlStats(true);
    }
  }
  engine->publishControlStats(false);
  engine->pumpEvents();
  engine->collectRetired();
  return PV_OK;
}

const char* pv_result_name(pv_result result) {
  switch (result) {
    case PV_OK: return "PV_OK";
    case PV_ERR_INVALID_ARG: return "PV_ERR_INVALID_ARG";
    case PV_ERR_STATE: return "PV_ERR_STATE";
    case PV_ERR_DEVICE: return "PV_ERR_DEVICE";
    case PV_ERR_FORMAT: return "PV_ERR_FORMAT";
    case PV_ERR_IO: return "PV_ERR_IO";
    case PV_ERR_QUEUE_FULL: return "PV_ERR_QUEUE_FULL";
  }
  return "PV_ERR_UNKNOWN";
}

}  // extern "C"
