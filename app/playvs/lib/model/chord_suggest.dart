// Acordes pelo áudio (spec 0008): das probabilidades do BTC por quadro para os acordes de cada
// compasso, na grade da cifra, e a aplicação no rascunho. Funções puras, testadas com sinal
// sintético e com quadros montados à mão.
import 'dart:math' as math;
import 'dart:typed_data';

import 'chord_audio.dart';
import 'chord_chart.dart';
import 'chord_model.dart' show kBtcClasses;
import 'tempo_map.dart';

// ------------------------------------------------------------------ vocabulário do BTC

/// Ordem das 14 qualidades do BTC (índice = classe % 14, fundamental = classe ~/ 14).
const List<String> kBtcQualities = [
  'min', 'maj', 'dim', 'aug', 'min6', 'maj6', 'min7', 'minmaj7', 'maj7', '7', 'dim7', 'hdim7', 'sus2', 'sus4',
];

/// Grafia brasileira de cada qualidade (R5).
const Map<String, String> kQualitySuffix = {
  'maj': '', 'min': 'm', 'dim': '°', 'aug': 'aug', 'min6': 'm6', 'maj6': '6', 'min7': 'm7', 'minmaj7': 'm(7M)',
  'maj7': '7M', '7': '7', 'dim7': '°7', 'hdim7': 'm7(b5)', 'sus2': 'sus2', 'sus4': 'sus4',
};

/// Notas de cada qualidade, em semitons da fundamental.
const Map<String, List<int>> kQualityTones = {
  'maj': [0, 4, 7], 'min': [0, 3, 7], 'dim': [0, 3, 6], 'aug': [0, 4, 8], 'min6': [0, 3, 7, 9],
  'maj6': [0, 4, 7, 9], 'min7': [0, 3, 7, 10], 'minmaj7': [0, 3, 7, 11], 'maj7': [0, 4, 7, 11],
  '7': [0, 4, 7, 10], 'dim7': [0, 3, 6, 9], 'hdim7': [0, 3, 6, 10], 'sus2': [0, 2, 7], 'sus4': [0, 5, 7],
};

/// Qualidades que contam como maior; as outras, como menor (spec 0008, "Classes").
const Set<String> _majorFamily = {'maj', 'aug', 'maj6', 'maj7', '7', 'sus2', 'sus4'};

/// Classe agrupada: fundamental × 2 + (menor ? 1 : 0); 24 = sem acorde ("N" e "X" do BTC).
const int kNoChordClass = 24;
const int kGroupedClasses = 25;

int groupedClassOf(int btcClass) {
  if (btcClass >= 168) return kNoChordClass;
  final root = btcClass ~/ 14;
  final q = kBtcQualities[btcClass % 14];
  return root * 2 + (_majorFamily.contains(q) ? 0 : 1);
}

final List<int> _groupOf = [for (var c = 0; c < kBtcClasses; c++) groupedClassOf(c)];

/// Margem para trocar a tríade por outra qualidade (R5): a outra precisa ser 25% mais provável.
const double kQualityMargin = 1.25;

/// Abaixo disso, o compasso é "incerto" (R9): probabilidade média da classe escolhida.
const double kUncertainBelow = 0.5;

// Custos de trocar de acorde, em log-probabilidade (R6).
const double _costBar = 1.0;
const double _costMid = 2.0;
const double _costOther = 3.0;

const List<String> _sharp = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];

// ------------------------------------------------------------------ grade e proposta

class ChordGrid {
  ChordGrid({required this.bpm, required this.beatsPerBar, required this.startSeconds, this.tempoChanges = const []});
  final double bpm;
  final int beatsPerBar;
  final double startSeconds;

