// Spec 0004, A6 (arquivo de cifra) e a parte de transposição do A5.
import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/chord_chart.dart';

const exemplo = '''
formato: 1
tom: G
bpm: 72
compasso: 4/4
inicio: 2.5

[Intro]
| G | D | Em | C |

[Verso 1]
| G | D/F# | Em C | C:3 D:1 |
> Primeira linha da letra
| G | D | % | C |
> Segunda linha

[Refrão x2]
| C | D | G | Em |

[Verso 1]
''';

void main() {
  test('lê o exemplo da spec', () {
    final c = ChordChart.parse(exemplo);
    expect(c.key, 'G');
    expect(c.bpm, 72);
    expect(c.beatsPerBar, 4);
    expect(c.startSeconds, 2.5);
    expect(c.sections.map((s) => s.name), ['Intro', 'Verso 1', 'Refrão', 'Verso 1']);
    expect(c.sections[2].repeat, 2);
    expect(c.sections[3].isReference, isTrue);

    final t = c.timeline();
    // Intro 4 + Verso 8 + Refrão 4x2 + Verso de novo 8 = 28 compassos.
    expect(t.totalBeats, 28 * 4);
    expect(t.sections.map((s) => s.name), ['Intro', 'Verso 1', 'Refrão', 'Refrão (2)', 'Verso 1']);
    expect(t.sections[4].startBeat, 20 * 4);

    // Compasso "Em C": dois tempos cada; "C:3 D:1": 3 e 1.
    final verso = t.chords.where((x) => x.sectionIndex == 1).toList();
    expect(verso[2].chord, 'Em');
    expect(verso[2].beats, 2);
    expect(verso[3].chord, 'C');
    expect(verso[3].startBeat, 16 + 8 + 2);
    expect(verso[4].beats, 3);
    expect(verso[5].chord, 'D');
    expect(verso[5].beats, 1);
    // % repete o compasso anterior (D).
    expect(verso.where((x) => x.barIndex == 10).single.chord, 'D');

    // Letra presa ao primeiro compasso da linha de acordes de cima, e repetida na seção reaproveitada.
    expect(t.lyrics.map((l) => l.text), ['Primeira linha da letra', 'Segunda linha', 'Primeira linha da letra', 'Segunda linha']);
    expect(t.lyrics[0].barIndex, 4);
    expect(t.lyrics[1].barIndex, 8);
    expect(t.lyrics[2].barIndex, 20);

    expect(c.beatToSeconds(0), 2.5);
    expect(c.beatToSeconds(72), closeTo(62.5, 1e-9));
  });

  test('gravar e ler de novo dá o mesmo', () {
    final a = ChordChart.parse(exemplo);
    final text = a.write();
    final b = ChordChart.parse(text);
    expect(b.write(), text);
    final ta = a.timeline(), tb = b.timeline();
    expect(tb.chords.map((c) => '${c.chord}@${c.startBeat}+${c.beats}'), ta.chords.map((c) => '${c.chord}@${c.startBeat}+${c.beats}'));
    expect(tb.lyrics.map((l) => l.text), ta.lyrics.map((l) => l.text));
    expect(text, contains('| G | D | % | C |'));
    expect(text, contains('C:3 D:1'));
    expect(text, contains('[Refrão x2]'));
  });

  test('erros dizem a linha', () {
    void expectError(String text, int line, String part) {
      try {
        ChordChart.parse(text);
        fail('deveria falhar: $text');
      } on ChordChartError catch (e) {
        expect(e.line, line, reason: e.toString());
        expect(e.message, contains(part));
      }
    }

    expectError('tom: G\n[A]\n| G |', 1, 'bpm');
    expectError('bpm: 72\n[A]\n| H |', 3, 'acorde desconhecido');
    expectError('bpm: 72\n[A]\n| G:3 D:3 |', 3, 'somam');
    expectError('bpm: 72\n[A]\n| G ', 3, 'termina com |');
    expectError('bpm: 72\n| G |', 2, 'antes de qualquer seção');
    expectError('bpm: 72\n[A]\n| % |', 3, '% sem compasso');
    expectError('formato: 2\nbpm: 72', 1, 'mais novo');
    expectError('bpm: 72\ncompasso: 4/3', 2, 'compasso inválido');
    expectError('bpm: 72\n[A]\n| G |\nbobagem', 4, 'não reconhecida');
    expectError('bpm: 72\n[B]', 1, 'não tem compassos');
  });

  test('compasso 6/8 e sem acorde', () {
    final c = ChordChart.parse('bpm: 120\ncompasso: 6/8\n[A]\n| - | G D |');
    final t = c.timeline();
    expect(t.chords[0].chord, isNull);
    expect(t.chords[0].beats, 6);
    expect(t.chords[2].startBeat, 9);
  });

  test('transposição: tom +2 leva D para E, com a grafia do tom de destino', () {
    expect(transposeChord('D', 2), 'E');
    expect(transposeChord('D/F#', 2), 'E/G#');
    expect(transposeChord('Em7', 2), 'F#m7');
    expect(semitonesBetween('G', 'A'), 2);
    expect(transposeKey('G', 2), 'A');
    expect(transposeKey('C', 3), 'Eb');
    expect(transposeChord('G', 3, targetKey: 'Bb'), 'Bb');
    expect(transposeChord('C#m', 0, targetKey: 'Bb'), 'Dbm');
    expect(transposeChord('Bb', -1, targetKey: 'A'), 'A');
    expect(transposeChord('C', 1, targetKey: 'Dm'), 'Db');
    expect(transposeKey('Am', 5), 'Dm');
    expect(transposeKey('Am', 1), 'Bbm');
  });
}
