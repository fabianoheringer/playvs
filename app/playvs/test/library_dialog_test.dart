// Spec 0010 (R14, R17; A7): a janela da biblioteca: pede login, não usa a rede tocando.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/app_data.dart';
import 'package:playvs/model/song_info.dart';
import 'package:playvs/storage/access_code.dart';
import 'package:playvs/storage/dropbox_auth.dart';
import 'package:playvs/storage/secret_box.dart';
import 'package:playvs/storage/library_storage.dart';
import 'package:playvs/ui/library_dialog.dart';

class _Mem implements LibraryStorage {
  final sent = <String>[];
  @override
  Future<List<LibrarySong>> listSongs() async => [];
  @override
  Future<void> download(String songId, String dest, {Progress? onProgress}) async {}
  @override
  Future<void> upload(String folder, {Progress? onProgress}) async {
    onProgress?.call(1, 1);
    sent.add(folder);
  }
}

void main() {
  late Directory tmp;
  late Song song;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('playvs-lib-');
    song = Song(id: 's1', title: 'Música', folder: tmp.path, manifestPath: p.join(tmp.path, 'm.json'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> open(WidgetTester t, {required bool playing}) async {
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(onPressed: () => showLibraryDialog(context, song, playing: playing), child: const Text('abrir')),
      ),
    ));
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
  }

  testWidgets('tocando, não oferece login nem envio', (t) async {
    LibraryDeps.instance = LibraryDeps(session: DropboxSession(DropboxTokenStore(p.join(tmp.path, 'd'))));
    await open(t, playing: true);
    expect(find.byKey(const Key('library-playing')), findsOneWidget);
    expect(find.byKey(const Key('library-open')), findsNothing);
    expect(find.byKey(const Key('library-send')), findsNothing);
  });

  testWidgets('sem login, pede para entrar e abre o navegador com PKCE', (t) async {
    Uri? opened;
    LibraryDeps.instance = LibraryDeps(
      session: DropboxSession(DropboxTokenStore(p.join(tmp.path, 'd'))),
      openUrl: (u) async => opened = u,
    );
    await open(t, playing: false);
    expect(find.byKey(const Key('library-send')), findsNothing);
    await t.tap(find.byKey(const Key('library-open')));
    await t.pumpAndSettle();
    expect(opened!.queryParameters['code_challenge_method'], 'S256');
    expect(find.byKey(const Key('library-code')), findsOneWidget);
  });

  testWidgets('logado, só envia com os dados da música preenchidos', (t) async {
    final store = DropboxTokenStore(p.join(tmp.path, 'd'))..save('r', 'a');
    final mem = _Mem();
    LibraryDeps.instance = LibraryDeps(session: DropboxSession(store), storage: (_) => mem);
    await open(t, playing: false);
    await t.tap(find.byKey(const Key('library-send')));
    await t.pumpAndSettle();
    expect(mem.sent, isEmpty);
    expect(find.textContaining('Dados da música'), findsWidgets);
    writeSongInfo(tmp.path, SongInfo(id: 's1', title: 'Música'));
    await t.tap(find.byKey(const Key('library-send')));
    await t.pumpAndSettle();
    expect(mem.sent, [tmp.path]);
    expect(find.textContaining('está na biblioteca'), findsOneWidget);
  });

  testWidgets('logado, gera o código de acesso para os testadores', (t) async {
    final store = DropboxTokenStore(p.join(tmp.path, 'd'), box: PlainSecretBox())..save('refresh-ok-1', 'a');
    LibraryDeps.instance = LibraryDeps(session: DropboxSession(store), storage: (_) => _Mem());
    await open(t, playing: false);
    expect(find.byKey(const Key('library-generated')), findsNothing);
    await t.tap(find.byKey(const Key('library-make-code')));
    await t.pumpAndSettle();
    final shown = (t.widget(find.byKey(const Key('library-generated'))) as SelectableText).data!;
    expect(decodeAccessCode(shown)!.refreshToken, 'refresh-ok-1');
  });

  testWidgets('sem login, código inválido mostra erro', (t) async {
    LibraryDeps.instance = LibraryDeps(session: DropboxSession(DropboxTokenStore(p.join(tmp.path, 'd'), box: PlainSecretBox())));
    await open(t, playing: false);
    await t.enterText(find.byKey(const Key('library-access-code')), 'PTK1.lixo');
    await t.tap(find.byKey(const Key('library-use-code')));
    await t.pumpAndSettle();
    expect(find.textContaining('Código inválido'), findsOneWidget);
  });
}
