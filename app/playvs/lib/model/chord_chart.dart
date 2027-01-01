// Arquivo de cifra do playvs (spec 0004, "Arquivo de cifra"): leitura, gravação, linha do tempo
// e transposição. Formato provisório do app; o .playvs v1 (fase 2) decide o definitivo.

import 'tempo_map.dart';

/// Erro de formato, com a linha (a partir de 1) e o motivo.
class ChordChartError implements Exception {
  ChordChartError(this.line, this.message);
  final int line;
  final String message;
  @override
  String toString() => 'Linha $line: $message';
}

/// Um acorde dentro de um compasso. [chord] nulo é "sem acorde" (`-`).
class ChordSlot {
  ChordSlot(this.chord, {this.beats});
  String? chord;

  /// Tempos pedidos com `C:3`; nulo divide o compasso igualmente.
  double? beats;

  ChordSlot copy() => ChordSlot(chord, beats: beats);

  String format() {
    final name = chord ?? '-';
    final b = beats;
    if (b == null) return name;
    return '$name:${b == b.roundToDouble() ? b.toInt() : b}';
  }
}

class Bar {
  Bar(this.slots, {this.repeatPrevious = false});
  List<ChordSlot> slots;

  /// Escrito como `%`: os slots já trazem a cópia do compasso anterior.
  bool repeatPrevious;

  Bar copy() => Bar([for (final s in slots) s.copy()], repeatPrevious: repeatPrevious);

  /// Duração de cada acorde em tempos, para um compasso de [beatsPerBar].
  List<double> beatLengths(int beatsPerBar) {
    if (slots.isEmpty) return const [];
    final fixed = slots.where((s) => s.beats != null).fold<double>(0, (a, s) => a + s.beats!);
    final free = slots.where((s) => s.beats == null).length;
    final each = free == 0 ? 0.0 : (beatsPerBar - fixed) / free;
    return [for (final s in slots) s.beats ?? each];
  }
}

/// Uma linha de acordes, com a letra cantada nela.
class ChordLine {
  ChordLine(this.bars, {this.lyric});
  List<Bar> bars;
  String? lyric;
}

class Section {
  Section(this.name, {this.repeat = 1, List<ChordLine>? lines, this.leadLyric})
      : lines = lines ?? <ChordLine>[];
  String name;
  int repeat;
  List<ChordLine> lines;

  /// Letra escrita antes da primeira linha de acordes: fica no primeiro compasso.
  String? leadLyric;

  /// Seção sem compassos que repete outra de mesmo nome definida antes.
  bool get isReference => lines.isEmpty && leadLyric == null;

  List<Bar> get bars => [for (final l in lines) ...l.bars];
}

/// Acorde posicionado na linha do tempo, em tempos a partir do primeiro compasso.
class TimedChord {
  TimedChord(this.chord, this.startBeat, this.beats, this.sectionIndex, this.barIndex);
  final String? chord;
  final double startBeat;
  final double beats;
  final int sectionIndex; // índice em ChordChart.timeline().sections
  final int barIndex; // compasso na música, a partir de 0
  double get endBeat => startBeat + beats;
}

class TimedSection {
  TimedSection(this.name, this.startBeat, this.endBeat);
  final String name;
  final double startBeat;
  final double endBeat;
}

class TimedLyric {
  TimedLyric(this.text, this.startBeat, this.barIndex);
  final String text;
  final double startBeat;
  final int barIndex;
}

class ChordTimeline {
  ChordTimeline(this.chords, this.sections, this.lyrics, this.totalBeats);
  final List<TimedChord> chords;
  final List<TimedSection> sections;
  final List<TimedLyric> lyrics;
  final double totalBeats;
}

class ChordChart {
  ChordChart({
    this.format = 1,
    this.key,
    required this.bpm,
    this.beatsPerBar = 4,
    this.beatUnit = 4,
    this.startSeconds = 0,
    List<Section>? sections,
  }) : sections = sections ?? <Section>[];

  static const int currentFormat = 1;

