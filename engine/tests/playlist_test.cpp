// Lista de músicas e linha de disco no dispositivo nulo (spec 0002, R1, R2, A6 e parte de A16).
#include <gtest/gtest.h>

#include <cmath>
#include <string>
#include <vector>

#include "engine_internal.h"
#include "playlist.h"
#include "playvs/engine.h"
#include "test_songs.h"

using namespace playvs_test;

namespace {

constexpr int64_t kSec = 48000;

struct Engine {
  explicit Engine(uint32_t buffer = 256) {
    pv_config cfg = nullConfig(buffer);
    EXPECT_EQ(pv_engine_create(&cfg, &e), PV_OK);
    EXPECT_EQ(pv_engine_open_device(e), PV_OK);
    drainEvents(e);
  }
  ~Engine() { pv_engine_destroy(e); }
  pv_engine* e = nullptr;
};

pv_result setPlaylist(pv_engine* e, const std::vector<std::string>& paths, int32_t repeat) {
  std::vector<const char*> p;
  for (const auto& s : paths) p.push_back(s.c_str());
  return pv_engine_set_playlist(e, p.data(), static_cast<uint32_t>(p.size()), repeat);
}

int countEvents(const std::vector<pv_event>& evs, int32_t type) {
  int n = 0;
  for (const auto& ev : evs)
    if (ev.type == type) ++n;
  return n;
}

}  // namespace

// A6: a primeira amostra da música 2 sai na amostra seguinte à última da música 1, sem buraco
// nem sobreposição, com blocos de 64, 128 e 256 e o corte caindo no meio de um bloco.
TEST(Playlist, A6_SegundaMusicaComecaNaAmostraSeguinte) {
  TempDir dir;
  constexpr int64_t kLen1 = 13 * kSec + 77;
  constexpr int64_t kLen2 = 3 * kSec + 5;
  const std::string m1 = writeSong(dir.path(), "musica-1", {markerStem(1, kLen1)});
  const std::string m2 = writeSong(dir.path(), "musica-2", {markerStem(2, kLen2)});
  constexpr int64_t kPlayAt = 1001;

  std::vector<float> first;
  for (uint32_t block : {64u, 128u, 256u}) {
    Engine eng(block);
    ASSERT_EQ(setPlaylist(eng.e, {m1, m2}, 0), PV_OK);
    ASSERT_EQ(pv_engine_play(eng.e, kPlayAt), PV_OK);
    const Output o = render(eng.e, static_cast<uint32_t>(kPlayAt + kLen1 + kLen2 + 500));

    for (int64_t i = 0; i < kPlayAt; ++i) ASSERT_EQ(o.band[static_cast<size_t>(i)], 0.0f) << "amostra " << i;
    for (int64_t k = 0; k < kLen1; ++k)
      ASSERT_EQ(o.band[static_cast<size_t>(kPlayAt + k)], markerFloat(1, k)) << "música 1, amostra " << k;
    for (int64_t k = 0; k < kLen2; ++k)
      ASSERT_EQ(o.band[static_cast<size_t>(kPlayAt + kLen1 + k)], markerFloat(2, k)) << "música 2, amostra " << k;
    // Sem repetição: depois da última música vem silêncio e o transporte para.
    for (int64_t i = kPlayAt + kLen1 + kLen2; i < static_cast<int64_t>(o.band.size()); ++i)
      ASSERT_EQ(o.band[static_cast<size_t>(i)], 0.0f) << "amostra " << i;
    EXPECT_EQ(stats(eng.e).transport, PV_TRANSPORT_STOPPED);

    const auto evs = drainEvents(eng.e);
    int started = 0;
    for (const auto& ev : evs) {
      if (ev.type != PV_EV_SONG_STARTED) continue;
      EXPECT_EQ(ev.clock_sample, started == 0 ? kPlayAt : kPlayAt + kLen1);
      EXPECT_EQ(ev.value, started);  // índice da música
      ++started;
    }
    EXPECT_EQ(started, 2);
    EXPECT_EQ(countEvents(evs, PV_EV_SONG_ENDED), 2);
    EXPECT_EQ(countEvents(evs, PV_EV_DISK_UNDERRUN), 0);

    if (first.empty()) first = o.band;
    else EXPECT_EQ(o.band, first) << "bloco de " << block;
  }
}

