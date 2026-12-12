// Gerador de stems de teste (spec 0002, conjunto padrão dos Critérios de aceite).
// Os arquivos gerados são relidos com o leitor de WAV do motor.
#include <gtest/gtest.h>

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

#include "playvs/stem_gen.h"
#include "wav_reader.h"

namespace fs = std::filesystem;
namespace sg = playvs::stemgen;

namespace {

class TempDir {
 public:
  explicit TempDir(const std::string& name)
      : path_(fs::temp_directory_path() / ("playvs-stemgen-" + name)) {
    fs::remove_all(path_);
  }
  ~TempDir() {
    std::error_code ec;
    fs::remove_all(path_, ec);
  }
  const fs::path& path() const { return path_; }

 private:
  fs::path path_;
};

std::string utf8(const fs::path& p) {
  const std::u8string s = p.u8string();
  return std::string(s.begin(), s.end());
}

std::vector<char> bytesOf(const fs::path& p) {
  std::ifstream f(p, std::ios::binary);
  return {std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>()};
}

uint64_t folderBytes(const fs::path& dir) {
  uint64_t total = 0;
  for (const auto& e : fs::recursive_directory_iterator(dir))
    if (e.is_regular_file()) total += e.file_size();
  return total;
}

}  // namespace

TEST(StemGen, ConjuntoPadraoTem24StemsSendo12MonoE12Estereo) {
  const auto& stems = sg::standardStems();
  ASSERT_EQ(stems.size(), 24u);
  int mono = 0, stereo = 0, clickBus = 0;
  for (const auto& s : stems) {
    (s.channels == 1 ? mono : stereo) += 1;
    if (s.clickBus) {
      ++clickBus;
      EXPECT_TRUE(s.role == "click" || s.role == "guide") << s.id;
    }
  }
  EXPECT_EQ(mono, 12);
  EXPECT_EQ(stereo, 12);
  EXPECT_EQ(clickBus, 2);
}

TEST(StemGen, ConjuntoPadraoSomaCercaDe4v7GB) {
  const sg::Options o{"qualquer", 3, 5.0};
  const double gb = static_cast<double>(sg::expectedBytes(o)) / 1e9;
  EXPECT_GT(gb, 4.6);
  EXPECT_LT(gb, 4.8);
}

TEST(StemGen, RecusaOpcoesForaDosLimites) {
  EXPECT_FALSE(sg::validate({"", 3, 5.0}).empty());
  EXPECT_FALSE(sg::validate({"x", 0, 5.0}).empty());
  EXPECT_FALSE(sg::validate({"x", 100, 5.0}).empty());
  EXPECT_FALSE(sg::validate({"x", 3, 0.0}).empty());
  EXPECT_FALSE(sg::validate({"x", 3, 61.0}).empty());
  EXPECT_FALSE(sg::validate({"x", 3, std::nan("")}).empty());
  EXPECT_TRUE(sg::validate({"x", 3, 5.0}).empty());
  std::string error;
  EXPECT_FALSE(sg::generate({"", 3, 5.0}, &error));
  EXPECT_FALSE(error.empty());
}

TEST(StemGen, GeraWav24BitsA48kQueOLeitorDoMotorAceita) {
  TempDir dir("formato");
  // Número ímpar de quadros (pouco mais de 3 s), para os mono de 24 bits precisarem do byte
  // de enchimento.
  const sg::Options o{dir.path(), 2, 144001.0 / (60.0 * 48000.0)};
  const int64_t frames = sg::framesFor(o.minutes);
  ASSERT_EQ(frames % 2, 1);
  int calls = 0;
  std::string error;
  ASSERT_TRUE(sg::generate(o, &error, [&](int, int, int) { ++calls; })) << error;
  EXPECT_EQ(calls, 48);
  EXPECT_EQ(folderBytes(dir.path()), sg::expectedBytes(o));

  for (int song = 1; song <= 2; ++song) {
    const fs::path songDir = dir.path() / ("musica-" + std::to_string(song));
    const fs::path manifest = songDir / sg::kManifestName;
    ASSERT_TRUE(fs::exists(manifest));
    const std::vector<char> m = bytesOf(manifest);
    const std::string text(m.begin(), m.end());
    EXPECT_NE(text.find("\"format\": 0"), std::string::npos);
    EXPECT_NE(text.find("\"sampleRate\": 48000"), std::string::npos);
    EXPECT_NE(text.find("\"title\": \"Teste " + std::to_string(song) + "\""), std::string::npos);

    for (const auto& s : sg::standardStems()) {
      EXPECT_NE(text.find("\"id\": \"" + s.id + "\", \"file\": \"" + s.id + ".wav\", \"role\": \"" + s.role + "\""),
                std::string::npos)
          << s.id;
      playvs::WavReader r;
      ASSERT_EQ(r.open(utf8(songDir / (s.id + ".wav")).c_str()), PV_OK) << r.error();
      EXPECT_EQ(r.info().sample_rate, 48000u);
      EXPECT_EQ(r.info().format, playvs::WavSampleFormat::Pcm24);
      EXPECT_EQ(r.info().channels, s.channels);
      EXPECT_EQ(r.info().frames, frames);
    }
  }
}

