// Teste de retorno e latência (spec 0002, R4, R5; A4 e A16: o detector pega 10 de 10 quedas
// provocadas de 1 a 256 amostras, inclusive 48, 96 e 241, quase múltiplas do período do tom).
#include <gtest/gtest.h>

#include <cmath>
#include <cstdint>
#include <numbers>
#include <vector>

#include "loopback.h"
#include "loopback_checker.h"

using playvs::PilotVerifier;

namespace {

// Ruído gaussiano determinístico (soma de 4 uniformes), desvio padrão sigma.
struct Noise {
  uint64_t s = 0x9E3779B97F4A7C15ull;
  double next(double sigma) {
    double acc = 0;
    for (int i = 0; i < 4; ++i) {
      s = s * 6364136223846793005ull + 1442695040888963407ull;
      acc += static_cast<double>(s >> 11) / 9007199254740992.0 - 0.5;
    }
    return acc * sigma * std::sqrt(3.0);
  }
};

// Tom piloto como volta pelo cabo: ganho, inversão, deriva em ppm e ruído de -80 dBFS.
std::vector<float> pilot(int64_t frames, double gain = 0.7, double ppm = 0.0, double phase0 = 0.3) {
  std::vector<float> x(static_cast<std::size_t>(frames));
  Noise noise;
  const double w = 2.0 * std::numbers::pi * playvs::kPilotHz * (1.0 + ppm * 1e-6) / 48000.0;
  for (int64_t m = 0; m < frames; ++m)
    x[static_cast<std::size_t>(m)] =
        static_cast<float>(gain * playvs::kPilotAmplitude * std::sin(w * static_cast<double>(m) + phase0) +
                           noise.next(1e-4));
  return x;
}

uint64_t run(const std::vector<float>& x, PilotVerifier& v) {
  for (std::size_t i = 0; i < x.size(); i += 256)
    v.process(x.data() + i, static_cast<uint32_t>(std::min<std::size_t>(256, x.size() - i)));
  return v.glitchCount();
}

}  // namespace

TEST(PilotVerifier, SinalLimpoNaoGeraFalhaComGanhoEInversao) {
  for (double gain : {0.7, -0.4, 1.0}) {
    PilotVerifier v;
    EXPECT_EQ(run(pilot(20 * 48000, gain), v), 0u) << "ganho " << gain;
    EXPECT_TRUE(v.locked());
    EXPECT_NEAR(v.amplitude(), std::abs(gain) * playvs::kPilotAmplitude, 0.002);
  }
}

// listen (configuração C): o tom vem de outro aparelho, com outro relógio.
TEST(PilotVerifier, DerivaDoRelogioDeOutroAparelhoNaoGeraFalha) {
  for (double ppm : {-150.0, -40.0, 60.0, 150.0}) {
    PilotVerifier v;
    EXPECT_EQ(run(pilot(60 * 48000, 0.5, ppm), v), 0u) << ppm << " ppm";
  }
}

TEST(PilotVerifier, A16_PegaDezDeDezQuedasDe1a256Amostras) {
  for (int k : {1, 2, 7, 33, 48, 96, 128, 241, 255, 256}) {
    for (double ppm : {0.0, 100.0}) {
      const std::vector<float> clean = pilot(4 * 48000 + 10 * 14400, 0.6, ppm);
      std::vector<float> x;
      x.reserve(clean.size());
      // Uma queda de k amostras a cada 0,3 s, depois de 1 s para travar.
      int64_t next = 48000;
      int drops = 0;
      for (int64_t m = 0; m < static_cast<int64_t>(clean.size()); ++m) {
        if (m == next && drops < 10) {
          m += k - 1;  // pula k amostras
          next += 14400;
          ++drops;
          continue;
        }
        x.push_back(clean[static_cast<std::size_t>(m)]);
      }
      ASSERT_EQ(drops, 10);
      PilotVerifier v;
      EXPECT_EQ(run(x, v), 10u) << "queda de " << k << " amostras, " << ppm << " ppm";
    }
  }
}

TEST(PilotVerifier, BuracoDeSilencioSemPularTempoEhPego) {
  std::vector<float> x = pilot(5 * 48000);
  for (int i = 0; i < 32; ++i) x[2 * 48000 + 1000 + static_cast<std::size_t>(i)] = 0.0f;
  PilotVerifier v;
  EXPECT_EQ(run(x, v), 1u);
}

TEST(PilotVerifier, CaboSoltoContaUmaVezEVoltaATravar) {
  std::vector<float> x = pilot(6 * 48000);
  for (int i = 0; i < 48000; ++i) x[2 * 48000 + static_cast<std::size_t>(i)] = 0.0f;
  PilotVerifier v;
  EXPECT_EQ(run(x, v), 1u);
  EXPECT_TRUE(v.locked());
}

