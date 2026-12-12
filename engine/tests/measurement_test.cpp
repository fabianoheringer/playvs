// Medição e regras de tempo real (spec 0002, R6, R8, R13; A8 e A18).
#include <gtest/gtest.h>

#include <atomic>
#include <cmath>
#include <string>
#include <thread>
#include <vector>

#include "cpu_meter.h"
#include "engine_internal.h"
#include "fpu.h"
#include "missed_detector.h"
#include "playvs/engine.h"
#include "playvs/stem_gen.h"
#include "seqlock.h"
#include "test_songs.h"

using namespace playvs_test;

namespace {

struct Wide {
  uint64_t a, b, c, d, e;
};

int countType(const std::vector<pv_event>& evs, int32_t type) {
  int n = 0;
  for (const auto& e : evs) n += e.type == type ? 1 : 0;
  return n;
}

}  // namespace

// O leitor nunca vê campos de momentos diferentes (roda também no ThreadSanitizer).
TEST(Seqlock, LeitorNuncaVeInstantaneoMisturado) {
  playvs::Seqlock<Wide> lock;
  std::atomic<bool> stop{false};
  std::thread writer([&] {
    for (uint64_t i = 1; !stop.load(); ++i) lock.store(Wide{i, i, i, i, i});
  });
  int bad = 0;
  for (int k = 0; k < 200000; ++k) {
    const Wide w = lock.load();
    if (w.a != w.b || w.b != w.c || w.c != w.d || w.d != w.e) ++bad;
  }
  stop.store(true);
  writer.join();
  EXPECT_EQ(bad, 0);
}

TEST(CpuMeter, MediaPercentil99EPicoDaJanela) {
  playvs::CpuMeter m;
  for (int i = 0; i < 990; ++i) m.record(0.10);
  for (int i = 0; i < 10; ++i) m.record(0.40);
  const auto w = m.takeWindow();
  EXPECT_EQ(w.callbacks, 1000u);
  EXPECT_NEAR(w.mean, 0.103, 1e-6);
  EXPECT_NEAR(w.p99, 0.101, 1e-6);  // o 990º callback ainda é de 10%
  EXPECT_NEAR(w.peak, 0.40, 1e-6);
  m.record(0.25);
  const auto w2 = m.takeWindow();  // só o que veio depois
  EXPECT_EQ(w2.callbacks, 1u);
  EXPECT_NEAR(w2.peak, 0.25, 1e-6);
  EXPECT_NEAR(m.peakTotal(), 0.40, 1e-6);
}

// Buffer perdido: rajadas e deriva do relógio não contam; um buraco de verdade conta.
TEST(MissedBufferDetector, RajadasEDerivaNaoContamBuracoConta) {
  for (double ppm : {0.0, 200.0, -200.0}) {
    playvs::MissedBufferDetector d;
    d.reset(48000, 256);
    const double rate = 48000.0 * (1.0 + ppm * 1e-6);
    uint64_t missed = 0;
    for (int tick = 0; tick < 6000; ++tick) {  // 60 s em passos de 10 ms
      const double t = tick * 0.01;
      // Entrega em rajadas de 2 buffers.
      const auto buffers = static_cast<int64_t>(std::floor(t * rate / 512.0)) * 2;
      missed += d.update(t, buffers * 256);
    }
    EXPECT_EQ(missed, 0u) << ppm << " ppm";
  }

  playvs::MissedBufferDetector d;
  d.reset(48000, 256);
  uint64_t missed = 0;
  int64_t lost = 0;
  for (int tick = 0; tick < 3000; ++tick) {
    const double t = tick * 0.01;
    if (tick == 1500) lost = 3 * 256;  // o driver pulou 3 buffers
    const auto buffers = static_cast<int64_t>(std::floor(t * 48000.0 / 256.0));
    missed += d.update(t, buffers * 256 - lost);
  }
  EXPECT_EQ(missed, 3u);
}

