// Buffer circular de um stem e linha de disco de verdade (spec 0002, Design: Disco).
// O teste com duas linhas roda também no ThreadSanitizer.
#include <gtest/gtest.h>

#include <atomic>
#include <thread>
#include <vector>

#include "playlist.h"
#include "stem_ring.h"
#include "test_songs.h"

using playvs::StemRing;

TEST(StemRing, LeEscreveEDaVolta) {
  StemRing r;
  r.allocate(10);
  EXPECT_EQ(r.reservedBytes(), 10 * sizeof(float));
  EXPECT_EQ(r.writable(), 10u);
  std::vector<float> src(7), dst(7);
  for (int round = 0; round < 5; ++round) {
    for (int k = 0; k < 7; ++k) src[static_cast<size_t>(k)] = static_cast<float>(round * 7 + k);
    r.write(src.data(), 7);
    EXPECT_EQ(r.readable(), 7u);
    EXPECT_EQ(r.read(dst.data(), 7), 0u);
    EXPECT_EQ(dst, src);
  }
  EXPECT_EQ(r.readPosition(), 35);
}

TEST(StemRing, UnderrunDaSilencioEOEscritorPulaParaOLeitor) {
  StemRing r;
  r.allocate(8);
  const float a[3] = {1, 2, 3};
  r.write(a, 3);
  float out[6];
  EXPECT_EQ(r.read(out, 6), 3u);  // faltaram 3
  EXPECT_EQ(out[2], 3.0f);
  EXPECT_EQ(out[3], 0.0f);
  EXPECT_EQ(out[5], 0.0f);
  EXPECT_EQ(r.readPosition(), 6);
  EXPECT_EQ(r.readable(), 0u);
  // O escritor percebe e recomeça na posição 6, sem atrasar o stem.
  ASSERT_GT(r.readPositionForWriter(), r.writePosition());
  r.skipWriterTo(r.readPositionForWriter());
  const float b[2] = {7, 8};
  r.write(b, 2);
  EXPECT_EQ(r.read(out, 2), 0u);
  EXPECT_EQ(out[0], 7.0f);
  EXPECT_EQ(out[1], 8.0f);
}

// Uma linha de disco de verdade (DiskThread, a cada 1 ms) enche os buffers enquanto outra
// linha consome como o callback. Os dados chegam na ordem e o callback nunca espera.
TEST(StemRing, LinhaDeDiscoDeVerdadeComConsumidor) {
  using namespace playvs_test;
  TempDir dir;
  constexpr int64_t kFrames = 3 * 48000;
  const std::string m = writeSong(dir.path(), "musica-1", {markerStem(1, kFrames), StemDef{"estereo", "keys", 2, kFrames, [](int64_t k, int c) { return marker(1, k + c); }}});
  const char* paths[1] = {m.c_str()};
  std::unique_ptr<playvs::Playlist> p;
  std::string err;
  ASSERT_EQ(playvs::buildPlaylist(paths, 1, false, 4800, 1, p, &err), PV_OK) << err;
  playvs::SongSlot& slot = p->slots[0];
  slot.state.store(static_cast<int32_t>(playvs::SlotState::Active));

  playvs::DiskThread disk;
  disk.start([&] { playvs::fillPlaylist(*p, 0); }, std::chrono::milliseconds(1));

  std::atomic<int64_t> mismatches{0};
  std::thread consumer([&] {
    std::vector<float> buf(256);
    int64_t pos = 0;
    while (pos < kFrames) {
      const uint32_t n = static_cast<uint32_t>(std::min<int64_t>(256, kFrames - pos));
      bool ready = true;
      for (uint32_t s = 0; s < slot.stemCount; ++s)
        if (slot.stems[s].ring().readable() < n) ready = false;
      if (!ready) {
        std::this_thread::yield();
        continue;
      }
      for (uint32_t s = 0; s < slot.stemCount; ++s) {
        if (slot.stems[s].ring().read(buf.data(), n) != 0) ++mismatches;
        for (uint32_t k = 0; k < n; ++k) {
          const int64_t f = pos + k;
          const float want = s == 0 ? markerFloat(1, f)
                                    : static_cast<float>((static_cast<double>(markerFloat(1, f)) + markerFloat(1, f + 1)) * 0.5);
          if (buf[k] != want) ++mismatches;
        }
      }
      pos += n;
      slot.playPosition.store(pos, std::memory_order_release);
    }
  });
  consumer.join();
  disk.stop();
  EXPECT_EQ(mismatches.load(), 0);
}
