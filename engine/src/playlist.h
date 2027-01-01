// Lista de músicas e linha de disco (spec 0002, R1, R2 e Design: Disco e Memória).
//
// Uma lista tem dois lugares de música: o da atual e o da próxima. Cada lugar tem um leitor de
// WAV e um buffer circular de read_ahead_ms por stem, para o maior número de stems da lista.
// Tudo é alocado e zerado em buildPlaylist, na linha do cliente.
//
// Quem mexe em quê:
// - O estado de cada lugar passa por Free -> Loading -> Ready (linha de disco) e
//   Ready -> Active -> Done (callback). Done volta a Loading pela linha de disco.
// - Os leitores de WAV, a posição de escrita dos buffers e a fila de eventos do disco são da
//   linha de disco. A posição de leitura dos buffers e o "lugar atual" são do callback.
// - A linha de disco começa a próxima música 10 s antes do fim da atual, ou na hora se o
//   callback pediu next_song.
#pragma once
#include <array>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include "manifest.h"
#include "playvs/engine.h"
#include "seqlock.h"
#include "spsc_queue.h"
#include "stem_ring.h"
#include "wav_reader.h"

namespace playvs {

// Copia [text] para o campo detail (tamanho fixo). Se não cabe, guarda o FIM, com "..." na frente:
// nas mensagens "caminho: motivo" o motivo fica no fim, e o caminho longo do iPad o escondia.
template <std::size_t N>
inline void copyDetailTail(char (&dst)[N], const std::string& text) {
  std::size_t from = 0;
  std::size_t n = text.size();
  std::size_t prefix = 0;
  if (n > N - 1) {
    prefix = 3;
    from = n - (N - 1 - prefix);
    while (from < n && (static_cast<unsigned char>(text[from]) & 0xC0) == 0x80) ++from;  // não corta UTF-8 no meio
    n = n - from;
    dst[0] = dst[1] = dst[2] = '.';
  }
  for (std::size_t i = 0; i < n; ++i) dst[prefix + i] = text[from + i];
  dst[prefix + n] = '\0';
}

inline constexpr int64_t kLoadNextBeforeEndFrames = 10 * 48000;  // R2: 10 s antes do fim
inline constexpr std::size_t kDiskEventQueueSize = 256;

struct StemInfo {
  std::string id;
  std::string path;  // UTF-8
  uint32_t channels = 1;
  int32_t bus = PV_BUS_BAND;
  double gain = 1.0;  // linear, calculado em double fora do callback
};

struct SongInfo {
  std::string title;
  std::vector<StemInfo> stems;
  int64_t frames = 0;  // a música dura o stem mais longo, ou até o fim marcado (spec 0004, R37)
};

enum class SlotState : int32_t { Free = 0, Loading = 1, Ready = 2, Active = 3, Done = 4 };

// Pulo programado (loop e troca de seção): quando a posição da música chegar a `from`, o callback
// continua em `to`. `gen` muda a cada alteração; o disco prepara o buffer reserva de cada stem
// com o áudio a partir de `to` e só então publica `altGen == gen`, e o callback só pula assim.
struct JumpPlan {
  int64_t from;  // -1 = nenhum pulo
  int64_t to;
  int32_t repeat;
  int32_t song;
  uint32_t gen;
  uint32_t pad;
};

struct StemStream {
  // Dois buffers por stem: o ativo (lido pelo callback) e o reserva (preparado pelo disco para o
  // próximo pulo). O callback troca os papéis na amostra do pulo.
  StemRing rings[2];
  WavReader readers[2];  // só a linha de disco; o [1] abre na primeira preparação de pulo
  std::atomic<int32_t> active{0};
  bool altOpen = false;  // só a linha de disco
  StemRing& ring() noexcept { return rings[active.load(std::memory_order_acquire) & 1]; }
  const StemRing& ring() const noexcept { return rings[active.load(std::memory_order_acquire) & 1]; }
  WavReader& reader() noexcept { return readers[active.load(std::memory_order_acquire) & 1]; }
  bool failed = false;  // só a linha de disco; erro de leitura: o resto do stem sai em silêncio
  // Escritos pela linha de disco antes de publicar Loading; lidos pelo callback depois.
  double gain = 1.0;
  int32_t bus = PV_BUS_BAND;
};

struct SongSlot {
  std::atomic<int32_t> state{static_cast<int32_t>(SlotState::Free)};
  // Escritos pela linha de disco antes de publicar Loading; lidos pelo callback depois.
  int32_t song = -1;
  uint32_t stemCount = 0;
  int64_t frames = 0;
  std::unique_ptr<StemStream[]> stems;
  // Posição da música publicada pelo callback, para o disco saber quanto falta.
  std::atomic<int64_t> playPosition{0};
  // Pulo para o qual o buffer reserva está pronto (JumpPlan::gen); só o disco escreve.
  std::atomic<uint32_t> altGen{0};
  uint32_t altTriedGen = 0;  // só o disco: última geração já preparada (ou tentada)
};

// Evento gerado pela linha de disco (ERROR de leitura); o controle põe o horário.
struct DiskEvent {
  int32_t type;
  int64_t clock_sample;
  char detail[128];
};

struct Playlist {
  uint64_t generation = 0;
  bool repeat = false;
  uint32_t readAheadFrames = 0;
  uint32_t maxStems = 0;
  // Onde a primeira música começa (set_playlist_at). Escrito antes de publicar a lista.
  int64_t startFrame = 0;
  std::vector<SongInfo> songs;
  std::array<SongSlot, 2> slots;
  std::atomic<int32_t> currentSlot{0};      // do callback
  std::atomic<bool> nextRequested{false};   // callback pede a próxima já (next_song)
  Seqlock<JumpPlan> jump;  // escrito pelo callback, lido pelo disco
  std::unique_ptr<std::atomic<int64_t>[]> readyClock;  // por música: clock em que ficou pronta
  SpscQueue<DiskEvent> diskEvents{kDiskEventQueueSize};  // disco -> controle