  /// Mudanças de BPM (spec 0014), por compasso. Sem elas, a grade seguia o BPM inicial e, depois
  /// da primeira mudança, os compassos caíam fora do áudio e as seções ficavam sem acordes.
  final List<TempoChange> tempoChanges;
  double get beatSeconds => 60.0 / bpm;
  double get barSeconds => beatSeconds * beatsPerBar;
  double beatTime(int beat) {
    var t = startSeconds;
    var from = 0.0;
    var spb = beatSeconds;
    for (final c in tempoChanges) {
      final at = c.bar * beatsPerBar.toDouble();
      if (beat <= at) break;
      t += (at - from) * spb;
      from = at;
      spb = 60.0 / c.bpm;
    }
    return t + (beat - from) * spb;
  }

  /// Duração em segundos do tempo [beat] (conta o BPM em vigor ali).
  double beatLength(int beat) => beatTime(beat + 1) - beatTime(beat);

  /// Compassos inteiros entre o início e [durationSeconds]; sobra de menos de 1/4 não conta.
  int barsUntil(double durationSeconds) {
    if (tempoChanges.isEmpty) {
      final x = (durationSeconds - startSeconds) / barSeconds;
      if (x <= 0) return 0;
      final whole = x.floor();
      return whole + (x - whole >= 0.25 ? 1 : 0);
    }
    var bar = 0;
    while (beatTime((bar + 1) * beatsPerBar) <= durationSeconds && bar < 100000) {
      bar++;
    }
    final a = beatTime(bar * beatsPerBar), b = beatTime((bar + 1) * beatsPerBar);
    return bar + ((durationSeconds - a) / (b - a) >= 0.25 ? 1 : 0);
  }
}

class ProposedBar {
  ProposedBar(this.slots, this.confidence);
  final List<ChordSlot> slots;
  final double confidence;
  bool get uncertain => confidence < kUncertainBelow;
  String format() => slots.map((s) => s.format()).join(' ');
}

/// Uma vez que uma seção toca, com os acordes propostos.
class ProposedSection {
  ProposedSection({
    required this.name,
    required this.entryIndex,
    required this.pass,
    required this.startBar,
    required this.bars,
    this.distinct = false,
    this.isNew = false,
  });

  /// Nome na proposta (com sufixo quando destoa, R7).
  String name;

  /// Índice em ChordChart.sections, ou -1 para seção nova ("Música", "Final").
  final int entryIndex;

  /// Volta dentro de `[X xN]` (0 = primeira).
  final int pass;
  final int startBar;
  final List<ProposedBar> bars;

  /// Destoa das outras de mesmo nome e recebe compassos próprios (R7).
  bool distinct;
  final bool isNew;
}

class ChordProposal {
  ChordProposal({required this.grid, required this.sections, this.key, this.warnings = const [], this.newChart = false});
  final ChordGrid grid;
  final List<ProposedSection> sections;
  final String? key;
  final List<String> warnings;

  /// A música não tinha cifra: a proposta cria uma com a grade detectada (R3).
  final bool newChart;

  int get uncertainBars => sections.fold(0, (a, s) => a + s.bars.where((b) => b.uncertain).length);
  int get totalBars => sections.fold(0, (a, s) => a + s.bars.length);
}

// ------------------------------------------------------------------ decisão

/// Probabilidades das 170 classes por tempo: média dos quadros cujo centro cai no tempo, sem 10%
/// de cada ponta (spec 0008, "Por tempo"). Sem quadro nenhum, "sem acorde".
List<Float64List> beatProbs(ChordFrames fr, ChordGrid grid, int firstBeat, int beats) {
  final out = <Float64List>[];
  const fs = 10.0 / 108;
  for (var j = 0; j < beats; j++) {
    final t0 = grid.beatTime(firstBeat + j);
    final d = grid.beatLength(firstBeat + j);
    final a = t0 + 0.1 * d, b = t0 + 0.9 * d;
    final v = Float64List(kBtcClasses);
    var g0 = (a / fs).ceil(), g1 = (b / fs).floor();
    if (g1 < g0) g0 = g1 = ((t0 + 0.5 * d) / fs).round(); // tempo curto: o quadro mais perto
    var n = 0;
    for (var g = math.max(0, g0); g <= g1 && g < fr.frames; g++) {
      for (var c = 0; c < kBtcClasses; c++) {
        v[c] += fr.probs[g * kBtcClasses + c];
      }
      n++;
    }
    if (n == 0) {
      v[169] = 1;
    } else {
      for (var c = 0; c < kBtcClasses; c++) {
        v[c] /= n;
      }
    }
    out.add(v);
  }
  return out;
}

