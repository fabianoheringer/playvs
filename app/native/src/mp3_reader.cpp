// Leitor de MP3 da importação (spec 0004, R33). Fora do show: aloca e lê disco à vontade.
#include "mp3_reader.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <type_traits>

#include "dr_mp3.h"

namespace playvs::convert {

struct Mp3Reader::Impl {
  drmp3 mp3{};
  bool open = false;
};

namespace {

std::filesystem::path fromUtf8(const std::string& s) {
  return std::filesystem::path(std::u8string(reinterpret_cast<const char8_t*>(s.data()), s.size()));
}

bool initFile(drmp3* mp3, const std::filesystem::path& path) {
  // No Windows o caminho nativo é wchar_t (nomes com acento); nos outros, UTF-8.
  if constexpr (std::is_same_v<std::filesystem::path::value_type, wchar_t>) {
    return drmp3_init_file_w(mp3, reinterpret_cast<const wchar_t*>(path.c_str()), nullptr) == DRMP3_TRUE;
  } else {
    return drmp3_init_file(mp3, reinterpret_cast<const char*>(path.c_str()), nullptr) == DRMP3_TRUE;
  }
}

}  // namespace

Mp3Reader::Mp3Reader() : impl_(std::make_unique<Impl>()) {}

Mp3Reader::~Mp3Reader() { close(); }

void Mp3Reader::close() {
  if (impl_ && impl_->open) drmp3_uninit(&impl_->mp3);
  impl_->open = false;
  info_ = {};
  position_ = 0;
}

pv_result Mp3Reader::open(const std::string& utf8_path) {
  close();
  path_ = utf8_path;
  error_.clear();
  const std::filesystem::path path = fromUtf8(utf8_path);
  std::error_code ec;
  if (!std::filesystem::is_regular_file(path, ec)) {
    error_ = utf8_path + ": arquivo não encontrado";
    return PV_ERR_IO;
  }
  if (!initFile(&impl_->mp3, path)) {
    error_ = utf8_path + ": não é um MP3 que eu consiga ler (arquivo corrompido?)";
    return PV_ERR_FORMAT;
  }
  impl_->open = true;
  const drmp3_uint64 frames = drmp3_get_pcm_frame_count(&impl_->mp3);
  // A contagem volta ao começo do arquivo; confere que a leitura parte do quadro 0.
  if (!drmp3_seek_to_pcm_frame(&impl_->mp3, 0)) {
    close();
    error_ = utf8_path + ": não consegui voltar ao começo do MP3";
    return PV_ERR_IO;
  }
  if (frames == 0 || impl_->mp3.channels < 1 || impl_->mp3.channels > 2) {
    close();
    error_ = utf8_path + ": MP3 sem áudio (arquivo corrompido?)";
    return PV_ERR_FORMAT;
  }
  info_.sample_rate = impl_->mp3.sampleRate;
  info_.channels = impl_->mp3.channels;
  info_.frames = static_cast<int64_t>(frames);
  return PV_OK;
}

pv_result Mp3Reader::read(float* dst, uint32_t frames, uint32_t* frames_read) {
  uint32_t got = 0;
  if (impl_->open && position_ < info_.frames) {
    const uint64_t want = std::min<uint64_t>(frames, static_cast<uint64_t>(info_.frames - position_));
    got = static_cast<uint32_t>(drmp3_read_pcm_frames_f32(&impl_->mp3, want, dst));
    position_ += got;
    // Valores que não são números finitos viram 0, como no leitor de WAV.
    for (std::size_t i = 0; i < static_cast<std::size_t>(got) * info_.channels; ++i)
      if (!std::isfinite(dst[i])) dst[i] = 0.0f;
    if (got < want) {
      std::memset(dst + static_cast<std::size_t>(got) * info_.channels, 0,
                  static_cast<std::size_t>(frames - got) * info_.channels * sizeof(float));
      if (frames_read != nullptr) *frames_read = got;
      error_ = path_ + ": o MP3 acabou antes do esperado (arquivo truncado ou corrompido)";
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
