#include "playlist.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace playvs {

namespace {

pv_result setError(std::string* error, pv_result code, const std::string& why) {
  if (error != nullptr) *error = why;
  return code;
}

void pushDiskError(Playlist& p, int64_t clock, const std::string& what) {
  DiskEvent ev{};
  ev.type = PV_EV_ERROR;
  ev.clock_sample = clock;
  const std::size_t n = std::min(what.size(), sizeof(ev.detail) - 1);
  std::memcpy(ev.detail, what.data(), n);
  ev.detail[n] = '\0';
  p.diskEvents.push(ev);  // fila cheia: o evento se perde, a música não para
}

SlotState stateOf(const SongSlot& s) { return static_cast<SlotState>(s.state.load(std::memory_order_acquire)); }
void setState(SongSlot& s, SlotState st) { s.state.store(static_cast<int32_t>(st), std::memory_order_release); }

// Põe a música `song` num lugar livre e abre os leitores a partir de `start` (0, salvo a primeira
// música de set_playlist_at). Só a linha de disco (ou o cliente, antes de publicar a lista).
void assignSlot(Playlist& p, SongSlot& slot, int32_t song, int64_t clock, int64_t start = 0) {
  const SongInfo& info = p.songs[static_cast<std::size_t>(song)];
  slot.song = song;
  slot.stemCount = static_cast<uint32_t>(info.stems.size());
  slot.frames = info.frames;
  slot.playPosition.store(start, std::memory_order_relaxed);
  slot.altGen.store(0, std::memory_order_relaxed);
  slot.altTriedGen = 0;
  for (uint32_t i = 0; i < slot.stemCount; ++i) {
    StemStream& st = slot.stems[i];
    const StemInfo& si = info.stems[i];
    st.active.store(0, std::memory_order_release);
    st.rings[0].reset(start);
    st.rings[1].reset(start);
    st.readers[1].close();
    st.altOpen = false;
    st.gain = si.gain;
    st.bus = si.bus;
    st.failed = false;
    if (st.readers[0].open(si.path.c_str()) != PV_OK || st.readers[0].info().channels != si.channels) {
      // O arquivo mudou depois de set_playlist: o stem sai em silêncio e a música segue.
      st.failed = true;
      pushDiskError(p, clock, si.id + ": " + st.readers[0].error());
    } else if (start > 0 && st.readers[0].seek(std::min<int64_t>(start, st.readers[0].info().frames)) != PV_OK) {
      // Stem mais curto que a posição: fica no fim dele e sai em silêncio, como no fim normal.
      st.failed = true;
      pushDiskError(p, clock, si.id + ": " + st.readers[0].error());
    }
  }
  setState(slot, SlotState::Loading);
}

// Escreve em `ring` o que o leitor `reader` tem a partir da posição de escrita, até encher o
// buffer, o fim da música ou o fim do stem. Só a linha de disco.
void pumpRing(Playlist& p, const SongSlot& slot, StemStream& st, StemRing& ring, WavReader& reader, int64_t clock) {
  const uint32_t channels = st.failed ? 1u : reader.info().channels;
  for (;;) {
    const int64_t left = slot.frames - ring.writePosition();
    const uint32_t n = static_cast<uint32_t>(
        std::min<int64_t>({static_cast<int64_t>(ring.writable()), left, WavReader::kChunkFrames}));
    if (n == 0) break;
    float* mono = p.scratchMono.get();
    if (st.failed) {
      std::fill_n(mono, n, 0.0f);
    } else {
      float* inter = channels == 1 ? mono : p.scratchInterleaved.get();
      if (reader.read(inter, n, nullptr) != PV_OK) {
        // Erro no meio da leitura: silêncio no stem e ERROR, sem parar a música.
        st.failed = true;
        pushDiskError(p, clock, reader.error());
      }
      if (channels == 2) {
        for (uint32_t k = 0; k < n; ++k)
          mono[k] = static_cast<float>((static_cast<double>(inter[2 * k]) + inter[2 * k + 1]) * 0.5);
      }
    }
    ring.write(mono, n);
  }
}

// Completa os buffers do lugar. Devolve true se todos estão cheios (ou chegaram ao fim).
bool fillSlot(Playlist& p, SongSlot& slot, int64_t clock) {
  bool full = true;
  const uint32_t cap = p.readAheadFrames;
  const uint32_t lowWater = p.lowWaterFrames();
  for (uint32_t i = 0; i < slot.stemCount; ++i) {
    StemStream& st = slot.stems[i];
    StemRing& ring = st.ring();
    WavReader& reader = st.reader();

    int64_t r = ring.readPositionForWriter();
    int64_t w = ring.writePosition();
    if (r > w) {
      // O callback passou do disco (DISK_UNDERRUN): recomeça na posição dele.
      ring.skipWriterTo(r);
      w = r;
      if (!st.failed && reader.seek(std::min<int64_t>(r, reader.info().frames)) != PV_OK) {
        st.failed = true;
        pushDiskError(p, clock, reader.error());
      }
    }
    if (w - r < static_cast<int64_t>(lowWater)) pumpRing(p, slot, st, ring, reader, clock);
    r = ring.readPositionForWriter();
    w = ring.writePosition();
    if (w - r < std::min<int64_t>(cap, slot.frames - r)) full = false;
  }
  return full;
}

// Prepara o buffer reserva de cada stem para o pulo programado: a partir de `to`, cheio. Só
// quando o plano mudou desde a última preparação; publica altGen no fim.
void prepareJump(Playlist& p, SongSlot& slot, int64_t clock) {
  const JumpPlan plan = p.jump.load();
  if (plan.from < 0 || plan.song != slot.song || plan.to < 0 || plan.to >= slot.frames) return;
  if (slot.altTriedGen == plan.gen) return;
  slot.altTriedGen = plan.gen;
  const SongInfo& info = p.songs[static_cast<std::size_t>(slot.song)];
  for (uint32_t i = 0; i < slot.stemCount; ++i) {
    StemStream& st = slot.stems[i];
    const int32_t alt = 1 - (st.active.load(std::memory_order_acquire) & 1);
    StemRing& ring = st.rings[alt];
    WavReader& reader = st.readers[alt];
    if (!st.altOpen && !st.failed) {
      reader.close();
      if (reader.open(info.stems[i].path.c_str()) != PV_OK) {
        st.failed = true;
        pushDiskError(p, clock, info.stems[i].id + ": " + reader.error());
      }
      st.altOpen = true;
    }
    ring.reset(plan.to);
    if (!st.failed && reader.seek(std::min<int64_t>(plan.to, reader.info().frames)) != PV_OK) {
      st.failed = true;
      pushDiskError(p, clock, reader.error());
    }
    pumpRing(p, slot, st, ring, reader, clock);
  }
  slot.altGen.store(plan.gen, std::memory_order_release);
}

void fillAndMaybeReady(Playlist& p, SongSlot& slot, int64_t clock) {
  const bool full = fillSlot(p, slot, clock);
  if (full && stateOf(slot) == SlotState::Loading) {
    p.readyClock[static_cast<std::size_t>(slot.song)].store(clock, std::memory_order_relaxed);
    setState(slot, SlotState::Ready);
  }
}

}  // namespace

