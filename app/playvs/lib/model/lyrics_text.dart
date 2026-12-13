// Letras por seção (spec 0009): o texto no estilo do Holyrics (`[Seção]` e uma linha de letra por
// linha de compassos), escrito a partir da cifra e lido de volta, e o plano de encaixe da letra
// nos compassos. Funções puras: nada aqui usa a rede nem o motor, e nenhum acorde muda.
import 'chord_chart.dart';
import 'chord_paste.dart' show cleanPastedLines;

/// Um `[Nome]` do texto e as linhas de letra dele. `null` é uma linha sem letra (`-`); uma linha
/// com `\n` tem várias linhas cantadas na mesma linha de compassos (` / ` no texto).
class LyricsBlock {
  LyricsBlock(this.name);
  final String name;
  final List<String?> lines = [];
}

class LyricsText {
  final List<LyricsBlock> blocks = [];

  /// Texto antes do primeiro `[Nome]`.
  final List<String> ignored = [];

  /// `[]` sem nome, ignorados com as linhas deles.
  int unnamed = 0;
}

final RegExp _repeatSuffix = RegExp(r'\s+x\s*\d+$', caseSensitive: false);

/// Lê o texto do campo de letras (spec 0009, "Formato do texto").
LyricsText parseLyrics(String text) {
  final out = LyricsText();
  LyricsBlock? block;
  for (final raw in cleanPastedLines(text)) {
    final t = raw.trim();
    if (t.isEmpty) continue;
    if (t.startsWith('[') && t.contains(']')) {
      final close = t.indexOf(']');
      final name = t.substring(1, close).trim().replaceFirst(_repeatSuffix, '').trim();
      block = LyricsBlock(name);
      if (name.isEmpty || RegExp(r'^x\s*\d+$', caseSensitive: false).hasMatch(name)) {
        // `[]` ou `[x2]`: sem nome, o bloco e as linhas dele ficam de fora.
        out.unnamed++;
      } else {
        out.blocks.add(block);
      }
      final rest = t.substring(close + 1).trim();
      if (rest.isNotEmpty) block.lines.add(rest == '-' ? null : _lyricOf(rest));
      continue;
    }
    if (block == null) {
      out.ignored.add(t);
      continue;
    }
    block.lines.add(t == '-' ? null : _lyricOf(t));
  }
  return out;
}

String? _lyricOf(String t) {
  final unescaped = (t.startsWith(r'\[') || t == r'\-') ? t.substring(1) : t;
  return _canon(unescaped.split(' / ').join('\n'));
}

/// A letra sem pedaços vazios nas quebras ("a\n" = "a"); vazia é nula. Assim a ida e volta pelo
/// texto não muda uma letra que só tinha uma quebra sobrando.
String? _canon(String? lyric) {
  if (lyric == null) return null;
  final parts = [for (final p in lyric.split('\n')) p.trim()]..removeWhere((p) => p.isEmpty);
  return parts.isEmpty ? null : parts.join('\n');
}

String _textOf(String? lyric) {
  if (lyric == null) return '-';
  final t = lyric.split('\n').join(' / ');
  return (t.startsWith('[') || t == '-') ? '\\$t' : t;
}

/// A letra de cada linha de compassos da seção, com o `leadLyric` na frente da 1ª (mesmo instante).
List<String?> currentLyrics(Section s) {
  final out = <String?>[for (final l in s.lines) _canon(l.lyric)];
  final lead = _canon(s.leadLyric);
  if (lead != null) {
    if (out.isEmpty) {
      out.add(lead);
    } else {
      out[0] = out[0] == null ? lead : '$lead\n${out[0]}';
    }
  }
  return out;
}

bool _noLyrics(List<String?> lines) => lines.every((l) => l == null);

