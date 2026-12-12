// Leitor de WAV (spec 0002, R1; A16: WAV truncado ou corrompido é recusado ou gera ERROR
// sem parar; WAV fora de 48 kHz é recusado com PV_ERR_FORMAT).
#include <gtest/gtest.h>

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <limits>
#include <string>
#include <vector>

#include "wav_reader.h"

namespace fs = std::filesystem;
using playvs::WavReader;
using playvs::WavSampleFormat;

namespace {

using Bytes = std::vector<unsigned char>;

void put16(Bytes& b, uint32_t v) {
  b.push_back(static_cast<unsigned char>(v & 0xFF));
  b.push_back(static_cast<unsigned char>((v >> 8) & 0xFF));
}
void put32(Bytes& b, uint32_t v) {
  put16(b, v & 0xFFFF);
  put16(b, v >> 16);
}
void putTag(Bytes& b, const char* tag) { b.insert(b.end(), tag, tag + 4); }

struct Fmt {
  uint16_t tag = 1;  // PCM
  uint16_t channels = 1;
  uint32_t rate = 48000;
  uint16_t bits = 16;
  bool extensible = false;
  uint16_t subformat = 1;
};

Bytes fmtChunk(const Fmt& f) {
  Bytes b;
  putTag(b, "fmt ");
  const uint16_t align = static_cast<uint16_t>(f.channels * (f.bits / 8));
  put32(b, f.extensible ? 40u : 16u);
  put16(b, f.extensible ? 0xFFFEu : f.tag);
  put16(b, f.channels);
  put32(b, f.rate);
  put32(b, f.rate * align);
  put16(b, align);
  put16(b, f.bits);
  if (f.extensible) {
    put16(b, 22);
    put16(b, f.bits);  // bits válidos
    put32(b, f.channels == 2 ? 3u : 4u);  // máscara de canais
    put16(b, f.subformat);
    const unsigned char tail[14] = {0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80,
                                    0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71};
    b.insert(b.end(), tail, tail + 14);
  }
  return b;
}

Bytes riff(const std::vector<Bytes>& chunks) {
  Bytes body;
  putTag(body, "WAVE");
  for (const auto& c : chunks) body.insert(body.end(), c.begin(), c.end());
  Bytes b;
  putTag(b, "RIFF");
  put32(b, static_cast<uint32_t>(body.size()));
  b.insert(b.end(), body.begin(), body.end());
  return b;
}

Bytes dataChunk(const Bytes& audio, uint32_t declared = 0) {
  Bytes b;
  putTag(b, "data");
  put32(b, declared != 0 ? declared : static_cast<uint32_t>(audio.size()));
  b.insert(b.end(), audio.begin(), audio.end());
  if (audio.size() % 2 == 1) b.push_back(0);
  return b;
}

Bytes pcm16(const std::vector<int16_t>& v) {
  Bytes b;
  for (int16_t s : v) put16(b, static_cast<uint16_t>(s));
  return b;
}
Bytes pcm24(const std::vector<int32_t>& v) {
  Bytes b;
  for (int32_t s : v) {
    const auto u = static_cast<uint32_t>(s);
    b.push_back(static_cast<unsigned char>(u & 0xFF));
    b.push_back(static_cast<unsigned char>((u >> 8) & 0xFF));
    b.push_back(static_cast<unsigned char>((u >> 16) & 0xFF));
  }
  return b;
}
Bytes f32(const std::vector<float>& v) {
  Bytes b;
  for (float s : v) {
    uint32_t u = 0;
    std::memcpy(&u, &s, sizeof u);
    put32(b, u);
  }
  return b;
}

class TempDir {
 public:
  TempDir() {
    static std::atomic<int> counter{0};
    const auto* info = ::testing::UnitTest::GetInstance()->current_test_info();
    path_ = fs::temp_directory_path() /
            ("playvs-wav-" + std::string(info->name()) + "-" + std::to_string(counter++));
    fs::remove_all(path_);
    fs::create_directories(path_);
  }
  ~TempDir() {
    std::error_code ec;
    fs::remove_all(path_, ec);
  }
  std::string write(const fs::path& name, const Bytes& bytes) const {
    const fs::path p = path_ / name;
    std::ofstream f(p, std::ios::binary);
    f.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
    return utf8(p);
  }
  static std::string utf8(const fs::path& p) {
    const std::u8string s = p.u8string();
    return std::string(s.begin(), s.end());
  }
  const fs::path& path() const { return path_; }

