// Spec 0011: Palco no estilo de player (controles em cima, setlist em cartões, uma linha do tempo
// com onda e o mixer embaixo).
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playvs/model/waveform.dart';
import 'package:playvs/ui/home.dart';

import 'helpers.dart';

// 60 BPM, 4/4: um compasso = 4 s.
const _chart = 'tom: D\nbpm: 60\ncompasso: 4/4\ninicio: 0\n'
    '[Verso]\n| D | G | A | D |\n> primeira linha\n'
    '[Refrão]\n| G | D | A | D |\n> linha do refrão\n'
    '[Ponte]\n| Bm | A |\n';

Future<void> pump(WidgetTester tester, Rig r, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(PlayvsApp(controller: r.c));
  await tester.pump();
}

void main() {
  testWidgets('tudo na mesma tela: controles, cartões da setlist, linha do tempo com onda e mixer', (tester) async {
    for (final size in const [Size(1366, 768), Size(1180, 820)]) {
      final r = makeRig(
        waveformLoader: (req) async => Waveform(100, Float32List.fromList([for (var i = 0; i < 6000; i++) (i % 50) / 50])),
      );
      await tester.runAsync(() async {
        await r.c.openDevice();
        r.c.loadChartText(r.c.songAt(0)!, _chart);
        r.c.ensureWaveform(r.c.songAt(0)!);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      r.c.alert = null; // o motor falso é "demonstração" e põe um aviso; sem aviso a faixa some no Palco
      await pump(tester, r, size);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'overflow em $size');

      // Controles em cima, setlist em cartões, linha do tempo e mixer: nessa ordem, de cima para baixo.
      double top(String k) => tester.getTopLeft(find.byKey(Key(k))).dy;
      // Setlist logo abaixo da barra de abas, depois os controles, a linha do tempo e o mixer.
      expect(top('stage-song-0'), lessThan(top('btn-play')));
      expect(top('btn-play'), lessThan(top('stage-sections')));
      // Sem a barra de estado do áudio no Palco (ela fica nas outras abas).
      expect(find.byKey(const Key('status-failures')), findsNothing);
      // Só o mudo da banda toda, sem os de Click e Guia nem os títulos dos grupos.
      expect(find.byKey(const Key('quick-mute-band')), findsOneWidget);
      expect(find.byKey(const Key('quick-mute-click')), findsNothing);
      expect(find.text('Click e guia'), findsNothing);
      expect(top('stage-sections'), lessThan(top('fader-baixo')));
      // Cartões lado a lado.
      expect(tester.getTopLeft(find.byKey(const Key('stage-song-1'))).dx,
          greaterThan(tester.getTopLeft(find.byKey(const Key('stage-song-0'))).dx));
      // Onda dentro da linha do tempo e faixas do mixer com mudo e solo.
      expect(find.byKey(const Key('timeline-wave')), findsOneWidget);
      expect(find.byKey(const Key('mute-baixo')), findsOneWidget);
      expect(find.byKey(const Key('solo-baixo')), findsOneWidget);
      // Fader com pelo menos 60 px de altura útil.
      expect(tester.getSize(find.byKey(const Key('fader-baixo'))).width, greaterThanOrEqualTo(60));

      await tester.pumpWidget(const SizedBox());
      r.dispose();
    }
  });

  testWidgets('trava da mix fica na barra de cima e bloqueia o fader', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    await pump(tester, r, const Size(1366, 768));
    await tester.tap(find.byKey(const Key('mix-lock')));
    await tester.pump();
    expect(r.c.mixLocked, isTrue);
    await tester.tap(find.byKey(const Key('mute-baixo')));
    await tester.pump();
    expect(r.c.songAt(0)!.mixOf('baixo').mute, isFalse);
  });
}
