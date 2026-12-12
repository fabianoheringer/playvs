// Log JSON Lines (spec 0002, R15, A14 e A16: uma falha ao gravar o log não muda o áudio).
#include <gtest/gtest.h>

#include <fstream>
#include <string>
#include <vector>

#include "event_log.h"
#include "playvs/engine.h"
#include "test_songs.h"

using namespace playvs_test;

namespace {

std::vector<std::string> readLines(const fs::path& p) {
  std::vector<std::string> out;
  std::ifstream f(p);
  for (std::string line; std::getline(f, line);) out.push_back(line);
  return out;
}

int countType(const std::vector<std::string>& lines, const std::string& type) {
  int n = 0;
  for (const auto& l : lines)
    if (l.rfind("{\"type\":\"" + type + "\"", 0) == 0) ++n;
  return n;
}

bool hasEvent(const std::vector<std::string>& lines, const std::string& name) {
  for (const auto& l : lines)
    if (l.find("\"event\":\"" + name + "\"") != std::string::npos) return true;
  return false;
}

// Toca 25 s de uma música de 30 s no dispositivo nulo, com ou sem log.
Output playWithLog(const fs::path& dir, const std::string& logPath, std::vector<pv_event>* events = nullptr) {
  const std::string m = writeSong(dir, "musica-1", {markerStem(1, 30 * 48000)});
  pv_config cfg = nullConfig(256);
  cfg.log_path = logPath.empty() ? nullptr : logPath.c_str();
  pv_engine* e = nullptr;
  EXPECT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  EXPECT_EQ(pv_engine_open_device(e), PV_OK);
  const char* paths[1] = {m.c_str()};
  EXPECT_EQ(pv_engine_set_playlist(e, paths, 1, 0), PV_OK);
  EXPECT_EQ(pv_engine_play(e, PV_NOW), PV_OK);
  Output all;
  for (int i = 0; i < 25; ++i) {
    Output o = render(e, 48000);
    all.click.insert(all.click.end(), o.click.begin(), o.click.end());
    all.band.insert(all.band.end(), o.band.begin(), o.band.end());
  }
  EXPECT_EQ(pv_engine_close_device(e), PV_OK);
  std::vector<pv_event> ev = drainEvents(e);
  if (events != nullptr) *events = ev;
  pv_engine_destroy(e);
  return all;
}

}  // namespace

TEST(EventLog, UtcEEscapeDeJson) {
  EXPECT_EQ(playvs::utcString(0), "1970-01-01T00:00:00.000000Z");
  EXPECT_EQ(playvs::utcString(1797053400123456), "2026-12-12T05:30:00.123456Z");
  EXPECT_EQ(playvs::jsonString("a\"b\\c\nd\x01ç"), "\"a\\\"b\\\\c\\nd\\u0001ç\"");
  EXPECT_STREQ(playvs::eventTypeName(PV_EV_LOOPBACK_GLITCH), "LOOPBACK_GLITCH");
  EXPECT_STREQ(playvs::eventTypeName(PV_EV_ERROR), "ERROR");
}

// R15 e A14: abertura, eventos, estatísticas a cada 10 s com o histograma da CPU, memória a cada
// volta da lista e fechamento.
TEST(EventLog, GravaAberturaEventosEstatisticasEFechamento) {
  TempDir dir;
  const fs::path logPath = dir.path() / "teste.jsonl";
  playWithLog(dir.path(), logPath.string());
  const auto lines = readLines(logPath);
  ASSERT_FALSE(lines.empty());
  for (const auto& l : lines) {
    EXPECT_EQ(l.front(), '{') << l;
    EXPECT_EQ(l.back(), '}') << l;
  }
  EXPECT_EQ(lines.front().rfind("{\"type\":\"event\"", 0), 0u);  // DEVICE_OPENED vem antes da linha open
  EXPECT_EQ(countType(lines, "open"), 1);
  EXPECT_EQ(countType(lines, "stats"), 2);  // 25 s: janelas de 10 e 20 s
  EXPECT_EQ(countType(lines, "close"), 1);
  EXPECT_EQ(countType(lines, "memory"), 1);
  EXPECT_EQ(countType(lines, "log_gap"), 0);
  EXPECT_EQ(lines.back().rfind("{\"type\":\"close\"", 0), 0u);
  EXPECT_TRUE(hasEvent(lines, "DEVICE_OPENED"));
  EXPECT_TRUE(hasEvent(lines, "SONG_STARTED"));
  for (const auto& l : lines) {
    if (l.rfind("{\"type\":\"open\"", 0) == 0) {
      EXPECT_NE(l.find("\"sample_rate_granted\":48000"), std::string::npos);
      EXPECT_NE(l.find("\"buffer_granted\":256"), std::string::npos);
      EXPECT_NE(l.find("\"engine_commit\":"), std::string::npos);
      EXPECT_NE(l.find("\"api\":\"nulo\""), std::string::npos);
    }
    if (l.rfind("{\"type\":\"stats\"", 0) == 0) {
      EXPECT_NE(l.find("\"cpu_histogram\":[["), std::string::npos);
      EXPECT_NE(l.find("\"late_callbacks\":"), std::string::npos);
      EXPECT_NE(l.find("\"utc\":\"20"), std::string::npos);
    }
  }
}

// A16: com o log impossível de gravar, o áudio sai idêntico, o ERROR vem uma vez só e as
// linhas perdidas são contadas.
TEST(EventLog, A16_FalhaAoGravarNaoMudaOAudio) {
  TempDir dir;
  const Output reference = playWithLog(dir.path(), "");
  std::vector<pv_event> events;
  const fs::path bad = dir.path() / "nao-existe" / "teste.jsonl";
  const Output withBadLog = playWithLog(dir.path(), bad.string(), &events);
  EXPECT_EQ(withBadLog.click, reference.click);
  EXPECT_EQ(withBadLog.band, reference.band);
  int errors = 0;
  for (const pv_event& ev : events)
    if (ev.type == PV_EV_ERROR && ev.value == PV_ERR_IO) ++errors;
  EXPECT_EQ(errors, 1);
  EXPECT_FALSE(fs::exists(bad));
}

// Quando o disco volta, o log continua e marca o trecho perdido.
TEST(EventLog, VoltaAGravarEMarcaOTrechoSemLog) {
  TempDir dir;
  const fs::path sub = dir.path() / "depois";
  playvs::EventLog log;
  log.open((sub / "x.jsonl").string());
  log.line("{\"a\":1}");
  log.line("{\"a\":2}");
  EXPECT_TRUE(log.flush(0));   // primeira falha: avisa
  log.line("{\"a\":3}");
  EXPECT_FALSE(log.flush(0));  // segunda falha: não avisa de novo
  EXPECT_EQ(log.lostLines(), 3u);
  fs::create_directories(sub);
  log.line("{\"a\":4}");
  EXPECT_FALSE(log.flush(10000000));
  log.close();
  const auto lines = readLines(sub / "x.jsonl");
  ASSERT_EQ(lines.size(), 2u);
  EXPECT_EQ(lines[0], "{\"type\":\"log_gap\",\"utc\":\"1970-01-01T00:00:10.000000Z\",\"utc_us\":10000000,\"lost_lines\":3}");
  EXPECT_EQ(lines[1], "{\"a\":4}");
}