 private:
  fs::path path_;
};

std::vector<float> readAll(WavReader& r, uint32_t frames) {
  std::vector<float> out(static_cast<std::size_t>(frames) * r.info().channels, -9.0f);
  uint32_t got = 0;
  EXPECT_EQ(r.read(out.data(), frames, &got), PV_OK);
  return out;
}

}  // namespace

TEST(WavReader, Le16BitsMono) {
  TempDir dir;
  const auto path = dir.write("m16.wav", riff({fmtChunk({}), dataChunk(pcm16({0, 16384, -32768, 32767}))}));
  WavReader r;
  ASSERT_EQ(r.open(path.c_str()), PV_OK) << r.error();
  EXPECT_EQ(r.info().channels, 1u);
  EXPECT_EQ(r.info().format, WavSampleFormat::Pcm16);
  EXPECT_EQ(r.info().frames, 4);
  const auto v = readAll(r, 4);
  EXPECT_EQ(v, (std::vector<float>{0.0f, 0.5f, -1.0f, 32767.0f / 32768.0f}));
}

TEST(WavReader, Le24BitsEstereoIntercalado) {
  TempDir dir;
  Fmt f;
  f.channels = 2;
  f.bits = 24;
  const auto path =
      dir.write("e24.wav", riff({fmtChunk(f), dataChunk(pcm24({4194304, -4194304, -8388608, 8388607, 1, -1}))}));
  WavReader r;
  ASSERT_EQ(r.open(path.c_str()), PV_OK) << r.error();
  EXPECT_EQ(r.info().format, WavSampleFormat::Pcm24);
  EXPECT_EQ(r.info().frames, 3);
  const auto v = readAll(r, 3);
  const float lsb = 1.0f / 8388608.0f;
  EXPECT_EQ(v, (std::vector<float>{0.5f, -0.5f, -1.0f, 8388607.0f * lsb, lsb, -lsb}));
}

TEST(WavReader, Le32BitsFloatETrocaNaoFinitoPorZero) {
  TempDir dir;
  Fmt f;
  f.tag = 3;
  f.bits = 32;
  const float inf = std::numeric_limits<float>::infinity();
  const float nan = std::numeric_limits<float>::quiet_NaN();
  const auto path = dir.write("f32.wav", riff({fmtChunk(f), dataChunk(f32({0.25f, -0.75f, nan, inf, 1.5f}))}));
  WavReader r;
  ASSERT_EQ(r.open(path.c_str()), PV_OK) << r.error();
  EXPECT_EQ(r.info().format, WavSampleFormat::Float32);
  const auto v = readAll(r, 5);
  // Acima de 1 passa como está: o limite a ±1 é do mixador, depois da soma.
  EXPECT_EQ(v, (std::vector<float>{0.25f, -0.75f, 0.0f, 0.0f, 1.5f}));
}

