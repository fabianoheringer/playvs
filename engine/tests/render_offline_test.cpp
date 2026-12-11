// Renderização offline no dispositivo nulo (spec 0002, A6/A7 em versão inicial).
#include <gtest/gtest.h>

#include <cmath>
#include <vector>

#include "playvs/engine.h"

namespace {

struct Render {
  std::vector<float> click, band;
};

pv_config nullConfig(uint32_t buffer) {
  pv_config c{};
  c.struct_size = sizeof(c);
  c.sample_rate = 48000;
  c.buffer_frames = buffer;
  c.read_ahead_ms = 2000;
  c.device_type = PV_DEVICE_NULL;
  c.loopback_input = -1;
  return c;
}

Render renderWith(uint32_t buffer, uint32_t frames, int64_t playAt) {
  pv_engine* e = nullptr;
  pv_config cfg = nullConfig(buffer);
  EXPECT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  EXPECT_EQ(pv_engine_open_device(e), PV_OK);
  EXPECT_EQ(pv_engine_play(e, playAt), PV_OK);
  Render r{std::vector<float>(frames), std::vector<float>(frames)};
  float* chans[2] = {r.click.data(), r.band.data()};
  EXPECT_EQ(pv_engine_render_offline(e, chans, 2, frames), PV_OK);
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
  constexpr uint32_t kFrames = 48000 * 2 + 77;
  const Render a = renderWith(64, kFrames, 1000);
  const Render b = renderWith(128, kFrames, 1000);
  const Render c = renderWith(256, kFrames, 1000);
  EXPECT_EQ(a.click, b.click);
  EXPECT_EQ(a.click, c.click);
  EXPECT_EQ(a.band, b.band);
  EXPECT_EQ(a.band, c.band);
}

TEST(RenderOffline, PlayComecaNaAmostraExata) {
  constexpr int64_t kAt = 12345;  // no meio de um bloco de 256
  const Render r = renderWith(256, 20000, kAt);
  for (int64_t i = 0; i < kAt; ++i) ASSERT_EQ(r.band[static_cast<size_t>(i)], 0.0f) << "amostra " << i;
  // Primeira amostra tocada é a posição 0 da música: seno em fase 0 vale 0, a seguinte não.
  EXPECT_EQ(r.band[kAt], 0.0f);
  EXPECT_NE(r.band[kAt + 1], 0.0f);
  // O click da batida 0 começa em kAt e fica só no canal de click.
  EXPECT_NE(r.click[kAt + 1], 0.0f);
}

TEST(RenderOffline, ClickSoNaSaida1BandaSoNaSaida2) {
  const Render r = renderWith(256, 48000, 0);
  // Fora dos 10 ms do click, o canal de click é silêncio absoluto.
  for (size_t i = 480; i < 24000; ++i) ASSERT_EQ(r.click[i], 0.0f) << "amostra " << i;
  double bandEnergy = 0;
  for (float v : r.band) bandEnergy += static_cast<double>(v) * v;
  EXPECT_GT(bandEnergy, 0.0);
}

TEST(RenderOffline, ComandoAtrasadoVaiParaOProximoBlocoEConta) {
  pv_engine* e = nullptr;
  pv_config cfg = nullConfig(256);
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  ASSERT_EQ(pv_engine_open_device(e), PV_OK);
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
