// Fila sem travas de um produtor e um consumidor (spec 0002, Design).
// Toda a memória é reservada no construtor; push e pop nunca alocam nem bloqueiam.
#pragma once
#include <atomic>
#include <cstddef>
#include <memory>
#include <optional>
#include <type_traits>

namespace playvs {

// Valor fixo: hardware_destructive_interference_size muda entre compiladores e quebra o ABI.
// 64 serve para x86-64; os chips Apple usam 128, e o valor maior não faz mal.
inline constexpr std::size_t kCacheLine = 128;

// O preenchimento entre head_ e tail_ é proposital (evita falso compartilhamento de linha de cache);
// o MSVC avisa disso com C4324, que com /WX vira erro.
#if defined(_MSC_VER)
#pragma warning(push)
#pragma warning(disable : 4324)
#endif

template <typename T>
class SpscQueue {
  static_assert(std::is_trivially_copyable_v<T>, "a fila só guarda tipos copiáveis sem custo");

 public:
  // capacity é arredondada para a próxima potência de 2.
  explicit SpscQueue(std::size_t capacity)
      : capacity_(roundUpPow2(capacity < 2 ? 2 : capacity)),
        mask_(capacity_ - 1),
        slots_(std::make_unique<T[]>(capacity_)) {}

  SpscQueue(const SpscQueue&) = delete;
  SpscQueue& operator=(const SpscQueue&) = delete;

  // Só o produtor chama. Devolve false se a fila estiver cheia.
  bool push(const T& value) noexcept {
    const std::size_t tail = tail_.load(std::memory_order_relaxed);
    const std::size_t head = head_.load(std::memory_order_acquire);
    if (tail - head == capacity_) return false;
    slots_[tail & mask_] = value;
    tail_.store(tail + 1, std::memory_order_release);
    return true;
  }

  // Só o consumidor chama. Devolve false se a fila estiver vazia.
  bool pop(T& out) noexcept {
    const std::size_t head = head_.load(std::memory_order_relaxed);
    const std::size_t tail = tail_.load(std::memory_order_acquire);
    if (head == tail) return false;
    out = slots_[head & mask_];
    head_.store(head + 1, std::memory_order_release);
    return true;
  }

  std::size_t capacity() const noexcept { return capacity_; }

  // Aproximado se chamado fora das duas linhas; serve para estatística.
  std::size_t sizeApprox() const noexcept {
    return tail_.load(std::memory_order_acquire) - head_.load(std::memory_order_acquire);
  }

 private:
  static std::size_t roundUpPow2(std::size_t v) noexcept {
    std::size_t p = 1;
    while (p < v) p <<= 1;
    return p;
  }

  const std::size_t capacity_;
  const std::size_t mask_;
  std::unique_ptr<T[]> slots_;
  alignas(kCacheLine) std::atomic<std::size_t> head_{0};
  alignas(kCacheLine) std::atomic<std::size_t> tail_{0};
};

#if defined(_MSC_VER)
#pragma warning(pop)
#endif

}  // namespace playvs
