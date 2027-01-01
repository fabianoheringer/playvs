// Acordes pelo áudio (spec 0008), com stems sintéticas: A1 a A8 e A11. Precisam dos pesos do
// BTC em PLAYVS_BTC_WEIGHTS (o CI converte); sem eles, falham.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/app_data.dart';
import 'package:playvs/model/chord_audio.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/chord_compare.dart';
import 'package:playvs/model/chord_model.dart';
import 'package:playvs/model/chord_suggest.dart';
import 'package:playvs/ui/chord_audio_dialog.dart';

import 'support/synth_stems.dart';

late ChordModel model;
late Directory tmp;

Song songWith(SynthSong s, {bool drums = false, bool voice = false, bool withBass = true}) {
  final dir = Directory(p.join(tmp.path, 's${DateTime.now().microsecondsSinceEpoch}'))..createSync();
  final stems = <StemInfo>[];
  void add(String name, List<double> x, String role) {
    writeWavF32(p.join(dir.path, '$name.wav'), x is Float32List ? x : Float32List.fromList(x));
    stems.add(StemInfo(id: name, file: '$name.wav', role: role, bus: 1));
  }

  add('teclas', s.keys, 'teclas');
  if (withBass) add('baixo', s.bass, 'baixo');
  if (drums) add('bateria', s.drums, 'bateria');
  if (voice) add('voz', s.voice, 'voz');
  // Click e guia nunca entram: um ruído alto neles mudaria tudo.
  add('click', s.drums, 'click');
  return Song(id: 'x', title: 'x', folder: dir.path, manifestPath: '', stems: stems);
}

ChordProposal run(Song song, ChordGrid grid, {ChordChart? chart, String? key}) {
  final fr = analyzeChordAudio(chordStemsOf(song), model);
  return suggestChords(fr, grid, chart: chart, key: key);
}

List<String> barsOf(ChordProposal pr) => [for (final s in pr.sections) for (final b in s.bars) b.format()];

