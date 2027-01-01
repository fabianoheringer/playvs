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

/// Quanto uma fala de contagem pode ser acelerada para caber num tempo.
/// Velocidade de fala (Google) pedida para os números da contagem: falados mais rápido na origem,
/// sem mexer no áudio. Medido no áudio real a 1,1: "Um" 0,40 s e "Dois" 0,64 s.
const double kCountSpeechRate = 1.35;

/// A palavra mais longa da contagem pode passar do tempo por esta razão (o resto vira cauda por cima
/// do número seguinte); mais que isso é comprimido (sem mudar o tom) até [kCountMaxSqueeze].
const double kCountTailRatio = 1.15;

/// Compressão máxima de um número da contagem; se ainda não cabe, a contagem passa para meio tempo.
const double kCountMaxSqueeze = 1.3;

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
  GuideCue(this.text, this.startSeconds, this.sectionSeconds, this.clipped, {this.count = false, this.windowSeconds});
  final String text;

  /// Começo do compasso anterior à seção (ou 0 se ele cairia antes do início do arquivo). Numa fala de
  /// contagem ([count]) é o instante exato do tempo em que ela tem de soar.
  final double startSeconds;

  /// Onde a seção começa: a fala tem de terminar aqui.
  final double sectionSeconds;

  /// Não havia um compasso inteiro antes da seção (pré-contagem curta ou sem ela).
  final bool clipped;

  /// Fala da contagem no início da música ("Um", "Dois"...): o começo fica fixo no tempo e a fala é
  /// tocada inteira (sem acelerar nem cortar), somando a cauda ao número seguinte.
  final bool count;

  /// Quanto a fala de contagem pode durar (até o próximo tempo).
  final double? windowSeconds;
}

/// O texto falado de uma seção: nome sem "(2)" de repetição (vira " 2") e, se sobrar só símbolo, "Seção N".
String spokenName(String name, int index) {
  var n = name.replaceAllMapped(RegExp(r'\s*\((\d+)\)\s*$'), (m) => ' ${m[1]}').trim();
  if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(n)) n = 'Seção $index';
  return n;
}

const List<String> _numberWords = ['Um', 'Dois', 'Três', 'Quatro', 'Cinco', 'Seis', 'Sete', 'Oito'];

/// Palavra falada do tempo [n] (1 a N) da contagem.
/// [text] é uma das palavras da contagem (Um, Dois…)?
bool isCountWord(String text) => _numberWords.contains(text);

String countWord(int n) => n >= 1 && n <= _numberWords.length ? _numberWords[n - 1] : '$n';

/// Quanto a última palavra da contagem pode passar do tempo em que a seção entra.
const double kCountTail = 0.3;

/// A seção é a "Contagem" (spec 0020, R3b)? Sem acento e sem diferença de maiúscula.
bool isCountSection(String name) {
  final n = name.trim().toLowerCase().replaceAll('ç', 'c').replaceAll('ã', 'a');
  return n == 'contagem';
}

