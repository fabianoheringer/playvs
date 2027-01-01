// Conversor de taxa (spec 0004, Design, Conversão de taxa). Sinc com janela de Kaiser, atenuação
// de 100 dB, corte em 95,2% da menor metade de taxa, sem atraso: o quadro n da saída é o instante
// n * entrada / saída da entrada. Fora do show: nada aqui roda no callback.
#include "resampler.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <numeric>

#include "flac_reader.h"
#include "flac_writer.h"
#include "mp3_reader.h"
#include "wav_reader.h"

namespace playvs::convert {

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kAttenuationDb = 100.0;
constexpr double kCutoffFraction = 0.952;  // 21 kHz para entrada a 44,1 kHz

// Bessel modificada de ordem 0 (série), para a janela de Kaiser.
double besselI0(double x) {
  double sum = 1.0, term = 1.0;
  const double q = x * x / 4.0;
  for (int k = 1; k < 200; ++k) {
    term *= q / (static_cast<double>(k) * k);
    sum += term;
    if (term < sum * 1e-17) break;
  }
  return sum;
}

std::filesystem::path fromUtf8(const std::string& s) {
  return std::filesystem::path(std::u8string(reinterpret_cast<const char8_t*>(s.data()), s.size()));
}

void putLe(std::ofstream& f, uint32_t v, int bytes) {
  for (int i = 0; i < bytes; ++i) f.put(static_cast<char>((v >> (8 * i)) & 0xFF));
}

// Cabeçalho de WAV float 32 bits, com os tamanhos já conhecidos (até 4 GiB, conferido antes).
void writeHeader(std::ofstream& f, uint32_t channels, uint64_t frames) {
  const uint64_t dataBytes = frames * channels * 4;
  f.write("RIFF", 4);
  putLe(f, static_cast<uint32_t>(std::min<uint64_t>(36 + dataBytes, 0xFFFFFFFFu)), 4);
  f.write("WAVE", 4);
  f.write("fmt ", 4);
  putLe(f, 16, 4);
  putLe(f, 3, 2);  // IEEE float
  putLe(f, channels, 2);
  putLe(f, kTargetRate, 4);
  putLe(f, kTargetRate * channels * 4, 4);
  putLe(f, channels * 4, 2);
  putLe(f, 32, 2);
  f.write("data", 4);
  putLe(f, static_cast<uint32_t>(std::min<uint64_t>(dataBytes, 0xFFFFFFFFu)), 4);
}

}  // namespace