bool _sameLyrics(List<String?> a, List<String?> b) {
  if (_noLyrics(a) && _noLyrics(b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void _writeBlock(StringBuffer b, Section s) {
  if (b.isNotEmpty) b.writeln();
  b.writeln('[${s.name}]');
  final lines = currentLyrics(s);
  if (_noLyrics(lines)) return;
  for (final l in lines) {
    b.writeln(_textOf(l));
  }
}

/// O texto do campo com a letra atual (R2): na ordem da Estrutura; seções de mesmo nome com a
/// mesma letra aparecem uma vez; as que repetem a primeira (sem compassos próprios) não aparecem.
String writeLyrics(ChordChart c) {
  final b = StringBuffer();
  final groups = <String, List<Section>>{};
  for (final s in c.sections) {
    if (!s.isReference) groups.putIfAbsent(ChordChart.sameNameKey(s.name), () => []).add(s);
  }
  final written = <String>{};
  for (final s in c.sections) {
    if (s.isReference) continue;
    final key = ChordChart.sameNameKey(s.name);
    final group = groups[key]!;
    final uniform = group.every((o) => _sameLyrics(currentLyrics(o), currentLyrics(group.first)));
    if (uniform) {
      if (written.add(key)) _writeBlock(b, s);
    } else {
      _writeBlock(b, s);
    }
  }
  return b.toString();
}

// ------------------------------------------------------------------ plano de encaixe (R3 a R8)

enum FitKind {
  /// A letra é a mesma de agora: nada muda.
  unchanged,

  /// (a) Tantas linhas de letra quanto linhas de compassos.
  same,

  /// (b) Os compassos dividem pelas linhas de letra: reagrupa.
  regroup,

  /// (c) Menos linhas de letra, sem divisão: as últimas linhas ficam sem letra.
  fewer,

  /// (d) Mais linhas de letra, sem divisão: cria linhas com os acordes da última.
  addLines,

  /// `[Nome]` sem linhas: tira a letra.
  clear,
}

class LyricsChange {
  LyricsChange(this.entry, this.name, this.kind, this.lines,
      {required this.bars, required this.barLines, this.gainedBars = 0, this.plays = 1});

  /// Índice em [ChordChart.sections] (sempre uma seção com compassos próprios).
  final int entry;
  final String name;
  final FitKind kind;
  final List<String?> lines;
  final int bars;
  final int barLines;

  /// Compassos que a seção ganha (caso d), em cada vez que toca.
  final int gainedBars;

  /// Quantas vezes a seção toca (repetições e seções que a repetem).
  final int plays;

  /// Uma linha da prévia (R8).
  String describe() {
    final l = lines.length;
    String n(int k, String one, String many) => '$k ${k == 1 ? one : many}';
    switch (kind) {
      case FitKind.unchanged:
        return '$name: sem mudança';
      case FitKind.same:
        return '$name: ${n(l, 'linha', 'linhas')} de letra, igual às linhas de compassos';
      case FitKind.regroup:
        return '$name: ${n(l, 'linha', 'linhas')} de letra em ${n(bars, 'compasso', 'compassos')}, ${bars ~/ l} por linha';
      case FitKind.fewer:
        final left = barLines - l;
        return '$name: ${n(l, 'linha', 'linhas')} de letra em $barLines linhas de compassos; '
            '${left == 1 ? '1 fica' : '$left ficam'} sem letra';
      case FitKind.addLines:
        final add = l - barLines;
        return '$name: ${n(l, 'linha', 'linhas')} de letra em ${n(barLines, 'linha', 'linhas')} de compassos; '
            '${add == 1 ? 'cria 1 linha' : 'cria $add linhas'} com os acordes da anterior';
      case FitKind.clear:
        return '$name: tira a letra';
    }
  }
}

class LyricsPlan {
  final List<LyricsChange> changes = [];
  final List<String> warnings = [];

  /// Nomes de `[Nome]` sem seção na Estrutura (R7).
  final List<String> missing = [];
  final List<String> ignored = [];

  /// Blocos sem seção a criar no fim (só com "Criar no fim").
  final List<LyricsBlock> create = [];
  bool hasBlocks = false;

  /// Há algo para aplicar.
  bool get applies => create.isNotEmpty || changes.any((c) => c.kind != FitKind.unchanged);
}

final RegExp _numbered = RegExp(r'^(.*\S)\s+(\d+)$');

/// Planeja o encaixe de [text] em [chart] (R3 a R8). [songSeconds] dá o aviso de fim do áudio.
LyricsPlan planLyrics(ChordChart chart, LyricsText text, {bool createMissing = false, double? songSeconds}) {
  final plan = LyricsPlan()..hasBlocks = text.blocks.isNotEmpty;
  plan.ignored.addAll(text.ignored);
  if (text.ignored.isNotEmpty) {
    plan.warnings.add(text.ignored.length == 1
        ? '1 linha antes da 1ª seção foi ignorada'
        : '${text.ignored.length} linhas antes da 1ª seção foram ignoradas');
  }
  if (text.unnamed > 0) plan.warnings.add('[ ] sem nome da seção: ignorado, com a letra dele');
  final sections = chart.sections;
  List<int> entriesOf(String key) => [
        for (var i = 0; i < sections.length; i++)
          if (ChordChart.sameNameKey(sections[i].name) == key) i
      ];

  // Blocos por nome, na ordem.
  final byKey = <String, List<LyricsBlock>>{};
  for (final b in text.blocks) {
    byKey.putIfAbsent(ChordChart.sameNameKey(b.name), () => []).add(b);
  }

  // Seção → bloco: pela posição (R4) e pelo número (R3), que vence.
  final byPosition = <int, LyricsBlock>{};
  final byNumber = <int, LyricsBlock>{};
  byKey.forEach((key, blocks) {
    final exact = entriesOf(key);
    if (exact.isNotEmpty) {
      if (blocks.length == 1) {
        for (final e in exact) {
          byPosition[e] = blocks.first;
        }
      } else {
        // Vários blocos: um por seção com compassos próprios, na ordem (as que repetem a primeira
        // não aparecem no texto da R2).
        final own = [for (final e in exact) if (!sections[e].isReference) e];
        final refs = exact.length - own.length;
        for (var k = 0; k < blocks.length; k++) {
          if (k < own.length) {
            byPosition[own[k]] = blocks[k];
          } else if (refs > 0) {
            plan.warnings.add('O ${k + 1}º ${blocks[k].name} repete o 1º: use "Editar separada da primeira" ou outro nome');
          } else {
            plan.warnings.add('O ${k + 1}º bloco "${blocks[k].name}" ficou sem seção');
          }
        }
      }
      return;
    }
    final m = _numbered.firstMatch(key);
    if (m != null) {
      final base = entriesOf(ChordChart.sameNameKey(m.group(1)!));
      final n = int.parse(m.group(2)!);
      if (n >= 1 && n <= base.length) {
        byNumber[base[n - 1]] = blocks.first;
        for (final extra in blocks.skip(1)) {
          plan.warnings.add('O bloco "${extra.name}" se repete; vale o primeiro');
        }
        return;
      }
    }
    plan.missing.add(blocks.first.name);
    if (createMissing) plan.create.add(blocks.first);
    if (blocks.length > 1) plan.warnings.add('"${blocks.first.name}" aparece ${blocks.length} vezes; vale a primeira');
  });
  final target = <int, LyricsBlock>{...byPosition};
  byNumber.forEach((e, b) {
    final other = byPosition[e];
    if (other != null && !identical(other, b)) {
      plan.warnings.add('"${b.name}" e "${other.name}" caem na mesma seção (ambíguo); vale "${b.name}"');
    }
    target[e] = b;
  });

  // Seções com compassos próprios recebem a letra; as que repetem a primeira só conferem (R4).
  final defLyrics = <Section, List<String?>>{};
  for (final e in target.keys.toList()..sort()) {
    final s = sections[e];
    if (!s.isReference) defLyrics[s] = target[e]!.lines;
  }
  var gainedTotal = 0;
  for (final e in target.keys.toList()..sort()) {
    final s = sections[e];
    final lines = target[e]!.lines;
    if (s.isReference) {
      final def = chart.definitionOf(s);
      final first = defLyrics[def] ?? currentLyrics(def);
      if (!_sameLyrics(first, lines)) {
        final nth = sections.take(e + 1).where((o) => o.name == s.name).length;
        plan.warnings.add('O $nthº ${s.name} repete o 1º: use "Editar separada da primeira" ou outro nome');
      }
      continue;
    }
    final change = _fit(chart, e, lines);
    plan.changes.add(change);
    if (change.gainedBars > 0) {
      final total = change.gainedBars * change.plays;
      gainedTotal += total;
      plan.warnings.add(change.plays == 1
          ? '${s.name} ganha ${change.gainedBars} compassos: o que vem depois começa ${change.gainedBars} compassos mais tarde'
          : '${s.name} ganha ${change.gainedBars} compassos em cada uma das ${change.plays} vezes que toca: '
              'o que vem depois começa até $total compassos mais tarde');
    }
  }
  for (final b in plan.create) {
    gainedTotal += 4 * (b.lines.isEmpty ? 1 : b.lines.length);
  }
  if (songSeconds != null && songSeconds > 0) {
    final end = chart.barStartSeconds(chart.totalBars + gainedTotal);
    final before = chart.barStartSeconds(chart.totalBars);
    if (gainedTotal > 0 && end > songSeconds + 1e-6 && end > before) {
      plan.warnings.add('A cifra passa do fim do áudio');
    }
  }
  return plan;
}

LyricsChange _fit(ChordChart chart, int entry, List<String?> lines) {
  final s = chart.sections[entry];
  final c = s.bars.length;
  final k = s.lines.length;
  final l = lines.length;
  var plays = s.repeat;
  for (final o in chart.sections) {
    if (o.isReference && identical(chart.definitionOf(o), s)) plays += o.repeat;
  }
  LyricsChange make(FitKind kind, {int gained = 0}) =>
      LyricsChange(entry, s.name, kind, lines, bars: c, barLines: k, gainedBars: gained, plays: plays);
  if (_sameLyrics(currentLyrics(s), lines)) return make(FitKind.unchanged);
  // Sem linhas de compassos, a letra antes delas é o que segura a seção (sem ela, viraria uma
  // repetição de outra): não tira.
  if (l == 0) return make(k == 0 ? FitKind.unchanged : FitKind.clear);
  if (l == k) return make(FitKind.same);
  if (c > 0 && c % l == 0) return make(FitKind.regroup);
  if (l < k) return make(FitKind.fewer);
  final last = k == 0 ? 4 : s.lines.last.bars.length;
  return make(FitKind.addLines, gained: (l - k) * last);
}

/// Aplica o [plan] numa cópia de [chart] (R9): só a letra e, nos casos b e d, o agrupamento.
ChordChart applyLyrics(ChordChart chart, LyricsPlan plan) {
  final next = ChordChart.parse(chart.write());
  for (final ch in plan.changes) {
    if (ch.kind == FitKind.unchanged) continue;
    final s = next.sections[ch.entry];
    s.leadLyric = null;
    final lines = ch.lines;
    switch (ch.kind) {
      case FitKind.unchanged:
        break;
      case FitKind.clear:
        for (final line in s.lines) {
          line.lyric = null;
        }
      case FitKind.same:
      case FitKind.fewer:
        for (var i = 0; i < s.lines.length; i++) {
          s.lines[i].lyric = i < lines.length ? lines[i] : null;
        }
      case FitKind.regroup:
        final bars = s.bars;
        final per = bars.length ~/ lines.length;
        s.lines = [
          for (var i = 0; i < lines.length; i++) ChordLine(bars.sublist(i * per, (i + 1) * per), lyric: lines[i])
        ];
      case FitKind.addLines:
        for (var i = 0; i < s.lines.length; i++) {
          s.lines[i].lyric = lines[i];
        }
        List<Bar> model() {
          if (s.lines.isEmpty || s.lines.last.bars.isEmpty) return [for (var i = 0; i < 4; i++) Bar([ChordSlot(null)])];
          // O 1º compasso copiado não pode ser `%`: na linha nova ele repetiria outro compasso.
          return [for (final b in s.lines.last.bars) b.copy()]..first.repeatPrevious = false;
        }
        while (s.lines.length < lines.length) {
          s.lines.add(ChordLine(model(), lyric: lines[s.lines.length]));
        }
    }
  }
  for (final b in plan.create) {
    List<Bar> empty() => [for (var i = 0; i < 4; i++) Bar([ChordSlot(null)])];
    next.sections.add(Section(b.name, lines: [
      if (b.lines.isEmpty) ChordLine(empty()),
      for (final l in b.lines) ChordLine(empty(), lyric: l),
    ]));
  }
  return next;
}
