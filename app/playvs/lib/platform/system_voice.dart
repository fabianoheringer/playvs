// Voz do sistema em português do Brasil, sem internet (spec 0020): Windows usa o SAPI (runner) e o
// iOS o AVSpeechSynthesizer (AppDelegate). O lado nativo grava um WAV e o Dart o lê.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../model/pad_click.dart' show readWavMono48k;
import '../model/synth_guide.dart';

const MethodChannel kVoiceChannel = MethodChannel('playvs/voz');

/// Fala [text] com a voz pt-BR do aparelho e devolve mono a 48 kHz, com o silêncio das pontas aparado
/// e o pico em 0,9. Lança [SynthGuideError] se o aparelho não tem voz em português ou a fala falha.
Future<Float64List> speakWithSystemVoice(
  String text, {
  MethodChannel channel = kVoiceChannel,
  required String tmpDir,
}) async {
  Directory(tmpDir).createSync(recursive: true);
  final path = p.join(tmpDir, 'fala-${text.hashCode.toUnsigned(32)}.wav');
  try {
    await channel.invokeMethod<void>('falar', {'texto': text, 'caminho': path, 'idioma': 'pt-BR'});
    return trimAndNormalize(readWavMono48k(path, maxSeconds: 20));
  } on PlatformException catch (e) {
    if (e.code == 'sem_voz') {
      throw const SynthGuideError(
          'este aparelho não tem voz em português do Brasil. Windows: Configurações > Hora e idioma > Fala > Adicionar vozes. iPad: Ajustes > Acessibilidade > Conteúdo Falado > Vozes.');
    }
    throw SynthGuideError(e.message ?? e.code);
  } on MissingPluginException {
    throw const SynthGuideError('a voz do sistema não existe nesta plataforma.');
  } finally {
    try {
      File(path).deleteSync();
    } catch (_) {}
  }
}

/// Apara o silêncio do começo e do fim (abaixo de 1% do pico) e leva o pico a 0,9.
Float64List trimAndNormalize(Float64List x) {
  var peak = 0.0;
  for (final v in x) {
    if (v.abs() > peak) peak = v.abs();
  }
  if (peak < 1e-4) throw const SynthGuideError('a voz devolveu silêncio.');
  final floor = peak * 0.01;
  var a = 0, b = x.length;
  while (a < b && x[a].abs() < floor) {
    a++;
  }
  while (b > a && x[b - 1].abs() < floor) {
    b--;
  }
  final g = 0.9 / peak;
  return Float64List.fromList([for (var i = a; i < b; i++) x[i] * g]);
}