  int format;
  String? key;
  double bpm;
  int beatsPerBar;
  int beatUnit;
  double startSeconds;

  /// Na ordem em que tocam. Uma seção de referência usa os compassos da primeira de mesmo nome.
  List<Section> sections;

  /// Mudanças de BPM (spec 0014), ordenadas por compasso. Vêm dos dados da música (unifyTiming).
  List<TempoChange> tempoChanges = const [];

  /// Segundos por tempo no BPM inicial; com [tempoChanges] use [beatToSeconds].
  double get secondsPerBeat => 60.0 / bpm;

  double beatToSeconds(double beat) {
    var t = startSeconds;
    var from = 0.0;
    var spb = secondsPerBeat;
    for (final c in tempoChanges) {
      final at = c.bar * beatsPerBar.toDouble();
      if (beat <= at) break;
      t += (at - from) * spb;
      from = at;
      spb = 60.0 / c.bpm;
    }
    return t + (beat - from) * spb;
  }

  double secondsToBeat(double seconds) {
    var t = startSeconds;
    var from = 0.0;
    var spb = secondsPerBeat;
    for (final c in tempoChanges) {
      final at = c.bar * beatsPerBar.toDouble();
      final end = t + (at - from) * spb;
      if (seconds <= end) break;
      t = end;
      from = at;
      spb = 60.0 / c.bpm;
    }
    return from + (seconds - t) / spb;
  }

  /// BPM em vigor no tempo [beat].
  double bpmAtBeat(double beat) {
    var v = bpm;
    for (final c in tempoChanges) {
      if (beat < c.bar * beatsPerBar.toDouble()) break;
      v = c.bpm;
    }
    return v;
  }

  /// A seção que define os compassos de [s] (ela mesma, ou a primeira de mesmo nome com compassos).
  Section definitionOf(Section s) {
    if (!s.isReference) return s;
    for (final d in sections) {
      if (d.name == s.name && !d.isReference) return d;
    }
    return s;
  }

  ChordTimeline timeline() {
    final chords = <TimedChord>[];
    final spans = <TimedSection>[];
    final lyrics = <TimedLyric>[];
    var beat = 0.0;
    var bar = 0;
    for (final entry in sections) {
      final def = definitionOf(entry);
      for (var r = 0; r < entry.repeat; r++) {
        final start = beat;
        final sectionIndex = spans.length;
        if (def.leadLyric != null) lyrics.add(TimedLyric(def.leadLyric!, beat, bar));
        for (final line in def.lines) {
          if (line.lyric != null) lyrics.add(TimedLyric(line.lyric!, beat, bar));
          for (final b in line.bars) {
            final lengths = b.beatLengths(beatsPerBar);
            var at = beat;
            for (var i = 0; i < b.slots.length; i++) {
              chords.add(TimedChord(b.slots[i].chord, at, lengths[i], sectionIndex, bar));
              at += lengths[i];
            }
            beat += beatsPerBar;
            bar++;
          }
        }
        spans.add(TimedSection(r == 0 ? entry.name : '${entry.name} (${r + 1})', start, beat));
      }
    }
    return ChordTimeline(chords, spans, lyrics, beat);
  }

  // ---------------------------------------------------------------- marcação no tempo (R21)

  int get totalBars => (timeline().totalBeats / beatsPerBar).round();

  /// Compasso (a partir de 0) cujo começo fica mais perto de [seconds]. Pode ser negativo (antes
  /// do início) ou passar do fim da cifra.
  int barNearest(double seconds) => (secondsToBeat(seconds) / beatsPerBar).round();

  /// Segundos em que começa o compasso [bar].
  double barStartSeconds(int bar) => beatToSeconds(bar * beatsPerBar.toDouble());

  /// Onde começa (em compassos) a primeira vez que a seção [entryIndex] toca.
  int barOfEntry(int entryIndex) {
    var bar = 0;
    for (var i = 0; i < entryIndex && i < sections.length; i++) {
      bar += definitionOf(sections[i]).bars.length * sections[i].repeat;
    }
    return bar;
  }

