#include "manifest.h"

#include <cmath>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <memory>
#include <set>
#include <utility>

namespace playvs {

namespace {

// JSON pequeno e sem dependências: só o necessário para o poc-manifest.json.
struct Json {
  enum class Kind { Null, Bool, Number, String, Array, Object };
  Kind kind = Kind::Null;
  bool boolean = false;
  double number = 0.0;
  std::string text;
  std::vector<Json> items;          // lista, ou os valores do objeto
  std::vector<std::string> keys;    // nomes dos campos do objeto, na ordem de items

  const Json* get(std::string_view key) const {
    for (std::size_t i = 0; i < keys.size(); ++i)
      if (keys[i] == key) return &items[i];
    return nullptr;
  }
};

class Parser {
 public:
  explicit Parser(std::string_view s) : s_(s) {}

  bool parseDocument(Json& out) {
    // Ignora o BOM do UTF-8, que alguns editores do Windows gravam.
    if (s_.substr(0, 3) == "\xEF\xBB\xBF") pos_ = 3;
    if (!value(out, 0)) return false;
    skipSpace();
    if (pos_ != s_.size()) return fail("texto sobrando depois do JSON");
    return true;
  }

  const std::string& error() const { return error_; }

 private:
  static constexpr int kMaxDepth = 32;

  bool fail(const char* why) {
    if (error_.empty()) error_ = std::string(why) + " (posição " + std::to_string(pos_) + ")";
    return false;
  }

  void skipSpace() {
    while (pos_ < s_.size() && (s_[pos_] == ' ' || s_[pos_] == '\t' || s_[pos_] == '\n' || s_[pos_] == '\r')) ++pos_;
  }

  bool literal(std::string_view word) {
    if (s_.substr(pos_, word.size()) != word) return fail("valor inválido");
    pos_ += word.size();
    return true;
  }

  bool value(Json& out, int depth) {
    if (depth > kMaxDepth) return fail("JSON aninhado demais");
    skipSpace();
    if (pos_ >= s_.size()) return fail("JSON acaba no meio");
    const char c = s_[pos_];
    if (c == '{') return object(out, depth);
    if (c == '[') return array(out, depth);
    if (c == '"') {
      out.kind = Json::Kind::String;
      return string(out.text);
    }
    if (c == 't') {
      out.kind = Json::Kind::Bool;
      out.boolean = true;
      return literal("true");
    }
    if (c == 'f') {
      out.kind = Json::Kind::Bool;
      return literal("false");
    }
    if (c == 'n') return literal("null");
    if (c == '-' || (c >= '0' && c <= '9')) {
      out.kind = Json::Kind::Number;
      return number(out.number);
    }
    return fail("valor inválido");
  }

  bool object(Json& out, int depth) {
    out.kind = Json::Kind::Object;
    ++pos_;
    skipSpace();
    if (pos_ < s_.size() && s_[pos_] == '}') {
      ++pos_;
      return true;
    }
    for (;;) {
      skipSpace();
      if (pos_ >= s_.size() || s_[pos_] != '"') return fail("esperava o nome de um campo");
      std::string key;
      if (!string(key)) return false;
      skipSpace();
      if (pos_ >= s_.size() || s_[pos_] != ':') return fail("esperava ':'");
      ++pos_;
      Json v;
      if (!value(v, depth + 1)) return false;
      out.keys.push_back(std::move(key));
      out.items.push_back(std::move(v));
      skipSpace();
      if (pos_ < s_.size() && s_[pos_] == ',') {
        ++pos_;
        continue;
      }
      if (pos_ < s_.size() && s_[pos_] == '}') {
        ++pos_;
        return true;
      }
      return fail("esperava ',' ou '}'");
    }
  }

  bool array(Json& out, int depth) {
    out.kind = Json::Kind::Array;
    ++pos_;
    skipSpace();
    if (pos_ < s_.size() && s_[pos_] == ']') {
      ++pos_;
      return true;
    }
    for (;;) {
      Json v;
      if (!value(v, depth + 1)) return false;
      out.items.push_back(std::move(v));
      skipSpace();
      if (pos_ < s_.size() && s_[pos_] == ',') {
        ++pos_;
        continue;
      }
      if (pos_ < s_.size() && s_[pos_] == ']') {
        ++pos_;
        return true;
      }
      return fail("esperava ',' ou ']'");
    }
  }

