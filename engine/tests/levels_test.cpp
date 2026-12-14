// Medidores de nível por stem e por bus (spec 0004, R34 e A32). Também prova que o motor não
// normaliza nem atenua: com fader e perfil em 0 dB, a amostra sai igual à do arquivo.
#include <gtest/gtest.h>

#include <cmath>
#include <string>
#include <vector>

#include "playvs/engine.h"
#include "test_songs.h"

using namespace playvs_test;

namespace {

constexpr int64_t kSec = 48000;

double db(double linear) { return 20.0 * std::log10(linear); }

pv_levels levelsOf(pv_engine* e) {
  pv_levels l{};
  l.struct_size = sizeof(l);
  EXPECT_EQ(pv_engine_get_levels(e, &l), PV_OK);
  return l;
}

struct Engine {
  Engine(uint32_t buffer, const std::string& song) {
    pv_config cfg = nullConfig(buffer);
    EXPECT_EQ(pv_engine_create(&cfg, &e), PV_OK);
    EXPECT_EQ(pv_engine_open_device(e), PV_OK);
    const char* p = song.c_str();
    EXPECT_EQ(pv_engine_set_playlist(e, &p, 1, 0), PV_OK);
  }
  ~Engine() { pv_engine_destroy(e); }
  pv_engine* e = nullptr;
};

// Seno de 1 kHz com pico `amp` (16 bits).
SampleFn sine(double amp) {
  return [amp](int64_t k, int) {
    return static_cast<int16_t>(std::lround(amp * 32767.0 * std::sin(2.0 * 3.14159265358979323846 * 1000.0 * k / 48000.0)));
  };
}

}  // namespace

// A32: seno de pico -6 dBFS no baixo e -20 dBFS no teclado; os medidores mostram esses picos
// (±0,1 dB) e o RMS do seno (pico - 3 dB); a saída da banda tem o mesmo pico do arquivo.
TEST(Levels, A32_PicoERmsPorStemEPorBus) {
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1",
                                  {StemDef{"click", "click", 1, 3 * kSec, sine(0.25)},
                                   StemDef{"baixo", "bass", 1, 3 * kSec, sine(0.5)},
                                   StemDef{"teclado", "keys", 2, 3 * kSec, sine(0.1)}});
  for (uint32_t block : {64u, 256u}) {
    Engine eng(block, m);
    ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
    const Output o = render(eng.e, static_cast<uint32_t>(kSec));
    const pv_levels l = levelsOf(eng.e);
    EXPECT_EQ(l.song_index, 0);
    ASSERT_EQ(l.stem_count, 3u);
    EXPECT_NEAR(db(l.stem_peak[0]), db(0.25), 0.1);
    EXPECT_NEAR(db(l.stem_peak[1]), db(0.5), 0.1);
    EXPECT_NEAR(db(l.stem_peak[2]), db(0.1), 0.1);  // estéreo igual nos dois lados: (E+D)/2 não perde nada
    EXPECT_NEAR(db(l.stem_rms[1]), db(0.5) - 3.01, 0.2);
    EXPECT_NEAR(db(l.bus_peak[PV_BUS_CLICK]), db(0.25), 0.1);
    float outPeak = 0;
    for (float v : o.band) outPeak = std::max(outPeak, std::abs(v));
    EXPECT_NEAR(db(outPeak), db(0.6), 0.1) << "sem normalização: 0,5 + 0,1 em fase";
    EXPECT_NEAR(db(l.bus_peak[PV_BUS_BAND]), db(outPeak), 0.1);
  }
}

// O medidor do stem é depois do fader: -12 dB no fader tira 12 dB do pico.
TEST(Levels, MedidorDoStemDepoisDoFader) {
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {StemDef{"baixo", "bass", 1, 2 * kSec, sine(0.5)}});
  Engine eng(128, m);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  render(eng.e, 4800);
  ASSERT_EQ(pv_engine_set_stem_gain(eng.e, "baixo", -12.0f, PV_NOW), PV_OK);
  render(eng.e, static_cast<uint32_t>(kSec));  // 1 s: o pico antigo já caiu 20 dB
  EXPECT_NEAR(db(levelsOf(eng.e).stem_peak[0]), db(0.5) - 12.0, 0.1);
}

// Pico acima de 0 dBFS no bus aparece no medidor (antes do limite) e junto com o corte contado.
TEST(Levels, BusMostraPicoAcimaDeZeroDb) {
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1",
                                  {StemDef{"a", "bass", 1, 2 * kSec, sine(0.9)}, StemDef{"b", "keys", 1, 2 * kSec, sine(0.9)}});
  Engine eng(128, m);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  render(eng.e, 9600);
  EXPECT_GT(levelsOf(eng.e).bus_peak[PV_BUS_BAND], 1.7f);
  EXPECT_GT(stats(eng.e).clipped_samples[PV_BUS_BAND], 0u);
}

// Parado, o pico cai 20 dB por segundo e o RMS cai com a constante de 300 ms.
TEST(Levels, ParadoOsMedidoresCaem) {
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {StemDef{"baixo", "bass", 1, 2 * kSec, sine(0.5)}});
  Engine eng(128, m);
  ASSERT_EQ(pv_engine_play(eng.e, 0), PV_OK);
  render(eng.e, 4800);
  const float before = levelsOf(eng.e).stem_peak[0];
  ASSERT_EQ(pv_engine_stop(eng.e, PV_NOW), PV_OK);
  render(eng.e, static_cast<uint32_t>(kSec));
  const pv_levels l = levelsOf(eng.e);
  EXPECT_NEAR(db(l.stem_peak[0]), db(before) - 20.0, 0.2);
  EXPECT_LT(db(l.stem_rms[0]), db(0.5) - 3.01 - 14.0);  // 1 s com constante de 300 ms: -14,5 dB
}

TEST(Levels, ArgumentosInvalidos) {
  pv_levels l{};
  l.struct_size = sizeof(l);
  EXPECT_EQ(pv_engine_get_levels(nullptr, &l), PV_ERR_INVALID_ARG);
  pv_config cfg = nullConfig(128);
  pv_engine* e = nullptr;
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  l.struct_size = 8;
  EXPECT_EQ(pv_engine_get_levels(e, &l), PV_ERR_INVALID_ARG);
  l.struct_size = sizeof(l);
  EXPECT_EQ(pv_engine_get_levels(e, &l), PV_OK);
  EXPECT_EQ(l.stem_count, 0u);
  EXPECT_EQ(l.song_index, -1);
  pv_engine_destroy(e);
}