  // Só a linha de disco.
  std::unique_ptr<float[]> scratchInterleaved;
  std::unique_ptr<float[]> scratchMono;

  // A linha de disco completa um buffer quando ele cai abaixo disto (75%).
  uint32_t lowWaterFrames() const { return readAheadFrames - readAheadFrames / 4; }

  int32_t nextSongAfter(int32_t song) const {
    if (song + 1 < static_cast<int32_t>(songs.size())) return song + 1;
    return repeat ? 0 : -1;
  }
};

// Linha do cliente: lê os manifestos, confere os WAVs, aloca e zera tudo, e carrega a primeira
// música no lugar 0 a partir de startFrame (pronta para tocar). Em erro, *error diz o motivo e o
// arquivo. startFrame fora da primeira música (negativo ou >= duração) é PV_ERR_INVALID_ARG.
pv_result buildPlaylist(const char* const* manifestPaths, uint32_t count, bool repeat, uint32_t readAheadFrames,
                        uint64_t generation, std::unique_ptr<Playlist>& out, std::string* error,
                        int64_t startFrame = 0);

// Um passo da linha de disco: completa os buffers abaixo de 75% (atual antes da próxima) e
// carrega a próxima quando for a hora. clockNow só serve para marcar readyClock.
// Com o dispositivo nulo roda na linha do cliente antes de cada bloco.
void fillPlaylist(Playlist& p, int64_t clockNow);

// Linha de disco de verdade: chama work() a cada 10 ms até stop(). Usada com aparelho real.
class DiskThread {
 public:
  DiskThread() = default;
  DiskThread(const DiskThread&) = delete;
  DiskThread& operator=(const DiskThread&) = delete;
  ~DiskThread() { stop(); }

  void start(std::function<void()> work, std::chrono::milliseconds period = std::chrono::milliseconds(10));
  void stop();
  bool running() const { return thread_.joinable(); }

 private:
  std::thread thread_;
  std::atomic<bool> stop_{false};
};

}  // namespace playvs
