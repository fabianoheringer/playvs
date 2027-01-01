import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    _ = pvb_api_version()  // mantém a ponte nativa no binário (o Dart a acha por dlsym)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "playvs/voz") {
      let channel = FlutterMethodChannel(name: "playvs/voz", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        guard call.method == "falar" else { result(FlutterMethodNotImplemented); return }
        guard let args = call.arguments as? [String: Any], let text = args["texto"] as? String,
              let path = args["caminho"] as? String else {
          result(FlutterError(code: "argumentos", message: "texto e caminho são obrigatórios", details: nil))
          return
        }
        self?.speak(text: text, path: path, result: result)
      }
    }
  }

  // Voz pt-BR do iPad (AVSpeechSynthesizer), sem internet (spec 0020): grava a fala num arquivo.
  private let synthesizer = AVSpeechSynthesizer()

  private func speak(text: String, path: String, result: @escaping FlutterResult) {
    guard let voice = AVSpeechSynthesisVoice(language: "pt-BR") else {
      result(FlutterError(code: "sem_voz", message: "sem voz pt-BR", details: nil))
      return
    }
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = voice
    var file: AVAudioFile?
    var finished = false
    synthesizer.write(utterance) { buffer in
      guard let pcm = buffer as? AVAudioPCMBuffer else { return }
      if pcm.frameLength == 0 {  // o fim vem como um buffer vazio
        if !finished {
          finished = true
          if file == nil {
            result(FlutterError(code: "falha", message: "a voz não gerou áudio", details: nil))
          } else {
            file = nil  // fecha o arquivo
            result(nil)
          }
        }
        return
      }
      do {
        if file == nil {
          file = try AVAudioFile(forWriting: URL(fileURLWithPath: path), settings: pcm.format.settings)
        }
        try file?.write(from: pcm)
      } catch {
        if !finished {
          finished = true
          result(FlutterError(code: "falha", message: "\(error)", details: nil))
        }
      }
    }
  }
}
