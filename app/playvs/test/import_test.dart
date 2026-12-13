// Spec 0004, R18 e A14: importar pasta com WAV em 44,1 kHz converte para playvs-48k/ e o
// manifesto aponta para o convertido; na segunda vez reaproveita.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/engine/fake_engine.dart';
import 'package:playvs/model/importer.dart';

void main() {
  late Directory dir;
  late FakeEngine e;
  late String folder;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('playvs-import-');
    folder = p.join(dir.path, 'Grande é o Senhor');
    Directory(folder).createSync();
    for (final f in ['baixo.wav', 'click.wav', 'teclas.wav', 'velho.wav']) {
      File(p.join(folder, f)).writeAsStringSync('wav $f');
    }
    e = FakeEngine();
    e.folders[folder] = [
      {
        'file': 'baixo.wav',
        'ok': false,
        'convertible': true,
        'channels': 1,
        'sampleRate': 44100,
        'frames': 441000,
        'error': 'taxa de 44100 Hz',
      },
      {
        'file': 'click.wav',
        'ok': true,
        'convertible': false,
        'channels': 1,
        'sampleRate': 48000,
        'frames': 480000,
        'error': '',
      },
      {
        'file': 'teclas.wav',
        'ok': false,
        'convertible': true,
        'channels': 2,
        'sampleRate': 44100,
        'frames': 882000,
        'error': 'taxa de 44100 Hz',
      },
      {
        'file': 'velho.wav',
        'ok': false,
        'convertible': false,
        'channels': 0,
        'sampleRate': 0,
        'frames': 0,
        'error': 'PCM de 8 bits',
      },
    ];
    e.songs[p.join(folder, kManifestName)] = FakeSong(960000);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('converte os de 44,1 kHz e o manifesto aponta para playvs-48k', () async {
    final progress = <String>[];
    final r = await importFolder(e, folder, onProgress: (d, t) => progress.add('$d/$t'));
    expect(r.song, isNotNull, reason: r.problems.join('\n'));
    expect(e.convertJobs, [
      (p.join(folder, 'baixo.wav'), p.join(folder, kConvertedDir, 'baixo.wav')),
      (p.join(folder, 'teclas.wav'), p.join(folder, kConvertedDir, 'teclas.wav')),
    ]);
    expect(progress.first, '0/2');
    expect(progress.last, '2/2');
    expect(r.problems, ['velho.wav: PCM de 8 bits']);
    final song = r.song!;
    expect(
      [for (final s in song.stems) s.file],
      ['$kConvertedDir/baixo.wav', 'click.wav', '$kConvertedDir/teclas.wav'],
    );
    expect([for (final s in song.stems) s.id], ['baixo', 'click', 'teclas']);
    expect(song.stems[1].bus, 0);
    expect(song.stems[2].channels, 2);
    expect(song.frames, 960000); // 882000 * 48000 / 44100
    final m = jsonDecode(File(song.manifestPath).readAsStringSync()) as Map<String, dynamic>;
    expect(
      [for (final s in m['stems'] as List) s['file']],
      ['$kConvertedDir/baixo.wav', 'click.wav', '$kConvertedDir/teclas.wav'],
    );

    // Segunda importação: os convertidos estão em dia, nada a converter.
    e.convertJobs.clear();
    final again = await importFolder(e, folder);
    expect(again.song, isNotNull);
    expect(e.convertJobs, isEmpty);

    // Original trocado por outro com data mais antiga (cópia que guarda a data): converte de novo só ele.
    e.convertJobs.clear();
    File(p.join(folder, 'baixo.wav'))
      ..writeAsStringSync('outro baixo, maior')
      ..setLastModifiedSync(DateTime(2020));
    await importFolder(e, folder);
    expect(e.convertJobs, [(p.join(folder, 'baixo.wav'), p.join(folder, kConvertedDir, 'baixo.wav'))]);
  });

  test('reconversão que falha não deixa o convertido velho entrar', () async {
    expect((await importFolder(e, folder)).song!.stems.length, 3);
    File(p.join(folder, 'teclas.wav')).writeAsStringSync('teclas novas');
    e.badConvert.add(p.join(folder, 'teclas.wav'));
    final r = await importFolder(e, folder);
    expect(File(p.join(folder, kConvertedDir, 'teclas.wav')).existsSync(), isTrue); // velho continua no disco
    expect([for (final s in r.song!.stems) s.id], ['baixo', 'click']);
    expect(r.problems, contains(startsWith('conversão para 48 kHz: ')));
  });

  test('falha na conversão de um arquivo vira problema e os outros entram', () async {
    e.badConvert.add(p.join(folder, 'teclas.wav'));
    final r = await importFolder(e, folder);
    expect(r.song, isNotNull);
    expect([for (final s in r.song!.stems) s.id], ['baixo', 'click']);
    expect(r.problems, contains(startsWith('conversão para 48 kHz: ')));
  });
}
