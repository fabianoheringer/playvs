// Motor (spec 0002). Hoje: dispositivo nulo, lista de músicas lida do disco com buffers de
// 2 s por stem (playlist.h), transporte play/stop/next_song com carimbo em amostras, corte seco
// entre músicas, soma por bus, roteamento por perfil e contagem de corte.
// Ainda falta (fase 1): ganho por stem com rampa, camada de dispositivo JUCE (ASIO, WASAPI,
// iOS) com a linha de disco própria, log JSON Lines e teste de retorno.
#include "playvs/engine.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstring>
#include <limits>
#include <memory>
#include <new>
#include <string>
#include <vector>

#include "engine_internal.h"
#include "playlist.h"
#include "spsc_queue.h"

// Marca o caminho do callback para o RealtimeSanitizer (LLVM 20+). Em outros compiladores some.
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

enum class CommandType : int32_t { Play, Stop, NextSong, SetStemGain, SetProfile };

struct Command {
  CommandType type;
  int64_t at_sample;
  pv_output_profile profile;
  double bus_gain[PV_BUS_COUNT];  // convertido de dB fora do callback
  int32_t song;                   // SetStemGain: música para a qual o cliente traduziu o id
  int32_t stem;                   // SetStemGain: índice do stem nessa música
  double gain;                    // SetStemGain: linear, convertido de dB fora do callback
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
  const std::size_t n = std::min(text.size(), sizeof(dst) - 1);
  std::memcpy(dst, text.data(), n);
  dst[n] = '\0';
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

}  // namespace

struct pv_engine {
  explicit pv_engine(const pv_config& c)
      : config(c), commands(kCommandQueueSize), internalEvents(kEventQueueSize),
        clientEvents(kEventQueueSize), stemScratch(std::make_unique<float[]>(kMaxBlockFrames)),
        busAcc(std::make_unique<double[]>(static_cast<std::size_t>(PV_BUS_COUNT) * kMaxBlockFrames)) {
    config.device_name = nullptr;  // o motor não guarda ponteiros de quem chamou
    config.log_path = nullptr;
    readAheadFrames = static_cast<uint32_t>(static_cast<uint64_t>(kSampleRate) * c.read_ahead_ms / 1000);
    profile = defaultProfile();
    busGain.fill(1.0);
    underrunActive.fill(false);
  }

  pv_config config;
  uint32_t readAheadFrames = 0;
  bool deviceOpen = false;

  playvs::SpscQueue<Command> commands;          // cliente -> áudio
  playvs::SpscQueue<InternalEvent> internalEvents;  // áudio -> controle
  playvs::SpscQueue<pv_event> clientEvents;     // controle -> cliente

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
  std::array<StemGain, playvs::kMaxStemsPerSong> stemGain{};
  std::unique_ptr<float[]> stemScratch;  // um stem, um trecho
  std::unique_ptr<double[]> busAcc;      // soma por bus, um trecho

