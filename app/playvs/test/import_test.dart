// Spec 0004, R18 e A14: importar pasta com WAV em 44,1 kHz converte para playvs-48k/ e o
// manifesto aponta para o convertido; na segunda vez reaproveita. R33 e A31: MP3 também.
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

  test('discardOriginals apaga os originais convertidos e mantém os que já estão em 48 kHz', () async {
    final r = await importFolder(e, folder, discardOriginals: true);
    expect(r.song, isNotNull, reason: r.problems.join('\n'));
    expect(File(p.join(folder, 'baixo.wav')).existsSync(), isFalse);
    expect(File(p.join(folder, 'teclas.wav')).existsSync(), isFalse);
    expect(File(p.join(folder, 'click.wav')).existsSync(), isTrue);
    expect(File(p.join(folder, 'velho.wav')).existsSync(), isTrue); // não entrou: não é apagado
  });

  test('sem discardOriginals os originais ficam', () async {
    await importFolder(e, folder);
    expect(File(p.join(folder, 'baixo.wav')).existsSync(), isTrue);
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

  // R33 e A31: MP3 vira playvs-48k/<nome>.mp3.wav, o id e o papel saem do nome do original, e um
  // MP3 com o mesmo nome de um WAV da pasta fica de fora (é o mesmo stem em dois formatos).
  test('MP3 é convertido para WAV em playvs-48k e entra com o nome do original', () async {
    final mp3Folder = p.join(dir.path, 'Só MP3');
    Directory(mp3Folder).createSync();
    for (final f in ['Click.MP3', 'Teclado.mp3', 'baixo.mp3', 'baixo.wav', 'capa.mp3']) {
      File(p.join(mp3Folder, f)).writeAsStringSync('dados $f');
    }
    Map<String, Object> mp3(String file, int channels, int rate, int frames) => {
      'file': file,
      'ok': false,
      'convertible': true,
      'channels': channels,
      'sampleRate': rate,
      'frames': frames,
      'error': 'MP3, vira WAV de 48 kHz na importação',
    };
    e.folders[mp3Folder] = [
      mp3('Click.MP3', 1, 48000, 480000),
      mp3('Teclado.mp3', 2, 44100, 441000),
      mp3('baixo.mp3', 2, 44100, 441000),
      {
        'file': 'baixo.wav',
        'ok': true,
        'convertible': false,
        'channels': 1,
        'sampleRate': 48000,
        'frames': 480000,
        'error': '',
      },
      {
        'file': 'capa.mp3',
        'ok': false,
        'convertible': false,
        'channels': 0,
        'sampleRate': 0,
        'frames': 0,
        'error': 'capa.mp3: MP3 sem áudio (arquivo corrompido?)',
      },
    ];
    e.songs[p.join(mp3Folder, kManifestName)] = FakeSong(480000);
    final r = await importFolder(e, mp3Folder);
    expect(r.song, isNotNull, reason: r.problems.join('\n'));
    expect(e.convertJobs, [
      (p.join(mp3Folder, 'Click.MP3'), p.join(mp3Folder, kConvertedDir, 'Click.MP3.wav')),
      (p.join(mp3Folder, 'Teclado.mp3'), p.join(mp3Folder, kConvertedDir, 'Teclado.mp3.wav')),
    ]);
    final song = r.song!;
    expect(
      [for (final s in song.stems) s.file],
      ['$kConvertedDir/Click.MP3.wav', '$kConvertedDir/Teclado.mp3.wav', 'baixo.wav'],
    );
    expect([for (final s in song.stems) s.id], ['Click', 'Teclado', 'baixo']);
    expect([for (final s in song.stems) s.role], ['click', 'teclado', 'baixo']);
    expect(song.stems[0].bus, 0);
    expect(song.frames, 480000);
    expect(r.problems, [
      'baixo.mp3: a pasta já tem baixo.wav com o mesmo nome; fica o WAV',
      'capa.mp3: capa.mp3: MP3 sem áudio (arquivo corrompido?)',
    ]);

    // Segunda vez: reaproveita os convertidos.
    e.convertJobs.clear();
    expect((await importFolder(e, mp3Folder)).song, isNotNull);
    expect(e.convertJobs, isEmpty);
  });

  // Spec 0016 R3 e A5: FLAC baixado da nuvem vira playvs-48k/<nome>.flac.wav; com WAV do mesmo nome, o WAV vale.
  test('FLAC da nuvem é convertido para WAV e entra com o nome do original', () async {
    final folder = p.join(dir.path, 'Da nuvem');
    Directory(folder).createSync();
    for (final f in ['Bateria.flac', 'Click.flac', 'Click.wav']) {
      File(p.join(folder, f)).writeAsStringSync('dados $f');
    }
    Map<String, Object> flac(String file) => {
      'file': file,
      'ok': false,
      'convertible': true,
      'channels': 2,
      'sampleRate': 48000,
      'frames': 480000,
      'error': 'FLAC, vira WAV de 48 kHz na importação',
    };
    e.folders[folder] = [
      flac('Bateria.flac'),
      flac('Click.flac'),
      {
        'file': 'Click.wav',
        'ok': true,
        'convertible': false,
        'channels': 1,
        'sampleRate': 48000,
        'frames': 480000,
        'error': '',
      },
    ];
    e.songs[p.join(folder, kManifestName)] = FakeSong(480000);
    final r = await importFolder(e, folder);
    expect(r.song, isNotNull, reason: r.problems.join('\n'));
    expect(e.convertJobs, [(p.join(folder, 'Bateria.flac'), p.join(folder, kConvertedDir, 'Bateria.flac.wav'))]);
    expect([for (final s in r.song!.stems) s.file], ['$kConvertedDir/Bateria.flac.wav', 'Click.wav']);
    expect([for (final s in r.song!.stems) s.id], ['Bateria', 'Click']);
    expect(r.problems, ['Click.flac: a pasta já tem Click.wav com o mesmo nome; fica o WAV']);
  });

  test('pasta sem WAV nem MP3 diz isso', () async {
    final empty = p.join(dir.path, 'vazia');
    Directory(empty).createSync();
    e.folders[empty] = [];
    final r = await importFolder(e, empty);
    expect(r.song, isNull);
    expect(r.problems, ['nenhum WAV, MP3 ou FLAC na pasta $empty']);
  });

  test('música baixada da biblioteca (só manifesto e convertidos) importa pelo manifesto', () async {
    final folder = p.join(dir.path, 'baixada');
    Directory(p.join(folder, 'playvs-48k')).createSync(recursive: true);
    File(p.join(folder, kManifestName)).writeAsStringSync('{}');
    e.folders[folder] = [];
    e.songs[p.join(folder, kManifestName)] = FakeSong(96000, title: 'Gratidão', stems: [
      {'id': 'click', 'file': 'playvs-48k/click.wav', 'role': 'click', 'bus': 1, 'channels': 1},
      {'id': 'bateria', 'file': 'playvs-48k/bateria.wav', 'role': 'band', 'bus': 2, 'channels': 2},
    ]);
    final r = await importFolder(e, folder);
    expect(r.problems, isEmpty);
    expect(r.song!.title, 'Gratidão');
    expect(r.song!.stems.map((s) => s.file), ['playvs-48k/click.wav', 'playvs-48k/bateria.wav']);
    expect(r.song!.frames, 96000);
  });
}
