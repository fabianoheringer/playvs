// Camadas de pad (spec 0018): loops independentes da playlist, somados ao bus do click.
#include <gtest/gtest.h>

#include <cmath>
#include <string>
#include <vector>

#include "playvs/engine.h"
#include "test_songs.h"

using namespace playvs_test;

namespace {

constexpr int64_t kSec = 48000;

std::string songWithClickAndBand(const fs::path& dir) {
  return writeSong(dir, "musica-1",
                   {StemDef{"click", "click", 1, 5 * kSec, [](int64_t, int) { return static_cast<int16_t>(0); }},
                    StemDef{"banda", "keys", 1, 5 * kSec, [](int64_t, int) { return static_cast<int16_t>(4096); }}});
}

// Pad de nível constante (valor 16 bits / 32768) com a duração dada.
std::string constantPad(const fs::path& dir, const std::string& name, int16_t level, int64_t frames = kSec) {
  writeWav16(dir / (name + ".wav"), 1, frames, [level](int64_t, int) { return level; });
  const std::u8string u8 = (dir / (name + ".wav")).u8string();
  return std::string(u8.begin(), u8.end());
}

struct Rig {
  explicit Rig(const std::string& manifest, uint32_t buffer = 256) {
    pv_config cfg = nullConfig(buffer);
    EXPECT_EQ(pv_engine_create(&cfg, &e), PV_OK);
    EXPECT_EQ(pv_engine_open_device(e), PV_OK);
    const char* p[1] = {manifest.c_str()};
    EXPECT_EQ(pv_engine_set_playlist(e, p, 1, 1), PV_OK);
  }
  ~Rig() { pv_engine_destroy(e); }
  pv_engine* e = nullptr;
};

}  // namespace

TEST(Pad, ToCaSozinhoComAMusicaParada) {
  TempDir dir;
  Rig r(songWithClickAndBand(dir.path()));
  ASSERT_EQ(pv_engine_pad_load(r.e, 0, constantPad(dir.path(), "a", 8192).c_str(), 0), PV_OK);
  // carregado mas desligado: silêncio
  EXPECT_EQ(render(r.e, 512).click.back(), 0.0f);
  ASSERT_EQ(pv_engine_pad_set(r.e, 0, 1, 0), PV_OK);
  const Output o = render(r.e, 1024);
  for (float v : o.click) EXPECT_FLOAT_EQ(v, 0.25f);
  for (float v : o.band) EXPECT_FLOAT_EQ(v, 0.0f);  // a banda não ganha pad
  pv_stats st{};
  st.struct_size = sizeof(st);
  ASSERT_EQ(pv_engine_get_stats(r.e, &st), PV_OK);
  EXPECT_EQ(st.transport, PV_TRANSPORT_STOPPED);
}

TEST(Pad, SomaComAMusicaTocandoSemMexerNela) {
  TempDir dir;
  Rig r(songWithClickAndBand(dir.path()));
  ASSERT_EQ(pv_engine_pad_load(r.e, 0, constantPad(dir.path(), "a", 8192).c_str(), 0), PV_OK);
  ASSERT_EQ(pv_engine_play(r.e, PV_NOW), PV_OK);
  render(r.e, 4096);
  ASSERT_EQ(pv_engine_pad_set(r.e, 0, 1, 0), PV_OK);
  const Output o = render(r.e, 2048);
  for (float v : o.click) EXPECT_FLOAT_EQ(v, 0.25f);  // click da música é silêncio
  for (float v : o.band) EXPECT_FLOAT_EQ(v, 4096.0f / 32768.0f);
  pv_stats st{};
  st.struct_size = sizeof(st);
  ASSERT_EQ(pv_engine_get_stats(r.e, &st), PV_OK);
  EXPECT_EQ(st.transport, PV_TRANSPORT_PLAYING);
  EXPECT_EQ(st.song_position_sample, 4096 + 2048);
  // parar a música com fade não leva o pad junto
  ASSERT_EQ(pv_engine_stop(r.e, PV_NOW), PV_OK);
  EXPECT_FLOAT_EQ(render(r.e, 256).click.back(), 0.25f);
}

TEST(Pad, FadeDeEntradaESaidaLinear) {
  TempDir dir;
  Rig r(songWithClickAndBand(dir.path()));
  ASSERT_EQ(pv_engine_pad_load(r.e, 0, constantPad(dir.path(), "a", 16384).c_str(), 0), PV_OK);  // 0,5
  ASSERT_EQ(pv_engine_pad_set(r.e, 0, 1, 1000), PV_OK);
  const Output in = render(r.e, 1200);
  EXPECT_NEAR(in.click[0], 0.5 * 1.0 / 1000.0, 1e-6);
  EXPECT_NEAR(in.click[499], 0.5 * 500.0 / 1000.0, 1e-6);
  EXPECT_NEAR(in.click[999], 0.5, 1e-6);
  EXPECT_NEAR(in.click[1199], 0.5, 1e-6);
  ASSERT_EQ(pv_engine_pad_set(r.e, 0, 0, 1000), PV_OK);
  const Output out = render(r.e, 1200);
  EXPECT_NEAR(out.click[499], 0.25, 1e-3);
  EXPECT_NEAR(out.click[1199], 0.0, 1e-9);
}