  /// Seção (índice em [sections]) que toca no compasso [bar], ou -1 fora da cifra.
  int entryAtBar(int bar) {
    if (bar < 0) return -1;
    var at = 0;
    for (var i = 0; i < sections.length; i++) {
      final n = definitionOf(sections[i]).bars.length * sections[i].repeat;
      if (bar < at + n) return i;
      at += n;
    }
    return -1;
  }

  /// Começa uma seção [name] no compasso [bar] (Montagem: "Marcar seção aqui").
  ///
  /// - No meio de uma seção: ela é cortada ali, e os compassos dali em diante vão para a nova.
  /// - Depois do fim da cifra: completa com compassos vazios até ali e a nova ganha 4 vazios.
  /// - Numa seção que repete outra (ou ×2): recusa, porque cortar mudaria a outra também.
  ///
  /// Devolve o índice da seção nova em [sections], ou lança [ChordChartError] com o motivo.
  int startSectionAt(int bar, String name) {
    if (bar < 0) {
      throw ChordChartError(0, 'esse ponto fica antes do 1º compasso; ajuste o início da música');
    }
    List<Bar> empty(int n) => [for (var i = 0; i < n; i++) Bar([ChordSlot(null)])];
    List<ChordLine> linesOf(List<Bar> bars) => [
          for (var i = 0; i < bars.length; i += 4) ChordLine(bars.sublist(i, i + 4 > bars.length ? bars.length : i + 4))
        ];
    final total = totalBars;
    if (bar >= total) {
      final gap = bar - total;
      if (gap > 0) {
        final last = sections.isEmpty ? null : sections.last;
        if (last != null && !last.isReference && last.repeat == 1 && last.lines.isNotEmpty) {
          last.lines.addAll(linesOf(empty(gap)));
        } else {
          sections.add(Section(sections.isEmpty ? 'Intro' : 'Instrumental', lines: linesOf(empty(gap))));
        }
      }
      sections.add(Section(name, lines: linesOf(empty(4))));
      _fillFromSameNamed(sections.length - 1);
      return sections.length - 1;
    }
    final e = entryAtBar(bar);
    final entry = sections[e];
    final offset = bar - barOfEntry(e);
    if (offset == 0) {
      throw ChordChartError(0, 'a seção "${entry.name}" já começa nesse compasso');
    }
    if (entry.isReference || entry.repeat > 1) {
      throw ChordChartError(
          0, 'esse compasso fica dentro de "${entry.name}", que se repete; separe a repetição antes de cortar');
    }
    if (sections.any((s) => s != entry && s.isReference && s.name == entry.name)) {
      throw ChordChartError(0, 'outra seção repete "${entry.name}"; cortar mudaria as duas');
    }
    // Corta a linha que contém o compasso; a letra dela fica na primeira parte.
    final before = <ChordLine>[];
    final after = <ChordLine>[];
    var at = 0;
    for (final line in entry.lines) {
      final n = line.bars.length;
      if (at + n <= offset) {
        before.add(line);
      } else if (at >= offset) {
        after.add(line);
      } else {
        final k = offset - at;
        before.add(ChordLine(line.bars.sublist(0, k), lyric: line.lyric));
        after.add(ChordLine(line.bars.sublist(k)));
      }
      at += n;
    }
    entry.lines = before;
    sections.insert(e + 1, Section(name, lines: after));
    _fillFromSameNamed(e + 1);
    return e + 1;
  }

  /// A música já tem a seção "Contagem" como 1ª seção (spec 0020, R3b)?
  bool get hasCountSection =>
      sections.length > 1 && !sections.first.isReference && sections.first.name.trim().toLowerCase().replaceAll('ç', 'c').replaceAll('ã', 'a') == 'contagem';

