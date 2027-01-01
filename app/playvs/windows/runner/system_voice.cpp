#include "system_voice.h"

#include <windows.h>
#include <sapi.h>
#include <wrl/client.h>

#include <cstdio>

using Microsoft::WRL::ComPtr;

namespace {
std::string Fail(const char* what, HRESULT hr) {
  char buf[96];
  std::snprintf(buf, sizeof buf, "%s (HRESULT 0x%08lX)", what, static_cast<unsigned long>(hr));
  return buf;
}
// Escolhe a voz: a de [voice_id] se estiver instalada, senão a primeira pt-BR.
std::string PickVoice(ISpVoice* voice, const std::wstring& voice_id) {
  ComPtr<ISpObjectTokenCategory> category;
  HRESULT hr = ::CoCreateInstance(CLSID_SpObjectTokenCategory, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&category));
  if (FAILED(hr)) return Fail("categoria de vozes", hr);
  hr = category->SetId(SPCAT_VOICES, FALSE);
  if (FAILED(hr)) return Fail("categoria de vozes", hr);
  ComPtr<IEnumSpObjectTokens> tokens;
  hr = category->EnumTokens(L"Language=416", nullptr, &tokens);  // pt-BR (hexadecimal)
  if (FAILED(hr)) return "sem_voz";
  ComPtr<ISpObjectToken> first, chosen;
  ComPtr<ISpObjectToken> t;
  while (tokens->Next(1, &t, nullptr) == S_OK && t) {
    if (!first) first = t;
    if (!voice_id.empty()) {
      LPWSTR id = nullptr;
      if (SUCCEEDED(t->GetId(&id)) && id) {
        if (voice_id == id) chosen = t;
        ::CoTaskMemFree(id);
      }
    }
    t.Reset();
    if (chosen) break;
  }
  if (!chosen) chosen = first;
  if (!chosen) return "sem_voz";
  hr = voice->SetVoice(chosen.Get());
  return FAILED(hr) ? Fail("escolher a voz", hr) : "";
}

// Fala mais animada pelo que o SAPI permite: tom mais agudo, ritmo um pouco mais rápido e ênfase.
std::wstring Markup(const std::wstring& text, bool excited) {
  if (!excited) return text;
  std::wstring esc;
  for (wchar_t ch : text) {
    if (ch == L'&') esc += L"&amp;";
    else if (ch == L'<') esc += L"&lt;";
    else if (ch == L'>') esc += L"&gt;";
    else esc += ch;
  }
  return L"<pitch absmiddle=\"4\"><rate absspeed=\"2\"><emph>" + esc + L"</emph></rate></pitch>";
}

}  // namespace

std::vector<std::pair<std::wstring, std::wstring>> ListVoices() {
  std::vector<std::pair<std::wstring, std::wstring>> out;
  ComPtr<ISpObjectTokenCategory> category;
  if (FAILED(::CoCreateInstance(CLSID_SpObjectTokenCategory, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&category)))) return out;
  if (FAILED(category->SetId(SPCAT_VOICES, FALSE))) return out;
  ComPtr<IEnumSpObjectTokens> tokens;
  if (FAILED(category->EnumTokens(L"Language=416", nullptr, &tokens))) return out;
  ComPtr<ISpObjectToken> t;
  while (tokens->Next(1, &t, nullptr) == S_OK && t) {
    LPWSTR id = nullptr;
    LPWSTR name = nullptr;
    if (SUCCEEDED(t->GetId(&id)) && id) {
      t->GetStringValue(nullptr, &name);  // valor padrão = nome amigável
      out.emplace_back(id, name ? name : id);
    }
    if (id) ::CoTaskMemFree(id);
    if (name) ::CoTaskMemFree(name);
    t.Reset();
  }
  return out;
}

std::string SpeakAloud(const std::wstring& text, const std::wstring& voice_id, bool excited) {
  ComPtr<ISpVoice> voice;
  HRESULT hr = ::CoCreateInstance(CLSID_SpVoice, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&voice));
  if (FAILED(hr)) return Fail("SAPI indisponivel", hr);
  std::string err = PickVoice(voice.Get(), voice_id);
  if (!err.empty()) return err;
  hr = voice->Speak(Markup(text, excited).c_str(), SPF_DEFAULT, nullptr);
  return FAILED(hr) ? Fail("falar", hr) : "";
}


std::string SpeakToWav(const std::wstring& text, const std::wstring& path,
                       const std::wstring& voice_id, bool excited) {
  ComPtr<ISpVoice> voice;
  HRESULT hr = ::CoCreateInstance(CLSID_SpVoice, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&voice));
  if (FAILED(hr)) return Fail("SAPI indisponivel", hr);
  std::string err = PickVoice(voice.Get(), voice_id);
  if (!err.empty()) return err;

  ComPtr<ISpStream> stream;
  hr = ::CoCreateInstance(CLSID_SpStream, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&stream));
  if (FAILED(hr)) return Fail("arquivo de saida", hr);
  WAVEFORMATEX fmt = {};
  fmt.wFormatTag = WAVE_FORMAT_PCM;
  fmt.nChannels = 1;
  fmt.nSamplesPerSec = 22050;
  fmt.wBitsPerSample = 16;
  fmt.nBlockAlign = fmt.nChannels * fmt.wBitsPerSample / 8;
  fmt.nAvgBytesPerSec = fmt.nSamplesPerSec * fmt.nBlockAlign;
  hr = stream->BindToFile(path.c_str(), SPFM_CREATE_ALWAYS, &SPDFID_WaveFormatEx, &fmt, SPFEI_ALL_EVENTS);
  if (FAILED(hr)) return Fail("gravar o WAV", hr);
  hr = voice->SetOutput(stream.Get(), TRUE);
  if (FAILED(hr)) return Fail("saida da voz", hr);
  hr = voice->Speak(Markup(text, excited).c_str(), SPF_DEFAULT, nullptr);
  if (FAILED(hr)) return Fail("falar", hr);
  voice->WaitUntilDone(15000);
  stream->Close();
  return "";
}
