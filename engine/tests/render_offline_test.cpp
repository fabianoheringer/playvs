// Renderização offline no dispositivo nulo (spec 0002, R10 e A7 em versão inicial).
#include <gtest/gtest.h>

#include <cmath>
#include <vector>

#include "playvs/engine.h"
#include "test_songs.h"

using namespace playvs_test;

namespace {

// Música de teste com click (bus de click) e um seno estéreo (bus da banda).
std::string writeTestSong(const fs::path& dir) {
  return writeSong(dir, "musica-1",
                   {StemDef{"click", "click", 1, 3 * 48000,
                            [](int64_t k, int) { return static_cast<int16_t>(k % 24000 < 480 ? 12000 : 0); }},
                    StemDef{"teclado", "keys", 2, 3 * 48000, [](int64_t k, int c) {
                              return static_cast<int16_t>(8000.0 * std::sin(0.0287 * static_cast<double>(k) + c));
                            }}});
}

Output renderWith(const std::string& manifest, uint32_t buffer, uint32_t frames, int64_t playAt) {
  pv_engine* e = nullptr;
  pv_config cfg = nullConfig(buffer);
  EXPECT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  EXPECT_EQ(pv_engine_open_device(e), PV_OK);
  const char* paths[1] = {manifest.c_str()};
  EXPECT_EQ(pv_engine_set_playlist(e, paths, 1, 1), PV_OK);
  EXPECT_EQ(pv_engine_play(e, playAt), PV_OK);
  Output r = render(e, frames);
  pv_engine_destroy(e);
  return r;
}

}  // namespace

TEST(RenderOffline, RecusaTaxaDiferenteDe48k) {
  pv_config cfg = nullConfig(256);
  cfg.sample_rate = 44100;
  pv_engine* e = nullptr;
  EXPECT_EQ(pv_engine_create(&cfg, &e), PV_ERR_FORMAT);
}

TEST(RenderOffline, AparelhoRealAindaNaoExisteNoEsqueleto) {
  pv_config cfg = nullConfig(256);
  cfg.device_type = PV_DEVICE_ASIO;
  pv_engine* e = nullptr;
  EXPECT_EQ(pv_engine_create(&cfg, &e), PV_ERR_DEVICE);
}

TEST(RenderOffline, IgualComBlocosDe64_128e256) {
  TempDir dir;
  const std::string m = writeTestSong(dir.path());
  constexpr uint32_t kFrames = 48000 * 7 + 77;  // passa pela repetição da música
  const Output a = renderWith(m, 64, kFrames, 1000);
  const Output b = renderWith(m, 128, kFrames, 1000);
  const Output c = renderWith(m, 256, kFrames, 1000);
  EXPECT_EQ(a.click, b.click);
  EXPECT_EQ(a.click, c.click);
  EXPECT_EQ(a.band, b.band);
  EXPECT_EQ(a.band, c.band);
}

TEST(RenderOffline, PlayComecaNaAmostraExata) {
  TempDir dir;
  const std::string m = writeTestSong(dir.path());
  constexpr int64_t kAt = 12345;  // no meio de um bloco de 256
  const Output r = renderWith(m, 256, 20000, kAt);
  for (int64_t i = 0; i < kAt; ++i) {
    ASSERT_EQ(r.band[static_cast<size_t>(i)], 0.0f) << "amostra " << i;
    ASSERT_EQ(r.click[static_cast<size_t>(i)], 0.0f) << "amostra " << i;
  }
  // A primeira amostra tocada é a posição 0 da música: o click da batida 0 começa em kAt.
  EXPECT_EQ(r.click[kAt], 12000.0f / 32768.0f);
  EXPECT_NE(r.band[kAt + 1], 0.0f);
}

TEST(RenderOffline, ClickSoNaSaida1BandaSoNaSaida2) {
  TempDir dir;
  const std::string m = writeTestSong(dir.path());
  const Output r = renderWith(m, 256, 48000, 0);
  // Fora dos 10 ms do click, o canal de click é silêncio absoluto.
  for (size_t i = 480; i < 24000; ++i) ASSERT_EQ(r.click[i], 0.0f) << "amostra " << i;
  for (size_t i = 0; i < 480; ++i) ASSERT_EQ(r.click[i], 12000.0f / 32768.0f) << "amostra " << i;
  double bandEnergy = 0;
  for (float v : r.band) bandEnergy += static_cast<double>(v) * v;
  EXPECT_GT(bandEnergy, 0.0);
}

TEST(RenderOffline, ComandoAtrasadoVaiParaOProximoBlocoEConta) {
  TempDir dir;
  const std::string m = writeTestSong(dir.path());
  pv_engine* e = nullptr;
  pv_config cfg = nullConfig(256);
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  ASSERT_EQ(pv_engine_open_device(e), PV_OK);
  const char* paths[1] = {m.c_str()};
  ASSERT_EQ(pv_engine_set_playlist(e, paths, 1, 1), PV_OK);
  std::vector<float> l(1024), r(1024);
  float* chans[2] = {l.data(), r.data()};
  ASSERT_EQ(pv_engine_render_offline(e, chans, 2, 1024), PV_OK);
  ASSERT_EQ(pv_engine_play(e, 10), PV_OK);  // já passou
  ASSERT_EQ(pv_engine_render_offline(e, chans, 2, 256), PV_OK);
  pv_stats s{};
  s.struct_size = sizeof(s);
  ASSERT_EQ(pv_engine_get_stats(e, &s), PV_OK);
  EXPECT_EQ(s.late_commands, 1u);
  EXPECT_EQ(s.transport, PV_TRANSPORT_PLAYING);
  EXPECT_EQ(s.clock_sample, 1280);

  bool sawLate = false, sawStarted = false;
  pv_event ev{};
  while (pv_engine_poll_event(e, &ev) == 1) {
    EXPECT_EQ(ev.struct_size, sizeof(pv_event));
    if (ev.type == PV_EV_LATE_COMMAND) sawLate = true;
    if (ev.type == PV_EV_SONG_STARTED) {
      sawStarted = true;
      EXPECT_EQ(ev.clock_sample, 1024);
      EXPECT_STREQ(ev.detail, "musica-1");
    }
  }
  EXPECT_TRUE(sawLate);
  EXPECT_TRUE(sawStarted);
  pv_engine_destroy(e);
}

TEST(RenderOffline, FilaDeComandosCheiaDevolveErroNaHora) {
  pv_engine* e = nullptr;
  pv_config cfg = nullConfig(256);
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  int ok = 0;
  pv_result last = PV_OK;
  for (int i = 0; i < 300; ++i) {
    last = pv_engine_stop(e, PV_NOW);
    if (last == PV_OK) ++ok;
  }
  EXPECT_EQ(ok, 256);
  EXPECT_EQ(last, PV_ERR_QUEUE_FULL);
  pv_engine_destroy(e);
}
