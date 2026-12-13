// Spec 0007: A1 a A6, A10 e A11 (cifra colada de sites). Os textos foram escritos para o teste,
// no estilo do Cifra Club; nenhum é letra de música com direitos.
import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/chord_paste.dart';

const _site = '''
Canção de Teste
Banda Exemplo
Tom: G
Afinação: E A D G B E

[Intro] G  D  Em  C

[Primeira Parte]

G              D
  Linha um do verso de teste
Em             C
  Linha dois do verso de teste

Pré-Refrão:
Am7        D4  D
  Subindo para o refrão

[Refrão]
G         D/F#
  Refrão de teste aqui (2x)
Em7       C7M(9)
  Fim do refrão

[Interlúdio]
| A4 | A |

[Primeira Parte]
  Outra letra do verso
  Mais uma linha

[Refrão]
''';

List<String?> chordsOf(Section s) => [for (final b in s.bars) for (final x in b.slots) x.chord];

void main() {
  group('A1: linha de acordes (R2)', () {
    test('acordes dos sites', () {
      for (final line in [
        'G  D/F#  Em7  C7M(9)',
        '| A4 | A |',
        'Bb°  F#m7(b5)',
        'A7(9/13)',
        'G\tD\u00a0\u00a0Em   C',
        'A',
        'C  -  G (2x)',
        'Dsus4  Cadd9  E7(#9)  Fmaj7  Bbm6  Gº  C+',
      ]) {
        expect(isChordLine(line), isTrue, reason: line);
      }
    });

    test('letra e cabeçalho não são acordes', () {
      for (final line in [
        'Eu vou te amar',
        'Aleluia',
        'E agora',
        'Em teu nome',
        'Capotraste na 2ª casa',
        'Amém',
        'Deus é fiel',
        '',
      ]) {
        expect(isChordLine(line), isFalse, reason: line);
      }
    });

    test('grafia do site vira a do playvs', () {
      expect(playvsChordName('A7(9/13)'), 'A7(9,13)');
      expect(playvsChordName('C7M(9)'), 'C7M(9)');
      expect(playvsChordName('G/B'), 'G/B');
    });
  });

  group('A2: seções, letra e repetição (R3, R5, R6)', () {
    test('cifra no estilo do Cifra Club', () {
      final p = parsePastedChart(_site);
      expect(p.sections.map((s) => s.name),
          ['Intro', 'Verso 1', 'Pré-refrão', 'Refrão', 'Interlúdio', 'Verso 1', 'Refrão']);
      expect(p.key, 'G');
      // Título, artista e afinação antes da primeira seção ficam em "ignoradas".
      expect(p.ignored, containsAll(['Canção de Teste', 'Banda Exemplo', 'Afinação: E A D G B E']));

      final chart = p.toChart(bpm: 72);
      final s = chart.sections;
      expect(s.map((x) => x.name), ['Intro', 'Verso 1', 'Pré-refrão', 'Refrão', 'Interlúdio', 'Verso 1', 'Refrão']);
      // [Intro] G D Em C na mesma linha do nome: 4 compassos, 1 linha sem letra.
      expect(chordsOf(s[0]), ['G', 'D', 'Em', 'C']);
      expect(s[0].lines.single.lyric, isNull);
      // Letra presa à linha de acordes de cima.
      expect(s[1].lines.map((l) => l.lyric), ['Linha um do verso de teste', 'Linha dois do verso de teste']);
      expect(chordsOf(s[1]), ['G', 'D', 'Em', 'C']);
      expect(chordsOf(s[2]), ['Am7', 'D4', 'D']);
      // (2x) no fim da letra: a linha aparece duas vezes, com a letra.
      expect(s[3].lines.map((l) => l.lyric), ['Refrão de teste aqui', 'Refrão de teste aqui', 'Fim do refrão']);
      expect(chordsOf(s[3]), ['G', 'D/F#', 'G', 'D/F#', 'Em7', 'C7M(9)']);
      expect(chordsOf(s[4]), ['A4', 'A']);
      // Verso repetido só com letra: acordes da primeira vez, letra nova.
      expect(chordsOf(s[5]), ['G', 'D', 'Em', 'C']);
      expect(s[5].lines.map((l) => l.lyric), ['Outra letra do verso', 'Mais uma linha']);
      // Refrão repetido sem nada: repete o primeiro.
      expect(s[6].isReference, isTrue);
      expect(chart.timeline().sections.length, 7);
      // Relê igual pelo leitor da spec 0004.
      final again = ChordChart.parse(chart.write());
      expect(again.write(), chart.write());
    });

    test('tabela de nomes', () {
      const cases = {
        'Intro': 'Intro',
        'Introdução': 'Intro',
        'Primeira Parte': 'Verso 1',
        'Segunda Parte': 'Verso 2',
        'Terceira parte': 'Verso 3',
        'Parte 1': 'Verso 1',
        'Verso': 'Verso',
        'Estrofe 2': 'Verso 2',
        'Verse': 'Verso',
        'Pré-Refrão': 'Pré-refrão',
        'Pre-Chorus': 'Pré-refrão',
        'Refrão': 'Refrão',
        'Coro': 'Refrão',
        'Chorus': 'Refrão',
        'Ponte': 'Ponte',
        'Bridge': 'Ponte',
        'Solo': 'Solo',
        'Instrumental': 'Instrumental',
        'Interlúdio': 'Interlúdio',
        'Interlude': 'Interlúdio',
        'Final': 'Final',
        'Outro': 'Final',
        'Ending': 'Final',
        'Coda': 'Final',
        'Tab - Solo': 'Solo',
        'Clímax': 'Clímax',
      };
      cases.forEach((site, playvs) => expect(pastedSectionName(site), playvs, reason: site));
    });

    test('nome com dois-pontos só quando é nome de seção', () {
      final p = parsePastedChart('G  D\nEle disse:\nC  G\nE foi assim\nRefrão:\nEm  C\n');
      expect(p.sections.map((s) => s.name), ['Início', 'Refrão']);
      expect(p.toChart(bpm: 60).sections.first.lines.first.lyric, 'Ele disse:');
    });

    test('(2x) sozinho repete a seção', () {
      final a = parsePastedChart('[Refrão] (2x)\nG  D\nlá lá\n').toChart(bpm: 60);
      expect(a.sections.single.repeat, 2);
      final b = parsePastedChart('[Refrão]\nG  D\nlá lá\n(2x)\n').toChart(bpm: 60);
      expect(b.sections.single.repeat, 2);
      expect(b.sections.single.lines.length, 1);
    });

    test('seção sem nome no começo', () {
      expect(parsePastedChart('G  D\n').sections.single.name, 'Intro');
      expect(parsePastedChart('G  D\nlá lá lá\n').sections.single.name, 'Início');
    });

    test('acordes sem letra viram linhas de 4 compassos', () {
      final c = parsePastedChart('[Solo]\nG D Em C Am D G G C\n').toChart(bpm: 60);
      expect(c.sections.single.lines.map((l) => l.bars.length), [4, 4, 1]);
    });

    test('tablatura é ignorada', () {
      final p = parsePastedChart('[Tab - Intro]\nE|---0---3---|\nB|---1---0---|\n[Refrão]\nG  D\nlá\n');
      expect(p.ignored, contains('E|---0---3---|'));
      expect(p.sections.map((s) => s.name), ['Intro', 'Refrão']);
    });
  });

  group('A3: acordes por compasso (R4)', () {
    test('1, 2 e 4 em 4/4', () {
      final p = parsePastedChart('[Intro]\nG D Em C\n');
      expect(chordsOf(p.toChart(bpm: 60).sections.single), ['G', 'D', 'Em', 'C']);
      expect(p.toChart(bpm: 60).sections.single.bars.length, 4);
      final two = p.toChart(bpm: 60, chordsPerBar: {0: 2}).sections.single;
      expect(two.bars.length, 2);
      expect(two.bars.map((b) => b.slots.map((x) => x.format()).join(' ')), ['G D', 'Em C']);
      final four = p.toChart(bpm: 60, chordsPerBar: {0: 4}).sections.single;
      expect(four.bars.single.slots.map((x) => x.format()).join(' '), 'G D Em C');
      expect(chordsPerBarChoices(4), [1, 2, 4]);
    });

    test('3/4: 2 por compasso dá 2+1 tempos e não há 4', () {
      final p = parsePastedChart('[Intro]\nG D Em C\n');
      final c = p.toChart(bpm: 60, beatsPerBar: 3, chordsPerBar: {0: 2});
      expect(c.sections.single.bars.map((b) => b.slots.map((x) => x.format()).join(' ')), ['G:2 D:1', 'Em:2 C:1']);
      expect(ChordChart.parse(c.write()).write(), c.write());
      expect(chordsPerBarChoices(3), [1, 2]);
      expect(chordsPerBarChoices(6), [1, 2]);
    });
  });

  group('A4: tom e capotraste (R7)', () {
    test('capo sem a forma: tom e acordes sobem', () {
      final p = parsePastedChart('Tom: G\nCapotraste na 2ª casa\n[Intro]\nG D/F# Em C\n');
      expect(p.capo, 2);
      expect(p.chartKey(), 'A');
      final c = p.toChart(bpm: 60);
      expect(c.key, 'A');
      expect(chordsOf(c.sections.single), ['A', 'E/G#', 'F#m', 'D']);
      expect(p.warnings.join(' '), contains('Capo 2'));
    });

    test('capo com a forma dos acordes: o tom já é o que soa', () {
      final p = parsePastedChart('Tom: A (forma dos acordes no tom de G)\nCapo 2\n[Intro]\nG D Em C\n');
      final c = p.toChart(bpm: 60);
      expect(c.key, 'A');
      expect(chordsOf(c.sections.single), ['A', 'E', 'F#m', 'D']);
    });

    test('a chave "já estão no tom que soa" não sobe', () {
      final p = parsePastedChart('Tom: G\nCapotraste na 2ª casa\n[Intro]\nG D Em C\n');
      final c = p.toChart(bpm: 60, alreadySounding: true);
      expect(c.key, 'G');
      expect(chordsOf(c.sections.single), ['G', 'D', 'Em', 'C']);
    });

    test('bemóis no tom de destino', () {
      final p = parsePastedChart('Tom: D\nCapo 1\n[Intro]\nD A Bm G\n');
      expect(chordsOf(p.toChart(bpm: 60).sections.single), ['Eb', 'Bb', 'Cm', 'Ab']);
    });
  });

  group('A5: o resto da cifra fica (R8)', () {
    test('BPM, compasso e início da cifra aberta', () {
      final c = parsePastedChart(_site).toChart(bpm: 72, beatsPerBar: 4, beatUnit: 4, startSeconds: 1.25);
      expect(c.bpm, 72);
      expect(c.startSeconds, 1.25);
      expect(ChordChart.parse(c.write()).startSeconds, 1.25);
    });
  });

  group('A6: recusas e linhas ignoradas (R10)', () {
    test('texto sem acordes', () {
      expect(() => parsePastedChart('Só letra aqui\nE mais letra\n'),
          throwsA(isA<PasteError>().having((e) => e.message, 'message', contains('Não achei acordes'))));
      expect(() => parsePastedChart('   '), throwsA(isA<PasteError>()));
    });

    test('acorde desconhecido aparece em ignoradas', () {
      final p = parsePastedChart('[Intro]\nG  D\nG  Xyz7  D\nletra\n');
      expect(p.ignored.any((l) => l.contains('Xyz7')), isTrue);
    });
  });

  group('A11: ChordPro (R13)', () {
    test('acordes no meio da letra', () {
      final p = parsePastedChart('{title: Teste}\n{key: G}\n{start_of_chorus}\n[G]Eu vou [D]te amar\n{end_of_chorus}\n');
      final c = p.toChart(bpm: 60);
      expect(c.key, 'G');
      expect(c.sections.single.name, 'Refrão');
      expect(chordsOf(c.sections.single), ['G', 'D']);
      expect(c.sections.single.lines.single.lyric, 'Eu vou te amar');
    });
  });
}
