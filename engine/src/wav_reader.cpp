// Leitor de WAV do motor (spec 0002). Ver wav_reader.h.
#include "wav_reader.h"

#include <algorithm>
#include <bit>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <string_view>
#include <system_error>

namespace playvs {

static_assert(std::endian::native == std::endian::little,
              "o leitor converte assumindo processador little-endian (x86-64 e ARM)");

namespace {

constexpr uint16_t kFormatPcm = 0x0001;
constexpr uint16_t kFormatFloat = 0x0003;
constexpr uint16_t kFormatExtensible = 0xFFFE;
// Final do GUID KSDATAFORMAT_SUBTYPE_* (os dois primeiros bytes trazem o formato).
constexpr unsigned char kSubformatTail[14] = {0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80,
                                              0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71};

uint16_t le16(const unsigned char* p) { return static_cast<uint16_t>(p[0] | (p[1] << 8)); }
uint32_t le32(const unsigned char* p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24);
}

std::filesystem::path pathFromUtf8(const char* utf8) {
  const auto* begin = reinterpret_cast<const char8_t*>(utf8);
  return std::filesystem::path(std::u8string_view(begin, std::strlen(utf8)));
}

// Fatores exatos em float: a conversão é igual em qualquer compilador (R10).
constexpr float kScale16 = 1.0f / 32768.0f;
constexpr float kScale24 = 1.0f / 8388608.0f;

void convert(const unsigned char* src, float* dst, std::size_t samples, WavSampleFormat format) {
  switch (format) {
    case WavSampleFormat::Pcm16:
      for (std::size_t i = 0; i < samples; ++i) {
        const auto v = static_cast<int16_t>(le16(src + 2 * i));
        dst[i] = static_cast<float>(v) * kScale16;
      }
      break;
    case WavSampleFormat::Pcm24:
      for (std::size_t i = 0; i < samples; ++i) {
        const unsigned char* p = src + 3 * i;
        // Monta em 32 bits com o sinal no bit 31 e desloca de volta (deslocamento aritmético).
        const auto u = static_cast<uint32_t>(p[0]) << 8 | static_cast<uint32_t>(p[1]) << 16 |
                       static_cast<uint32_t>(p[2]) << 24;
        const int32_t v = static_cast<int32_t>(u) >> 8;
        dst[i] = static_cast<float>(v) * kScale24;
      }
      break;
    case WavSampleFormat::Float32:
      for (std::size_t i = 0; i < samples; ++i) {
        float v = 0.0f;
        std::memcpy(&v, src + 4 * i, sizeof v);
        dst[i] = std::isfinite(v) ? v : 0.0f;
      }
      break;
  }
}

}  // namespace

WavReader::WavReader() : scratch_(static_cast<std::size_t>(kChunkFrames) * kMaxChannels * 4) {}

pv_result WavReader::fail(pv_result code, const std::string& why) {
  error_ = path_ + ": " + why;
  file_.close();
  open_ = false;
  info_ = WavInfo{};
  return code;
}

void WavReader::close() {
  file_.close();
  open_ = false;
  info_ = WavInfo{};
  position_ = 0;
}