// A6 (R2): os buffers de todos os stems da próxima música ficam cheios pelo menos 10 s antes
// do fim da atual.
TEST(Playlist, A6_ProximaFicaProntaPeloMenos10sAntesDoFim) {
  TempDir dir;
  constexpr int64_t kLen1 = 15 * kSec + 3;
  const std::string m1 = writeSong(dir.path(), "musica-1", {markerStem(1, kLen1), StemDef{"guia", "guide", 2, kLen1 - 100, [](int64_t, int) { return int16_t{100}; }}});
  const std::string m2 = writeSong(dir.path(), "musica-2", {markerStem(2, 4 * kSec), StemDef{"guia", "guide", 2, 4 * kSec, [](int64_t, int) { return int16_t{100}; }}});
  Engine eng(256);
  ASSERT_EQ(setPlaylist(eng.e, {m1, m2}, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  EXPECT_EQ(playvs::testing_hooks::readyClockOfSong(eng.e, 1), -1);
  render(eng.e, static_cast<uint32_t>(kLen1 + 10));
  const int64_t ready = playvs::testing_hooks::readyClockOfSong(eng.e, 1);
  ASSERT_GE(ready, 0);
  EXPECT_LE(ready, kLen1 - 10 * kSec);
  // E não carrega cedo demais: começa 10 s mais os 2 s de buffer antes do fim.
  EXPECT_GE(ready, kLen1 - 12 * kSec - 256);
}

// R1: a memória reservada por stem é a de 2 s de áudio, não depende do tamanho da música.
TEST(Playlist, A6_MemoriaPorStemNaoDependeDoTamanho) {
  TempDir dir;
  const std::string curta = writeSong(dir.path(), "curta", {markerStem(1, 60 * kSec)});
  const std::string longa = writeSong(dir.path(), "longa", {markerStem(1, 9 * 60 * kSec)});
  Engine a(256), b(256);
  ASSERT_EQ(setPlaylist(a.e, {curta}, 1), PV_OK);
  ASSERT_EQ(setPlaylist(b.e, {longa}, 1), PV_OK);
  const std::size_t expected = 2 * kSec * sizeof(float);
  EXPECT_EQ(playvs::testing_hooks::reservedBytesPerStem(a.e), expected);
  EXPECT_EQ(playvs::testing_hooks::reservedBytesPerStem(b.e), expected);
}

TEST(Playlist, RepeticaoVoltaParaAPrimeiraSemBuraco) {
  TempDir dir;
  const int64_t len[3] = {kSec + 11, kSec / 2 + 3, kSec + kSec / 3};
  std::vector<std::string> paths;
  for (int s = 1; s <= 3; ++s)
    paths.push_back(writeSong(dir.path(), "musica-" + std::to_string(s), {markerStem(s, len[s - 1])}));
  Engine eng(128);
  ASSERT_EQ(setPlaylist(eng.e, paths, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  const int64_t total = len[0] + len[1] + len[2];
  const Output o = render(eng.e, static_cast<uint32_t>(total + len[0] + 50));
  int64_t at = 0;
  for (int s : {1, 2, 3, 1}) {
    for (int64_t k = 0; k < len[s - 1] && at + k < static_cast<int64_t>(o.band.size()); ++k)
      ASSERT_EQ(o.band[static_cast<size_t>(at + k)], markerFloat(s, k)) << "música " << s << ", amostra " << k;
    at += len[s - 1];
  }
  const pv_stats st = stats(eng.e);
  EXPECT_EQ(st.transport, PV_TRANSPORT_PLAYING);
  EXPECT_EQ(st.song_index, 1);
  EXPECT_EQ(st.song_position_sample, 50);
  EXPECT_EQ(st.disk_underruns, 0u);
}

TEST(Playlist, NextSongCortaNaAmostraPedida) {
  TempDir dir;
  const std::string m1 = writeSong(dir.path(), "musica-1", {markerStem(1, 20 * kSec)});
  const std::string m2 = writeSong(dir.path(), "musica-2", {markerStem(2, 20 * kSec)});
  for (uint32_t block : {64u, 256u}) {
    Engine eng(block);
    ASSERT_EQ(setPlaylist(eng.e, {m1, m2}, 1), PV_OK);
    ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
    // Depois de 1 s, a próxima ainda não carregou (faltam 19 s): o motor espera ficar pronta e
    // corta no primeiro buffer pronto.
    constexpr int64_t kAsk = kSec + 33;
    ASSERT_EQ(pv_engine_next_song(eng.e, kAsk), PV_OK);
    const Output o = render(eng.e, static_cast<uint32_t>(3 * kSec));
    int64_t cut = -1;
    for (int64_t i = 0; i < 3 * kSec; ++i) {
      if (o.band[static_cast<size_t>(i)] != markerFloat(1, i)) {
        cut = i;
        break;
      }
    }
    ASSERT_GE(cut, kAsk);
    EXPECT_EQ(cut % block, 0) << "corta no começo de um buffer";
    for (int64_t k = 0; cut + k < 3 * kSec; ++k)
      ASSERT_EQ(o.band[static_cast<size_t>(cut + k)], markerFloat(2, k)) << "amostra " << k;

    // Faltando menos de 10 s, a próxima (música 1 de novo) já carregou: o corte é exatamente
    // na amostra pedida, mesmo no meio do bloco.
    render(eng.e, static_cast<uint32_t>(9 * kSec));
    const int64_t now = stats(eng.e).clock_sample;
    const int64_t ask2 = now + kSec + 7;
    ASSERT_EQ(pv_engine_next_song(eng.e, ask2), PV_OK);
    const Output o2 = render(eng.e, static_cast<uint32_t>(2 * kSec));
    const int64_t pos2 = 12 * kSec - cut;  // posição da música 2 no começo de o2
    for (int64_t i = 0; i < 2 * kSec; ++i) {
      const int64_t clock = now + i;
      const float want = clock < ask2 ? markerFloat(2, pos2 + i) : markerFloat(1, clock - ask2);
      ASSERT_EQ(o2.band[static_cast<size_t>(i)], want) << "bloco " << block << ", amostra " << i;
    }
    EXPECT_EQ(stats(eng.e).song_index, 0);
  }
}

TEST(Playlist, MusicaDuraOStemMaisLongo) {
  TempDir dir;
  const std::string m1 = writeSong(
      dir.path(), "musica-1",
      {StemDef{"curto", "drums", 1, kSec / 2, [](int64_t, int) { return int16_t{1000}; }},
       StemDef{"longo", "bass", 1, kSec, [](int64_t, int) { return int16_t{2000}; }}});
  const std::string m2 = writeSong(dir.path(), "musica-2", {markerStem(2, kSec)});
  Engine eng(256);
  ASSERT_EQ(setPlaylist(eng.e, {m1, m2}, 0), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  const Output o = render(eng.e, static_cast<uint32_t>(2 * kSec));
  const float both = static_cast<float>(1000.0 / 32768.0 + 2000.0 / 32768.0);
  const float onlyLong = 2000.0f / 32768.0f;
  EXPECT_EQ(o.band[0], both);
  EXPECT_EQ(o.band[kSec / 2 - 1], both);
  EXPECT_EQ(o.band[kSec / 2], onlyLong);
  EXPECT_EQ(o.band[kSec - 1], onlyLong);
  EXPECT_EQ(o.band[kSec], markerFloat(2, 0));
}

TEST(Playlist, EstereoViraMediaEPapelEscolheOBus) {
  TempDir dir;
  const std::string m = writeSong(
      dir.path(), "musica-1",
      {StemDef{"click", "click", 1, kSec, [](int64_t, int) { return int16_t{3000}; }},
       StemDef{"guia", "guide", 2, kSec, [](int64_t, int c) { return int16_t(c == 0 ? 1000 : 2001); }},
       StemDef{"teclado", "keys", 2, kSec, [](int64_t, int c) { return int16_t(c == 0 ? -400 : 1000); }}});
  Engine eng(256);
  ASSERT_EQ(setPlaylist(eng.e, {m}, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  const Output o = render(eng.e, 1024);
  const double click = 3000.0 / 32768.0;
  const double guide = static_cast<float>((1000.0 / 32768.0 + 2001.0 / 32768.0) * 0.5);
  const double keys = static_cast<float>((-400.0 / 32768.0 + 1000.0 / 32768.0) * 0.5);
  EXPECT_EQ(o.click[10], static_cast<float>(click + guide));
  EXPECT_EQ(o.band[10], static_cast<float>(keys));
}

TEST(Playlist, ErrosAoMontarALista) {
  TempDir dir;
  const std::string ok = writeSong(dir.path(), "ok", {markerStem(1, kSec)});
  StemDef s44 = markerStem(1, kSec);
  s44.rate = 44100;
  const std::string taxa = writeSong(dir.path(), "taxa", {s44});
  Engine eng(256);

  EXPECT_EQ(setPlaylist(eng.e, {ok, taxa}, 1), PV_ERR_FORMAT);
  EXPECT_EQ(setPlaylist(eng.e, {ok, (dir.path() / "nao-existe.json").string()}, 1), PV_ERR_IO);

  fs::remove(dir.path() / "ok" / "marca.wav");
  EXPECT_EQ(setPlaylist(eng.e, {ok}, 1), PV_ERR_IO);

  fs::create_directories(dir.path() / "quebrado");
  { std::ofstream(dir.path() / "quebrado" / "poc-manifest.json") << "{ \"format\": 0, \"stems\": [ "; }
  const std::u8string q = (dir.path() / "quebrado" / "poc-manifest.json").u8string();
  EXPECT_EQ(setPlaylist(eng.e, {std::string(q.begin(), q.end())}, 1), PV_ERR_IO);

  EXPECT_EQ(pv_engine_set_playlist(eng.e, nullptr, 1, 1), PV_ERR_INVALID_ARG);
  EXPECT_EQ(setPlaylist(eng.e, {}, 1), PV_ERR_INVALID_ARG);
  // Sem lista, não há próxima música.
  EXPECT_EQ(pv_engine_next_song(eng.e, PV_NOW), PV_ERR_STATE);
}

TEST(Playlist, SetPlaylistTocandoDevolveErroDeEstado) {
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {markerStem(1, 4 * kSec)});
  Engine eng(256);
  ASSERT_EQ(setPlaylist(eng.e, {m}, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, PV_NOW), PV_OK);
  render(eng.e, 512);
  EXPECT_EQ(setPlaylist(eng.e, {m}, 1), PV_ERR_STATE);
  ASSERT_EQ(pv_engine_stop(eng.e, PV_NOW), PV_OK);
  render(eng.e, 256);
  // Parado, aceita uma lista nova, que começa do zero.
  EXPECT_EQ(setPlaylist(eng.e, {m}, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, PV_NOW), PV_OK);
  const Output o = render(eng.e, 256);
  EXPECT_EQ(o.band[0], markerFloat(1, 0));
  EXPECT_EQ(o.band[255], markerFloat(1, 255));
}

TEST(Playlist, StopGuardaAPosicaoEPlayContinua) {
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {markerStem(1, 4 * kSec)});
  Engine eng(64);
  ASSERT_EQ(setPlaylist(eng.e, {m}, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  ASSERT_EQ(pv_engine_stop(eng.e, 1000), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, 5000), PV_OK);
  const Output o = render(eng.e, 6000);
  EXPECT_EQ(o.band[999], markerFloat(1, 999));
  EXPECT_EQ(o.band[1000], 0.0f);
  EXPECT_EQ(o.band[4999], 0.0f);
  EXPECT_EQ(o.band[5000], markerFloat(1, 1000));
  EXPECT_EQ(stats(eng.e).song_position_sample, 2000);
}

TEST(Playlist, PlaySemListaGeraErroENaoToca) {
  Engine eng(256);
  ASSERT_EQ(pv_engine_play(eng.e, PV_NOW), PV_OK);
  render(eng.e, 512);
  EXPECT_EQ(stats(eng.e).transport, PV_TRANSPORT_STOPPED);
  EXPECT_EQ(countEvents(drainEvents(eng.e), PV_EV_ERROR), 1);
}

// A16: disco parado por 3 s gera DISK_UNDERRUN com o id do stem; a música continua, sem
// perder o compasso, e o stem volta quando o disco alcança.
TEST(Playlist, A16_DiscoParadoGeraUnderrunEARecuperacao) {
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {markerStem(1, 20 * kSec)});
  Engine eng(256);
  ASSERT_EQ(setPlaylist(eng.e, {m}, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  render(eng.e, static_cast<uint32_t>(kSec));
  drainEvents(eng.e);

  playvs::testing_hooks::setDiskPaused(eng.e, true);
  const Output parado = render(eng.e, static_cast<uint32_t>(3 * kSec));
  playvs::testing_hooks::setDiskPaused(eng.e, false);
  const Output volta = render(eng.e, static_cast<uint32_t>(kSec));

  // O que estava no buffer (entre 1,5 s e 2 s) toca normalmente; depois vem silêncio até o
  // fim da parada.
  for (int64_t i = 0; i < 3 * kSec / 2 - 256; ++i)
    ASSERT_EQ(parado.band[static_cast<size_t>(i)], markerFloat(1, kSec + i)) << "amostra " << i;
  for (int64_t i = 2 * kSec + 256; i < 3 * kSec; ++i)
    ASSERT_EQ(parado.band[static_cast<size_t>(i)], 0.0f) << "amostra " << i;
  // Volta no lugar certo da música, sem atraso.
  for (int64_t i = 256; i < kSec; ++i)
    ASSERT_EQ(volta.band[static_cast<size_t>(i)], markerFloat(1, 4 * kSec + i)) << "amostra " << i;

  const pv_stats st = stats(eng.e);
  EXPECT_EQ(st.transport, PV_TRANSPORT_PLAYING);
  EXPECT_EQ(st.disk_underruns, 1u);
  bool found = false;
  for (const auto& ev : drainEvents(eng.e)) {
    if (ev.type != PV_EV_DISK_UNDERRUN) continue;
    found = true;
    EXPECT_STREQ(ev.detail, "marca");
  }
  EXPECT_TRUE(found);
}

// spec 0004, A15 (R20): set_playlist_at começa a primeira música no quadro pedido, amostra por
// amostra igual ao arquivo, com stems mais curtos que a posição em silêncio, e a seguinte começa
// do zero. Posição fora da música é recusada.
TEST(Playlist, A15_SetPlaylistAtComecaNoQuadroPedido) {
  TempDir dir;
  constexpr int64_t kLen1 = 9 * kSec + 31;
  constexpr int64_t kLen2 = 2 * kSec + 7;
  constexpr int64_t kStart = 5 * kSec + 123;  // depois do fim do stem curto
  const std::string m1 = writeSong(dir.path(), "musica-1",
                                   {markerStem(1, kLen1), StemDef{"curto", "pad", 1, 4 * kSec, [](int64_t, int) { return int16_t{9000}; }}});
  const std::string m2 = writeSong(dir.path(), "musica-2", {markerStem(2, kLen2)});

  for (uint32_t block : {64u, 256u}) {
    Engine eng(block);
    const char* paths[] = {m1.c_str(), m2.c_str()};
    ASSERT_EQ(pv_engine_set_playlist_at(eng.e, paths, 2, 0, kStart), PV_OK);
    render(eng.e, block);  // parado: o callback adota a lista e publica a posição
    EXPECT_EQ(stats(eng.e).song_position_sample, kStart);
    const auto at = static_cast<int64_t>(block);
    ASSERT_EQ(pv_engine_play(eng.e, at), PV_OK);
    const Output o = render(eng.e, static_cast<uint32_t>(kLen1 - kStart + kLen2 + 300));
    for (int64_t k = 0; k < kLen1 - kStart; ++k)
      ASSERT_EQ(o.band[static_cast<size_t>(k)], markerFloat(1, kStart + k)) << "música 1, amostra " << kStart + k;
    for (int64_t k = 0; k < kLen2; ++k)
      ASSERT_EQ(o.band[static_cast<size_t>(kLen1 - kStart + k)], markerFloat(2, k)) << "música 2, amostra " << k;
    const auto evs = drainEvents(eng.e);
    EXPECT_EQ(countEvents(evs, PV_EV_DISK_UNDERRUN), 0);
    EXPECT_EQ(countEvents(evs, PV_EV_SONG_ENDED), 2);
  }

  Engine eng(256);
  const char* one[] = {m1.c_str()};
  EXPECT_EQ(pv_engine_set_playlist_at(eng.e, one, 1, 0, -1), PV_ERR_INVALID_ARG);
  EXPECT_EQ(pv_engine_set_playlist_at(eng.e, one, 1, 0, kLen1), PV_ERR_INVALID_ARG);
  EXPECT_EQ(pv_engine_set_playlist_at(eng.e, one, 1, 0, kLen1 - 1), PV_OK);
  // Tocando: recusa, como set_playlist.
  ASSERT_EQ(pv_engine_set_playlist_at(eng.e, one, 1, 0, 0), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  render(eng.e, 512);
  EXPECT_EQ(pv_engine_set_playlist_at(eng.e, one, 1, 0, kSec), PV_ERR_STATE);
}

// A36 (spec 0004, R37): com o fim marcado, a música acaba nele. A próxima entra no quadro
// seguinte, o SONG_ENDED sai no quadro do fim e a próxima fica pronta 10 s antes dele.
TEST(Playlist, A36_FimMarcadoAcabaAMusicaNoQuadro) {
  TempDir dir;
  constexpr int64_t kLen1 = 30 * kSec;
  constexpr int64_t kEnd = 14 * kSec + 37;
  const std::string m1 = writeSong(dir.path(), "musica-1", {markerStem(1, kLen1)}, kEnd);
  const std::string m2 = writeSong(dir.path(), "musica-2", {markerStem(2, 2 * kSec)});
  for (uint32_t block : {64u, 256u}) {
    Engine eng(block);
    ASSERT_EQ(setPlaylist(eng.e, {m1, m2}, 0), PV_OK);
    ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
    const Output o = render(eng.e, static_cast<uint32_t>(kEnd + 3 * kSec));
    for (int64_t k = 0; k < kEnd; ++k)
      ASSERT_EQ(o.band[static_cast<size_t>(k)], markerFloat(1, k)) << "música 1, amostra " << k;
    for (int64_t k = 0; k < 2 * kSec; ++k)
      ASSERT_EQ(o.band[static_cast<size_t>(kEnd + k)], markerFloat(2, k)) << "música 2, amostra " << k;
    for (int64_t i = kEnd + 2 * kSec; i < static_cast<int64_t>(o.band.size()); ++i)
      ASSERT_EQ(o.band[static_cast<size_t>(i)], 0.0f) << "amostra " << i;
    const int64_t ready = playvs::testing_hooks::readyClockOfSong(eng.e, 1);
    ASSERT_GE(ready, 0);
    EXPECT_LE(ready, kEnd - 10 * kSec);
    const auto evs = drainEvents(eng.e);
    bool sawEnd = false;
    for (const auto& ev : evs) {
      if (ev.type == PV_EV_SONG_STARTED && ev.value == 1) {
        EXPECT_EQ(ev.clock_sample, kEnd);
      }
      if (ev.type == PV_EV_SONG_ENDED && ev.value == 0) {
        EXPECT_EQ(ev.clock_sample, kEnd);
        sawEnd = true;
      }
    }
    EXPECT_TRUE(sawEnd);
    EXPECT_EQ(countEvents(evs, PV_EV_DISK_UNDERRUN), 0);
  }
}

// A36: sozinha e sem repetição (transição "parar"), o transporte para no fim marcado; depois do
// fim só silêncio. Fim depois do áudio vale o fim dos arquivos; o começo de set_playlist_at no fim
// marcado ou depois é recusado.
TEST(Playlist, A36_FimMarcadoParaEFimDepoisDoAudioValeOArquivo) {
  TempDir dir;
  constexpr int64_t kLen = 10 * kSec;
  const std::string cut = writeSong(dir.path(), "cortada", {markerStem(1, kLen)}, 5 * kSec);
  const std::string over = writeSong(dir.path(), "fim-longe", {markerStem(1, kLen)}, 20 * kSec);
  {
    Engine eng(256);
    ASSERT_EQ(setPlaylist(eng.e, {cut}, 0), PV_OK);
    ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
    const Output o = render(eng.e, static_cast<uint32_t>(7 * kSec));
    EXPECT_EQ(o.band[5 * kSec - 1], markerFloat(1, 5 * kSec - 1));
    for (int64_t i = 5 * kSec; i < 7 * kSec; ++i) ASSERT_EQ(o.band[static_cast<size_t>(i)], 0.0f) << "amostra " << i;
    EXPECT_EQ(stats(eng.e).transport, PV_TRANSPORT_STOPPED);
    const char* p[] = {cut.c_str()};
    EXPECT_EQ(pv_engine_set_playlist_at(eng.e, p, 1, 0, 5 * kSec), PV_ERR_INVALID_ARG);
    EXPECT_EQ(pv_engine_set_playlist_at(eng.e, p, 1, 0, 5 * kSec - 1), PV_OK);
  }
  {
    Engine eng(256);
    ASSERT_EQ(setPlaylist(eng.e, {over}, 0), PV_OK);
    ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
    const Output o = render(eng.e, static_cast<uint32_t>(11 * kSec));
    EXPECT_EQ(o.band[kLen - 1], markerFloat(1, kLen - 1));
    EXPECT_EQ(o.band[kLen], 0.0f);
    int ended = 0;
    for (const auto& ev : drainEvents(eng.e)) {
      if (ev.type != PV_EV_SONG_ENDED) continue;
      EXPECT_EQ(ev.clock_sample, kLen);
      ++ended;
    }
    EXPECT_EQ(ended, 1);
  }
}

// Caminho longo do iPad: a mensagem não cabe nos 128 bytes do evento; o que fica é o fim (o motivo).
TEST(DetailTail, KeepsTheEndWhenTooLong) {
  const std::string path(200, 'a');
  char d[128];
  playvs::copyDetailTail(d, path + ": arquivo ausente");
  const std::string got(d);
  EXPECT_EQ(got.size(), 127u);
  EXPECT_EQ(got.substr(0, 3), "...");
  EXPECT_EQ(got.substr(got.size() - 17), ": arquivo ausente");
}

TEST(DetailTail, ShortTextIsUntouched) {
  char d[128];
  playvs::copyDetailTail(d, "curto");
  EXPECT_STREQ(d, "curto");
}
