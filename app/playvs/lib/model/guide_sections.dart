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

/// Pré-contagem da guia ("1, 2, 3, 4" antes do primeiro compasso), achada pelo ritmo das
/// palavras (R10).
class CountIn {
  CountIn(this.onsets, this.beat);

  /// Começo de cada palavra da contagem, em segundos.
  final List<double> onsets;

  /// Duração do tempo pela cifra (60 / BPM).
  final double beat;

  double get start => onsets.first;

  /// O primeiro compasso começa um tempo depois da última palavra da contagem.
  double get firstBar => onsets.last + beat;
  int get words => onsets.length;
}

/// Acha a pré-contagem nos primeiros [searchSeconds] da guia (R10): a primeira sequência de pelo
/// menos 3 palavras curtas, uma em cada tempo do [bpm] (diferença de até 15% do tempo), sem
/// precisar do reconhecimento de fala. Nula se não houver.
CountIn? detectCountIn(Float32List samples, {required double bpm, int rate = kGuideRate, double searchSeconds = 90}) {
  final n = math.min(samples.length, (searchSeconds * rate).round());
  final words = detectCues(Float32List.sublistView(samples, 0, n), rate: rate, joinGap: 0.05, minLength: 0.06);
  final beat = 60.0 / bpm;
  bool short(GuideCue w) => w.length < beat * 0.9;
  for (var i = 0; i + 2 < words.length; i++) {
    if (!short(words[i])) continue;
    final run = [words[i].start];
    var j = i + 1;
    while (j < words.length && short(words[j]) && ((words[j].start - run.last) - beat).abs() <= beat * 0.15) {
      run.add(words[j].start);
      j++;
    }
    if (run.length >= 3) return CountIn(run, beat);
  }
  return null;
}

/// O que uma fala diz.
enum CueKind { section, again, count, unknown }

class CueLabel {
  const CueLabel(this.kind, [this.name]);
  final CueKind kind;

  /// Nome como foi falado, com o número se a guia disse ("Verso 2", "Verse 2", "Turnaround").
  final String? name;
  @override
  String toString() => 'CueLabel($kind, $name)';
}

/// Palavras de seção que a guia fala (português e inglês), já sem acento, para reconhecer que a
/// fala é uma seção. O nome que vai para a cifra é o que foi falado (R3), não uma tradução.
/// Termos de duas palavras vêm antes dos de uma ("pre chorus" antes de "chorus").
const List<String> _sectionWords = [
  r'pre ?refrao', r'pre ?chorus', r'pre ?coro', r'pos ?refrao', r'post ?chorus', r'turn ?around',
  r'break ?down', r'a ?capp?ella', r'intro', r'introducao', r'introduction', r'refrao', r'chorus',
  r'coro', r'refrain', r'verso', r'verse', r'estrofe', r'ponte', r'bridge', r'interludio',
  r'interlude', r'instrumental', r'solo', r'final', r'ending', r'outro', r'fim', r'finalizacao',
  r'tag', r'vamp', r'break', r'virada', r'build', r'riff', r'coda', r'drop', r'groove', r'rap',
];

/// Grafia dos termos que a guia fala em duas palavras ou com hífen (chave sem acento e junta).
const Map<String, String> _spelling = {
  'prerefrao': 'Pré-refrão',
  'prechorus': 'Pre-Chorus',
  'precoro': 'Pré-coro',
  'posrefrao': 'Pós-refrão',
  'postchorus': 'Post-Chorus',
  'turnaround': 'Turnaround',
  'breakdown': 'Breakdown',
  'acapella': 'A cappella',
  'acappella': 'A cappella',
};

const Map<String, int> _numberWords = {
  'um': 1, 'uma': 1, 'one': 1, 'primeiro': 1, 'primeira': 1, 'first': 1,
  'dois': 2, 'duas': 2, 'two': 2, 'segundo': 2, 'segunda': 2, 'second': 2,
  'tres': 3, 'three': 3, 'terceiro': 3, 'terceira': 3, 'third': 3,
  'quatro': 4, 'four': 4, 'quarto': 4, 'quarta': 4, 'fourth': 4,
  'cinco': 5, 'five': 5, 'seis': 6, 'six': 6, 'sete': 7, 'seven': 7, 'oito': 8, 'eight': 8,
};

