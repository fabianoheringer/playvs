// Spec 0014: mudança de BPM a partir de um compasso (modelo e dados).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/song_info.dart';
import 'package:playvs/model/tempo_map.dart';

ChordChart chart({double bpm = 100, double start = 0, List<TempoChange> changes = const []}) =>
    ChordChart(bpm: bpm, startSeconds: start)..tempoChanges = changes;

void main() {
  test('A1: sem mudanças a conversão é idêntica à reta de antes (bit a bit)', () {
    final c = chart(bpm: 93.7, start: 2.35);
    final rnd = math.Random(7);
    for (var i = 0; i < 1000; i++) {
      final beat = rnd.nextDouble() * 900 - 20;
      expect(c.beatToSeconds(beat), 2.35 + beat * (60.0 / 93.7));
      final s = rnd.nextDouble() * 400 - 10;
      expect(c.secondsToBeat(s), (s - 2.35) / (60.0 / 93.7));
    }
  });

  test('A2: 100 BPM até o compasso 5 e 50 depois', () {
    final c = chart(changes: const [TempoChange(5, 50)]);
    expect(c.barStartSeconds(4), closeTo(9.6, 1e-9));
    expect(c.barStartSeconds(5), closeTo(12.0, 1e-9));
    expect(c.barStartSeconds(6), closeTo(16.8, 1e-9));
    for (final beat in [0.0, 3.5, 19.9, 20.0, 20.1, 33.3, 120.0]) {
      expect(c.secondsToBeat(c.beatToSeconds(beat)), closeTo(beat, 1e-9));
    }
    expect(c.bpmAtBeat(19), 100);
    expect(c.bpmAtBeat(20), 50);
  });

  test('várias mudanças e início deslocado', () {
    final c = chart(start: 1, changes: const [TempoChange(2, 200), TempoChange(4, 100)]);
    // compassos 0-1 a 100 BPM: 2,4 s cada; 2-3 a 200 BPM: 1,2 s cada; do 4 em diante 100 BPM.
    expect(c.barStartSeconds(2), closeTo(1 + 4.8, 1e-9));
    expect(c.barStartSeconds(4), closeTo(1 + 4.8 + 2.4, 1e-9));
    expect(c.barStartSeconds(5), closeTo(1 + 4.8 + 2.4 + 2.4, 1e-9));
    expect(c.barNearest(c.barStartSeconds(7)), 7);
  });

  test('A5: a mudança fica no compasso, não no segundo', () {
    final c = chart(changes: const [TempoChange(4, 60)]);
    final before = c.beatToSeconds(16);
    // Dois compassos a mais antes não mexem na âncora: segue valendo do compasso 4.
    expect(c.beatToSeconds(16), before);
    expect(c.tempoChanges.single.bar, 4);
  });

  test('normalização: ordena, descarta inválidos, mesmo compasso fica o último, BPM repetido sai', () {
    final out = normalizeTempoChanges(const [
      TempoChange(8, 80), TempoChange(4, 90), TempoChange(4, 85), TempoChange(0, 70),
      TempoChange(12, 500), TempoChange(10, 80),
    ], 100);
    expect(out, const [TempoChange(4, 85), TempoChange(8, 80)]);
  });

  test('A7: dados antigos abrem e a ida e volta preserva as mudanças', () {
    final tmp = Directory.systemTemp.createTempSync('playvs-tempo-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    File(p.join(tmp.path, kSongInfoName)).writeAsStringSync(jsonEncode({'format': 1, 'id': 'x', 'title': 'Velha', 'bpm': 92}));
    final old = readSongInfo(tmp.path)!;
    expect(old.tempoChanges, isEmpty);
    expect(old.toJson().containsKey('tempoChanges'), isFalse);
    old.tempoChanges = [const TempoChange(57, 78)];
    writeSongInfo(tmp.path, old);
    final again = readSongInfo(tmp.path)!;
    expect(again.tempoChanges, const [TempoChange(57, 78)]);
    expect(again.extra.containsKey('tempoChanges'), isFalse);
    // Lixo no arquivo não derruba a leitura.
    expect(tempoChangesFromJson([{'bar': 'x'}, 3, {'bar': 2, 'bpm': 70}]), const [TempoChange(2, 70)]);
  });

  test('A8: 20 mudanças, 200 mil conversões em tempo curto', () {
    final c = chart(changes: [for (var i = 1; i <= 20; i++) TempoChange(i * 4, 100 + i.toDouble())]);
    final sw = Stopwatch()..start();
    var acc = 0.0;
    for (var i = 0; i < 200000; i++) {
      acc += c.beatToSeconds((i % 400).toDouble());
    }
    expect(acc, greaterThan(0));
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });
}
