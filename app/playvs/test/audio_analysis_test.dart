// Spec 0004, A16 (R19): BPM, início e compasso pelo click, e tom pelos stems, com WAVs sintéticos.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/app_data.dart';
import 'package:playvs/model/audio_analysis.dart';
import 'package:playvs/model/chord_audio.dart';

/// WAV PCM 16 bits mono ou float 32 estéreo a 48 kHz.
void writeWav(String path, Float64List x, {bool float = false, int channels = 1, int rate = 48000}) {
  final bps = float ? 4 : 2;
  final data = ByteData(x.length * bps * channels);
  for (var i = 0; i < x.length; i++) {
    for (var c = 0; c < channels; c++) {
      final o = (i * channels + c) * bps;
      if (float) {
        data.setFloat32(o, x[i], Endian.little);
      } else {
        data.setInt16(o, (x[i].clamp(-1.0, 1.0) * 32767).round(), Endian.little);
      }
    }
  }
  final h = ByteData(44);
  void tag(int o, String s) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  h.setUint32(4, 36 + data.lengthInBytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, float ? 3 : 1, Endian.little);
  h.setUint16(22, channels, Endian.little);
  h.setUint32(24, rate, Endian.little);
  h.setUint32(28, rate * channels * bps, Endian.little);
  h.setUint16(32, channels * bps, Endian.little);
  h.setUint16(34, bps * 8, Endian.little);
  tag(36, 'data');
  h.setUint32(40, data.lengthInBytes, Endian.little);
  File(path).writeAsBytesSync([...h.buffer.asUint8List(), ...data.buffer.asUint8List()]);
}

Float64List click({
  required double bpm,
  required double start,
  required int beatsPerBar,
  double seconds = 60,
  bool accentByPitch = false,
}) {
  const rate = 48000;
  final x = Float64List((seconds * rate).round());
  final period = 60 / bpm;
  for (var n = 0; ; n++) {
    final t = start + n * period;
    final at = (t * rate).round();
    if (at >= x.length) break;
    final down = n % beatsPerBar == 0;
    final f = down ? 2000.0 : 1000.0;
    final amp = accentByPitch ? 0.6 : (down ? 0.9 : 0.45);
    for (var k = 0; k < 960 && at + k < x.length; k++) {
      x[at + k] = amp * math.exp(-k / 200) * math.sin(2 * math.pi * f * k / rate);
    }
  }
  return x;
}

double midiHz(int m) => 440 * math.pow(2, (m - 69) / 12).toDouble();

/// Acordes (notas MIDI), 2 s cada, com o baixo uma oitava abaixo da fundamental.
Float64List chords(List<List<int>> seq) {
  const rate = 48000;
  final x = Float64List(seq.length * 2 * rate);
  for (var c = 0; c < seq.length; c++) {
    final notes = [seq[c].first - 12, ...seq[c]];
    for (var i = 0; i < 2 * rate; i++) {
      var v = 0.0;
      for (final m in notes) {
        v += math.sin(2 * math.pi * midiHz(m) * i / rate);
      }
      x[c * 2 * rate + i] = 0.15 * v;
    }
  }
  return x;
}