// Aparelho USB simulado como o da UMC202HD no notebook: o relógio da interface anda `ppm`
// diferente do monotônico, cada callback chega com 0 a `jitterMs` de atraso e a linha de
// controle consulta a cada 10 ms. `drops` lista os callbacks que o driver pulou.
// Trecho em que o driver atrasa a entrega (sem perder áudio) e depois põe em dia.
struct Lag {
  double start, seconds, ms;
};

uint64_t simulateMissed(double ppm, double jitterMs, double seconds, uint32_t buffer,
                        const std::vector<int64_t>& drops = {}, const std::vector<Lag>& lags = {}) {
  playvs::MissedBufferDetector d;
  d.reset(48000, buffer);
  const double period = buffer / (48000.0 * (1.0 + ppm * 1e-6));
  uint64_t rng = 0x2545F4914F6CDD1Dull;
  auto uniform = [&rng] {
    rng ^= rng << 13;
    rng ^= rng >> 7;
    rng ^= rng << 17;
    return static_cast<double>(rng >> 11) / 9007199254740992.0;
  };
  uint64_t missed = 0;
  int64_t k = 0;          // próximo callback
  int64_t delivered = 0;  // amostras entregues
  double nextArrival = period + uniform() * jitterMs * 1e-3;
  std::size_t nextDrop = 0;
  for (double t = 0.01; t < seconds; t += 0.01) {
    while (nextArrival <= t) {
      if (nextDrop < drops.size() && drops[nextDrop] == k) ++nextDrop;  // o driver pulou este
      else delivered += buffer;
      ++k;
      nextArrival = static_cast<double>(k + 1) * period + uniform() * jitterMs * 1e-3;
      for (const Lag& l : lags)
        if (nextArrival >= l.start && nextArrival < l.start + l.seconds) nextArrival += l.ms * 1e-3;
    }
    missed += d.update(t, delivered);
  }
  return missed;
}

// Defeito visto no notebook (12/12/2026): 9 "buffers perdidos" em 3 min, um a cada ~20 s, sem
// nenhuma falha no teste de retorno. Era a deriva do relógio da UMC somada ao atraso irregular
// dos callbacks USB, que o detector não corrigia.
TEST(MissedBufferDetector, DerivaEAtrasoIrregularDoUsbNaoContam) {
  for (uint32_t buffer : {128u, 256u}) {
    for (double ppm : {-500.0, -300.0, 0.0, 300.0, 500.0}) {
      EXPECT_EQ(simulateMissed(ppm, 3.0, 300.0, buffer), 0u) << ppm << " ppm, buffer " << buffer;
    }
  }
}

// Defeito visto no A1 (12/12/2026, 4 h na UMC202HD, deriva de +247 ppm): 3 buffers perdidos
// entre 12h05 e 12h11 sem degrau nenhum no relógio e sem falha no teste de retorno. O driver
// atrasou a entrega por alguns segundos e depois pôs em dia; o detector contava e, com a
// reta da deriva puxada pelo crédito falso, contava de novo dezenas de segundos depois.
TEST(MissedBufferDetector, AtrasoTemporarioDoDriverSemPerdaNaoConta) {
  for (double ppm : {-250.0, 250.0}) {
    const std::vector<Lag> lags = {{600.0, 0.8, 6.0}, {1200.0, 2.0, 5.0}, {1800.0, 1.0, 9.0}, {1830.0, 0.7, 7.0}};
    EXPECT_EQ(simulateMissed(ppm, 3.0, 2400.0, 256, {}, lags), 0u) << ppm << " ppm";
  }
}

TEST(MissedBufferDetector, BuracosDeVerdadeContamComDerivaEAtraso) {
  for (double ppm : {-300.0, 300.0}) {
    // Um buffer em 30 s, dois seguidos em 90 s, um em 150 s, já com a deriva estimada.
    EXPECT_EQ(simulateMissed(ppm, 3.0, 200.0, 256, {5625, 16875, 16876, 28125}), 4u) << ppm << " ppm";
  }
}

TEST(Fpu, ScopedFlushToZeroLigaEVolta) {
  const playvs::FpuState before = playvs::readFpuState();
  {
    const playvs::ScopedFlushToZero ftz;
    if (playvs::kFlushToZeroBits != 0) {
      EXPECT_TRUE(playvs::flushToZeroEnabled());
    }
  }
  EXPECT_EQ(playvs::readFpuState(), before);
}