TEST(StemGen, BusDaBandaFicaNoMaximoEmMenos3dBFS) {
  TempDir dir("niveis");
  const sg::Options o{dir.path(), 3, 2.5 / 60.0};
  std::string error;
  ASSERT_TRUE(sg::generate(o, &error)) << error;
  const auto frames = static_cast<uint32_t>(sg::framesFor(o.minutes));
  const double limit = std::pow(10.0, sg::kBandPeakDbfs / 20.0);

  for (int song = 1; song <= o.songs; ++song) {
    const fs::path songDir = dir.path() / ("musica-" + std::to_string(song));
    std::vector<double> band(frames, 0.0), click(frames, 0.0);
    double clickEnergy = 0, bandEnergyPerStem = 0;
    for (const auto& s : sg::standardStems()) {
      playvs::WavReader r;
      ASSERT_EQ(r.open(utf8(songDir / (s.id + ".wav")).c_str()), PV_OK) << r.error();
      std::vector<float> v(static_cast<std::size_t>(frames) * s.channels);
      uint32_t got = 0;
      ASSERT_EQ(r.read(v.data(), frames, &got), PV_OK);
      ASSERT_EQ(got, frames);
      double energy = 0;
      for (uint32_t i = 0; i < frames; ++i) {
        // Soma em mono como o motor: (E+D)/2.
        const double mono = s.channels == 1 ? v[i] : (static_cast<double>(v[2 * i]) + v[2 * i + 1]) / 2.0;
        (s.clickBus ? click : band)[i] += mono;
        energy += mono * mono;
      }
      EXPECT_GT(energy, 0.0) << s.id << " está em silêncio";
      if (s.clickBus) clickEnergy += energy;
      else bandEnergyPerStem = energy;
    }
    const double bandPeak = *std::max_element(band.begin(), band.end(), [](double a, double b) {
      return std::abs(a) < std::abs(b);
    });
    const double clickPeak = *std::max_element(click.begin(), click.end(), [](double a, double b) {
      return std::abs(a) < std::abs(b);
    });
    EXPECT_LE(std::abs(bandPeak), limit) << "música " << song;
    EXPECT_GT(std::abs(bandPeak), std::pow(10.0, -20.0 / 20.0)) << "banda baixa demais na música " << song;
    EXPECT_LT(std::abs(clickPeak), 1.0) << "música " << song;
    EXPECT_GT(clickEnergy, 0.0);
    EXPECT_GT(bandEnergyPerStem, 0.0);
  }
}

TEST(StemGen, MesmasOpcoesDaoOsMesmosBytesEMusicasDiferentesNao) {
  TempDir a("det-a"), b("det-b");
  const sg::Options oa{a.path(), 2, 1.5 / 60.0};
  sg::Options ob = oa;
  ob.out = b.path();
  std::string error;
  ASSERT_TRUE(sg::generate(oa, &error)) << error;
  ASSERT_TRUE(sg::generate(ob, &error)) << error;
  for (const auto& s : sg::standardStems()) {
    const fs::path rel = fs::path("musica-1") / (s.id + ".wav");
    EXPECT_EQ(bytesOf(a.path() / rel), bytesOf(b.path() / rel)) << s.id;
  }
  // As músicas mudam a banda; o click e a guia são os mesmos.
  EXPECT_NE(bytesOf(a.path() / "musica-1" / "baixo.wav"), bytesOf(a.path() / "musica-2" / "baixo.wav"));
  EXPECT_EQ(bytesOf(a.path() / "musica-1" / "click.wav"), bytesOf(a.path() / "musica-2" / "click.wav"));
}

TEST(StemGen, ClickCaiNasBatidasA120Bpm) {
  TempDir dir("click");
  const sg::Options o{dir.path(), 1, 4.0 / 60.0};
  std::string error;
  ASSERT_TRUE(sg::generate(o, &error)) << error;
  playvs::WavReader r;
  ASSERT_EQ(r.open(utf8(dir.path() / "musica-1" / "click.wav").c_str()), PV_OK) << r.error();
  const auto frames = static_cast<uint32_t>(r.info().frames);
  std::vector<float> v(frames);
  uint32_t got = 0;
  ASSERT_EQ(r.read(v.data(), frames, &got), PV_OK);
  for (uint32_t i = 0; i < frames; ++i) {
    const bool inClick = i % 24000 < 480;
    if (!inClick) {
      ASSERT_EQ(v[i], 0.0f) << "amostra " << i;
    }
  }
  // Cada batida tem som logo no começo (a amostra 0 do seno vale 0).
  for (uint32_t beat = 0; beat * 24000 < frames; ++beat) EXPECT_NE(v[beat * 24000 + 1], 0.0f) << "batida " << beat;
}