pv_result WavReader::open(const char* utf8_path, bool anyRate) {
  close();
  error_.clear();
  if (utf8_path == nullptr) {
    path_.clear();
    return fail(PV_ERR_INVALID_ARG, "caminho vazio");
  }
  path_ = utf8_path;
  const std::filesystem::path path = pathFromUtf8(utf8_path);

  std::error_code ec;
  const auto fileSize = std::filesystem::file_size(path, ec);
  if (ec) return fail(PV_ERR_IO, "arquivo ausente ou ilegível");

  file_.open(path, std::ios::binary);
  if (!file_) return fail(PV_ERR_IO, "não abriu para leitura");

  unsigned char header[12];
  if (!file_.read(reinterpret_cast<char*>(header), sizeof header))
    return fail(PV_ERR_IO, "arquivo curto demais para ser WAV");
  if (std::memcmp(header, "RIFF", 4) != 0 || std::memcmp(header + 8, "WAVE", 4) != 0)
    return fail(PV_ERR_IO, "não é um arquivo RIFF/WAVE");

  bool haveFmt = false, haveData = false;
  uint16_t formatTag = 0, channels = 0, blockAlign = 0, bits = 0;
  uint32_t rate = 0;
  uint64_t dataOffset = 0, dataBytes = 0;

  // Percorre os pedaços (chunks). O tamanho do RIFF no cabeçalho é ignorado: muitos
  // programas gravam errado. Pedaços de tamanho ímpar têm um byte de enchimento.
  uint64_t pos = 12;
  while (pos + 8 <= fileSize && !(haveFmt && haveData)) {
    unsigned char ch[8];
    file_.seekg(static_cast<std::streamoff>(pos));
    if (!file_.read(reinterpret_cast<char*>(ch), sizeof ch)) return fail(PV_ERR_IO, "erro ao ler o cabeçalho");
    const uint32_t size = le32(ch + 4);
    const uint64_t body = pos + 8;

    if (std::memcmp(ch, "fmt ", 4) == 0) {
      if (haveFmt) return fail(PV_ERR_IO, "dois pedaços fmt");
      if (size < 16) return fail(PV_ERR_IO, "pedaço fmt curto demais");
      if (body + size > fileSize) return fail(PV_ERR_IO, "pedaço fmt truncado");
      unsigned char fmt[40] = {};
      const uint32_t n = std::min(size, static_cast<uint32_t>(sizeof fmt));
      if (!file_.read(reinterpret_cast<char*>(fmt), n)) return fail(PV_ERR_IO, "erro ao ler o pedaço fmt");
      formatTag = le16(fmt);
      channels = le16(fmt + 2);
      rate = le32(fmt + 4);
      blockAlign = le16(fmt + 12);
      bits = le16(fmt + 14);
      if (formatTag == kFormatExtensible) {
        if (size < 40 || le16(fmt + 16) < 22) return fail(PV_ERR_IO, "pedaço fmt extensível incompleto");
        const uint16_t validBits = le16(fmt + 18);
        if (validBits != bits) return fail(PV_ERR_FORMAT, "bits válidos diferentes do tamanho da amostra");
        if (std::memcmp(fmt + 26, kSubformatTail, sizeof kSubformatTail) != 0)
          return fail(PV_ERR_FORMAT, "subformato desconhecido");
        formatTag = le16(fmt + 24);
      }
      haveFmt = true;
    } else if (std::memcmp(ch, "data", 4) == 0) {
      dataOffset = body;
      dataBytes = size;
      haveData = true;
    }
    pos = body + size + (size & 1u);
  }

  if (!haveFmt) return fail(PV_ERR_IO, "sem pedaço fmt");
  if (!haveData) return fail(PV_ERR_IO, "sem pedaço data");

  WavInfo info{};
  if (formatTag == kFormatPcm && bits == 16) info.format = WavSampleFormat::Pcm16;
  else if (formatTag == kFormatPcm && bits == 24) info.format = WavSampleFormat::Pcm24;
  else if (formatTag == kFormatFloat && bits == 32) info.format = WavSampleFormat::Float32;
  else if (formatTag == kFormatPcm || formatTag == kFormatFloat)
    return fail(PV_ERR_FORMAT, "amostras de " + std::to_string(bits) + " bits não são aceitas (16, 24 ou 32 float)");
  else
    return fail(PV_ERR_FORMAT, "formato comprimido ou desconhecido (código " + std::to_string(formatTag) + ")");

  if (channels < 1 || channels > kMaxChannels)
    return fail(PV_ERR_FORMAT, std::to_string(channels) + " canais (aceita mono ou estéreo)");
  if (blockAlign != channels * (bits / 8)) return fail(PV_ERR_IO, "tamanho do quadro incoerente no cabeçalho");
  if (anyRate && (rate < 8000 || rate > 384000))
    return fail(PV_ERR_FORMAT, "taxa de " + std::to_string(rate) + " Hz (aceita de 8000 a 384000 Hz)");
  if (!anyRate && rate != kRequiredSampleRate)
    return fail(PV_ERR_FORMAT, "taxa de " + std::to_string(rate) + " Hz (o motor toca só 48000 Hz)");
  if (dataOffset + dataBytes > fileSize)
    return fail(PV_ERR_IO, "truncado: o cabeçalho declara " + std::to_string(dataBytes) +
                               " bytes de áudio e o arquivo acaba antes");

  info.sample_rate = rate;
  info.channels = channels;
  info.bytes_per_frame = blockAlign;
  info.frames = static_cast<int64_t>(dataBytes / blockAlign);  // quadro final incompleto é ignorado
  info.data_offset = static_cast<int64_t>(dataOffset);
  info_ = info;

  file_.clear();
  file_.seekg(static_cast<std::streamoff>(dataOffset));
  if (!file_) return fail(PV_ERR_IO, "erro ao ir para o áudio");
  position_ = 0;
  open_ = true;
  return PV_OK;
}

pv_result WavReader::seek(int64_t frame) {
  if (!open_) return PV_ERR_STATE;
  if (frame < 0 || frame > info_.frames) return PV_ERR_INVALID_ARG;
  file_.clear();
  file_.seekg(static_cast<std::streamoff>(info_.data_offset + frame * info_.bytes_per_frame));
  if (!file_) {
    error_ = path_ + ": erro ao posicionar a leitura";
    return PV_ERR_IO;
  }
  position_ = frame;
  return PV_OK;
}

pv_result WavReader::read(float* dst, uint32_t frames, uint32_t* frames_read) {
  if (frames_read != nullptr) *frames_read = 0;
  if (!open_) return PV_ERR_STATE;
  if (dst == nullptr && frames > 0) return PV_ERR_INVALID_ARG;

  const uint32_t ch = info_.channels;
  const int64_t available = info_.frames - position_;
  const uint32_t want = static_cast<uint32_t>(std::min<int64_t>(frames, std::max<int64_t>(available, 0)));

  pv_result result = PV_OK;
  uint32_t done = 0;
  while (done < want) {
    const uint32_t n = std::min(want - done, kChunkFrames);
    const std::streamsize bytes = static_cast<std::streamsize>(n) * info_.bytes_per_frame;
    file_.read(reinterpret_cast<char*>(scratch_.data()), bytes);
    const std::streamsize got = file_.gcount();
    const auto gotFrames = static_cast<uint32_t>(got / info_.bytes_per_frame);
    convert(scratch_.data(), dst + static_cast<std::size_t>(done) * ch, static_cast<std::size_t>(gotFrames) * ch,
            info_.format);
    done += gotFrames;
    position_ += gotFrames;
    if (gotFrames < n) {
      // O arquivo encolheu ou o disco falhou depois de aberto.
      error_ = path_ + ": erro de leitura no quadro " + std::to_string(position_);
      result = PV_ERR_IO;
      file_.clear();
      seek(position_);
      break;
    }
  }

  std::fill(dst + static_cast<std::size_t>(done) * ch, dst + static_cast<std::size_t>(frames) * ch, 0.0f);
  if (frames_read != nullptr) *frames_read = done;
  return result;
}

}  // namespace playvs