// A8: FTZ e DAZ ligados dentro do callback do dispositivo nulo, e o tempo do callback com 24
// stems e 256 amostras tem o percentil 99 abaixo de 50% do período.
TEST(Measurement, A8_FtzDazNoCallbackECpuAbaixoDe50PorCento) {
  TempDir dir;
  playvs::stemgen::Options opt;
  opt.out = dir.path();
  opt.songs = 1;
  opt.minutes = 0.25;  // 15 s, 24 stems
  std::string err;
  ASSERT_TRUE(playvs::stemgen::generate(opt, &err)) << err;
  const std::u8string u8 = (dir.path() / "musica-1" / playvs::stemgen::kManifestName).u8string();
  const std::string manifest(u8.begin(), u8.end());

  pv_config cfg = nullConfig(256);
  pv_engine* e = nullptr;
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  ASSERT_EQ(pv_engine_open_device(e), PV_OK);
  const char* paths[1] = {manifest.c_str()};
  ASSERT_EQ(pv_engine_set_playlist(e, paths, 1, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(e, 0), PV_OK);
  const playvs::FpuState before = playvs::readFpuState();
  render(e, 12 * 48000);
  EXPECT_EQ(playvs::readFpuState(), before) << "a renderização devolve o estado da linha do cliente";
  if (playvs::kFlushToZeroBits != 0) {
    EXPECT_TRUE(playvs::testing_hooks::flushToZeroSeenInCallback(e));
  }

  const pv_stats s = stats(e);
  EXPECT_EQ(s.callbacks, 12u * 48000u / 256u);
  EXPECT_GT(s.cpu_mean_10s, 0.0f);
  EXPECT_GT(s.cpu_peak_total, 0.0f);
  EXPECT_LT(s.cpu_p99_10s, 0.5f) << "percentil 99 da CPU do callback";
  EXPECT_LE(s.cpu_mean_10s, s.cpu_peak_10s);
  EXPECT_GT(s.private_bytes, 0u);
  EXPECT_EQ(s.disk_underruns, 0u);
  pv_engine_destroy(e);
}

// A18: dispositivo nulo informando 44,1 kHz na abertura, e depois mudando com o motor aberto.
TEST(Measurement, A18_TaxaDiferenteDe48kNaoToca) {
  pv_config cfg = nullConfig(256);
  pv_engine* e = nullptr;
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  playvs::testing_hooks::setNullDeviceSampleRate(e, 44100);
  EXPECT_EQ(pv_engine_open_device(e), PV_ERR_FORMAT);
  auto evs = drainEvents(e);
  EXPECT_EQ(countType(evs, PV_EV_SAMPLE_RATE_CHANGED), 1);
  EXPECT_EQ(countType(evs, PV_EV_ERROR), 1);

  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {markerStem(1, 48000)});
  playvs::testing_hooks::setNullDeviceSampleRate(e, 48000);
  ASSERT_EQ(pv_engine_open_device(e), PV_OK);
  const char* paths[1] = {m.c_str()};
  ASSERT_EQ(pv_engine_set_playlist(e, paths, 1, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(e, 0), PV_OK);
  Output o = render(e, 512);
  EXPECT_EQ(o.band[100], markerFloat(1, 100));
  drainEvents(e);

  playvs::testing_hooks::setNullDeviceSampleRate(e, 44100);
  std::vector<float> l(512), r(512);
  float* chans[2] = {l.data(), r.data()};
  EXPECT_EQ(pv_engine_render_offline(e, chans, 2, 512), PV_ERR_FORMAT);
  EXPECT_EQ(pv_engine_play(e, PV_NOW), PV_ERR_FORMAT);
  evs = drainEvents(e);
  EXPECT_EQ(countType(evs, PV_EV_SAMPLE_RATE_CHANGED), 1);
  EXPECT_EQ(countType(evs, PV_EV_ERROR), 1);
  pv_engine_destroy(e);
}
