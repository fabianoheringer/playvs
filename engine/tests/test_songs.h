// Ajudantes dos testes da lista de músicas: gravam WAVs pequenos de 16 bits e o
// poc-manifest.json numa pasta temporária, com valores que identificam cada amostra.
#pragma once
#include <gtest/gtest.h>

#include <cstdint>
#include <filesystem>
#include <fstream>
#include <functional>
#include <string>
#include <vector>

#include "playvs/engine.h"

namespace playvs_test {

namespace fs = std::filesystem;

// Valor de 16 bits da amostra `frame` do canal `channel`.
using SampleFn = std::function<int16_t(int64_t frame, int channel)>;

inline void putLe(std::ofstream& f, uint32_t v, int bytes) {
  for (int i = 0; i < bytes; ++i) f.put(static_cast<char>((v >> (8 * i)) & 0xFF));
}

inline void writeWav16(const fs::path& path, int channels, int64_t frames, const SampleFn& fn,
                       uint32_t rate = 48000) {
  std::ofstream f(path, std::ios::binary | std::ios::trunc);
  const uint32_t align = static_cast<uint32_t>(channels) * 2u;
  const uint32_t data = static_cast<uint32_t>(frames) * align;
  f.write("RIFF", 4);
  putLe(f, 36u + data, 4);
  f.write("WAVEfmt ", 8);
  putLe(f, 16, 4);
  putLe(f, 1, 2);
  putLe(f, static_cast<uint32_t>(channels), 2);
  putLe(f, rate, 4);
  putLe(f, rate * align, 4);
  putLe(f, align, 2);
  putLe(f, 16, 2);
  f.write("data", 4);
  putLe(f, data, 4);
  std::vector<char> buf;
  buf.reserve(static_cast<std::size_t>(align) * 4096);
  for (int64_t i = 0; i < frames; ++i) {
    for (int c = 0; c < channels; ++c) {
      const auto v = static_cast<uint16_t>(fn(i, c));
      buf.push_back(static_cast<char>(v & 0xFF));
      buf.push_back(static_cast<char>(v >> 8));
    }
    if (buf.size() >= static_cast<std::size_t>(align) * 4096) {
      f.write(buf.data(), static_cast<std::streamsize>(buf.size()));
      buf.clear();
    }
  }
  f.write(buf.data(), static_cast<std::streamsize>(buf.size()));
}

struct StemDef {
  std::string id;
  std::string role;  // click, guide, drums...
  int channels = 1;
  int64_t frames = 0;
  SampleFn fn;
  double gainDb = 0;
  uint32_t rate = 48000;
};

// Grava a música em dir/<nome>/ e devolve o caminho do manifesto (UTF-8).
// endSample > 0 grava o fim marcado da música (spec 0004, R37); <= 0 deixa o campo de fora.
inline std::string writeSong(const fs::path& dir, const std::string& name, const std::vector<StemDef>& stems,
                             int64_t endSample = 0) {
  const fs::path songDir = dir / name;
  fs::create_directories(songDir);
  std::ofstream m(songDir / "poc-manifest.json", std::ios::binary | std::ios::trunc);
  m << "{\n  \"format\": 0,\n  \"title\": \"" << name << "\",\n  \"sampleRate\": 48000,\n";
  if (endSample > 0) m << "  \"endSample\": " << endSample << ",\n";
  m << "  \"stems\": [\n";
  for (std::size_t i = 0; i < stems.size(); ++i) {
    const StemDef& s = stems[i];
    writeWav16(songDir / (s.id + ".wav"), s.channels, s.frames, s.fn, s.rate);
    m << "    { \"id\": \"" << s.id << "\", \"file\": \"" << s.id << ".wav\", \"role\": \"" << s.role
      << "\", \"gainDb\": " << s.gainDb << " }" << (i + 1 < stems.size() ? ",\n" : "\n");
  }
  m << "  ]\n}\n";
  const std::u8string u8 = (songDir / "poc-manifest.json").u8string();
  return std::string(u8.begin(), u8.end());
}

// Pasta temporária própria de cada teste, apagada no fim.
class TempDir {
 public:
  TempDir() {
    const auto* info = ::testing::UnitTest::GetInstance()->current_test_info();
    path_ = fs::temp_directory_path() / (std::string("playvs-") + info->test_suite_name() + "-" + info->name());
    fs::remove_all(path_);
    fs::create_directories(path_);
  }
  ~TempDir() {
    std::error_code ec;
    fs::remove_all(path_, ec);
  }
  const fs::path& path() const { return path_; }

 private:
  fs::path path_;
};

inline pv_config nullConfig(uint32_t buffer) {
  pv_config c{};
  c.struct_size = sizeof(c);
  c.sample_rate = 48000;
  c.buffer_frames = buffer;
  c.read_ahead_ms = 2000;
  c.device_type = PV_DEVICE_NULL;
  c.loopback_input = -1;
  return c;
}

// Valor de 16 bits que identifica a amostra k da música `song` (1, 2, 3...): nunca zero,
// sinal e faixa diferentes por música, então dá para saber de onde veio cada amostra.
inline int16_t marker(int song, int64_t k) {
  const int v = static_cast<int>(k % 7000) + 1 + (song - 1) * 7000;
  return static_cast<int16_t>(song % 2 == 1 ? v : -v);
}
inline float markerFloat(int song, int64_t k) { return static_cast<float>(marker(song, k)) / 32768.0f; }

inline StemDef markerStem(int song, int64_t frames, const std::string& role = "drums") {
  return StemDef{"marca", role, 1, frames, [song](int64_t k, int) { return marker(song, k); }};
}

struct Output {
  std::vector<float> click, band;
};

inline Output render(pv_engine* e, uint32_t frames) {
  Output o{std::vector<float>(frames), std::vector<float>(frames)};
  float* chans[2] = {o.click.data(), o.band.data()};
  EXPECT_EQ(pv_engine_render_offline(e, chans, 2, frames), PV_OK);
  return o;
}

inline std::vector<pv_event> drainEvents(pv_engine* e) {
  std::vector<pv_event> out;
  pv_event ev{};
  while (pv_engine_poll_event(e, &ev) == 1) out.push_back(ev);
  return out;
}

inline pv_stats stats(pv_engine* e) {
  pv_stats s{};
  s.struct_size = sizeof(s);
  EXPECT_EQ(pv_engine_get_stats(e, &s), PV_OK);
  return s;
}

}  // namespace playvs_test
