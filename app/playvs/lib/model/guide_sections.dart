// Seções sugeridas pela stem guia (spec 0006): acha as falas da guia ("Verso", "Refrão"...),
// dá nome a cada uma pelo texto reconhecido e encaixa o começo das seções nos compassos da cifra.
// Tudo aqui é puro (sem arquivo nem FFI), para os testes rodarem com sinais sintéticos.
import 'dart:math' as math;
import 'dart:typed_data';

import 'chord_chart.dart';

/// Taxa do áudio que a análise recebe (a do Whisper).
const int kGuideRate = 16000;

/// Uma fala da guia: um trecho com voz cercado de silêncio.
class GuideCue {
  GuideCue(this.start, this.end);

  /// Segundos desde o começo dos WAVs.
  final double start;
  final double end;
  double get length => end - start;
  @override
  String toString() => 'GuideCue(${start.toStringAsFixed(2)}–${end.toStringAsFixed(2)})';
}

/// Acha as falas num áudio mono de [rate] Hz (R2). Janela de 10 ms; uma janela tem voz quando
/// passa do limiar (o maior entre -50 dBFS e o piso de ruído + 15 dB); pausas de até [joinGap]
/// juntam palavras da mesma fala, e trechos com menos de [minLength] são descartados.
List<GuideCue> detectCues(
  Float32List samples, {
  int rate = kGuideRate,
  double joinGap = 0.35,
  double minLength = 0.12,
}) {
  final hop = rate ~/ 100;
  final frames = samples.length ~/ hop;
  if (frames == 0) return const [];
  final db = Float64List(frames);
  for (var f = 0; f < frames; f++) {
    var sum = 0.0;
    final base = f * hop;
    for (var i = 0; i < hop; i++) {
      final v = samples[base + i];
      sum += v * v;
    }
    final rms = math.sqrt(sum / hop);
    db[f] = rms <= 1e-9 ? -180.0 : 20 * math.log(rms) / math.ln10;
  }
  final sorted = Float64List.fromList(db)..sort();
  final floor = math.max(sorted[(frames * 0.2).floor()], -90.0);
  final threshold = math.max(floor + 15, -50.0);

  final cues = <GuideCue>[];
  final gapFrames = (joinGap * 100).round();
  int? start;
  var lastActive = -1;
  void close() {
    final s = start;
    if (s == null) return;
    final cue = GuideCue(s / 100.0, (lastActive + 1) / 100.0);
    if (cue.length >= minLength) cues.add(cue);
    start = null;
  }

  for (var f = 0; f < frames; f++) {
    if (db[f] > threshold) {
      if (start != null && f - lastActive - 1 > gapFrames) close();
      start ??= f;
      lastActive = f;
    }
  }
  close();
  return cues;
}

/// O que uma fala diz.
enum CueKind { section, again, count, unknown }

class CueLabel {
  const CueLabel(this.kind, [this.name]);
  final CueKind kind;

  /// Nome da seção em português, com o número se a guia disse ("Verso 2").
  final String? name;
  @override
  String toString() => 'CueLabel($kind, $name)';
}

/// Palavras da guia (português e inglês) para o nome da seção na cifra. A ordem importa:
/// "pré-refrão" antes de "refrão".
const List<(String, String)> kSectionWords = [
  (r'pre ?refrao|pre ?chorus|pre ?coro', 'Pré-refrão'),
  (r'intro|introducao|introduction', 'Intro'),
  (r'refrao|chorus|coro|refrain', 'Refrão'),
  (r'verso|verse|estrofe', 'Verso'),
  (r'ponte|bridge', 'Ponte'),
  (r'interludio|interlude', 'Interlúdio'),
  (r'instrumental', 'Instrumental'),
  (r'solo', 'Solo'),
  (r'final|ending|outro|fim|finalizacao', 'Final'),
  (r'tag', 'Tag'),
  (r'vamp', 'Vamp'),
  (r'break ?down|break', 'Break'),
  (r'turnaround|virada', 'Virada'),
];

const Map<String, int> kNumberWords = {
  'um': 1, 'uma': 1, 'one': 1, 'primeiro': 1, 'primeira': 1, 'first': 1,
  'dois': 2, 'duas': 2, 'two': 2, 'segundo': 2, 'segunda': 2, 'second': 2,
  'tres': 3, 'three': 3, 'terceiro': 3, 'terceira': 3, 'third': 3,
  'quatro': 4, 'four': 4, 'quarto': 4, 'quarta': 4, 'fourth': 4,
  'cinco': 5, 'five': 5, 'seis': 6, 'six': 6, 'sete': 7, 'seven': 7, 'oito': 8, 'eight': 8,
};