TEST(Latency, AchaOAtrasoDoChirpPorCorrelacao) {
  const std::vector<float> chirp = playvs::makeChirp();
  for (int32_t delay : {0, 1, 37, 288, 512, 1234, 10000, 23000}) {
    std::vector<float> in(playvs::kMaxLatencyFrames + playvs::kChirpFrames + 100);
    Noise noise;
    for (auto& v : in) v = static_cast<float>(noise.next(1e-4));
    for (std::size_t k = 0; k < chirp.size() && delay + k < in.size(); ++k)
      in[static_cast<std::size_t>(delay) + k] += -0.6f * chirp[k];
    EXPECT_EQ(playvs::findChirpDelay(chirp, in.data(), static_cast<uint32_t>(in.size())), delay);
  }
  // Sem cabo: só ruído, ou o tom piloto de outro aparelho.
  std::vector<float> noiseOnly(playvs::kMaxLatencyFrames + playvs::kChirpFrames);
  Noise noise;
  for (auto& v : noiseOnly) v = static_cast<float>(noise.next(1e-3));
  EXPECT_EQ(playvs::findChirpDelay(chirp, noiseOnly.data(), static_cast<uint32_t>(noiseOnly.size())), -1);
  const std::vector<float> tone = pilot(playvs::kMaxLatencyFrames + playvs::kChirpFrames);
  EXPECT_EQ(playvs::findChirpDelay(chirp, tone.data(), static_cast<uint32_t>(tone.size())), -1);
}

// O roteiro do teste de retorno, simulado sem aparelho: o callback de 256 amostras escreve a
// saída e guarda a entrada atrasada 1.234 amostras pelo "cabo"; o verificador roda a cada bloco.
namespace {

struct Cable {
  playvs::LoopbackChecker& checker;
  int32_t delay;
  std::vector<float> history = std::vector<float>(48000 * 20, 0.0f);
  int64_t pos = 0;
  int64_t dropped = 0;
  std::vector<float> out = std::vector<float>(256), in = std::vector<float>(256);

  void block() {
    for (uint32_t k = 0; k < 256; ++k) {
      const int64_t src = pos + k - delay + dropped;
      in[k] = src >= 0 && src < pos ? 0.6f * history[static_cast<std::size_t>(src)] : 0.0f;
    }
    checker.capture(pos, in.data(), 256);
    checker.render(pos, out.data(), 256);
    for (uint32_t k = 0; k < 256; ++k) history[static_cast<std::size_t>(pos + k)] = out[k];
    pos += 256;
    checker.step();
  }
  void run(int64_t until) {
    while (pos < until) block();
  }
};

}  // namespace

TEST(LoopbackChecker, MedeDezVezesEDepoisVerificaOTomPiloto) {
  playvs::LoopbackChecker checker;
  checker.prepare(true);
  Cable cable{checker, 1234};
  cable.run(playvs::LoopbackChecker::kPilotStart + 48000);
  ASSERT_TRUE(checker.verifying());
  EXPECT_EQ(checker.roundtrip(), 1234);
  for (int32_t m : checker.measures()) EXPECT_EQ(m, 1234);
  cable.run(cable.pos + 5 * 48000);
  EXPECT_EQ(checker.glitches(), 0u);

  // Uma queda de 96 amostras na entrada: uma falha, com a posição perto da queda.
  const int64_t dropAt = cable.pos;
  cable.dropped += 96;
  cable.run(cable.pos + 2 * 48000);
  EXPECT_EQ(checker.glitches(), 1u);
  playvs::LoopbackNotice n{};
  int glitches = 0;
  while (checker.notices().pop(n)) {
    if (n.kind != playvs::LoopbackNotice::Glitch) continue;
    ++glitches;
    EXPECT_NEAR(static_cast<double>(n.position), static_cast<double>(dropAt), 4800.0);
  }
  EXPECT_EQ(glitches, 1);

  // O aparelho recomeça (troca de buffer): a descontinuidade não conta como falha.
  checker.requestResync();
  cable.dropped += 500;  // o atraso continua maior que o bloco
  cable.run(cable.pos + 3 * 48000);
  EXPECT_EQ(checker.glitches(), 1u);
  EXPECT_EQ(checker.overruns(), 0u);
}

TEST(LoopbackChecker, SemCaboNaoComecaEDaFalhaDeMedida) {
  playvs::LoopbackChecker checker;
  checker.prepare(true);
  Cable cable{checker, -100000000};  // a entrada nunca recebe nada
  cable.run(playvs::LoopbackChecker::kPilotStart + 3 * 48000);
  EXPECT_TRUE(checker.failed());
  EXPECT_EQ(checker.roundtrip(), -1);
  EXPECT_EQ(checker.glitches(), 0u);
  playvs::LoopbackNotice n{};
  ASSERT_TRUE(checker.notices().pop(n));
  EXPECT_EQ(n.kind, playvs::LoopbackNotice::Failed);
  EXPECT_EQ(n.value, -1);
}

TEST(LoopbackChecker, ListenSoVerificaOTomDesdeOComeco) {
  playvs::LoopbackChecker checker;
  checker.prepare(false);
  Cable cable{checker, 3000};
  cable.run(5 * 48000);
  EXPECT_TRUE(checker.verifying());
  EXPECT_EQ(checker.glitches(), 0u);
  cable.dropped += 48;  // quase um período inteiro do tom
  cable.run(cable.pos + 2 * 48000);
  EXPECT_EQ(checker.glitches(), 1u);
}