pv_result buildPlaylist(const char* const* manifestPaths, uint32_t count, bool repeat, uint32_t readAheadFrames,
                        uint64_t generation, std::unique_ptr<Playlist>& out, std::string* error,
                        int64_t startFrame) {
  if (manifestPaths == nullptr || count == 0 || readAheadFrames == 0) return setError(error, PV_ERR_INVALID_ARG, "lista vazia");
  if (startFrame < 0) return setError(error, PV_ERR_INVALID_ARG, "posição inicial negativa");
  auto p = std::make_unique<Playlist>();
  p->generation = generation;
  p->repeat = repeat;
  p->readAheadFrames = readAheadFrames;

  for (uint32_t i = 0; i < count; ++i) {
    if (manifestPaths[i] == nullptr) return setError(error, PV_ERR_INVALID_ARG, "caminho vazio na lista");
    SongManifest m;
    const pv_result r = loadManifest(manifestPaths[i], m, error);
    if (r != PV_OK) return r;
    SongInfo song;
    song.title = m.title;
    WavReader reader;
    for (const StemManifest& sm : m.stems) {
      const pv_result wr = reader.open(sm.path.c_str());
      if (wr != PV_OK) return setError(error, wr, reader.error());
      StemInfo si;
      si.id = sm.id;
      si.path = sm.path;
      si.channels = reader.info().channels;
      si.bus = sm.bus;
      si.gain = std::pow(10.0, sm.gain_db / 20.0);
      song.frames = std::max(song.frames, reader.info().frames);
      song.stems.push_back(std::move(si));
      reader.close();
    }
    if (song.frames == 0) return setError(error, PV_ERR_FORMAT, std::string(manifestPaths[i]) + ": música sem áudio");
    // Fim marcado na Montagem (spec 0004, R37): a música acaba nele; depois do áudio, vale o fim
    // dos arquivos.
    if (m.end_sample > 0) song.frames = std::min(song.frames, m.end_sample);
    p->maxStems = std::max(p->maxStems, static_cast<uint32_t>(song.stems.size()));
    p->songs.push_back(std::move(song));
  }

  // Tudo alocado e zerado aqui, para o callback nunca tocar uma página nova.
  for (SongSlot& slot : p->slots) {
    slot.stems = std::make_unique<StemStream[]>(p->maxStems);
    for (uint32_t i = 0; i < p->maxStems; ++i) {
      slot.stems[i].rings[0].allocate(readAheadFrames);
      slot.stems[i].rings[1].allocate(readAheadFrames);
    }
  }
  p->scratchInterleaved = std::make_unique<float[]>(static_cast<std::size_t>(WavReader::kChunkFrames) * 2);
  p->scratchMono = std::make_unique<float[]>(WavReader::kChunkFrames);
  p->readyClock = std::make_unique<std::atomic<int64_t>[]>(p->songs.size());
  for (std::size_t i = 0; i < p->songs.size(); ++i) p->readyClock[i].store(-1, std::memory_order_relaxed);

  if (startFrame >= p->songs[0].frames) {
    return setError(error, PV_ERR_INVALID_ARG, "posição inicial depois do fim da primeira música");
  }
  p->startFrame = startFrame;

  // A primeira música já sai pronta: play não espera o disco.
  assignSlot(*p, p->slots[0], 0, -1, startFrame);
  fillSlot(*p, p->slots[0], -1);
  setState(p->slots[0], SlotState::Ready);
  out = std::move(p);
  return PV_OK;
}

