// Codificador de FLAC (spec 0016). Fora do show: aloca à vontade. Formato: xiph.org/flac/format.html
#include "flac_writer.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <vector>

#include "wav_reader.h"

namespace playvs::convert {
namespace {

constexpr int kBps = 24;
constexpr int kBlock = 4096;
constexpr int kMaxPartOrder = 8;

std::filesystem::path fromUtf8(const std::string& s) {
  return std::filesystem::path(std::u8string(reinterpret_cast<const char8_t*>(s.data()), s.size()));
}

class BitWriter {
 public:
  // bits de 0 a 32.
  void put(uint64_t v, int bits) {
    if (bits == 0) return;
    acc_ = (acc_ << bits) | (v & ((uint64_t{1} << bits) - 1));
    n_ += bits;
    while (n_ >= 8) {
      n_ -= 8;
      buf_.push_back(static_cast<uint8_t>((acc_ >> n_) & 0xFF));
    }
  }
  void putSigned(int32_t v, int bits) { put(static_cast<uint32_t>(v), bits); }
  void unary(uint32_t q) {  // q zeros e um 1
    while (q >= 32) {
      put(0, 32);
      q -= 32;
    }
    put(1, static_cast<int>(q) + 1);
  }
  void align() {
    if (n_ > 0) put(0, 8 - n_);
  }
  std::vector<uint8_t>& bytes() { return buf_; }

