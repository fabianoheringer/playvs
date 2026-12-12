// Ganho por stem com rampa de 64 amostras (spec 0002, R9 e A7).
#include <gtest/gtest.h>

#include <cmath>
#include <string>
#include <vector>

#include "playvs/engine.h"
#include "test_songs.h"

using namespace playvs_test;

namespace {

constexpr int64_t kSec = 48000;
constexpr int16_t kLevel = 16384;  // 0,5
constexpr double kHalf = 0.5;

StemDef constantStem(const std::string& id, int64_t frames, double gainDb = 0) {
  StemDef s{id, "drums", 1, frames, [](int64_t, int) { return kLevel; }};
  s.gainDb = gainDb;
  return s;
}

struct Engine {
  explicit Engine(uint32_t buffer, const std::vector<std::string>& songs, int32_t repeat = 1) {
    pv_config cfg = nullConfig(buffer);
    EXPECT_EQ(pv_engine_create(&cfg, &e), PV_OK);
    EXPECT_EQ(pv_engine_open_device(e), PV_OK);
    std::vector<const char*> p;
    for (const auto& s : songs) p.push_back(s.c_str());
    EXPECT_EQ(pv_engine_set_playlist(e, p.data(), static_cast<uint32_t>(p.size()), repeat), PV_OK);
  }
  ~Engine() { pv_engine_destroy(e); }
  pv_engine* e = nullptr;
};

double dbToGain(float db) { return std::pow(10.0, static_cast<double>(db) / 20.0); }

}  // namespace

// A7: um ganho pedido para a amostra N começa a rampa exatamente em N e chega ao valor final
// em N+64, com qualquer tamanho de bloco.
TEST(StemGain, A7_RampaComecaEmNEChegaEmNMais64) {
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {constantStem("baixo", 4 * kSec)});
  constexpr float kDb = -9.5f;
  const double g = dbToGain(kDb);
  for (uint32_t block : {64u, 128u, 256u}) {
    for (int64_t n : {int64_t{1000}, int64_t{1024}, int64_t{1100}}) {
      Engine eng(block, {m});
      ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
      ASSERT_EQ(pv_engine_set_stem_gain(eng.e, "baixo", kDb, n), PV_OK);
      const Output o = render(eng.e, 4000);
      for (int64_t t = 0; t <= n; ++t) ASSERT_EQ(o.band[static_cast<size_t>(t)], 0.5f) << "amostra " << t;
      for (int64_t k = 1; k < 64; ++k) {
        const double gain = 1.0 + (g - 1.0) * static_cast<double>(k) / 64.0;
        ASSERT_EQ(o.band[static_cast<size_t>(n + k)], static_cast<float>(kHalf * gain))
            << "bloco " << block << ", N " << n << ", k " << k;
      }
      for (int64_t t = n + 64; t < 4000; ++t)
        ASSERT_EQ(o.band[static_cast<size_t>(t)], static_cast<float>(kHalf * g)) << "amostra " << t;
      EXPECT_NE(o.band[static_cast<size_t>(n + 1)], 0.5f);
      EXPECT_NE(o.band[static_cast<size_t>(n + 63)], static_cast<float>(kHalf * g));
    }
  }
}

TEST(StemGain, RampaNoMeioDeOutraPartiDoValorDeAgora) {
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {constantStem("baixo", 2 * kSec)});
  Engine eng(128, {m});
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  ASSERT_EQ(pv_engine_set_stem_gain(eng.e, "baixo", -20.0f, 500), PV_OK);
  ASSERT_EQ(pv_engine_set_stem_gain(eng.e, "baixo", 0.0f, 532), PV_OK);
  const Output o = render(eng.e, 1000);
  const double g1 = dbToGain(-20.0f);
  const double mid = 1.0 + (g1 - 1.0) * 32.0 / 64.0;  // valor em 532
  EXPECT_EQ(o.band[532], static_cast<float>(kHalf * mid));
  EXPECT_EQ(o.band[533], static_cast<float>(kHalf * (mid + (1.0 - mid) / 64.0)));
  EXPECT_EQ(o.band[596], 0.5f);
  EXPECT_EQ(o.band[999], 0.5f);
}

TEST(StemGain, CadaMusicaComecaComOGanhoDoManifesto) {
  TempDir dir;
  const std::string m1 = writeSong(dir.path(), "musica-1", {constantStem("baixo", kSec, -6.0)});
  const std::string m2 = writeSong(dir.path(), "musica-2", {constantStem("baixo", kSec, -12.0)});
  Engine eng(256, {m1, m2});
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  ASSERT_EQ(pv_engine_set_stem_gain(eng.e, "baixo", 0.0f, 100), PV_OK);
  const Output o = render(eng.e, static_cast<uint32_t>(kSec + 1000));
  EXPECT_EQ(o.band[50], static_cast<float>(kHalf * std::pow(10.0, -6.0 / 20.0)));
  EXPECT_EQ(o.band[kSec - 1], 0.5f);
  // A troca de ganho não passa para a próxima música.
  EXPECT_EQ(o.band[kSec], static_cast<float>(kHalf * std::pow(10.0, -12.0 / 20.0)));
}

TEST(StemGain, ComandoDepoisDoFimDaMusicaEhDescartado) {
  TempDir dir;
  const std::string m1 = writeSong(dir.path(), "musica-1", {constantStem("baixo", kSec)});
  const std::string m2 = writeSong(dir.path(), "musica-2", {constantStem("baixo", kSec)});
  Engine eng(256, {m1, m2});
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  ASSERT_EQ(pv_engine_set_stem_gain(eng.e, "baixo", -40.0f, kSec + 100), PV_OK);
  const Output o = render(eng.e, static_cast<uint32_t>(kSec + 1000));
  EXPECT_EQ(o.band[kSec + 500], 0.5f);
  pv_stats s{};
  s.struct_size = sizeof(s);
  ASSERT_EQ(pv_engine_get_stats(eng.e, &s), PV_OK);
  EXPECT_EQ(s.late_commands, 1u);
}

TEST(StemGain, ErrosDeArgumentoEEstado) {
  pv_config cfg = nullConfig(256);
  pv_engine* e = nullptr;
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  EXPECT_EQ(pv_engine_set_stem_gain(e, "baixo", 0.0f, PV_NOW), PV_ERR_STATE);  // sem lista
  EXPECT_EQ(pv_engine_set_stem_gain(e, nullptr, 0.0f, PV_NOW), PV_ERR_INVALID_ARG);
  pv_engine_destroy(e);

  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {constantStem("baixo", kSec)});
  Engine eng(256, {m});
  EXPECT_EQ(pv_engine_set_stem_gain(eng.e, "nao-existe", 0.0f, PV_NOW), PV_ERR_INVALID_ARG);
  EXPECT_EQ(pv_engine_set_stem_gain(eng.e, "baixo", std::nanf(""), PV_NOW), PV_ERR_INVALID_ARG);
  EXPECT_EQ(pv_engine_set_stem_gain(eng.e, "baixo", -3.0f, -5), PV_ERR_INVALID_ARG);
  EXPECT_EQ(pv_engine_set_stem_gain(eng.e, "baixo", -3.0f, PV_NOW), PV_OK);
}
