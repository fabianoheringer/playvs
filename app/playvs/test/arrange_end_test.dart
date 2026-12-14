// Spec 0004, R37 e A37: "Fim da música aqui" na Montagem. A música passa a acabar no fim marcado
// (manifesto com endSample), sem mexer em nenhum arquivo de áudio; "Tirar o fim" volta ao fim dos
// arquivos.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playvs/engine/fake_engine.dart';
import 'package:playvs/model/app_data.dart';
import 'package:playvs/model/importer.dart';
import 'package:playvs/ui/home.dart';
import 'package:playvs/ui/widgets/arrange_timeline.dart';

import 'helpers.dart';

Map<String, dynamic> manifestOf(Song s) => jsonDecode(File(s.manifestPath).readAsStringSync()) as Map<String, dynamic>;

String timeText(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('arrange-time'))).data!;

Future<void> pumpArrange(WidgetTester tester, Rig r) async {
  tester.view.physicalSize = const Size(1366, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(PlayvsApp(controller: r.c));
  await tester.tap(find.byKey(const Key('tab-Montagem')));
  await tester.pump();
}

Future<void> settle(WidgetTester tester, Rig r) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump();
    r.c.poll();
  }
  await tester.pump();
}

void main() {
  group('fim marcado no modelo (R37)', () {
    test('duração de tocar, JSON e manifesto', () {
      final r = makeRig(songs: 1, seconds: 600);
      addTearDown(r.dispose);
      final s = r.c.currentSong!;
      expect(s.endFrame, isNull);
      expect(s.seconds, 600);
      writeManifest(s);
      expect(manifestOf(s).containsKey('endSample'), isFalse, reason: 'sem fim: manifesto igual ao de antes');

      s.endFrame = 48000 * 298;
      expect(s.seconds, 298);
      expect(s.fileSeconds, 600);
      writeManifest(s);
      expect(manifestOf(s)['endSample'], 14304000);

      final again = Song.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(again.endFrame, 14304000);
      expect(again.frames, 48000 * 600);

      // Fim depois do áudio (stem trocado por um mais curto): vale o fim dos arquivos.
      s.endFrame = 48000 * 700;
      expect(s.seconds, 600);

      // app.json antigo, sem o campo.
      final old = s.toJson()..remove('endFrame');
      expect(Song.fromJson(old).endFrame, isNull);
    });
  });

  testWidgets('A37: Fim da música aqui, tempo total, trecho apagado e Tirar o fim', (tester) async {
    // 29:58.650, como a multitrack do Fabiano.
    final r = makeRig(songs: 2, seconds: 1798);
    addTearDown(r.dispose);
    final song = r.c.currentSong!;
    song.frames = (1798.65 * 48000).round();
    r.engine.songs[song.manifestPath] = FakeSong(song.frames, title: song.title);
    await tester.runAsync(() => r.c.openDevice());
    await pumpArrange(tester, r);
    expect(timeText(tester), endsWith('/ 29:58.650'));
    expect(find.byKey(const Key('arrange-clear-end')), findsNothing);

    await tester.runAsync(() => r.c.seekCurrent(298));
    await settle(tester, r);
    await tester.tap(find.byKey(const Key('arrange-set-end')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester, r);

    expect(song.endFrame, 14304000);
    expect(manifestOf(song)['endSample'], 14304000);
    expect(timeText(tester), endsWith('/ 4:58.000'));
    expect(tester.widget<Text>(find.byKey(const Key('arrange-message'))).data, contains('4:58.000'));
    // O motor recarregou com o fim novo: a música dura 4:58 e o cursor fica antes do fim.
    expect(r.engine.framesOfManifest(song.manifestPath), 14304000);
    expect(r.c.positionSeconds(), lessThan(298));
    // A linha do tempo continua mostrando o arquivo todo, com o trecho depois do fim apagado.
    final timeline = tester.widget<ArrangeTimeline>(find.byType(ArrangeTimeline));
    expect(timeline.endSeconds, 298);
    expect(timeline.totalSeconds, closeTo(1798.65, 1e-6));
    // Nenhum arquivo de áudio foi tocado: só o manifesto mudou.
    expect(r.engine.convertJobs, isEmpty);

    // Tocar até o fim: com "parar", o transporte para em 4:58 e a próxima fica escolhida.
    await tester.tap(find.byKey(const Key('arrange-play')));
    await settle(tester, r);
    expect(r.c.isPlaying, isTrue);
    r.engine.advance(48000 * 5);
    await settle(tester, r);
    expect(r.c.isPlaying, isFalse);

    // Palco mostra o total novo.
    await tester.tap(find.byKey(const Key('tab-Palco')));
    await tester.pump();
    expect(find.text('4:58'), findsWidgets);

    // Tirar o fim.
    await tester.tap(find.byKey(const Key('tab-Montagem')));
    await tester.pump();
    await tester.runAsync(() => r.c.selectSong(0));
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-clear-end')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester, r);
    expect(song.endFrame, isNull);
    expect(manifestOf(song).containsKey('endSample'), isFalse);
    expect(timeText(tester), endsWith('/ 29:58.650'));
    expect(r.engine.framesOfManifest(song.manifestPath), song.frames);
  });

  testWidgets('A37: marcar tocando para a música e marca o que se ouve', (tester) async {
    final r = makeRig(songs: 1, seconds: 600);
    addTearDown(r.dispose);
    final song = r.c.currentSong!;
    await tester.runAsync(() => r.c.openDevice());
    await pumpArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-play')));
    await settle(tester, r);
    r.engine.advance(48000 * 200);
    r.c.poll();
    await tester.pump();
    final heard = r.c.heardSeconds();
    await tester.tap(find.byKey(const Key('arrange-set-end')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester, r);
    expect(r.c.isPlaying, isFalse);
    expect(song.endFrame! / 48000, closeTo(heard, 0.1));
    expect(manifestOf(song)['endSample'], song.endFrame);
  });
}