  // Espelhos para a linha do cliente (o callback escreve no fim de cada bloco).
  std::atomic<int32_t> transportMirror{PV_TRANSPORT_STOPPED};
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
    songMirror.store(c->song, std::memory_order_release);
  }

  // Lista nova publicada pelo cliente (só com o transporte parado): começa do zero.
  void adoptPlaylist() noexcept {
    Playlist* p = published.load(std::memory_order_acquire);
    if (p == audioPlaylist) return;
    audioPlaylist = p;
    transport = PV_TRANSPORT_STOPPED;
    waitingNext = false;
    playlistEnded = false;
    songPosition = 0;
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
      if (static_cast<int64_t>(c->stems[i].ring.readable()) < need) return false;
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
    o.playPosition.store(0, std::memory_order_release);
    underrunActive.fill(false);
    resetGains();
    waitingNext = false;
    if (transport != PV_TRANSPORT_STOPPED) startPlaying(at);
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
        resolvePending(at);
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
      case CommandType::SetProfile:
        profile = c.profile;
        busGain = {c.bus_gain[PV_BUS_CLICK], c.bus_gain[PV_BUS_BAND]};
        break;
    }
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
      const uint32_t missing = s.ring.read(tmp, n);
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
      if (!g.ramping || g.start + kRampFrames <= at) {
        g.ramping = false;
        const double gain = g.to;
        for (uint32_t k = 0; k < n; ++k) a[k] += static_cast<double>(tmp[k]) * gain;
      } else {
        for (uint32_t k = 0; k < n; ++k) a[k] += static_cast<double>(tmp[k]) * g.at(at + k);
      }
    }
    for (std::size_t b = 0; b < PV_BUS_COUNT; ++b) {
      const int32_t ch = profile.channel_for_bus[b];
      if (ch < 0 || static_cast<uint32_t>(ch) >= numChannels) continue;
      const double* a = acc + b * kMaxBlockFrames;
      float* dst = out[ch] + offset;
      for (uint32_t k = 0; k < n; ++k) {
        double v = a[k] * busGain[b];
        if (v > 1.0 || v < -1.0) {
          ++clipped[b];
          v = std::clamp(v, -1.0, 1.0);
        }
        dst[k] += static_cast<float>(v);
      }
    }
    songPosition += n;
  }

  // Equivale a um callback do aparelho: nunca aloca, nunca trava.
  void processBlock(float* const* out, uint32_t numChannels, uint32_t offset, uint32_t frames) noexcept PV_REALTIME {
    ++callbacks;
    const int64_t blockStart = clock;
    adoptPlaylist();

    Command c{};
    while (commands.pop(c)) {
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
        const int64_t left = currentSlot()->frames - songPosition;
        if (left < static_cast<int64_t>(n)) n = static_cast<uint32_t>(left);
        mixSegment(out, numChannels, offset + i, n, s);
      }
      i += n;
      if (transport == PV_TRANSPORT_PLAYING && songPosition >= currentSlot()->frames) endOfSong(blockStart + i);
    }
    clock += frames;
    if (SongSlot* cur = currentSlot()) {
      cur->playPosition.store(songPosition, std::memory_order_release);
      songMirror.store(cur->song, std::memory_order_release);
    }
    transportMirror.store(transport, std::memory_order_release);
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
    if (diskPlaylist != nullptr && !diskPaused.load(std::memory_order_relaxed)) playvs::fillPlaylist(*diskPlaylist, clock);
  }

  // ---------- Linha de controle (no dispositivo nulo, a do cliente) ----------

  // Libera as listas antigas que o callback e a linha de disco já largaram.
  void collectRetired() {
    const uint64_t acked = std::min(audioAck.load(std::memory_order_acquire), diskAck.load(std::memory_order_acquire));
    std::erase_if(retired, [acked](const std::unique_ptr<Playlist>& p) { return p->generation < acked; });
  }

  std::string detailFor(const InternalEvent& e) const {
    const Playlist* p = clientPlaylist.get();
    if (p == nullptr || e.song < 0 || static_cast<std::size_t>(e.song) >= p->songs.size()) return {};
    const playvs::SongInfo& song = p->songs[static_cast<std::size_t>(e.song)];
    if (e.stem >= 0 && static_cast<std::size_t>(e.stem) < song.stems.size())
      return song.stems[static_cast<std::size_t>(e.stem)].id;
    return song.title;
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
      if (!clientEvents.push(out)) ++droppedEvents;
    }
    if (clientPlaylist != nullptr) {
      playvs::DiskEvent d{};
      while (clientPlaylist->diskEvents.pop(d)) {
        pv_event out{};
        out.struct_size = sizeof(pv_event);
        out.type = d.type;
        out.clock_sample = d.clock_sample;
        out.wall_time_us = nowUtcMicros();
        std::memcpy(out.detail, d.detail, sizeof(out.detail));
        if (!clientEvents.push(out)) ++droppedEvents;
      }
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
  return p->slots[0].stems[0].ring.reservedBytes();
}

void setDiskPaused(pv_engine* engine, bool paused) { engine->diskPaused.store(paused, std::memory_order_relaxed); }

}  // namespace playvs::testing_hooks

