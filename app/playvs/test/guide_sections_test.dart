// Spec 0006: falas da guia, nomes, encaixe nos compassos e aplicação na cifra (A1 a A6),
// com voz sintética (ruído com envelope) em silêncio.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/guide_audio.dart';
import 'package:playvs/model/guide_sections.dart';

/// Áudio de [seconds] s a [rate] Hz com "falas" (ruído modulado a -18 dBFS) nos trechos dados,
/// sobre um piso de ruído a -75 dBFS.
Float32List fakeGuide(double seconds, List<(double, double)> speech, {int rate = kGuideRate, int seed = 7}) {
  final rnd = math.Random(seed);
  final x = Float32List((seconds * rate).round());
  for (var i = 0; i < x.length; i++) {
    x[i] = (rnd.nextDouble() * 2 - 1) * 0.0002;
  }
  for (final (a, b) in speech) {
    for (var i = (a * rate).round(); i < (b * rate).round() && i < x.length; i++) {
      final t = i / rate;
      final env = 0.5 + 0.5 * math.sin(2 * math.pi * 4 * t).abs();
      x[i] += (rnd.nextDouble() * 2 - 1) * 0.2 * env;
    }
  }
  return x;
}

void main() {
  group('A1: falas da guia', () {
    test('acha cada fala com o começo e o fim em até 20 ms', () {
      final speech = [(0.5, 1.1), (7.0, 7.6), (16.0, 16.5), (30.2, 31.0)];
      final cues = detectCues(fakeGuide(40, speech));
      expect(cues.length, speech.length);
      for (var i = 0; i < speech.length; i++) {
        expect(cues[i].start, closeTo(speech[i].$1, 0.02));
        expect(cues[i].end, closeTo(speech[i].$2, 0.02));
      }
    });

    test('palavras com pausa curta são uma fala só; trecho curto demais é ignorado', () {
      final cues = detectCues(fakeGuide(10, [(1.0, 1.4), (1.6, 2.0), (5.0, 5.05)]));
      expect(cues.length, 1);
      expect(cues.first.start, closeTo(1.0, 0.02));
      expect(cues.first.end, closeTo(2.0, 0.02));
    });

    test('silêncio digital não tem falas', () {
      expect(detectCues(Float32List(16000 * 5)), isEmpty);
    });
  });

  group('A2: nome pelo texto ouvido', () {
    test('o nome é o que foi falado, com número em algarismos', () {
      expect(classifyCue('Intro').name, 'Intro');
      expect(classifyCue(' Verso 2.').name, 'Verso 2');
      expect(classifyCue('Verso dois').name, 'Verso 2');
      expect(classifyCue('Verse one').name, 'Verse 1');
      expect(classifyCue('Chorus!').name, 'Chorus');
      expect(classifyCue('REFRÃO').name, 'Refrão');
      expect(classifyCue('Pré-refrão').name, 'Pré-refrão');
      expect(classifyCue('Pre-chorus').name, 'Pre-Chorus');
      expect(classifyCue('Turnaround.').name, 'Turnaround');
      expect(classifyCue('Turn around').name, 'Turnaround');
      expect(classifyCue('TurnAround').name, 'Turnaround');
      expect(classifyCue('Bridge').name, 'Bridge');
      expect(classifyCue('Ponte').name, 'Ponte');
      expect(classifyCue('Outro').name, 'Outro');
      expect(classifyCue('Interlúdio').name, 'Interlúdio');
      expect(classifyCue('Agora o refrão').name, 'Refrão');
      expect(classifyCue('Refrão final').name, 'Refrão final');
      expect(classifyCue('Chorus. One, two, three, four').name, 'Chorus');
      expect(classifyCue('Verse 2. Two, three, four').name, 'Verse 2');
      expect(classifyCue('Turnaround').kind, CueKind.section);
    });

    test('contagem, "de novo" e texto desconhecido', () {
      expect(classifyCue('1, 2, 3, 4').kind, CueKind.count);
      expect(classifyCue('um dois três quatro').kind, CueKind.count);
      expect(classifyCue('One, two').kind, CueKind.count);
      expect(classifyCue('De novo').kind, CueKind.again);
      expect(classifyCue('Again').kind, CueKind.again);
      expect(classifyCue('Coral.').kind, CueKind.unknown);
      expect(classifyCue('Coral.').name, 'Coral');
      expect(classifyCue('isso não é o nome de nada').name, isNull);
      expect(classifyCue('').kind, CueKind.unknown);
    });
  });

  group('A3: compasso de começo', () {
    // 120 BPM, 4/4: compasso de 2 s; o compasso 1 (índice 0) começa em 1 s.
    int bar(double a, double b) => cueStartBar(GuideCue(a, b), bpm: 120, beatsPerBar: 4, startSeconds: 1);

    test('fala no compasso de antes: a seção começa no compasso seguinte', () {
      expect(bar(7.0, 7.6), 4); // tempo 1 do compasso de índice 3
      expect(bar(8.0, 8.5), 4); // tempo 3
      expect(bar(6.96, 7.5), 4); // fala 40 ms adiantada
      expect(bar(6.6, 7.8), 4); // fala longa que começa no fim do compasso anterior
    });

    test('fala durante a contagem, antes do compasso 1, é o compasso 1', () {
      expect(bar(0.1, 0.6), 0);
    });

    test('total de compassos ignora sobra de menos de 1/4', () {
      expect(totalBars(61.3, bpm: 120, beatsPerBar: 4, startSeconds: 1), 30);
      expect(totalBars(62.0, bpm: 120, beatsPerBar: 4, startSeconds: 1), 31);
    });
  });

  group('A4: proposta', () {
    final cues = [
      GuideCue(0.1, 0.6), // Intro, durante a contagem
      GuideCue(0.8, 2.6), // contagem
      GuideCue(7.0, 7.6), // Verso 1 -> compasso 4
      GuideCue(16.0, 16.5), // Refrão -> compasso 8
      GuideCue(24.0, 24.4), // de novo -> compasso 12
      GuideCue(33.0, 33.4), // sem nome -> compasso 17
    ];
    test('nomes falados, contagem fora, "de novo", palavra solta e frase sem nome', () {
      final s = suggestSections(cues, ['Intro', '1, 2, 3, 4', 'Verse 1', 'Chorus', 'Again', 'Turn around'],
          bpm: 120, beatsPerBar: 4, startSeconds: 1);
      expect([for (final x in s) x.name], ['Intro', 'Verse 1', 'Chorus', 'Chorus', 'Turnaround']);
      final t = suggestSections(cues.sublist(5), ['e agora vamos todos juntos cantar'],
          bpm: 120, beatsPerBar: 4, startSeconds: 1);
      expect([for (final x in t) x.name], ['Intro', 'Seção 1']);
      expect([for (final x in s) x.startBar], [0, 4, 8, 12, 17]);
      expect(s[1].heard, 'Verse 1');
    });

    test('sem reconhecimento: seções sem nome e Intro no começo', () {
      final s = suggestSections(cues.sublist(2, 4), [null, null], bpm: 120, beatsPerBar: 4, startSeconds: 1);
      expect([for (final x in s) x.name], ['Intro', 'Seção 1', 'Seção 2']);
      expect([for (final x in s) x.startBar], [0, 4, 8]);
      expect(s.first.cue, isNull);
    });
  });

  group('A5: aplicar na cifra', () {
    ChordChart base() => ChordChart.parse('''
tom: G
bpm: 120
compasso: 4/4
inicio: 1

[Intro]
| G | D | Em | C |

[Refrão]
| C | D | G | Em |
> Letra do refrão
| C | D | G | G |
''');

    test('seções com os tamanhos certos; acordes e letra da seção de mesmo nome e tamanho', () {
      final rows = [
        SuggestedSection(name: 'Intro', startBar: 0),
        SuggestedSection(name: 'Verso 1', startBar: 4),
        SuggestedSection(name: 'Refrão', startBar: 12),
        SuggestedSection(name: 'Refrão', startBar: 20),
        SuggestedSection(name: 'Final', startBar: 28),
      ];
      final out = applySuggestions(base(), rows, songBars: 30);
      expect([for (final s in out.sections) s.name], ['Intro', 'Verso 1', 'Refrão', 'Final']);
      expect(out.sections[2].repeat, 2);
      expect([for (final s in out.sections) out.definitionOf(s).bars.length], [4, 8, 8, 2]);
      // Intro de 4 compassos traz os acordes; Refrão tinha 8 e tem 8: traz a letra também.
      expect(out.sections[0].bars.map((b) => b.slots.first.chord), ['G', 'D', 'Em', 'C']);
      expect(out.sections[2].lines.first.lyric, 'Letra do refrão');
      expect(out.sections[1].bars.every((b) => b.slots.single.chord == null), isTrue);
      expect(out.bpm, 120);
      expect(out.key, 'G');
      // O texto gravado relê igual (o que o Palco vai ler).
      final again = ChordChart.parse(out.write());
      expect(again.timeline().totalBeats, 30 * 4);
    });

    test('seção desmarcada some e a anterior fica com os compassos dela', () {
      final rows = [
        SuggestedSection(name: 'Intro', startBar: 0),
        SuggestedSection(name: 'Seção 1', startBar: 4)..include = false,
        SuggestedSection(name: 'Refrão', startBar: 8),
      ];
      final out = applySuggestions(base(), rows, songBars: 16);
      expect([for (final s in out.sections) s.name], ['Intro', 'Refrão']);
      expect([for (final s in out.sections) s.bars.length], [8, 8]);
      // Intro com 8 compassos (antes 4): os 4 acordes que cabem e 4 sem acorde.
      expect(out.sections[0].bars.map((b) => b.slots.first.chord), ['G', 'D', 'Em', 'C', null, null, null, null]);
    });

    test('% no começo da seção copiada não repete a seção de antes', () {
      final c = ChordChart.parse('bpm: 100\n[Intro]\n| G |\n[Ponte]\n| % | D |\n');
      final out = applySuggestions(c, [
        SuggestedSection(name: 'Verso', startBar: 0),
        SuggestedSection(name: 'Ponte', startBar: 3),
      ], songBars: 5);
      final again = ChordChart.parse(out.write());
      expect(again.sections[1].bars.first.slots.first.chord, 'G');
      expect(again.sections[1].bars.first.repeatPrevious, isFalse);
    });
  });

  group('A6: leitura da guia', () {
    test('WAV de 48 kHz, 24 bits, estéreo vira mono a 16 kHz com as falas no lugar', () {
      final dir = Directory.systemTemp.createTempSync('playvs-guia-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final src = fakeGuide(6, [(2.0, 2.8)], rate: 48000);
      final path = '${dir.path}/guia.wav';
      final frames = src.length;
      final b = BytesBuilder();
      void u32(int v) => b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
      void u16(int v) => b.add((ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List());
      b.add('RIFF'.codeUnits);
      u32(36 + frames * 6);
      b.add('WAVEfmt '.codeUnits);
      u32(16);
      u16(1);
      u16(2);
      u32(48000);
      u32(48000 * 6);
      u16(6);
      u16(24);
      b.add('data'.codeUnits);
      u32(frames * 6);
      for (var i = 0; i < frames; i++) {
        final v = (src[i] * 8388607).round();
        for (var ch = 0; ch < 2; ch++) {
          b.add([v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff]);
        }
      }
      File(path).writeAsBytesSync(b.toBytes());
      final mono = readGuideMono16k(path);
      expect(mono.length, frames ~/ 3);
      final cues = detectCues(mono);
      expect(cues.length, 1);
      expect(cues.first.start, closeTo(2.0, 0.02));
      expect(cues.first.end, closeTo(2.8, 0.02));
    });

    test('a descida para 16 kHz corta acima de 8 kHz', () {
      double rmsOf(double hz) {
        final x = Float32List(48000);
        for (var i = 0; i < x.length; i++) {
          x[i] = math.sin(2 * math.pi * hz * i / 48000);
        }
        final y = downsample48to16(x);
        var s = 0.0;
        for (var i = 1000; i < y.length - 1000; i++) {
          s += y[i] * y[i];
        }
        return math.sqrt(s / (y.length - 2000));
      }

      expect(rmsOf(1000), closeTo(math.sqrt1_2, 0.02));
      expect(rmsOf(12000), lessThan(0.01));
    });

    test('taxa diferente de 48 kHz é recusada com o motivo', () {
      final dir = Directory.systemTemp.createTempSync('playvs-guia-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/g.wav';
      final b = BytesBuilder();
      void u32(int v) => b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
      void u16(int v) => b.add((ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List());
      b.add('RIFF'.codeUnits);
      u32(36 + 4);
      b.add('WAVEfmt '.codeUnits);
      u32(16);
      u16(1);
      u16(1);
      u32(44100);
      u32(88200);
      u16(2);
      u16(16);
      b.add('data'.codeUnits);
      u32(4);
      b.add([0, 0, 0, 0]);
      File(path).writeAsBytesSync(b.toBytes());
      expect(() => readGuideMono16k(path), throwsA(isA<GuideAudioError>()));
    });
  });

  group('A10: pré-contagem', () {
    test('"1, 2, 3, 4" a 120 BPM: o 1º compasso começa um tempo depois do "4"', () {
      final g = fakeGuide(20, [(0.5, 0.7), (1.0, 1.2), (1.5, 1.7), (2.0, 2.2), (9.0, 9.6)]);
      final c = detectCountIn(g, bpm: 120)!;
      expect(c.words, 4);
      expect(c.start, closeTo(0.5, 0.02));
      expect(c.firstBar, closeTo(2.5, 0.02));
    });

    test('contagem de dois compassos ("1 . 2 . 1 2 3 4"): vale a parte em cada tempo', () {
      final g = fakeGuide(20, [(0.0, 0.2), (1.0, 1.2), (2.0, 2.2), (2.5, 2.7), (3.0, 3.2), (3.5, 3.7)]);
      final c = detectCountIn(g, bpm: 120)!;
      expect(c.firstBar, closeTo(4.0, 0.02));
    });

    test('sem palavras no ritmo do BPM não há pré-contagem', () {
      expect(detectCountIn(fakeGuide(20, [(1.0, 1.6), (5.0, 5.5), (9.0, 9.6)]), bpm: 120), isNull);
      expect(detectCountIn(fakeGuide(20, [(0.5, 0.7), (1.3, 1.5), (2.0, 2.2)]), bpm: 120), isNull);
    });

    test('falas antes do 1º compasso saem da proposta, a não ser que digam uma seção', () {
      final count = CountIn([0.5, 1.0, 1.5, 2.0], 0.5);
      final cues = [GuideCue(0.3, 0.45), GuideCue(0.5, 2.2), GuideCue(6.6, 7.0)];
      final s = suggestSections(cues, [null, null, null],
          bpm: 120, beatsPerBar: 4, startSeconds: count.firstBar, countIn: count);
      expect([for (final x in s) x.name], ['Intro', 'Seção 1']);
      final t = suggestSections(cues, ['Intro', '1 2 3 4', 'Verso'],
          bpm: 120, beatsPerBar: 4, startSeconds: count.firstBar, countIn: count);
      expect([for (final x in t) x.name], ['Intro', 'Verso']);
      expect(t.last.startBar, 3); // fala em 6,6 s; compassos de 2 s a partir de 2,5 s
    });
  });
}