/// Classe de altura (0 = C) do baixo em cada tempo: a nota mais votada entre os quadros do YIN
/// com nota clara; -1 sem nota.
List<int> beatBass(ChordFrames fr, ChordGrid grid, int firstBeat, int beats) {
  final out = <int>[];
  for (var j = 0; j < beats; j++) {
    final t0 = grid.beatTime(firstBeat + j);
    final d = grid.beatLength(firstBeat + j);
    final votes = List<int>.filled(12, 0);
    final hop = fr.bassHopSeconds;
    // Centro do quadro f: f × hop + 42,7 ms (meia janela).
    final f0 = ((t0 + 0.1 * d - 0.0427) / hop).ceil();
    final f1 = ((t0 + 0.9 * d - 0.0427) / hop).floor();
    for (var f = math.max(0, f0); f <= f1 && f < fr.bassMidi.length; f++) {
      final m = fr.bassMidi[f];
      if (m >= 0) votes[m % 12]++;
    }
    var best = -1, bc = 0;
    for (var pc = 0; pc < 12; pc++) {
      if (votes[pc] > bc) {
        bc = votes[pc];
        best = pc;
      }
    }
    out.add(best);
  }
  return out;
}

Float64List _group25(Float64List p170) {
  final g = Float64List(kGroupedClasses);
  for (var c = 0; c < kBtcClasses; c++) {
    g[_groupOf[c]] += p170[c];
  }
  return g;
}

