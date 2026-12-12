// Buffer circular de um stem (spec 0002, Design: Disco e Memória).
// Um escritor (a linha de disco) e um leitor (o callback). As posições são quadros da música,
// não índices do buffer, para o stem nunca sair do compasso: se o disco atrasa e o leitor passa
// do escritor (DISK_UNDERRUN), o leitor toca silêncio e segue andando, e o escritor pula para a
// posição do leitor quando volta. Toda a memória é reservada e zerada em allocate().
#pragma once
#include <algorithm>
#include <atomic>
#include <cstdint>
#include <memory>

namespace playvs {

class StemRing {
 public:
  StemRing() = default;
  StemRing(const StemRing&) = delete;
  StemRing& operator=(const StemRing&) = delete;

  // Fora do callback, antes de o buffer ser publicado.
  void allocate(uint32_t capacity) {
    capacity_ = capacity;
    data_ = std::make_unique<float[]>(capacity);  // zerado: nenhuma página nova no callback
    reset(0);
  }

  // Só quando nem o escritor nem o leitor estão usando o buffer (troca de música no lugar).
  void reset(int64_t position) {
    write_.store(position, std::memory_order_relaxed);
    read_.store(position, std::memory_order_relaxed);
  }

  uint32_t capacity() const { return capacity_; }
  std::size_t reservedBytes() const { return static_cast<std::size_t>(capacity_) * sizeof(float); }

  // --- Escritor (linha de disco) ---

  int64_t writePosition() const { return write_.load(std::memory_order_relaxed); }
  int64_t readPositionForWriter() const { return read_.load(std::memory_order_acquire); }

  // O leitor passou do escritor: o escritor recomeça na posição do leitor.
  void skipWriterTo(int64_t position) { write_.store(position, std::memory_order_release); }

  // Quadros que cabem agora.
  uint32_t writable() const {
    const int64_t w = write_.load(std::memory_order_relaxed);
    const int64_t r = read_.load(std::memory_order_acquire);
    const int64_t used = w > r ? w - r : 0;
    return static_cast<uint32_t>(capacity_ - std::min<int64_t>(used, capacity_));
  }

  // Grava n <= writable() quadros na posição do escritor.
  void write(const float* src, uint32_t n) {
    const int64_t w = write_.load(std::memory_order_relaxed);
    const auto start = static_cast<uint32_t>(w % capacity_);
    const uint32_t first = std::min(n, capacity_ - start);
    std::copy_n(src, first, data_.get() + start);
    std::copy_n(src + first, n - first, data_.get());
    write_.store(w + n, std::memory_order_release);
  }

  // --- Leitor (callback): nunca aloca nem trava ---

  int64_t readPosition() const noexcept { return read_.load(std::memory_order_relaxed); }

  // Quadros prontos a partir da posição do leitor (0 se o disco ficou para trás).
  uint32_t readable() const noexcept {
    const int64_t r = read_.load(std::memory_order_relaxed);
    const int64_t w = write_.load(std::memory_order_acquire);
    return w > r ? static_cast<uint32_t>(std::min<int64_t>(w - r, capacity_)) : 0u;
  }

  // Copia n quadros para dst e avança. O que não estava pronto sai como silêncio.
  // Devolve quantos quadros faltaram (0 = sem underrun).
  uint32_t read(float* dst, uint32_t n) noexcept {
    const uint32_t ready = std::min(n, readable());
    const int64_t r = read_.load(std::memory_order_relaxed);
    const auto start = static_cast<uint32_t>(r % capacity_);
    const uint32_t first = std::min(ready, capacity_ - start);
    std::copy_n(data_.get() + start, first, dst);
    std::copy_n(data_.get(), ready - first, dst + first);
    std::fill(dst + ready, dst + n, 0.0f);
    read_.store(r + n, std::memory_order_release);
    return n - ready;
  }

 private:
  std::unique_ptr<float[]> data_;
  uint32_t capacity_ = 0;
  std::atomic<int64_t> write_{0};
  std::atomic<int64_t> read_{0};
};

}  // namespace playvs