/// Uma fala por seção, na ordem em que tocam (repetições incluídas), pelo mapa de BPM da [chart].
///
/// Com [count] (padrão), o compasso logo antes da 1ª seção leva a contagem dos tempos ("Um, Dois, Três,
/// Quatro" em 4/4, um número por tempo do click), e o nome da 1ª seção vai para o compasso anterior a
/// esse. Se só cabe um compasso antes da música, o nome ocupa o tempo 1 ("Intro, Dois, Três, Quatro").
/// Se nem um compasso cabe (a música começa direto no compasso 1), não há contagem e [warnings] avisa.
///
/// Se a 1ª seção se chama "Contagem" (R3b), ela é o balizador: a contagem cai no último compasso dela,
/// o nome da seção seguinte vai para o compasso antes (ou toma o tempo 1 se a Contagem tem um só).
List<GuideCue> planGuideCues(ChordChart chart, {bool count = true, List<String>? warnings}) {
  final out = <GuideCue>[];
  final spans = chart.timeline().sections;
  final bpb = chart.beatsPerBar;
  const eps = 1e-6;
  final special = count && bpb >= 1 && spans.length > 1 && isCountSection(spans[0].name);
  if (count && bpb >= 1 && spans.length == 1 && isCountSection(spans[0].name)) {
    warnings?.add('A seção "Contagem" é a única da música: não há nome de seção para falar.');
  }
  for (var i = special ? 1 : 0; i < spans.length; i++) {
    final section = chart.beatToSeconds(spans[i].startBeat);
    final name = spokenName(spans[i].name, special ? i : i + 1);
    if (special && i == 1) {
      // Seção "Contagem" (R3b): os números se espalham por ela, com intervalo igual, e o último cai um
      // intervalo antes da seção seguinte. 1 compasso: um número por tempo; 2 ou mais: um a cada 2 tempos
      // nos dois últimos compassos. O nome da seção vai no tempo 1 (1 e 2 compassos) ou no compasso antes.
      final end = spans[1].startBeat;
      final bars = ((end - spans[0].startBeat) / bpb).round();
      final step = bars <= 1 ? 1 : 2;
      final first = end - bpb * step;
      final separate = bars >= 3;
      if (separate) out.add(GuideCue(name, math.max(0.0, chart.beatToSeconds(end - 3 * bpb)), math.max(section, 0.0), false));
      for (var k = 1; k <= bpb; k++) {
        final at = chart.beatToSeconds(first + (k - 1) * step);
        out.add(GuideCue(k == 1 && !separate ? name : countWord(k), math.max(0.0, at), math.max(section, 0.0), false,
            count: true, windowSeconds: 0));
      }
      continue;
    }
    if (!special && count && bpb >= 1 && i == 0) {
      final countBar = chart.beatToSeconds(spans[i].startBeat - bpb);
      final nameBar = chart.beatToSeconds(spans[i].startBeat - 2 * bpb);
      if (countBar >= -eps) {
        final separate = nameBar >= -eps;
        if (separate) out.add(GuideCue(name, math.max(0.0, nameBar), math.max(section, 0.0), false));
        for (var k = 1; k <= bpb; k++) {
          final at = chart.beatToSeconds(spans[i].startBeat - bpb + (k - 1));
          out.add(GuideCue(k == 1 && !separate ? name : countWord(k), math.max(0.0, at), math.max(section, 0.0), false,
              count: true, windowSeconds: 0));
        }
        continue;
      }
      warnings?.add('A música começa direto no compasso 1: não há espaço para a contagem.');
    }
    final bar = chart.beatToSeconds(spans[i].startBeat - bpb);
    final clipped = bar < 0;
    final start = math.max(0.0, bar);
    out.add(GuideCue(name, start, math.max(section, 0.0), clipped));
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

/// Encurta [x] para [outLen] amostras **sem mudar o tom** (sobreposição e soma com busca de
/// correlação, WSOLA). Reamostrar subiria o tom e a voz viraria outra; por isso não se usa aqui.
/// Nunca alonga: se [outLen] >= tamanho, devolve [x].
Float64List _timeCompress(Float64List x, int outLen) {
  if (outLen >= x.length) return x;
  const frame = 1152, hop = frame ~/ 2, tol = 240;
  if (x.length < frame * 3 || outLen < frame) return _resample(x, outLen);
  final ratio = x.length / outLen;
  final win = Float64List(frame);
  for (var i = 0; i < frame; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * (i + 0.5) / frame);
  }
  final out = Float64List(outLen + frame);
  final weight = Float64List(outLen + frame);
  var prev = 0;
  for (var k = 0; k * hop < outLen; k++) {
    var pos = 0;
    if (k > 0) {
      final nominal = (k * hop * ratio).round();
      final target = prev + hop;
      var best = double.negativeInfinity;
      pos = nominal.clamp(0, x.length - frame);
      for (var d = -tol; d <= tol; d++) {
        final c = nominal + d;
        if (c < 0 || c + frame > x.length || target + frame > x.length) continue;
        var corr = 0.0;
        for (var i = 0; i < frame; i += 4) {
          corr += x[c + i] * x[target + i];
        }
        if (corr > best) {
          best = corr;
          pos = c;
        }
      }
    }
    prev = pos;
    final o = k * hop;
    for (var i = 0; i < frame; i++) {
      out[o + i] += x[pos + i] * win[i];
      weight[o + i] += win[i];
    }
  }
  final res = Float64List(outLen);
  for (var i = 0; i < outLen; i++) {
    res[i] = weight[i] > 1e-9 ? out[i] / weight[i] : 0.0;
  }
  return res;
}

/// Amostras até o ataque forte da fala (primeira amostra acima de 25% do pico), no máximo 80 ms.
int _onsetOffset(Float64List x) {
  var peak = 0.0;
  for (final v in x) {
    if (v.abs() > peak) peak = v.abs();
  }
  final limit = math.min(x.length, (0.08 * kRate).round());
  for (var i = 0; i < limit; i++) {
    if (x[i].abs() >= 0.25 * peak) return i;
  }
  return limit;
}

/// Monta a stem de [frames] amostras com as falas de [cues]. A voz é pedida uma vez por texto.
/// Lança [SynthGuideError] (nomeando a seção) se a voz falhar: nunca devolve a stem pela metade.
Future<SynthGuide> renderSynthGuide(List<GuideCue> cues, SpeakFn speak, int frames, {SpeakFn? speakCount}) async {
  final clips = <String, Float64List>{};
  String keyOf(GuideCue c) => c.count && isCountWord(c.text) ? '#${c.text}' : c.text;
  for (final c in cues) {
    final key = keyOf(c);
    if (clips.containsKey(key)) continue;
    try {
      final x = await (key.startsWith('#') ? (speakCount ?? speak) : speak)(c.text);
      if (x.isEmpty) throw const SynthGuideError('voz devolveu áudio vazio');
      clips[key] = x;
    } on SynthGuideError catch (e) {
      throw SynthGuideError('Não consegui falar "${c.text}": ${e.message}');
    } catch (e) {
      throw SynthGuideError('Não consegui falar "${c.text}": $e');
    }
  }
  // Contagem (R3a): nunca se acelera nem se corta a palavra. O começo cai no tempo e a cauda soa por
  // cima do número seguinte (as falas se somam). Se as palavras são bem mais longas que o tempo (BPM
  // alto), conta-se em meio tempo, como os músicos: "Um" no tempo 1 e "Dois" no 3, sem espremer nada.
  final plan = <GuideCue>[];
  var halfTime = false;
  var countCap = 0;
  final numbers = [for (final c in cues) if (c.count && isCountWord(c.text)) c];
  if (numbers.length >= 2) {
    final beat = numbers[1].startSeconds - numbers[0].startSeconds;
    final longest = numbers.map((c) => clips[keyOf(c)]!.length / kRate).reduce(math.max);
    halfTime = beat > 0 && longest / (beat * kCountTailRatio) > kCountMaxSqueeze;
    if (beat > 0) countCap = (beat * kCountTailRatio * kRate).round();
  }
  if (halfTime) {
    var idx = 0;
    for (final c in cues) {
      if (!c.count) {
        plan.add(c);
        continue;
      }
      if (idx.isEven) {
        final word = idx == 0 && !isCountWord(c.text) ? c.text : countWord(idx ~/ 2 + 1);
        plan.add(GuideCue(word, c.startSeconds, c.sectionSeconds, false, count: true));
      }
      idx++;
    }
  } else {
    plan.addAll(cues);
  }
  final out = Float32List(frames);
  final placements = <Placement>[];
  final warnings = <String>[];
  if (halfTime) warnings.add('A contagem é rápida para o BPM: as falas foram ditas em meio tempo (Um no tempo 1, Dois no 3).');
  var prevEnd = 0;
  for (final c in plan) {
    var clip = clips[keyOf(c)]!;
    if (c.count) {
      if (!halfTime && countCap > 0 && isCountWord(c.text) && clip.length > countCap) {
        clip = _timeCompress(clip, countCap);
      }
      // O ataque forte da palavra (não o primeiro ruído) é que cai no tempo: o começo do áudio é
      // adiantado do que falta até ele, no máximo 80 ms.
      final lead = _onsetOffset(clip);
      final start0 = math.max(0, (c.startSeconds * kRate).round() - lead);
      final n = math.min(clip.length, math.max(0, frames - start0));
      if (n <= 0) continue;
      for (var i = 0; i < n; i++) {
        out[start0 + i] += clip[i];
      }
      placements.add(Placement(c.text, start0, start0 + n));
      prevEnd = math.max(prevEnd, start0 + n);
      continue;
    }
    final sectionFrame = (c.sectionSeconds * kRate).round();
    var start = (c.startSeconds * kRate).round();
    final room = sectionFrame - start;
    if (room > 0 && clip.length > room) {
      final speed = math.min(clip.length / room, kMaxSpeedUp);
      clip = _timeCompress(clip, (clip.length / speed).round());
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
