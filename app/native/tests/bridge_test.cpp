// Testes da ponte do app (spec 0004, A1, A2 e A13), com um aparelho falso no lugar da JUCE e uma
// linha comum como linha do cliente.
#include <gtest/gtest.h>

#include <atomic>
#include <chrono>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include "../../../engine/tests/test_songs.h"
#include "bridge_internal.h"
#include "device.h"
#include "playvs/bridge.h"

using namespace std::chrono_literals;
using playvs_test::StemDef;
using playvs_test::TempDir;
using playvs_test::writeSong;

namespace {

std::atomic<uint64_t> gBlocks{0};

// Aparelho falso: uma linha que chama o callback do motor no ritmo de 4x o tempo real.
class FakeDevice final : public playvs::Device {
 public:
  ~FakeDevice() override { stop(); }
  pv_result open(const playvs::DeviceRequest& req, playvs::DeviceInfo& info, std::string*) override {
    buffer_ = req.bufferFrames;
    info.name = "falso";
    info.sampleRate = 48000;
    info.bufferFrames = buffer_;
    info.maxBufferFrames = buffer_;
    info.outputChannels = 2;
    info.inputChannels = 0;
    return PV_OK;
  }
  pv_result start(playvs::DeviceCallback* cb) override {
    left_.assign(buffer_, 0.0f);
    right_.assign(buffer_, 0.0f);
    running_ = true;
    thread_ = std::thread([this, cb] {
      cb->deviceStarting(48000, buffer_);
      float* outs[2] = {left_.data(), right_.data()};
      const auto period = std::chrono::microseconds(1000000LL * buffer_ / 48000 / 4);
      auto next = std::chrono::steady_clock::now();
      while (running_.load()) {
        next += period;
        std::this_thread::sleep_until(next);
        cb->deviceAudio(nullptr, 0, outs, 2, buffer_);
        gBlocks.fetch_add(1);
      }
    });
    return PV_OK;
  }
  void stop() override {
    running_ = false;
    if (thread_.joinable()) thread_.join();
  }
  void close() override {}

 private:
  uint32_t buffer_ = 256;
  std::atomic<bool> running_{false};
  std::thread thread_;
  std::vector<float> left_, right_;
};

std::unique_ptr<playvs::Device> makeFake(int32_t) { return std::make_unique<FakeDevice>(); }

std::vector<std::string> fakeList(int32_t type, int32_t* def) {
  if (type == 99) std::this_thread::sleep_for(1300ms);  // driver travado na linha do cliente
  *def = type == PV_DEVICE_ASIO ? 0 : -1;
  if (type == PV_DEVICE_ASIO) return {"UMC \"ASIO\" Driver", "ASIO4ALL v2"};
  return {};
}

// Liga a ponte com o aparelho falso só durante o teste.
struct Bridge {
  Bridge() {
    playvs::registerDeviceFactory(&makeFake);
    EXPECT_TRUE(playvs::bridge::start(playvs::bridge::makeThreadExecutor(), &fakeList));
  }
  ~Bridge() {
    playvs::bridge::stop();
    playvs::registerDeviceFactory(nullptr);
  }
};

// Copia a resposta e libera o texto da ponte.
std::string take(char* text) {
  EXPECT_NE(text, nullptr);
  std::string out = text != nullptr ? text : "";
  pvb_free(text);
  return out;
}

bool ok(const std::string& json) { return json.rfind("{\"ok\":true", 0) == 0; }

template <typename Pred>
bool waitFor(Pred pred, std::chrono::milliseconds limit) {
  const auto end = std::chrono::steady_clock::now() + limit;
  while (std::chrono::steady_clock::now() < end) {
    if (pred()) return true;
    std::this_thread::sleep_for(5ms);
  }
  return pred();
}

StemDef tone(const std::string& id, const std::string& role, int64_t frames) {
  return StemDef{id, role, 1, frames, [](int64_t k, int) { return static_cast<int16_t>((k % 64) * 100); }};
}

std::string twoSongs(const TempDir& dir) {
  const std::string a = writeSong(dir.path(), "musica-a", {tone("click", "click", 48000), tone("baixo", "bass", 48000)});
  const std::string b = writeSong(dir.path(), "musica-b", {tone("click", "click", 48000), tone("teclas", "keys", 48000)});
  return a + "\n" + b;
}

}  // namespace

