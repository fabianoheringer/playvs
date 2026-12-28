// Spec 0013 (A2, A3, A4): zip de stems.
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/zip_import.dart';

({String name, int size, bool isFile}) f(String n, [int size = 10]) => (name: n, size: size, isFile: true);

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('playvs-zip-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  String makeZip(Map<String, List<int>> files) {
    final a = Archive();
    for (final e in files.entries) {
      a.addFile(ArchiveFile(e.key, e.value.length, e.value));
    }
    final path = p.join(tmp.path, 'm.zip');
    File(path).writeAsBytesSync(ZipEncoder().encode(a)!);
    return path;
  }

  test('A2: 6 WAV + 1 MP3 entram; __MACOSX, Thumbs.db, ocultos, pastas e outros ficam de fora', () {
    final scan = scanZip(makeZip({
      'Multi/Bateria.wav': List.filled(40, 1),
      'Multi/Baixo.wav': List.filled(40, 2),
      'Multi/Teclas.wav': List.filled(40, 3),
      'Multi/Violão.wav': List.filled(40, 4),
      'Multi/Click.wav': List.filled(40, 5),
      'Multi/Voz Guia.mp3': List.filled(40, 6),
      'Multi/Coro.wav': List.filled(40, 7),
      '__MACOSX/Multi/._Bateria.wav': List.filled(4, 0),
      'Multi/Thumbs.db': List.filled(4, 0),
      'Multi/.DS_Store': List.filled(4, 0),
      'Multi/letra.txt': List.filled(4, 0),
    }));
    expect(scan.stems.map((s) => s.name), ['Bateria.wav', 'Baixo.wav', 'Teclas.wav', 'Violão.wav', 'Click.wav', 'Voz Guia.mp3', 'Coro.wav']);
    expect(scan.ignored.length, 4);
    expect({for (final s in scan.stems) s.name: s.kind}['Click.wav'], 'click');
    expect({for (final s in scan.stems) s.name: s.kind}['Voz Guia.mp3'], 'guia');
    expect({for (final s in scan.stems) s.name: s.kind}['Bateria.wav'], 'banda');
  });

  test('A3: caminho que sai da pasta recusa o zip todo e nada é gravado', () async {
    for (final bad in ['../x.wav', 'a/../../x.wav', '/etc/x.wav', 'C:\\x.wav']) {
      expect(() => scanEntries([f('ok.wav'), f(bad)]), throwsA(isA<ZipImportError>()), reason: bad);
    }
  });

  test('A4: 65 arquivos de áudio ou 4 GiB + 1 são recusados; 64 e 4 GiB passam', () {
    expect(() => scanEntries([for (var i = 0; i < 65; i++) f('s$i.wav')]), throwsA(isA<ZipImportError>()));
    expect(scanEntries([for (var i = 0; i < 64; i++) f('s$i.wav')]).stems.length, 64);
    expect(() => scanEntries([f('a.wav', kMaxZipBytes), f('b.wav', 1)]), throwsA(isA<ZipImportError>()));
    expect(scanEntries([f('a.wav', kMaxZipBytes)]).stems.length, 1);
  });

  test('nomes repetidos em pastas diferentes ganham (2); só o último trecho é gravado', () {
    final s = scanEntries([f('a/Baixo.wav'), f('b/Baixo.wav'), f('c\\Voz: guia?.wav')]).stems;
    expect(s.map((x) => x.name), ['Baixo.wav', 'Baixo (2).wav', 'Voz_ guia_.wav']);
  });

  test('extrai só os escolhidos, com o nome seguro, dentro da pasta', () async {
    final zip = makeZip({'x/Bateria.wav': List.filled(30, 9), 'x/Baixo.wav': List.filled(20, 8)});
    final scan = scanZip(zip);
    final dest = p.join(tmp.path, 'dest');
    final seen = <int>[];
    await extractZipStems(zip, [scan.stems.first], dest, onProgress: (d, t) => seen.add(d));
    expect(Directory(dest).listSync().map((e) => p.basename(e.path)), ['Bateria.wav']);
    expect(File(p.join(dest, 'Bateria.wav')).readAsBytesSync(), List.filled(30, 9));
    expect(seen.last, 30);
  });

  test('arquivo que não é zip dá mensagem', () {
    final path = p.join(tmp.path, 'x.zip')..toString();
    File(path).writeAsStringSync('isto não é um zip');
    expect(() => scanZip(path), throwsA(isA<ZipImportError>()));
  });

  test('tipo sugerido pelo nome', () {
    expect(suggestKind('Click 120.wav'), 'click');
    expect(suggestKind('metronomo.wav'), 'click');
    expect(suggestKind('Guia.mp3'), 'guia');
    expect(suggestKind('Cue.wav'), 'guia');
    expect(suggestKind('Clicker Bass.wav'), 'banda');
    expect(suggestKind('Bateria.wav'), 'banda');
  });
}