String plainWords(String text) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüç';
  const to = 'aaaaaeeeeiiiiooooouuuuc';
  final b = StringBuffer();
  for (final ch in text.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

/// Dá sentido ao texto que o reconhecimento ouviu numa fala (R3).
CueLabel classifyCue(String text) {
  final t = plainWords(text);
  if (t.isEmpty) return const CueLabel(CueKind.unknown);
  for (final (pattern, name) in kSectionWords) {
    final m = RegExp('\\b(?:$pattern)\\b').firstMatch(t);
    if (m == null) continue;
    final after = t.substring(m.end).trim().split(' ');
    int? n;
    if (after.isNotEmpty && after.first.isNotEmpty) {
      n = int.tryParse(after.first) ?? kNumberWords[after.first];
    }
    return CueLabel(CueKind.section, n == null ? name : '$name $n');
  }
  if (RegExp(r'\b(again|de novo|denovo|mais uma vez|repete|repeat)\b').hasMatch(t)) {
    return const CueLabel(CueKind.again);
  }
  final words = t.split(' ');
  if (words.every((w) => int.tryParse(w) != null || kNumberWords.containsKey(w))) {
    return const CueLabel(CueKind.count);
  }
  return const CueLabel(CueKind.unknown);
}

/// Uma seção proposta, que a pessoa revisa antes de aplicar.
class SuggestedSection {
  SuggestedSection({required this.name, required this.startBar, this.cue, this.heard});

  String name;

  /// Compasso onde começa, a partir de 0 (o compasso 1 da cifra começa em `inicio`).
  int startBar;

  /// A fala de onde veio; nula na Intro que o app põe quando a primeira fala vem depois do
  /// compasso 1.
  final GuideCue? cue;

  /// O texto que o reconhecimento ouviu (nulo sem reconhecimento).
  final String? heard;

  /// Marcada para entrar na cifra.
  bool include = true;
}

/// Compasso onde começa a seção anunciada por [cue] (R4): a guia fala no compasso de antes, então
/// a seção começa na primeira barra de compasso depois da fala. Uma fala que começa colada numa
/// barra (até 10% do compasso depois) conta como dita naquele compasso; o fim da fala pode passar
/// 15% do compasso da barra.
int cueStartBar(GuideCue cue, {required double bpm, required int beatsPerBar, required double startSeconds}) {
  final bar = beatsPerBar * 60.0 / bpm;
  final byOnset = ((cue.start - startSeconds) / bar + 0.10).ceil();
  final byEnd = ((cue.end - startSeconds) / bar - 0.15).ceil();
  return math.max(0, math.max(byOnset, byEnd));
}

/// Total de compassos inteiros da música (uma sobra de menos de 1/4 de compasso não conta).
int totalBars(double songSeconds, {required double bpm, required int beatsPerBar, required double startSeconds}) {
  final bar = beatsPerBar * 60.0 / bpm;
  final bars = (songSeconds - startSeconds) / bar;
  if (bars <= 0) return 0;
  return bars - bars.floor() < 0.25 ? bars.floor() : bars.ceil();
}

/// Monta as seções propostas a partir das falas e do texto de cada uma (nulo = sem
/// reconhecimento) (R4, R5). Contagens são ignoradas; "de novo" repete o nome anterior; fala sem
/// nome reconhecido vira "Seção N" para a pessoa nomear.
List<SuggestedSection> suggestSections(
  List<GuideCue> cues,
  List<String?> heard, {
  required double bpm,
  required int beatsPerBar,
  required double startSeconds,
}) {
  final out = <SuggestedSection>[];
  var unnamed = 0;
  for (var i = 0; i < cues.length; i++) {
    final text = i < heard.length ? heard[i] : null;
    final label = text == null ? const CueLabel(CueKind.unknown) : classifyCue(text);
    if (label.kind == CueKind.count) continue;
    final bar = cueStartBar(cues[i], bpm: bpm, beatsPerBar: beatsPerBar, startSeconds: startSeconds);
    String name;
    switch (label.kind) {
      case CueKind.section:
        name = label.name!;
      case CueKind.again:
        name = out.isEmpty ? 'Seção ${++unnamed}' : out.last.name;
      case CueKind.count:
      case CueKind.unknown:
        name = 'Seção ${++unnamed}';
    }
    // Duas falas no mesmo compasso (ex.: "Refrão... de novo"): fica a primeira com nome.
    if (out.isNotEmpty && out.last.startBar == bar) {
      if (out.last.name.startsWith('Seção ') && label.kind == CueKind.section) out.last.name = name;
      continue;
    }
    out.add(SuggestedSection(name: name, startBar: bar, cue: cues[i], heard: text));
  }
  if (out.isEmpty || out.first.startBar > 0) {
    out.insert(0, SuggestedSection(name: 'Intro', startBar: 0));
  }
  return out;
}

/// Aplica as seções marcadas à cifra (R6): cada seção ganha os compassos até a próxima (a
/// última, até o fim da música). Uma seção com o mesmo nome e o mesmo tamanho de uma da cifra
/// atual traz os acordes e a letra dela; com outro tamanho, traz os acordes que couberem; as
/// demais vêm com compassos sem acorde. Seções seguidas iguais viram uma só com repetição (xN).
/// BPM, compasso, início e tom não mudam.
ChordChart applySuggestions(ChordChart chart, List<SuggestedSection> suggestions, {required int songBars}) {
  final chosen = [for (final s in suggestions) if (s.include) s]..sort((a, b) => a.startBar.compareTo(b.startBar));
  final old = <String, Section>{};
  for (final s in chart.sections) {
    final def = chart.definitionOf(s);
    if (!def.isReference) old.putIfAbsent(s.name, () => def);
  }
  final result = <Section>[];
  for (var i = 0; i < chosen.length; i++) {
    final start = i == 0 ? 0 : chosen[i].startBar;
    final end = i + 1 < chosen.length ? chosen[i + 1].startBar : math.max(songBars, chosen[i].startBar + 1);
    final n = end - start;
    if (n <= 0) continue;
    final name = chosen[i].name.trim().isEmpty ? 'Seção ${i + 1}' : chosen[i].name.trim();
    final prev = result.isEmpty ? null : result.last;
    if (prev != null && prev.name == name && _barCount(prev, result) == n) {
      prev.repeat++;
      continue;
    }
    result.add(_sectionFrom(name, n, old[name], chart.beatsPerBar));
  }
  return ChordChart(
    format: chart.format,
    key: chart.key,
    bpm: chart.bpm,
    beatsPerBar: chart.beatsPerBar,
    beatUnit: chart.beatUnit,
    startSeconds: chart.startSeconds,
    sections: result,
  );
}

int _barCount(Section s, List<Section> all) {
  if (!s.isReference) return s.bars.length;
  for (final d in all) {
    if (d.name == s.name && !d.isReference) return d.bars.length;
  }
  return 0;
}

Section _sectionFrom(String name, int bars, Section? old, int beatsPerBar) {
  if (old != null && old.bars.length == bars) {
    final lines = [for (final l in old.lines) ChordLine([for (final b in l.bars) b.copy()], lyric: l.lyric)];
    // `%` no primeiro compasso repetiria o compasso da seção de antes, que agora é outra.
    if (lines.isNotEmpty && lines.first.bars.isNotEmpty) lines.first.bars.first.repeatPrevious = false;
    return Section(name, leadLyric: old.leadLyric, lines: lines);
  }
  final source = old?.bars ?? const <Bar>[];
  final all = [
    for (var i = 0; i < bars; i++) i < source.length ? (source[i].copy()..repeatPrevious = false) : Bar([ChordSlot(null)]),
  ];
  final lines = <ChordLine>[];
  for (var i = 0; i < all.length; i += 4) {
    lines.add(ChordLine(all.sublist(i, math.min(i + 4, all.length))));
  }
  return Section(name, lines: lines);
}

/// Junta as falas num só áudio para o reconhecimento: cada fala com 0,3 s de folga antes e
/// depois, até [maxSeconds] (o Whisper ouve 30 s por vez).
Float32List cueAudio(Float32List samples, GuideCue cue, {int rate = kGuideRate, double pad = 0.3, double maxSeconds = 8}) {
  final a = math.max(0, ((cue.start - pad) * rate).floor());
  final b = math.min(samples.length, ((math.min(cue.end, cue.start + maxSeconds) + pad) * rate).ceil());
  return Float32List.sublistView(samples, a, math.max(a, b));
}
