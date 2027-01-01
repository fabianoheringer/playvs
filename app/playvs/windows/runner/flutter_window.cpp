#include "flutter_window.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "system_voice.h"
#include <mmsystem.h>
#include <flutter/encodable_value.h>
#include <string>

namespace {

// Prazo do runner para o app responder ao pedido de fechar. O app tem o dele, menor (6 s).
constexpr UINT_PTR kCloseTimer = 0x504C5653;  // "PLVS"
constexpr UINT kCloseTimeoutMs = 10000;

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  window_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "playvs/janela",
      &flutter::StandardMethodCodec::GetInstance());
  voice_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "playvs/voz",
      &flutter::StandardMethodCodec::GetInstance());
  voice_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        auto widen = [](const std::string& u8) {
          int n = ::MultiByteToWideChar(CP_UTF8, 0, u8.c_str(), -1, nullptr, 0);
          std::wstring w(n > 0 ? n - 1 : 0, L'\0');
          if (n > 1) ::MultiByteToWideChar(CP_UTF8, 0, u8.c_str(), -1, &w[0], n);
          return w;
        };
        auto narrow = [](const std::wstring& w) {
          int n = ::WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, nullptr, 0, nullptr, nullptr);
          std::string s(n > 0 ? n - 1 : 0, '\0');
          if (n > 1) ::WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, &s[0], n, nullptr, nullptr);
          return s;
        };
        if (call.method_name() == "vozes") {
          flutter::EncodableList list;
          for (const auto& v : ListVoices()) {
            list.push_back(flutter::EncodableValue(flutter::EncodableMap{
                {flutter::EncodableValue("id"), flutter::EncodableValue(narrow(v.first))},
                {flutter::EncodableValue("nome"), flutter::EncodableValue(narrow(v.second))}}));
          }
          result->Success(flutter::EncodableValue(list));
          return;
        }
        if (call.method_name() == "tocar") {  // toca um WAV curto (pré-escuta das vozes do site)
          const auto* a = std::get_if<flutter::EncodableMap>(call.arguments());
          std::string caminho;
          if (a) {
            auto it = a->find(flutter::EncodableValue("caminho"));
            if (it != a->end()) if (const auto* v = std::get_if<std::string>(&it->second)) caminho = *v;
          }
          if (caminho.empty()) {
            result->Error("argumentos", "caminho e obrigatorio");
            return;
          }
          const bool ok = ::PlaySoundW(widen(caminho).c_str(), nullptr, SND_FILENAME | SND_ASYNC);
          if (ok) result->Success(); else result->Error("falha", "nao consegui tocar o WAV");
          return;
        }
        if (call.method_name() != "falar" && call.method_name() != "ouvir") {
          result->NotImplemented();
          return;
        }
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
        auto str = [&](const char* key) -> const std::string* {
          if (!args) return nullptr;
          auto it = args->find(flutter::EncodableValue(key));
          return it == args->end() ? nullptr : std::get_if<std::string>(&it->second);
        };
        const std::string* text = str("texto");
        const std::string* path = str("caminho");
        const std::string* voice = str("voz");
        bool excited = true;
        if (args) {
          auto it = args->find(flutter::EncodableValue("animada"));
          if (it != args->end()) if (const bool* b = std::get_if<bool>(&it->second)) excited = *b;
        }
        const bool aloud = call.method_name() == "ouvir";
        if (!text || (!aloud && !path)) {
          result->Error("argumentos", "texto e caminho sao obrigatorios");
          return;
        }
        const std::wstring v = voice ? widen(*voice) : L"";
        const std::string err = aloud ? SpeakAloud(widen(*text), v, excited)
                                      : SpeakToWav(widen(*text), widen(*path), v, excited);
        if (err.empty()) {
          result->Success();
        } else if (err == "sem_voz") {
          result->Error("sem_voz", "sem voz pt-BR");
        } else {
          result->Error("falha", err);
        }
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  window_channel_ = nullptr;
  voice_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // playvs: o WM_CLOSE passa antes pelo app. Não dá para deixar com o Flutter: ele só pergunta
  // ao app (onExitRequested) quando acha que esta é a última janela do processo, e a linha de
  // mensagens da JUCE, na ponte, tem uma janela escondida.
  if (message == WM_CLOSE) {
    if (close_allowed_ || !window_channel_) {
      KillTimer(hwnd, kCloseTimer);
      DestroyWindow(hwnd);
      return 0;
    }
    RequestClose(hwnd);
    return 0;
  }
  if (message == WM_TIMER && wparam == kCloseTimer) {
    CloseNow(hwnd);
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

void FlutterWindow::RequestClose(HWND hwnd) {
  if (close_requested_) return;  // já perguntou; espera a resposta ou o prazo
  close_requested_ = true;
  SetTimer(hwnd, kCloseTimer, kCloseTimeoutMs, nullptr);
  // Qualquer resposta (ok, erro ou sem tratador no Dart) fecha a janela. O fechamento vai pela
  // fila de mensagens, fora do retorno do canal, porque destruir a janela destrói o Flutter.
  auto close = [this, hwnd]() { CloseNow(hwnd); };
  window_channel_->InvokeMethod(
      "pedidoDeFechar", nullptr,
      std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
          [close](const flutter::EncodableValue*) { close(); },
          [close](const std::string&, const std::string&, const flutter::EncodableValue*) { close(); },
          [close]() { close(); }));
}

void FlutterWindow::CloseNow(HWND hwnd) {
  if (close_allowed_) return;
  close_allowed_ = true;
  KillTimer(hwnd, kCloseTimer);
  PostMessage(hwnd, WM_CLOSE, 0, 0);
}