TEST(WavReader, AceitaFormatoExtensivelDe24e32Float) {
  TempDir dir;
  Fmt f;
  f.extensible = true;
  f.bits = 24;
  f.channels = 2;
  auto path = dir.write("x24.wav", riff({fmtChunk(f), dataChunk(pcm24({4194304, -4194304}))}));
  WavReader r;
  ASSERT_EQ(r.open(path.c_str()), PV_OK) << r.error();
  EXPECT_EQ(r.info().format, WavSampleFormat::Pcm24);
  EXPECT_EQ(readAll(r, 1), (std::vector<float>{0.5f, -0.5f}));

  f.bits = 32;
  f.channels = 1;
  f.subformat = 3;
  path = dir.write("x32.wav", riff({fmtChunk(f), dataChunk(f32({0.125f}))}));
  ASSERT_EQ(r.open(path.c_str()), PV_OK) << r.error();
  EXPECT_EQ(r.info().format, WavSampleFormat::Float32);
  EXPECT_EQ(readAll(r, 1), (std::vector<float>{0.125f}));
}

TEST(WavReader, PulaPedacosDesconhecidosComTamanhoImpar) {
  TempDir dir;
  Bytes list;
  putTag(list, "LIST");
  put32(list, 3);
  list.insert(list.end(), {'a', 'b', 'c', 0});  // 3 bytes mais o enchimento
  Fmt f;
  f.bits = 24;
  // Mono de 24 bits com 1 quadro: 3 bytes, o data também leva enchimento.
  const auto path = dir.write("list.wav", riff({list, fmtChunk(f), list, dataChunk(pcm24({-4194304}))}));
  WavReader r;
  ASSERT_EQ(r.open(path.c_str()), PV_OK) << r.error();
  EXPECT_EQ(r.info().frames, 1);
  EXPECT_EQ(readAll(r, 1), (std::vector<float>{-0.5f}));
}

TEST(WavReader, DepoisDoFimSaiSilencioEPosicionaComSeek) {
  TempDir dir;
  const auto path = dir.write("seek.wav", riff({fmtChunk({}), dataChunk(pcm16({100, 200, 300, 400, 500}))}));
  WavReader r;
  ASSERT_EQ(r.open(path.c_str()), PV_OK) << r.error();
  ASSERT_EQ(r.seek(3), PV_OK);
  std::vector<float> v(6, -9.0f);
  uint32_t got = 99;
  EXPECT_EQ(r.read(v.data(), 6, &got), PV_OK);
  EXPECT_EQ(got, 2u);
  EXPECT_EQ(v, (std::vector<float>{400.0f / 32768, 500.0f / 32768, 0, 0, 0, 0}));
  EXPECT_EQ(r.position(), 5);
  EXPECT_EQ(r.read(v.data(), 6, &got), PV_OK);
  EXPECT_EQ(got, 0u);
  EXPECT_EQ(r.seek(6), PV_ERR_INVALID_ARG);
  ASSERT_EQ(r.seek(0), PV_OK);
  EXPECT_EQ(r.read(v.data(), 1, &got), PV_OK);
  EXPECT_EQ(v[0], 100.0f / 32768);
}

TEST(WavReader, LeEmPedacosMaioresQueOEspacoDeTrabalho) {
  TempDir dir;
  constexpr uint32_t kFrames = WavReader::kChunkFrames * 3 + 17;
  std::vector<int32_t> samples(kFrames * 2);
  for (uint32_t i = 0; i < samples.size(); ++i) samples[i] = static_cast<int32_t>(i * 97 % 16000000) - 8000000;
  Fmt f;
  f.channels = 2;
  f.bits = 24;
  const auto path = dir.write("long.wav", riff({fmtChunk(f), dataChunk(pcm24(samples))}));
  WavReader r;
  ASSERT_EQ(r.open(path.c_str()), PV_OK) << r.error();
  // Em blocos de tamanho estranho: o resultado tem que ser o mesmo da leitura de uma vez.
  std::vector<float> a(samples.size()), b(samples.size());
  uint32_t got = 0;
  ASSERT_EQ(r.read(a.data(), kFrames, &got), PV_OK);
  EXPECT_EQ(got, kFrames);
  ASSERT_EQ(r.seek(0), PV_OK);
  for (uint32_t done = 0; done < kFrames; done += 333) {
    const uint32_t n = std::min<uint32_t>(333, kFrames - done);
    ASSERT_EQ(r.read(b.data() + static_cast<std::size_t>(done) * 2, n, &got), PV_OK);
  }
  EXPECT_EQ(a, b);
  for (std::size_t i = 0; i < samples.size(); ++i)
    ASSERT_EQ(a[i], static_cast<float>(samples[i]) / 8388608.0f) << "amostra " << i;
}