void fillPlaylist(Playlist& p, int64_t clockNow) {
  const int32_t cur = p.currentSlot.load(std::memory_order_acquire);
  SongSlot& c = p.slots[static_cast<std::size_t>(cur)];
  SongSlot& o = p.slots[static_cast<std::size_t>(1 - cur)];
  const SlotState cs = stateOf(c);

  // A música atual antes da próxima.
  if (cs == SlotState::Loading || cs == SlotState::Ready || cs == SlotState::Active) fillAndMaybeReady(p, c, clockNow);
  if (cs == SlotState::Active) prepareJump(p, c, clockNow);

  const SlotState os = stateOf(o);
  if (os == SlotState::Loading || os == SlotState::Ready) {
    fillAndMaybeReady(p, o, clockNow);
    return;
  }
  if (os != SlotState::Free && os != SlotState::Done) return;
  if (cs == SlotState::Free || cs == SlotState::Loading) return;

  // R2: a próxima tem de estar pronta 10 s antes do fim, então começa a carregar 10 s mais o
  // tempo de encher os buffers antes. next_song pede na hora.
  const int64_t remaining = c.frames - c.playPosition.load(std::memory_order_acquire);
  const bool due = remaining <= kLoadNextBeforeEndFrames + static_cast<int64_t>(p.readAheadFrames);
  if (!due && !p.nextRequested.load(std::memory_order_acquire)) return;
  const int32_t next = p.nextSongAfter(c.song);
  if (next < 0) return;
  assignSlot(p, o, next, clockNow);
  fillAndMaybeReady(p, o, clockNow);
}

void DiskThread::start(std::function<void()> work, std::chrono::milliseconds period) {
  stop();
  stop_.store(false, std::memory_order_release);
  thread_ = std::thread([this, work = std::move(work), period] {
    while (!stop_.load(std::memory_order_acquire)) {
      work();
      std::this_thread::sleep_for(period);
    }
  });
}

void DiskThread::stop() {
  if (!thread_.joinable()) return;
  stop_.store(true, std::memory_order_release);
  thread_.join();
}

}  // namespace playvs
