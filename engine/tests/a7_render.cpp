// A7 (spec 0002, R9 e R10): renderiza 30 s do conjunto de teste no dispositivo nulo, com
// trocas de ganho no meio, em blocos de 64, 128 e 256 amostras.
//
// - Confere que as três saídas são idênticas, amostra por amostra.
// - Grava a saída (float de 32 bits, 2 canais intercalados) e a lista de comandos em JSON,
//   para o modelo independente em Python (tools/reference-model) refazer a conta sem usar o
//   código do motor e comparar.
//
// Uso: playvs_a7_render <pasta de saída>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

#include "playvs/engine.h"
#include "playvs/stem_gen.h"

namespace fs = std::filesystem;

namespace {

constexpr uint32_t kFrames = 30 * 48000;

struct GainChange {
  std::size_t stem;  // índice em standardStems()
  float gain_db;
  int64_t at;
};

// Trocas no meio de blocos e uma rampa que começa antes de a anterior acabar.
const GainChange kChanges[] = {
    {0, -6.0f, 48000 * 2 + 17},       // click
    {5, -12.5f, 48000 * 4 + 100},
    {12, 3.0f, 48000 * 10 + 250},
    {12, -1.5f, 48000 * 10 + 280},    // no meio da rampa anterior
    {20, -60.0f, 48000 * 15 + 1},
    {20, 0.0f, 48000 * 25 + 63},
    {1, -3.0f, 48000 * 29 + 255},     // guia
};

bool render(const std::string& manifest, uint32_t block, std::vector<float>& interleaved) {
  pv_config cfg{};
  cfg.struct_size = sizeof(cfg);
  cfg.sample_rate = 48000;
  cfg.buffer_frames = block;
  cfg.read_ahead_ms = 2000;
  cfg.device_type = PV_DEVICE_NULL;
  cfg.loopback_input = -1;
  pv_engine* e = nullptr;
  if (pv_engine_create(&cfg, &e) != PV_OK || pv_engine_open_device(e) != PV_OK) return false;
  const char* paths[1] = {manifest.c_str()};
  bool ok = pv_engine_set_playlist(e, paths, 1, 1) == PV_OK && pv_engine_play(e, 0) == PV_OK;
  const auto& stems = playvs::stemgen::standardStems();
  for (const GainChange& c : kChanges)
    ok = ok && pv_engine_set_stem_gain(e, stems[c.stem].id.c_str(), c.gain_db, c.at) == PV_OK;
  std::vector<float> l(kFrames), r(kFrames);
  float* chans[2] = {l.data(), r.data()};
  ok = ok && pv_engine_render_offline(e, chans, 2, kFrames) == PV_OK;
  pv_stats s{};
  s.struct_size = sizeof(s);
  ok = ok && pv_engine_get_stats(e, &s) == PV_OK && s.disk_underruns == 0 && s.late_commands == 0;
  pv_engine_destroy(e);
  interleaved.resize(static_cast<std::size_t>(kFrames) * 2);
  for (uint32_t i = 0; i < kFrames; ++i) {
    interleaved[2 * static_cast<std::size_t>(i)] = l[i];
    interleaved[2 * static_cast<std::size_t>(i) + 1] = r[i];
  }
  return ok;
}

std::string jsonEscape(const std::string& s) {
  std::string out;
  for (char c : s) {
    if (c == '"' || c == '\\') out.push_back('\\');
    out.push_back(c);
  }
  return out;
}

}  // namespace

int main(int argc, char** argv) {
  if (argc != 2) {
    std::fprintf(stderr, "uso: playvs_a7_render <pasta de saída>\n");
    return 2;
  }
  const fs::path out = fs::path(argv[1]);
  std::error_code ec;
  fs::create_directories(out, ec);

  playvs::stemgen::Options opt;
  opt.out = out / "stems";
  opt.songs = 1;
  opt.minutes = 0.5;  // 30 s
  std::string error;
  if (!playvs::stemgen::generate(opt, &error)) {
    std::fprintf(stderr, "gen-stems falhou: %s\n", error.c_str());
    return 1;
  }
  const std::u8string u8 = (opt.out / "musica-1" / playvs::stemgen::kManifestName).u8string();
  const std::string manifest(u8.begin(), u8.end());

  std::vector<float> ref;
  for (uint32_t block : {64u, 128u, 256u}) {
    std::vector<float> got;
    if (!render(manifest, block, got)) {
      std::fprintf(stderr, "a renderização com blocos de %u falhou\n", block);
      return 1;
    }
    if (ref.empty()) {
      ref = std::move(got);
      continue;
    }
    for (std::size_t i = 0; i < ref.size(); ++i) {
      if (std::memcmp(&ref[i], &got[i], sizeof(float)) != 0) {
        std::fprintf(stderr, "R10: com blocos de %u a amostra %zu do canal %zu difere (%.9g contra %.9g)\n", block,
                     i / 2, i % 2, static_cast<double>(got[i]), static_cast<double>(ref[i]));
        return 1;
      }
    }
  }

  std::ofstream f(out / "motor.f32", std::ios::binary | std::ios::trunc);
  f.write(reinterpret_cast<const char*>(ref.data()), static_cast<std::streamsize>(ref.size() * sizeof(float)));
  std::ofstream j(out / "comandos.json", std::ios::binary | std::ios::trunc);
  j << "{\n  \"manifest\": \"" << jsonEscape(manifest) << "\",\n  \"frames\": " << kFrames
    << ",\n  \"channels\": [\"click\", \"band\"],\n  \"gainChanges\": [\n";
  const auto& stems = playvs::stemgen::standardStems();
  const std::size_t n = sizeof(kChanges) / sizeof(kChanges[0]);
  for (std::size_t i = 0; i < n; ++i) {
    char db[32];
    std::snprintf(db, sizeof db, "%.9g", static_cast<double>(kChanges[i].gain_db));
    j << "    { \"stem\": \"" << stems[kChanges[i].stem].id << "\", \"gainDb\": " << db << ", \"at\": " << kChanges[i].at
      << " }" << (i + 1 < n ? ",\n" : "\n");
  }
  j << "  ]\n}\n";
  if (!f || !j) {
    std::fprintf(stderr, "erro ao gravar em %s\n", out.string().c_str());
    return 1;
  }
  std::printf("A7: blocos de 64, 128 e 256 idênticos; saída em %s\n", out.string().c_str());
  return 0;
}
