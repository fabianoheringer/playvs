// Gerador de stems sintéticos de teste (spec 0002). Ver stem_gen.h.
#include "playvs/stem_gen.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <fstream>
#include <numbers>
#include <sstream>
#include <system_error>

namespace playvs::stemgen {

namespace {

constexpr uint32_t kBytesPerSample = kBitsPerSample / 8;
constexpr uint32_t kHeaderBytes = 44;
constexpr int64_t kBeatFrames = 24000;            // 120 BPM
constexpr int64_t kBarFrames = 4 * kBeatFrames;   // compasso de 4 tempos = 2 s
constexpr int64_t kClickFrames = 480;             // 10 ms
constexpr int64_t kGuideFrames = 4800;            // 100 ms
constexpr double kClickAmp = 0.5;
constexpr double kGuideAmp = 0.25;                // click + guia ficam abaixo de 0,75

int bandStemCount() {
  int n = 0;
  for (const auto& s : standardStems()) n += s.clickBus ? 0 : 1;
  return n;
}

// Amplitude de cada stem da banda: a soma de todos nunca passa de -3 dBFS, com folga de 1%
// para o arredondamento em 24 bits.
double bandAmplitude() {
  return 0.99 * std::pow(10.0, kBandPeakDbfs / 20.0) / static_cast<double>(bandStemCount());
}

int32_t quantize24(double v) {
  const auto q = static_cast<int64_t>(std::llround(v * 8388608.0));
  return static_cast<int32_t>(std::clamp<int64_t>(q, -8388608, 8388607));
}

double sine(double hz, int64_t k) {
  return std::sin(2.0 * std::numbers::pi * hz * static_cast<double>(k) / kSampleRate);
}

// Um período do sinal em inteiros de 24 bits, intercalado. Todo stem é periódico:
// a banda em 1 s (frequências inteiras) e click e guia em 1 compasso.
struct Period {
  int64_t frames = 0;
  std::vector<int32_t> samples;
};

Period makePeriod(const StemSpec& stem, int stemIndex, int song) {
  Period p;
  if (stem.role == "click") {
    p.frames = kBarFrames;
    p.samples.assign(static_cast<std::size_t>(p.frames), 0);
    for (int64_t beat = 0; beat < 4; ++beat) {
      const double hz = beat == 0 ? 1500.0 : 1000.0;  // tempo 1 acentuado
      for (int64_t k = 0; k < kClickFrames; ++k) {
        const double env = 1.0 - static_cast<double>(k) / static_cast<double>(kClickFrames);
        p.samples[static_cast<std::size_t>(beat * kBeatFrames + k)] = quantize24(kClickAmp * env * sine(hz, k));
      }
    }
    return p;
  }
  if (stem.role == "guide") {
    p.frames = kBarFrames;
    p.samples.assign(static_cast<std::size_t>(p.frames), 0);
    for (int64_t k = 0; k < kGuideFrames; ++k) {
      const double env = 1.0 - static_cast<double>(k) / static_cast<double>(kGuideFrames);
      p.samples[static_cast<std::size_t>(k)] = quantize24(kGuideAmp * env * sine(660.0, k));
    }
    return p;
  }
  p.frames = kSampleRate;
  p.samples.assign(static_cast<std::size_t>(p.frames) * stem.channels, 0);
  const double amp = bandAmplitude();
  for (uint32_t c = 0; c < stem.channels; ++c) {
    // Frequência inteira, diferente por stem, canal e música.
    const double hz = 100.0 + 37.0 * stemIndex + 11.0 * (song - 1) + 5.0 * c;
    for (int64_t k = 0; k < p.frames; ++k)
      p.samples[static_cast<std::size_t>(k) * stem.channels + c] = quantize24(amp * sine(hz, k));
  }
  return p;
}

void put16(unsigned char* p, uint32_t v) {
  p[0] = static_cast<unsigned char>(v & 0xFF);
  p[1] = static_cast<unsigned char>((v >> 8) & 0xFF);
}
void put32(unsigned char* p, uint32_t v) {
  put16(p, v & 0xFFFF);
  put16(p + 2, v >> 16);
}

uint64_t dataBytes(int64_t frames, uint32_t channels) {
  return static_cast<uint64_t>(frames) * channels * kBytesPerSample;
}

uint64_t wavFileBytes(int64_t frames, uint32_t channels) {
  const uint64_t data = dataBytes(frames, channels);
  return kHeaderBytes + data + (data & 1u);
}

std::string manifestText(int song) {
  std::ostringstream m;
  m << "{\n  \"format\": 0,\n  \"title\": \"Teste " << song << "\",\n  \"sampleRate\": " << kSampleRate
    << ",\n  \"stems\": [\n";
  const auto& stems = standardStems();
  for (std::size_t i = 0; i < stems.size(); ++i) {
    m << "    { \"id\": \"" << stems[i].id << "\", \"file\": \"" << stems[i].id << ".wav\", \"role\": \""
      << stems[i].role << "\", \"gainDb\": 0 }" << (i + 1 < stems.size() ? ",\n" : "\n");
  }
  m << "  ]\n}\n";
  return m.str();
}

std::filesystem::path songDir(const Options& o, int song) {
  return o.out / ("musica-" + std::to_string(song));
}

bool writeWav(const std::filesystem::path& path, const Period& period, uint32_t channels, int64_t frames,
              std::string* error) {
  std::ofstream f(path, std::ios::binary | std::ios::trunc);
  if (!f) {
    *error = "não consegui criar " + path.string();
    return false;
  }
  const uint64_t data = dataBytes(frames, channels);
  const uint64_t pad = data & 1u;
  unsigned char h[kHeaderBytes] = {};
  std::memcpy(h, "RIFF", 4);
  put32(h + 4, static_cast<uint32_t>(36 + data + pad));
  std::memcpy(h + 8, "WAVE", 4);
  std::memcpy(h + 12, "fmt ", 4);
  put32(h + 16, 16);
  put16(h + 20, 1);  // PCM
  put16(h + 22, channels);
  put32(h + 24, kSampleRate);
  put32(h + 28, kSampleRate * channels * kBytesPerSample);
  put16(h + 32, channels * kBytesPerSample);
  put16(h + 34, kBitsPerSample);
  std::memcpy(h + 36, "data", 4);
  put32(h + 40, static_cast<uint32_t>(data));
  f.write(reinterpret_cast<const char*>(h), sizeof h);

  // O período já em bytes; o arquivo é esse bloco repetido, com o último cortado.
  std::vector<char> block(period.samples.size() * kBytesPerSample);
  for (std::size_t i = 0; i < period.samples.size(); ++i) {
    const auto u = static_cast<uint32_t>(period.samples[i]);
    block[3 * i + 0] = static_cast<char>(u & 0xFF);
    block[3 * i + 1] = static_cast<char>((u >> 8) & 0xFF);
    block[3 * i + 2] = static_cast<char>((u >> 16) & 0xFF);
  }
  const std::size_t frameBytes = static_cast<std::size_t>(channels) * kBytesPerSample;
  for (int64_t done = 0; done < frames && f;) {
    const int64_t n = std::min(period.frames, frames - done);
    f.write(block.data(), static_cast<std::streamsize>(static_cast<std::size_t>(n) * frameBytes));
    done += n;
  }
  if (pad != 0) f.put('\0');
  f.close();
  if (!f) {
    *error = "erro ao gravar " + path.string() + " (disco cheio?)";
    return false;
  }
  return true;
}

}  // namespace

const std::vector<StemSpec>& standardStems() {
  static const std::vector<StemSpec> stems = {
      // 12 mono
      {"click", "click", 1, true},
      {"guia", "guide", 1, true},
      {"bumbo", "drums", 1, false},
      {"caixa", "drums", 1, false},
      {"chimbal", "drums", 1, false},
      {"baixo", "bass", 1, false},
      {"guitarra-1", "guitar", 1, false},
      {"guitarra-2", "guitar", 1, false},
      {"voz-1", "vocals", 1, false},
      {"voz-2", "vocals", 1, false},
      {"sax", "horns", 1, false},
      {"percussao", "percussion", 1, false},
      // 12 estéreo
      {"overhead", "drums", 2, false},
      {"sala", "drums", 2, false},
      {"teclado", "keys", 2, false},
      {"piano", "keys", 2, false},
      {"synth", "synth", 2, false},
      {"pad", "pad", 2, false},
      {"cordas", "strings", 2, false},
      {"metais", "horns", 2, false},
      {"coro", "vocals", 2, false},
      {"efeitos", "fx", 2, false},
      {"loop", "loop", 2, false},
      {"ambiencia", "fx", 2, false},
  };
  return stems;
}

int64_t framesFor(double minutes) { return std::llround(minutes * 60.0 * kSampleRate); }

std::string validate(const Options& o) {
  if (o.out.empty()) return "falta a pasta de saída (--out)";
  if (o.songs < 1 || o.songs > 99) return "o número de músicas vai de 1 a 99";
  if (!(o.minutes >= 1.0 / 60.0) || o.minutes > 60.0) return "a duração vai de 1 s (0.0167 min) a 60 min";
  return {};
}

uint64_t expectedBytes(const Options& o) {
  const int64_t frames = framesFor(o.minutes);
  uint64_t perSong = 0;
  for (const auto& s : standardStems()) perSong += wavFileBytes(frames, s.channels);
  uint64_t total = 0;
  for (int song = 1; song <= o.songs; ++song) total += perSong + manifestText(song).size();
  return total;
}

bool generate(const Options& o, std::string* error, const Progress& progress) {
  std::string scratch;
  if (error == nullptr) error = &scratch;
  if (std::string why = validate(o); !why.empty()) {
    *error = why;
    return false;
  }
  const int64_t frames = framesFor(o.minutes);
  const auto& stems = standardStems();
  for (int song = 1; song <= o.songs; ++song) {
    const auto dir = songDir(o, song);
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    if (ec) {
      *error = "não consegui criar a pasta " + dir.string() + ": " + ec.message();
      return false;
    }
    int bandIndex = 0;
    for (std::size_t i = 0; i < stems.size(); ++i) {
      const auto& s = stems[i];
      const Period period = makePeriod(s, s.clickBus ? 0 : bandIndex++, song);
      if (!writeWav(dir / (s.id + ".wav"), period, s.channels, frames, error)) return false;
      if (progress) progress(song, static_cast<int>(i) + 1, static_cast<int>(stems.size()));
    }
    std::ofstream m(dir / kManifestName, std::ios::binary | std::ios::trunc);
    m << manifestText(song);
    m.close();
    if (!m) {
      *error = "erro ao gravar o manifesto em " + dir.string();
      return false;
    }
  }
  return true;
}

}  // namespace playvs::stemgen
