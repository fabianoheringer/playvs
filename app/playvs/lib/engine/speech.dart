// Reconhecimento de fala para as seções da guia (spec 0006): Whisper (whisper.cpp) na biblioteca
// playvs_speech, separada da ponte do motor. Roda num isolate de trabalho; a tela só recebe o
// progresso e os textos.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

const int kSpeechApiVersion = 1;

/// Palavras que a guia costuma falar; vão como contexto inicial do Whisper para puxar a grafia.
const String kSpeechPrompt =
    'Intro, Verso 1, Verso 2, Pré-refrão, Refrão, Ponte, Instrumental, Solo, Interlúdio, Final, Tag. '
    'Intro, Verse 1, Verse 2, Pre-chorus, Chorus, Bridge, Turnaround, Instrumental, Interlude, Tag, Outro.';

/// Reconhece o texto de trechos curtos de áudio mono a 16 kHz.
abstract class SpeechRecognizer {
  /// Um texto por trecho, na ordem. [onProgress] recebe quantos já foram.
  Future<List<String>> transcribe(List<Float32List> clips, {void Function(int done)? onProgress});
}

/// Nome da biblioteca no sistema; PLAYVS_SPEECH no ambiente troca o caminho.
String speechLibraryPath() {
  final env = Platform.environment['PLAYVS_SPEECH'];
  if (env != null && env.isNotEmpty) return env;
  if (Platform.isWindows) return 'playvs_speech.dll';
  if (Platform.isMacOS) return 'libplayvs_speech.dylib';
  return 'libplayvs_speech.so';
}

class SpeechError implements Exception {
  SpeechError(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef _VerC = Uint32 Function();
typedef _VerD = int Function();
typedef _OpenC = Pointer<Void> Function(Pointer<Utf8>);
typedef _CloseC = Void Function(Pointer<Void>);
typedef _CloseD = void Function(Pointer<Void>);
typedef _FreeC = Void Function(Pointer<Utf8>);
typedef _FreeD = void Function(Pointer<Utf8>);
typedef _TrC = Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, Int32, Pointer<Utf8>, Pointer<Utf8>);
typedef _TrD = Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, int, Pointer<Utf8>, Pointer<Utf8>);

/// Confere se a biblioteca existe e está na versão certa, sem carregar modelo.
String? speechLibraryProblem([String? path]) {
  try {
    final lib = DynamicLibrary.open(path ?? speechLibraryPath());
    final v = lib.lookupFunction<_VerC, _VerD>('pvs_api_version')();
    if (v != kSpeechApiVersion) return 'biblioteca de fala na versão $v; o app espera $kSpeechApiVersion';
    return null;
  } catch (e) {
    return 'reconhecimento de fala não está neste build (${speechLibraryPath()} não abriu)';
  }
}

/// Whisper pela playvs_speech, com o modelo em [modelPath].
class WhisperRecognizer implements SpeechRecognizer {
  WhisperRecognizer(this.modelPath, {this.libraryPath, this.language = 'auto'});
  final String modelPath;
  final String? libraryPath;

  /// "auto", "pt" ou "en".
  final String language;

  @override
  Future<List<String>> transcribe(List<Float32List> clips, {void Function(int done)? onProgress}) async {
    final port = ReceivePort();
    final done = Completer<List<String>>();
    await Isolate.spawn(_work, [port.sendPort, libraryPath ?? speechLibraryPath(), modelPath, language, clips]);
    port.listen((m) {
      if (m is int) {
        onProgress?.call(m);
      } else if (m is List) {
        done.complete(m.cast<String>());
        port.close();
      } else if (m is String) {
        done.completeError(SpeechError(m));
        port.close();
      }
    });
    return done.future;
  }

  static void _work(List<Object> a) {
    final reply = a[0] as SendPort;
    final libPath = a[1] as String;
    final model = a[2] as String;
    final language = a[3] as String;
    final clips = (a[4] as List).cast<Float32List>();
    DynamicLibrary lib;
    try {
      lib = DynamicLibrary.open(libPath);
    } catch (e) {
      reply.send('reconhecimento de fala não está neste build ($libPath não abriu)');
      return;
    }
    final open = lib.lookupFunction<_OpenC, _OpenC>('pvs_open');
    final close = lib.lookupFunction<_CloseC, _CloseD>('pvs_close');
    final free = lib.lookupFunction<_FreeC, _FreeD>('pvs_free');
    final tr = lib.lookupFunction<_TrC, _TrD>('pvs_transcribe');
    final mp = model.toNativeUtf8();
    final ctx = open(mp);
    malloc.free(mp);
    if (ctx == nullptr) {
      reply.send('o modelo de fala não abriu: $model');
      return;
    }
    final lang = language.toNativeUtf8();
    final prompt = kSpeechPrompt.toNativeUtf8();
    final out = <String>[];
    try {
      for (var i = 0; i < clips.length; i++) {
        final c = clips[i];
        final buf = malloc<Float>(c.isEmpty ? 1 : c.length);
        buf.asTypedList(c.length).setAll(0, c);
        final r = tr(ctx, buf, c.length, lang, prompt);
        malloc.free(buf);
        var text = '';
        if (r != nullptr) {
          final s = utf8.decode(r.cast<Uint8>().asTypedList(r.length), allowMalformed: true);
          free(r);
          final j = jsonDecode(s) as Map<String, dynamic>;
          if (j['ok'] != true) {
            reply.send('o reconhecimento falhou: ${j['error']}');
            return;
          }
          text = (j['text'] as String? ?? '').trim();
        }
        out.add(text);
        reply.send(i + 1);
      }
      reply.send(out);
    } finally {
      malloc.free(lang);
      malloc.free(prompt);
      close(ctx);
    }
  }
}