TEST(Pad, RepeteEmLoopSemEmenda) {
  TempDir dir;
  Rig r(songWithClickAndBand(dir.path()));
  const fs::path p = dir.path() / "rampa.wav";
  writeWav16(p, 1, 4800, [](int64_t k, int) { return static_cast<int16_t>(k); });
  const std::u8string u8 = p.u8string();
  ASSERT_EQ(pv_engine_pad_load(r.e, 0, std::string(u8.begin(), u8.end()).c_str(), 0), PV_OK);
  ASSERT_EQ(pv_engine_pad_set(r.e, 0, 1, 0), PV_OK);
  const Output o = render(r.e, 4800 * 3 + 100);
  for (int64_t i = 0; i < 4800 * 3 + 100; ++i) EXPECT_FLOAT_EQ(o.click[static_cast<std::size_t>(i)], static_cast<float>(i % 4800) / 32768.0f);
}

TEST(Pad, QuatroCamadasSomamECadaUmaTemSeuGanho) {
  TempDir dir;
  Rig r(songWithClickAndBand(dir.path()));
  for (int l = 0; l < PV_MAX_PAD_LAYERS; ++l) {
    ASSERT_EQ(pv_engine_pad_load(r.e, l, constantPad(dir.path(), "p" + std::to_string(l), 3277).c_str(), 0), PV_OK);  // 0,1
    ASSERT_EQ(pv_engine_pad_set(r.e, l, 1, 0), PV_OK);
  }
  EXPECT_NEAR(render(r.e, 256).click.back(), 0.4f, 1e-3);
  ASSERT_EQ(pv_engine_pad_set_gain(r.e, 3, -200.0f), PV_OK);  // praticamente mudo
  render(r.e, 256);
  EXPECT_NEAR(render(r.e, 256).click.back(), 0.3f, 1e-3);
  ASSERT_EQ(pv_engine_pad_set(r.e, 0, 0, 0), PV_OK);
  EXPECT_NEAR(render(r.e, 256).click.back(), 0.2f, 1e-3);
}

TEST(Pad, TrocarOLoopLigadoFazCrossfadeSemSalto) {
  TempDir dir;
  Rig r(songWithClickAndBand(dir.path()));
  ASSERT_EQ(pv_engine_pad_load(r.e, 0, constantPad(dir.path(), "a", 16384).c_str(), 0), PV_OK);  // 0,5
  ASSERT_EQ(pv_engine_pad_set(r.e, 0, 1, 0), PV_OK);
  render(r.e, 512);
  ASSERT_EQ(pv_engine_pad_load(r.e, 0, constantPad(dir.path(), "b", -16384).c_str(), 4800), PV_OK);  // -0,5
  const Output o = render(r.e, 6000);
  EXPECT_NEAR(o.click[0], 0.5f, 1e-3);
  for (std::size_t i = 1; i < 4800; ++i) EXPECT_LT(std::abs(o.click[i] - o.click[i - 1]), 0.01f) << i;
  EXPECT_NEAR(o.click[5999], -0.5f, 1e-6);
  // as trocas seguidas liberam os loops antigos sem tocar em memória em uso (ASan/TSan conferem)
  for (int k = 0; k < 20; ++k) {
    ASSERT_EQ(pv_engine_pad_load(r.e, 0, constantPad(dir.path(), "c", static_cast<int16_t>(1000 * k)).c_str(), 480), PV_OK);
    render(r.e, 1000);
  }
}

TEST(Pad, IgualComBlocosDiferentes) {
  TempDir dir;
  const std::string m = songWithClickAndBand(dir.path());
  const std::string a = constantPad(dir.path(), "a", 5000), b = constantPad(dir.path(), "b", -7000);
  auto run = [&](uint32_t buffer) {
    Rig r(m, buffer);
    EXPECT_EQ(pv_engine_pad_load(r.e, 0, a.c_str(), 0), PV_OK);
    EXPECT_EQ(pv_engine_pad_set(r.e, 0, 1, 3000), PV_OK);
    Output o1 = render(r.e, 8192);
    EXPECT_EQ(pv_engine_pad_load(r.e, 1, b.c_str(), 0), PV_OK);
    EXPECT_EQ(pv_engine_pad_set(r.e, 1, 1, 777), PV_OK);
    Output o2 = render(r.e, 8192);
    o1.click.insert(o1.click.end(), o2.click.begin(), o2.click.end());
    return o1.click;
  };
  const auto x = run(64), y = run(256);
  // os comandos valem no começo do bloco: com blocos iguais entre si na troca, o resultado é igual
  ASSERT_EQ(x.size(), y.size());
  EXPECT_EQ(x, y);
}

TEST(Pad, ErrosDeArgumentoEArquivo) {
  TempDir dir;
  Rig r(songWithClickAndBand(dir.path()));
  const std::string ok = constantPad(dir.path(), "a", 100);
  EXPECT_EQ(pv_engine_pad_load(r.e, -1, ok.c_str(), 0), PV_ERR_INVALID_ARG);
  EXPECT_EQ(pv_engine_pad_load(r.e, PV_MAX_PAD_LAYERS, ok.c_str(), 0), PV_ERR_INVALID_ARG);  // quinta camada
  EXPECT_EQ(pv_engine_pad_load(r.e, 0, nullptr, 0), PV_ERR_INVALID_ARG);
  EXPECT_EQ(pv_engine_pad_load(r.e, 0, (dir.path() / "nao-existe.wav").string().c_str(), 0), PV_ERR_IO);
  EXPECT_EQ(pv_engine_pad_load(r.e, 0, constantPad(dir.path(), "curto", 100, 100).c_str(), 0), PV_ERR_INVALID_ARG);
  EXPECT_EQ(pv_engine_pad_set(r.e, 0, 1, 0), PV_ERR_STATE);  // nada carregado
  EXPECT_EQ(pv_engine_pad_set_gain(r.e, 9, 0.0f), PV_ERR_INVALID_ARG);
}
