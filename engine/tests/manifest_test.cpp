// Manifesto mínimo da prova de conceito (spec 0002, Manifesto de uma música).
#include <gtest/gtest.h>

#include <string>

#include "manifest.h"

using playvs::parseManifest;
using playvs::SongManifest;

TEST(Manifest, LeOExemploDaSpec) {
  const char* text = R"({
  "format": 0,
  "title": "Teste 1",
  "sampleRate": 48000,
  "stems": [
    { "id": "click", "file": "click.wav", "role": "click", "gainDb": 0 },
    { "id": "guia", "file": "guia.wav", "role": "guide", "gainDb": 0 },
    { "id": "bateria", "file": "bateria.wav", "role": "drums", "gainDb": -3 }
  ]
})";
  SongManifest m;
  std::string err;
  ASSERT_EQ(parseManifest(text, m, &err), PV_OK) << err;
  EXPECT_EQ(m.title, "Teste 1");
  ASSERT_EQ(m.stems.size(), 3u);
  EXPECT_EQ(m.stems[0].bus, PV_BUS_CLICK);
  EXPECT_EQ(m.stems[1].bus, PV_BUS_CLICK);
  EXPECT_EQ(m.stems[2].bus, PV_BUS_BAND);
  EXPECT_EQ(m.stems[2].id, "bateria");
  EXPECT_EQ(m.stems[2].file, "bateria.wav");
  EXPECT_EQ(m.stems[2].gain_db, -3.0);
}

TEST(Manifest, NumerosEscapesEBomDoWindows) {
  const char* text =
      "\xEF\xBB\xBF{\"format\":0,\"sampleRate\":4.8e4,\"title\":\"Can\\u00e7\\u00e3o \\\"A\\\"\","
      "\"stems\":[{\"id\":\"baixo\",\"file\":\"pasta\\/baixo.wav\",\"gainDb\":-1.5,\"extra\":[1,true,null]}]}";
  SongManifest m;
  std::string err;
  ASSERT_EQ(parseManifest(text, m, &err), PV_OK) << err;
  EXPECT_EQ(m.title, "Can\xC3\xA7\xC3\xA3o \"A\"");
  EXPECT_EQ(m.stems[0].file, "pasta/baixo.wav");
  EXPECT_EQ(m.stems[0].gain_db, -1.5);
  EXPECT_EQ(m.stems[0].bus, PV_BUS_BAND);  // sem role: banda
}

TEST(Manifest, ErrosDeFormatoEDeConteudo) {
  SongManifest m;
  std::string err;
  EXPECT_EQ(parseManifest("", m, &err), PV_ERR_IO);
  EXPECT_EQ(parseManifest("{\"format\":0,", m, &err), PV_ERR_IO);
  EXPECT_EQ(parseManifest("[]", m, &err), PV_ERR_IO);
  EXPECT_EQ(parseManifest("{\"sampleRate\":48000,\"stems\":[]}", m, &err), PV_ERR_IO);  // sem format
  EXPECT_EQ(parseManifest("{\"format\":1,\"sampleRate\":48000,\"stems\":[{\"id\":\"a\",\"file\":\"a.wav\"}]}", m, &err),
            PV_ERR_FORMAT);
  EXPECT_EQ(parseManifest("{\"format\":0,\"sampleRate\":44100,\"stems\":[{\"id\":\"a\",\"file\":\"a.wav\"}]}", m, &err),
            PV_ERR_FORMAT);
  EXPECT_EQ(parseManifest("{\"format\":0,\"sampleRate\":48000,\"stems\":[]}", m, &err), PV_ERR_FORMAT);
  EXPECT_EQ(parseManifest("{\"format\":0,\"sampleRate\":48000,\"stems\":[{\"file\":\"a.wav\"}]}", m, &err), PV_ERR_IO);
  EXPECT_EQ(parseManifest("{\"format\":0,\"sampleRate\":48000,\"stems\":[{\"id\":\"a\"}]}", m, &err), PV_ERR_IO);
  EXPECT_EQ(parseManifest(
                "{\"format\":0,\"sampleRate\":48000,\"stems\":[{\"id\":\"a\",\"file\":\"a.wav\"},{\"id\":\"a\",\"file\":\"b.wav\"}]}",
                m, &err),
            PV_ERR_IO);
  EXPECT_NE(err.find("repetido"), std::string::npos);
  EXPECT_EQ(parseManifest("{\"format\":0,\"sampleRate\":48000,\"stems\":[{\"id\":\"a\",\"file\":\"a.wav\",\"gainDb\":\"x\"}]}",
                          m, &err),
            PV_ERR_IO);
  EXPECT_EQ(parseManifest("{\"format\":0} lixo", m, &err), PV_ERR_IO);
  // Aninhamento absurdo não derruba o leitor.
  EXPECT_EQ(parseManifest(std::string(10000, '['), m, &err), PV_ERR_IO);
}

// Spec 0004, R37: fim marcado da música, opcional.
TEST(Manifest, A36_FimMarcadoOpcional) {
  const std::string head = "{\"format\":0,\"sampleRate\":48000,";
  const std::string stems = "\"stems\":[{\"id\":\"a\",\"file\":\"a.wav\"}]}";
  SongManifest m;
  std::string err;
  ASSERT_EQ(parseManifest(head + stems, m, &err), PV_OK) << err;
  EXPECT_EQ(m.end_sample, 0);  // sem o campo: vale o fim dos arquivos
  ASSERT_EQ(parseManifest(head + "\"endSample\":240000," + stems, m, &err), PV_OK) << err;
  EXPECT_EQ(m.end_sample, 240000);
  ASSERT_EQ(parseManifest(head + "\"endSample\":86400000," + stems, m, &err), PV_OK) << err;  // 30 min
  EXPECT_EQ(m.end_sample, 86400000);
  for (const char* bad : {"0", "-5", "1.5", "\"240000\"", "null", "1e300"}) {
    EXPECT_EQ(parseManifest(head + "\"endSample\":" + bad + "," + stems, m, &err), PV_ERR_FORMAT) << bad;
    EXPECT_NE(err.find("endSample"), std::string::npos) << err;
  }
}
