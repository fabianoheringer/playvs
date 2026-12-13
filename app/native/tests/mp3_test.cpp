// Testes da importação de MP3 (spec 0004, R33 e A31). Os MP3 vêm de mp3/mp3_fixtures.h, gerados
// pelo LAME com a marca Info/LAME (atraso e enchimento do codificador).
#include <gtest/gtest.h>

#include <algorithm>
#include <cmath>
#include <fstream>
#include <string>
#include <vector>

#include "../../../engine/tests/test_songs.h"
#include "mp3/mp3_fixtures.h"
#include "mp3_reader.h"
#include "playvs/bridge.h"
#include "resampler.h"
#include "wav_reader.h"

using playvs::convert::Mp3Reader;
using playvs_test::TempDir;
namespace fs = std::filesystem;
namespace fx = playvs_test::mp3;

namespace {

constexpr double kPi = 3.14159265358979323846;

std::string u8(const fs::path& p) {
  const std::u8string s = p.u8string();
  return std::string(s.begin(), s.end());
}

std::string take(char* text) {
  EXPECT_NE(text, nullptr);
  std::string out = text != nullptr ? text : "";
  pvb_free(text);
  return out;
}

void writeBytes(const fs::path& p, const unsigned char* data, std::size_t size) {
  std::ofstream f(p, std::ios::binary | std::ios::trunc);
  f.write(reinterpret_cast<const char*>(data), static_cast<std::streamsize>(size));
}

// Lê o WAV convertido como o motor (só 48 kHz) e devolve os canais separados.
std::vector<std::vector<float>> readConverted(const fs::path& p, uint32_t channels) {
  playvs::WavReader in;
  EXPECT_EQ(in.open(u8(p).c_str()), PV_OK) << in.error();
  EXPECT_EQ(in.info().channels, channels);
  const int64_t n = in.info().frames;
  std::vector<float> inter(static_cast<std::size_t>(n) * channels);
  uint32_t got = 0;
  EXPECT_EQ(in.read(inter.data(), static_cast<uint32_t>(n), &got), PV_OK);
  std::vector<std::vector<float>> out(channels, std::vector<float>(static_cast<std::size_t>(n)));
  for (int64_t i = 0; i < n; ++i)
    for (uint32_t c = 0; c < channels; ++c) out[c][static_cast<std::size_t>(i)] = inter[static_cast<std::size_t>(i) * channels + c];
  return out;
}

int64_t argmaxAbs(const std::vector<float>& v) {
  return std::max_element(v.begin(), v.end(), [](float a, float b) { return std::abs(a) < std::abs(b); }) - v.begin();
}

}  // namespace

// Contagem exata: o atraso e o enchimento do LAME saem, então o MP3 tem os quadros do original.
TEST(Mp3, LeTaxaCanaisEQuadrosSemOAtrasoDoCodificador) {
  TempDir dir;
  writeBytes(dir.path() / "estereo.mp3", fx::kEstereo441, fx::kEstereo441Size);
  writeBytes(dir.path() / "mono.mp3", fx::kMono48, fx::kMono48Size);
  Mp3Reader a;
  ASSERT_EQ(a.open(u8(dir.path() / "estereo.mp3")), PV_OK) << a.error();
  EXPECT_EQ(a.info().sample_rate, 44100u);
  EXPECT_EQ(a.info().channels, 2u);
  EXPECT_EQ(a.info().frames, 22050);
  Mp3Reader b;
  ASSERT_EQ(b.open(u8(dir.path() / "mono.mp3")), PV_OK) << b.error();
  EXPECT_EQ(b.info().sample_rate, 48000u);
  EXPECT_EQ(b.info().channels, 1u);
  EXPECT_EQ(b.info().frames, 12000);
}

