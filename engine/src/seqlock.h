// Seqlock (spec 0002, Design: Medição): um escritor publica um instantâneo, e o leitor nunca
// vê campos de momentos diferentes nem trava o escritor. Os dados ficam em palavras atômicas,
// para não haver corrida de dados nem no ThreadSanitizer.
#pragma once
#include <array>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <type_traits>

namespace playvs {

template <typename T>
class Seqlock {
  static_assert(std::is_trivially_copyable_v<T>, "o seqlock só guarda tipos copiáveis sem custo");
  static constexpr std::size_t kWords = (sizeof(T) + sizeof(uint64_t) - 1) / sizeof(uint64_t);

 public:
  // Só o escritor. Nunca espera.
  void store(const T& value) noexcept {
    std::array<uint64_t, kWords> words{};
    std::memcpy(words.data(), &value, sizeof(T));
    const uint32_t s = seq_.load(std::memory_order_relaxed);
    seq_.store(s + 1, std::memory_order_relaxed);
    // Cada palavra com release: quem a vê nova também vê o número ímpar de antes.
    // (Sem atomic_thread_fence, que o ThreadSanitizer do GCC não aceita.)
    for (std::size_t i = 0; i < kWords; ++i) data_[i].store(words[i], std::memory_order_release);
    seq_.store(s + 2, std::memory_order_release);
  }

  // Qualquer leitor. Tenta de novo se o escritor estava no meio.
  T load() const noexcept {
    std::array<uint64_t, kWords> words{};
    for (;;) {
      const uint32_t s1 = seq_.load(std::memory_order_acquire);
      if (s1 & 1u) continue;
      // Leituras com acquire: a segunda leitura do número não sobe para antes delas.
      for (std::size_t i = 0; i < kWords; ++i) words[i] = data_[i].load(std::memory_order_acquire);
      if (seq_.load(std::memory_order_relaxed) == s1) break;
    }
    T out;
    std::memcpy(&out, words.data(), sizeof(T));
    return out;
  }

 private:
  std::atomic<uint32_t> seq_{0};
  std::array<std::atomic<uint64_t>, kWords> data_{};
};

}  // namespace playvs
