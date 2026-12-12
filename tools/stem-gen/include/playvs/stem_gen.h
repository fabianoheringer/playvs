// Gerador de stems sintéticos de teste (spec 0002, Critérios de aceite: conjunto padrão).
// Sem JUCE: o playvs-poc gen-stems e, depois, a tela de diagnóstico do iPad usam esta biblioteca.
//
// Conjunto padrão: 3 músicas de 5 min, cada uma com 24 stems (12 mono e 12 estéreo) em WAV
// PCM de 24 bits a 48 kHz, numa pasta por música com o poc-manifest.json. Os níveis deixam o
// bus da banda (todos os papéis menos click e guia, estéreo somado como (E+D)/2) no máximo em
// -3 dBFS. Cerca de 4,7 GB; nunca entra no repositório.
#pragma once
#include <cstdint>
#include <filesystem>
#include <functional>
#include <string>
#include <vector>

namespace playvs::stemgen {

inline constexpr uint32_t kSampleRate = 48000;
inline constexpr uint32_t kBitsPerSample = 24;
inline constexpr double kBandPeakDbfs = -3.0;
inline constexpr const char* kManifestName = "poc-manifest.json";

struct Options {
  std::filesystem::path out;  // pasta onde nascem musica-1, musica-2, ...
  int songs = 3;              // 1 a 99
  double minutes = 5.0;       // duração de cada música, de 1 s (1/60) a 60 min
};

struct StemSpec {
  std::string id;    // também é o nome do arquivo, sem o .wav
  std::string role;  // "click", "guide", "drums", ...
  uint32_t channels;
  bool clickBus;     // click e guia vão para o bus de click; o resto para o da banda
};

// Os 24 stems de cada música, na ordem do manifesto.
const std::vector<StemSpec>& standardStems();

// Quadros de cada música para a duração pedida.
int64_t framesFor(double minutes);

// Bytes que o conjunto ocupa no disco (cabeçalhos e manifestos incluídos).
uint64_t expectedBytes(const Options& options);

// Confere as opções; devolve texto vazio se estiverem boas.
std::string validate(const Options& options);

// Chamado depois de cada arquivo gravado: música (a partir de 1), stem (a partir de 1) e total de stems.
using Progress = std::function<void(int song, int stem, int stems)>;

// Gera tudo. O conteúdo é determinístico: as mesmas opções dão os mesmos bytes.
// Em erro (opções, disco cheio, pasta sem permissão) devolve false e preenche *error.
bool generate(const Options& options, std::string* error, const Progress& progress = {});

}  // namespace playvs::stemgen
