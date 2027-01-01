// Spec 0020: guia sintética pelas seções. A fala de cada seção começa um compasso antes dela.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/pad_click.dart' show kRate;
import 'package:playvs/model/synth_guide.dart';
import 'package:playvs/model/tempo_map.dart';

ChordChart chart({String inicio = '0'}) => ChordChart.parse('''
bpm: 120
compasso: 4/4
inicio: $inicio
[Intro]
| G | D |
[Verso]
| G | D | Em | C |
[Refrao]
| G | D |
''');

int frameOf(double s) => (s * kRate).round();

/// Voz falsa: um pulso de [seconds] s com o comprimento do texto, contando as chamadas.
class FakeVoice {
  FakeVoice({this.seconds = 0.5, this.failOn});
  final double seconds;
  final String? failOn;
  final calls = <String>[];
  Future<Float64List> speak(String text) async {
    calls.add(text);
    if (text == failOn) throw const SynthGuideError('sem voz');
    return Float64List(frameOf(seconds))..fillRange(0, frameOf(seconds), 0.5);
  }
}

void main() {
  test('A1: a fala começa um compasso antes de cada seção (120 BPM, 4/4: compasso de 2 s)', () {
    final cues = planGuideCues(chart(inicio: '4'));
    expect([for (final c in cues) c.text], ['Intro', 'Verso', 'Refrao']);
    // Intro no compasso 0 (4 s): um compasso antes é 2 s. Verso no compasso 2 (8 s): 6 s.
    expect([for (final c in cues) c.startSeconds], [2, 6, 14]);
    expect([for (final c in cues) c.sectionSeconds], [4, 8, 16]);
    expect(cues.any((c) => c.clipped), isFalse);
  });

  test('sem pré-contagem a 1ª fala começa em 0 e fica marcada', () {
    final cues = planGuideCues(chart());
    expect(cues.first.startSeconds, 0);
    expect(cues.first.clipped, isTrue);
    expect(cues.first.sectionSeconds, 0);
  });

  test('A2: com mudança de BPM o compasso anterior segue o mapa de tempo', () {
    final c = chart(inicio: '4')..tempoChanges = const [TempoChange(2, 60)];
    final cues = planGuideCues(c);
    // Verso começa no compasso 2 (8 s), onde passa a 60 BPM; o compasso anterior ainda é a 120.
    expect(cues[1].startSeconds, 6);
    // Refrão no compasso 6: 8 s + 4 compassos de 4 s = 24 s; a fala entra no compasso 5 (20 s).
    expect(cues[2].sectionSeconds, 24);
    expect(cues[2].startSeconds, 20);
  });

  test('repetição da seção vira "Verso 2"', () {
    final c = ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 4\n[Verso x2]\n| G | D |\n');
    final cues = planGuideCues(c);
    expect([for (final x in cues) x.text], ['Verso', 'Verso 2']);
  });

  test('A1: a fala é posta na amostra certa da stem', () async {
    final v = FakeVoice();
    final r = await renderSynthGuide(planGuideCues(chart(inicio: '4')), v.speak, frameOf(20));
    expect(r.samples.length, frameOf(20));
    expect(r.samples[frameOf(2) - 1], 0);
    expect(r.samples[frameOf(2)], greaterThan(0));
    expect(r.samples[frameOf(6)], greaterThan(0));
    expect(r.samples[frameOf(2.6)], 0);
    expect(r.warnings, isEmpty);
  });

  test('A3: fala maior que o compasso acelera até 15% e nunca invade a anterior', () async {
    // Compasso de 2 s; a fala dura 2,2 s: cabe acelerando 10%.
    var r = await renderSynthGuide(planGuideCues(chart(inicio: '4')), FakeVoice(seconds: 2.2).speak, frameOf(20));
    expect(r.samples[frameOf(2)], greaterThan(0));
    expect(r.samples[frameOf(4) - 1], greaterThan(0)); // termina junto da seção
    // 3 s: nem com 15% cabe; termina na seção, começa antes, mas não passa da fala anterior.
    r = await renderSynthGuide(planGuideCues(chart(inicio: '4')), FakeVoice(seconds: 3).speak, frameOf(20));
    final intro = r.placements.first, verso = r.placements[1];
    expect(verso.endFrame <= frameOf(8), isTrue);
    expect(verso.startFrame >= intro.endFrame, isTrue);
    expect(r.warnings, isNotEmpty);
  });

  test('A4: nomes iguais geram a voz uma vez só', () async {
    final c = ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 4\n[Verso x3]\n| G | D |\n');
    final v = FakeVoice(seconds: 0.3);
    await renderSynthGuide(planGuideCues(c), v.speak, frameOf(30));
    expect(v.calls.toSet().length, v.calls.length);
    final again = FakeVoice();
    await renderSynthGuide(planGuideCues(chart(inicio: '4')), again.speak, frameOf(20));
    expect(again.calls, ['Intro', 'Verso', 'Refrao']);
  });

  test('A7: falha da voz não devolve stem pela metade', () async {
    final v = FakeVoice(failOn: 'Verso');
    expect(renderSynthGuide(planGuideCues(chart(inicio: '4')), v.speak, frameOf(20)),
        throwsA(isA<SynthGuideError>().having((e) => e.message, 'mensagem', contains('Verso'))));
  });

  test('nome só com símbolos vira "Seção N" falada', () {
    final c = ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 4\n[---]\n| G |\n');
    expect(spokenName('---', 3), 'Seção 3');
    expect(spokenName('Pré-refrão', 1), 'Pré-refrão');
    expect(planGuideCues(c).single.text, 'Seção 1');
  });

  test('guia sintética sai +6 dB mais alta, sem passar de 1,0 nos picos', () {
    expect(softLimit(0.2), closeTo(0.4, 0.005)); // região linear: só o ganho de 2x
    expect(softLimit(-0.3), closeTo(-0.6, 0.005));
    for (final x in [0.5, 0.9, 1.0, -1.0, 3.0]) {
      expect(softLimit(x).abs(), lessThan(1.0));
    }
    expect(softLimit(0.9), greaterThan(0.9)); // o pico normalizado em 0,9 ainda sobe, sem clip duro
    expect(softLimit(0.0), 0);
    // Monotônica: um pico maior nunca sai menor.
    var prev = 0.0;
    for (var i = 1; i <= 100; i++) {
      final y = softLimit(i / 50);
      expect(y, greaterThanOrEqualTo(prev));
      prev = y;
    }
  });

  test('o WAV da guia leva o ganho: fala de 0,2 sai em 0,4', () async {
    Future<Float64List> fala(String t) async => Float64List(frameOf(0.5))..fillRange(0, frameOf(0.5), 0.2);
    final r = await renderSynthGuide(planGuideCues(chart(inicio: '4')), fala, frameOf(20));
    expect(r.samples[frameOf(2) + 100], closeTo(0.4, 0.005));
    expect(r.samples.reduce((a, b) => a > b ? a : b), lessThan(1.0));
  });
}
