// Cifra colada de sites (spec 0007): lê o texto copiado do Cifra Club e de outros sites (acordes
// em cima da letra, sem compassos) ou em ChordPro, e monta a cifra do playvs (spec 0004) com 1, 2
// ou 4 acordes por compasso. Funções puras: nada aqui usa a rede nem o motor.
import 'chord_chart.dart';

/// Texto que não dá para usar (sem acordes), com o motivo para a pessoa.
class PasteError implements Exception {
  PasteError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Uma linha de acordes do site, com a letra cantada nela.
class PastedLine {
  PastedLine(this.chords, {this.times = 1});
  final List<String> chords;
  final List<String> lyrics = [];

  /// `(2x)` no fim da linha.
  int times;
}

class PastedSection {
  PastedSection(this.name, {this.heading});

  /// Nome no playvs (tabela de nomes da spec 0007); nulo até o fim da leitura numa seção sem nome.
  String? name;

  /// Como estava no site.
  final String? heading;

  /// Cabeçalho "Tab - Nome": parte de tablatura, que nunca vira repetição de outra seção.
  bool get isTab => heading != null && RegExp(r'^\s*tab\s*[-–:]', caseSensitive: false).hasMatch(heading!);
  int repeat = 1;
  final List<PastedLine> lines = [];

  /// Letra antes de qualquer linha de acordes (seção repetida só com letra).
  final List<String> leadLyrics = [];
}

class PastedChart {
  PastedChart({required this.sections, this.key, this.shapeKey, this.capo = 0, this.title, required this.ignored});

  final List<PastedSection> sections;

  /// `Tom: X` do texto.
  final String? key;

  /// "forma dos acordes no tom de Y": os acordes estão escritos em Y e o [key] já é o que soa.
  final String? shapeKey;
  final int capo;
  final String? title;

  /// Linhas que não entraram na cifra (título, afinação, tablatura, acorde desconhecido).
  final List<String> ignored;

  bool get transposes => capo > 0 || (shapeKey != null && key != null && shapeKey != key);

  /// O `tom` da cifra do playvs (R7).
  String? chartKey({bool alreadySounding = false}) {
    final k = key;
    if (alreadySounding && shapeKey != null) return shapeKey;
    if (k == null) return null;
    if (alreadySounding || shapeKey != null || capo == 0) return k;
    return transposeKey(k, capo);
  }

  /// Quantos semitons os acordes sobem (R7).
  int shift({bool alreadySounding = false}) {
    if (alreadySounding) return 0;
    if (shapeKey != null && key != null) return semitonesBetween(shapeKey!, key!);
    return capo;
  }

  /// Avisos para a prévia.
  List<String> get warnings {
    final out = <String>[];
    if (transposes) {
      final written = shapeKey ?? key;
      final sounding = chartKey();
      final n = shift();
      out.add(written != null && sounding != null
          ? 'Capo $capo: acordes escritos em $written soam em $sounding; a cifra sobe $n semitons'
          : 'Capo $capo: os acordes sobem $n semitons para soar como a gravação');
    }
    for (final s in sections) {
      if (s.lines.isEmpty && (s.isTab || !_hasEarlierDefinition(s))) {
        out.add(s.leadLyrics.isEmpty
            ? '"${s.name}" ficou vazia (só tablatura) e fica de fora'
            : '"${s.name}" não tem acordes: só a letra entra');
      }
    }
    return out;
  }

  /// A seção [i] fica de fora da cifra: sem acordes, sem letra e sem repetir outra (só tablatura).
  bool dropped(int i, {Map<int, String> names = const {}}) {
    final s = sections[i];
    return s.lines.isEmpty && s.leadLyrics.isEmpty && (s.isTab || !_hasEarlierDefinition(s, names));
  }

  bool _hasEarlierDefinition(PastedSection s, [Map<int, String> names = const {}]) {
    final i = sections.indexOf(s);
    final name = names[i] ?? s.name;
    for (var k = 0; k < i; k++) {
      if ((names[k] ?? sections[k].name) == name && sections[k].lines.isNotEmpty) return true;
    }
    return false;
  }