 private:
  std::vector<uint8_t> buf_;
  uint64_t acc_ = 0;
  int n_ = 0;
};

uint8_t crc8(const uint8_t* p, std::size_t n) {
  uint8_t c = 0;
  for (std::size_t i = 0; i < n; ++i) {
    c ^= p[i];
    for (int b = 0; b < 8; ++b) c = static_cast<uint8_t>((c & 0x80) ? (c << 1) ^ 0x07 : (c << 1));
  }
  return c;
}

const std::array<uint16_t, 256>& crc16Table() {
  static const std::array<uint16_t, 256> t = [] {
    std::array<uint16_t, 256> a{};
    for (uint32_t i = 0; i < 256; ++i) {
      uint32_t c = i << 8;
      for (int b = 0; b < 8; ++b) c = (c & 0x8000) ? (c << 1) ^ 0x8005 : (c << 1);
      a[i] = static_cast<uint16_t>(c & 0xFFFF);
    }
    return a;
  }();
  return t;
}

uint16_t crc16(const uint8_t* p, std::size_t n) {
  const auto& t = crc16Table();
  uint16_t c = 0;
  for (std::size_t i = 0; i < n; ++i) c = static_cast<uint16_t>((c << 8) ^ t[(c >> 8) ^ p[i]]);
  return c;
}

inline uint32_t fold(int32_t r) { return (static_cast<uint32_t>(r) << 1) ^ static_cast<uint32_t>(r >> 31); }

// Resíduo da predição fixa de `order` (0 a 4) para x[order..n); cabe em int32 para até 25 bits.
void fixedResidual(const int32_t* x, int n, int order, int32_t* r) {
  for (int i = order; i < n; ++i) {
    int64_t v = 0;
    switch (order) {
      case 0: v = x[i]; break;
      case 1: v = int64_t{x[i]} - x[i - 1]; break;
      case 2: v = int64_t{x[i]} - 2 * int64_t{x[i - 1]} + x[i - 2]; break;
      case 3: v = int64_t{x[i]} - 3 * int64_t{x[i - 1]} + 3 * int64_t{x[i - 2]} - x[i - 3]; break;
      default:
        v = int64_t{x[i]} - 4 * int64_t{x[i - 1]} + 6 * int64_t{x[i - 2]} - 4 * int64_t{x[i - 3]} + x[i - 4];
        break;
    }
    r[i - order] = static_cast<int32_t>(v);
  }
}

// Custo estimado (bits) de um sinal com a melhor ordem fixa, só para escolher o modo estéreo.
double estimateBits(const int32_t* x, int n, std::vector<int32_t>& tmp) {
  double best = 1e300;
  for (int o = 0; o <= 4 && o < n; ++o) {
    fixedResidual(x, n, o, tmp.data());
    double s = 0;
    for (int i = 0; i < n - o; ++i) s += std::abs(static_cast<double>(tmp[static_cast<std::size_t>(i)]));
    const double bits = (n - o) * std::log2(1.0 + s / std::max(1, n - o)) + o * kBps;
    best = std::min(best, bits);
  }
  return best;
}

struct Part {
  int k = 0;
  uint64_t bits = 0;
};

// Melhor parâmetro de Rice (0 a 30) para u[0..c).
Part bestRice(const uint32_t* u, int c) {
  uint64_t sum = 0;
  for (int i = 0; i < c; ++i) sum += u[i];
  if (c == 0) return {0, 0};
  const uint64_t mean = sum / static_cast<uint64_t>(c);
  int k0 = 0;
  while (k0 < 30 && (uint64_t{1} << (k0 + 1)) <= mean + 1) ++k0;
  Part best{0, ~uint64_t{0}};
  for (int k = std::max(0, k0 - 1); k <= std::min(30, k0 + 1); ++k) {
    uint64_t q = 0;
    for (int i = 0; i < c; ++i) q += u[i] >> k;
    const uint64_t bits = static_cast<uint64_t>(c) * static_cast<uint64_t>(k + 1) + q;
    if (bits < best.bits) best = {k, bits};
  }
  return best;
}

// Escreve um subframe de `n` amostras de `bps` bits. Devolve nada; só escreve.
void writeSubframe(BitWriter& bw, const int32_t* x, int n, int bps, std::vector<int32_t>& res,
                   std::vector<uint32_t>& folded) {
  bool constant = true;
  for (int i = 1; i < n && constant; ++i) constant = x[i] == x[0];
  if (constant) {
    bw.put(0, 8);  // 0, tipo constante (000000), sem bits desperdiçados
    bw.putSigned(x[0], bps);
    return;
  }
  // Ordem pela soma dos módulos.
  int order = 0;
  double bestEst = 1e300;
  if (n >= 16) {
    for (int o = 0; o <= 4; ++o) {
      fixedResidual(x, n, o, res.data());
      double s = 0;
      for (int i = 0; i < n - o; ++i) s += std::abs(static_cast<double>(res[static_cast<std::size_t>(i)]));
      const double est = (n - o) * std::log2(1.0 + s / (n - o)) + o * bps;
      if (est < bestEst) {
        bestEst = est;
        order = o;
      }
    }
  }
  const uint64_t verbatimBits = 8 + static_cast<uint64_t>(n) * static_cast<uint64_t>(bps);
  uint64_t fixedBits = ~uint64_t{0};
  int bestPo = 0;
  std::vector<int> bestK;
  if (n >= 16) {
    fixedResidual(x, n, order, res.data());
    const int rn = n - order;
    for (int i = 0; i < rn; ++i) folded[static_cast<std::size_t>(i)] = fold(res[static_cast<std::size_t>(i)]);
    for (int po = 0; po <= kMaxPartOrder; ++po) {
      const int per = n >> po;
      if ((n & ((1 << po) - 1)) != 0 || per <= order) break;
      uint64_t bits = 8 + static_cast<uint64_t>(order) * static_cast<uint64_t>(bps) + 2 + 4;
      std::vector<int> ks;
      int at = 0;
      for (int p = 0; p < (1 << po); ++p) {
        const int c = p == 0 ? per - order : per;
        const Part pt = bestRice(folded.data() + at, c);
        at += c;
        bits += 5 + pt.bits;
        ks.push_back(pt.k);
      }
      if (bits < fixedBits) {
        fixedBits = bits;
        bestPo = po;
        bestK = std::move(ks);
      }
    }
  }
  if (fixedBits >= verbatimBits) {
    bw.put(1 << 1, 8);  // tipo verbatim (000001)
    for (int i = 0; i < n; ++i) bw.putSigned(x[i], bps);
    return;
  }
  bw.put((8u | static_cast<uint32_t>(order)) << 1, 8);  // 001xxx, sem bits desperdiçados
  for (int i = 0; i < order; ++i) bw.putSigned(x[i], bps);
  bw.put(1, 2);  // Rice com parâmetro de 5 bits
  bw.put(static_cast<uint32_t>(bestPo), 4);
  const int per = n >> bestPo;
  int at = 0;
  for (int p = 0; p < (1 << bestPo); ++p) {
    const int c = p == 0 ? per - order : per;
    const int k = bestK[static_cast<std::size_t>(p)];
    bw.put(static_cast<uint32_t>(k), 5);
    for (int i = 0; i < c; ++i) {
      const uint32_t u = folded[static_cast<std::size_t>(at + i)];
      bw.unary(u >> k);
      bw.put(u & ((uint32_t{1} << k) - 1), k);
    }
    at += c;
  }
}

void writeUtf8(BitWriter& bw, uint64_t v) {
  if (v < 0x80) {
    bw.put(v, 8);
    return;
  }
  int extra = v < 0x800 ? 1 : v < 0x10000 ? 2 : v < 0x200000 ? 3 : v < 0x4000000 ? 4 : 5;
  const uint32_t lead = (0xFF00u >> (extra + 1)) & 0xFF;
  bw.put(lead | static_cast<uint32_t>(v >> (6 * extra)), 8);
  for (int i = extra - 1; i >= 0; --i) bw.put(0x80 | ((v >> (6 * i)) & 0x3F), 8);
}

struct Scratch {
  std::vector<int32_t> a, b, c, d, res, tmp;
  std::vector<uint32_t> folded;
  explicit Scratch(int n)
      : a(static_cast<std::size_t>(n)), b(static_cast<std::size_t>(n)), c(static_cast<std::size_t>(n)),
        d(static_cast<std::size_t>(n)), res(static_cast<std::size_t>(n)), tmp(static_cast<std::size_t>(n)),
        folded(static_cast<std::size_t>(n)) {}
};

// L e R com n amostras (R nulo em mono) -> bytes do quadro.
std::vector<uint8_t> encodeFrame(const int32_t* left, const int32_t* right, int n, uint64_t frameNumber, Scratch& s) {
  const int channels = right == nullptr ? 1 : 2;
  const int32_t* c0 = left;
  const int32_t* c1 = right;
  int bps0 = kBps, bps1 = kBps;
  int assign = channels == 1 ? 0 : 1;
  if (channels == 2) {
    for (int i = 0; i < n; ++i) {
      const std::size_t j = static_cast<std::size_t>(i);
      s.c[j] = left[i] - right[i];          // lado
      s.d[j] = (left[i] + right[i]) >> 1;   // meio
    }
    const double eL = estimateBits(left, n, s.tmp), eR = estimateBits(right, n, s.tmp);
    const double eS = estimateBits(s.c.data(), n, s.tmp), eM = estimateBits(s.d.data(), n, s.tmp);
    const double indep = eL + eR, ls = eL + eS, sr = eS + eR, ms = eM + eS;
    const double best = std::min({indep, ls, sr, ms});
    if (best == indep) {
      assign = 1;
    } else if (best == ls) {
      assign = 8, c1 = s.c.data(), bps1 = kBps + 1;
    } else if (best == sr) {
      assign = 9, c0 = s.c.data(), bps0 = kBps + 1;
    } else {
      assign = 10, c0 = s.d.data(), c1 = s.c.data(), bps1 = kBps + 1;
    }
  }
  BitWriter bw;
  bw.put(0x3FFE, 14);  // sincronia
  bw.put(0, 1);        // reservado
  bw.put(0, 1);        // tamanho de bloco fixo
  const bool std4096 = n == kBlock;
  bw.put(std4096 ? 12 : (n - 1 < 256 ? 6 : 7), 4);
  bw.put(10, 4);  // 48 kHz
  bw.put(static_cast<uint32_t>(assign), 4);
  bw.put(6, 3);  // 24 bits
  bw.put(0, 1);
  writeUtf8(bw, frameNumber);
  if (!std4096) {
    if (n - 1 < 256) bw.put(static_cast<uint32_t>(n - 1), 8);
    else bw.put(static_cast<uint32_t>(n - 1), 16);
  }
  bw.align();
  bw.bytes().push_back(crc8(bw.bytes().data(), bw.bytes().size()));
  writeSubframe(bw, c0, n, bps0, s.res, s.folded);
  if (c1 != nullptr) writeSubframe(bw, c1, n, bps1, s.res, s.folded);
  bw.align();
  const uint16_t crc = crc16(bw.bytes().data(), bw.bytes().size());
  bw.bytes().push_back(static_cast<uint8_t>(crc >> 8));
  bw.bytes().push_back(static_cast<uint8_t>(crc & 0xFF));
  return std::move(bw.bytes());
}

std::vector<uint8_t> streamInfo(int64_t totalFrames, uint32_t channels) {
  BitWriter bw;
  const uint32_t block = totalFrames < kBlock ? static_cast<uint32_t>(std::max<int64_t>(totalFrames, 16)) : kBlock;
  bw.put(block, 16);
  bw.put(block, 16);
  bw.put(0, 24);
  bw.put(0, 24);
  bw.put(48000, 20);
  bw.put(channels - 1, 3);
  bw.put(kBps - 1, 5);
  bw.put(static_cast<uint64_t>(totalFrames) >> 32, 4);  // total de amostras: 36 bits
  bw.put(static_cast<uint64_t>(totalFrames) & 0xFFFFFFFFu, 32);
  for (int i = 0; i < 4; ++i) bw.put(0, 32);  // MD5 desconhecido
  return std::move(bw.bytes());
}

inline int32_t quantize(float v) {
  if (!std::isfinite(v)) return 0;
  const double q = std::nearbyint(static_cast<double>(v) * 8388608.0);
  return static_cast<int32_t>(std::clamp(q, -8388608.0, 8388607.0));
}

}  // namespace

pv_result encodeFlacFile(const std::string& srcWavUtf8, const std::string& dstUtf8, std::string* error,
                         const std::atomic<bool>* cancel) {
  auto fail = [error](pv_result code, const std::string& why) {
    if (error != nullptr) *error = why;
    return code;
  };
  playvs::WavReader wav;
  if (const pv_result r = wav.open(srcWavUtf8.c_str()); r != PV_OK) return fail(r, wav.error());
  const uint32_t ch = wav.info().channels;
  const int64_t total = wav.info().frames;
  if (total <= 0) return fail(PV_ERR_FORMAT, srcWavUtf8 + ": WAV sem áudio");

  const std::filesystem::path dst = fromUtf8(dstUtf8);
  std::filesystem::path tmp = dst;
  tmp += ".tmp";
  std::error_code ec;
  if (dst.has_parent_path()) std::filesystem::create_directories(dst.parent_path(), ec);
  {
    std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
    if (!f) return fail(PV_ERR_IO, dstUtf8 + ": não consegui criar o arquivo (pasta sem permissão?)");
    f.write("fLaC", 4);
    const std::vector<uint8_t> si = streamInfo(total, ch);
    const uint8_t head[4] = {0x80, 0, 0, static_cast<uint8_t>(si.size())};  // último bloco, STREAMINFO, 34 bytes
    f.write(reinterpret_cast<const char*>(head), 4);
    f.write(reinterpret_cast<const char*>(si.data()), static_cast<std::streamsize>(si.size()));

    Scratch s(kBlock);
    std::vector<float> in(static_cast<std::size_t>(kBlock) * ch);
    std::vector<int32_t> l(kBlock), r(kBlock);
    uint64_t frameNo = 0;
    for (int64_t at = 0; at < total; at += kBlock, ++frameNo) {
      if (cancel != nullptr && cancel->load()) {
        f.close();
        std::filesystem::remove(tmp, ec);
        return fail(PV_ERR_IO, "conversão cancelada");
      }
      const int n = static_cast<int>(std::min<int64_t>(kBlock, total - at));
      uint32_t got = 0;
      const pv_result rr = wav.read(in.data(), static_cast<uint32_t>(n), &got);
      if (rr != PV_OK || got != static_cast<uint32_t>(n)) {
        f.close();
        std::filesystem::remove(tmp, ec);
        return fail(rr != PV_OK ? rr : PV_ERR_IO, rr != PV_OK ? wav.error() : srcWavUtf8 + ": o WAV acabou antes do esperado");
      }
      for (int i = 0; i < n; ++i) {
        l[static_cast<std::size_t>(i)] = quantize(in[static_cast<std::size_t>(i) * ch]);
        if (ch == 2) r[static_cast<std::size_t>(i)] = quantize(in[static_cast<std::size_t>(i) * ch + 1]);
      }
      const std::vector<uint8_t> frame = encodeFrame(l.data(), ch == 2 ? r.data() : nullptr, n, frameNo, s);
      f.write(reinterpret_cast<const char*>(frame.data()), static_cast<std::streamsize>(frame.size()));
      if (!f) {
        f.close();
        std::filesystem::remove(tmp, ec);
        return fail(PV_ERR_IO, dstUtf8 + ": erro ao gravar (disco cheio?)");
      }
    }
    f.flush();
    if (!f) {
      f.close();
      std::filesystem::remove(tmp, ec);
      return fail(PV_ERR_IO, dstUtf8 + ": erro ao gravar (disco cheio?)");
    }
  }
  std::filesystem::rename(tmp, dst, ec);
  if (ec) {
    std::filesystem::remove(tmp, ec);
    return fail(PV_ERR_IO, dstUtf8 + ": não consegui renomear o arquivo FLAC");
  }
  return PV_OK;
}

}  // namespace playvs::convert