  static void appendUtf8(std::string& out, uint32_t cp) {
    if (cp < 0x80) {
      out.push_back(static_cast<char>(cp));
    } else if (cp < 0x800) {
      out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
      out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp < 0x10000) {
      out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
      out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
      out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else {
      out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
      out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
      out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
      out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    }
  }

  bool hex4(uint32_t& out) {
    if (pos_ + 4 > s_.size()) return fail("\\u incompleto");
    out = 0;
    for (int i = 0; i < 4; ++i) {
      const char h = s_[pos_++];
      out <<= 4;
      if (h >= '0' && h <= '9') out |= static_cast<uint32_t>(h - '0');
      else if (h >= 'a' && h <= 'f') out |= static_cast<uint32_t>(h - 'a' + 10);
      else if (h >= 'A' && h <= 'F') out |= static_cast<uint32_t>(h - 'A' + 10);
      else return fail("\\u com dígito inválido");
    }
    return true;
  }

  bool string(std::string& out) {
    ++pos_;  // aspas de abertura
    for (;;) {
      if (pos_ >= s_.size()) return fail("texto sem aspas de fechamento");
      const char c = s_[pos_++];
      if (c == '"') return true;
      if (static_cast<unsigned char>(c) < 0x20) return fail("caractere de controle dentro de texto");
      if (c != '\\') {
        out.push_back(c);
        continue;
      }
      if (pos_ >= s_.size()) return fail("escape incompleto");
      const char e = s_[pos_++];
      switch (e) {
        case '"': out.push_back('"'); break;
        case '\\': out.push_back('\\'); break;
        case '/': out.push_back('/'); break;
        case 'b': out.push_back('\b'); break;
        case 'f': out.push_back('\f'); break;
        case 'n': out.push_back('\n'); break;
        case 'r': out.push_back('\r'); break;
        case 't': out.push_back('\t'); break;
        case 'u': {
          uint32_t cp = 0;
          if (!hex4(cp)) return false;
          if (cp >= 0xD800 && cp <= 0xDBFF) {
            uint32_t lo = 0;
            if (s_.substr(pos_, 2) != "\\u") return fail("par substituto incompleto");
            pos_ += 2;
            if (!hex4(lo)) return false;
            if (lo < 0xDC00 || lo > 0xDFFF) return fail("par substituto inválido");
            cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
          } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
            return fail("par substituto inválido");
          }
          appendUtf8(out, cp);
          break;
        }
        default: return fail("escape inválido");
      }
    }
  }

  // Sem strtod, que depende da localidade (vírgula decimal no Windows em português).
  bool number(double& out) {
    const std::size_t start = pos_;
    bool negative = false;
    if (s_[pos_] == '-') {
      negative = true;
      ++pos_;
    }
    double mantissa = 0.0;
    int digits = 0;
    while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') {
      mantissa = mantissa * 10.0 + (s_[pos_++] - '0');
      ++digits;
    }
    if (digits == 0) return fail("número inválido");
    int exponent = 0;
    if (pos_ < s_.size() && s_[pos_] == '.') {
      ++pos_;
      int frac = 0;
      while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') {
        mantissa = mantissa * 10.0 + (s_[pos_++] - '0');
        --exponent;
        ++frac;
      }
      if (frac == 0) return fail("número inválido");
    }
    if (pos_ < s_.size() && (s_[pos_] == 'e' || s_[pos_] == 'E')) {
      ++pos_;
      bool expNegative = false;
      if (pos_ < s_.size() && (s_[pos_] == '+' || s_[pos_] == '-')) expNegative = s_[pos_++] == '-';
      int e = 0, n = 0;
      while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') {
        if (e < 10000) e = e * 10 + (s_[pos_] - '0');
        ++pos_;
        ++n;
      }
      if (n == 0) return fail("número inválido");
      exponent += expNegative ? -e : e;
    }
    double v = exponent >= 0 ? mantissa * std::pow(10.0, exponent) : mantissa / std::pow(10.0, -exponent);
    if (!std::isfinite(v)) {
      pos_ = start;
      return fail("número grande demais");
    }
    out = negative ? -v : v;
    return true;
  }

  std::string_view s_;
  std::size_t pos_ = 0;
  std::string error_;
};

pv_result setError(std::string* error, pv_result code, const std::string& why) {
  if (error != nullptr) *error = why;
  return code;
}

std::filesystem::path pathFromUtf8(std::string_view utf8) {
  const auto* begin = reinterpret_cast<const char8_t*>(utf8.data());
  return std::filesystem::path(std::u8string_view(begin, utf8.size()));
}

std::string utf8FromPath(const std::filesystem::path& p) {
  const std::u8string s = p.u8string();
  return std::string(s.begin(), s.end());
}

}  // namespace

int32_t busForRole(std::string_view role) {
  return (role == "click" || role == "guide") ? PV_BUS_CLICK : PV_BUS_BAND;
}

