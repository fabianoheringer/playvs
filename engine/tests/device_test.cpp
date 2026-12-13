// Motor com um aparelho "real" (spec 0002, Design): um aparelho falso com linha de áudio
// própria exercita o callback do driver, a linha de disco e a de controle juntas. Roda também
// no ThreadSanitizer (estresse de A8) e no RealtimeSanitizer.
#include <gtest/gtest.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <fstream>
#include <functional>
#include <iterator>
#include <mutex>
#include <random>
#include <string>
#include <thread>
#include <vector>

#include "device.h"
#include "engine_internal.h"
#include "playvs/engine.h"
#include "test_songs.h"

using namespace playvs_test;
using namespace std::chrono_literals;

namespace {

std::atomic<uint32_t> gRate{48000};
std::atomic<int32_t> gOutputs{2};
std::atomic<bool> gFreeze{false};  // cabo puxado: o driver para de chamar
std::vector<float> gCapture;       // canal 2 (banda) do que o motor entregou; lido depois de fechar
// Cabo de retorno simulado: a entrada 1 recebe a saída 1 atrasada gLoopDelay amostras.
std::atomic<int32_t> gLoopDelay{-1};  // -1 = sem cabo (entrada em silêncio)
std::atomic<int32_t> gLoopDrop{0};    // amostras a perder na entrada no próximo callback
std::atomic<int32_t> gSpeed{1};       // o aparelho falso corre gSpeed vezes o tempo real
// Em que linha o aparelho foi fechado.
std::mutex gCloseMu;
std::thread::id gCloseThread;
std::atomic<int> gCloses{0};
// Nos sanitizadores a correlação do chirp fica lenta demais para o verificador acompanhar o
// aparelho acelerado; lá o teste de retorno corre em tempo real, como no palco.
#if defined(__SANITIZE_THREAD__) || defined(__SANITIZE_ADDRESS__)
constexpr int32_t kLoopbackSpeed = 1;
#elif defined(__has_feature)
#if __has_feature(thread_sanitizer) || __has_feature(address_sanitizer) || __has_feature(realtime_sanitizer)
constexpr int32_t kLoopbackSpeed = 1;
#else
constexpr int32_t kLoopbackSpeed = 4;
#endif
#else
constexpr int32_t kLoopbackSpeed = 4;
#endif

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
    numInputs_ = std::min(req.inputChannels, 1);
    info.outputLatencyFrames = 100;
    info.inputLatencyFrames = 90;
    return PV_OK;
  }

  pv_result start(playvs::DeviceCallback* cb) override {
    running_.store(true);
    left_.assign(buffer_, 0.0f);
    right_.assign(buffer_, 0.0f);
    input_.assign(buffer_, 0.0f);
    history_.assign(48000 * 60, 0.0f);
    thread_ = std::thread([this, cb] {
      cb->deviceStarting(gRate.load(), buffer_);
      float* outs[2] = {left_.data(), right_.data()};
      const float* ins[1] = {input_.data()};
      const auto period = std::chrono::microseconds(1000000LL * buffer_ / 48000 / gSpeed.load());
      auto next = std::chrono::steady_clock::now();
      int64_t pos = 0;      // amostras entregues
      int64_t dropped = 0;  // amostras que a entrada perdeu
      while (running_.load()) {
        next += period;
        std::this_thread::sleep_until(next);
        if (gFreeze.load()) continue;
        // A entrada vem antes da saída no mesmo callback, como no driver: o atraso é maior que o buffer.
        dropped += gLoopDrop.exchange(0);
        const int32_t delay = gLoopDelay.load();
        for (uint32_t k = 0; k < buffer_; ++k) {
          const int64_t src = pos + k - delay + dropped;
          input_[k] = (delay >= 0 && src >= 0 && src < pos) ? history_[static_cast<std::size_t>(src % history_.size())] : 0.0f;
        }
        cb->deviceAudio(numInputs_ > 0 ? ins : nullptr, numInputs_, outs, 2, buffer_);
        for (uint32_t k = 0; k < buffer_; ++k) history_[static_cast<std::size_t>((pos + k) % history_.size())] = left_[k];
        pos += buffer_;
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
  void close() override {
    std::lock_guard<std::mutex> lock(gCloseMu);
    gCloseThread = std::this_thread::get_id();
    gCloses.fetch_add(1);
  }
  int64_t xruns() const override { return 0; }

 private:
  uint32_t buffer_ = 256;
  std::atomic<bool> running_{false};
  std::thread thread_;
  std::vector<float> left_, right_, input_, history_;
  int32_t numInputs_ = 0;
};

std::unique_ptr<playvs::Device> makeFake(int32_t /*type*/) { return std::make_unique<FakeDevice>(); }

// Registra o aparelho falso só durante o teste.
struct FakeRegistration {
  FakeRegistration() {
    gRate = 48000;
    gOutputs = 2;
    gFreeze = false;
    gLoopDelay = -1;
    gLoopDrop = 0;
    gSpeed = 1;
    gCapture.clear();
    gCapture.reserve(48000 * 10);
    gCloses = 0;
    {
      std::lock_guard<std::mutex> lock(gCloseMu);
      gCloseThread = std::thread::id();
    }
    playvs::registerDeviceFactory(&makeFake);
  }
  ~FakeRegistration() {
    playvs::registerDeviceFactory(nullptr);
    playvs::registerDeviceThreadPoster(nullptr);
  }
};

// Linha dona do aparelho, como a linha de mensagens da JUCE no app: roda as tarefas em ordem.
class OwnerThread {
 public:
  OwnerThread() : thread_([this] { run(); }) {}
  ~OwnerThread() {
    {
      std::lock_guard<std::mutex> lock(mu_);
      stopping_ = true;
    }
    cv_.notify_one();
    thread_.join();
  }
  bool post(std::function<void()> task) {
    {
      std::lock_guard<std::mutex> lock(mu_);
      if (stopping_) return false;
      tasks_.push_back(std::move(task));
    }
    cv_.notify_one();
    return true;
  }
  std::thread::id id() const { return thread_.get_id(); }

 private:
  void run() {
    for (;;) {
      std::function<void()> task;
      {
        std::unique_lock<std::mutex> lock(mu_);
        cv_.wait(lock, [this] { return stopping_ || !tasks_.empty(); });
        if (tasks_.empty()) return;
        task = std::move(tasks_.front());
        tasks_.pop_front();
      }
      task();
    }
  }
  std::mutex mu_;
  std::condition_variable cv_;
  std::deque<std::function<void()>> tasks_;
  bool stopping_ = false;
  std::thread thread_;
};

OwnerThread* gOwner = nullptr;
bool postToOwner(std::function<void()> task) { return gOwner != nullptr && gOwner->post(std::move(task)); }
bool refusePost(std::function<void()> /*task*/) { return false; }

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

// Defeito de 12/12/2026 (ASIO4ALL): o aparelho perdido fechava numa linha solta enquanto a JUCE
// fechava e reabria o mesmo driver na linha de mensagens, e o app fechava por erro (0xc0000005).
// Com a linha dona registrada, o fechamento vai para ela.
TEST(Device, AparelhoPerdidoFechaNaLinhaDonaDoAparelho) {
  FakeRegistration reg;
  OwnerThread owner;
  gOwner = &owner;
  playvs::registerDeviceThreadPoster(&postToOwner);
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
  bool lost = false, closeTimeout = false;
  ASSERT_TRUE(waitFor(
      [&] {
        for (const auto& ev : drainEvents(e)) {
          lost |= ev.type == PV_EV_DEVICE_LOST;
          closeTimeout |= ev.type == PV_EV_ERROR;
        }
        return lost && gCloses.load() == 1;
      },
      3000ms));
  {
    std::lock_guard<std::mutex> lock(gCloseMu);
    EXPECT_EQ(gCloseThread, owner.id());
  }
  EXPECT_FALSE(closeTimeout);
  EXPECT_EQ(pv_engine_close_device(e), PV_OK);
  EXPECT_EQ(gCloses.load(), 1);  // o cliente não fecha de novo o aparelho que já foi
  pv_engine_destroy(e);
  playvs::registerDeviceThreadPoster(nullptr);
  gOwner = nullptr;
}

// Linha dona parada (o app está saindo): o fechamento volta para a linha solta e acontece igual.
TEST(Device, AparelhoPerdidoFechaMesmoSemALinhaDona) {
  FakeRegistration reg;
  playvs::registerDeviceThreadPoster(&refusePost);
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
  gFreeze = true;
  ASSERT_TRUE(waitFor([&] { return gCloses.load() == 1; }, 3000ms));
  {
    std::lock_guard<std::mutex> lock(gCloseMu);
    EXPECT_NE(gCloseThread, std::this_thread::get_id());
  }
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

// Teste de retorno com o cabo simulado (R4, R5, A16): a latência sai exata, o tom piloto passa
// sem falhas com música tocando, e uma queda provocada na entrada vira LOOPBACK_GLITCH.
TEST(Device, TesteDeRetornoMedeLatenciaEPegaQueda) {
  FakeRegistration reg;
  gLoopDelay = 700;
  gSpeed = kLoopbackSpeed;
  TempDir dir;
  const std::string m = writeSong(dir.path(), "musica-1", {markerStem(1, 30 * 48000)});
  pv_config cfg = asioConfig();
  cfg.loopback_input = 0;
  const std::string logPath = (dir.path() / "retorno.jsonl").string();
  cfg.log_path = logPath.c_str();  // o log também passa pela linha de controle com o aparelho real
  pv_engine* e = nullptr;
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  ASSERT_EQ(pv_engine_open_device(e), PV_OK);
  const char* paths[1] = {m.c_str()};
  ASSERT_EQ(pv_engine_set_playlist(e, paths, 1, 1), PV_OK);
  ASSERT_EQ(pv_engine_play(e, PV_NOW), PV_OK);

  const bool measured = waitFor([&] { return stats(e).roundtrip_frames_measured >= 0; }, 20000ms);
  std::string got;
  for (int32_t v : playvs::diagnostics::roundtripMeasures(e)) got += std::to_string(v) + " ";
  ASSERT_TRUE(measured) << "medidas: " << got << "atrasos do verificador: " << stats(e).loopback_verifier_overruns;
  EXPECT_EQ(stats(e).roundtrip_frames_measured, 700);
  EXPECT_EQ(stats(e).input_channels, 1);
  // 1 s de tom piloto verificado (a 4x) sem falha.
  const int64_t from = stats(e).clock_sample;
  ASSERT_TRUE(waitFor([&] { return stats(e).clock_sample > from + 2 * 48000; }, 5000ms));
  EXPECT_EQ(stats(e).loopback_glitches, 0u);

  gLoopDrop = 37;
  ASSERT_TRUE(waitFor([&] { return stats(e).loopback_glitches > 0; }, 3000ms));
  const int64_t after = stats(e).clock_sample;
  ASSERT_TRUE(waitFor([&] { return stats(e).clock_sample > after + 48000; }, 3000ms));
  const pv_stats s = stats(e);
  EXPECT_EQ(s.loopback_glitches, 1u);
  EXPECT_EQ(s.loopback_verifier_overruns, 0u);
  EXPECT_EQ(s.disk_underruns, 0u);
  ASSERT_EQ(pv_engine_close_device(e), PV_OK);
  int glitchEvents = 0;
  for (const pv_event& ev : drainEvents(e)) {
    if (ev.type == PV_EV_LOOPBACK_GLITCH) ++glitchEvents;
    EXPECT_NE(ev.type, PV_EV_ERROR) << ev.detail;
  }
  EXPECT_EQ(glitchEvents, 1);
  pv_engine_destroy(e);

  std::ifstream logFile(logPath);
  std::string all((std::istreambuf_iterator<char>(logFile)), std::istreambuf_iterator<char>());
  EXPECT_NE(all.find("{\"type\":\"open\""), std::string::npos);
  EXPECT_NE(all.find("\"event\":\"LOOPBACK_GLITCH\""), std::string::npos);
  EXPECT_NE(all.find("\"loopback_input\":0"), std::string::npos);
  const auto close = all.find("{\"type\":\"close\"");
  ASSERT_NE(close, std::string::npos);
  EXPECT_NE(all.find("\"roundtrip_frames_measured\":700", close), std::string::npos);
  EXPECT_NE(all.find("\"loopback_glitches\":1", close), std::string::npos);
}

// Sem cabo (ou sem permissão de microfone no iPad): o teste de retorno é recusado com ERROR,
// sem contar falhas falsas, e a música continua.
TEST(Device, TesteDeRetornoSemCaboDaErroSemFalhasFalsas) {
  FakeRegistration reg;
  gLoopDelay = -1;
  gSpeed = kLoopbackSpeed;
  pv_config cfg = asioConfig();
  cfg.loopback_input = 0;
  pv_engine* e = nullptr;
  ASSERT_EQ(pv_engine_create(&cfg, &e), PV_OK);
  ASSERT_EQ(pv_engine_open_device(e), PV_OK);
  bool error = false;
  ASSERT_TRUE(waitFor(
      [&] {
        for (const pv_event& ev : drainEvents(e))
          if (ev.type == PV_EV_ERROR && std::string(ev.detail).find("teste de retorno") != std::string::npos) error = true;
        return error;
      },
      10000ms));
  const int64_t from = stats(e).clock_sample;
  ASSERT_TRUE(waitFor([&] { return stats(e).clock_sample > from + 48000; }, 3000ms));
  const pv_stats s = stats(e);
  EXPECT_EQ(s.roundtrip_frames_measured, -1);
  EXPECT_EQ(s.loopback_glitches, 0u);
  ASSERT_EQ(pv_engine_close_device(e), PV_OK);
  pv_engine_destroy(e);
}
