// Spec 0009 (letras por seção): A1 a A7, com letras escritas para o teste.
import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/lyrics_text.dart';

ChordChart parse(String body) => ChordChart.parse('bpm: 60\ncompasso: 4/4\ninicio: 2\n$body');

/// Seção de [n] compassos com acordes C1..Cn em linhas de [per].
String bars(String name, int n, {int per = 4, String prefix = 'C'}) {
  final b = StringBuffer('[$name]\n');
  for (var i = 0; i < n; i += per) {
    final end = i + per > n ? n : i + per;
    b.writeln('| ${[for (var k = i; k < end; k++) _chord(k)].join(' | ')} |');
  }
  return b.toString();
}

const _roots = ['C', 'D', 'E', 'F', 'G', 'A', 'B', 'Cm', 'Dm', 'Em', 'Am', 'Bm'];
String _chord(int k) => _roots[k % _roots.length];

List<String?> chordsOf(Section s) => [for (final b in s.bars) b.slots.first.chord];
List<int> lineSizes(Section s) => [for (final l in s.lines) l.bars.length];
List<String?> lyricsOf(Section s) => [for (final l in s.lines) l.lyric];

Section named(ChordChart c, String name, [int k = 0]) => c.sections.where((s) => s.name == name).elementAt(k);

void main() {
  group('formato do texto (A1)', () {
    test('seção, texto depois do ], linhas, -, / e escapes', () {
      final t = parseLyrics('Título da música\r\n'
          '[Verso 1]Nada novo achei\r\n'
          'Como expressar\u2028'
          '\n'
          '-\n'
          'a / b\n'
          '\\[coro]\n'
          '\\-\n'
          '[Refrão x2]\n'
          'Um\u00a0refrão\n');
      expect(t.ignored, ['Título da música']);
      expect(t.blocks.map((b) => b.name), ['Verso 1', 'Refrão']);
      expect(t.blocks[0].lines, ['Nada novo achei', 'Como expressar', null, 'a\nb', '[coro]', '-']);
      expect(t.blocks[1].lines, ['Um refrão']);
    });

    test('[Nome] sem linhas é bloco vazio', () {
      final t = parseLyrics('[Intro]\n[Verso]\nlinha\n');
      expect(t.blocks[0].lines, isEmpty);
      expect(t.blocks[1].lines, ['linha']);
    });
  });

  group('casamento de nomes (A2)', () {
    test('maiúsculas, acentos, espaços e hífen', () {
      final c = parse('${bars('Verso 1', 4)}${bars('Refrão', 4)}${bars('Pré-Refrão', 4)}');
      for (final name in ['verso 1', 'VERSO 1', 'Verso  1']) {
        final p = planLyrics(c, parseLyrics('[$name]\nx\n'));
        expect(p.changes.single.entry, 0, reason: name);
      }
      expect(planLyrics(c, parseLyrics('[Refrao]\nx\n')).changes.single.entry, 1);
      expect(planLyrics(c, parseLyrics('[Pre refrao]\nx\n')).changes.single.entry, 2);
    });

    test('"Verso 2" casa com o 2º Verso; junto com dois [Verso], vale ele e avisa ambíguo', () {
      final c = parse('${bars('Verso', 4)}${bars('Refrão', 4)}'.replaceFirst('[Refrão]', '[Refrão x2]') + bars('Verso', 4));
      // O 2º Verso tem compassos próprios (não é referência): é uma seção separada.
      final p = planLyrics(c, parseLyrics('[Verso 2]\nsegundo\n'));
      expect(p.changes.single.entry, 2);
      final q = planLyrics(c, parseLyrics('[Verso]\num\n[Verso]\ndois\n[Verso 2]\nnumerado\n'));
      expect(q.warnings.any((w) => w.contains('ambíguo')), isTrue);
      final next = applyLyrics(c, q);
      expect(named(next, 'Verso', 0).lines.first.lyric, 'um');
      expect(named(next, 'Verso', 1).lines.first.lyric, 'numerado');
    });
  });

  group('encaixe (A3)', () {
    test('8 compassos em 2 linhas: 2, 4, 1 e 3 linhas de letra', () {
      final c = parse(bars('Verso', 8));
      final before = chordsOf(c.sections.first);

      var next = applyLyrics(c, planLyrics(c, parseLyrics('[Verso]\na\nb\n')));
      expect(planLyrics(c, parseLyrics('[Verso]\na\nb\n')).changes.single.kind, FitKind.same);
      expect(lineSizes(next.sections.first), [4, 4]);
      expect(lyricsOf(next.sections.first), ['a', 'b']);

      final p4 = planLyrics(c, parseLyrics('[Verso]\na\nb\nc\nd\n'));
      expect(p4.changes.single.kind, FitKind.regroup);
      next = applyLyrics(c, p4);
      expect(lineSizes(next.sections.first), [2, 2, 2, 2]);
      expect(lyricsOf(next.sections.first), ['a', 'b', 'c', 'd']);
      expect(chordsOf(next.sections.first), before);

      next = applyLyrics(c, planLyrics(c, parseLyrics('[Verso]\numa só\n')));
      expect(lineSizes(next.sections.first), [8]);

      final p3 = planLyrics(c, parseLyrics('[Verso]\na\nb\nc\n'));
      expect(p3.changes.single.kind, FitKind.addLines);
      next = applyLyrics(c, p3);
      expect(lineSizes(next.sections.first), [4, 4, 4]);
      expect(chordsOf(next.sections.first), [...before, ...before.sublist(4)]);
      expect(next.totalBars, 12);
    });

    test('5 compassos em 3 linhas com 2 de letra: a 3ª fica sem letra', () {
      final c = parse('[Verso]\n| C | D |\n| E | F |\n| G |\n');
      final p = planLyrics(c, parseLyrics('[Verso]\na\nb\n'));
      expect(p.changes.single.kind, FitKind.fewer);
      final next = applyLyrics(c, p);
      expect(lineSizes(next.sections.first), [2, 2, 1]);
      expect(lyricsOf(next.sections.first), ['a', 'b', null]);
    });

    test('6 compassos em 3 linhas com 4 de letra: cria uma linha', () {
      final c = parse('[Verso]\n| C | D |\n| E | F |\n| G | A |\n');
      expect(planLyrics(c, parseLyrics('[Verso]\na\nb\nc\nd\n')).changes.single.kind, FitKind.addLines);
    });
  });

  group('seções de mesmo nome (A4)', () {
    ChordChart three() => parse('${bars('Intro', 2)}${bars('Refrão', 4)}${bars('Verso', 4)}${bars('Refrão', 4)}${bars('Refrão', 4)}');

    test('um bloco põe a letra nos três Refrões', () {
      final c = three();
      final next = applyLyrics(c, planLyrics(c, parseLyrics('[Refrão]\nla la\n')));
      for (var k = 0; k < 3; k++) {
        expect(named(next, 'Refrão', k).lines.first.lyric, 'la la');
      }
    });

    test('dois blocos: 1º no 1º, 2º no 2º, o 3º fica', () {
      final c = three();
      named(c, 'Refrão', 2).lines.first.lyric = 'antiga';
      final next = applyLyrics(c, planLyrics(c, parseLyrics('[Refrão]\num\n[Refrão]\ndois\n')));
      expect([for (var k = 0; k < 3; k++) named(next, 'Refrão', k).lines.first.lyric], ['um', 'dois', 'antiga']);
    });

    test('letras A, A, B: três blocos, e aplicar sem mudar não mexe em nada', () {
      final c = three();
      named(c, 'Refrão', 0).lines.first.lyric = 'A';
      named(c, 'Refrão', 1).lines.first.lyric = 'A';
      named(c, 'Refrão', 2).lines.first.lyric = 'B';
      final text = writeLyrics(c);
      expect(RegExp(r'\[Refrão\]').allMatches(text).length, 3);
      final p = planLyrics(c, parseLyrics(text));
      expect(p.changes.where((ch) => ch.kind != FitKind.unchanged), isEmpty);
      expect(applyLyrics(c, p).write(), c.write());
    });

    test('Refrão que repete o 1º com bloco diferente: aviso e fica de fora', () {
      final c = parse('${bars('Refrão', 4)}${bars('Verso', 4)}[Refrão]\n');
      expect(c.sections[2].isReference, isTrue);
      final p = planLyrics(c, parseLyrics('[Refrão]\num\n[Refrão]\noutro\n'));
      expect(p.warnings.any((w) => w.contains('repete o 1º')), isTrue);
      final next = applyLyrics(c, p);
      expect(next.sections[0].lines.first.lyric, 'um');
    });

    test('Refrões de 8 e 6 compassos com 4 linhas: reagrupa um e cria linha no outro', () {
      final c = parse('${bars('Refrão', 8)}${bars('Verso', 4)}[Refrão]\n| C | D |\n| E | F |\n| G | A |\n');
      final p = planLyrics(c, parseLyrics('[Refrão]\na\nb\nc\nd\n'));
      expect({for (final ch in p.changes) ch.entry: ch.kind}, {0: FitKind.regroup, 2: FitKind.addLines});
    });
  });

  group('avisos e seções novas (A5)', () {
    test('caso d numa seção x2 com uma referência avisa o total de 3 vezes', () {
      final c = parse('[Refrão x2]\n| C | D | E | F |\n| G | A | B | C |\n${bars('Verso', 4)}[Refrão]\n');
      final p = planLyrics(c, parseLyrics('[Refrão]\na\nb\nc\n'));
      final ch = p.changes.single;
      expect(ch.gainedBars, 4);
      expect(ch.plays, 3);
      expect(p.warnings.any((w) => w.contains('3 vezes') && w.contains('12 compassos')), isTrue);
    });

    test('passar do fim do áudio avisa', () {
      final c = parse(bars('Verso', 8));
      // 8 compassos a 60 BPM = 32 s, mais 2 s de início; 3 linhas → 12 compassos = 50 s.
      final p = planLyrics(c, parseLyrics('[Verso]\na\nb\nc\n'), songSeconds: 40);
      expect(p.warnings.any((w) => w.contains('fim do áudio')), isTrue);
      expect(planLyrics(c, parseLyrics('[Verso]\na\nb\n'), songSeconds: 40).warnings, isEmpty);
    });

    test('[Ponte] sem seção: "não existe"; criada só com Criar no fim', () {
      final c = parse(bars('Verso', 4));
      final p = planLyrics(c, parseLyrics('[Ponte]\nx\ny\n'));
      expect(p.missing, ['Ponte']);
      expect(applyLyrics(c, p).sections.length, 1);
      final next = applyLyrics(c, planLyrics(c, parseLyrics('[Ponte]\nx\ny\n'), createMissing: true));
      expect(next.sections.last.name, 'Ponte');
      expect(lineSizes(next.sections.last), [4, 4]);
      expect(lyricsOf(next.sections.last), ['x', 'y']);
      expect(chordsOf(next.sections.last), everyElement(isNull));
    });

    test('a prévia de 200 linhas leva menos de 50 ms', () {
      final c = parse([for (var i = 0; i < 20; i++) bars('Seção $i', 8)].join());
      final text = StringBuffer();
      for (var i = 0; i < 20; i++) {
        text.writeln('[Seção $i]');
        for (var k = 0; k < 10; k++) {
          text.writeln('linha $k da seção $i');
        }
      }
      planLyrics(c, parseLyrics(text.toString())); // aquece
      final sw = Stopwatch()..start();
      planLyrics(c, parseLyrics(text.toString()));
      expect(sw.elapsedMilliseconds, lessThan(50));
    });
  });

  group('ida e volta (A6)', () {
    test('escrever e ler de novo não muda nada', () {
      final c = parse('[Intro]\n| G | D |\n'
          '[Verso]\n> antes\n| C | D |\n> primeira\n| E | F |\n| G | A |\n> duas\n> linhas\n'
          '[Refrão]\n| C | D | E | F |\n> refrão\n'
          '[Verso]\n');
      final text = writeLyrics(c);
      expect(text, contains('antes / primeira'));
      expect(text, contains('duas / linhas'));
      expect(text, contains('\n-\n'));
      final p = planLyrics(c, parseLyrics(text));
      expect(p.changes.where((ch) => ch.kind != FitKind.unchanged), isEmpty);
      expect(applyLyrics(c, p).write(), c.write());
    });
  });

  group('aplicar (A7)', () {
    test('muda só o Verso; o leadLyric dele vai para a 1ª linha; acordes e tempo iguais', () {
      final c = parse('[Intro]\n> fala\n| G | D |\n[Verso]\n> antes\n| C | D |\n> primeira\n');
      final text = writeLyrics(c).replaceFirst('antes / primeira', 'antes / nova');
      final next = applyLyrics(c, planLyrics(c, parseLyrics(text)));
      expect(next.sections[0].leadLyric, 'fala');
      expect(next.sections[1].leadLyric, isNull);
      expect(next.sections[1].lines.first.lyric, 'antes\nnova');
      expect(chordsOf(next.sections[1]), chordsOf(c.sections[1]));
      expect([next.bpm, next.beatsPerBar, next.startSeconds], [c.bpm, c.beatsPerBar, c.startSeconds]);
      expect(ChordChart.parse(next.write()).write(), next.write());
      expect(c.sections[1].lines.first.lyric, 'primeira', reason: 'o original não muda');
    });
  });

  test('a letra reagrupada cai nos compassos certos na linha do tempo do Palco (A9)', () {
    final c = parse('${bars('Intro', 4)}${bars('Verso', 8)}');
    final next = applyLyrics(c, planLyrics(c, parseLyrics('[Verso]\na\nb\nc\nd\n')));
    final lyrics = next.timeline().lyrics;
    expect([for (final l in lyrics) l.text], ['a', 'b', 'c', 'd']);
    expect([for (final l in lyrics) l.barIndex], [4, 6, 8, 10]);
  });

  group('defeitos da revisão de código', () {
    test('Refrão A, Refrão que repete, Refrão separado B: editar o 2º bloco vai para o 3º', () {
      final c = parse('[Refrão]\n| C | D |\n> A\n${bars('Verso', 2)}[Refrão]\n${bars('Ponte', 2)}[Refrão]\n| E | F |\n> B\n');
      expect(c.sections[2].isReference, isTrue);
      final text = writeLyrics(c);
      final p0 = planLyrics(c, parseLyrics(text));
      expect(p0.warnings, isEmpty);
      expect(p0.changes.where((ch) => ch.kind != FitKind.unchanged), isEmpty);
      final next = applyLyrics(c, planLyrics(c, parseLyrics(text.replaceFirst('\nB\n', '\nB nova\n'))));
      expect(next.sections[4].lines.first.lyric, 'B nova');
      expect(next.sections[0].lines.first.lyric, 'A');
    });

    test('caso d com % na última linha não muda acorde depois de salvar', () {
      final c = parse('[Verso]\n| C | D |\n| % | G |\n');
      final next = applyLyrics(c, planLyrics(c, parseLyrics('[Verso]\na\nb\nc\n')));
      final reread = ChordChart.parse(next.write());
      expect(chordsOf(reread.sections.first), ['C', 'D', 'D', 'G', 'D', 'G']);
    });

    test('letra com quebra sobrando volta igual', () {
      final c = parse('[Verso]\n| C | D |\n');
      c.sections.first.lines.first.lyric = 'a\n';
      final p = planLyrics(c, parseLyrics(writeLyrics(c)));
      expect(p.changes.single.kind, FitKind.unchanged);
    });

    test('[] e [x2] sem nome ficam de fora com aviso, nem com Criar no fim', () {
      final c = parse(bars('Verso', 4));
      final p = planLyrics(c, parseLyrics('[]\nx\n[ x2]\ny\n'), createMissing: true);
      expect(p.create, isEmpty);
      expect(p.warnings.any((w) => w.contains('sem nome')), isTrue);
      expect(() => ChordChart.parse(applyLyrics(c, p).write()), returnsNormally);
    });

    test('seção só com letra antes dos compassos não vira repetição', () {
      final c = parse('[Fala]\n> oi\n${bars('Verso', 4)}');
      expect(c.sections.first.isReference, isFalse);
      final next = applyLyrics(c, planLyrics(c, parseLyrics('[Fala]\n[Verso]\n')));
      expect(next.sections.first.isReference, isFalse);
      expect(() => ChordChart.parse(next.write()), returnsNormally);
    });

    test('[Verso]- é linha sem letra; [Ponte] duas vezes sem seção avisa', () {
      expect(parseLyrics('[Verso]-\n').blocks.single.lines, [null]);
      final c = parse(bars('Verso', 4));
      final p = planLyrics(c, parseLyrics('[Ponte]\na\n[Ponte]\nb\n'), createMissing: true);
      expect(p.create.length, 1);
      expect(p.warnings.any((w) => w.contains('2 vezes')), isTrue);
    });

    test('travessão conta como hífen no nome', () {
      expect(ChordChart.sameNameKey('Pré–Refrão'), ChordChart.sameNameKey('pre refrao'));
    });
  });
}
