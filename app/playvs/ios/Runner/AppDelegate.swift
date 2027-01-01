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
        if call.method == "vozes" {
          let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "pt-BR" }
          result(voices.map { ["id": $0.identifier, "nome": $0.name] })
          return
        }
        if call.method == "tocar" {
          guard let args = call.arguments as? [String: Any], let path = args["caminho"] as? String else {
            result(FlutterError(code: "argumentos", message: "caminho é obrigatório", details: nil))
            return
          }
          do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            self?.player = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
            self?.player?.play()
            result(nil)
          } catch {
            result(FlutterError(code: "falha", message: "\(error)", details: nil))
          }
          return
        }
        guard call.method == "falar" || call.method == "ouvir" else { result(FlutterMethodNotImplemented); return }
        guard let args = call.arguments as? [String: Any], let text = args["texto"] as? String else {
          result(FlutterError(code: "argumentos", message: "texto é obrigatório", details: nil))
          return
        }
        let voiceId = args["voz"] as? String
        let excited = (args["animada"] as? Bool) ?? true
        if call.method == "ouvir" {
          self?.speakAloud(text: text, voiceId: voiceId, excited: excited, result: result)
        } else if let path = args["caminho"] as? String {
          self?.speak(text: text, path: path, voiceId: voiceId, excited: excited, result: result)
        } else {
          result(FlutterError(code: "argumentos", message: "caminho é obrigatório", details: nil))
        }
      }
    }
  }

  // Voz pt-BR do iPad (AVSpeechSynthesizer), sem internet (spec 0020): grava a fala num arquivo.
  private let synthesizer = AVSpeechSynthesizer()
  private var player: AVAudioPlayer?

  private func makeUtterance(text: String, voiceId: String?, excited: Bool) -> AVSpeechUtterance? {
    let voice = voiceId.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? AVSpeechSynthesisVoice(language: "pt-BR")
    guard let voice = voice else { return nil }
    let u = AVSpeechUtterance(string: text)
    u.voice = voice
    if excited {  // mais agudo e um pouco mais rápido
      u.pitchMultiplier = 1.25
      u.rate = min(AVSpeechUtteranceDefaultSpeechRate * 1.1, AVSpeechUtteranceMaximumSpeechRate)
    }
    return u
  }

  private func speakAloud(text: String, voiceId: String?, excited: Bool, result: @escaping FlutterResult) {
    guard let u = makeUtterance(text: text, voiceId: voiceId, excited: excited) else {
      result(FlutterError(code: "sem_voz", message: "sem voz pt-BR", details: nil))
      return
    }
    synthesizer.speak(u)
    result(nil)
  }

  private func speak(text: String, path: String, voiceId: String?, excited: Bool, result: @escaping FlutterResult) {
    guard let utterance = makeUtterance(text: text, voiceId: voiceId, excited: excited) else {
      result(FlutterError(code: "sem_voz", message: "sem voz pt-BR", details: nil))
      return
    }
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