  /// A cifra do playvs (spec 0004). [chordsPerBar] e [names] são as escolhas da prévia, por
  /// índice de seção; o resto vem da cifra aberta ou do detectado (R8).
  ChordChart toChart({
    required double bpm,
    int beatsPerBar = 4,
    int beatUnit = 4,
    double startSeconds = 0,
    Map<int, int> chordsPerBar = const {},
    Map<int, String> names = const {},
    bool alreadySounding = false,
  }) {
    final tom = chartKey(alreadySounding: alreadySounding);
    final up = shift(alreadySounding: alreadySounding);
    String chord(String c) {
      final name = playvsChordName(c);
      return up == 0 ? name : transposeChord(name, up, targetKey: tom);
    }

    final out = <Section>[];
    for (var i = 0; i < sections.length; i++) {
      if (dropped(i, names: names)) continue; // só tablatura: fica de fora
      final ps = sections[i];
      final name = names[i] ?? ps.name ?? 'Seção ${i + 1}';
      var perBar = chordsPerBar[i] ?? 1;
      List<PastedLine> lines = ps.lines;
      var lyrics = <String>[];
      if (ps.lines.isEmpty) {
        // Repetição pelo nome (R6): sem nada é referência; só com letra copia os acordes.
        PastedSection? def;
        for (var k = 0; k < i; k++) {
          if ((names[k] ?? sections[k].name) == name && sections[k].lines.isNotEmpty) {
            def = sections[k];
            perBar = chordsPerBar[k] ?? 1;
            break;
          }
        }
        if (def != null && ps.leadLyrics.isEmpty) {
          out.add(Section(name, repeat: ps.repeat));
          continue;
        }
        if (def == null) {
          out.add(Section(name, repeat: ps.repeat, leadLyric: ps.leadLyrics.isEmpty ? null : ps.leadLyrics.join('\n')));
          continue;
        }
        lines = def.lines;
        lyrics = ps.leadLyrics;
      }

      final section = Section(name, repeat: ps.repeat);
      if (ps.lines.isNotEmpty && ps.leadLyrics.isNotEmpty) section.leadLyric = ps.leadLyrics.join('\n');
      final loose = <Bar>[]; // compassos sem letra, juntados em linhas de 4
      void flush() {
        for (var k = 0; k < loose.length; k += 4) {
          section.lines.add(ChordLine(loose.sublist(k, k + 4 > loose.length ? loose.length : k + 4)));
        }
        loose.clear();
      }

      var lyricIndex = 0;
      for (var li = 0; li < lines.length; li++) {
        final line = lines[li];
        // Seção copiada: a letra nova vai na ordem, uma por linha; a que sobra, na última.
        String? lyric;
        if (identical(lines, ps.lines)) {
          lyric = line.lyrics.isEmpty ? null : line.lyrics.join('\n');
        } else if (lyricIndex < lyrics.length) {
          final rest = li == lines.length - 1 ? lyrics.sublist(lyricIndex) : [lyrics[lyricIndex]];
          lyric = rest.join('\n');
          lyricIndex += rest.length;
        }
        for (var t = 0; t < line.times; t++) {
          final bars = _bars([for (final c in line.chords) chord(c)], perBar, beatsPerBar);
          if (lyric == null) {
            loose.addAll(bars);
          } else {
            flush();
            section.lines.add(ChordLine(bars, lyric: lyric));
          }
        }
      }
      flush();
      out.add(section);
    }
    return ChordChart(
      key: tom,
      bpm: bpm,
      beatsPerBar: beatsPerBar,
      beatUnit: beatUnit,
      startSeconds: startSeconds,
      sections: out,
    );
  }

