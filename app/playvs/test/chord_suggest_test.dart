// Aplicar a proposta de acordes (spec 0008, R10, R11; A8) e grafias novas (A4), sem áudio.
import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/chord_compare.dart';
import 'package:playvs/model/chord_suggest.dart';
import 'package:playvs/model/tempo_map.dart';

ProposedSection sec(String name, int entry, int startBar, List<String> bars, {bool isNew = false}) => ProposedSection(
      name: name,
      entryIndex: entry,
      pass: 0,
      startBar: startBar,
      isNew: isNew,
      bars: [for (final b in bars) ProposedBar([for (final c in b.split(' ')) ChordSlot(c == '-' ? null : c)], 0.9)],
    );

final grid = ChordGrid(bpm: 80, beatsPerBar: 4, startSeconds: 0.5);

void main() {
  const text = '''
bpm: 80
inicio: 0.5
[Intro]
| G | - | % | C |
[Verso]
| - | - | - | - |
> Primeira linha
[Ponte]
| - | - |
''';

  test('A8: padrão preenche só as seções vazias e mantém o que foi escrito', () {
    final chart = ChordChart.parse(text);
    final pr = ChordProposal(grid: grid, sections: [
      sec('Intro', 0, 0, ['Em', 'D', 'D', 'C']),
      sec('Verso', 1, 4, ['G', 'D', 'Em', 'C']),
      sec('Ponte', 2, 8, ['Am', 'F']),
    ]);
    final out = applyChordProposal(chart, pr);
    final again = ChordChart.parse(out.write());
    expect(again.sections[0].bars.map((b) => b.repeatPrevious ? '%' : b.slots.first.chord ?? '-'), ['G', '-', '%', 'C']);
    expect(again.sections[1].bars.map((b) => b.slots.first.chord), ['G', 'D', 'Em', 'C']);
    expect(again.sections[1].lines.first.lyric, 'Primeira linha');
    expect(again.sections[2].bars.map((b) => b.slots.first.chord), ['Am', 'F']);
    // O original (o rascunho de antes) não muda: só a cópia, até salvar.
    expect(chart.write(), ChordChart.parse(text).write());
    expect(out.bpm, 80);
    expect(out.startSeconds, 0.5);
  });

  test('A8: "Substituir" troca todos e mantém % onde o acorde repete', () {
    final chart = ChordChart.parse(text);
    final pr = ChordProposal(grid: grid, sections: [
      sec('Intro', 0, 0, ['Em', 'D', 'D', 'C']),
      sec('Verso', 1, 4, ['G', 'D', 'Em', 'C']),
      sec('Ponte', 2, 8, ['Am', 'F']),
    ]);
    final out = ChordChart.parse(applyChordProposal(chart, pr, replaceAll: true).write());
    expect(out.sections[0].bars.map((b) => b.repeatPrevious ? '%' : b.slots.first.chord), ['Em', 'D', '%', 'C']);
  });

  test('A8 (R11): sem seções cria "Música"; sem cifra cria a cifra com a grade', () {
    final pr = ChordProposal(grid: grid, key: 'G', newChart: true, sections: [
      sec('Música', -1, 0, ['G', 'D', 'Em', 'C', 'G C'], isNew: true),
    ]);
    final out = ChordChart.parse(applyChordProposal(null, pr).write());
    expect(out.bpm, 80);
    expect(out.startSeconds, 0.5);
    expect(out.key, 'G');
    expect(out.sections.single.name, 'Música');
    expect(out.sections.single.lines.length, 2);
    expect(out.sections.single.bars.last.slots.map((s) => s.chord), ['G', 'C']);
  });

  test('A8: seção "Final" depois do fim da cifra', () {
    final chart = ChordChart.parse('bpm: 80\n[Intro]\n| G | D |\n');
    final pr = ChordProposal(grid: grid, sections: [
      sec('Intro', 0, 0, ['G', 'D']),
      sec('Final', -1, 2, ['C', 'G'], isNew: true),
    ]);
    final out = ChordChart.parse(applyChordProposal(chart, pr).write());
    expect(out.sections.map((s) => s.name), ['Intro', 'Final']);
    expect(out.sections[1].bars.map((b) => b.slots.first.chord), ['C', 'G']);
  });

  test('A4: grafias brasileiras passam pelo leitor e transpõem', () {
    final c = ChordChart.parse('bpm: 60\n[A]\n| B°7 | Bm7(b5) | Am(7M) | C7M |\n');
    expect(c.sections.first.bars.map((b) => b.slots.first.chord), ['B°7', 'Bm7(b5)', 'Am(7M)', 'C7M']);
    expect(['B°7', 'Bm7(b5)', 'Am(7M)'].map((x) => transposeChord(x, 2)), ['C#°7', 'C#m7(b5)', 'Bm(7M)']);
  });

  test('grupos de classes: tétrades e inversões contam como a tríade', () {
    // C:maj = 1, C:maj7 = 8, C:7 = 9 → C maior (0); A:min7 = 9 × 14 + 6 → A menor (19).
    expect(groupedClassOf(1), 0);
    expect(groupedClassOf(8), 0);
    expect(groupedClassOf(9), 0);
    expect(groupedClassOf(9 * 14 + 6), 19);
    expect(groupedClassOf(168), kNoChordClass);
    expect(groupedClassOf(169), kNoChordClass);
  });

  test('compassos inteiros: sobra de menos de 1/4 não conta', () {
    final g = ChordGrid(bpm: 60, beatsPerBar: 4, startSeconds: 1);
    expect(g.barsUntil(1 + 4 * 10 + 0.9), 10);
    expect(g.barsUntil(1 + 4 * 10 + 1.0), 11);
  });

  test('A10: comparação tempo a tempo pela fundamental e maior/menor', () {
    expect(chordClass('D/F#'), chordClass('D'));
    expect(chordClass('Am7'), chordClass('Am'));
    expect(chordClass('C7M'), chordClass('C'));
    expect(chordClass('Bb'), chordClass('A#'));
    expect(chordClass(null), '-');
    expect(chordClass('Cm'), isNot(chordClass('C')));
    final ref = ChordChart.parse('bpm: 60\n[A]\n| G | D | Em | C |\n');
    ProposedBar bar(String c, double conf) => ProposedBar([for (final x in c.split(' ')) ChordSlot(x)], conf);
    final pr = ChordProposal(grid: ChordGrid(bpm: 60, beatsPerBar: 4, startSeconds: 0), sections: [
      ProposedSection(name: 'A', entryIndex: 0, pass: 0, startBar: 0, bars: [
        bar('G7', 0.9), bar('D/F#', 0.9), bar('E', 0.3), bar('C Am', 0.9),
      ]),
    ]);
    final cmp = compareChords(ref, pr);
    expect(cmp.beats, 16);
    expect(cmp.correctBeats, 10); // Em errado (4) e metade do último (2)
    expect(cmp.wrongBars, 2);
    expect(cmp.wrongFlagged, 1);
    expect(cmp.rightFlagged, 0);
    expect(cmp.passes, isFalse);
  });

  test('A6/R7: a volta que destoa numa [X x2] e numa referência; a definição fica', () {
    const t = '''
bpm: 80
[Refrão x2]
| - | - |
> Letra
[Verso]
| G | D |
[Refrão]
''';
    final chart = ChordChart.parse(t);
    ProposedSection s(String name, int entry, int pass, int bar, List<String> bars, {bool distinct = false}) =>
        ProposedSection(name: name, entryIndex: entry, pass: pass, startBar: bar, distinct: distinct, bars: [
          for (final b in bars) ProposedBar([ChordSlot(b)], 0.9),
        ]);
    final pr = ChordProposal(grid: grid, sections: [
      s('Refrão', 0, 0, 0, ['C', 'G']),
      s('Refrão (2)', 0, 1, 2, ['Am', 'F'], distinct: true),
      s('Verso', 1, 0, 4, ['G', 'D']),
      s('Refrão (3)', 2, 0, 6, ['E', 'B'], distinct: true),
    ]);
    final out = ChordChart.parse(applyChordProposal(chart, pr).write());
    expect(out.sections.map((x) => x.name), ['Refrão', 'Refrão (2)', 'Verso', 'Refrão (3)']);
    expect(out.sections[0].bars.map((b) => b.slots.single.chord), ['C', 'G']);
    expect(out.sections[1].bars.map((b) => b.slots.single.chord), ['Am', 'F']);
    expect(out.sections[1].lines.first.lyric, 'Letra');
    expect(out.sections[2].bars.map((b) => b.slots.single.chord), ['G', 'D'], reason: 'o Verso já tinha acordes');
    expect(out.sections[3].lines.first.lyric, 'Letra', reason: 'a referência leva a letra que herdava');
    // Sem "Substituir", uma seção já escrita não é separada (R10).
    final pr2 = ChordProposal(grid: grid, sections: [
      s('Refrão', 0, 0, 0, ['C', 'G']),
      s('Refrão', 0, 1, 2, ['C', 'G']),
      s('Verso', 1, 0, 4, ['A', 'E']),
      s('Refrão (2)', 2, 0, 6, ['E', 'B'], distinct: true),
    ]);
    final written = ChordChart.parse(t.replaceFirst('| - | - |', '| C | G |'));
    final out2 = ChordChart.parse(applyChordProposal(written, pr2).write());
    expect(out2.sections.map((x) => '${x.name}${x.repeat > 1 ? ' x${x.repeat}' : ''}'), ['Refrão x2', 'Verso', 'Refrão']);
  });

  test('grade com mudança de BPM: os compassos depois da mudança caem no tempo certo', () {
    // 120 BPM em 4/4 = 2 s por compasso; a partir do compasso 3 (índice 2), 60 BPM = 4 s.
    final g = ChordGrid(bpm: 120, beatsPerBar: 4, startSeconds: 1, tempoChanges: const [TempoChange(2, 60)]);
    expect(g.beatTime(0), 1);
    expect(g.beatTime(8), 5); // início do compasso 3
    expect(g.beatTime(12), 9); // início do compasso 4, já a 60 BPM
    expect(g.beatLength(10), 1);
    expect(g.barsUntil(1 + 2 * 2 + 4 * 3), 5);
    // Sem as mudanças, a grade acharia 10 compassos nesse mesmo áudio e erraria o tempo deles.
    expect(ChordGrid(bpm: 120, beatsPerBar: 4, startSeconds: 1).barsUntil(1 + 2 * 2 + 4 * 3), 8);
  });

  test('duas seções de mesmo nome com compassos próprios recebem acordes as duas', () {
    const t = """
bpm: 80
inicio: 0.5
[Refrão]
| - | - |
[Verso]
| G | D |
[Refrão]
| - | - |
""";
    final chart = ChordChart.parse(t);
    final pr = ChordProposal(grid: grid, sections: [
      sec('Refrão', 0, 0, ['C', 'G']),
      sec('Refrão', 2, 4, ['C', 'G']),
    ]);
    final out = ChordChart.parse(applyChordProposal(chart, pr).write());
    expect(out.sections.map((x) => x.bars.map((b) => b.slots.first.chord).toList()), [
      ['C', 'G'],
      ['G', 'D'],
      ['C', 'G'],
    ]);
  });
}
