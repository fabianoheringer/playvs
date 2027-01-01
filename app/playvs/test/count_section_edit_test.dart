// Spec 0020, R3b: "Contagem aqui" cria a seção e recua o Início; "Tirar Contagem" desfaz.
import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/tempo_map.dart';

ChordChart base() => ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 10\n[Intro]\n| G | D |\n[Verso]\n| Em | C |\n')
  ..tempoChanges = const [TempoChange(3, 100)];

void main() {
  test('cria a Contagem até o compasso 1 e mantém o resto no mesmo ponto do áudio', () {
    final c = base();
    final introAt = c.beatToSeconds(0);
    final versoAt = c.beatToSeconds(8);
    final n = c.addCountSection(6.2); // compasso de 2 s: 10 - 6.2 = 3.8 s ≈ 2 compassos
    expect(n, 2);
    expect(c.sections.first.name, 'Contagem');
    expect(c.startSeconds, 6.0);
    final t = c.timeline().sections;
    expect(t.map((s) => s.name), ['Contagem', 'Intro', 'Verso']);
    expect(c.beatToSeconds(t[1].startBeat), closeTo(introAt, 1e-9));
    expect(c.beatToSeconds(t[2].startBeat), closeTo(versoAt, 1e-9));
    expect(c.tempoChanges.single, const TempoChange(5, 100)); // âncora acompanhou
    expect(c.hasCountSection, isTrue);
    expect(ChordChart.parse(c.write()).startSeconds, 6.0); // sobrevive a salvar e abrir
  });

  test('tirar a Contagem devolve o Início e as âncoras', () {
    final c = base()..addCountSection(6.0);
    expect(c.removeCountSection(), 2);
    expect(c.startSeconds, 10.0);
    expect(c.tempoChanges.single, const TempoChange(3, 100));
    expect(c.sections.first.name, 'Intro');
  });

  test('erros: ponto depois do compasso 1, sem espaço e Contagem repetida', () {
    expect(() => base().addCountSection(10.5), throwsA(isA<ChordChartError>()));
    final tight = ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 1\n[Intro]\n| G |\n');
    expect(() => tight.addCountSection(0), throwsA(isA<ChordChartError>()));
    final c = base()..addCountSection(6.0);
    expect(() => c.addCountSection(2), throwsA(isA<ChordChartError>()));
    expect(() => base().removeCountSection(), throwsA(isA<ChordChartError>()));
  });

  test('pouco áudio antes: limita aos compassos que cabem', () {
    final c = base()..startSeconds = 5;
    expect(c.addCountSection(0), 2); // 5 s = 2 compassos de 2 s (sobra 1 s)
    expect(c.startSeconds, 1.0);
  });
}