/// Decide os acordes de [bars] compassos: Viterbi nas 25 classes, no máximo 2 acordes por
/// compasso e troca só em tempo inteiro (R6), qualidade (R5), inversão (R4) e confiança (R9).
List<ProposedBar> decideBars(List<Float64List> probs, List<int> bass, int beatsPerBar, {String? key}) {
  final beats = probs.length;
  final bars = beats ~/ beatsPerBar;
  if (bars == 0) return [];
  final g = [for (final p in probs) _group25(p)];
  const nc = kGroupedClasses;
  // Estados: classe × (já trocou neste compasso ? 1 : 0).
  const ns = nc * 2;
  final score = Float64List(ns)..fillRange(0, ns, double.negativeInfinity);
  final back = List.generate(beats, (_) => Int32List(ns));
  for (var c = 0; c < nc; c++) {
    score[c * 2] = math.log(g[0][c] + 1e-6);
  }
  final mid = beatsPerBar.isEven ? beatsPerBar ~/ 2 : -1;
  for (var j = 1; j < beats; j++) {
    final pos = j % beatsPerBar;
    final next = Float64List(ns)..fillRange(0, ns, double.negativeInfinity);
    final bk = back[j];
    var bestPrev = 0;
    for (var s = 1; s < ns; s++) {
      if (score[s] > score[bestPrev]) bestPrev = s;
    }
    for (var c = 0; c < nc; c++) {
      final e = math.log(g[j][c] + 1e-6);
      if (pos == 0) {
        // Barra de compasso: o "já trocou" volta a 0; trocar custa pouco.
        final stay = math.max(score[c * 2], score[c * 2 + 1]);
        final stayFrom = score[c * 2] >= score[c * 2 + 1] ? c * 2 : c * 2 + 1;
        final change = score[bestPrev] - _costBar;
        if (stay >= change || bestPrev ~/ 2 == c) {
          next[c * 2] = stay + e;
          bk[c * 2] = stayFrom;
        } else {
          next[c * 2] = change + e;
          bk[c * 2] = bestPrev;
        }
      } else {
        // Dentro do compasso: fica, ou troca uma vez só.
        for (final f in [0, 1]) {
          final s = c * 2 + f;
          if (score[s] > next[s]) {
            next[s] = score[s];
            bk[s] = s;
          }
        }
        final cost = pos == mid ? _costMid : _costOther;
        for (var c2 = 0; c2 < nc; c2++) {
          if (c2 == c) continue;
          final v = score[c2 * 2] - cost;
          if (v > next[c * 2 + 1]) {
            next[c * 2 + 1] = v;
            bk[c * 2 + 1] = c2 * 2;
          }
        }
        next[c * 2] += e;
        next[c * 2 + 1] += e;
      }
    }
    score.setAll(0, next);
  }
  var s = 0;
  for (var k = 1; k < ns; k++) {
    if (score[k] > score[s]) s = k;
  }
  final cls = List<int>.filled(beats, 0);
  for (var j = beats - 1; j >= 0; j--) {
    cls[j] = s ~/ 2;
    if (j > 0) s = back[j][s];
  }
  final out = <ProposedBar>[];
  for (var b = 0; b < bars; b++) {
    final o = b * beatsPerBar;
    // Trechos (no máximo 2) do compasso.
    final segs = <(int, int, int)>[]; // (classe, início, tamanho) em tempos do compasso
    for (var k = 0; k < beatsPerBar; k++) {
      final c = cls[o + k];
      if (segs.isNotEmpty && segs.last.$1 == c) {
        segs[segs.length - 1] = (c, segs.last.$2, segs.last.$3 + 1);
      } else {
        segs.add((c, k, 1));
      }
    }
    var conf = 0.0;
    for (var k = 0; k < beatsPerBar; k++) {
      conf += g[o + k][cls[o + k]];
    }
    conf /= beatsPerBar;
    final names = [
      for (final sg in segs)
        _chordName(sg.$1, [for (var k = 0; k < sg.$3; k++) probs[o + sg.$2 + k]], [for (var k = 0; k < sg.$3; k++) bass.isEmpty ? -1 : bass[o + sg.$2 + k]], key),
    ];
    // Trechos que viraram o mesmo nome juntam.
    final slots = <ChordSlot>[];
    final lens = <int>[];
    for (var i = 0; i < segs.length; i++) {
      if (slots.isNotEmpty && slots.last.chord == names[i]) {
        lens[lens.length - 1] += segs[i].$3;
      } else {
        slots.add(ChordSlot(names[i]));
        lens.add(segs[i].$3);
      }
    }
    if (slots.length == 2 && lens[0] != lens[1]) {
      slots[0].beats = lens[0].toDouble();
      slots[1].beats = lens[1].toDouble();
    }
    out.add(ProposedBar(slots, conf));
  }
  return out;
}

/// Nome do acorde de um trecho: qualidade dentro da classe (R5), inversão pelo baixo (R4) e a
/// grafia do tom (R8). Nulo é "sem acorde".
String? _chordName(int cls, List<Float64List> probs, List<int> bass, String? key) {
  if (cls == kNoChordClass) return null;
  final root = cls ~/ 2;
  final minor = cls.isOdd;
  final sum = Float64List(14);
  for (final p in probs) {
    for (var q = 0; q < 14; q++) {
      sum[q] += p[root * 14 + q];
    }
  }
  final triad = minor ? 0 : 1;
  var best = triad;
  for (var q = 0; q < 14; q++) {
    final fam = _majorFamily.contains(kBtcQualities[q]);
    if (fam == minor || q == triad) continue;
    if (sum[q] > sum[best] && sum[q] >= kQualityMargin * sum[triad]) best = q;
  }
  final quality = kBtcQualities[best];
  var name = '${_sharp[root]}${kQualitySuffix[quality]}';
  // Inversão: nota do acorde que não é a fundamental, em mais da metade do trecho e em ≥ 2 tempos.
  final votes = List<int>.filled(12, 0);
  for (final b in bass) {
    if (b >= 0) votes[b]++;
  }
  var bp = -1, bc = 0;
  for (var pc = 0; pc < 12; pc++) {
    if (votes[pc] > bc) {
      bc = votes[pc];
      bp = pc;
    }
  }
  if (bp >= 0 && bp != root && bc * 2 > bass.length && bc >= 2) {
    final rel = (bp - root + 12) % 12;
    if (kQualityTones[quality]!.contains(rel)) name = '$name/${_sharp[bp]}';
  }
  return key == null ? name : transposeChord(name, 0, targetKey: key);
}

