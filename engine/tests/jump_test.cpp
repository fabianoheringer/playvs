// Pulo programado (loop e troca de seção): o som continua em outro ponto da música na amostra
// exata, sem buraco, com qualquer tamanho de bloco.
#include <gtest/gtest.h>

#include <string>
#include <vector>

#include "engine_internal.h"
#include "playvs/engine.h"
#include "test_songs.h"

using namespace playvs_test;

namespace {
constexpr int64_t kSec = 48000;

struct Eng {
  explicit Eng(uint32_t buffer) {
    pv_config cfg = nullConfig(buffer);
    EXPECT_EQ(pv_engine_create(&cfg, &e), PV_OK);
    EXPECT_EQ(pv_engine_open_device(e), PV_OK);
  }
  ~Eng() { pv_engine_destroy(e); }
  pv_engine* e = nullptr;
};

pv_result load(pv_engine* e, const std::string& m) {
  const char* p[1] = {m.c_str()};
  return pv_engine_set_playlist(e, p, 1, 0);
}

int count(const std::vector<pv_event>& evs, int32_t type) {
  int n = 0;
  for (const auto& ev : evs) n += ev.type == type;
  return n;
}
}  // namespace

// A saída segue a música até `from`, continua em `to` sem buraco e, sem repeat, segue dali.
TEST(Jump, PulaNaAmostraExataComQualquerBloco) {
  constexpr int64_t kLen = 30 * kSec;
  constexpr int64_t kFrom = 10 * kSec + 37;  // no meio de um bloco
  constexpr int64_t kTo = 3 * kSec + 5;
  std::vector<float> first;
  for (uint32_t block : {64u, 128u, 256u}) {
    TempDir dir;
    const std::string m = writeSong(dir.path(), "m", {markerStem(1, kLen)});
    Eng eng(block);
    ASSERT_EQ(load(eng.e, m), PV_OK);
    ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
    Output o = render(eng.e, 2 * kSec);
    ASSERT_EQ(pv_engine_set_jump(eng.e, kFrom, kTo, 0, PV_NOW), PV_OK);
    const Output rest = render(eng.e, static_cast<uint32_t>(14 * kSec));
    o.band.insert(o.band.end(), rest.band.begin(), rest.band.end());
    for (int64_t i = 0; i < kFrom; ++i) ASSERT_EQ(o.band[static_cast<size_t>(i)], markerFloat(1, i)) << i;
    for (int64_t i = 0; i < 4 * kSec; ++i)
      ASSERT_EQ(o.band[static_cast<size_t>(kFrom + i)], markerFloat(1, kTo + i)) << "depois do pulo, amostra " << i;
    const auto evs = drainEvents(eng.e);
    EXPECT_EQ(count(evs, PV_EV_JUMP), 1);
    EXPECT_EQ(count(evs, PV_EV_JUMP_MISSED), 0);
    EXPECT_EQ(count(evs, PV_EV_DISK_UNDERRUN), 0);
    if (first.empty()) first = o.band;
    else EXPECT_EQ(o.band, first) << "bloco de " << block;
  }
}