void main() {
  endLimitTests();
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('playvs-analise-'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('click a 72 BPM em 4/4 com acento de volume: BPM, início e compasso', () {
    final f = p.join(dir.path, 'click.wav');
    writeWav(f, click(bpm: 72, start: 1.25, beatsPerBar: 4));
    final t = detectClickTempo(readClickEnvelope(f))!;
    expect(t.bpm, 72);
    expect(t.startSeconds, closeTo(1.25, 0.002));
    expect(t.beatsPerBar, 4);
    expect(t.varies, isFalse);
  });

  test('click a 128,5 BPM em 3/4 com acento só de agudo, float estéreo, começando no 2º tempo', () {
    final f = p.join(dir.path, 'click.wav');
    // A primeira batida é o tempo 2: o primeiro tempo forte vem 2 batidas depois.
    final period = 60 / 128.5;
    final x = click(bpm: 128.5, start: 0.5 - period, beatsPerBar: 3, accentByPitch: true);
    // Apaga a batida antes de 0,5 s (o tempo 1 que não existe).
    for (var i = 0; i < (0.45 * 48000).round(); i++) {
      x[i] = 0;
    }
    writeWav(f, x, float: true, channels: 2);
    final t = detectClickTempo(readClickEnvelope(f))!;
    expect(t.bpm, closeTo(128.5, 0.01));
    expect(t.beatsPerBar, 3);
    expect(t.startSeconds, closeTo(0.5 + 2 * period, 0.002));
  });

  /// Click que muda de andamento no meio: [bpmA] nos primeiros [barsA] compassos, depois [bpmB].
  Float64List clickWithChange({required double bpmA, required double bpmB, required int barsA, required int bars}) {
    const rate = 48000;
    final x = Float64List((90 * rate));
    var t = 1.0;
    for (var n = 0; n < bars * 4; n++) {
      final at = (t * rate).round();
      final down = n % 4 == 0;
      for (var k = 0; k < 960 && at + k < x.length; k++) {
        x[at + k] = (down ? 0.9 : 0.45) * math.exp(-k / 200) * math.sin(2 * math.pi * (down ? 2000.0 : 1000.0) * k / rate);
      }
      t += 60 / (n < barsA * 4 ? bpmA : bpmB);
    }
    return x;
  }

  test('spec 0014, A6: click que desacelera de 92 para 78 vira 1 mudança no compasso certo', () {
    final f = p.join(dir.path, 'click.wav');
    writeWav(f, clickWithChange(bpmA: 92, bpmB: 78, barsA: 10, bars: 20));
    final env = readClickEnvelope(f);
    // Com um andamento que muda a reta única não serve: o BPM único não sai, mas o plano sai.
    final plan = detectTempoPlan(env, startSeconds: 1.0, beatsPerBar: 4)!;
    expect(plan.bpm, closeTo(92, 0.1));
    expect(plan.changes.length, 1);
    expect(plan.changes.single.bar, inInclusiveRange(9, 11));
    expect(plan.changes.single.bpm, closeTo(78, 0.1));
  });

  test('spec 0014, A6: click firme não gera mudança', () {
    final f = p.join(dir.path, 'click.wav');
    writeWav(f, click(bpm: 92, start: 1, beatsPerBar: 4));
    final env = readClickEnvelope(f);
    expect(detectTempoPlan(env, startSeconds: 1, beatsPerBar: 4), isNull);
  });

  test('tom: G maior (G C D G) e Mi menor (Em Am B7 Em)', () {
    final g = p.join(dir.path, 'teclas.wav');
    writeWav(
      g,
      chords([
        [67, 71, 74], [60, 64, 67], [62, 66, 69], [67, 71, 74], //
        [64, 67, 71], [60, 64, 67], [62, 66, 69], [67, 71, 74],
      ]),
    );
    expect(detectKey(readTonalMix([g])), 'G');
    final e = p.join(dir.path, 'piano.wav');
    writeWav(
      e,
      chords([
        [64, 67, 71], [57, 60, 64], [59, 63, 66, 69], [64, 67, 71], //
        [64, 67, 71], [57, 60, 64], [59, 63, 66, 69], [64, 67, 71],
      ]),
    );
    expect(detectKey(readTonalMix([e])), 'Em');
  });

  test('a música inteira: click e stems tonais, sem a bateria e a guia; nome da pasta como reserva', () {
    final folder = p.join(dir.path, 'Minha musica (Tom A) 90 BPM');
    Directory(folder).createSync();
    writeWav(p.join(folder, 'click.wav'), click(bpm: 75, start: 0.8, beatsPerBar: 4, seconds: 20));
    writeWav(
      p.join(folder, 'teclas.wav'),
      chords([
        [67, 71, 74],
        [60, 64, 67],
        [62, 66, 69],
        [67, 71, 74],
      ]),
    );
    final song = Song(
      id: 'x',
      title: 'Minha musica',
      folder: folder,
      manifestPath: p.join(folder, 'm.json'),
      stems: [
        StemInfo(id: 'click', file: 'click.wav', role: 'click', bus: 0),
        StemInfo(id: 'guia', file: 'guia.wav', role: 'guide', bus: 0),
        StemInfo(id: 'bateria', file: 'nao-existe.wav', role: 'bateria', bus: 1),
        StemInfo(id: 'teclas', file: 'teclas.wav', role: 'teclas', bus: 1),
      ],
    );
    final req = AnalysisRequest.forSong(song);
    expect(req.tonalFiles, [p.join(folder, 'teclas.wav')]);
    final a = analyzeSongFiles(AnalysisRequest.fromList(req.toList()));
    // O click vale mais que o nome para o BPM; o nome vale mais que o áudio para o tom.
    expect(a.bpm, 75);
    expect(a.bpmSource, 'click');
    expect(a.startSeconds, closeTo(0.8, 0.002));
    expect(a.key, 'A');
    expect(a.keySource, 'nome');
    final back = SongAnalysis.fromJson(a.toJson());
    expect(back.bpm, 75);
    expect(back.beatsPerBar, 4);
  });

  test('nomes: "72 BPM", "bpm_120", "Tom Bb", "key F#m"', () {
    expect(guessFromNames(['Grande e Forte - 72 BPM']).bpm, 72);
    expect(guessFromNames(['click_bpm_120.wav']).bpm, 120);
    expect(guessFromNames(['Musica Tom Bb']).key, 'Bb');
    expect(guessFromNames(['x key F#m']).key, 'F#m');
    expect(guessFromNames(['Tomada']).key, isNull);
  });
}

// Fim marcado na Montagem: a análise lê só até ele, mesmo que os arquivos sejam mais longos.
void endLimitTests() {
  test('click e tom leem só até o fim marcado', () {
    final dir = Directory.systemTemp.createTempSync('fim');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = p.join(dir.path, 'a.wav');
    writeWav(f, Float64List(48000 * 20)..fillRange(0, 48000 * 20, 0.1));
    expect(readClickEnvelope(f).peak.length, closeTo(20000, 2));
    expect(readClickEnvelope(f, maxSeconds: 5).peak.length, closeTo(5000, 2));
    expect(readTonalMix([f]).samples.length, 12000 * 20);
    expect(readTonalMix([f], maxSeconds: 5).samples.length, 12000 * 5);
  });

  test('pedido de análise leva o fim marcado', () {
    final song = Song(id: 'x', title: 'x', folder: '/m', manifestPath: '', frames: 48000 * 100, endFrame: 48000 * 30, stems: [
      StemInfo(id: 'teclas', file: 't.wav', role: 'teclas', bus: 1),
    ]);
    final req = AnalysisRequest.forSong(song);
    expect(req.maxSeconds, 30);
    expect(AnalysisRequest.fromList(req.toList()).maxSeconds, 30);
    expect(chordStemsOf(song).maxSeconds, 30);
    song.endFrame = null;
    expect(AnalysisRequest.forSong(song).maxSeconds, isNull);
    expect(chordStemsOf(song).maxSeconds, isNull);
  });
}