// ------------------------------------------------------------------ estrutura da música

class _Occurrence {
  _Occurrence(this.name, this.entryIndex, this.pass, this.startBar, this.nBars, {this.isNew = false});
  final String name;
  final int entryIndex;
  final int pass;
  final int startBar;
  final int nBars;
  final bool isNew;
}

List<_Occurrence> _occurrences(ChordChart? chart, int musicBars) {
  final occ = <_Occurrence>[];
  var bar = 0;
  if (chart != null) {
    for (var i = 0; i < chart.sections.length; i++) {
      final e = chart.sections[i];
      final n = chart.definitionOf(e).bars.length;
      for (var r = 0; r < e.repeat; r++) {
        occ.add(_Occurrence(e.name, i, r, bar, n));
        bar += n;
      }
    }
  }
  if (occ.isEmpty) {
    if (musicBars > 0) occ.add(_Occurrence('Música', -1, 0, 0, musicBars, isNew: true));
  } else if (musicBars > bar) {
    occ.add(_Occurrence('Final', -1, 0, bar, musicBars - bar, isNew: true));
  }
  return occ;
}

/// Monta a proposta da música toda (spec 0008, R3, R7, R11).
ChordProposal suggestChords(ChordFrames fr, ChordGrid grid, {ChordChart? chart, String? key}) {
  final bpb = grid.beatsPerBar;
  final musicBars = grid.barsUntil(fr.durationSeconds);
  final occ = _occurrences(chart, musicBars);
  final probs = <_Occurrence, List<Float64List>>{};
  final bass = <_Occurrence, List<int>>{};
  for (final o in occ) {
    probs[o] = beatProbs(fr, grid, o.startBar * bpb, o.nBars * bpb);
    bass[o] = beatBass(fr, grid, o.startBar * bpb, o.nBars * bpb);
  }
  // Seções de mesmo nome e tamanho: analisadas juntas (R7).
  final groups = <String, List<_Occurrence>>{};
  for (final o in occ) {
    if (o.nBars == 0) continue;
    groups.putIfAbsent('${o.name}\u0000${o.nBars}', () => []).add(o);
  }
  final result = <_Occurrence, ProposedSection>{};
  final suffixCount = <String, int>{};
  for (final grp in groups.values) {
    final first = grp.first;
    final n = first.nBars * bpb;
    // Cada volta é ouvida por si (o tom pode mudar no meio da música). As que concordam com a
    // primeira (metade ou mais dos compassos com a mesma fundamental) somam seus quadros para
    // decidir os acordes da definição; as que destoam, como um refrão um tom acima, ficam com
    // compassos próprios (R7). Pequenas variações não separam a volta.
    final own = {for (final o in grp) o: decideBars(probs[o]!, bass[o]!, bpb, key: key)};
    final cluster = <_Occurrence>[first];
    for (final o in grp.skip(1)) {
      if (_sameEnough(own[o]!, own[first]!)) cluster.add(o);
    }
    final List<ProposedBar> shared;
    if (cluster.length == 1) {
      shared = own[first]!;
    } else {
      final sum = [
        for (var j = 0; j < n; j++)
          Float64List.fromList([for (var c = 0; c < kBtcClasses; c++) cluster.fold(0.0, (a, o) => a + probs[o]![j][c]) / cluster.length]),
      ];
      final bsum = [for (var j = 0; j < n; j++) _mostCommon([for (final o in cluster) bass[o]![j]])];
      shared = decideBars(sum, bsum, bpb, key: key);
    }
    for (final o in grp) {
      var bars = shared;
      var distinct = false;
      // A primeira vez é a definição da seção: ela nunca "destoa", para as outras continuarem
      // repetindo pelo nome.
      if (o != first && !cluster.contains(o)) {
        bars = own[o]!;
        distinct = true;
      }
      var name = o.name;
      if (distinct) {
        final k = (suffixCount[o.name] ?? 1) + 1;
        suffixCount[o.name] = k;
        name = '${o.name} ($k)';
      }
      result[o] = ProposedSection(
        name: name,
        entryIndex: o.entryIndex,
        pass: o.pass,
        startBar: o.startBar,
        bars: [for (final b in bars) ProposedBar([for (final s in b.slots) s.copy()], b.confidence)],
        distinct: distinct,
        isNew: o.isNew,
      );
    }
  }
  return ChordProposal(
    grid: grid,
    key: key,
    sections: [for (final o in occ) if (result[o] != null) result[o]!],
    warnings: fr.warnings,
    newChart: chart == null,
  );
}

