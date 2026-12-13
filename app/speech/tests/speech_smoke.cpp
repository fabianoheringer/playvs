// Fumaça da playvs_speech (spec 0006): a API responde sem modelo e, com PLAYVS_SPEECH_MODEL
// no ambiente, reconhece um trecho (o CI não baixa o modelo; o teste com modelo roda à mão).
#include "playvs/speech.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

int main(int argc, char** argv) {
  if (pvs_api_version() != PVS_API_VERSION) return 1;
  if (pvs_open("nao-existe.bin") != nullptr) return 2;
  char* r = pvs_transcribe(nullptr, nullptr, 0, nullptr, nullptr);
  if (r == nullptr || std::strstr(r, "\"ok\":false") == nullptr) return 3;
  pvs_free(r);
  const char* model = std::getenv("PLAYVS_SPEECH_MODEL");
  if (model == nullptr) {
    std::puts("sem PLAYVS_SPEECH_MODEL: só a API sem modelo foi conferida");
    return 0;
  }
  void* ctx = pvs_open(model);
  if (ctx == nullptr) return 4;
  // Arquivo .f32 (mono, 16 kHz) no argumento, ou 1 s de silêncio.
  std::vector<float> pcm(16000, 0.0f);
  if (argc > 1) {
    FILE* f = std::fopen(argv[1], "rb");
    if (f == nullptr) return 5;
    pcm.clear();
    float v;
    while (std::fread(&v, sizeof v, 1, f) == 1) pcm.push_back(v);
    std::fclose(f);
  }
  r = pvs_transcribe(ctx, pcm.data(), static_cast<int32_t>(pcm.size()), "auto", "Intro, Verso, Refrão, Verse, Chorus.");
  if (r == nullptr) return 6;
  std::puts(r);
  const bool ok = std::strstr(r, "\"ok\":true") != nullptr;
  pvs_free(r);
  pvs_close(ctx);
  return ok ? 0 : 7;
}
