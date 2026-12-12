// Esqueleto do motor (spec 0002). Hoje: dispositivo nulo, transporte play/stop com carimbo
// em amostras, click e tom de banda sintéticos, roteamento por perfil e contagem de corte.
// O leitor de WAV já existe (wav_reader.h), mas ainda não está ligado ao motor.
// Ainda falta (fase 1): linha de disco, lista de músicas, ganho por stem,
// camada de dispositivo JUCE (ASIO, WASAPI, iOS), log JSON Lines e teste de retorno.
#include "playvs/engine.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstring>
#include <new>
#include <numbers>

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

// Sinais sintéticos: as fases saem da posição absoluta em amostras, então o resultado
// não depende do tamanho do bloco (R10).
constexpr int64_t kBeatSamples = 24000;   // 120 BPM a 48 kHz
constexpr int64_t kClickSamples = 480;    // 10 ms
constexpr double kClickHz = 1000.0;
constexpr double kClickAmp = 0.5;
constexpr double kBandHz = 220.0;         // ciclos inteiros por segundo: período exato de 48000
constexpr double kBandAmp = 0.25;

enum class CommandType : int32_t { Play, Stop, SetProfile };

struct Command {
  CommandType type;
  int64_t at_sample;
  pv_output_profile profile;
  double bus_gain[PV_BUS_COUNT];  // convertido de dB fora do callback
};

struct InternalEvent {
  int32_t type;
  int64_t clock_sample;
  int64_t value;
};

double clickSample(int64_t pos) {
  const int64_t k = pos % kBeatSamples;
  if (k >= kClickSamples) return 0.0;
  const double env = 1.0 - static_cast<double>(k) / static_cast<double>(kClickSamples);
  return kClickAmp * env *
         std::sin(2.0 * std::numbers::pi * kClickHz * static_cast<double>(k) / kSampleRate);
}

double bandSample(int64_t pos) {
  const int64_t k = pos % kSampleRate;
  return kBandAmp * std::sin(2.0 * std::numbers::pi * kBandHz * static_cast<double>(k) / kSampleRate);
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
        clientEvents(kEventQueueSize) {
    config.device_name = nullptr;  // o motor não guarda ponteiros de quem chamou
    config.log_path = nullptr;
    profile = defaultProfile();
    busGain.fill(1.0);
  }

  pv_config config;
  bool deviceOpen = false;

  playvs::SpscQueue<Command> commands;          // cliente -> áudio
  playvs::SpscQueue<InternalEvent> internalEvents;  // áudio -> controle
  playvs::SpscQueue<pv_event> clientEvents;     // controle -> cliente

  // Estado do lado do áudio.
  std::array<Command, kPendingCommands> pending{};
  std::size_t pendingCount = 0;
  pv_output_profile profile{};
  std::array<double, PV_BUS_COUNT> busGain{};
  int32_t transport = PV_TRANSPORT_STOPPED;
  int64_t clock = 0;
  int64_t songPosition = 0;

  // Contadores.
  uint64_t callbacks = 0;
  uint64_t lateCommands = 0;
  uint64_t droppedEvents = 0;
  uint64_t droppedCommands = 0;
  std::array<uint64_t, PV_BUS_COUNT> clipped{};

  void emit(int32_t type, int64_t at, int64_t value = 0) noexcept {
    if (!internalEvents.push(InternalEvent{type, at, value})) ++droppedEvents;
  }

  void apply(const Command& c, int64_t at) noexcept {
    switch (c.type) {
      case CommandType::Play:
        if (transport != PV_TRANSPORT_PLAYING) {
          transport = PV_TRANSPORT_PLAYING;
          emit(PV_EV_SONG_STARTED, at, songPosition);
        }
        break;
      case CommandType::Stop:
        transport = PV_TRANSPORT_STOPPED;
        break;
      case CommandType::SetProfile:
        profile = c.profile;
        busGain = {c.bus_gain[PV_BUS_CLICK], c.bus_gain[PV_BUS_BAND]};
        break;
    }
  }

  // Equivale a um callback do aparelho: nunca aloca, nunca trava.
  void processBlock(float* const* out, uint32_t numChannels, uint32_t offset, uint32_t frames) noexcept PV_REALTIME {
    ++callbacks;
    const int64_t blockStart = clock;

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

    for (uint32_t i = 0; i < frames; ++i) {
      const int64_t s = blockStart + i;
      if (pendingCount > 0) applyDue(s);

      if (transport == PV_TRANSPORT_PLAYING) {
        const std::array<double, PV_BUS_COUNT> bus{clickSample(songPosition) * busGain[PV_BUS_CLICK],
                                                    bandSample(songPosition) * busGain[PV_BUS_BAND]};
        for (std::size_t b = 0; b < PV_BUS_COUNT; ++b) {
          const int32_t ch = profile.channel_for_bus[b];
          if (ch < 0 || static_cast<uint32_t>(ch) >= numChannels) continue;
          double v = bus[b];
          if (v > 1.0 || v < -1.0) {
            ++clipped[b];
            v = std::clamp(v, -1.0, 1.0);
          }
          out[ch][offset + i] += static_cast<float>(v);
        }
        ++songPosition;
      }
    }
    clock += frames;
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

  // Papel da linha de controle: põe o horário e republica para o cliente.
  void pumpEvents() noexcept {
    InternalEvent e{};
    while (internalEvents.pop(e)) {
      pv_event out{};
      out.struct_size = sizeof(pv_event);
      out.type = e.type;
      out.clock_sample = e.clock_sample;
      out.wall_time_us = nowUtcMicros();
      out.value = e.value;
      if (!clientEvents.push(out)) ++droppedEvents;
    }
  }
};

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
                                 int32_t /*repeat*/) {
  if (engine == nullptr || (count > 0 && manifest_paths == nullptr)) return PV_ERR_INVALID_ARG;
  return PV_ERR_STATE;  // leitor de WAV e linha de disco: próximo passo da fase 1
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

pv_result pv_engine_next_song(pv_engine* engine, int64_t /*at_sample*/) {
  return engine == nullptr ? PV_ERR_INVALID_ARG : PV_ERR_STATE;  // depende da lista de músicas
}

pv_result pv_engine_set_stem_gain(pv_engine* engine, const char* stem_id, float /*gain_db*/,
                                  int64_t /*at_sample*/) {
  if (engine == nullptr || stem_id == nullptr) return PV_ERR_INVALID_ARG;
  return PV_ERR_STATE;  // depende dos stems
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
  s.song_index = 0;
  s.clock_sample = engine->clock;
  s.song_position_sample = engine->songPosition;
  s.callbacks = engine->callbacks;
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
    engine->processBlock(out_channels, num_channels, done, n);
    done += n;
  }
  engine->pumpEvents();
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