/// Metade ou mais dos compassos com a mesma fundamental e maior/menor.
bool _sameEnough(List<ProposedBar> a, List<ProposedBar> b) {
  var same = 0;
  for (var i = 0; i < a.length; i++) {
    if (_rootClass(a[i]) == _rootClass(b[i])) same++;
  }
  return same * 2 >= a.length;
}

int _mostCommon(List<int> v) {
  final c = <int, int>{};
  for (final x in v) {
    if (x >= 0) c[x] = (c[x] ?? 0) + 1;
  }
  if (c.isEmpty) return -1;
  return c.entries.reduce((a, b) => b.value > a.value ? b : a).key;
}

/// Assinatura de um compasso pela fundamental e maior/menor (para comparar ocorrências).
String _rootClass(ProposedBar b) => b.slots.map((s) {
      final c = s.chord;
      if (c == null) return '-';
      final slash = c.indexOf('/');
      final base = slash < 0 ? c : c.substring(0, slash);
      final rootLen = base.length > 1 && (base[1] == '#' || base[1] == 'b') ? 2 : 1;
      final root = noteIndex(base.substring(0, rootLen));
      final rest = base.substring(rootLen);
      final minor = rest.startsWith('m') && !rest.startsWith('maj') || rest.startsWith('°');
      return '$root${minor ? 'm' : ''}';
    }).join(' ');

// ------------------------------------------------------------------ aplicar (R10)

bool _sectionEmpty(Section def) {
  if (def.lines.isEmpty) return true;
  for (final b in def.bars) {
    if (b.repeatPrevious) return false;
    for (final s in b.slots) {
      if (s.chord != null) return false;
    }
  }
  return true;
}

List<ChordLine> _linesOf(List<Bar> bars) => [
      for (var i = 0; i < bars.length; i += 4) ChordLine(bars.sublist(i, math.min(bars.length, i + 4))),
    ];

List<Bar> _barsOf(ProposedSection s, {List<Bar>? previous}) {
  final out = <Bar>[];
  for (var i = 0; i < s.bars.length; i++) {
    final slots = [for (final x in s.bars[i].slots) x.copy()];
    var rep = false;
    if (previous != null && i < previous.length && previous[i].repeatPrevious && out.isNotEmpty) {
      // "%" fica onde o acorde proposto repete o anterior.
      rep = Bar(slots).slots.map((x) => x.format()).join(' ') == out.last.slots.map((x) => x.format()).join(' ');
    }
    out.add(Bar(slots, repeatPrevious: rep));
  }
  return out;
}

/// Troca os acordes de [def] pelos de [bars], mantendo as linhas (e a letra delas).
void _fillInPlace(Section def, List<Bar> bars) {
  var i = 0;
  for (final line in def.lines) {
    for (var k = 0; k < line.bars.length && i < bars.length; k++) {
      line.bars[k] = bars[i++];
    }
  }
}

