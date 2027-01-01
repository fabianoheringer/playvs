// Testes do FLAC 24 bits da nuvem (spec 0016: A1 a A4). O codificador é o do playvs; a conferência
// é feita pelo dr_flac (leitor da importação) e, na mão, pelo ffmpeg/flac -t.
#include <gtest/gtest.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <random>
#include <string>
#include <vector>

#include "../../../engine/tests/test_songs.h"
#include "flac_reader.h"
#include "flac_writer.h"
#include "resampler.h"
#include "wav_reader.h"

using playvs::convert::FlacReader;
using playvs_test::TempDir;
namespace fs = std::filesystem;

namespace {

std::string u8(const fs::path& p) {
  const std::u8string s = p.u8string();
  return std::string(s.begin(), s.end());
}

void putLe(std::ofstream& f, uint32_t v, int bytes) {
  for (int i = 0; i < bytes; ++i) f.put(static_cast<char>((v >> (8 * i)) & 0xFF));
}

// WAV float de 32 bits a 48 kHz, intercalado.
void writeWavFloat(const fs::path& path, uint32_t channels, const std::vector<float>& inter) {
  std::ofstream f(path, std::ios::binary | std::ios::trunc);
  const uint32_t data = static_cast<uint32_t>(inter.size() * 4);
  f.write("RIFF", 4);
  putLe(f, 36 + data, 4);
  f.write("WAVEfmt ", 8);
  putLe(f, 16, 4);
  putLe(f, 3, 2);
  putLe(f, channels, 2);
  putLe(f, 48000, 4);
  putLe(f, 48000 * channels * 4, 4);
  putLe(f, channels * 4, 2);
  putLe(f, 32, 2);
  f.write("data", 4);
  putLe(f, data, 4);
  f.write(reinterpret_cast<const char*>(inter.data()), static_cast<std::streamsize>(data));
}

int32_t quant(float v) {
  return static_cast<int32_t>(std::clamp(std::nearbyint(static_cast<double>(v) * 8388608.0), -8388608.0, 8388607.0));
}

// Sinal de teste: harmônicos + ruído, com um trecho de silêncio, um pico em 1,0 e outro acima.
std::vector<float> makeSignal(uint32_t channels, int64_t frames, unsigned seed) {
  std::mt19937 rng(seed);
  std::normal_distribution<double> noise(0.0, 0.0005);  // ~12 bits de ruído: parecido com música gravada
  std::vector<float> x(static_cast<std::size_t>(frames) * channels);
  for (int64_t i = 0; i < frames; ++i) {
    const double t = static_cast<double>(i) / 48000.0;
    for (uint32_t c = 0; c < channels; ++c) {
      double v = 0.3 * std::sin(2 * 3.14159265358979 * 220 * t) + 0.1 * std::sin(2 * 3.14159265358979 * 1320 * t + c) +
                 noise(rng);
      if (i >= 5000 && i < 9000) v = 0.0;  // silêncio digital dentro de um bloco
      x[static_cast<std::size_t>(i) * channels + c] = static_cast<float>(v * (c == 0 ? 1.0 : 0.8));
    }
  }
  if (frames > 20000) {
    x[static_cast<std::size_t>(10000) * channels] = 1.0f;
    x[static_cast<std::size_t>(10001) * channels] = -1.0f;
    x[static_cast<std::size_t>(10002) * channels] = 1.5f;  // além do limite: cortado
  }
  return x;
}

std::vector<float> decodeAll(const fs::path& flac, uint32_t channels, int64_t frames) {
  FlacReader r;
  EXPECT_EQ(r.open(u8(flac)), PV_OK) << r.error();
  EXPECT_EQ(r.info().channels, channels);
  EXPECT_EQ(r.info().frames, frames);
  EXPECT_EQ(r.info().sample_rate, 48000u);
  std::vector<float> out(static_cast<std::size_t>(frames) * channels);
  int64_t at = 0;
  while (at < frames) {
    uint32_t got = 0;
    const uint32_t want = static_cast<uint32_t>(std::min<int64_t>(4096, frames - at));
    EXPECT_EQ(r.read(out.data() + static_cast<std::size_t>(at) * channels, want, &got), PV_OK) << r.error();
    EXPECT_EQ(got, want);
    at += want;
  }
  return out;
}

void expectRoundTrip(uint32_t channels, int64_t frames, unsigned seed) {
  TempDir dir;
  const fs::path wav = dir.path() / "a.wav", flac = dir.path() / "a.flac";
  const std::vector<float> x = makeSignal(channels, frames, seed);
  writeWavFloat(wav, channels, x);
  std::string why;
  ASSERT_EQ(playvs::convert::encodeFlacFile(u8(wav), u8(flac), &why, nullptr), PV_OK) << why;
  EXPECT_FALSE(fs::exists(flac.string() + ".tmp"));
  const std::vector<float> y = decodeAll(flac, channels, frames);
  for (std::size_t i = 0; i < x.size(); ++i) {
    // A2: o decodificado é exatamente o PCM de 24 bits arredondado do original.
    ASSERT_EQ(y[i], static_cast<float>(quant(x[i])) / 8388608.0f) << "amostra " << i;
    // ...e fica a meio degrau de 24 bits do original (dentro do limite de ±1,0).
    if (std::abs(x[i]) < 1.0f) {
      EXPECT_LE(std::abs(y[i] - x[i]), 0.5 / 8388608.0 + 1e-9);
    }
  }
}

}  // namespace