String _plain(String text) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüç';
  const to = 'aaaaaeeeeiiiiooooouuuuc';
  final b = StringBuffer();
  for (final ch in text.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

/// As palavras do texto, como foram escritas (letras e números, com acento).
List<String> _words(String text) =>
    [for (final m in RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(text)) m.group(0)!];

String _capitalized(String w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}';

int? _number(String plainWord) => int.tryParse(plainWord) ?? _numberWords[plainWord];

/// Monta o nome a partir das palavras faladas [words] (já recortadas): grafia dos termos
/// compostos, só a primeira palavra com maiúscula e número por extenso em algarismos ("verse two" ->
/// "Verse 2").
String _nameFrom(List<String> words) {
  final plain = [for (final w in words) _plain(w)];
  final out = <String>[];
  var i = 0;
  while (i < words.length) {
    if (i + 1 < words.length && _spelling.containsKey('${plain[i]}${plain[i + 1]}')) {
      out.add(_spelling['${plain[i]}${plain[i + 1]}']!);
      i += 2;
      continue;
    }
    final n = i > 0 ? _number(plain[i]) : null;
    out.add(_spelling[plain[i]] ?? (n != null ? '$n' : (out.isEmpty ? _capitalized(words[i]) : words[i].toLowerCase())));
    i++;
  }
  return out.join(' ');
}

/// Dá sentido ao texto que o reconhecimento ouviu numa fala (R3). Numa seção, o nome é o termo
/// falado (com outras palavras de seção logo depois e o número dito), e o que vier antes
/// ("agora o...") ou depois (a contagem) fica de fora.
CueLabel classifyCue(String text) {
  final words = _words(text);
  final plain = [for (final w in words) _plain(w)];
  if (words.isEmpty) return const CueLabel(CueKind.unknown);
  final joined = plain.join(' ');
  final m = RegExp('\\b(?:${_sectionWords.join('|')})\\b').firstMatch(joined);
  if (m != null) {
    final first = ' '.allMatches(joined.substring(0, m.start)).length;
    var last = first + ' '.allMatches(m.group(0)!).length;
    // Outra palavra de seção logo depois faz parte do nome ("Refrão final"), até 3 palavras.
    final one = RegExp('^(?:${_sectionWords.join('|')})\$');
    while (last + 1 < words.length && last + 1 - first < 3 && one.hasMatch(plain[last + 1])) {
      last++;
    }
    // O número dito depois é do nome ("Verse 2"), a não ser que seja o começo da contagem
    // ("Chorus, one, two, three").
    final countStarts = last + 2 < words.length &&
        _number(plain[last + 1]) == 1 &&
        _number(plain[last + 2]) == 2;
    if (last + 1 < words.length && _number(plain[last + 1]) != null && !countStarts) last++;
    return CueLabel(CueKind.section, _nameFrom(words.sublist(first, last + 1)));
  }
  if (RegExp(r'\b(again|de novo|denovo|mais uma vez|repete|repeat)\b').hasMatch(joined)) {
    return const CueLabel(CueKind.again);
  }
  if (plain.every((w) => _number(w) != null)) return const CueLabel(CueKind.count);
  // Palavra fora da lista: com até 3 palavras, provavelmente é o nome (ex.: "Coral"); mais que
  // isso costuma ser o reconhecimento inventando frase.
  if (words.length <= 3) return CueLabel(CueKind.unknown, _nameFrom(words));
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
/// nome reconhecido usa as palavras ouvidas (até 3) ou vira "Seção N" para a pessoa nomear.
/// Com [countIn], as falas antes do 1º compasso que não dizem uma seção ficam de fora.
List<SuggestedSection> suggestSections(
  List<GuideCue> cues,
  List<String?> heard, {
  required double bpm,
  required int beatsPerBar,
  required double startSeconds,
  CountIn? countIn,
}) {
  final out = <SuggestedSection>[];
  final named = <bool>[]; // a seção de mesmo índice em out veio de uma palavra de seção
  var unnamed = 0;
  for (var i = 0; i < cues.length; i++) {
    final text = i < heard.length ? heard[i] : null;
    final label = text == null ? const CueLabel(CueKind.unknown) : classifyCue(text);
    if (label.kind == CueKind.count) continue;
    // Falas antes do 1º compasso são a contagem (ou conversa), a não ser que digam uma seção.
    if (countIn != null && label.kind != CueKind.section && cues[i].start < countIn.firstBar) {
      continue;
    }
    final bar = cueStartBar(cues[i], bpm: bpm, beatsPerBar: beatsPerBar, startSeconds: startSeconds);
    String name;
    switch (label.kind) {
      case CueKind.section:
        name = label.name!;
      case CueKind.again:
        name = out.isEmpty ? 'Seção ${++unnamed}' : out.last.name;
      case CueKind.count:
      case CueKind.unknown:
        name = label.name ?? 'Seção ${++unnamed}';
    }
    // Duas falas no mesmo compasso (ex.: "Refrão... de novo"): fica a primeira com nome.
    if (out.isNotEmpty && out.last.startBar == bar) {
      if (!named.last && label.kind == CueKind.section) {
        out.last.name = name;
        named[named.length - 1] = true;
      }
      continue;
    }
    out.add(SuggestedSection(name: name, startBar: bar, cue: cues[i], heard: text));
    named.add(label.kind == CueKind.section);
  }
  if (out.isEmpty || out.first.startBar > 0) {
    out.insert(0, SuggestedSection(name: 'Intro', startBar: 0));
    named.insert(0, true);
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
  )..tempoChanges = chart.tempoChanges;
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
