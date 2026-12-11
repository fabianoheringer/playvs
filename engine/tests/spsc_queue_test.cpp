#include <gtest/gtest.h>

#include <cstdint>
#include <thread>

#include "spsc_queue.h"

using playvs::SpscQueue;

TEST(SpscQueue, CapacidadeArredondaParaPotenciaDeDois) {
  SpscQueue<int> q(200);
  EXPECT_EQ(q.capacity(), 256u);
}

TEST(SpscQueue, CheiaDevolveFalseSemBloquear) {
  SpscQueue<int> q(4);
  for (int i = 0; i < 4; ++i) EXPECT_TRUE(q.push(i));
  EXPECT_FALSE(q.push(99));
  int v = -1;
  EXPECT_TRUE(q.pop(v));
  EXPECT_EQ(v, 0);
  EXPECT_TRUE(q.push(4));
}

TEST(SpscQueue, VaziaDevolveFalse) {
  SpscQueue<int> q(4);
  int v = 0;
  EXPECT_FALSE(q.pop(v));
}

TEST(SpscQueue, DuasLinhasMantemOrdemSemPerda) {
  constexpr uint64_t kCount = 1'000'000;
  SpscQueue<uint64_t> q(256);
  std::thread producer([&] {
    for (uint64_t i = 0; i < kCount;) {
      if (q.push(i)) ++i;
    }
  });
  uint64_t expected = 0;
  while (expected < kCount) {
    uint64_t v = 0;
    if (q.pop(v)) {
      ASSERT_EQ(v, expected);
      ++expected;
    }
  }
  producer.join();
}