  static List<Bar> _bars(List<String> chords, int perBar, int beatsPerBar) {
    if (perBar > beatsPerBar) perBar = beatsPerBar < 1 ? 1 : beatsPerBar;
    final bars = <Bar>[];
    for (var k = 0; k < chords.length; k += perBar) {
      final group = chords.sublist(k, k + perBar > chords.length ? chords.length : k + perBar);
      final n = group.length;
      if (n == 1 || beatsPerBar % n == 0) {
        bars.add(Bar([for (final c in group) ChordSlot(c)]));
      } else {
        // Em 3/4, 2 acordes ficam 2+1 tempos: os primeiros ganham o tempo que sobra.
        final each = beatsPerBar ~/ n;
        final extra = beatsPerBar - each * n;
        bars.add(Bar([
          for (var j = 0; j < n; j++) ChordSlot(group[j], beats: (each + (j < extra ? 1 : 0)).toDouble()),
        ]));
      }
    }
    return bars;
  }
}

/// Acordes por compasso que a prévia oferece (R4).
List<int> chordsPerBarChoices(int beatsPerBar) =>
    beatsPerBar < 2 ? const [1] : (beatsPerBar == 4 ? const [1, 2, 4] : const [1, 2]);

// ---------------------------------------------------------------- acordes (R2)

/// Gramática fechada dos acordes dos sites: raiz, qualidade, números, extensões entre parênteses
/// e baixo. Não usa o leitor da spec 0004, que aceita qualquer palavra que comece com A–G.
final RegExp _chordToken = RegExp(
  r'^[A-G](?:#|b)?'
  r'(?:maj|min|dim|aug|sus|add|m|M|°|º|\+|\d{1,2}|[#b]\d{1,2}'
  r'|\((?:[#b+\-]?\d{1,2}M?|M)(?:[/,][#b+\-]?\d{1,2}M?)*\))*'
  r'(?:/(?:[A-G](?:#|b)?|\d{1,2}))?$',
);

final RegExp _repeatAtEnd =
    RegExp(r'\s*(?:\(\s*(\d{1,2})\s*[xX]\s*\)|\(\s*[xX]\s*(\d{1,2})\s*\)|\b(\d{1,2})\s*[xX]|\b[xX]\s*(\d{1,2}))\s*$');

const _separators = {'-', '–', '—', '/', '|', '||', '(', ')'};

/// Espaços especiais que o navegador põe ao copiar (sem quebra, finos, largos, ideográfico).
final RegExp _oddSpaces = RegExp('[\t\u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]');

/// Caracteres invisíveis: espaço de largura zero, junções, marcas de direção, BOM e hífen suave.
final RegExp _invisible = RegExp('[\u00ad\u180e\u200b-\u200f\u202a-\u202e\u2060-\u2064\ufeff]');

String _normalize(String line) => line
    .replaceAll(_invisible, '')
    .replaceAll(_oddSpaces, ' ')
    .replaceAll('\u266f', '#')
    .replaceAll('\u266d', 'b')
    .trimRight();

/// Linhas do texto copiado do navegador, limpas como na R12 da spec 0007: quebras de linha de
/// todos os sistemas, espaços especiais e caracteres invisíveis (também para a letra, spec 0009).
List<String> cleanPastedLines(String text) =>
    text.split(RegExp('\r\n|[\r\n\u0085\u2028\u2029]')).map(_normalize).toList();

/// Tira o `(2x)` do fim da linha: (texto sem ele, vezes).
(String, int) _splitRepeat(String line) {
  final m = _repeatAtEnd.firstMatch(line);
  if (m == null) return (line, 1);
  final n = int.parse(m.group(1) ?? m.group(2) ?? m.group(3) ?? m.group(4)!);
  return (line.substring(0, m.start), n.clamp(1, 99));
}

String? _asChord(String token) {
  var t = token;
  if (_chordToken.hasMatch(t)) return t;
  // "(G", "(A7(9)" e "D)" no começo e no fim de uma introdução entre parênteses.
  if (t.startsWith('(')) t = t.substring(1);
  if (t.endsWith(')') && ')'.allMatches(t).length > '('.allMatches(t).length) t = t.substring(0, t.length - 1);
  return t != token && _chordToken.hasMatch(t) ? t : null;
}

/// Os acordes da linha, ou nulo se não é linha de acordes.
List<String>? _chordsOf(String line) {
  final tokens = _normalize(line).replaceAll('|', ' ').trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
  final chords = <String>[];
  for (final t in tokens) {
    if (_separators.contains(t)) continue;
    final c = _asChord(t);
    if (c == null) return null;
    chords.add(c);
  }
  return chords.isEmpty ? null : chords;
}

/// Linha de acordes (R2): só acordes, separadores e `(2x)` no fim.
bool isChordLine(String line) => _chordsOf(_splitRepeat(_normalize(line)).$1) != null;

/// Grafia do site na do playvs: barra dentro dos parênteses vira vírgula (`A7(9/13)` →
/// `A7(9,13)`) e baixo numérico vira extensão (`C/9` → `C(9)`).
String playvsChordName(String chord) {
  var c = chord.replaceAllMapped(RegExp(r'\(([^)]*)\)'), (m) => '(${m.group(1)!.replaceAll('/', ',')})');
  c = c.replaceAllMapped(RegExp(r'/(\d{1,2})$'), (m) => '(${m.group(1)})');
  return c;
}

/// A linha parece acordes mas tem algo que a gramática não conhece ("G  Xyz7  D").
bool _looksLikeChords(String line) {
  final tokens = line.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty && !_separators.contains(t)).toList();
  if (tokens.length < 2) return false;
  final chords = tokens.where((t) => _asChord(t) != null).length;
  return chords * 2 >= tokens.length;
}

