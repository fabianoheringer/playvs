// Spec 0006: a playvs_speech de verdade pelo FFI. Roda só com PLAYVS_SPEECH apontando a
// biblioteca compilada (o CI comum não compila o whisper.cpp); com PLAYVS_SPEECH_MODEL também
// reconhece um trecho de silêncio.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/engine/speech.dart';

void main() {
  final lib = Platform.environment['PLAYVS_SPEECH'];
  final model = Platform.environment['PLAYVS_SPEECH_MODEL'];
  test('biblioteca abre na versão certa', () {
    expect(speechLibraryProblem(lib), isNull);
  }, skip: lib == null ? 'sem PLAYVS_SPEECH' : false);

  test('modelo que não existe dá erro claro', () async {
    final r = WhisperRecognizer('/nao/existe.bin', libraryPath: lib);
    expect(() => r.transcribe([Float32List(16000)]), throwsA(isA<SpeechError>()));
  }, skip: lib == null ? 'sem PLAYVS_SPEECH' : false);

  test('reconhece com o modelo', () async {
    final r = WhisperRecognizer(model!, libraryPath: lib);
    final out = await r.transcribe([Float32List(16000)]);
    expect(out.length, 1);
  }, skip: lib == null || model == null ? 'sem PLAYVS_SPEECH e PLAYVS_SPEECH_MODEL' : false);
}
