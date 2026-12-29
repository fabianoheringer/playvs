// Leitor de FLAC da importação (spec 0016). Fora do show: aloca e lê disco à vontade.
#include "flac_reader.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <type_traits>

#include "dr_flac.h"

namespace playvs::convert {

struct FlacReader::Impl {
  drflac* flac = nullptr;
};

namespace {

std::filesystem::path fromUtf8(const std::string& s) {
  return std::filesystem::path(std::u8string(reinterpret_cast<const char8_t*>(s.data()), s.size()));
}

drflac* openFile(const std::filesystem::path& path) {
  if constexpr (std::is_same_v<std::filesystem::path::value_type, wchar_t>) {
    return drflac_open_file_w(reinterpret_cast<const wchar_t*>(path.c_str()), nullptr);
  } else {
    return drflac_open_file(reinterpret_cast<const char*>(path.c_str()), nullptr);
  }
}

}  // namespace

bool isFlacPath(const std::string& utf8Path) {
  if (utf8Path.size() < 5) return false;
  std::string ext = utf8Path.substr(utf8Path.size() - 5);
  std::transform(ext.begin(), ext.end(), ext.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return ext == ".flac";
}

FlacReader::FlacReader() : impl_(std::make_unique<Impl>()) {}

FlacReader::~FlacReader() { close(); }

void FlacReader::close() {
  if (impl_ && impl_->flac != nullptr) drflac_close(impl_->flac);
  if (impl_) impl_->flac = nullptr;
  info_ = {};
  position_ = 0;
}

pv_result FlacReader::open(const std::string& utf8_path) {
  close();
  path_ = utf8_path;
  error_.clear();
  const std::filesystem::path path = fromUtf8(utf8_path);
  std::error_code ec;
  if (!std::filesystem::is_regular_file(path, ec)) {
    error_ = utf8_path + ": arquivo não encontrado";
    return PV_ERR_IO;
  }
  impl_->flac = openFile(path);
  if (impl_->flac == nullptr) {
    error_ = utf8_path + ": não é um FLAC que eu consiga ler (arquivo corrompido?)";
    return PV_ERR_FORMAT;
  }
  const drflac* f = impl_->flac;
  if (f->totalPCMFrameCount == 0 || f->channels < 1 || f->channels > 2) {
    const bool noAudio = f->totalPCMFrameCount == 0;
    close();
    error_ = utf8_path + (noAudio ? ": FLAC sem áudio ou sem a contagem de amostras no cabeçalho"
                                  : ": FLAC com mais de 2 canais, o playvs toca mono ou estéreo");
    return PV_ERR_FORMAT;
  }
  info_.sample_rate = f->sampleRate;
  info_.channels = f->channels;
  info_.frames = static_cast<int64_t>(f->totalPCMFrameCount);
  return PV_OK;
}

pv_result FlacReader::read(float* dst, uint32_t frames, uint32_t* frames_read) {
  uint32_t got = 0;
  if (impl_->flac != nullptr && position_ < info_.frames) {
    const uint64_t want = std::min<uint64_t>(frames, static_cast<uint64_t>(info_.frames - position_));
    got = static_cast<uint32_t>(drflac_read_pcm_frames_f32(impl_->flac, want, dst));
    position_ += got;
    for (std::size_t i = 0; i < static_cast<std::size_t>(got) * info_.channels; ++i)
      if (!std::isfinite(dst[i])) dst[i] = 0.0f;
    if (got < want) {
      std::memset(dst + static_cast<std::size_t>(got) * info_.channels, 0,
                  static_cast<std::size_t>(frames - got) * info_.channels * sizeof(float));
      if (frames_read != nullptr) *frames_read = got;
      error_ = path_ + ": o FLAC acabou antes do esperado (arquivo truncado ou corrompido)";
      return PV_ERR_IO;
    }
  }
  if (got < frames)
    std::memset(dst + static_cast<std::size_t>(got) * info_.channels, 0,
                static_cast<std::size_t>(frames - got) * info_.channels * sizeof(float));
  if (frames_read != nullptr) *frames_read = got;
  return PV_OK;
}

}  // namespace playvs::convert