void main() {
  setUpAll(() {
    final w = Platform.environment['PLAYVS_BTC_WEIGHTS'];
    if (w == null || !File(w).existsSync()) fail('PLAYVS_BTC_WEIGHTS não aponta para o btc-large-v1.bin');
    model = ChordModel.loadFile(w);
    tmp = Directory.systemTemp.createTempSync('acordes');
  });
  tearDownAll(() => tmp.deleteSync(recursive: true));

  test('A1: G D Em C a 72 BPM em 4/4', () {
    final bars = [for (var r = 0; r < 2; r++) ...[for (final c in ['G', 'D', 'Em', 'C']) [ch(c, 4)]]];
    final s = synthSong(bars, bpm: 72);
    final pr = run(songWith(s), ChordGrid(bpm: 72, beatsPerBar: 4, startSeconds: 1.0));
    expect(barsOf(pr), ['G', 'D', 'Em', 'C', 'G', 'D', 'Em', 'C']);
  });

  test('A1: G D Em C a 140 BPM em 3/4', () {
    final bars = [for (var r = 0; r < 3; r++) ...[for (final c in ['G', 'D', 'Em', 'C']) [ch(c, 3)]]];
    final s = synthSong(bars, bpm: 140, beatsPerBar: 3);
    final pr = run(songWith(s), ChordGrid(bpm: 140, beatsPerBar: 3, startSeconds: 1.0));
    expect(barsOf(pr), [for (var r = 0; r < 3; r++) ...['G', 'D', 'Em', 'C']]);
  });

  test('A1: trocas no meio do compasso (C:2 G:2 | Am:3 F:1)', () {
    final bars = [
      for (var r = 0; r < 3; r++) ...[
        [ch('C', 2), ch('G', 2)],
        [ch('Am', 3), ch('F', 1)],
      ],
    ];
    final s = synthSong(bars, bpm: 72);
    final pr = run(songWith(s), ChordGrid(bpm: 72, beatsPerBar: 4, startSeconds: 1.0));
    expect(barsOf(pr), [for (var r = 0; r < 3; r++) ...['C G', 'Am:3 F:1']]);
  });

  test('A2/A11: inversão pelo baixo', () {
    final bars = [
      [ch('G', 4)],
      [ch('D', 4, bass: 42)], // F#2 sob D
      [ch('Em', 4)],
      [ch('C', 2), ch('G', 2, bass: 43)], // baixo em G nos tempos de G: sem C/G
      [ch('C', 4, bass: 36)],
      [ch('D', 4)],
    ];
    final s = synthSong(bars, bpm: 72);
    final pr = run(songWith(s), ChordGrid(bpm: 72, beatsPerBar: 4, startSeconds: 1.0));
    expect(barsOf(pr), ['G', 'D/F#', 'Em', 'C G', 'C', 'D']);
  });

  test('A3: maior e menor não se trocam; silêncio é sem acorde', () {
    final bars = [
      [ch('C', 4)],
      [ch('Cm', 4)],
      [ch('C', 4)],
      [const SynthChord([], 4)],
      [ch('Cm', 4)],
    ];
    final s = synthSong(bars, bpm: 72);
    final pr = run(songWith(s), ChordGrid(bpm: 72, beatsPerBar: 4, startSeconds: 1.0));
    expect(barsOf(pr), ['C', 'Cm', 'C', '-', 'Cm']);
  });

  test('A4: tétrades claras são achadas', () {
    final bars = [for (var r = 0; r < 2; r++) ...[for (final c in ['C7M', 'Am7', 'Dm7', 'G7']) [ch(c, 4)]]];
    final s = synthSong(bars, bpm: 72, extraWeak: -6);
    final pr = run(songWith(s), ChordGrid(bpm: 72, beatsPerBar: 4, startSeconds: 1.0));
    final got = barsOf(pr);
    // As m7 saem como m7. Em C7M e G7 o BTC às vezes prefere a tríade com timbre sintético; a
    // fundamental e o maior/menor precisam estar certos (R4), e a tétrade é desejável (R5).
    expect([got[1], got[2], got[5], got[6]], ['Am7', 'Dm7', 'Am7', 'Dm7']);
    expect([got[0], got[4]], everyElement(anyOf('C', 'C7M')));
    expect([got[3], got[7]], everyElement(anyOf('G', 'G7')));
  });

  test('A5: bateria e voz não mudam o resultado; click fica de fora', () {
    final bars = [for (var r = 0; r < 2; r++) ...[for (final c in ['G', 'D', 'Em', 'C']) [ch(c, 4)]]];
    final s = synthSong(bars, bpm: 72);
    final song = songWith(s, drums: true, voice: true);
    final st = chordStemsOf(song);
    expect(st.harmony.map(p.basename), unorderedEquals(['teclas.wav', 'baixo.wav']));
    expect(st.bass.map(p.basename), ['baixo.wav']);
    final pr = run(song, ChordGrid(bpm: 72, beatsPerBar: 4, startSeconds: 1.0));
    expect(barsOf(pr), ['G', 'D', 'Em', 'C', 'G', 'D', 'Em', 'C']);
  });

  test('último refrão um tom acima: a volta ganha compassos próprios e mantém a letra', () {
    final verse = [for (final c in ['G', 'D', 'Em', 'C']) [ch(c, 4)]];
    final chorus = [for (final c in ['C', 'G', 'D', 'G']) [ch(c, 4)]];
    final up = [for (final c in ['D', 'A', 'E', 'A']) [ch(c, 4)]];
    final s = synthSong([...verse, ...chorus, ...chorus, ...up], bpm: 90);
    final chart = ChordChart.parse('''
bpm: 90
[Verso]
| - | - | - | - |
[Refrão x3]
| - | - | - | - |
> Letra do refrão
''');
    final pr = run(songWith(s), ChordGrid(bpm: 90, beatsPerBar: 4, startSeconds: 1.0), chart: chart);
    expect([for (final x in pr.sections) x.name], ['Verso', 'Refrão', 'Refrão', 'Refrão (2)']);
    expect(pr.sections[3].distinct, isTrue);
    final again = ChordChart.parse(applyChordProposal(chart, pr).write());
    expect([for (final x in again.sections) '${x.name}${x.repeat > 1 ? ' x${x.repeat}' : ''}'], ['Verso', 'Refrão x2', 'Refrão (2)']);
    expect(again.sections[1].bars.map((b) => b.slots.single.chord), ['C', 'G', 'D', 'G']);
    expect(again.sections[2].bars.map((b) => b.slots.single.chord), ['D', 'A', 'E', 'A']);
    expect(again.sections[2].lines.first.lyric, 'Letra do refrão');
  });

  test('A6: seções de mesmo nome juntas; a que destoa ganha sufixo', () {
    final verse = [for (final c in ['G', 'D', 'Em', 'C']) [ch(c, 4)]];
    final chorus = [for (final c in ['C', 'G', 'D', 'G']) [ch(c, 4)]];
    final other = [for (final c in ['Am', 'F', 'C', 'G']) [ch(c, 4)]];
    final s = synthSong([...verse, ...chorus, ...chorus, ...chorus, ...other], bpm: 90);
    final chart = ChordChart.parse('''
bpm: 90
[Verso]
| - | - | - | - |
[Refrão x2]
| - | - | - | - |
> Letra do refrão
[Refrão]
[Refrão]
''');
    final pr = run(songWith(s), ChordGrid(bpm: 90, beatsPerBar: 4, startSeconds: 1.0), chart: chart);
    expect([for (final x in pr.sections) x.name], ['Verso', 'Refrão', 'Refrão', 'Refrão', 'Refrão (2)']);
    expect(pr.sections[0].bars.map((b) => b.format()), ['G', 'D', 'Em', 'C']);
    expect(pr.sections[1].bars.map((b) => b.format()), ['C', 'G', 'D', 'G']);
    expect(pr.sections[3].bars.map((b) => b.format()), ['C', 'G', 'D', 'G']);
    expect(pr.sections[4].bars.map((b) => b.format()), ['Am', 'F', 'C', 'G']);
    final out = applyChordProposal(chart, pr);
    final text = out.write();
    final again = ChordChart.parse(text);
    expect([for (final x in again.sections) '${x.name}${x.repeat > 1 ? ' x${x.repeat}' : ''}'],
        // O [Refrão] que a pessoa escreveu fica separado; só o que o app criou vira x2 (R10).
        ['Verso', 'Refrão x2', 'Refrão', 'Refrão (2)']);
    final r2 = again.sections[3];
    expect(r2.bars.map((b) => b.slots.single.chord), ['Am', 'F', 'C', 'G']);
    expect(r2.lines.first.lyric, 'Letra do refrão');
  });

  test('A7: grafia pelo tom', () {
    final bars = [for (var r = 0; r < 2; r++) ...[for (final c in ['F', 'A#', 'C', 'Dm']) [ch(c, 4)]]];
    final s = synthSong(bars, bpm: 72);
    final pr = run(songWith(s), ChordGrid(bpm: 72, beatsPerBar: 4, startSeconds: 1.0), key: 'F');
    expect(barsOf(pr).take(4), ['F', 'Bb', 'C', 'Dm']);
    final s2 = synthSong([for (var r = 0; r < 2; r++) ...[for (final c in ['E', 'F#m', 'A', 'B']) [ch(c, 4)]]], bpm: 72);
    final pr2 = run(songWith(s2), ChordGrid(bpm: 72, beatsPerBar: 4, startSeconds: 1.0), key: 'E');
    expect(barsOf(pr2).take(4), ['E', 'F#m', 'A', 'B']);
  });

  test('A10 (ferramenta): comparar a pasta com a cifra conferida grava o relatório', () {
    final bars = [for (var r = 0; r < 2; r++) ...[for (final c in ['G', 'D', 'Em', 'C']) [ch(c, 4)]]];
    final s = synthSong(bars, bpm: 72);
    final song = songWith(s);
    File(p.join(song.folder, 'playvs.cifra.txt'))
        .writeAsStringSync('bpm: 72\ninicio: 1\ntom: G\n[Verso x2]\n| G | D | Em | C |\n');
    final text = compareSongFolder(song.folder, weights: Platform.environment['PLAYVS_BTC_WEIGHTS']);
    expect(text, contains('Tempos certos (fundamental e maior/menor): 32 de 32 (100.0%)'));
    expect(text, contains('Resultado: passa'));
    expect(File(p.join(song.folder, 'playvs-acordes-comparacao.txt')).existsSync(), isTrue);
  });

  test('análise no isolate de verdade, com progresso e cancelamento', () async {
    final bars = [for (var r = 0; r < 2; r++) ...[for (final c in ['G', 'D', 'Em', 'C']) [ch(c, 4)]]];
    final song = songWith(synthSong(bars, bpm: 72));
    final w = Platform.environment['PLAYVS_BTC_WEIGHTS']!;
    final stages = <String>{};
    final fr = await ChordAudioDeps().analyze(chordStemsOf(song), w, (s, f) => stages.add(s), Completer<void>());
    expect(stages, contains('Reconhecendo os acordes'));
    final pr = suggestChords(fr, ChordGrid(bpm: 72, beatsPerBar: 4, startSeconds: 1.0));
    expect(barsOf(pr), ['G', 'D', 'Em', 'C', 'G', 'D', 'Em', 'C']);
    final cancel = Completer<void>();
    final f = ChordAudioDeps().analyze(chordStemsOf(song), w, (_, _) {}, cancel);
    cancel.complete();
    await expectLater(f, throwsA(isA<ChordAnalysisCancelled>()));
    // Pesos que não existem: erro com o motivo, sem travar.
    await expectLater(ChordAudioDeps().analyze(chordStemsOf(song), '/nao/existe.bin', (_, _) {}, Completer<void>()),
        throwsA(isA<ChordAudioError>()));
  });
}