  /// Cria a seção "Contagem" no começo, de [seconds] até o 1º compasso de hoje, em compassos inteiros
  /// (o ponto vai para o compasso mais perto). O "Início do 1º compasso" recua para o começo dela e
  /// as mudanças de BPM avançam o mesmo tanto de compassos, então as outras seções, a cifra e as letras
  /// ficam no mesmo ponto do áudio. Devolve o número de compassos criados.
  int addCountSection(double seconds) {
    if (hasCountSection) throw ChordChartError(0, 'já existe a seção Contagem; tire-a antes para mudar o ponto');
    if (sections.isEmpty) throw ChordChartError(0, 'crie as seções antes da Contagem');
    final bar = beatsPerBar * 60.0 / bpm;
    var n = ((startSeconds - seconds) / bar).round();
    if (n < 1) throw ChordChartError(0, 'escolha um ponto antes do compasso 1 (${startSeconds.toStringAsFixed(1)} s)');
    final room = (startSeconds / bar + 1e-9).floor();
    if (room < 1) throw ChordChartError(0, 'não há áudio antes do compasso 1 para a Contagem');
    if (n > room) n = room;
    final bars = [for (var i = 0; i < n; i++) Bar([ChordSlot(null)])];
    sections.insert(
        0, Section('Contagem', lines: [for (var i = 0; i < bars.length; i += 4) ChordLine(bars.sublist(i, i + 4 > n ? n : i + 4))]));
    tempoChanges = [for (final t in tempoChanges) TempoChange(t.bar + n, t.bpm)];
    startSeconds = ((startSeconds - n * bar) * 1000).round() / 1000;
    return n;
  }

  /// Tira a seção "Contagem" e devolve o "Início do 1º compasso" para onde estava antes dela.
  /// Devolve quantos compassos ela tinha.
  int removeCountSection() {
    if (!hasCountSection) throw ChordChartError(0, 'não há seção Contagem');
    final n = sections.first.bars.length;
    final newStart = ((barStartSeconds(n)) * 1000).round() / 1000;
    sections.removeAt(0);
    tempoChanges = [
      for (final t in tempoChanges)
        if (t.bar - n > 0) TempoChange(t.bar - n, t.bpm)
    ];
    startSeconds = newStart;
    return n;
  }

  /// Tira a marca de início da seção que começa em [bar]: os compassos dela passam para o fim da
  /// seção anterior. Devolve o índice da seção anterior, ou lança [ChordChartError].
  int removeSectionStartAt(int bar) {
    final e = entryAtBar(bar);
    if (e < 0) throw ChordChartError(0, 'não há seção nesse compasso');
    if (barOfEntry(e) != bar) throw ChordChartError(0, 'nenhuma seção começa nesse compasso');
    if (e == 0) throw ChordChartError(0, 'é a primeira seção; não há anterior para receber os compassos');
    final entry = sections[e];
    final prev = sections[e - 1];
    if (entry.isReference || entry.repeat > 1 || prev.isReference || prev.repeat > 1) {
      throw ChordChartError(0, 'uma das seções se repete; junte-as manualmente');
    }
    if (sections.any((s) => s != entry && s.isReference && s.name == entry.name)) {
      throw ChordChartError(0, 'outra seção repete "${entry.name}"; tirar a marca mudaria as duas');
    }
    prev.lines.addAll(entry.lines);
    sections.removeAt(e);
    return e - 1;
  }

  // ---------------------------------------------------------------- seções de mesmo nome (R26, R31)

  static const _plain = {
    'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', //
    'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i', 'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', //
    'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ç': 'c', 'ñ': 'n',
  };

  /// Nome para comparar seções: sem diferença de maiúsculas, acentos, espaços e hífen ("refrao" =
  /// "Refrão", "Pre refrao" = "Pré-Refrão"; spec 0009, R3).
  static String sameNameKey(String name) {
    final lower = name.toLowerCase().replaceAll(RegExp('[-\u2010-\u2015]'), ' ').trim().replaceAll(RegExp(r'\s+'), ' ');
    return lower.split('').map((ch) => _plain[ch] ?? ch).join();
  }

