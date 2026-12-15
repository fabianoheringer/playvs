// Spec 0010: dados da música (playvs-song.json) e a camada de armazenamento (FolderStorage).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/song_info.dart';
import 'package:playvs/storage/library_storage.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('playvs-biblioteca-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Directory song(String parent, String name, {String id = 'id-1'}) {
    final d = Directory(p.join(parent, name))..createSync(recursive: true);
    File(p.join(d.path, 'click.wav')).writeAsBytesSync(List.filled(100, 1));
    File(p.join(d.path, 'playvs-manifest.json')).writeAsStringSync(jsonEncode({
      'stems': [
        {'id': 'click', 'file': 'click.wav'},
      ],
    }));
    writeSongInfo(d.path, SongInfo(id: id, title: name, artist: 'Banda', originalKey: 'G', bpm: 72));
    return d;
  }

  test('ida e volta preserva campo desconhecido e marca a data', () {
    final d = Directory(p.join(tmp.path, 'm'))..createSync();
    File(p.join(d.path, kSongInfoName)).writeAsStringSync(jsonEncode({
      'format': 1,
      'id': 'abc',
      'title': 'Vim para adorar',
      'tags': ['louvor'],
      'ownerId': 'u-9',
    }));
    final info = readSongInfo(d.path)!;
    info.artist = 'Fulano';
    writeSongInfo(d.path, info, now: DateTime.utc(2026, 12, 14, 12));
    final j = jsonDecode(File(p.join(d.path, kSongInfoName)).readAsStringSync()) as Map<String, dynamic>;
    expect(j['ownerId'], 'u-9');
    expect(j['artist'], 'Fulano');
    expect(j['tags'], ['louvor']);
    expect(j['updatedAt'], '2026-12-14T12:00:00.000Z');
    expect(File(p.join(d.path, '$kSongInfoName.tmp')).existsSync(), isFalse);
  });

  test('lê formato antigo (sem format) e recusa formato mais novo', () {
    final d = Directory(p.join(tmp.path, 'm'))..createSync();
    final f = File(p.join(d.path, kSongInfoName));
    f.writeAsStringSync(jsonEncode({'id': 'x', 'title': 'Antigo'}));
    expect(readSongInfo(d.path)!.title, 'Antigo');
    f.writeAsStringSync(jsonEncode({'format': kSongInfoFormat + 1, 'id': 'x'}));
    expect(() => readSongInfo(d.path), throwsFormatException);
    f.writeAsStringSync('{ não é json');
    expect(() => readSongInfo(d.path), throwsFormatException);
    expect(readSongInfo(p.join(tmp.path, 'nao-existe')), isNull);
  });

  test('sugestão inicial usa o detectado', () {
    final i = seedSongInfo(id: 'a', title: 'T', bpm: 72.04, key: 'G', beatsPerBar: 4);
    expect([i.bpm, i.originalKey, i.timeSignature], [72.0, 'G', '4/4']);
  });

  group('FolderStorage (contrato de LibraryStorage)', () {
    test('lista só música com playvs-song.json', () async {
      final lib = p.join(tmp.path, 'lib');
      song(lib, 'A');
      Directory(p.join(lib, 'sem-dados')).createSync(recursive: true);
      final s = FolderStorage(lib);
      final list = await s.listSongs();
      expect(list.map((e) => e.info.title), ['A']);
      expect(list.single.bytes, greaterThan(100));
    });

    test('envia, lista e baixa; a versão muda quando um arquivo muda', () async {
      final lib = p.join(tmp.path, 'lib');
      final s = FolderStorage(lib);
      final origem = song(p.join(tmp.path, 'win'), 'Música', id: 'm-1');
      final calls = <int>[];
      await s.upload(origem.path, onProgress: (d, t) => calls.add(d));
      expect(calls.last, greaterThan(0));
      final v1 = (await s.listSongs()).single.version;

      final dest = p.join(tmp.path, 'ipad', 'Música');
      await s.download('m-1', dest);
      expect(File(p.join(dest, 'click.wav')).lengthSync(), 100);
      expect(readSongInfo(dest)!.artist, 'Banda');

      File(p.join(origem.path, 'click.wav')).writeAsBytesSync(List.filled(200, 2));
      await s.upload(origem.path);
      final after = (await s.listSongs());
      expect(after, hasLength(1));
      expect(after.single.version, isNot(v1));
    });

    test('baixar música que não existe falha', () async {
      expect(FolderStorage(p.join(tmp.path, 'lib')).download('nada', p.join(tmp.path, 'x')), throwsStateError);
    });
  });
}
