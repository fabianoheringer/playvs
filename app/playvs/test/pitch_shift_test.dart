// Spec 0019: tom do áudio ao adicionar na setlist.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/engine/fake_engine.dart';
import 'package:playvs/model/app_data.dart';
import 'package:playvs/model/importer.dart';
import 'package:playvs/model/pitch_shift.dart';

import 'helpers.dart';

Float32List sine(double hz, int frames) =>
    Float32List.fromList([for (var i = 0; i < frames; i++) 0.5 * math.sin(2 * math.pi * hz * i / 48000)]);

/// Frequência estimada pelos cruzamentos de zero (subindo) no trecho do meio.
double freqOf(Float32List x) {
  final a = x.length ~/ 4, b = x.length * 3 ~/ 4;
  var n = 0;
  int? first, last;
  for (var i = a + 1; i < b; i++) {
    if (x[i - 1] < 0 && x[i] >= 0) {
      first ??= i;
      last = i;
      n++;
    }
  }
  return (n - 1) * 48000 / (last! - first!);
}

void writeWav(String path, List<Float32List> chs) => File(path).writeAsBytesSync(wavPcm24(chs));

void main() {
  test('A1: +2 e -2 mantém duração e 48 kHz', () {
    final x = sine(440, 48000 * 2);
    for (final n in [2, -2]) {
      final y = pitchShift([x], n);
      expect(y.single.length, x.length);
    }
    final dir = Directory.systemTemp.createTempSync('playvs-tom-');
    addTearDown(() => dir.deleteSync(recursive: true));
    writeWav(p.join(dir.path, 'a.wav'), [x, x]);
    final back = readWavChannels(p.join(dir.path, 'a.wav'));
    expect(back.length, 2);
    expect(back[0].length, x.length);
    final raf = File(p.join(dir.path, 'a.wav')).openSync();
    addTearDown(raf.closeSync);
    final bytes = raf.readSync(44);
    expect(ByteData.sublistView(bytes).getUint32(24, Endian.little), 48000);
  });

  test('A2: 440 Hz sobe/desce para a frequência esperada (±10 cents)', () {
    final x = sine(440, 48000 * 2);
    for (final n in [2, -3, 5]) {
      final f = freqOf(pitchShift([x], n).single);
      final want = 440 * math.pow(2, n / 12);
      final cents = 1200 * math.log(f / want) / math.ln2;
      expect(cents.abs(), lessThan(10), reason: 'n=$n f=$f want=$want');
    }
  });

  test('stemFollowsKey: click, guia, pad e bateria ficam como estão', () {
    StemInfo s(String id, String role, int bus) => StemInfo(id: id, file: '$id.wav', role: role, bus: bus);
    expect(stemFollowsKey(s('click', 'click', 0)), isFalse);
    expect(stemFollowsKey(s('guia', 'guide', 0)), isFalse);
    expect(stemFollowsKey(s('pad', 'pad', 0)), isFalse);
    expect(stemFollowsKey(s('bateria', 'bateria', 1)), isFalse);
    expect(stemFollowsKey(s('kick', 'kick', 1)), isFalse);
    expect(stemFollowsKey(s('voz', 'voz', 1)), isTrue);
    expect(stemFollowsKey(s('baixo', 'baixo', 1)), isTrue);
  });

  group('com arquivos', () {
    late Directory dir;
    late Song song;
    final orig = <String, Uint8List>{};

    setUp(() {
      dir = Directory.systemTemp.createTempSync('playvs-tom-');
      final names = ['click', 'guia', 'bateria', 'voz', 'teclas'];
      for (final n in names) {
        writeWav(p.join(dir.path, '$n.wav'), [sine(220, 48000)]);
        orig[n] = File(p.join(dir.path, '$n.wav')).readAsBytesSync();
      }
      song = Song(
        id: 's1',
        title: 'M',
        folder: dir.path,
        manifestPath: p.join(dir.path, kManifestName),
        frames: 48000,
        stems: [
          StemInfo(id: 'click', file: 'click.wav', role: 'click', bus: 0),
          StemInfo(id: 'guia', file: 'guia.wav', role: 'guide', bus: 0),
          StemInfo(id: 'bateria', file: 'bateria.wav', role: 'bateria', bus: 1),
          StemInfo(id: 'voz', file: 'voz.wav', role: 'voz', bus: 1),
          StemInfo(id: 'teclas', file: 'teclas.wav', role: 'teclas', bus: 1),
        ],
      );
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('A3 e A6: bateria, click e guia ficam iguais; segunda vez reaproveita', () async {
      expect(toneReady(song, 2), isFalse);
      await prepareTone(song, 2);
      expect(toneReady(song, 2), isTrue);
      final over = toneFileOverrides(song, 2);
      expect(over.keys.toSet(), {'voz', 'teclas'});
      for (final n in ['click', 'guia', 'bateria']) {
        expect(File(p.join(dir.path, '$n.wav')).readAsBytesSync(), orig[n]);
      }
      final f = File(p.join(dir.path, over['voz']!));
      final t0 = f.lastModifiedSync();
      await prepareTone(song, 2); // já pronta: não refaz
      expect(f.lastModifiedSync(), t0);
      // manifesto da versão aponta para o convertido
      writeManifest(song, path: toneManifestPath(song, 2), fileOverrides: over);
      final m = File(toneManifestPath(song, 2)).readAsStringSync();
      expect(m, contains('tom'));
      expect(m, contains('bateria.wav'));
    });

    test('muda o arquivo de origem: a versão guardada deixa de valer', () async {
      await prepareTone(song, -3);
      expect(toneReady(song, -3), isTrue);
      writeWav(p.join(dir.path, 'voz.wav'), [sine(220, 48000 + 100)]);
      expect(toneReady(song, -3), isFalse);
    });

    test('A5: cancelar no meio não deixa versão parcial', () async {
      final cancel = Future<void>.value();
      await expectLater(prepareTone(song, 4, cancel: cancel), throwsA(isA<ToneCancelled>()));
      expect(toneReady(song, 4), isFalse);
      expect(Directory(p.join(dir.path, toneDirName(4))).existsSync(), isFalse);
    });

    test('pruneTones apaga só o que ninguém usa', () async {
      await prepareTone(song, 1);
      await prepareTone(song, -2);
      pruneTones(song, {1});
      expect(toneReady(song, 1), isTrue);
      expect(toneReady(song, -2), isFalse);
    });
  });

  test('A4: item sem versão pronta não carrega; pronto, o motor recebe o manifesto do tom', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    final c = r.c;
    final song = c.songAt(0)!;
    for (final s in song.stems) {
      writeWav(p.join(song.folder, s.file), [sine(220, 48000)]);
    }
    await c.openDevice();
    c.entries[0].transpose = 2;
    expect(c.toneReadyAt(0), isFalse);
    expect(await c.selectSong(0), isFalse);
    expect(c.alert?.text, contains('não está preparado'));

    await c.prepareToneAt(0);
    expect(c.toneReadyAt(0), isTrue);
    r.engine.songs[toneManifestPath(song, 2)] = r.engine.songs[song.manifestPath]!;
    expect(await c.selectSong(0), isTrue);
    expect(r.engine.calls.last, contains('playvs-tom+2.json'));
  });
}