  /// Seções com compassos próprios e o mesmo nome da seção [entry], sem a que define [entry].
  List<Section> _sameNamed(int entry) {
    final def = definitionOf(sections[entry]);
    final k = sameNameKey(def.name);
    return [
      for (final s in sections)
        if (!identical(s, def) && !s.isReference && sameNameKey(s.name) == k) s
    ];
  }

  /// Quantas outras seções de mesmo nome recebem os acordes de [entry] (R31).
  int sameNamedCount(int entry) => _sameNamed(entry).length;

  static bool _emptyBar(Bar b) => b.slots.every((s) => s.chord == null);

  static bool _sameChords(Bar a, Bar b) {
    if (a.slots.length != b.slots.length) return false;
    for (var i = 0; i < a.slots.length; i++) {
      if (a.slots[i].chord != b.slots[i].chord || a.slots[i].beats != b.slots[i].beats) return false;
    }
    return true;
  }

  /// Compasso [index] (contando todas as linhas) de [s], ou nulo se ela não tem tantos.
  static Bar? _barAt(Section s, int index) {
    var at = index;
    for (final l in s.lines) {
      if (at < l.bars.length) return at < 0 ? null : l.bars[at];
      at -= l.bars.length;
    }
    return null;
  }

  static void _putBar(Section s, int index, Bar bar) {
    var at = index;
    for (final l in s.lines) {
      if (at < l.bars.length) {
        l.bars[at] = bar;
        return;
      }
      at -= l.bars.length;
    }
    throw RangeError.index(index, s.bars, 'compasso');
  }

  static Bar _loose(Bar b) => b.copy()..repeatPrevious = false;

  /// Troca o compasso [index] da seção [entry] (na que ela repete, se for repetição) e leva a
  /// troca ao mesmo compasso das outras seções de mesmo nome onde ele está vazio (R31). A primeira
  /// seção do nome é o modelo: a troca nela muda também onde o compasso ainda está igual ao de
  /// antes; trocar numa das outras deixa as outras como estão (é a edição separada). Devolve
  /// quantas outras seções mudaram.
  int setBarChords(int entry, int index, Bar bar) {
    final def = definitionOf(sections[entry]);
    final old = _barAt(def, index);
    if (old == null) throw RangeError.index(index, def.bars, 'compasso');
    _putBar(def, index, bar);
    final key = sameNameKey(def.name);
    final model = sections.firstWhere((s) => !s.isReference && sameNameKey(s.name) == key);
    final isModel = identical(model, def);
    var changed = 0;
    for (final s in _sameNamed(entry)) {
      final t = _barAt(s, index);
      if (t == null || _sameChords(t, bar)) continue;
      if (_emptyBar(t) || (isModel && _sameChords(t, old))) {
        _putBar(s, index, _loose(bar));
        changed++;
      }
    }
    return changed;
  }

  /// "Copiar para as outras": os acordes de [entry], compasso a compasso, vão para as outras
  /// seções de mesmo nome, até onde elas têm compassos; a letra delas fica. Devolve quantas mudaram.
  int copyChordsToSameNamed(int entry) {
    final src = definitionOf(sections[entry]).bars;
    var changed = 0;
    for (final s in _sameNamed(entry)) {
      final n = s.bars.length < src.length ? s.bars.length : src.length;
      for (var i = 0; i < n; i++) {
        _putBar(s, i, _loose(src[i]));
      }
      if (n > 0) changed++;
    }
    return changed;
  }

  /// Seção nova com nome que já tem acordes: os compassos vazios recebem os da primeira de mesmo
  /// nome que tenha algum acorde.
  void _fillFromSameNamed(int entry) {
    final target = sections[entry];
    if (target.isReference) return;
    for (final s in _sameNamed(entry)) {
      final src = s.bars;
      if (src.every(_emptyBar)) continue;
      final mine = target.bars;
      for (var i = 0; i < mine.length && i < src.length; i++) {
        if (_emptyBar(mine[i])) _putBar(target, i, _loose(src[i]));
      }
      return;
    }
  }

