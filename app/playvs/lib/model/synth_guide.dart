// Guia sintética pelas seções (spec 0020): uma fala por seção, com o nome dela, começando um compasso
// antes de a seção entrar. A voz vem de fora ([SpeakFn]: voz do sistema no app, falsa nos testes).
import 'dart:math' as math;
import 'dart:typed_data';

import 'chord_chart.dart';
import 'pad_click.dart' show kRate;

class SynthGuideError implements Exception {
  const SynthGuideError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Voz: devolve o texto falado em mono, 48 kHz.
typedef SpeakFn = Future<Float64List> Function(String text);

/// Quanto a fala pode ser acelerada para caber num compasso (R3).
const double kMaxSpeedUp = 1.15;

/// Ganho da guia sintética sobre a fala normalizada (pedido do Fabiano, 01/01/2027: +6 dB).
const double kSynthGuideGainDb = 6;

/// Aplica o ganho e limita os picos com um joelho suave: abaixo de 0,7 é linear (só o ganho); acima,
/// a curva se achata até ficar sempre abaixo de 1,0, sem clip duro.
double softLimit(double x, {double gainDb = kSynthGuideGainDb}) {
  final v = x * math.pow(10, gainDb / 20);
  const knee = 0.7;
  final a = v.abs();
  if (a <= knee) return v;
  const room = 1 - knee - 0.01; // o teto é 0,99
  final y = knee + room * _tanh((a - knee) / room);
  return v < 0 ? -y : y;
}

double _tanh(double x) {
  if (x > 20) return 1;
  final e = math.exp(2 * x);
  return (e - 1) / (e + 1);
}

class GuideCue {
  GuideCue(this.text, this.startSeconds, this.sectionSeconds, this.clipped);
  final String text;

  /// Começo do compasso anterior à seção (ou 0 se ele cairia antes do início do arquivo).
  final double startSeconds;

  /// Onde a seção começa: a fala tem de terminar aqui.
  final double sectionSeconds;

  /// Não havia um compasso inteiro antes da seção (pré-contagem curta ou sem ela).
  final bool clipped;
}

/// O texto falado de uma seção: nome sem "(2)" de repetição (vira " 2") e, se sobrar só símbolo, "Seção N".
String spokenName(String name, int index) {
  var n = name.replaceAllMapped(RegExp(r'\s*\((\d+)\)\s*$'), (m) => ' ${m[1]}').trim();
  if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(n)) n = 'Seção $index';
  return n;
}

/// Uma fala por seção, na ordem em que tocam (repetições incluídas), pelo mapa de BPM da [chart].
List<GuideCue> planGuideCues(ChordChart chart) {
  final out = <GuideCue>[];
  final spans = chart.timeline().sections;
  for (var i = 0; i < spans.length; i++) {
    final section = chart.beatToSeconds(spans[i].startBeat);
    final bar = chart.beatToSeconds(spans[i].startBeat - chart.beatsPerBar);
    final clipped = bar < 0;
    final start = math.max(0.0, bar);
    out.add(GuideCue(spokenName(spans[i].name, i + 1), start, math.max(section, 0.0), clipped));
  }
  return out;
}

class Placement {
  Placement(this.text, this.startFrame, this.endFrame);
  final String text;
  final int startFrame;
  final int endFrame;
}

class SynthGuide {
  SynthGuide(this.samples, this.placements, this.warnings);
  final Float32List samples;
  final List<Placement> placements;
  final List<String> warnings;
}

Float64List _resample(Float64List x, int outLen) {
  if (outLen == x.length) return x;
  final out = Float64List(outLen);
  final step = (x.length - 1) / math.max(outLen - 1, 1);
  for (var i = 0; i < outLen; i++) {
    final src = i * step;
    final i0 = src.floor();
    final i1 = math.min(i0 + 1, x.length - 1);
    final f = src - i0;
    out[i] = x[i0] * (1 - f) + x[i1] * f;
  }
  return out;
}

/// Monta a stem de [frames] amostras com as falas de [cues]. A voz é pedida uma vez por texto.
/// Lança [SynthGuideError] (nomeando a seção) se a voz falhar: nunca devolve a stem pela metade.
Future<SynthGuide> renderSynthGuide(List<GuideCue> cues, SpeakFn speak, int frames) async {
  final clips = <String, Float64List>{};
  for (final c in cues) {
    if (clips.containsKey(c.text)) continue;
    try {
      final x = await speak(c.text);
      if (x.isEmpty) throw const SynthGuideError('voz devolveu áudio vazio');
      clips[c.text] = x;
    } on SynthGuideError catch (e) {
      throw SynthGuideError('Não consegui falar "${c.text}": ${e.message}');
    } catch (e) {
      throw SynthGuideError('Não consegui falar "${c.text}": $e');
    }
  }
  final out = Float32List(frames);
  final placements = <Placement>[];
  final warnings = <String>[];
  var prevEnd = 0;
  for (final c in cues) {
    var clip = clips[c.text]!;
    final sectionFrame = (c.sectionSeconds * kRate).round();
    var start = (c.startSeconds * kRate).round();
    final room = sectionFrame - start;
    if (room > 0 && clip.length > room) {
      final speed = math.min(clip.length / room, kMaxSpeedUp);
      clip = _resample(clip, (clip.length / speed).round());
    }
    if (clip.length > room) {
      // Não coube em um compasso: termina junto da seção e começa mais cedo, sem passar da fala anterior.
      start = sectionFrame - clip.length;
      if (start < prevEnd) {
        start = prevEnd;
        warnings.add('"${c.text}" não cabe antes da seção e foi cortada.');
      } else {
        warnings.add('"${c.text}" é longa para um compasso e entra antes dele.');
      }
    } else if (c.clipped) {
      warnings.add('"${c.text}" não tem um compasso inteiro antes da seção (falta pré-contagem).');
    }
    if (start < 0) start = 0;
    final n = math.min(clip.length, math.max(0, math.min(frames, sectionFrame > start ? sectionFrame : start + clip.length) - start));
    if (n <= 0) continue;
    // Fade curto no fim quando foi cortada, para não estalar.
    final fade = math.min(n, 240);
    for (var i = 0; i < n; i++) {
      var v = clip[i];
      if (n < clip.length && i >= n - fade) v *= (n - i) / fade;
      out[start + i] += v;
    }
    placements.add(Placement(c.text, start, start + n));
    prevEnd = start + n;
  }
  for (var i = 0; i < out.length; i++) {
    if (out[i] != 0) out[i] = softLimit(out[i]);
  }
  return SynthGuide(out, placements, warnings);
}
