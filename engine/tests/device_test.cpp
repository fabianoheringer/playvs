// Motor com um aparelho "real" (spec 0002, Design): um aparelho falso com linha de áudio
// própria exercita o callback do driver, a linha de disco e a de controle juntas. Roda também
// no ThreadSanitizer (estresse de A8) e no RealtimeSanitizer.
#include <gtest/gtest.h>

#include <atomic>
#include <chrono>
#include <random>
#include <string>
#include <thread>
#include <vector>

#include "device.h"
#include "playvs/engine.h"
#include "test_songs.h"

using namespace playvs_test;
using namespace std::chrono_literals;

namespace {

std::atomic<uint32_t> gRate{48000};
std::atomic<int32_t> gOutputs{2};
std::atomic<bool> gFreeze{false};  // cabo puxado: o driver para de chamar
std::vector<float> gCapture;       // canal 2 (banda) do que o motor entregou; lido depois de fechar

class FakeDevice final : public playvs::Device {
 public:
  ~FakeDevice() override { stop(); }

  pv_result open(const playvs::DeviceRequest& req, playvs::DeviceInfo& info, std::string* /*error*/) override {
    buffer_ = req.bufferFrames;
    info.name = "falso";
    info.sampleRate = gRate.load();
    info.bufferFrames = buffer_;
    info.maxBufferFrames = buffer_;
    info.outputChannels = gOutputs.load();
    info.inputChannels = req.inputChannels;
    info.outputLatencyFrames = 100;
    info.inputLatencyFrames = 90;
    return PV_OK;
  }

  pv_result start(playvs::DeviceCallback* cb) override {
    running_.store(true);
    left_.assign(buffer_, 0.0f);
    right_.assign(buffer_, 0.0f);
    thread_ = std::thread([this, cb] {
      cb->deviceStarting(gRate.load(), buffer_);
      float* outs[2] = {left_.data(), right_.data()};
      const auto period = std::chrono::microseconds(1000000LL * buffer_ / 48000);
      auto next = std::chrono::steady_clock::now();
      while (running_.load()) {
        next += period;
        std::this_thread::sleep_until(next);
        if (gFreeze.load()) continue;
        cb->deviceAudio(nullptr, 0, outs, 2, buffer_);
        if (gCapture.size() + buffer_ <= gCapture.capacity())
          gCapture.insert(gCapture.end(), right_.begin(), right_.end());
      }
    });
    return PV_OK;
  }

  void stop() override {
    running_.store(false);
    if (thread_.joinable()) thread_.join();
  }
  void close() override {}
  int64_t xruns() const override { return 0; }

 private:
  uint32_t buffer_ = 256;
  std::atomic<bool> running_{false};
  std::thread thread_;
  std::vector<float> left_, right_;
};

std::unique_ptr<playvs::Device> makeFake(int32_t /*type*/) { return std::make_unique<FakeDevice>(); }

// Registra o aparelho falso só durante o teste.
struct FakeRegistration {
  FakeRegistration() {
    gRate = 48000;
    gOutputs = 2;
    gFreeze = false;
    gCapture.clear();
    gCapture.reserve(48000 * 10);
    playvs::registerDeviceFactory(&makeFake);
  }
  ~FakeRegistration() { playvs::registerDeviceFactory(nullptr); }
};

pv_config asioConfig() {
  pv_config c = nullConfig(256);
  c.device_type = PV_DEVICE_ASIO;
  return c;
}

template <typename Pred>
bool waitFor(Pred pred, std::chrono::milliseconds limit) {
  const auto end = std::chrono::steady_clock::now() + limit;
  while (std::chrono::steady_clock::now() < end) {
    if (pred()) return true;
    std::this_thread::sleep_for(5ms);
  }
  return pred();
}

}  // namespace

TEST(Device, SemCamadaDeDispositivoRecusaAparelhoReal) {
  playvs::registerDeviceFactory(nullptr);
  pv_config cfg = asioConfig();
  pv_engine* e = nullptr;
  EXPECT_EQ(pv_engine_create(&cfg, &e), PV_ERR_DEVICE);
}

TEST(Device, TocaPeloCallbackDoDriverComDiscoEControle) {
  FakeRegistration reg;
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {markerStem(1, 3 * 48000)});
  pv_config cfg = asioConfig();
  pv_engine* e = nullptr;
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  ASSERT_EQ(pv_engine_open_device(e), PV_OK);
  const char* paths[1] = {m.c_str()};
  ASSERT_EQ(pv_engine_set_playlist(e, paths, 1, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(e, PV_NOW), PV_OK);
  ASSERT_TRUE(waitFor([&] { return stats(e).song_position_sample > 48000; }, 3000ms));

  const pv_stats s = stats(e);
  EXPECT_EQ(s.transport, PV_TRANSPORT_PLAYING);
  EXPECT_EQ(s.sample_rate, 48000u);
  EXPECT_EQ(s.buffer_frames, 256u);
  EXPECT_EQ(s.output_channels, 2);
  EXPECT_EQ(s.output_latency_frames, 100);
  EXPECT_EQ(s.disk_underruns, 0u);
  EXPECT_GT(s.callbacks, 100u);
  EXPECT_GT(s.cpu_peak_total, 0.0f);

  ASSERT_TRUE(waitFor(
      [&] {
        bool opened = false, started = false;
        for (const auto& ev : drainEvents(e)) {
          opened |= ev.type == PV_EV_DEVICE_OPENED;
          started |= ev.type == PV_EV_SONG_STARTED;
        }
        return opened && started;
      },
      1000ms));

  ASSERT_EQ(pv_engine_close_device(e), PV_OK);
  // Depois de fechar, a linha do áudio parou: a captura pode ser lida. O som que saiu pelo
  // driver é a música, amostra por amostra, lida do disco pela linha de disco.
  std::size_t first = 0;
  while (first < gCapture.size() && gCapture[first] == 0.0f) ++first;
  ASSERT_LT(first + 48000, gCapture.size());
  for (int64_t k = 0; k < 48000; ++k)
    ASSERT_EQ(gCapture[first + static_cast<std::size_t>(k)], markerFloat(1, k)) << "amostra " << k;
  pv_engine_destroy(e);
}