  static List<ChordLine> _copyLines(List<ChordLine> lines) => [
        for (final l in lines) ChordLine([for (final b in l.bars) b.copy()], lyric: l.lyric)
      ];

  /// Renomeia a seção [i] sem perder acordes (R26): uma repetição vira cópia solta dos compassos
  /// que repetia; as repetições desta seção passam a ter os compassos na primeira delas.
  void renameSection(int i, String name) {
    final s = sections[i];
    if (s.name == name) return;
    if (s.isReference) {
      final def = definitionOf(s);
      if (!identical(def, s)) {
        s.lines = _copyLines(def.lines);
        s.leadLyric = def.leadLyric;
      }
      s.name = name;
      return;
    }
    final refs = [
      for (final r in sections)
        if (r.isReference && identical(definitionOf(r), s)) r
    ];
    s.name = name;
    if (refs.isEmpty) return;
    final lines = _copyLines(s.lines);
    refs.first
      ..lines = lines
      ..leadLyric = s.leadLyric;
    for (final r in refs.skip(1)) {
      if (!identical(definitionOf(r), refs.first)) {
        r.lines = _copyLines(s.lines);
        r.leadLyric = s.leadLyric;
      }
    }
  }

  // ---------------------------------------------------------------- leitura

  static final RegExp _chordName = RegExp(r'^[A-G](#|b)?[^/\s:|]*(/[A-G](#|b)?)?$');

