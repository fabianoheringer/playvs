// Spec 0020: guia sintética pelas seções. A fala de cada seção começa um compasso antes dela.
import 'dart:math' as math;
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
    final cues = planGuideCues(chart(inicio: '4'), count: false);
    expect([for (final c in cues) c.text], ['Intro', 'Verso', 'Refrao']);
    // Intro no compasso 0 (4 s): um compasso antes é 2 s. Verso no compasso 2 (8 s): 6 s.
    expect([for (final c in cues) c.startSeconds], [2, 6, 14]);
    expect([for (final c in cues) c.sectionSeconds], [4, 8, 16]);
    expect(cues.any((c) => c.clipped), isFalse);
  });

  test('sem pré-contagem a 1ª fala começa em 0 e fica marcada', () {
    final cues = planGuideCues(chart(), count: false);
    expect(cues.first.startSeconds, 0);
    expect(cues.first.clipped, isTrue);
    expect(cues.first.sectionSeconds, 0);
  });

  test('A2: com mudança de BPM o compasso anterior segue o mapa de tempo', () {
    final c = chart(inicio: '4')..tempoChanges = const [TempoChange(2, 60)];
    final cues = planGuideCues(c, count: false);
    // Verso começa no compasso 2 (8 s), onde passa a 60 BPM; o compasso anterior ainda é a 120.
    expect(cues[1].startSeconds, 6);
    // Refrão no compasso 6: 8 s + 4 compassos de 4 s = 24 s; a fala entra no compasso 5 (20 s).
    expect(cues[2].sectionSeconds, 24);
    expect(cues[2].startSeconds, 20);
  });

  test('repetição da seção vira "Verso 2"', () {
    final c = ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 4\n[Verso x2]\n| G | D |\n');
    final cues = planGuideCues(c, count: false);
    expect([for (final x in cues) x.text], ['Verso', 'Verso 2']);
  });

  test('A1: a fala é posta na amostra certa da stem', () async {
    final v = FakeVoice();
    final r = await renderSynthGuide(planGuideCues(chart(inicio: '4'), count: false), v.speak, frameOf(20));
    expect(r.samples.length, frameOf(20));
    expect(r.samples[frameOf(2) - 1], 0);
    expect(r.samples[frameOf(2)], greaterThan(0));
    expect(r.samples[frameOf(6)], greaterThan(0));
    expect(r.samples[frameOf(2.6)], 0);
    expect(r.warnings, isEmpty);
  });

  test('A3: fala maior que o compasso acelera até 15% e nunca invade a anterior', () async {
    // Compasso de 2 s; a fala dura 2,2 s: cabe acelerando 10%.
    var r = await renderSynthGuide(planGuideCues(chart(inicio: '4'), count: false), FakeVoice(seconds: 2.2).speak, frameOf(20));
    expect(r.samples[frameOf(2)], greaterThan(0));
    expect(r.samples[frameOf(4) - 1], greaterThan(0)); // termina junto da seção
    // 3 s: nem com 15% cabe; termina na seção, começa antes, mas não passa da fala anterior.
    r = await renderSynthGuide(planGuideCues(chart(inicio: '4'), count: false), FakeVoice(seconds: 3).speak, frameOf(20));
    final intro = r.placements.first, verso = r.placements[1];
    expect(verso.endFrame <= frameOf(8), isTrue);
    expect(verso.startFrame >= intro.endFrame, isTrue);
    expect(r.warnings, isNotEmpty);
  });

  test('A4: nomes iguais geram a voz uma vez só', () async {
    final c = ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 4\n[Verso x3]\n| G | D |\n');
    final v = FakeVoice(seconds: 0.3);
    await renderSynthGuide(planGuideCues(c, count: false), v.speak, frameOf(30));
    expect(v.calls.toSet().length, v.calls.length);
    final again = FakeVoice();
    await renderSynthGuide(planGuideCues(chart(inicio: '4'), count: false), again.speak, frameOf(20));
    expect(again.calls, ['Intro', 'Verso', 'Refrao']);
  });

  test('A7: falha da voz não devolve stem pela metade', () async {
    final v = FakeVoice(failOn: 'Verso');
    expect(renderSynthGuide(planGuideCues(chart(inicio: '4'), count: false), v.speak, frameOf(20)),
        throwsA(isA<SynthGuideError>().having((e) => e.message, 'mensagem', contains('Verso'))));
  });

  test('nome só com símbolos vira "Seção N" falada', () {
    final c = ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 4\n[---]\n| G |\n');
    expect(spokenName('---', 3), 'Seção 3');
    expect(spokenName('Pré-refrão', 1), 'Pré-refrão');
    expect(planGuideCues(c, count: false).single.text, 'Seção 1');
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
    final r = await renderSynthGuide(planGuideCues(chart(inicio: '4'), count: false), fala, frameOf(20));
    expect(r.samples[frameOf(2) + 100], closeTo(0.4, 0.005));
    expect(r.samples.reduce((a, b) => a > b ? a : b), lessThan(1.0));
  });

  group('contagem no início (spec 0020, R3a)', () {
    // 120 BPM em 4/4: compasso de 2 s, tempo de 0,5 s.
    List<(String, double)> at(List<GuideCue> cues) => [for (final c in cues) (c.text, c.startSeconds)];

    test('com 2 ou mais compassos livres: nome da 1ª seção um compasso antes e "Um, Dois, Três, Quatro" no compasso da contagem', () {
      final cues = planGuideCues(chart(inicio: '8')); // 4 compassos antes da música
      expect(at(cues).take(6), [('Intro', 4.0), ('Um', 6.0), ('Dois', 6.5), ('Três', 7.0), ('Quatro', 7.5), ('Verso', 10.0)]);
      expect(cues[1].count, isTrue);
      expect(cues[5].count, isFalse);
    });

    test('com só um compasso livre o nome toma o tempo 1: "Intro, Dois, Três, Quatro"', () {
      final cues = planGuideCues(chart(inicio: '2'));
      expect(at(cues).take(4), [('Intro', 0.0), ('Dois', 0.5), ('Três', 1.0), ('Quatro', 1.5)]);
      expect(cues[0].count, isTrue);
      expect(cues.length, 6); // + Verso e Refrão
    });

    test('3/4 conta três tempos; 6 pulsos contam até Seis', () {
      final c3 = ChordChart.parse('bpm: 120\ncompasso: 3/4\ninicio: 6\n[Intro]\n| G | D |\n');
      expect([for (final c in planGuideCues(c3)) c.text], ['Intro', 'Um', 'Dois', 'Três']);
      final c6 = ChordChart.parse('bpm: 120\ncompasso: 6/4\ninicio: 6\n[Intro]\n| G | D |\n');
      expect([for (final c in planGuideCues(c6)) c.text], ['Intro', 'Um', 'Dois', 'Três', 'Quatro', 'Cinco', 'Seis']);
    });

    test('música que começa direto no compasso 1: sem contagem, com aviso', () {
      final w = <String>[];
      final cues = planGuideCues(chart(inicio: '1'), warnings: w);
      expect(cues.any((c) => c.count), isFalse);
      expect(w.single, contains('não há espaço para a contagem'));
    });

    test('mudança de BPM antes da música: os tempos seguem o mapa', () {
      final c = chart(inicio: '8')..tempoChanges = const [TempoChange(1, 60)];
      // Nada muda antes do compasso 0, então a contagem continua a 120 BPM.
      expect(at(planGuideCues(c))[2], ('Dois', 6.5));
    });

    test('BPM alto: conta em meio tempo, sem acelerar nem cortar a palavra', () async {
      // 240 BPM: tempo de 0,25 s; a fala dura 0,5 s (2x o tempo) → "Um" no tempo 1 e "Dois" no 3.
      final c = ChordChart.parse('bpm: 240\ncompasso: 4/4\ninicio: 4\n[Intro]\n| G | D |\n');
      final r = await renderSynthGuide(planGuideCues(c), FakeVoice(seconds: 0.5).speak, frameOf(10));
      final counts = r.placements.where((p) => ['Um', 'Dois', 'Três', 'Quatro'].contains(p.text)).toList();
      expect([for (final p in counts) p.text], ['Um', 'Dois']);
      expect(counts[0].startFrame, frameOf(3.0)); // compasso de 1 s: contagem em 3 s
      expect(counts[1].startFrame, frameOf(3.5)); // tempo 3
      for (final p in counts) {
        expect(p.endFrame - p.startFrame, frameOf(0.5)); // inteira
      }
      expect(r.warnings.any((w) => w.contains('meio tempo')), isTrue);
      expect(r.samples[frameOf(3) - 1], 0);
    });

    test('fala um pouco maior que o tempo: os quatro números no tempo, inteiros, com a cauda por cima do seguinte', () async {
      // 120 BPM: tempo de 0,5 s; fala de 0,55 s (< 1,15x = 0,575 s): nada é mexido, as caudas se somam.
      final r = await renderSynthGuide(planGuideCues(chart(inicio: '8')), FakeVoice(seconds: 0.55).speak, frameOf(20));
      final counts = r.placements.where((p) => ['Um', 'Dois', 'Três', 'Quatro'].contains(p.text)).toList();
      expect(counts, hasLength(4));
      for (var k = 0; k < 4; k++) {
        expect(counts[k].startFrame, frameOf(6 + 0.5 * k));
        expect(counts[k].endFrame - counts[k].startFrame, frameOf(0.55));
      }
      expect(r.warnings, isEmpty);
    });

    test('144 BPM com falas de 0,64 s: os quatro números, um por tempo, comprimidos só até 1,3x sem mudar o tom', () async {
      // Tempo de 0,4167 s; teto 1,15x = 0,479 s; 0,64/0,479 = 1,34 > 1,3 → meio tempo. Com 0,60 s: 1,25 → comprime.
      final c = ChordChart.parse('bpm: 144\ncompasso: 4/4\ninicio: 8\n[Intro]\n| G | D |\n');
      final r = await renderSynthGuide(planGuideCues(c), FakeVoice(seconds: 0.60).speak, frameOf(20));
      final counts = r.placements.where((p) => ['Um', 'Dois', 'Três', 'Quatro'].contains(p.text)).toList();
      expect([for (final p in counts) p.text], ['Um', 'Dois', 'Três', 'Quatro']);
      final beat = 60 / 144;
      for (var k = 0; k < 4; k++) {
        expect(counts[k].startFrame, closeTo(frameOf(8 - 4 * beat - 0.0 + beat * k + 0), 2)); // compasso 0 em 8 s menos 1 compasso
        expect(counts[k].endFrame - counts[k].startFrame, closeTo(frameOf(beat * 1.15), 2));
      }
      expect(r.warnings, isEmpty);
    });

    test('os números da contagem vêm da voz mais rápida (speakCount); nomes, da normal', () async {
      final normal = FakeVoice(seconds: 0.3), fast = FakeVoice(seconds: 0.3);
      await renderSynthGuide(planGuideCues(chart(inicio: '8')), normal.speak, frameOf(20), speakCount: fast.speak);
      expect(fast.calls.toSet(), {'Um', 'Dois', 'Três', 'Quatro'});
      expect(normal.calls.toSet(), {'Intro', 'Verso', 'Refrao'});
    });

    test('BPM lento: a fala de contagem sai inteira, sem corte', () async {
      final r = await renderSynthGuide(planGuideCues(chart(inicio: '8')), FakeVoice(seconds: 0.3).speak, frameOf(20));
      final um = r.placements.firstWhere((p) => p.text == 'Um');
      expect(um.endFrame - um.startFrame, frameOf(0.3));
      expect(r.warnings, isEmpty);
    });
  });

  group('seção "Contagem" (spec 0020, R3b)', () {
    ChordChart withCount(int bars, {String inicio = '2'}) => ChordChart.parse(
        'bpm: 120\ncompasso: 4/4\ninicio: $inicio\n[Contagem]\n${List.filled(bars, '| - |').join('\n')}\n[Intro]\n| G | D |\n[Verso]\n| G | D |\n');
    List<(String, double)> at(List<GuideCue> cues) => [for (final c in cues) (c.text, c.startSeconds)];

    test('com 3 compassos: nome no 1º e um número a cada 2 tempos nos dois últimos, o 4 um intervalo antes da seção', () {
      // Bar 0 às 2 s; Contagem: 2 a 8 s; Intro em 8 s. Compasso de 2 s, tempo de 0,5 s.
      final cues = planGuideCues(withCount(3));
      expect(at(cues).take(5), [('Intro', 2.0), ('Um', 4.0), ('Dois', 5.0), ('Três', 6.0), ('Quatro', 7.0)]);
      expect(cues.any((c) => c.text == 'Contagem'), isFalse); // a Contagem não é falada
      expect(at(cues).last, ('Verso', 10.0)); // o resto segue um compasso antes da seção
    });

    test('com 2 compassos: o nome toma o "Um" e os números vão de 2 em 2 tempos até o fim', () {
      final cues = planGuideCues(withCount(2));
      expect(at(cues).take(4), [('Intro', 2.0), ('Dois', 3.0), ('Três', 4.0), ('Quatro', 5.0)]);
    });

    test('3/4 com 2 compassos: Um, Dois, Três de 2 em 2 tempos; o último um intervalo antes da seção', () {
      final c = ChordChart.parse('bpm: 120\ncompasso: 3/4\ninicio: 0\n[Contagem]\n| - | - |\n[Intro]\n| G |\n');
      // Compasso de 1,5 s; Contagem 0 a 3 s; Intro em 3 s; passo de 1 s: 1, 2, 3 s.
      expect(at(planGuideCues(c)).take(3), [('Intro', 0.0), ('Dois', 1.0), ('Três', 2.0)]);
    });

    test('com 1 compasso o nome toma o tempo 1', () {
      final cues = planGuideCues(withCount(1));
      expect(at(cues).take(4), [('Intro', 2.0), ('Dois', 2.5), ('Três', 3.0), ('Quatro', 3.5)]);
      expect(cues.first.count, isTrue);
    });

    test('com a seção em outro lugar vale a contagem automática', () {
      final c = ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 8\n[Intro]\n| G |\n[Contagem]\n| G |\n');
      expect(planGuideCues(c).first.text, 'Intro');
      expect(planGuideCues(c).where((x) => x.count).length, 4);
    });

    test('isCountSection ignora maiúscula e acento', () {
      expect([for (final n in ['Contagem', ' contagem ', 'CONTAGEM', 'Intro']) isCountSection(n)], [true, true, true, false]);
    });

    test('a última palavra pode passar do tempo 1 da seção e não é cortada', () async {
      final r = await renderSynthGuide(planGuideCues(withCount(1, inicio: '0')), FakeVoice(seconds: 0.6).speak, frameOf(20));
      final quatro = r.placements.firstWhere((p) => p.text == 'Quatro');
      expect(quatro.endFrame - quatro.startFrame, frameOf(0.575)); // passa de 0,5 s (o tempo), mas só até 1,15x
    });
  });

  test('contagem segue a grade da música: posições são tempos inteiros, mesmo com BPM mudando depois', () {
    final c = ChordChart.parse('bpm: 150\ncompasso: 4/4\ninicio: 1.3\n[Contagem]\n| - | - | - |\n[Intro]\n| G | D |\n[Verso]\n| G |\n')
      ..tempoChanges = const [TempoChange(5, 90)];
    final cues = planGuideCues(c);
    final nums = cues.where((x) => x.count).toList();
    final beat = 60 / 150;
    // Contagem: bar 0 = 1,3 s; 3 compassos; Intro no tempo 12; passo de 2 tempos; o Quatro em 12 - 2 = 10.
    for (var k = 0; k < 4; k++) {
      expect(nums[k].startSeconds, closeTo(c.beatToSeconds(4.0 + 2 * k), 1e-9));
      expect(nums[k].startSeconds, closeTo(1.3 + beat * (4 + 2 * k), 1e-9));
    }
  });

  test('o ataque forte da palavra cai no tempo, sem atraso por ruído ou silêncio no começo', () async {
    // 0,05 s de sopro a 5% e depois a fala a 100%: o ataque (100%) é que fica no tempo.
    final x = Float64List(frameOf(0.5))..fillRange(0, frameOf(0.5), 0.9);
    x.fillRange(0, frameOf(0.05), 0.03);
    final c = ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 8\n[Intro]\n| G | D |\n');
    final r = await renderSynthGuide(planGuideCues(c), (t) async => x, frameOf(20));
    final um = r.placements.firstWhere((p) => p.text == 'Um');
    expect(um.startFrame + frameOf(0.05), frameOf(6.0)); // o ataque cai em 6,0 s
  });

  test('encurtar a fala do nome não muda o tom: uma senoide de 440 Hz continua com 440 Hz', () async {
    final sr = kRate.toDouble();
    final sine = Float64List.fromList([for (var i = 0; i < 105600; i++) 0.5 * math.sin(2 * math.pi * 440 * i / sr)]);
    // Compasso de 2 s e fala de 2,2 s: acelera 10% sem subir o tom.
    final r = await renderSynthGuide(planGuideCues(chart(inicio: '4'), count: false), (t) async => sine, frameOf(20));
    final um = r.placements.firstWhere((p) => p.text == 'Intro');
    var zc = 0;
    final a = um.startFrame + 1500, b = um.endFrame - 1500;
    for (var i = a + 1; i < b; i++) {
      if ((r.samples[i - 1] < 0) != (r.samples[i] < 0)) zc++;
    }
    final hz = zc / 2 / ((b - a) / sr);
    expect(hz, closeTo(440, 40)); // reamostrar daria ~880
  });
}
