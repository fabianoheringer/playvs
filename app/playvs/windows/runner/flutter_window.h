#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // playvs: fechar a janela pergunta ao app antes (lib/platform/window_close.dart), para a
  // interface de áudio e a ponte fecharem direito.
  void RequestClose(HWND hwnd);
  void CloseNow(HWND hwnd);
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;
  // Voz do sistema para a guia sintética (spec 0020, lib/platform/system_voice.dart).
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> voice_channel_;
  bool close_requested_ = false;
  bool close_allowed_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