extern "C" {

uint32_t pv_api_version(void) { return PV_API_VERSION; }

pv_result pv_engine_create(const pv_config* config, pv_engine** out_engine) {
  if (config == nullptr || out_engine == nullptr) return PV_ERR_INVALID_ARG;
  if (config->struct_size < sizeof(pv_config)) return PV_ERR_INVALID_ARG;
  if (config->sample_rate != kSampleRate) return PV_ERR_FORMAT;
  if (config->buffer_frames < 16 || config->buffer_frames > 4096) return PV_ERR_INVALID_ARG;
  if (config->device_type != PV_DEVICE_NULL) return PV_ERR_DEVICE;  // camada JUCE ainda não existe
  auto* e = new (std::nothrow) pv_engine(*config);
  if (e == nullptr) return PV_ERR_STATE;
  *out_engine = e;
  return PV_OK;
}

void pv_engine_destroy(pv_engine* engine) { delete engine; }

pv_result pv_engine_open_device(pv_engine* engine) {
  if (engine == nullptr) return PV_ERR_INVALID_ARG;
  if (engine->deviceOpen) return PV_ERR_STATE;
  engine->deviceOpen = true;
  engine->emit(PV_EV_DEVICE_OPENED, engine->clock);
  engine->pumpEvents();
  return PV_OK;
}

pv_result pv_engine_close_device(pv_engine* engine) {
  if (engine == nullptr) return PV_ERR_INVALID_ARG;
  if (!engine->deviceOpen) return PV_ERR_STATE;
  engine->deviceOpen = false;
  return PV_OK;
}

pv_result pv_engine_set_playlist(pv_engine* engine, const char* const* manifest_paths, uint32_t count,
                                 int32_t repeat) {
  if (engine == nullptr || manifest_paths == nullptr || count == 0) return PV_ERR_INVALID_ARG;
  // Tocando ou preparando: recusa. O espelho vem do fim do último bloco.
  if (engine->transportMirror.load(std::memory_order_acquire) != PV_TRANSPORT_STOPPED) return PV_ERR_STATE;

  std::unique_ptr<Playlist> fresh;
  std::string error;
  const pv_result r = playvs::buildPlaylist(manifest_paths, count, repeat != 0, engine->readAheadFrames,
                                            engine->nextGeneration, fresh, &error);
  if (r != PV_OK) {
    // O motivo vai para o cliente como evento ERROR, com o nome do arquivo.
    pv_event ev{};
    ev.struct_size = sizeof(pv_event);
    ev.type = PV_EV_ERROR;
    ev.clock_sample = engine->clock;
    ev.wall_time_us = nowUtcMicros();
    ev.value = r;
    copyDetail(ev.detail, error);
    if (!engine->clientEvents.push(ev)) ++engine->droppedEvents;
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
  if (engine->config.device_type == PV_DEVICE_NULL) engine->diskStep();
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

pv_result pv_engine_get_stats(const pv_engine* engine, pv_stats* out) {
  if (engine == nullptr || out == nullptr || out->struct_size < sizeof(pv_stats)) return PV_ERR_INVALID_ARG;
  // Com o dispositivo nulo tudo roda na linha do cliente; com aparelho real vira seqlock.
  pv_stats s{};
  s.struct_size = sizeof(pv_stats);
  s.sample_rate = engine->config.sample_rate;
  s.buffer_frames = engine->config.buffer_frames;
  s.output_channels = 2;
  s.input_channels = 0;
  s.roundtrip_frames_measured = -1;
  s.transport = engine->transport;
  const SongSlot* cur = engine->audioPlaylist != nullptr
                           ? &engine->audioPlaylist->slots[static_cast<std::size_t>(
                                 engine->audioPlaylist->currentSlot.load(std::memory_order_relaxed))]
                           : nullptr;
  s.song_index = cur != nullptr ? cur->song : -1;
  s.clock_sample = engine->clock;
  s.song_position_sample = engine->songPosition;
  s.callbacks = engine->callbacks;
  s.disk_underruns = engine->diskUnderruns;
  s.driver_xruns = -1;
  s.clipped_samples[PV_BUS_CLICK] = engine->clipped[PV_BUS_CLICK];
  s.clipped_samples[PV_BUS_BAND] = engine->clipped[PV_BUS_BAND];
  s.late_commands = engine->lateCommands;
  s.dropped_events = engine->droppedEvents;
  *out = s;
  return PV_OK;
}

int32_t pv_engine_poll_event(pv_engine* engine, pv_event* out_event) {
  if (engine == nullptr || out_event == nullptr) return 0;
  return engine->clientEvents.pop(*out_event) ? 1 : 0;
}

pv_result pv_engine_render_offline(pv_engine* engine, float* const* out_channels, uint32_t num_channels,
                                   uint32_t num_frames) {
  if (engine == nullptr || out_channels == nullptr || num_channels == 0) return PV_ERR_INVALID_ARG;
  if (engine->config.device_type != PV_DEVICE_NULL || !engine->deviceOpen) return PV_ERR_STATE;
  const uint32_t block = engine->config.buffer_frames;
  for (uint32_t done = 0; done < num_frames;) {
    const uint32_t n = std::min(block, num_frames - done);
    // Disco síncrono antes de cada bloco: a saída não depende do tempo (spec, Design: Disco).
    engine->diskStep();
    engine->processBlock(out_channels, num_channels, done, n);
    done += n;
  }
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