// Com repeat, a seção toca de novo e de novo, até clear_jump; depois disso a música segue.
TEST(Jump, RepeticaoAteCancelar) {
  constexpr int64_t kLen = 40 * kSec;
  constexpr int64_t kFrom = 8 * kSec, kTo = 4 * kSec;
  TempDir dir;
  const std::string m = writeSong(dir.path(), "m", {markerStem(1, kLen)});
  Eng eng(256);
  ASSERT_EQ(load(eng.e, m), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  Output o = render(eng.e, kSec);
  ASSERT_EQ(pv_engine_set_jump(eng.e, kFrom, kTo, 1, PV_NOW), PV_OK);
  // 8 s até o primeiro pulo + 3 voltas de 4 s; cancela dentro da 3ª volta e deixa seguir.
  const Output a = render(eng.e, static_cast<uint32_t>(8 * kSec + 4 * kSec + 4 * kSec + 2 * kSec));
  o.band.insert(o.band.end(), a.band.begin(), a.band.end());
  ASSERT_EQ(pv_engine_clear_jump(eng.e, PV_NOW), PV_OK);
  const Output b = render(eng.e, static_cast<uint32_t>(10 * kSec));
  o.band.insert(o.band.end(), b.band.begin(), b.band.end());
  // Posição esperada da música a cada amostra de saída.
  int64_t pos = 0;
  int jumps = 0;
  for (size_t i = 0; i < o.band.size(); ++i) {
    ASSERT_EQ(o.band[i], markerFloat(1, pos)) << "saída " << i;
    ++pos;
    if (pos == kFrom && i < static_cast<size_t>(kSec + a.band.size())) {
      pos = kTo;
      ++jumps;
    }
  }
  EXPECT_EQ(jumps, 3);
  const auto evs = drainEvents(eng.e);
  EXPECT_EQ(count(evs, PV_EV_JUMP), 3);
  EXPECT_EQ(count(evs, PV_EV_DISK_UNDERRUN), 0);
}

// Pulo perto demais, sem o buffer reserva pronto: perde a vez, a música segue sem corte.
TEST(Jump, PerdeAVezSeNaoDaTempo) {
  TempDir dir;
  const std::string m = writeSong(dir.path(), "m", {markerStem(1, 20 * kSec)});
  Eng eng(256);
  ASSERT_EQ(load(eng.e, m), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  render(eng.e, kSec);
  ASSERT_EQ(pv_engine_set_jump(eng.e, kSec + 100, 5 * kSec, 0, PV_NOW), PV_OK);
  const Output o = render(eng.e, kSec);
  const auto evs = drainEvents(eng.e);
  EXPECT_EQ(count(evs, PV_EV_JUMP_MISSED), 1);
  for (int64_t i = 0; i < kSec; ++i) ASSERT_EQ(o.band[static_cast<size_t>(i)], markerFloat(1, kSec + i));
}

TEST(Jump, ArgumentosInvalidos) {
  TempDir dir;
  const std::string m = writeSong(dir.path(), "m", {markerStem(1, 10 * kSec)});
  Eng eng(256);
  EXPECT_EQ(pv_engine_set_jump(eng.e, 100, 50, 0, PV_NOW), PV_ERR_STATE);  // sem lista
  ASSERT_EQ(load(eng.e, m), PV_OK);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  render(eng.e, 256);
  EXPECT_EQ(pv_engine_set_jump(eng.e, 100, 100, 0, PV_NOW), PV_ERR_INVALID_ARG);
  EXPECT_EQ(pv_engine_set_jump(eng.e, -1, 100, 0, PV_NOW), PV_ERR_INVALID_ARG);
  EXPECT_EQ(pv_engine_set_jump(eng.e, 100, 10 * kSec, 0, PV_NOW), PV_ERR_INVALID_ARG);
}

// Pausa com fade: o ganho final cai em rampa linear até zero, o transporte para ao fim dela e o
// play continua da mesma posição com uma subida rápida.
TEST(Fade, PausaComFadeERetomada) {
  constexpr int64_t kFadeStart = kSec, kFade = 24000;
  for (uint32_t block : {64u, 256u}) {
    TempDir dir;
    // Stem constante, para a saída ser só o ganho.
    const std::string m = writeSong(dir.path(), "m", {StemDef{"c", "drums", 1, 20 * kSec, [](int64_t, int) { return int16_t(16384); }}});
    Eng eng(block);
    ASSERT_EQ(load(eng.e, m), PV_OK);
    ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
    ASSERT_EQ(pv_engine_fade_stop(eng.e, kFade, kFadeStart), PV_OK);
    const Output o = render(eng.e, static_cast<uint32_t>(kFadeStart + kFade + 1000));
    EXPECT_FLOAT_EQ(o.band[static_cast<size_t>(kFadeStart - 1)], 0.5f);
    EXPECT_NEAR(o.band[static_cast<size_t>(kFadeStart + kFade / 2)], 0.25f, 1e-4);
    for (int64_t i = kFadeStart + kFade; i < kFadeStart + kFade + 1000; ++i) ASSERT_EQ(o.band[static_cast<size_t>(i)], 0.0f);
    for (int64_t i = kFadeStart; i < kFadeStart + kFade; ++i)  // nunca sobe
      ASSERT_LE(o.band[static_cast<size_t>(i + 1)], o.band[static_cast<size_t>(i)] + 1e-6f);
    EXPECT_EQ(stats(eng.e).transport, PV_TRANSPORT_STOPPED);
    const int64_t stoppedAt = stats(eng.e).song_position_sample;
    EXPECT_EQ(stoppedAt, kFadeStart + kFade);
    ASSERT_EQ(pv_engine_play(eng.e, PV_NOW), PV_OK);
    const Output r = render(eng.e, 12000);
    EXPECT_NEAR(r.band[0], 0.0f, 1e-3);
    EXPECT_GT(r.band[3600], 0.2f);
    EXPECT_FLOAT_EQ(r.band[9000], 0.5f);
    EXPECT_EQ(pv_engine_fade_stop(eng.e, 0, PV_NOW), PV_ERR_INVALID_ARG);
  }
}