TEST(WavReader, CaminhoComAcentoEmUtf8) {
  TempDir dir;
  const auto path = dir.write(fs::path(u8"canção-ação.wav"), riff({fmtChunk({}), dataChunk(pcm16({8192}))}));
  WavReader r;
  ASSERT_EQ(r.open(path.c_str()), PV_OK) << r.error();
  EXPECT_EQ(readAll(r, 1), (std::vector<float>{0.25f}));
}

// --- A16: falhas provocadas ---

TEST(WavReaderA16, TruncadoERecusadoNoCarregamento) {
  TempDir dir;
  Fmt f;
  f.bits = 24;
  // Cabeçalho declara 3000 bytes de áudio, o arquivo só tem 300 (cópia interrompida).
  Bytes full = riff({fmtChunk(f), dataChunk(pcm24(std::vector<int32_t>(100, 1000)), 3000)});
  const auto path = dir.write("truncado.wav", full);
  WavReader r;
  EXPECT_EQ(r.open(path.c_str()), PV_ERR_IO);
  EXPECT_FALSE(r.isOpen());
  EXPECT_NE(r.error().find("truncado.wav"), std::string::npos) << r.error();
  EXPECT_NE(r.error().find("truncado"), std::string::npos) << r.error();

  // Cortado no meio do cabeçalho.
  full.resize(30);
  EXPECT_EQ(r.open(dir.write("cabecalho-cortado.wav", full).c_str()), PV_ERR_IO);
}

TEST(WavReaderA16, CorrompidoERecusadoComPvErrIo) {
  TempDir dir;
  WavReader r;
  const Bytes audio = pcm16({1, 2, 3});

  Bytes notRiff = riff({fmtChunk({}), dataChunk(audio)});
  std::memcpy(notRiff.data(), "RIFX", 4);
  EXPECT_EQ(r.open(dir.write("rifx.wav", notRiff).c_str()), PV_ERR_IO);

  EXPECT_EQ(r.open(dir.write("sem-fmt.wav", riff({dataChunk(audio)})).c_str()), PV_ERR_IO);
  EXPECT_EQ(r.open(dir.write("sem-data.wav", riff({fmtChunk({})})).c_str()), PV_ERR_IO);

  Bytes shortFmt;
  putTag(shortFmt, "fmt ");
  put32(shortFmt, 8);
  shortFmt.insert(shortFmt.end(), 8, 0);
  EXPECT_EQ(r.open(dir.write("fmt-curto.wav", riff({shortFmt, dataChunk(audio)})).c_str()), PV_ERR_IO);

  Bytes badAlign = fmtChunk({});
  badAlign[8 + 12] = 7;  // block align
  EXPECT_EQ(r.open(dir.write("align.wav", riff({badAlign, dataChunk(audio)})).c_str()), PV_ERR_IO);

  Bytes garbage(200);
  for (std::size_t i = 0; i < garbage.size(); ++i) garbage[i] = static_cast<unsigned char>(i * 31 + 7);
  EXPECT_EQ(r.open(dir.write("lixo.wav", garbage).c_str()), PV_ERR_IO);

  EXPECT_EQ(r.open(dir.write("vazio.wav", {}).c_str()), PV_ERR_IO);
  EXPECT_EQ(r.open(TempDir::utf8(dir.path() / "nao-existe.wav").c_str()), PV_ERR_IO);
  EXPECT_EQ(r.open(TempDir::utf8(dir.path()).c_str()), PV_ERR_IO);  // pasta, não arquivo
}

