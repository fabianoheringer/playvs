// Spec 0013: "Criar nova música" no app (A1, A5, A6, A7 e o formulário).
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/song_info.dart';
import 'package:playvs/storage/cloud_storage.dart';
import 'package:playvs/storage/create_song.dart';
import 'package:playvs/storage/site_session.dart';
import 'package:playvs/storage/secret_box.dart';
import 'package:playvs/ui/create_song_dialog.dart';

import 'helpers.dart';

void main() {
  late Directory tmp;
  late CloudStorage cloud;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('playvs-criar-');
    cloud = CloudStorage(SiteSession(SiteTokenStore(p.join(tmp.path, 'd'), box: PlainSecretBox()), api: 'http://localhost:1'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  StemSource stem(String n) {
    final f = File(p.join(tmp.path, n))..writeAsBytesSync([1, 2, 3]);
    return StemSource(name: n, size: 3, kind: 'banda', file: f.path);
  }

  test('A5: título repetido na nuvem bloqueia antes de copiar qualquer coisa', () async {
    final rig = makeRig(songs: 0);
    final root = p.join(tmp.path, 'root');
    await expectLater(
      createSong(
        c: rig.c,
        cloud: cloud,
        root: root,
        info: SongInfo(id: 'n1', title: 'Tuas Águas', artist: 'Ministério'),
        stems: [stem('a.wav')],
        existing: [(title: 'tuas aguas', artist: 'MINISTERIO')],
      ),
      throwsA(isA<CreateSongException>().having((e) => e.message, 'm', contains('Já existe'))),
    );
    expect(Directory(root).existsSync(), isFalse);
  });

  test('progresso geral só cresce (não zera ao passar de copiar para enviar)', () async {
    final rig = makeRig(songs: 0);
    final seen = <double>[];
    try {
      await createSong(
        c: rig.c,
        cloud: cloud,
        root: p.join(tmp.path, 'root'),
        info: SongInfo(id: 'n2', title: 'Nova'),
        stems: [stem('a.wav'), stem('b.wav')],
        existing: const [],
        onPercent: seen.add,
      );
    } catch (_) {
      // sem servidor: o envio falha, o que importa é o que foi informado até aqui
    }
    expect(seen, isNotEmpty);
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], greaterThanOrEqualTo(seen[i - 1]));
    }
  });

  test('A5: música igual já no app bloqueia', () async {
    final rig = makeRig(songs: 1);
    await expectLater(
      createSong(
        c: rig.c,
        cloud: cloud,
        root: p.join(tmp.path, 'root'),
        info: SongInfo(id: 'n1', title: 'Música 1'),
        stems: [stem('a.wav')],
        existing: const [],
      ),
      throwsA(isA<CreateSongException>()),
    );
  });

  test('título e stems são obrigatórios; nomes de stem repetidos recusados', () async {
    final rig = makeRig(songs: 0);
    Future<void> go(String title, List<StemSource> s) =>
        createSong(c: rig.c, cloud: cloud, root: p.join(tmp.path, 'r'), info: SongInfo(id: 'x', title: title), stems: s, existing: const []);
    await expectLater(go(' ', [stem('a.wav')]), throwsA(isA<CreateSongException>()));
    await expectLater(go('T', []), throwsA(isA<CreateSongException>()));
    await expectLater(go('T', [stem('a.wav'), stem('A.wav')]), throwsA(isA<CreateSongException>()));
  });

  test('createFolderFor reusa a pasta da mesma tentativa e foge de outra música', () {
    final root = p.join(tmp.path, 'r');
    final a = SongInfo(id: 'a', title: 'Canção: 1');
    final dir = createFolderFor(root, a);
    expect(p.basename(dir), 'Canção_ 1');
    Directory(dir).createSync(recursive: true);
    writeSongInfo(dir, a);
    expect(createFolderFor(root, a), dir);
    expect(p.basename(createFolderFor(root, SongInfo(id: 'b', title: 'Canção: 1'))), 'Canção_ 1 (2)');
  });

  testWidgets('A1/A3: janela com dados e stems de um .zip; .rar é recusado', (t) async {
    final zipPath = p.join(tmp.path, 'Tuas Aguas - Multitrack.zip');
    final enc = ZipEncoder();
    final ar = Archive()
      ..addFile(ArchiveFile('Click.wav', 3, [1, 2, 3]))
      ..addFile(ArchiveFile('Bateria.wav', 3, [1, 2, 3]))
      ..addFile(ArchiveFile('__MACOSX/._Bateria.wav', 1, [0]));
    File(zipPath).writeAsBytesSync(enc.encode(ar)!);
    final rar = File(p.join(tmp.path, 'x.rar'))..writeAsBytesSync([1]);
    var which = 0;
    final rig = makeRig(songs: 0);
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => TextButton(
          onPressed: () => showCreateSongDialog(ctx,
              c: rig.c, cloud: cloud, root: tmp.path, existing: const [], pickFiles: () async => [which++ == 0 ? zipPath : rar.path], pickDir: () async => null),
          child: const Text('abrir'),
        ),
      ),
    ));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    expect(find.text('Criar nova música'), findsOneWidget);
    expect(t.widget<TextField>(find.byKey(const Key('create-time'))).controller!.text, '4/4');
    await t.runAsync(() async => t.tap(find.byKey(const Key('create-add-files'))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('create-stem-0')), findsOneWidget);
    expect(find.byKey(const Key('create-stem-1')), findsOneWidget);
    expect(find.byKey(const Key('create-stem-2')), findsNothing);
    expect(find.text('Click.wav'), findsOneWidget);
    await t.tap(find.byKey(const Key('create-add-files')));
    await t.pumpAndSettle();
    expect(find.textContaining('.zip'), findsWidgets);
    // BPM inválido
    await t.enterText(find.byKey(const Key('create-bpm')), '999');
    await t.tap(find.byKey(const Key('create-submit')));
    await t.pumpAndSettle();
    expect(find.text('BPM de 20 a 400.'), findsOneWidget);
  });
}
