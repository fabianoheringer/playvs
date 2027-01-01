// Spec 0018: camadas de pad do Palco (botão PAD) com o motor falso.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/engine/engine.dart' show kPadLayers;
import 'package:playvs/model/app_data.dart';
import 'package:playvs/model/pad_click.dart';
import 'package:playvs/ui/home.dart';

import 'helpers.dart';

const _chart = 'tom: D\nbpm: 60\ncompasso: 4/4\ninicio: 0\n[Verso]\n| D | G |\n';

/// Conjunto de pads de teste: um WAV por tom pedido, em dados/pads/.
void makeSet(Rig r, String name, List<String> keys) {
  final dir = Directory(padsDir(r.c.store.dir))..createSync(recursive: true);
  for (final k in keys) {
    File(p.join(dir.path, '${setFileName(name, k)}.wav')).writeAsBytesSync(wavFloat32(Float32List(48000)));
  }
}

String key(String? f) => f == null ? '' : p.basenameWithoutExtension(f);

void main() {
  testWidgets('ligar um conjunto cria a camada no tom da música, sem parar a música', (tester) async {
    await tester.runAsync(() async {
      final r = makeRig(songs: 2);
      addTearDown(r.dispose);
      await r.c.openDevice();
      expect(r.c.loadChartText(r.c.songAt(0)!, _chart), isNull);
      makeSet(r, 'Solara', kKeys);
      await r.c.play();
      final calls = r.engine.calls.length;
      await r.c.padLayers.toggle('set:Solara');
      expect(key(r.engine.padFiles[0]), 'Solara [D]');
      expect(r.engine.padOn[0], isTrue);
      expect(r.c.songAt(0)!.padLayers, ['set:Solara']);
      expect(r.c.isPlaying, isTrue);
      // nada mexeu na playlist nem no transporte
      expect(r.engine.calls.skip(calls).where((c) => c.startsWith('set_playlist') || c.startsWith('stop')), isEmpty);
    });
  });

  testWidgets('transpor a música troca o loop do tom com crossfade; outra música desliga as camadas', (tester) async {
    await tester.runAsync(() async {
      final r = makeRig(songs: 2);
      addTearDown(r.dispose);
      await r.c.openDevice();
      r.c.loadChartText(r.c.songAt(0)!, _chart);
      makeSet(r, 'Solara', kKeys);
      await r.c.padLayers.toggle('set:Solara');
      expect(key(r.engine.padFiles[0]), 'Solara [D]');
      r.c.setTranspose(0, 2);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(key(r.engine.padFiles[0]), 'Solara [E]');
      expect(r.engine.padCalls.last == 'set:0:1:0' || r.engine.padCalls.any((x) => x.startsWith('load:0:') && x.endsWith(':1500')), isTrue,
          reason: r.engine.padCalls.toString());
      expect(r.engine.padOn[0], isTrue);
      await r.c.selectSong(1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(r.engine.padOn[0], isFalse); // a música 2 não tem camadas
      await r.c.selectSong(0);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(r.engine.padOn[0], isTrue); // volta com a escolha salva
    });
  });

  testWidgets('no máximo 4 camadas; conjunto sem o tom avisa e não carrega', (tester) async {
    await tester.runAsync(() async {
      final r = makeRig(songs: 1);
      addTearDown(r.dispose);
      await r.c.openDevice();
      r.c.loadChartText(r.c.songAt(0)!, _chart);
      for (var i = 0; i < kPadLayers + 1; i++) {
        makeSet(r, 'Lib$i', kKeys);
      }
      for (var i = 0; i < kPadLayers; i++) {
        await r.c.padLayers.toggle('set:Lib$i');
      }
      expect(r.engine.padOn.where((x) => x).length, kPadLayers);
      await r.c.padLayers.toggle('set:Lib$kPadLayers');
      expect(r.c.padLayers.note, contains('No máximo'));
      expect(r.c.songAt(0)!.padLayers.length, kPadLayers);
      await r.c.padLayers.toggle('set:Lib0'); // desliga uma
      expect(r.engine.padOn.where((x) => x).length, kPadLayers - 1);

      makeSet(r, 'Curto', ['C']);
      await r.c.padLayers.toggle('set:Curto');
      expect(r.c.padLayers.note, contains('não tem o tom D'));
    });
  });

  test('a escolha das camadas fica salva na música', () {
    final s = Song(id: 'a', title: 'A', folder: '/x', manifestPath: '/x/m.json', padLayers: ['set:Solara']);
    final back = Song.fromJson(s.toJson());
    expect(back.padLayers, ['set:Solara']);
    expect(Song(id: 'b', title: 'B', folder: '/y', manifestPath: '/y/m.json').toJson().containsKey('padLayers'), isFalse);
  });

  testWidgets('botão Pad do Palco: um toque abre a lista; dois toques seguidos desligam todos os pads', (tester) async {
    final r = makeRig(songs: 1, seconds: 60);
    addTearDown(r.dispose);
    await tester.runAsync(() async {
      await r.c.openDevice();
      r.c.loadChartText(r.c.songAt(0)!, _chart);
      makeSet(r, 'Solara', kKeys);
      await r.c.padLayers.toggle('set:Solara');
    });
    expect(r.engine.padOn[0], isTrue);
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PlayvsApp(controller: r.c));
    await tester.pump();

    // um toque: abre a lista e os pads seguem ligados; outro toque, passado o tempo do duplo, só fecha
    await tester.tap(find.byKey(const Key('cue-pad')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pad-switch-set:Solara')), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 650)));
    await tester.tap(find.byKey(const Key('cue-pad')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pad-switch-set:Solara')), findsNothing);
    expect(r.engine.padOn[0], isTrue);
    expect(r.c.songAt(0)!.padLayers, ['set:Solara']);

    // dois toques seguidos: desliga todos (com o fade de sempre) e fecha a lista
    await tester.tap(find.byKey(const Key('cue-pad')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('cue-pad')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    expect(find.byKey(const Key('pad-switch-set:Solara')), findsNothing);
    expect(r.c.songAt(0)!.padLayers, isEmpty);
    expect(r.engine.padOn[0], isFalse);
  });
}
