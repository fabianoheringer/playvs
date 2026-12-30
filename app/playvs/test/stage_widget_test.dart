// Spec 0004: A3 (parar segurando e atalhos), A4 (falhas sem diálogo), A5 (cifra andando),
// A9 (demonstração) e A12 (nada da rede no pubspec), com o motor falso.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playvs/engine/fake_engine.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/ui/home.dart';
import 'package:playvs/ui/widgets/chord_strip.dart';

import 'helpers.dart';

Future<void> pumpApp(WidgetTester tester, Rig r, {Size size = const Size(1366, 768)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(PlayvsApp(controller: r.c));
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
  testWidgets('A3: toque curto em parar não manda nada; segurar 1 s manda stop', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    await pumpApp(tester, r);

    await tester.tap(find.byKey(const Key('btn-play')));
    await settle(tester, r);
    expect(r.engine.calls, contains('play'));
    expect(r.c.isPlaying, isTrue);

    // Toque curto no botão grande e no parar: nada.
    await tester.tap(find.byKey(const Key('btn-play-hold')));
    await tester.tap(find.byKey(const Key('btn-stop')));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(r.engine.calls, isNot(contains('stop')));

    // Segurar 1 s no botão grande: stop na hora.
    final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('btn-play-hold'))));
    await tester.pump(const Duration(milliseconds: 600));
    expect(r.engine.calls, isNot(contains('stop')));
    await tester.pump(const Duration(milliseconds: 500));
    await g.up();
    await settle(tester, r);
    expect(r.engine.calls.where((c) => c == 'stop').length, 1);
    expect(r.c.isPlaying, isFalse);
  });

  testWidgets('A3: atalhos de teclado (espaço, setas, Page Up e Page Down)', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    await pumpApp(tester, r);

    // Parado: → e Page Down escolhem a próxima; ← e Page Up voltam.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester, r);
    expect(r.c.selected, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await settle(tester, r);
    expect(r.c.selected, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await settle(tester, r);
    expect(r.c.selected, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await settle(tester, r);
    expect(r.c.selected, 0);

    // Espaço toca; tocando, espaço pausa na hora; de novo, continua de onde parou (sem remontar).
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester, r);
    expect(r.c.isPlaying, isTrue);
    r.engine.advance(48000 * 7);
    r.engine.calls.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester, r);
    expect(r.engine.calls, ['stop']);
    expect(r.c.isPlaying, isFalse);
    expect(r.c.positionSeconds(), closeTo(7, 0.01));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester, r);
    expect(r.engine.calls, ['stop', 'play']);
    expect(r.c.isPlaying, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester, r);
    expect(r.c.isPlaying, isFalse);

    // Tocando, → passa para a próxima com corte (a próxima não está no trecho do motor).
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester, r);
    r.engine.calls.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester, r);
    expect(r.engine.calls, ['stop', 'set_playlist:${r.manifest(2)}', 'play']);
  });

  testWidgets('A4: falhas tocando não abrem diálogo; a faixa muda e mostra o horário', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    await pumpApp(tester, r);
    await tester.tap(find.byKey(const Key('btn-play')));
    await settle(tester, r);
    // A faixa de estado só aparece em Saídas (pedido de 27/12/2026); no Palco só a barra de problema.
    expect(find.byKey(const Key('problem-bar')), findsNothing);
    await tester.tap(find.byKey(const Key('tab-Saídas')));
    await tester.pump();
    expect(find.textContaining('Falhas: 0'), findsOneWidget);

    r.engine.inject('DISK_UNDERRUN', detail: 'teclas');
    r.c.poll();
    await tester.pump();
    expect(find.textContaining(RegExp(r'Falhas: 1 \(1ª às \d\d:\d\d:\d\d\)')), findsOneWidget);
    expect(find.textContaining('disco atrasou (teclas)'), findsOneWidget);

    r.engine.inject('DEVICE_LOST');
    r.c.poll();
    await tester.pump();
    expect(find.text('Interface desconectada'), findsOneWidget);
    expect(find.textContaining('reabra em Saídas'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(Dialog), findsNothing);

    // Fora de Saídas aparece a barra de problema, que pode ser ocultada.
    await tester.tap(find.byKey(const Key('tab-Palco')));
    await tester.pump();
    expect(find.byKey(const Key('problem-bar')), findsOneWidget);
    await tester.tap(find.byKey(const Key('problem-hide')));
    await tester.pump();
    expect(find.byKey(const Key('problem-bar')), findsNothing);
  });

  testWidgets('A3: espaço toca e pausa mesmo com um botão focado, e não age digitando num campo', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    await pumpApp(tester, r);
    // Clicar numa aba deixa o botão dela focado: o espaço não pode "apertar" a aba de novo.
    await tester.tap(find.byKey(const Key('tab-Mixer')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tab-Montagem')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester, r);
    expect(r.c.isPlaying, isTrue);
    expect(find.byKey(const Key('arrange-play')), findsOneWidget, reason: 'continua na Montagem');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await settle(tester, r);
    expect(r.c.isPlaying, isFalse);

    // Num campo de texto, o espaço é do campo.
    await tester.tap(find.byKey(const Key('arrange-new')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-lyric-0')));
    await tester.pump();
    r.engine.calls.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await settle(tester, r);
    expect(r.engine.calls, isEmpty);
    expect(r.c.isPlaying, isFalse);
  });

  testWidgets('Palco cabe em 1366×768 e 1180×820; tocar tem pelo menos 76×56', (tester) async {
    for (final size in const [Size(1366, 768), Size(1180, 820)]) {
      final r = makeRig();
      await tester.runAsync(() => r.c.openDevice());
      await pumpApp(tester, r, size: size);
      expect(tester.takeException(), isNull, reason: 'overflow em $size');
      final play = tester.getSize(find.byKey(const Key('btn-play')));
      expect(play.width, greaterThanOrEqualTo(76));
      expect(play.height, greaterThanOrEqualTo(56));
      for (final k in ['btn-previous', 'btn-stop', 'btn-next']) {
        final s = tester.getSize(find.byKey(Key(k)));
        expect(s.width >= 44 && s.height >= 44, isTrue, reason: k);
      }
      final title = tester.widget<Text>(find.byKey(const Key('stage-title')));
      expect(title.style!.fontSize, greaterThanOrEqualTo(24));
      expect(tester.widget<Text>(find.byKey(const Key('stage-elapsed'))).style!.fontSize, greaterThanOrEqualTo(24));
      for (final tab in ['Mixer', 'Setlist', 'Saídas', 'Montagem', 'Palco']) {
        await tester.tap(find.byKey(Key('tab-$tab')));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'tela $tab em $size');
        // A faixa de estado só aparece em Saídas.
        expect(find.byKey(const Key('status-failures')), tab == 'Saídas' ? findsOneWidget : findsNothing, reason: 'faixa de estado em $tab');
      }
      await tester.pumpWidget(const SizedBox());
      r.dispose();
    }
  });

  testWidgets('sem seções nem acordes, o Palco mostra a linha do tempo da música inteira', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await pumpApp(tester, r);
    expect(find.byKey(const Key('stage-sections')), findsOneWidget);
    expect(find.byKey(const Key('cue-no-sections')), findsNothing);
  });

  testWidgets('A9: sem ponte, abre em demonstração e avisa na faixa', (tester) async {
    final r = makeRig(engine: FakeEngine(demoReason: 'ponte não carregou'));
    addTearDown(r.dispose);
    await pumpApp(tester, r);
    expect(find.byKey(const Key('status-demo')), findsNothing); // fora de Saídas a faixa não aparece
    await tester.tap(find.byKey(const Key('tab-Saídas')));
    await tester.pump();
    expect(find.byKey(const Key('status-demo')), findsOneWidget);
    expect(find.textContaining('Sem motor: demonstração'), findsWidgets);
  });

  group('A5: faixa de cifra', () {
    // 60 BPM: 1 tempo = 1 s. Compassos de 4 tempos: D | G | A D | Bm.
    final chart = ChordChart.parse('tom: D\nbpm: 60\ncompasso: 4/4\ninicio: 0\n[Verso]\n| D | G | A D | Bm |\n> letra do verso');
    final t = chart.timeline();

    test('acorde atual muda no tempo certo e o próximo aparece 1 compasso antes', () {
      expect(ChordStripState.at(chart, t, 3.99).current!.chord, 'D');
      final at4 = ChordStripState.at(chart, t, 4.0);
      expect(at4.current!.chord, 'G');
      expect(at4.next!.chord, 'A');
      expect(at4.beatsToNext, 4);
      expect(ChordStripState.at(chart, t, 9.99).current!.chord, 'A');
      expect(ChordStripState.at(chart, t, 10.0).current!.chord, 'D');
      expect(ChordStripState.at(chart, t, 0).lyric, 'letra do verso');
      expect(ChordStripState.at(chart, t, 0).section!.name, 'Verso');
    });

    test('seção sem letra não herda a letra da anterior', () {
      final c = ChordChart.parse('bpm: 60\ncompasso: 4/4\ninicio: 0\n[Verso]\n| D | G |\n> letra do verso\n[Intro]\n| A | D |');
      final tl = c.timeline();
      expect(ChordStripState.at(c, tl, 5).lyric, 'letra do verso');
      expect(ChordStripState.at(c, tl, 9).section!.name, 'Intro');
      expect(ChordStripState.at(c, tl, 9).lyric, isNull);
    });

    testWidgets('na tela: destaque, próximo e transposição +2 (D vira E)', (tester) async {
      var pos = 0.0;
      Future<void> show(int transpose) async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 900,
              height: 200,
              child: ChordStrip(
                chart: chart,
                positionSeconds: () => pos,
                playing: false,
                transpose: transpose,
                dayKey: transpose == 0 ? 'D' : transposeKey('D', transpose),
              ),
            ),
          ),
        ));
      }

      String now() => tester
          .widget<Text>(find.descendant(of: find.byKey(const Key('chord-now')), matching: find.byType(Text)))
          .data!;

      await show(0);
      expect(now(), 'D');
      // O G entra no tempo 4 e já está na tela no tempo 0 (1 compasso antes).
      expect(find.text('G'), findsOneWidget);
      expect(find.textContaining('em 4 tempos'), findsOneWidget);

      pos = 4.0;
      await show(0);
      expect(now(), 'G');
      // A janela de 3 compassos mostra até o Bm, que entra no tempo 12.
      expect(find.text('Bm'), findsOneWidget);

      pos = 0;
      await show(2);
      expect(now(), 'E');
      expect(find.text('A'), findsOneWidget); // o G vira A
    });
  });

  test('A12: o app não busca nada da rede (sem google_fonts nem http)', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final banned in ['google_fonts', 'http:', 'dio:', 'firebase']) {
      expect(pubspec.contains(banned), isFalse, reason: banned);
    }
  });
}
