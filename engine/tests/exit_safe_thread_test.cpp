// Defeito de 12-13/12/2026: o app fechava por erro (0xc0000409, ucrtbase!abort) ao sair, porque a
// linha de mensagens da JUCE, guardada num std::thread global da ponte, ainda rodava quando a DLL
// foi descarregada, e o destrutor do std::thread chamou std::terminate.
#include <gtest/gtest.h>

#include <atomic>
#include <chrono>
#include <memory>
#include <thread>

#include "exit_safe_thread.h"

using namespace std::chrono_literals;

TEST(ExitSafeThread, DestruirComALinhaRodandoNaoAbortaOProcesso) {
  auto stop = std::make_shared<std::atomic<bool>>(false);
  auto finished = std::make_shared<std::atomic<bool>>(false);
  {
    playvs::ExitSafeThread t;
    t.thread = std::thread([stop, finished] {
      while (!stop->load()) std::this_thread::sleep_for(1ms);
      finished->store(true);
    });
    ASSERT_TRUE(t.thread.joinable());
    // Sai do escopo com a linha rodando: um std::thread comum chamaria std::terminate aqui.
  }
  stop->store(true);
  const auto end = std::chrono::steady_clock::now() + 2s;
  while (!finished->load() && std::chrono::steady_clock::now() < end) std::this_thread::sleep_for(1ms);
  EXPECT_TRUE(finished->load());
}

TEST(ExitSafeThread, JoinAntesDoFimContinuaEsperandoALinha) {
  std::atomic<int> runs{0};
  playvs::ExitSafeThread t;
  t.thread = std::thread([&runs] {
    std::this_thread::sleep_for(20ms);
    runs.fetch_add(1);
  });
  t.thread.join();
  EXPECT_EQ(runs.load(), 1);
  EXPECT_FALSE(t.thread.joinable());
}