  static ChordChart parse(String text) {
    final lines = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    int? format;
    String? key;
    double? bpm;
    var beatsPerBar = 4;
    var beatUnit = 4;
    var start = 0.0;
    final sections = <Section>[];
    Section? current;
    ChordLine? lastLine;
    Bar? previousBar;

    for (var n = 0; n < lines.length; n++) {
      final lineNo = n + 1;
      final line = lines[n].trim();
      if (line.isEmpty || line.startsWith('#')) continue;

      if (line.startsWith('[')) {
        final m = RegExp(r'^\[\s*(.+?)(?:\s+x(\d+))?\s*\]$').firstMatch(line);
        if (m == null) throw ChordChartError(lineNo, 'seção mal escrita; use [Nome] ou [Nome x2]');
        final repeat = m.group(2) == null ? 1 : int.parse(m.group(2)!);
        if (repeat < 1 || repeat > 99) throw ChordChartError(lineNo, 'repetição fora de 1 a 99');
        current = Section(m.group(1)!.trim(), repeat: repeat);
        sections.add(current);
        lastLine = null;
        continue;
      }

      if (line.startsWith('>')) {
        if (current == null) throw ChordChartError(lineNo, 'letra antes de qualquer seção');
        final lyric = line.substring(1).trim();
        if (lastLine == null) {
          current.leadLyric = current.leadLyric == null ? lyric : '${current.leadLyric}\n$lyric';
        } else {
          lastLine.lyric = lastLine.lyric == null ? lyric : '${lastLine.lyric}\n$lyric';
        }
        continue;
      }

      if (line.startsWith('|')) {
        if (current == null) throw ChordChartError(lineNo, 'compassos antes de qualquer seção');
        if (!line.endsWith('|')) throw ChordChartError(lineNo, 'a linha de compassos termina com |');
        final cells = line.substring(1, line.length - 1).split('|');
        final bars = <Bar>[];
        for (final cell in cells) {
          final tokens = cell.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
          if (tokens.isEmpty) throw ChordChartError(lineNo, 'compasso vazio; use - para sem acorde');
          if (tokens.length == 1 && tokens.first == '%') {
            if (previousBar == null) throw ChordChartError(lineNo, '% sem compasso anterior');
            final copy = previousBar.copy()..repeatPrevious = true;
            bars.add(copy);
            previousBar = copy;
            continue;
          }
          final slots = <ChordSlot>[];
          for (final t in tokens) {
            final parts = t.split(':');
            if (parts.length > 2) throw ChordChartError(lineNo, 'acorde mal escrito: $t');
            final name = parts[0];
            double? beats;
            if (parts.length == 2) {
              beats = double.tryParse(parts[1]);
              if (beats == null || beats <= 0) throw ChordChartError(lineNo, 'tempos inválidos em $t');
            }
            if (name != '-' && !_chordName.hasMatch(name)) {
              throw ChordChartError(lineNo, 'acorde desconhecido: $name');
            }
            slots.add(ChordSlot(name == '-' ? null : name, beats: beats));
          }
          final fixed = slots.where((s) => s.beats != null).fold<double>(0, (a, s) => a + s.beats!);
          final free = slots.where((s) => s.beats == null).length;
          if (fixed > beatsPerBar + 1e-9 || (free == 0 && (fixed - beatsPerBar).abs() > 1e-9)) {
            throw ChordChartError(lineNo, 'os tempos do compasso somam $fixed, o compasso tem $beatsPerBar');
          }
          final bar = Bar(slots);
          bars.add(bar);
          previousBar = bar;
        }
        lastLine = ChordLine(bars);
        current.lines.add(lastLine);
        continue;
      }

      final colon = line.indexOf(':');
      if (colon <= 0) throw ChordChartError(lineNo, 'linha não reconhecida: $line');
      if (sections.isNotEmpty) throw ChordChartError(lineNo, 'cabeçalho depois das seções');
      final name = line.substring(0, colon).trim().toLowerCase();
      final value = line.substring(colon + 1).trim();
      switch (name) {
        case 'formato':
          format = int.tryParse(value);
          if (format == null) throw ChordChartError(lineNo, 'formato inválido: $value');
          if (format > currentFormat) {
            throw ChordChartError(lineNo, 'formato $format é mais novo que este app (lê até $currentFormat)');
          }
        case 'tom':
          if (value.isNotEmpty && !_chordName.hasMatch(value)) throw ChordChartError(lineNo, 'tom inválido: $value');
          key = value.isEmpty ? null : value;
        case 'bpm':
          bpm = double.tryParse(value.replaceAll(',', '.'));
          if (bpm == null || bpm < 20 || bpm > 400) throw ChordChartError(lineNo, 'bpm fora de 20 a 400: $value');
        case 'compasso':
          final m = RegExp(r'^(\d+)\s*/\s*(4|8)$').firstMatch(value);
          if (m == null) throw ChordChartError(lineNo, 'compasso inválido: $value (use N/4 ou N/8)');
          beatsPerBar = int.parse(m.group(1)!);
          beatUnit = int.parse(m.group(2)!);
          if (beatsPerBar < 1 || beatsPerBar > 16) throw ChordChartError(lineNo, 'compasso fora de 1 a 16 tempos');
        case 'inicio':
        case 'início':
          final v = double.tryParse(value.replaceAll(',', '.'));
          if (v == null || v < 0) throw ChordChartError(lineNo, 'início inválido: $value');
          start = v;
        default:
          // Campos desconhecidos (como titulo) são ignorados.
          break;
      }
    }
    if (bpm == null) throw ChordChartError(1, 'falta o bpm no cabeçalho');
    for (var i = 0; i < sections.length; i++) {
      final s = sections[i];
      if (s.isReference && !sections.take(i).any((d) => d.name == s.name && !d.isReference)) {
        throw ChordChartError(1, 'a seção "${s.name}" não tem compassos nem foi definida antes');
      }
    }
    return ChordChart(
      format: format ?? currentFormat,
      key: key,
      bpm: bpm,
      beatsPerBar: beatsPerBar,
      beatUnit: beatUnit,
      startSeconds: start,
      sections: sections,
    );
  }

  // ---------------------------------------------------------------- gravação