TEST(Bridge, SemIniciarRecusaComando) {
  const std::string r = take(pvb_play());
  EXPECT_NE(r.find("NOT_STARTED"), std::string::npos) << r;
  EXPECT_EQ(take(pvb_stats_json()), "{\"open\":false}");
}

TEST(Bridge, ListaAparelhosComEscapes) {
  Bridge b;
  const std::string r = take(pvb_devices_json(PV_DEVICE_ASIO));
  EXPECT_EQ(r, "{\"ok\":true,\"devices\":[\"UMC \\\"ASIO\\\" Driver\",\"ASIO4ALL v2\"],\"default\":0}");
}

// A1: abrir, montar a lista com 2 músicas, tocar, avançar e fechar, com todas as chamadas ao
// motor na linha do cliente.
TEST(Bridge, TocaAvancaEFechaNaLinhaDoCliente) {
  Bridge b;
  TempDir dir;
  gBlocks = 0;
  const std::string opened = take(pvb_open(PV_DEVICE_ASIO, "", 256, -1, ""));
  ASSERT_TRUE(ok(opened)) << opened;
  EXPECT_NE(opened.find("\"buffer_frames\":256"), std::string::npos);
  ASSERT_TRUE(ok(take(pvb_set_output_profile("umc202hd-split", 0, 1, 0.0f, 0.0f))));
  ASSERT_TRUE(ok(take(pvb_set_playlist(twoSongs(dir).c_str()))));
  ASSERT_TRUE(ok(take(pvb_set_stem_gain("baixo", -6.0f))));
  ASSERT_TRUE(ok(take(pvb_play())));

  std::string events;
  auto sawStarted = [&events](int song) {
    events += take(pvb_poll_events_json());
    return events.find("\"type\":\"SONG_STARTED\",\"clock\"") != std::string::npos &&
           (song == 0 || events.find("\"value\":" + std::to_string(song) + ",\"detail\"") != std::string::npos);
  };
  ASSERT_TRUE(waitFor([&] { return sawStarted(0); }, 5s)) << events;
  ASSERT_TRUE(ok(take(pvb_next_song())));
  ASSERT_TRUE(waitFor([&] { return sawStarted(1); }, 5s)) << events;

  const std::string stats = take(pvb_stats_json());
  EXPECT_EQ(stats.rfind("{\"open\":true,\"device\":", 0), 0u) << stats;
  EXPECT_NE(stats.find("\"song_index\":1"), std::string::npos) << stats;
  // R34: medidores da música que toca, um [pico, rms] por stem e por bus.
  ASSERT_TRUE(waitFor([] { return take(pvb_levels_json()).rfind("{\"song\":1,\"stems\":[[", 0) == 0; }, 3s))
      << take(pvb_levels_json());
  EXPECT_NE(take(pvb_levels_json()).find("],\"bus\":[["), std::string::npos);
  EXPECT_GT(gBlocks.load(), 0u);

  ASSERT_TRUE(ok(take(pvb_stop())));
  ASSERT_TRUE(ok(take(pvb_close())));
  EXPECT_EQ(take(pvb_stats_json()), "{\"open\":false}");
  EXPECT_EQ(take(pvb_levels_json()), "{\"song\":-1,\"stems\":[],\"bus\":[]}");
  EXPECT_EQ(playvs::bridge::callsOffClientThread(), 0u);
}

// Spec 0018: as camadas de pad passam pela ponte, na linha do cliente, e recusam camada ou arquivo ruim.
TEST(Bridge, CamadasDePadPelaPonte) {
  Bridge b;
  TempDir dir;
  const std::string opened = take(pvb_open(PV_DEVICE_ASIO, "", 256, -1, ""));
  ASSERT_TRUE(ok(opened)) << opened;
  ASSERT_TRUE(ok(take(pvb_set_playlist(twoSongs(dir).c_str()))));
  const auto wav = dir.path() / "pad.wav";
  playvs_test::writeWav16(wav, 1, 48000, [](int64_t, int) { return static_cast<int16_t>(4000); });
  const std::string path = wav.string();
  ASSERT_TRUE(ok(take(pvb_pad_load(0, path.c_str(), 0)))) << path;
  ASSERT_TRUE(ok(take(pvb_pad_set(0, 1, 200))));
  ASSERT_TRUE(ok(take(pvb_pad_set_gain(0, -6.0f))));
  EXPECT_FALSE(ok(take(pvb_pad_set(1, 1, 0))));         // camada sem loop
  EXPECT_FALSE(ok(take(pvb_pad_load(9, path.c_str(), 0))));  // quinta camada em diante
  EXPECT_FALSE(ok(take(pvb_pad_load(1, (path + ".nao").c_str(), 0))));
  ASSERT_TRUE(ok(take(pvb_close())));
  EXPECT_EQ(playvs::bridge::callsOffClientThread(), 0u);
}