bool isMp3Path(const std::string& utf8Path) {
  // Compara o fim do texto UTF-8 (path::string() no Windows pode lançar com nome fora da página ANSI).
  if (utf8Path.size() < 4) return false;
  std::string ext = utf8Path.substr(utf8Path.size() - 4);
  std::transform(ext.begin(), ext.end(), ext.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return ext == ".mp3";
}

Resampler::Resampler(uint32_t inRate, uint32_t outRate) : in_(inRate), out_(outRate) {
  if (inRate < kMinRate || inRate > kMaxRate) {
    error_ = "taxa de " + std::to_string(inRate) + " Hz fora da faixa de conversão (22050 a 192000 Hz)";
    return;
  }
  const uint32_t g = std::gcd(inRate, outRate);
  up_ = outRate / g;
  down_ = inRate / g;
  if (up_ > kMaxPhases) {
    error_ = "taxa de " + std::to_string(inRate) + " Hz não tem razão simples com 48000 Hz";
    return;
  }
  // Corte e faixa de transição em relação à taxa de entrada.
  const double half = 0.5 * std::min(inRate, outRate);
  const double cutoff = kCutoffFraction * half;          // ponto de -6 dB
  const double transition = 2.0 * (half - cutoff);       // largura total
  const double beta = 0.1102 * (kAttenuationDb - 8.7);
  // Fórmula de Kaiser para o comprimento, em amostras da entrada.
  const double n = (kAttenuationDb - 8.0) / (2.285 * 2.0 * kPi * transition / inRate);
  taps_ = static_cast<int>(std::ceil(n / 2.0)) * 2 + 2;  // par
  const double fc = cutoff / inRate;                     // ciclos por amostra da entrada
  const double halfLen = taps_ / 2.0;
  table_.assign(static_cast<std::size_t>(up_) * taps_, 0.0);
  const double i0beta = besselI0(beta);
  for (uint32_t p = 0; p < up_; ++p) {
    const double frac = static_cast<double>(p) / up_;  // instante da saída entre i0 e i0+1
    double sum = 0.0;
    for (int k = 0; k < taps_; ++k) {
      // x[i0 - taps/2 + 1 + k] está a tau = frac - (k - taps/2 + 1) amostras do instante da saída.
      const double tau = frac - (k - taps_ / 2 + 1);
      const double x = 2.0 * fc * tau;
      const double sinc = std::abs(x) < 1e-12 ? 1.0 : std::sin(kPi * x) / (kPi * x);
      const double r = tau / halfLen;
      const double w = std::abs(r) >= 1.0 ? 0.0 : besselI0(beta * std::sqrt(1.0 - r * r)) / i0beta;
      const double h = 2.0 * fc * sinc * w;
      table_[static_cast<std::size_t>(p) * taps_ + k] = h;
      sum += h;
    }
    // Ganho exato 1 em DC em todas as fases.
    for (int k = 0; k < taps_; ++k) table_[static_cast<std::size_t>(p) * taps_ + k] /= sum;
  }
}

int64_t Resampler::outputFrames(int64_t inFrames) const {
  return static_cast<int64_t>(std::llround(static_cast<double>(inFrames) * out_ / in_));
}

std::vector<float> Resampler::process(const std::vector<float>& in) const {
  const int64_t n = static_cast<int64_t>(in.size());
  std::vector<float> out(static_cast<std::size_t>(outputFrames(n)));
  for (int64_t o = 0; o < static_cast<int64_t>(out.size()); ++o) {
    const int64_t num = o * down_;
    const int64_t i0 = num / up_;
    const double* h = phase(static_cast<uint32_t>(num % up_));
    const int64_t first = i0 - taps_ / 2 + 1;
    double acc = 0.0;
    for (int k = 0; k < taps_; ++k) {
      const int64_t j = first + k;
      if (j >= 0 && j < n) acc += h[k] * in[static_cast<std::size_t>(j)];
    }
    out[static_cast<std::size_t>(o)] = static_cast<float>(acc);
  }
  return out;
}

pv_result convertFile(const std::string& srcUtf8, const std::string& dstUtf8, std::string* error,
                      const std::atomic<bool>* cancel) {
  auto fail = [error](pv_result code, const std::string& why) {
    if (error != nullptr) *error = why;
    return code;
  };
  // Destino .flac: só encodeFlacFile (envio à nuvem, spec 0016); a origem é um WAV de 48 kHz.
  if (isFlacPath(dstUtf8)) return encodeFlacFile(srcUtf8, dstUtf8, error, cancel);
  // Origem: WAV em qualquer taxa (R18), MP3 (R33) ou FLAC baixado da nuvem (spec 0016, R3), lidos
  // aos pedaços do mesmo jeito.
  WavReader wav;
  Mp3Reader mp3;
  FlacReader flac;
  const bool isMp3 = isMp3Path(srcUtf8);
  const bool isFlac = isFlacPath(srcUtf8);
  struct {
    uint32_t sample_rate, channels;
    int64_t frames;
  } info{};
  if (isMp3) {
    if (const pv_result r = mp3.open(srcUtf8); r != PV_OK) return fail(r, mp3.error());
    info = {mp3.info().sample_rate, mp3.info().channels, mp3.info().frames};
  } else if (isFlac) {
    if (const pv_result r = flac.open(srcUtf8); r != PV_OK) return fail(r, flac.error());
    info = {flac.info().sample_rate, flac.info().channels, flac.info().frames};
  } else {
    if (const pv_result r = wav.open(srcUtf8.c_str(), true); r != PV_OK) return fail(r, wav.error());
    info = {wav.info().sample_rate, wav.info().channels, wav.info().frames};
  }
  auto readChunk = [&](float* dst, uint32_t frames, uint32_t* got) {
    return isMp3 ? mp3.read(dst, frames, got) : isFlac ? flac.read(dst, frames, got) : wav.read(dst, frames, got);
  };
  auto readError = [&]() -> const std::string& { return isMp3 ? mp3.error() : isFlac ? flac.error() : wav.error(); };
  const Resampler rs(info.sample_rate, kTargetRate);
  if (!rs.ok()) return fail(PV_ERR_FORMAT, srcUtf8 + ": " + rs.error());
  // Já em 48 kHz (só MP3 chega aqui assim): copia, sem passar pelo filtro.
  const bool same = info.sample_rate == kTargetRate;

  const std::filesystem::path dst = fromUtf8(dstUtf8);
  std::filesystem::path tmp = dst;
  tmp += ".tmp";
  std::error_code ec;
  const uint32_t ch = info.channels;
  const int64_t outFrames = rs.outputFrames(info.frames);
  if (static_cast<uint64_t>(outFrames) * ch * 4 > 0xFFFFFFFFull - 36)
    return fail(PV_ERR_FORMAT, srcUtf8 + ": longo demais para um WAV de 4 GiB depois da conversão");
  if (cancel != nullptr && cancel->load()) return fail(PV_ERR_IO, "conversão cancelada");
  if (dst.has_parent_path()) std::filesystem::create_directories(dst.parent_path(), ec);
  {
    std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
    if (!f) return fail(PV_ERR_IO, dstUtf8 + ": não consegui criar o arquivo (pasta sem permissão?)");
    writeHeader(f, ch, static_cast<uint64_t>(outFrames));

    // Janela de entrada: quadros [winStart, winStart + win.size()/ch) na memória.
    const int taps = rs.taps();
    std::vector<float> win;
    int64_t winStart = 0;
    bool eof = false;
    std::vector<float> chunk(static_cast<std::size_t>(WavReader::kChunkFrames) * ch);
    auto loadUntil = [&](int64_t lastNeeded) -> pv_result {
      while (!eof && winStart + static_cast<int64_t>(win.size() / ch) <= lastNeeded) {
        uint32_t got = 0;
        const pv_result r = readChunk(chunk.data(), WavReader::kChunkFrames, &got);
        if (r != PV_OK) return r;
        win.insert(win.end(), chunk.begin(), chunk.begin() + static_cast<std::ptrdiff_t>(got) * ch);
        if (got < WavReader::kChunkFrames) eof = true;
      }
      return PV_OK;
    };

    constexpr int64_t kOutBlock = 4096;
    std::vector<float> outBuf(static_cast<std::size_t>(kOutBlock) * ch);
    std::vector<double> acc(ch);
    for (int64_t o0 = 0; o0 < outFrames; o0 += kOutBlock) {
      if (cancel != nullptr && cancel->load()) {
        f.close();
        std::filesystem::remove(tmp, ec);
        return fail(PV_ERR_IO, "conversão cancelada");
      }
      const int64_t count = std::min(kOutBlock, outFrames - o0);
      const int64_t lastI0 = ((o0 + count - 1) * rs.down()) / rs.up();
      if (const pv_result r = loadUntil(lastI0 + taps / 2); r != PV_OK) {
        f.close();
        std::filesystem::remove(tmp, ec);
        return fail(r, readError());
      }
      const int64_t winFrames = static_cast<int64_t>(win.size() / ch);
      for (int64_t i = 0; same && i < count; ++i) {
        const int64_t j = o0 + i - winStart;
        for (uint32_t c = 0; c < ch; ++c)
          outBuf[static_cast<std::size_t>(i) * ch + c] =
              j < winFrames ? win[static_cast<std::size_t>(j) * ch + c] : 0.0f;
      }
      for (int64_t i = 0; !same && i < count; ++i) {
        const int64_t num = (o0 + i) * rs.down();
        const int64_t i0 = num / rs.up();
        const double* h = rs.phase(static_cast<uint32_t>(num % rs.up()));
        const int64_t first = i0 - taps / 2 + 1;
        std::fill(acc.begin(), acc.end(), 0.0);
        for (int k = 0; k < taps; ++k) {
          const int64_t j = first + k - winStart;  // fora da janela = antes do início ou depois do fim
          if (j < 0 || j >= winFrames) continue;
          const float* x = &win[static_cast<std::size_t>(j) * ch];
          for (uint32_t c = 0; c < ch; ++c) acc[c] += h[k] * x[c];
        }
        for (uint32_t c = 0; c < ch; ++c) outBuf[static_cast<std::size_t>(i) * ch + c] = static_cast<float>(acc[c]);
      }
      // Grava em little-endian (todos os alvos do playvs são little-endian).
      f.write(reinterpret_cast<const char*>(outBuf.data()), static_cast<std::streamsize>(count * ch * 4));
      if (!f) {
        f.close();
        std::filesystem::remove(tmp, ec);
        return fail(PV_ERR_IO, dstUtf8 + ": erro ao gravar (disco cheio?)");
      }
      // Descarta o que nenhuma saída futura usa.
      const int64_t nextFirst = ((o0 + count) * rs.down()) / rs.up() - taps / 2 + 1;
      const int64_t drop = std::clamp<int64_t>(nextFirst - winStart, 0, winFrames);
      if (drop > 65536) {
        win.erase(win.begin(), win.begin() + static_cast<std::ptrdiff_t>(drop * ch));
        winStart += drop;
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
    return fail(PV_ERR_IO, dstUtf8 + ": não consegui renomear o arquivo convertido");
  }
  return PV_OK;
}

}  // namespace playvs::convert
