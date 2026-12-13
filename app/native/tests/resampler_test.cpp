// Testes do conversor de taxa da importação (spec 0004, R18 e A14).
#include <gtest/gtest.h>

#include <chrono>
#include <cmath>
#include <fstream>
#include <string>
#include <thread>
#include <vector>

#include "../../../engine/tests/test_songs.h"
#include "playvs/bridge.h"
#include "resampler.h"
#include "wav_reader.h"

using namespace std::chrono_literals;
using playvs::convert::Resampler;
using playvs_test::TempDir;
using playvs_test::writeWav16;
namespace fs = std::filesystem;

namespace {

constexpr double kPi = 3.14159265358979323846;

std::vector<float> sine(double freq, double rate, int64_t frames, double amp = 0.5) {
  std::vector<float> v(static_cast<std::size_t>(frames));
  for (int64_t i = 0; i < frames; ++i) v[static_cast<std::size_t>(i)] = static_cast<float>(amp * std::sin(2 * kPi * freq * i / rate));
  return v;
}

// Maior erro contra o seno ideal a 48 kHz, longe das bordas (onde o filtro vê silêncio).
double maxErrorDb(const std::vector<float>& out, double freq, int margin, double amp = 0.5) {
  double worst = 0;
  for (std::size_t n = margin; n + margin < out.size(); ++n)
    worst = std::max(worst, std::abs(out[n] - amp * std::sin(2 * kPi * freq * n / 48000.0)));
  return 20 * std::log10(std::max(worst, 1e-12));
}

// Amplitude de pico no miolo do sinal.
double peak(const std::vector<float>& out, int margin) {
  double p = 0;
  for (std::size_t n = margin; n + margin < out.size(); ++n) p = std::max(p, static_cast<double>(std::abs(out[n])));
  return p;
}

std::string take(char* text) {
  EXPECT_NE(text, nullptr);
  std::string out = text != nullptr ? text : "";
  pvb_free(text);
  return out;
}

std::string u8(const fs::path& p) {
  const std::u8string s = p.u8string();
  return std::string(s.begin(), s.end());
}

}  // namespace

TEST(Resampler, RazaoDe44100Para48000) {
  const Resampler rs(44100, 48000);
  ASSERT_TRUE(rs.ok()) << rs.error();
  EXPECT_EQ(rs.up(), 160u);
  EXPECT_EQ(rs.down(), 147u);
  EXPECT_GT(rs.taps(), 0);
}

// A14: senos de 1 kHz e 10 kHz saem com erro abaixo de -90 dBFS.
TEST(Resampler, SenosSaemLimpos) {
  const Resampler rs(44100, 48000);
  for (double f : {1000.0, 10000.0}) {
    const auto out = rs.process(sine(f, 44100, 44100));
    EXPECT_LT(maxErrorDb(out, f, rs.taps() * 2), -90.0) << f << " Hz";
  }
}

// A14: 19 kHz passa com ganho dentro de ±0,1 dB.
TEST(Resampler, AgudoPassaSemPerda) {
  const Resampler rs(44100, 48000);
  const auto out = rs.process(sine(19000, 44100, 44100));
  const double gainDb = 20 * std::log10(peak(out, rs.taps() * 2) / 0.5);
  EXPECT_NEAR(gainDb, 0.0, 0.1);
}

// A14: o tamanho é round(n * 48000 / 44100) e DC continua DC.
TEST(Resampler, TamanhoExatoEDcIntacto) {
  const Resampler rs(44100, 48000);
  for (int64_t n : {1, 147, 1000, 44100, 44101, 123457}) {
    EXPECT_EQ(rs.outputFrames(n), std::llround(n * 48000.0 / 44100.0)) << n;
  }
  const auto out = rs.process(std::vector<float>(20000, 1.0f));
  EXPECT_EQ(static_cast<int64_t>(out.size()), std::llround(20000 * 48000.0 / 44100.0));
  for (std::size_t n = rs.taps() * 2; n + rs.taps() * 2 < out.size(); ++n) ASSERT_NEAR(out[n], 1.0f, 1e-6f) << n;
}