// 44,1 kHz estéreo vira 48 kHz com o comprimento do R18, o pulso no lugar (alinhado com os WAV da
// música) e os canais sem mistura.
TEST(Mp3, ConverteEstereoDe44kAlinhado) {
  TempDir dir;
  const fs::path src = dir.path() / "teclado.mp3";
  writeBytes(src, fx::kEstereo441, fx::kEstereo441Size);
  const fs::path dst = dir.path() / "playvs-48k" / "teclado.mp3.wav";
  std::string why;
  ASSERT_EQ(playvs::convert::convertFile(u8(src), u8(dst), &why), PV_OK) << why;
  EXPECT_FALSE(fs::exists(dst.string() + ".tmp"));
  const auto ch = readConverted(dst, 2);
  ASSERT_EQ(ch[0].size(), 24000u);  // round(22050 × 48000 / 44100)

  // Pulso centrado no quadro 11025 a 44,1 kHz = 12000 a 48 kHz.
  EXPECT_NEAR(static_cast<double>(argmaxAbs(ch[1])), 12000.0, 2.0);
  // Pico de 1,2 (acima de 0 dBFS) passa sem corte: o decodificador entrega float, não 16 bits.
  EXPECT_GT(std::abs(ch[1][argmaxAbs(ch[1])]), 1.05f);

  // Esquerda: seno de 1 kHz no lugar (fase certa), longe das bordas.
  double worst = 0;
  for (std::size_t n = 2400; n + 2400 < ch[0].size(); ++n)
    worst = std::max(worst, std::abs(ch[0][n] - 0.5 * std::sin(2 * kPi * 1000 * static_cast<double>(n) / 48000.0)));
  EXPECT_LT(20 * std::log10(worst), -30.0) << "erro máximo contra o seno ideal";

  // Direita longe do pulso: quase silêncio (o seno da esquerda não vazou).
  double leak = 0;
  for (std::size_t n = 2400; n + 2400 < ch[1].size(); ++n)
    if (n < 11000 || n > 13000) leak = std::max(leak, static_cast<double>(std::abs(ch[1][n])));
  EXPECT_LT(20 * std::log10(std::max(leak, 1e-12)), -50.0);
}

// MP3 a 48 kHz só é decodificado: a saída é o que o decodificador entrega, amostra por amostra.
TEST(Mp3, Em48kSoDecodifica) {
  TempDir dir;
  const fs::path src = dir.path() / "Guia.MP3";
  writeBytes(src, fx::kMono48, fx::kMono48Size);
  const fs::path dst = dir.path() / "playvs-48k" / "Guia.MP3.wav";
  std::string why;
  ASSERT_EQ(playvs::convert::convertFile(u8(src), u8(dst), &why), PV_OK) << why;
  const auto ch = readConverted(dst, 1);
  ASSERT_EQ(ch[0].size(), 12000u);
  EXPECT_NEAR(static_cast<double>(argmaxAbs(ch[0])), 6000.0, 1.0);
  EXPECT_GT(std::abs(ch[0][argmaxAbs(ch[0])]), 1.05f);  // sem corte em 1,0

  Mp3Reader r;
  ASSERT_EQ(r.open(u8(src)), PV_OK) << r.error();
  std::vector<float> dec(12000);
  uint32_t got = 0;
  ASSERT_EQ(r.read(dec.data(), 12000, &got), PV_OK) << r.error();
  ASSERT_EQ(got, 12000u);
  for (std::size_t i = 0; i < dec.size(); ++i) ASSERT_EQ(ch[0][i], dec[i]) << i;
}

// Taxa variável a 24 kHz (MPEG-2): quadros exatos pela marca e o pulso no lugar depois de 24 → 48 kHz.
TEST(Mp3, TaxaVariavelEm24k) {
  TempDir dir;
  const fs::path src = dir.path() / "vbr.mp3";
  writeBytes(src, fx::kVbr24, fx::kVbr24Size);
  Mp3Reader r;
  ASSERT_EQ(r.open(u8(src)), PV_OK) << r.error();
  EXPECT_EQ(r.info().sample_rate, 24000u);
  EXPECT_EQ(r.info().frames, 12000);
  const fs::path dst = dir.path() / "playvs-48k" / "vbr.mp3.wav";
  std::string why;
  ASSERT_EQ(playvs::convert::convertFile(u8(src), u8(dst), &why), PV_OK) << why;
  const auto ch = readConverted(dst, 1);
  ASSERT_EQ(ch[0].size(), 24000u);
  EXPECT_NEAR(static_cast<double>(argmaxAbs(ch[0])), 12000.0, 2.0);
}

