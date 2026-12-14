// Manifesto mínimo de uma música da prova de conceito (spec 0002, Manifesto de uma música).
// Roda só na linha do cliente, dentro de set_playlist: lê arquivo e aloca.
#pragma once
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

#include "playvs/engine.h"

namespace playvs {

struct StemManifest {
  std::string id;
  std::string file;  // como está no manifesto, relativo à pasta da música
  std::string path;  // caminho completo em UTF-8, preenchido por loadManifest
  std::string role;
  double gain_db = 0.0;
  int32_t bus = PV_BUS_BAND;
};

struct SongManifest {
  std::string title;
  std::vector<StemManifest> stems;
  // Fim marcado na Montagem (spec 0004, R37), em quadros a 48 kHz; 0 = fim dos arquivos.
  int64_t end_sample = 0;
};

inline constexpr std::size_t kMaxStemsPerSong = 64;

// Papéis click e guide vão para o bus de click; todo o resto para o bus da banda (R3).
int32_t busForRole(std::string_view role);

// PV_ERR_IO: JSON inválido ou campo obrigatório ausente. PV_ERR_FORMAT: format diferente de 0,
// sampleRate diferente de 48000, música sem stems ou com mais de kMaxStemsPerSong.
// Em erro, *error diz o motivo.
pv_result parseManifest(std::string_view text, SongManifest& out, std::string* error);

// Lê o arquivo (caminho em UTF-8), interpreta e preenche StemManifest::path.
pv_result loadManifest(const char* utf8_path, SongManifest& out, std::string* error);

}  // namespace playvs