Section _copySection(Section s, String name, List<Bar> bars) {
  final copy = Section(name, leadLyric: s.leadLyric);
  var i = 0;
  for (final line in s.lines) {
    final lb = <Bar>[];
    for (var k = 0; k < line.bars.length && i < bars.length; k++) {
      lb.add(bars[i++]);
    }
    copy.lines.add(ChordLine(lb, lyric: line.lyric));
  }
  return copy;
}

/// Aplica a proposta numa cópia de [chart] (ou numa cifra nova) e devolve a cópia (R10, R11).
ChordChart applyChordProposal(ChordChart? chart, ChordProposal proposal, {bool replaceAll = false}) {
  final g = proposal.grid;
  final out = chart == null
      ? ChordChart(bpm: g.bpm, beatsPerBar: g.beatsPerBar, startSeconds: g.startSeconds, key: proposal.key)
      : ChordChart.parse(chart.write());
  final byEntry = <int, List<ProposedSection>>{};
  for (final s in proposal.sections) {
    if (s.entryIndex >= 0) byEntry.putIfAbsent(s.entryIndex, () => []).add(s);
  }
  // Definições já preenchidas. Pela própria seção, não pelo nome: duas seções de mesmo nome com
  // compassos próprios (ex.: dois "Refrão") são definições diferentes, e a 2ª ficava sem acordes.
  final done = <Section>{};
  final created = <Section>{}; // referências criadas ao separar uma seção que destoa
  final newSections = <Section>[];
  final original = out.sections;
  // Vazia ou não, decidido antes de preencher: a 1ª entrada preenche a definição das seguintes.
  final emptyByDef = <Section, bool>{
    for (final s in original) out.definitionOf(s): _sectionEmpty(out.definitionOf(s)),
  };
  for (var i = 0; i < original.length; i++) {
    final entry = original[i];
    final props = byEntry[i] ?? const [];
    final def = out.definitionOf(entry);
    final fill = replaceAll || (emptyByDef[def] ?? true);
    // A R7 (seção que destoa) só vale onde os acordes podem mudar (R10).
    final distinct = fill ? props.where((p) => p.distinct).toList() : const <ProposedSection>[];
    void fillDef(ProposedSection p) {
      if (done.contains(def)) return;
      final bars = _barsOf(p, previous: replaceAll ? def.bars : null);
      if (def.lines.isEmpty) {
        def.lines = _linesOf(bars);
      } else {
        _fillInPlace(def, bars);
      }
      done.add(def);
    }

    if (distinct.isEmpty) {
      if (fill && props.isNotEmpty) fillDef(props.first);
      newSections.add(entry);
      continue;
    }
    // Alguma volta destoa: a seção vira uma por volta, a destoante com compassos próprios (R7).
    // A volta 0 de uma definição nunca destoa (suggestChords), então a definição fica na lista.
    final passes = entry.repeat;
    for (var r = 0; r < passes; r++) {
      final p = props.firstWhere((x) => x.pass == r, orElse: () => props.first);
      if (p.distinct) {
        final bars = _barsOf(p);
        final copy = def.lines.isEmpty ? Section(p.name, lines: _linesOf(bars)) : _copySection(def, p.name, bars);
        newSections.add(copy);
      } else {
        fillDef(p);
        if (r == 0 && def == entry) {
          newSections.add(entry..repeat = 1);
        } else {
          final ref = Section(entry.name);
          created.add(ref);
          newSections.add(ref);
        }
      }
    }
  }
  for (final s in proposal.sections.where((s) => s.isNew)) {
    newSections.add(Section(s.name, lines: _linesOf(_barsOf(s))));
  }
  out.sections = _mergeRepeats(newSections, created);
  return out;
}

/// As referências criadas ao separar uma seção voltam a ser `[X xN]` com a volta anterior; as que
/// a pessoa escreveu ficam como estavam (R10).
List<Section> _mergeRepeats(List<Section> list, Set<Section> created) {
  final out = <Section>[];
  for (final s in list) {
    if (out.isNotEmpty && created.contains(s) && out.last.name == s.name) {
      out.last.repeat += s.repeat;
    } else {
      out.add(s);
    }
  }
  return out;
}