  String write() {
    final b = StringBuffer()..writeln('formato: $currentFormat');
    if (key != null) b.writeln('tom: $key');
    b.writeln('bpm: ${_num(bpm)}');
    b.writeln('compasso: $beatsPerBar/$beatUnit');
    b.writeln('inicio: ${_num(startSeconds)}');
    for (final s in sections) {
      b.writeln();
      b.writeln(s.repeat > 1 ? '[${s.name} x${s.repeat}]' : '[${s.name}]');
      if (s.leadLyric != null) {
        for (final l in s.leadLyric!.split('\n')) {
          b.writeln('> $l');
        }
      }
      for (final line in s.lines) {
        b.write('|');
        for (final bar in line.bars) {
          b.write(bar.repeatPrevious ? ' % |' : ' ${bar.slots.map((x) => x.format()).join(' ')} |');
        }
        b.writeln();
        if (line.lyric != null) {
          for (final l in line.lyric!.split('\n')) {
            b.writeln('> $l');
          }
        }
      }
    }
    return b.toString();
  }

  static String _num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}

// ---------------------------------------------------------------- transposição

const _sharpNames = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];
const _flatNames = ['C', 'Db', 'D', 'Eb', 'E', 'F', 'Gb', 'G', 'Ab', 'A', 'Bb', 'B'];
const _flatKeys = {'F', 'Bb', 'Eb', 'Ab', 'Db', 'Gb', 'Dm', 'Gm', 'Cm', 'Fm', 'Bbm', 'Ebm'};

/// Semitom da nota (0 = C), ou nulo.
int? noteIndex(String note) {
  if (note.isEmpty) return null;
  final base = const {'C': 0, 'D': 2, 'E': 4, 'F': 5, 'G': 7, 'A': 9, 'B': 11}[note[0]];
  if (base == null) return null;
  var i = base;
  if (note.length > 1) {
    if (note[1] == '#') i++;
    if (note[1] == 'b') i--;
  }
  return i % 12;
}

/// Raiz do acorde ("C#m7" -> "C#").
String _rootOf(String chord) {
  if (chord.length > 1 && (chord[1] == '#' || chord[1] == 'b')) return chord.substring(0, 2);
  return chord.substring(0, 1);
}

/// Tonalidade normalizada para a regra de bemóis: "Bbm7" -> "Bbm", "G" -> "G".
String _keyClass(String key) {
  final root = _rootOf(key);
  final minor = key.length > root.length && key[root.length] == 'm' && !key.startsWith('maj', root.length);
  return minor ? '${root}m' : root;
}

/// Quantos semitons separam [fromKey] de [toKey] (0 a 11).
int semitonesBetween(String fromKey, String toKey) {
  final a = noteIndex(_rootOf(fromKey));
  final b = noteIndex(_rootOf(toKey));
  if (a == null || b == null) return 0;
  return (b - a) % 12;
}

/// A tonalidade a que se chega subindo [semitones] de [key], com a grafia da regra.
String transposeKey(String key, int semitones) {
  final root = _rootOf(key);
  final rest = key.substring(root.length);
  final i = ((noteIndex(root) ?? 0) + semitones) % 12;
  final sharp = '${_sharpNames[i]}$rest';
  final flat = '${_flatNames[i]}$rest';
  return _flatKeys.contains(_keyClass(flat)) ? flat : sharp;
}

/// Transpõe o acorde [semitones] para cima, escrevendo com bemóis se [targetKey] pede bemóis
/// (F, Bb, Eb, Ab, Db, Gb e menores relativos), senão com sustenidos.
String transposeChord(String chord, int semitones, {String? targetKey}) {
  final s = ((semitones % 12) + 12) % 12;
  if (s == 0 && targetKey == null) return chord;
  final useFlats = targetKey != null && _flatKeys.contains(_keyClass(targetKey));
  final names = useFlats ? _flatNames : _sharpNames;
  String one(String part) {
    final root = _rootOf(part);
    final i = noteIndex(root);
    if (i == null) return part;
    return '${names[(i + s) % 12]}${part.substring(root.length)}';
  }

  final slash = chord.indexOf('/');
  if (slash < 0) return one(chord);
  return '${one(chord.substring(0, slash))}/${one(chord.substring(slash + 1))}';
}