// Sem a marca Info/LAME não há como saber o atraso: o MP3 entra com o comprimento dos quadros e o
// pulso chega atrasado pelo codificador (576) mais o decodificador (529), como a spec descreve.
TEST(Mp3, SemMarcaFicaComOAtrasoDoCodificador) {
  TempDir dir;
  const fs::path src = dir.path() / "antigo.mp3";
  writeBytes(src, fx::kSemMarca48, fx::kSemMarca48Size);
  const fs::path dst = dir.path() / "playvs-48k" / "antigo.mp3.wav";
  std::string why;
  ASSERT_EQ(playvs::convert::convertFile(u8(src), u8(dst), &why), PV_OK) << why;
  const auto ch = readConverted(dst, 1);
  EXPECT_GT(ch[0].size(), 12000u);
  EXPECT_NEAR(static_cast<double>(argmaxAbs(ch[0])), 6000.0 + 576 + 529, 2.0);
}

// Arquivo que não é MP3 é recusado com o nome; MP3 cortado no meio falha sem deixar arquivo.
TEST(Mp3, CorrompidoOuTruncadoRecusado) {
  TempDir dir;
  std::vector<unsigned char> junk(4000);
  for (std::size_t i = 0; i < junk.size(); ++i) junk[i] = static_cast<unsigned char>((i * 7919u) >> 3);
  writeBytes(dir.path() / "lixo.mp3", junk.data(), junk.size());
  Mp3Reader bad;
  EXPECT_NE(bad.open(u8(dir.path() / "lixo.mp3")), PV_OK);
  EXPECT_NE(bad.error().find("lixo.mp3"), std::string::npos) << bad.error();

  const fs::path cut = dir.path() / "cortado.mp3";
  writeBytes(cut, fx::kEstereo441, fx::kEstereo441Size / 2);
  const fs::path dst = dir.path() / "playvs-48k" / "cortado.mp3.wav";
  std::string why;
  EXPECT_NE(playvs::convert::convertFile(u8(cut), u8(dst), &why), PV_OK);
  EXPECT_NE(why.find("cortado.mp3"), std::string::npos) << why;
  EXPECT_FALSE(fs::exists(dst));
  EXPECT_FALSE(fs::exists(dst.string() + ".tmp"));
}

// A pasta lista o MP3 (inclusive .MP3 maiúsculo) como convertível, com taxa, canais e quadros.
TEST(Mp3, PastaListaMp3ComoConvertivel) {
  TempDir dir;
  writeBytes(dir.path() / "BAIXO.MP3", fx::kEstereo441, fx::kEstereo441Size);
  writeBytes(dir.path() / "click.mp3", fx::kMono48, fx::kMono48Size);
  std::vector<unsigned char> junk(1000, 0x55);
  writeBytes(dir.path() / "ruim.mp3", junk.data(), junk.size());
  const std::string scan = take(pvb_scan_folder(u8(dir.path()).c_str()));
  EXPECT_NE(scan.find("{\"file\":\"BAIXO.MP3\",\"ok\":false,\"convertible\":true,\"channels\":2,\"sampleRate\":44100,"
                      "\"frames\":22050"),
            std::string::npos)
      << scan;
  EXPECT_NE(scan.find("{\"file\":\"click.mp3\",\"ok\":false,\"convertible\":true,\"channels\":1,\"sampleRate\":48000,"
                      "\"frames\":12000"),
            std::string::npos)
      << scan;
  EXPECT_NE(scan.find("{\"file\":\"ruim.mp3\",\"ok\":false,\"convertible\":false"), std::string::npos) << scan;
}
