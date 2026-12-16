// Spec 0010 (R9, R14a): a janela "Biblioteca": sem login pede o código; logada lista as músicas.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/song_info.dart';
import 'package:playvs/storage/dropbox_auth.dart';
import 'package:playvs/storage/library_storage.dart';
import 'package:playvs/ui/library_browser_dialog.dart';
import 'package:playvs/ui/library_dialog.dart';
import 'package:playvs/storage/secret_box.dart';

import 'helpers.dart';

class _Fixed implements LibraryStorage {
  @override
  Future<List<LibrarySong>> listSongs() async => [
        LibrarySong(info: SongInfo(id: 'abc', title: 'Tuas Águas', artist: 'Banda', originalKey: 'G', bpm: 72), bytes: 50 << 20, version: 'v1'),
      ];
  @override
  Future<void> download(String songId, String dest, {Progress? onProgress}) async {}
  @override
  Future<void> upload(String folder, {Progress? onProgress}) async {}
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('playvs-brw-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> open(WidgetTester t) async {
    final rig = makeRig(songs: 1);
    addTearDown(() => rig.dir.deleteSync(recursive: true));
    await t.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => TextButton(onPressed: () => showLibraryBrowser(context, rig.c), child: const Text('abrir'))),
    ));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
  }

  testWidgets('sem login, pede o código de acesso e recusa código inválido', (t) async {
    LibraryDeps.instance = LibraryDeps(session: DropboxSession(DropboxTokenStore(p.join(tmp.path, 'd'), box: PlainSecretBox())));
    await open(t);
    expect(find.byKey(const Key('browser-code')), findsOneWidget);
    await t.enterText(find.byKey(const Key('browser-code')), 'lixo');
    await t.tap(find.byKey(const Key('browser-signin')));
    await t.pumpAndSettle();
    expect(find.textContaining('Código inválido'), findsOneWidget);
  });

  testWidgets('logada, lista as músicas da biblioteca com o botão de baixar', (t) async {
    final store = DropboxTokenStore(p.join(tmp.path, 'd'), box: PlainSecretBox())..save('r', 'a');
    LibraryDeps.instance = LibraryDeps(session: DropboxSession(store), storage: (_) => _Fixed());
    await open(t);
    expect(find.text('Tuas Águas'), findsOneWidget);
    expect(find.byKey(const Key('browser-get-abc')), findsOneWidget);
    expect(find.textContaining('BPM'), findsOneWidget);
  });
}