TEST(WavReaderA16, ForaDoFormatoDoMotorDevolvePvErrFormat) {
  TempDir dir;
  WavReader r;
  Fmt f;
  f.rate = 44100;
  EXPECT_EQ(r.open(dir.write("44k.wav", riff({fmtChunk(f), dataChunk(pcm16({1}))})).c_str()), PV_ERR_FORMAT);
  EXPECT_NE(r.error().find("44100"), std::string::npos) << r.error();

  f = Fmt{};
  f.rate = 96000;
  EXPECT_EQ(r.open(dir.write("96k.wav", riff({fmtChunk(f), dataChunk(pcm16({1}))})).c_str()), PV_ERR_FORMAT);

  f = Fmt{};
  f.bits = 8;
  EXPECT_EQ(r.open(dir.write("8b.wav", riff({fmtChunk(f), dataChunk({1, 2})})).c_str()), PV_ERR_FORMAT);

  f = Fmt{};
  f.bits = 32;  // PCM inteiro de 32 bits
  EXPECT_EQ(r.open(dir.write("i32.wav", riff({fmtChunk(f), dataChunk(Bytes(4))})).c_str()), PV_ERR_FORMAT);

  f = Fmt{};
  f.tag = 3;
  f.bits = 64;
  EXPECT_EQ(r.open(dir.write("f64.wav", riff({fmtChunk(f), dataChunk(Bytes(8))})).c_str()), PV_ERR_FORMAT);

  f = Fmt{};
  f.channels = 6;
  EXPECT_EQ(r.open(dir.write("6ch.wav", riff({fmtChunk(f), dataChunk(Bytes(12))})).c_str()), PV_ERR_FORMAT);

  f = Fmt{};
  f.tag = 0x55;  // MP3 dentro de WAV
  EXPECT_EQ(r.open(dir.write("mp3.wav", riff({fmtChunk(f), dataChunk(Bytes(4))})).c_str()), PV_ERR_FORMAT);
}

TEST(WavReaderA16, ArquivoQueEncolheDepoisDeAbertoDaSilencioEPvErrIo) {
  TempDir dir;
  std::vector<int16_t> samples(8000, 16384);
  const auto path = dir.write("encolhe.wav", riff({fmtChunk({}), dataChunk(pcm16(samples))}));
  WavReader r;
  ASSERT_EQ(r.open(path.c_str()), PV_OK) << r.error();
  // Simula a falha do disco no meio da música cortando o arquivo aberto.
  std::error_code ec;
  fs::resize_file(dir.path() / "encolhe.wav", 44 + 2 * 1000, ec);
  if (ec) GTEST_SKIP() << "o sistema não deixa encolher um arquivo aberto: " << ec.message();

  std::vector<float> v(8000, -9.0f);
  uint32_t got = 0;
  EXPECT_EQ(r.read(v.data(), 8000, &got), PV_ERR_IO);
  // O que o sistema já tinha guardado no buffer do arquivo ainda chega (a libc++ e a do MSVC
  // guardam os primeiros 4 KiB); o contrato é: o que veio do arquivo e silêncio no resto.
  EXPECT_GE(got, 1000u);
  EXPECT_LT(got, 8000u);
  for (uint32_t i = 0; i < got; ++i) ASSERT_EQ(v[i], 0.5f) << i;
  for (uint32_t i = got; i < 8000; ++i) ASSERT_EQ(v[i], 0.0f) << i;
  EXPECT_FALSE(r.error().empty());
}

TEST(WavReader, SemArquivoAbertoDevolvePvErrState) {
  WavReader r;
  float v[4] = {};
  uint32_t got = 7;
  EXPECT_EQ(r.read(v, 4, &got), PV_ERR_STATE);
  EXPECT_EQ(got, 0u);
  EXPECT_EQ(r.seek(0), PV_ERR_STATE);
  EXPECT_EQ(r.open(nullptr), PV_ERR_INVALID_ARG);
}
