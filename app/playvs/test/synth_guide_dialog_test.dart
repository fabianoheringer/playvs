// Spec 0020: diálogo da guia sintética — escolha e pré-escuta das vozes do Google.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/storage/site_session.dart';
import 'package:playvs/ui/synthetic_guide_dialog.dart';

import 'helpers.dart';

ChordChart chart() => ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 4\n[Intro]\n| G | D |\n[Verso]\n| G | D |\n');

void main() {
  Future<({List<String> pedidos, List<String> tocados})> abre(WidgetTester tester, SyntheticGuideDeps Function(List<String>, List<String>) mk) async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    final pedidos = <String>[], tocados = <String>[];
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () => showSyntheticGuideDialog(c, r.c, r.c.songAt(0)!, chart(), deps: mk(pedidos, tocados)),
          child: const Text('abrir'),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    return (pedidos: pedidos, tocados: tocados);
  }

  testWidgets('ouvir "Refrão" pede ao site a voz escolhida, animada, e toca o resultado', (tester) async {
    final got = await abre(
      tester,
      (pedidos, tocados) => SyntheticGuideDeps(
        listVoices: () async => const [],
        signedIn: () => true,
        speakSite: (t, v) async {
          pedidos.add('$v|$t');
          return Float64List(480)..fillRange(0, 480, 0.5);
        },
        play: (path) async => tocados.add(path),
      ),
    );
    await tester.tap(find.byKey(const Key('synth-guide-google-voice')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Puck (masculina)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('synth-guide-preview-Refrão')));
    await tester.pumpAndSettle();
    expect(got.pedidos, ['pt-BR-Chirp3-HD-Puck|Refrão!']);
    expect(got.tocados, hasLength(1));
    expect(find.textContaining('Voz do Google (Puck) falando "Refrão"'), findsOneWidget);
  });

  testWidgets('sem conta do site avisa e não chama ninguém', (tester) async {
    final got = await abre(
      tester,
      (pedidos, tocados) => SyntheticGuideDeps(
        listVoices: () async => const [],
        signedIn: () => false,
        speakSite: (t, v) async {
          pedidos.add(t);
          return Float64List(1);
        },
      ),
    );
    await tester.tap(find.byKey(const Key('synth-guide-preview-Ponte')));
    await tester.pumpAndSettle();
    expect(got.pedidos, isEmpty);
    expect(find.textContaining('Entre na conta do site'), findsOneWidget);
  });

  testWidgets('voz_nao_configurada aparece com o motivo e diz que a guia sairia com a voz do aparelho', (tester) async {
    await abre(
      tester,
      (pedidos, tocados) => SyntheticGuideDeps(
        listVoices: () async => const [],
        signedIn: () => true,
        speakSite: (t, v) async => throw SiteException('A voz do site ainda não foi ligada.', status: 503, code: 'voz_nao_configurada'),
      ),
    );
    await tester.tap(find.byKey(const Key('synth-guide-preview-Verso 1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('A voz do site ainda não foi ligada.'), findsOneWidget);
    expect(find.textContaining('voz do aparelho'), findsWidgets);
  });
}