TEST(Device, A9_CaboPuxadoGeraDeviceLostEmAte1sEGuardaAPosicao) {
  FakeRegistration reg;
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {markerStem(1, 20 * 48000)});
  pv_config cfg = asioConfig();
  pv_engine* e = nullptr;
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  ASSERT_EQ(pv_engine_open_device(e), PV_OK);
  const char* paths[1] = {m.c_str()};
  ASSERT_EQ(pv_engine_set_playlist(e, paths, 1, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(e, PV_NOW), PV_OK);
  ASSERT_TRUE(waitFor([&] { return stats(e).song_position_sample > 12000; }, 2000ms));
  drainEvents(e);

  gFreeze = true;
  const auto pulled = std::chrono::steady_clock::now();
  bool lost = false;
  ASSERT_TRUE(waitFor(
      [&] {
        for (const auto& ev : drainEvents(e)) lost |= ev.type == PV_EV_DEVICE_LOST;
        return lost;
      },
      3000ms));
  EXPECT_LT(std::chrono::steady_clock::now() - pulled, 1000ms);
  const pv_stats s = stats(e);
  EXPECT_EQ(s.transport, PV_TRANSPORT_STOPPED);
  EXPECT_GT(s.song_position_sample, 12000);
  // O programa continua respondendo.
  EXPECT_EQ(pv_engine_play(e, PV_NOW), PV_ERR_DEVICE);
  EXPECT_EQ(pv_engine_close_device(e), PV_OK);
  pv_engine_destroy(e);
}

TEST(Device, RecusaTaxaDiferenteEMenosDeDuasSaidas) {
  FakeRegistration reg;
  pv_config cfg = asioConfig();
  pv_engine* e = nullptr;
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  gRate = 44100;
  EXPECT_EQ(pv_engine_open_device(e), PV_ERR_FORMAT);
  gRate = 48000;
  gOutputs = 1;
  EXPECT_EQ(pv_engine_open_device(e), PV_ERR_DEVICE);
  bool saidChannels = false;
  for (const auto& ev : drainEvents(e))
    if (ev.type == PV_EV_ERROR && std::string(ev.detail).find("1 saídas") != std::string::npos) saidChannels = true;
  EXPECT_TRUE(saidChannels);
  pv_engine_destroy(e);
}

// Estresse (A8, ThreadSanitizer): comandos aleatórios com o aparelho tocando, e set_playlist
// repetido com a linha de disco rodando.
TEST(Device, EstresseComandosAleatoriosESetPlaylistComDiscoRodando) {
  FakeRegistration reg;
  TempDir dir;
  std::vector<std::string> songs;
  for (int s = 1; s <= 3; ++s)
    songs.push_back(writeSong(dir.path(), "musica-" + std::to_string(s),
                              {markerStem(s, 48000 / 2 + 1000 * s),
                               StemDef{"guia", "guide", 2, 48000 / 3, [](int64_t k, int c) { return int16_t(k + c); }}}));
  std::vector<const char*> paths;
  for (const auto& s : songs) paths.push_back(s.c_str());

  pv_config cfg = asioConfig();
  cfg.read_ahead_ms = 300;
  pv_engine* e = nullptr;
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  ASSERT_EQ(pv_engine_open_device(e), PV_OK);
  ASSERT_EQ(pv_engine_set_playlist(e, paths.data(), 3, 1), PV_OK);

  std::mt19937 rng(1234);
  int playlists = 1;
  const auto end = std::chrono::steady_clock::now() + 2s;
  while (std::chrono::steady_clock::now() < end) {
    const int64_t now = stats(e).clock_sample;
    const int64_t at = (rng() % 2) ? PV_NOW : now + static_cast<int64_t>(rng() % 4000);
    switch (rng() % 6) {
      case 0: pv_engine_play(e, at); break;
      case 1: pv_engine_stop(e, at); break;
      case 2: pv_engine_next_song(e, at); break;
      case 3: pv_engine_set_stem_gain(e, "guia", -static_cast<float>(rng() % 30), at); break;
      case 4: {
        pv_engine_stop(e, PV_NOW);
        if (waitFor([&] { return stats(e).transport == PV_TRANSPORT_STOPPED; }, 500ms) &&
            pv_engine_set_playlist(e, paths.data(), 3, 1) == PV_OK)
          ++playlists;
        break;
      }
      default: drainEvents(e); break;
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(rng() % 8));
  }
  EXPECT_GT(playlists, 3);
  EXPECT_GT(stats(e).callbacks, 100u);
  EXPECT_EQ(pv_engine_close_device(e), PV_OK);
  pv_engine_destroy(e);
}