// A14: de 96 kHz para 48 kHz, um seno de 30 kHz (que dobraria em 18 kHz) cai mais de 90 dB.
TEST(Resampler, AntiDobramentoDe96k) {
  const Resampler rs(96000, 48000);
  ASSERT_TRUE(rs.ok()) << rs.error();
  const auto out = rs.process(sine(30000, 96000, 96000));
  EXPECT_LT(20 * std::log10(std::max(peak(out, rs.taps() * 2) / 0.5, 1e-12)), -90.0);
}

// A14: taxa sem razão simples é recusada com o motivo.
TEST(Resampler, TaxaEstranhaRecusada) {
  const Resampler odd(47999, 48000);
  EXPECT_FALSE(odd.ok());
  EXPECT_NE(odd.error().find("47999"), std::string::npos) << odd.error();
  const Resampler low(8000, 48000);
  EXPECT_FALSE(low.ok());
  EXPECT_TRUE(Resampler(48000, 48000).ok());
  EXPECT_TRUE(Resampler(88200, 48000).ok());
  EXPECT_TRUE(Resampler(22050, 48000).ok());
  EXPECT_TRUE(Resampler(192000, 48000).ok());
}

// A14: arquivo estéreo longo (passa da janela de descarte) sai igual ao process() de cada canal,
// sem misturar canais, em float de 32 bits a 48 kHz.
TEST(Resampler, ArquivoEstereoIgualAoProcess) {
  TempDir dir;
  const int64_t frames = 200000;
  const fs::path src = dir.path() / "musica 44k.wav";
  writeWav16(src, 2, frames, [](int64_t k, int c) {
    const double v = c == 0 ? 0.5 * std::sin(2 * kPi * 440 * k / 44100.0) : 0.25 * std::sin(2 * kPi * 3000 * k / 44100.0);
    return static_cast<int16_t>(std::lround(v * 32767));
  }, 44100);
  const fs::path dst = dir.path() / "playvs-48k" / "musica 44k.wav";
  std::string why;
  ASSERT_EQ(playvs::convert::convertFile(u8(src), u8(dst), &why), PV_OK) << why;
  EXPECT_FALSE(fs::exists(dst.string() + ".tmp"));

  // Entrada como o leitor do motor a enxerga.
  playvs::WavReader in;
  ASSERT_EQ(in.open(u8(src).c_str(), true), PV_OK) << in.error();
  std::vector<float> inter(static_cast<std::size_t>(frames) * 2);
  uint32_t got = 0;
  ASSERT_EQ(in.read(inter.data(), static_cast<uint32_t>(frames), &got), PV_OK);
  std::vector<float> l(frames), r(frames);
  for (int64_t i = 0; i < frames; ++i) {
    l[i] = inter[2 * i];
    r[i] = inter[2 * i + 1];
  }
  const Resampler rs(44100, 48000);
  const auto el = rs.process(l), er = rs.process(r);

  playvs::WavReader out;
  ASSERT_EQ(out.open(u8(dst).c_str()), PV_OK) << out.error();  // abre como o motor: só 48 kHz
  EXPECT_EQ(out.info().format, playvs::WavSampleFormat::Float32);
  EXPECT_EQ(out.info().channels, 2u);
  ASSERT_EQ(out.info().frames, rs.outputFrames(frames));
  std::vector<float> res(static_cast<std::size_t>(out.info().frames) * 2);
  ASSERT_EQ(out.read(res.data(), static_cast<uint32_t>(out.info().frames), &got), PV_OK);
  for (std::size_t i = 0; i < el.size(); ++i) {
    ASSERT_EQ(res[2 * i], el[i]) << i;
    ASSERT_EQ(res[2 * i + 1], er[i]) << i;
  }
}

