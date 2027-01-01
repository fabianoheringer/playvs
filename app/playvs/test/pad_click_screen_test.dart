import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/engine/fake_engine.dart';
import 'package:playvs/model/pad_click.dart';
import 'package:playvs/storage/secret_box.dart';
import 'package:playvs/storage/site_session.dart';
import 'package:playvs/ui/site_dialog.dart';
import 'package:playvs/ui/pad_click_screen.dart';

import 'helpers.dart';

void main() {
  testWidgets('aba Pad e Click: seções, 24 botões de tom e envio de pad com erro de WAV ruim', (tester) async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    final bad = File('${r.dir.path}/ruim.wav')..writeAsStringSync('nada');
    tester.view.physicalSize = const Size(1366, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PadClickScreen(c: r.c, pickPads: () async => [bad.path]))));
    expect(find.text('Click'), findsOneWidget);
    expect(find.textContaining('Pad  ·  tom'), findsOneWidget);
    for (final k in kKeys) {
      expect(find.byKey(Key('pc-key-$k')), findsOneWidget, reason: k);
      expect(find.byKey(Key('pc-key-${k}m')), findsOneWidget, reason: '${k}m');
    }
    // botões grandes para o palco
    expect(tester.getSize(find.byKey(const Key('pc-key-D'))).height, greaterThanOrEqualTo(56));
    for (final k in ['pc-bpm', 'pc-beats', 'pc-upload', 'pc-play', 'pc-stop', 'pc-new-track', 'pc-layers']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    // um botão só; a pessoa escolhe arquivos ou pasta
    await tester.tap(find.byKey(const Key('pc-upload')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pc-upload-folder')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pc-upload-files')));
    await tester.pumpAndSettle();
    expect(find.textContaining('não é um WAV'), findsOneWidget);
    expect(listUserPads(r.c.store.dir), isEmpty);
  });

  testWidgets('compasso é digitado como X/X e um inválido avisa', (tester) async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    tester.view.physicalSize = const Size(1366, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PadClickScreen(c: r.c))));
    expect(find.byKey(const Key('pc-add-pad')), findsNothing); // saiu: o Palco tem o botão Pad
    await tester.enterText(find.byKey(const Key('pc-beats')), '7');
    await tester.tap(find.byKey(const Key('pc-play')));
    await tester.pump();
    expect(find.textContaining('Compasso inválido'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('pc-beats')), '6/8');
    await tester.tap(find.byKey(const Key('pc-play')));
    await tester.pump();
    expect(find.textContaining('Compasso inválido'), findsNothing);
  });

  testWidgets('Criar Track fica só no aparelho: nada vai para a biblioteca de músicas da nuvem', (tester) async {
    await tester.runAsync(() async {
      HttpOverrides.global = null; // o flutter_test responde 400 a todo HttpClient; aqui é um servidor local de verdade
      final r = makeRig(songs: 1, seconds: 30);
      addTearDown(r.dispose);
      await r.c.openDevice();
      final hits = <String>[];
      final server = await HttpServer.bind('localhost', 0);
      addTearDown(() => server.close(force: true));
      server.listen((q) async {
        await q.drain<void>();
        hits.add('${q.method} ${q.uri.path}');
        q.response.headers.contentType = ContentType.json;
        q.response.write(jsonEncode(q.uri.path == '/api/login' ? {'token': 't', 'usuario': {'email': 'a', 'nome': 'A'}} : {'pads': []}));
        await q.response.close();
      });
      final session = SiteSession(SiteTokenStore(p.join(r.dir.path, 'site'), box: PlainSecretBox()), api: 'http://localhost:${server.port}');
      await session.signIn('a@ex.com', 'x');
      final old = SiteDeps.instance;
      SiteDeps.instance = SiteDeps(session: session, dataDir: r.c.store.dir);
      addTearDown(() => SiteDeps.instance = old);
      final wav = File(p.join(r.dir.path, 'p.wav'))..writeAsBytesSync(wavFloat32(Float32List(96000)..fillRange(0, 96000, 0.1)));
      importUserPad(r.c.store.dir, wav.path);
      final dir = p.join(r.c.store.dir, 'pad-e-click', 'Pad e Click D 72 BPM');
      r.engine.folders[dir] = [
        for (final n in ['click.wav', 'pad.wav']) {'file': n, 'ok': true, 'sampleRate': 48000, 'frames': 48000 * 700, 'channels': 1},
      ];
      r.engine.songs[p.join(dir, 'playvs-manifest.json')] = FakeSong(48000 * 700, title: 'Pad e Click D 72 BPM');
      tester.view.physicalSize = const Size(1366, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: PadClickScreen(c: r.c))));
      await tester.tap(find.byKey(const Key('pc-new-track')));
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
      expect(find.textContaining('só neste aparelho'), findsOneWidget);
      expect(hits.where((h) => h.contains('/api/songs')), isEmpty, reason: hits.join(', '));
    });
  });
}
