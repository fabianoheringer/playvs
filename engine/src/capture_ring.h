// Buffer de 1 s da entrada do teste de retorno (spec 0002, Design: Teste de retorno).
// O callback escreve sempre, sem esperar; o verificador lê atrasado. Se o verificador ficar
// mais de 1 s para trás, as amostras velhas foram sobrescritas: ele percebe pela posição,
// conta um atraso do verificador (não é falha de áudio) e recomeça. As amostras são atômicas
// (relaxed) para a leitura atrasada não ser corrida de dados.
#pragma once
#include <atomic>
#include <cstdint>
#include <memory>

namespace playvs {

class CaptureRing {
 public:
  // Fora do callback.
  void allocate(uint32_t capacity) {
    capacity_ = capacity;
    data_ = std::make_unique<std::atomic<float>[]>(capacity);
    for (uint32_t i = 0; i < capacity; ++i) data_[i].store(0.0f, std::memory_order_relaxed);
    end_.store(-1, std::memory_order_relaxed);
  }
  uint32_t capacity() const { return capacity_; }

  // Callback: grava n amostras que começam na posição absoluta `start`.
  void write(int64_t start, const float* src, uint32_t n) noexcept {
    for (uint32_t i = 0; i < n; ++i)
      data_[static_cast<std::size_t>((start + i) % capacity_)].store(src[i], std::memory_order_relaxed);
    end_.store(start + n, std::memory_order_release);
  }

  // Verificador: posição logo depois da última amostra gravada (-1 = nada ainda).
  int64_t end() const noexcept { return end_.load(std::memory_order_acquire); }

  // Folga para o escritor não alcançar a cópia: um callback grava no máximo isto por vez.
  static constexpr int64_t kMargin = 8192;

  // Copia [from, from + n). Devolve false se o verificador ficou para trás demais (as amostras
  // foram ou podem estar sendo sobrescritas).
  bool read(int64_t from, float* dst, uint32_t n) const noexcept {
    const int64_t end = end_.load(std::memory_order_acquire);
    if (from + n > end || from < end - static_cast<int64_t>(capacity_) + kMargin) return false;
    for (uint32_t i = 0; i < n; ++i)
      dst[i] = data_[static_cast<std::size_t>((from + i) % capacity_)].load(std::memory_order_relaxed);
    return true;
  }

 private:
  std::unique_ptr<std::atomic<float>[]> data_;
  uint32_t capacity_ = 0;
  std::atomic<int64_t> end_{-1};
};

}  // namespace playvs