// ---------------------------------------------------------------- nomes de seção (R3)

/// Nomes de seção dos sites para os do playvs (tabela da spec 0007). A ordem importa:
/// "pré-refrão" antes de "refrão".
const List<(String, String)> _sectionWords = [
  (r'pre ?refrao|pre ?chorus|pre ?coro', 'Pré-refrão'),
  (r'intro|introducao|introduction', 'Intro'),
  (r'refrao|chorus|coro|refrain', 'Refrão'),
  (r'verso|verse|estrofe', 'Verso'),
  (r'ponte|bridge', 'Ponte'),
  (r'interludio|interlude', 'Interlúdio'),
  (r'instrumental', 'Instrumental'),
  (r'solo', 'Solo'),
  (r'final|ending|outro|fim|finalizacao|coda', 'Final'),
];

const _numberWords = {
  'um': 1, 'uma': 1, 'one': 1, 'dois': 2, 'duas': 2, 'two': 2, 'tres': 3, 'three': 3,
  'quatro': 4, 'four': 4, 'cinco': 5, 'five': 5,
};

const _ordinals = {'primeira': 1, 'segunda': 2, 'terceira': 3, 'quarta': 4, 'quinta': 5, 'sexta': 6};

/// Sem acento, minúsculas, só letras e números separados por um espaço.
String _plainWords(String text) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüç';
  const to = 'aaaaaeeeeiiiiooooouuuuc';
  final b = StringBuffer();
  for (final ch in text.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

/// O nome do playvs se [heading] é um nome de seção conhecido, inteiro ("Refrão", "Estrofe 2",
/// "Segunda Parte"); senão nulo. É o que decide se `Nome:` sozinho na linha abre seção.
String? knownSectionName(String heading) {
  var t = _plainWords(heading.replaceFirst(RegExp(r'^\s*tab\s*[-–:]\s*', caseSensitive: false), ''));
  if (t.isEmpty) return null;
  final parte = RegExp(r'^(?:(\w+) parte|parte (\d+))$').firstMatch(t);
  if (parte != null) {
    final n = parte.group(2) != null ? int.parse(parte.group(2)!) : _ordinals[parte.group(1)];
    if (n != null) return 'Verso $n';
  }
  for (final (pattern, name) in _sectionWords) {
    final m = RegExp('^(?:$pattern)(?: (\\w+))?\$').firstMatch(t);
    if (m == null) continue;
    final after = m.group(1);
    if (after == null) return name;
    final n = int.tryParse(after) ?? _numberWords[after];
    return n == null ? null : '$name $n';
  }
  return null;
}

/// Nome do playvs para o cabeçalho `[Nome]` do site: o da tabela, ou o próprio texto.
String pastedSectionName(String heading) {
  final known = knownSectionName(heading);
  if (known != null) return known;
  return heading.replaceFirst(RegExp(r'^\s*tab\s*[-–:]\s*', caseSensitive: false), '').trim();
}

// ---------------------------------------------------------------- leitura

class _Builder {
  final sections = <PastedSection>[];
  final ignored = <String>[];
  PastedSection? current;
  PastedLine? waiting; // linha de acordes logo acima, esperando a letra
  bool started = false;

  PastedSection _section() {
    final s = current;
    if (s != null) return s;
    final created = PastedSection(null);
    sections.add(created);
    current = created;
    return created;
  }

  void header(String heading, {int repeat = 1}) {
    // "[Refrão 2x]", "[Refrão (x2)]": a repetição sai do nome.
    final (name, times) = _splitRepeat(heading);
    if (times > 1 && name.trim().isNotEmpty) {
      heading = name.trim();
      repeat = times;
    }
    current = PastedSection(pastedSectionName(heading), heading: heading)..repeat = repeat;
    sections.add(current!);
    waiting = null;
    started = true;
  }

  /// Dentro de "[Tab - ...]" nada entra: o site mostra a tablatura em partes ("Parte 1 de 4") com
  /// o acorde de cada parte, que repetiria a seção de verdade.
  bool get inTab => current?.isTab ?? false;

  void chords(List<String> chords, {int times = 1, String? lyric}) {
    if (inTab) {
      ignored.add(chords.join(' '));
      return;
    }
    final line = PastedLine(chords, times: times);
    if (lyric != null && lyric.isNotEmpty) line.lyrics.add(lyric);
    _section().lines.add(line);
    waiting = lyric == null ? line : null;
    started = true;
  }

  void lyric(String text, {int times = 1}) {
    if (!started || inTab) {
      ignored.add(text);
      return;
    }
    final s = _section();
    final w = waiting;
    if (w != null) {
      w.lyrics.add(text);
      if (times > 1) w.times = times;
      waiting = null;
    } else if (s.lines.isEmpty) {
      s.leadLyrics.add(text);
    } else {
      s.lines.last.lyrics.add(text);
    }
  }

  void blank() => waiting = null;

  /// Fim de um bloco do ChordPro: o que vier depois sem nome abre uma seção nova.
  void close() {
    current = null;
    waiting = null;
  }

  void repeatSection(int n) {
    final s = current;
    if (s != null) s.repeat = n;
  }

  PastedChart finish({String? key, String? shapeKey, int capo = 0, String? title, String text = ''}) {
    for (final s in sections) {
      s.name ??= s.lines.any((l) => l.lyrics.isNotEmpty) || s.leadLyrics.isNotEmpty ? 'Início' : 'Intro';
    }
    if (!sections.any((s) => s.lines.isNotEmpty)) {
      // Caracteres que sobraram depois da limpeza e que podem estar grudados nos acordes.
      final odd = <String>{
        for (final m in RegExp(r'[^\p{L}\p{N}\p{P}\p{S}\p{M} \t\n\r]', unicode: true).allMatches(text))
          'U+${m.group(0)!.runes.first.toRadixString(16).toUpperCase().padLeft(4, '0')}',
      };
      throw PasteError(odd.isEmpty
          ? 'Não achei acordes neste texto. Cole a cifra com as linhas de acordes.'
          : 'Não achei acordes neste texto. Ele tem caracteres estranhos (${odd.take(3).join(', ')}); '
              'mande este aviso para o suporte.');
    }
    return PastedChart(sections: sections, key: key, shapeKey: shapeKey, capo: capo, title: title, ignored: ignored);
  }
}

// A raiz é sempre maiúscula (o leitor da spec 0004 recusa "g") e o # ou o b não pode sobrar.
final RegExp _keyLine = RegExp(r'^[Tt][Oo][Mm]\s*:\s*([A-G](?:#|b)?m?)(?![#b])');
final RegExp _shape = RegExp(r'[Ff]orma dos acordes no tom de\s+([A-G](?:#|b)?m?)(?![#b])');
final RegExp _capoLine = RegExp(r'^(?:capotraste|capo)\b\D{0,12}?(\d{1,2})', caseSensitive: false);
final RegExp _tabLine = RegExp(r'^[A-Ga-g]?[#b]?\|.*-|-\s*\||\|-|---');
final RegExp _bracketHeader = RegExp(r'^\[([^\]]+)\]\s*(.*)$');
final RegExp _repeatOnly = RegExp(r'^\(?\s*(?:(\d{1,2})\s*[xX]|[xX]\s*(\d{1,2}))\s*\)?$');

/// Lê o texto colado (R2 a R7, R10, R13). Lança [PasteError] se não há nenhuma linha de acordes.
PastedChart parsePastedChart(String text) {
  if (looksLikeLink(text)) {
    throw PasteError('O Cifra Club não deixa o app abrir o link. Abra a página no navegador, selecione '
        'a cifra, copie a cifra e cole aqui.');
  }
  final lines = text.split(RegExp('\r\n|[\r\n\u0085\u2028\u2029]')).map(_normalize).toList();
  if (_isChordPro(lines)) return _parseChordPro(lines, text);

  final b = _Builder();
  String? key;
  String? shapeKey;
  var capo = 0;
  for (final raw in lines) {
    final t = raw.trim();
    if (t.isEmpty) {
      b.blank();
      continue;
    }
    final shape = _shape.firstMatch(t);
    if (shape != null) shapeKey = shape.group(1);
    final k = _keyLine.firstMatch(t);
    if (k != null) {
      key = k.group(1);
      continue;
    }
    if (shape != null) continue;
    final cp = _capoLine.firstMatch(t);
    if (cp != null) {
      capo = int.parse(cp.group(1)!).clamp(0, 11);
      continue;
    }
    if (_tabLine.hasMatch(t) && _chordsOf(t) == null) {
      b.ignored.add(t);
      b.blank();
      continue;
    }
    final rep = _repeatOnly.firstMatch(t);
    if (rep != null) {
      b.repeatSection(int.parse(rep.group(1) ?? rep.group(2)!).clamp(1, 99));
      continue;
    }
    final h = _bracketHeader.firstMatch(t);
    if (h != null && _asChord(h.group(1)!.trim()) == null) {
      final rest = h.group(2)!.trim();
      final restRepeat = _repeatOnly.firstMatch(rest);
      b.header(h.group(1)!.trim(), repeat: restRepeat == null ? 1 : int.parse(restRepeat.group(1) ?? restRepeat.group(2)!));
      if (rest.isNotEmpty && restRepeat == null) {
        final (body, times) = _splitRepeat(rest);
        final chords = _chordsOf(body);
        if (chords != null) {
          b.chords(chords, times: times);
        } else {
          b.ignored.add(t);
        }
      }
      continue;
    }
    final colon = RegExp(r'^([^:]{2,30}):\s*(.*)$').firstMatch(t);
    if (colon != null && knownSectionName(_splitRepeat(colon.group(1)!).$1) != null) {
      final rest = colon.group(2)!.trim();
      final restRepeat = _repeatOnly.firstMatch(rest);
      final chords = rest.isEmpty || restRepeat != null ? null : _chordsOf(_splitRepeat(rest).$1);
      if (rest.isEmpty || restRepeat != null || chords != null) {
        b.header(colon.group(1)!.trim(),
            repeat: restRepeat == null ? 1 : int.parse(restRepeat.group(1) ?? restRepeat.group(2)!));
        if (chords != null) b.chords(chords, times: _splitRepeat(rest).$2);
        continue;
      }
    }
    final (body, times) = _splitRepeat(t);
    final chords = _chordsOf(body);
    if (chords != null) {
      b.chords(chords, times: times);
      continue;
    }
    if (b.started && _looksLikeChords(t)) b.ignored.add(t);
    // Letra: o (2x) no fim repete a linha de acordes de cima.
    final lyric = times > 1 ? body.trim() : t;
    b.lyric(lyric, times: times);
  }
  return b.finish(key: key, shapeKey: shapeKey, capo: capo, text: text);
}

/// O texto colado é só um link (sem quebra de linha nem espaço no meio).
bool looksLikeLink(String text) => RegExp(r'^https?://\S+$', caseSensitive: false).hasMatch(text.trim());

// ---------------------------------------------------------------- ChordPro (R13)

final RegExp _directive = RegExp(r'^\{\s*([a-zA-Z_]+)\s*(?::\s*(.*?))?\s*\}$');
final RegExp _inlineChord = RegExp(r'\[([^\]\s]+)\]');

bool _isChordPro(List<String> lines) {
  for (final l in lines) {
    final t = l.trim();
    if (_directive.hasMatch(t)) return true;
    final m = _inlineChord.firstMatch(t);
    if (m != null && _asChord(m.group(1)!) != null && t.replaceAll(_inlineChord, '').trim().isNotEmpty) return true;
  }
  return false;
}

PastedChart _parseChordPro(List<String> lines, String text) {
  final b = _Builder();
  String? key;
  String? title;
  var capo = 0;
  for (final raw in lines) {
    final t = raw.trim();
    if (t.isEmpty) {
      b.blank();
      continue;
    }
    final d = _directive.firstMatch(t);
    if (d != null) {
      final name = d.group(1)!.toLowerCase();
      final value = d.group(2)?.trim() ?? '';
      switch (name) {
        case 'title' || 't':
          title = value;
        case 'key':
          key = RegExp(r'^[A-G](?:#|b)?m?').firstMatch(value)?.group(0);
        case 'capo':
          capo = (int.tryParse(value) ?? 0).clamp(0, 11);
        case 'start_of_chorus' || 'soc':
          b.header(value.isEmpty ? 'Refrão' : value);
        case 'start_of_verse' || 'sov':
          b.header(value.isEmpty ? 'Verso' : value);
        case 'start_of_bridge' || 'sob':
          b.header(value.isEmpty ? 'Ponte' : value);
        case 'comment' || 'c' || 'ci':
          if (knownSectionName(value) != null) {
            b.header(value);
          } else {
            b.ignored.add(t);
          }
        default:
          if (name.startsWith('end_of_') || name == 'eoc' || name == 'eov' || name == 'eob') {
            b.close();
          } else {
            b.ignored.add(t);
          }
      }
      continue;
    }
    final h = _bracketHeader.firstMatch(t);
    if (h != null && h.group(2)!.isEmpty && _asChord(h.group(1)!.trim()) == null) {
      b.header(h.group(1)!.trim());
      continue;
    }
    final chords = <String>[];
    var unknown = false;
    for (final m in _inlineChord.allMatches(t)) {
      final c = _asChord(m.group(1)!);
      if (c == null) {
        unknown = true;
      } else {
        chords.add(c);
      }
    }
    if (unknown) b.ignored.add(t);
    final (body, times) = _splitRepeat(t.replaceAll(_inlineChord, '').replaceAll(RegExp(r'\s+'), ' ').trim());
    if (chords.isEmpty) {
      b.lyric(body, times: times);
    } else {
      b.chords(chords, times: times, lyric: body.isEmpty ? null : body);
    }
  }
  return b.finish(key: key, capo: capo, title: title, text: text);
}