// A2: o estado vem do cache, com os campos de pv_stats, e os eventos na ordem.
TEST(Bridge, EstadoEEventosEmJson) {
  Bridge b;
  ASSERT_TRUE(ok(take(pvb_open(PV_DEVICE_ASIO, "", 128, -1, ""))));
  ASSERT_TRUE(waitFor([] { return take(pvb_stats_json()).find("\"callbacks\":0,") == std::string::npos; }, 3s));
  const std::string s = take(pvb_stats_json());
  for (const char* key : {"sample_rate", "buffer_frames", "transport", "song_index", "song_position_sample",
                          "late_callbacks", "missed_callbacks", "disk_underruns", "loopback_glitches",
                          "cpu_p99_10s", "private_bytes", "driver_xruns"})
    EXPECT_NE(s.find(std::string("\"") + key + "\":"), std::string::npos) << key;
  EXPECT_EQ(s.back(), '}');
  ASSERT_TRUE(ok(take(pvb_close())));
  const std::string ev = take(pvb_poll_events_json());
  EXPECT_EQ(ev.front(), '[');
  EXPECT_EQ(ev.back(), ']');
  const auto opened = ev.find("DEVICE_OPENED");
  EXPECT_NE(opened, std::string::npos) << ev;
  EXPECT_EQ(take(pvb_poll_events_json()), "[]");  // já lidos
}

// A15 (R20): a lista começa na posição pedida, e posição fora da música volta com o motivo.
TEST(Bridge, ListaComecaNaPosicaoPedida) {
  Bridge b;
  TempDir dir;
  ASSERT_TRUE(ok(take(pvb_open(PV_DEVICE_ASIO, "", 256, -1, ""))));
  const std::string songs = twoSongs(dir);
  ASSERT_TRUE(ok(take(pvb_set_playlist_at(songs.c_str(), 24000))));
  ASSERT_TRUE(waitFor([] { return take(pvb_stats_json()).find("\"song_position_sample\":24000,") != std::string::npos; }, 3s))
      << take(pvb_stats_json());
  const std::string bad = take(pvb_set_playlist_at(songs.c_str(), -5));
  EXPECT_FALSE(ok(bad));
  EXPECT_NE(bad.find("PV_ERR_INVALID_ARG"), std::string::npos) << bad;
  ASSERT_TRUE(ok(take(pvb_close())));
  EXPECT_EQ(playvs::bridge::callsOffClientThread(), 0u);
}

TEST(Bridge, ErrosVoltamComMotivo) {
  Bridge b;
  EXPECT_NE(take(pvb_set_playlist("x")).find("aparelho fechado"), std::string::npos);
  ASSERT_TRUE(ok(take(pvb_open(PV_DEVICE_ASIO, "", 256, -1, ""))));
  const std::string r = take(pvb_set_playlist("/nao/existe/poc-manifest.json"));
  EXPECT_FALSE(ok(r));
  EXPECT_NE(r.find("PV_ERR_IO"), std::string::npos) << r;
  EXPECT_NE(r.find("poc-manifest.json"), std::string::npos) << r;
}

TEST(Bridge, SemFabricaDeAparelhoNaoAbre) {
  Bridge b;
  playvs::registerDeviceFactory(nullptr);
  const std::string r = take(pvb_open(PV_DEVICE_ASIO, "", 256, -1, ""));
  EXPECT_FALSE(ok(r)) << r;
  EXPECT_EQ(take(pvb_stats_json()), "{\"open\":false}");
}