TEST(Resampler, ErroNaoDeixaArquivo) {
  TempDir dir;
  const fs::path src = dir.path() / "nao-existe.wav";
  const fs::path dst = dir.path() / "saida.wav";
  std::string why;
  EXPECT_NE(playvs::convert::convertFile(u8(src), u8(dst), &why), PV_OK);
  EXPECT_FALSE(why.empty());
  EXPECT_FALSE(fs::exists(dst));
  EXPECT_FALSE(fs::exists(dst.string() + ".tmp"));
}

// A14 pela ponte: a pasta mostra o WAV de 44,1 kHz como convertível, a conversão gera o arquivo
// e o manifesto que aponta para ele abre.
TEST(Resampler, PonteConverteEAbre) {
  TempDir dir;
  const fs::path song = dir.path() / "musica";
  fs::create_directories(song);
  writeWav16(song / "baixo.wav", 1, 44100, [](int64_t k, int) { return static_cast<int16_t>((k % 100) * 50); }, 44100);
  writeWav16(song / "click.wav", 1, 48000, [](int64_t k, int) { return static_cast<int16_t>(k % 2 ? 1000 : 0); });
  writeWav16(song / "estranho.wav", 1, 1000, [](int64_t, int) { return int16_t{0}; }, 47999);

  const std::string scan = take(pvb_scan_folder(u8(song).c_str()));
  EXPECT_NE(scan.find("{\"file\":\"baixo.wav\",\"ok\":false,\"convertible\":true,\"channels\":1,\"sampleRate\":44100,"
                      "\"frames\":44100"),
            std::string::npos)
      << scan;
  EXPECT_NE(scan.find("{\"file\":\"click.wav\",\"ok\":true,\"convertible\":false"), std::string::npos) << scan;
  EXPECT_NE(scan.find("{\"file\":\"estranho.wav\",\"ok\":false,\"convertible\":false"), std::string::npos) << scan;

  const std::string jobs = u8(song / "baixo.wav") + "\t" + u8(song / "playvs-48k" / "baixo.wav") + "\n";
  const std::string started = take(pvb_convert_start(jobs.c_str()));
  ASSERT_EQ(started.rfind("{\"ok\":true", 0), 0u) << started;
  std::string status;
  const auto end = std::chrono::steady_clock::now() + 20s;
  do {
    std::this_thread::sleep_for(10ms);
    status = take(pvb_convert_status());
  } while (status.find("\"running\":true") != std::string::npos && std::chrono::steady_clock::now() < end);
  EXPECT_EQ(status, "{\"running\":false,\"total\":1,\"finished\":1,\"errors\":[]}");

  {
    std::ofstream m(song / "playvs-manifest.json", std::ios::binary | std::ios::trunc);
    m << "{\"format\":0,\"title\":\"musica\",\"sampleRate\":48000,\"stems\":["
         "{\"id\":\"baixo\",\"file\":\"playvs-48k/baixo.wav\",\"role\":\"bass\",\"gainDb\":0},"
         "{\"id\":\"click\",\"file\":\"click.wav\",\"role\":\"click\",\"gainDb\":0}]}";
  }
  const std::string info = take(pvb_song_info(u8(song / "playvs-manifest.json").c_str()));
  EXPECT_EQ(info.rfind("{\"ok\":true", 0), 0u) << info;
  EXPECT_NE(info.find("\"frames\":48000"), std::string::npos) << info;

  // Erro de um arquivo aparece no status e não para os outros.
  const std::string bad = u8(song / "nada.wav") + "\t" + u8(song / "playvs-48k" / "nada.wav") + "\n" + jobs;
  ASSERT_EQ(take(pvb_convert_start(bad.c_str())).rfind("{\"ok\":true", 0), 0u);
  do {
    std::this_thread::sleep_for(10ms);
    status = take(pvb_convert_status());
  } while (status.find("\"running\":true") != std::string::npos && std::chrono::steady_clock::now() < end + 20s);
  EXPECT_NE(status.find("\"total\":2,\"finished\":2,\"errors\":[\""), std::string::npos) << status;
  EXPECT_NE(status.find("nada.wav"), std::string::npos) << status;
  EXPECT_NE(take(pvb_convert_start("sem tab")).find("INVALID_ARG"), std::string::npos);
}