pv_result parseManifest(std::string_view text, SongManifest& out, std::string* error) {
  out = SongManifest{};
  Json root;
  Parser parser(text);
  if (!parser.parseDocument(root)) return setError(error, PV_ERR_IO, "manifesto não é JSON válido: " + parser.error());
  if (root.kind != Json::Kind::Object) return setError(error, PV_ERR_IO, "manifesto não é um objeto JSON");

  const Json* format = root.get("format");
  if (format == nullptr || format->kind != Json::Kind::Number)
    return setError(error, PV_ERR_IO, "manifesto sem o campo format");
  if (format->number != 0.0)
    return setError(error, PV_ERR_FORMAT, "format " + std::to_string(format->number) + " (a prova de conceito lê só o 0)");

  const Json* rate = root.get("sampleRate");
  if (rate == nullptr || rate->kind != Json::Kind::Number)
    return setError(error, PV_ERR_IO, "manifesto sem o campo sampleRate");
  if (rate->number != 48000.0)
    return setError(error, PV_ERR_FORMAT, "sampleRate " + std::to_string(rate->number) + " (o motor toca só 48000)");

  if (const Json* title = root.get("title"); title != nullptr && title->kind == Json::Kind::String)
    out.title = title->text;

  // Fim marcado (spec 0004, R37): inteiro positivo de quadros a 48 kHz; sem o campo, 0.
  if (const Json* end = root.get("endSample"); end != nullptr) {
    constexpr double kMaxEnd = 9.0e15;  // cabe num int64_t e num double sem perder a unidade
    if (end->kind != Json::Kind::Number || !(end->number >= 1.0 && end->number <= kMaxEnd) ||
        end->number != std::floor(end->number))
      return setError(error, PV_ERR_FORMAT, "endSample precisa ser um número inteiro de quadros maior que 0");
    out.end_sample = static_cast<int64_t>(end->number);
  }

  const Json* stems = root.get("stems");
  if (stems == nullptr || stems->kind != Json::Kind::Array)
    return setError(error, PV_ERR_IO, "manifesto sem a lista stems");
  if (stems->items.empty()) return setError(error, PV_ERR_FORMAT, "música sem stems");
  if (stems->items.size() > kMaxStemsPerSong)
    return setError(error, PV_ERR_FORMAT,
                    std::to_string(stems->items.size()) + " stems (máximo " + std::to_string(kMaxStemsPerSong) + ")");

  std::set<std::string> ids;
  for (std::size_t i = 0; i < stems->items.size(); ++i) {
    const Json& s = stems->items[i];
    const std::string where = "stem " + std::to_string(i + 1);
    if (s.kind != Json::Kind::Object) return setError(error, PV_ERR_IO, where + " não é um objeto");
    const Json* id = s.get("id");
    const Json* file = s.get("file");
    if (id == nullptr || id->kind != Json::Kind::String || id->text.empty())
      return setError(error, PV_ERR_IO, where + " sem id");
    if (file == nullptr || file->kind != Json::Kind::String || file->text.empty())
      return setError(error, PV_ERR_IO, where + " (" + id->text + ") sem file");
    if (!ids.insert(id->text).second) return setError(error, PV_ERR_IO, "id repetido: " + id->text);
    StemManifest m;
    m.id = id->text;
    m.file = file->text;
    if (const Json* role = s.get("role"); role != nullptr && role->kind == Json::Kind::String) m.role = role->text;
    if (const Json* gain = s.get("gainDb"); gain != nullptr) {
      if (gain->kind != Json::Kind::Number) return setError(error, PV_ERR_IO, where + " (" + m.id + ") com gainDb inválido");
      m.gain_db = gain->number;
    }
    m.bus = busForRole(m.role);
    out.stems.push_back(std::move(m));
  }
  return PV_OK;
}

pv_result loadManifest(const char* utf8_path, SongManifest& out, std::string* error) {
  if (utf8_path == nullptr) return setError(error, PV_ERR_INVALID_ARG, "caminho vazio");
  const std::filesystem::path path = pathFromUtf8(utf8_path);
  std::ifstream f(path, std::ios::binary);
  if (!f) return setError(error, PV_ERR_IO, std::string(utf8_path) + ": manifesto ausente ou ilegível");
  std::string text((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
  if (f.bad()) return setError(error, PV_ERR_IO, std::string(utf8_path) + ": erro ao ler o manifesto");

  std::string why;
  const pv_result r = parseManifest(text, out, &why);
  if (r != PV_OK) return setError(error, r, std::string(utf8_path) + ": " + why);
  const std::filesystem::path dir = path.parent_path();
  for (auto& s : out.stems) s.path = utf8FromPath(dir / pathFromUtf8(s.file));
  return PV_OK;
}

}  // namespace playvs
