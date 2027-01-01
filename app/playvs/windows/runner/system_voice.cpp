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
}  // namespace

std::string SpeakToWav(const std::wstring& text, const std::wstring& path) {
  ComPtr<ISpVoice> voice;
  HRESULT hr = ::CoCreateInstance(CLSID_SpVoice, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&voice));
  if (FAILED(hr)) return Fail("SAPI indisponivel", hr);

  // Vozes com Language=416 (pt-BR; o idioma vai em hexadecimal).
  ComPtr<ISpObjectTokenCategory> category;
  hr = ::CoCreateInstance(CLSID_SpObjectTokenCategory, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&category));
  if (FAILED(hr)) return Fail("categoria de vozes", hr);
  hr = category->SetId(SPCAT_VOICES, FALSE);
  if (FAILED(hr)) return Fail("categoria de vozes", hr);
  ComPtr<IEnumSpObjectTokens> tokens;
  hr = category->EnumTokens(L"Language=416", nullptr, &tokens);
  if (FAILED(hr)) return "sem_voz";
  ComPtr<ISpObjectToken> token;
  if (tokens->Next(1, &token, nullptr) != S_OK || !token) return "sem_voz";
  hr = voice->SetVoice(token.Get());
  if (FAILED(hr)) return Fail("escolher a voz", hr);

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
  hr = voice->Speak(text.c_str(), SPF_DEFAULT | SPF_IS_NOT_XML, nullptr);
  if (FAILED(hr)) return Fail("falar", hr);
  voice->WaitUntilDone(15000);
  stream->Close();
  return "";
}
