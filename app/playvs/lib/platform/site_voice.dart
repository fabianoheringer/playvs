// Voz do site (spec 0020): o app pede a fala ao site, que chama o Google; a chave fica no servidor.
// Sem internet, sem conta ou com o site fora, a guia usa a voz do aparelho (ver [speakWithFallback]).
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../model/pad_click.dart' show readWavMono48k;
import '../model/synth_guide.dart';
import '../storage/site_session.dart';
import 'system_voice.dart' show trimAndNormalize;

/// Fala [text] pelo site e devolve mono a 48 kHz, aparado e normalizado. Lança [SiteException] se o
/// site não respondeu e [SynthGuideError] se o áudio veio inválido.
Future<Float64List> speakViaSite(
  SiteSession session,
  String text, {
  required String tmpDir,
  String? voice,
  double rate = 1.1,
}) async {
  final bytes = await session.postForBytes('/api/voz', {'text': text, 'rate': rate, 'voice': ?voice});
  Directory(tmpDir).createSync(recursive: true);
  final f = File(p.join(tmpDir, 'site-${text.hashCode.toUnsigned(32)}.wav'))..writeAsBytesSync(bytes);
  try {
    return trimAndNormalize(readWavMono48k(f.path, maxSeconds: 20));
  } catch (e) {
    if (e is SynthGuideError) rethrow;
    throw const SynthGuideError('o site devolveu um áudio inválido.');
  } finally {
    try {
      f.deleteSync();
    } catch (_) {}
  }
}

/// Voz usada numa geração: tenta o site na primeira fala; se ele não responde, a geração inteira usa a
/// voz do aparelho (nunca mistura as duas). Depois de escolher o site, falha dele no meio é erro.
class FallbackVoice {
  FallbackVoice({required this.site, required this.device, this.siteCount});
  final Future<Float64List> Function(String text) site;

  /// Os números da contagem: o mesmo site, falando mais rápido. Sem ele, usa [site].
  final Future<Float64List> Function(String text)? siteCount;
  final Future<Float64List> Function(String text) device;

  /// Preenchido quando a geração caiu para a voz do aparelho.
  String? fallbackReason;
  bool? _useSite;

  Future<Float64List> speakCount(String text) => _speak(text, siteCount ?? site);

  Future<Float64List> speak(String text) => _speak(text, site);

  Future<Float64List> _speak(String text, Future<Float64List> Function(String) via) async {
    if (_useSite == false) return device(text);
    try {
      final r = await via(text);
      _useSite = true;
      return r;
    } on SiteException catch (e) {
      if (_useSite == true) throw SynthGuideError(e.message);
      _useSite = false;
      fallbackReason = e.message;
      return device(text);
    }
  }
}