TEST(Bridge, InformacoesDaMusicaEPasta) {
  TempDir dir;
  const std::string manifest = writeSong(dir.path(), "m", {tone("click", "click", 4800), tone("guia", "guide", 9600)});
  const std::string info = take(pvb_song_info(manifest.c_str()));
  ASSERT_TRUE(ok(info)) << info;
  EXPECT_NE(info.find("\"frames\":9600,\"stems\""), std::string::npos) << info;
  EXPECT_NE(info.find("\"id\":\"guia\""), std::string::npos) << info;

  StemDef cd = tone("cd", "keys", 4410);
  cd.rate = 44100;
  writeSong(dir.path(), "m", {cd});
  const std::string folder = (dir.path() / "m").string();
  const std::string scan = take(pvb_scan_folder(folder.c_str()));
  ASSERT_TRUE(ok(scan)) << scan;
  EXPECT_NE(scan.find("{\"file\":\"cd.wav\",\"ok\":false,\"convertible\":true"), std::string::npos) << scan;
  EXPECT_NE(scan.find("{\"file\":\"click.wav\",\"ok\":true,\"convertible\":false,\"channels\":1,\"sampleRate\":48000,\"frames\":4800"),
            std::string::npos)
      << scan;
  EXPECT_FALSE(ok(take(pvb_scan_folder("/nao/existe"))));
}

// A13: o gerador roda numa linha própria, informa o progresso e a música abre no motor.
TEST(Bridge, GeraMusicaDeTeste) {
  TempDir dir;
  const std::string out = (dir.path() / "stems").string();
  const std::string started = take(pvb_gen_stems_start(out.c_str(), 1, 2.0 / 60.0));
  ASSERT_TRUE(ok(started)) << started;
  std::string status;
  ASSERT_TRUE(waitFor(
      [&status] {
        status = take(pvb_gen_stems_status());
        return status.find("\"running\":false") != std::string::npos;
      },
      60s));
  EXPECT_NE(status.find("\"done\":true"), std::string::npos) << status;
  EXPECT_NE(status.find("\"stems\":24"), std::string::npos) << status;
  const std::string manifest = (dir.path() / "stems" / "musica-1" / "poc-manifest.json").string();
  const std::string info = take(pvb_song_info(manifest.c_str()));
  EXPECT_TRUE(ok(info)) << info;
  EXPECT_NE(info.find("\"frames\":96000"), std::string::npos) << info;
  EXPECT_FALSE(ok(take(pvb_gen_stems_start(out.c_str(), 0, 1.0))));
}

bool validUtf8(const std::string& s) {
  for (std::size_t i = 0; i < s.size();) {
    const auto c = static_cast<unsigned char>(s[i]);
    const std::size_t n = c < 0x80 ? 1 : (c >> 5) == 6 ? 2 : (c >> 4) == 14 ? 3 : (c >> 3) == 30 ? 4 : 0;
    if (n == 0 || i + n > s.size()) return false;
    for (std::size_t k = 1; k < n; ++k)
      if ((static_cast<unsigned char>(s[i + k]) & 0xC0) != 0x80) return false;
    i += n;
  }
  return true;
}

// Revisão do PR #17: o motor corta detail em 127 bytes; a ponte não pode cortar no meio de um
// caractere (o Dart recusaria o texto e perderia os eventos).
TEST(Bridge, MotivoComAcentoCortadoSemQuebrarUtf8) {
  Bridge b;
  ASSERT_TRUE(ok(take(pvb_open(PV_DEVICE_ASIO, "", 256, -1, ""))));
  std::string path = "/nao/existe/";
  for (int i = 0; i < 60; ++i) path += "ção";
  path += "/m.json";
  for (int shift = 0; shift < 3; ++shift) {
    const std::string r = take(pvb_set_playlist((std::string(shift, 'x') + path).c_str()));
    EXPECT_FALSE(ok(r));
    EXPECT_TRUE(validUtf8(r)) << r;
  }
  EXPECT_TRUE(validUtf8(take(pvb_poll_events_json())));
}

// Revisão do PR #17: driver travado na linha do cliente não prende quem chama, e o estado
// avisa que está velho.
TEST(Bridge, LinhaTravadaDevolvePrazoEsgotado) {
  Bridge b;
  playvs::bridge::setCallTimeoutForTests(100);
  const std::string r = take(pvb_devices_json(99));
  EXPECT_NE(r.find("TIMEOUT"), std::string::npos) << r;
  EXPECT_TRUE(waitFor([] { return take(pvb_stats_json()).find("\"stale\":true") != std::string::npos; }, 3s));
  playvs::bridge::setCallTimeoutForTests(10000);
  EXPECT_TRUE(waitFor([] { return take(pvb_stats_json()).find("stale") == std::string::npos; }, 3s));
  EXPECT_TRUE(ok(take(pvb_devices_json(PV_DEVICE_ASIO))));
}