TEST(Flac, IdaEVoltaEstereoComBlocoFinalCurto) { expectRoundTrip(2, 4096 * 5 + 777, 1); }
TEST(Flac, IdaEVoltaMono) { expectRoundTrip(1, 4096 * 3 + 1000, 2); }
TEST(Flac, IdaEVoltaMenosDeUmBloco) { expectRoundTrip(2, 300, 3); }
TEST(Flac, IdaEVoltaMuitoCurto) { expectRoundTrip(2, 5, 4); }

TEST(Flac, SilencioTotalFicaPequeno) {
  TempDir dir;
  const fs::path wav = dir.path() / "s.wav", flac = dir.path() / "s.flac";
  writeWavFloat(wav, 2, std::vector<float>(2 * 48000 * 10, 0.0f));
  ASSERT_EQ(playvs::convert::encodeFlacFile(u8(wav), u8(flac), nullptr, nullptr), PV_OK);
  EXPECT_LT(fs::file_size(flac), 4000u);
  for (float v : decodeAll(flac, 2, 480000)) ASSERT_EQ(v, 0.0f);
}

TEST(Flac, OndaCheiaEExtremos) {
  TempDir dir;
  const fs::path wav = dir.path() / "e.wav", flac = dir.path() / "e.flac";
  std::vector<float> x(2 * 9000);
  for (std::size_t i = 0; i < x.size(); ++i) x[i] = (i / 2 / 7) % 2 ? 1.0f : -1.0f;  // quadrada nos limites
  writeWavFloat(wav, 2, x);
  ASSERT_EQ(playvs::convert::encodeFlacFile(u8(wav), u8(flac), nullptr, nullptr), PV_OK);
  const std::vector<float> y = decodeAll(flac, 2, 9000);
  for (std::size_t i = 0; i < x.size(); ++i) ASSERT_EQ(y[i], static_cast<float>(quant(x[i])) / 8388608.0f);
}

// A1 (parte do codificador): para um sinal musical, o FLAC pesa bem menos que o WAV PCM de 24 bits.
TEST(Flac, TamanhoMenorQueOPcm24) {
  TempDir dir;
  const fs::path wav = dir.path() / "m.wav", flac = dir.path() / "m.flac";
  const int64_t frames = 48000 * 20;
  writeWavFloat(wav, 2, makeSignal(2, frames, 7));
  ASSERT_EQ(playvs::convert::encodeFlacFile(u8(wav), u8(flac), nullptr, nullptr), PV_OK);
  const double pcm24 = static_cast<double>(frames) * 2 * 3;
  std::ofstream(dir.path() / "tamanho.txt") << fs::file_size(flac);
  EXPECT_LT(static_cast<double>(fs::file_size(flac)), pcm24 * 0.7);
}

// A4: FLAC truncado dá erro claro com o nome; não vira WAV pela metade na conversão.
TEST(Flac, TruncadoDaErroELimpa) {
  TempDir dir;
  const fs::path wav = dir.path() / "t.wav", flac = dir.path() / "t.flac", out = dir.path() / "out" / "t.flac.wav";
  writeWavFloat(wav, 2, makeSignal(2, 48000 * 2, 5));
  ASSERT_EQ(playvs::convert::encodeFlacFile(u8(wav), u8(flac), nullptr, nullptr), PV_OK);
  fs::resize_file(flac, fs::file_size(flac) / 2);
  std::string why;
  EXPECT_NE(playvs::convert::convertFile(u8(flac), u8(out), &why, nullptr), PV_OK);
  EXPECT_NE(why.find("t.flac"), std::string::npos) << why;
  EXPECT_FALSE(fs::exists(out));
  EXPECT_FALSE(fs::exists(out.string() + ".tmp"));
}

TEST(Flac, ArquivoQueNaoEFlac) {
  TempDir dir;
  const fs::path bad = dir.path() / "x.flac";
  std::ofstream(bad) << "isto não é flac";
  FlacReader r;
  EXPECT_EQ(r.open(u8(bad)), PV_ERR_FORMAT);
  EXPECT_NE(r.error().find("x.flac"), std::string::npos);
}

// R3: a importação decodifica o FLAC para WAV float de 48 kHz com o mesmo número de quadros (A3).
TEST(Flac, ConverteParaWavDe48k) {
  TempDir dir;
  const fs::path wav = dir.path() / "c.wav", flac = dir.path() / "c.flac", out = dir.path() / "c.flac.wav";
  const int64_t frames = 4096 * 2 + 33;
  const std::vector<float> x = makeSignal(2, frames, 9);
  writeWavFloat(wav, 2, x);
  ASSERT_EQ(playvs::convert::encodeFlacFile(u8(wav), u8(flac), nullptr, nullptr), PV_OK);
  std::string why;
  ASSERT_EQ(playvs::convert::convertFile(u8(flac), u8(out), &why, nullptr), PV_OK) << why;
  playvs::WavReader in;
  ASSERT_EQ(in.open(u8(out).c_str()), PV_OK) << in.error();
  EXPECT_EQ(in.info().frames, frames);
  std::vector<float> y(x.size());
  uint32_t got = 0;
  ASSERT_EQ(in.read(y.data(), static_cast<uint32_t>(frames), &got), PV_OK);
  for (std::size_t i = 0; i < x.size(); ++i) ASSERT_EQ(y[i], static_cast<float>(quant(x[i])) / 8388608.0f);
}

TEST(Flac, Cancelar) {
  TempDir dir;
  const fs::path wav = dir.path() / "k.wav", flac = dir.path() / "k.flac";
  writeWavFloat(wav, 2, makeSignal(2, 48000, 1));
  std::atomic<bool> cancel{true};
  EXPECT_NE(playvs::convert::encodeFlacFile(u8(wav), u8(flac), nullptr, &cancel), PV_OK);
  EXPECT_FALSE(fs::exists(flac));
  EXPECT_FALSE(fs::exists(flac.string() + ".tmp"));
}
