// Spec 0004: A21 (painel da cifra com abas, expandir e recolher) e A22 (linha do tempo das seções).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playvs/model/app_data.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/ui/home.dart';
import 'package:playvs/ui/widgets/section_timeline.dart';

import 'helpers.dart';

// 60 BPM: 1 tempo = 1 s; 4/4: 1 compasso = 4 s. Intro 2 compassos, Verso 4, Refrão 4.
const _cifra = 'tom: D\nbpm: 60\ncompasso: 4/4\ninicio: 2\n'
    '[Intro]\n| D | G |\n'
    '[Verso]\n| D | G | A | Bm |\n> primeira linha do verso\n| D | G | A | D |\n> segunda linha do verso\n'
    '[Refrão]\n| G | A | D | D |\n> linha do refrão\n';

Future<void> pumpApp(WidgetTester tester, Rig r, {Size size = const Size(1366, 768)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(PlayvsApp(controller: r.c));
  await tester.pump();
}

void main() {
  group('A21: painel da cifra', () {
    testWidgets('expandido até 200 px, recolhido até 56 px com o acorde atual e o próximo', (tester) async {
      for (final size in const [Size(1366, 768), Size(1180, 820)]) {
        final r = makeRig();
        await tester.runAsync(() => r.c.openDevice());
        expect(r.c.loadChartText(r.c.currentSong!, _cifra), isNull);
        r.c.setStagePanelOpen(true);
        await pumpApp(tester, r, size: size);
        expect(tester.takeException(), isNull, reason: 'overflow em $size');

        final panel = find.byKey(const Key('stage-panel'));
        expect(tester.getSize(panel).height, lessThanOrEqualTo(200), reason: 'expandido em $size');
        expect(tester.getSize(panel).height, greaterThanOrEqualTo(180), reason: 'faixa de acordes alta em $size');
        // Na contagem ainda não há acorde atual; a faixa mostra o próximo.
        expect(find.byKey(const Key('chord-next')), findsOneWidget);

        await tester.tap(find.byKey(const Key('stage-panel-toggle')));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'recolhido em $size');
        expect(tester.getSize(panel).height, lessThanOrEqualTo(56), reason: 'recolhido em $size');
        expect(find.byKey(const Key('chord-next')), findsNothing);
        // Na contagem (posição 0, cifra começa em 2 s) o primeiro acorde é o próximo: D.
        final summary = find.byKey(const Key('stage-panel-summary'));
        expect(summary, findsOneWidget);
        expect(tester.widget<Text>(summary).textSpan!.toPlainText(), contains('próximo D'));
        expect(r.c.data.stagePanelOpen, isFalse);

        await tester.pumpWidget(const SizedBox());
        r.dispose();
      }
    });

    testWidgets('Lyrics mostra a linha atual e a próxima; aba e recolhido ficam entre telas e no app.json',
        (tester) async {
      final r = makeRig();
      addTearDown(r.dispose);
      await tester.runAsync(() => r.c.openDevice());
      expect(r.c.loadChartText(r.c.currentSong!, _cifra), isNull);
      r.c.setStagePanelOpen(true);
      await pumpApp(tester, r);

      await tester.tap(find.byKey(const Key('stage-tab-lyrics')));
      await tester.pump();
      // Posição 0: antes do verso, a próxima linha é a primeira.
      expect(tester.widget<Text>(find.byKey(const Key('lyrics-next'))).data, 'primeira linha do verso');

      // Tempo 2 + 8 (intro) = 10 s: começa o verso.
      await tester.runAsync(() => r.c.seekCurrent(10.5));
      await tester.pump();
      expect(tester.widget<Text>(find.byKey(const Key('lyrics-now'))).data, 'primeira linha do verso');
      expect(tester.widget<Text>(find.byKey(const Key('lyrics-next'))).data, 'segunda linha do verso');

      await tester.tap(find.byKey(const Key('stage-tab-video')));
      await tester.pump();
      expect(find.textContaining('Vídeo'), findsWidgets);
      await tester.tap(find.byKey(const Key('stage-panel-toggle')));
      await tester.pump();

      await tester.tap(find.byKey(const Key('tab-Mixer')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('tab-Palco')));
      await tester.pump();
      expect(r.c.data.stageTab, 'video');
      expect(r.c.data.stagePanelOpen, isFalse);
      expect(find.byKey(const Key('lyrics-now')), findsNothing);

      final back = AppData.fromJson(r.c.data.toJson());
      expect(back.stageTab, 'video');
      expect(back.stagePanelOpen, isFalse);
      // app.json antigo abre com o painel recolhido (spec 0011: o mixer ganha o espaço) na aba Cifras.
      final old = AppData.fromJson({'format': 1});
      expect(old.stagePanelOpen, isFalse);
      expect(old.stageTab, 'cifras');
    });
  });

  group('A22: linha do tempo das seções', () {
    final chart = ChordChart.parse(_cifra);
    final t = chart.timeline();
    const width = 1000.0;

    test('com o áudio andando, 1 compasso depois tudo andou 1 compasso e o cursor fica na linha do agora', () {
      // 18 s: no Verso (10 a 42 s), já longe do começo.
      final a = SectionTimelineLayout.compute(chart, t, 18.0, width);
      expect(a.nowX, closeTo(200, 1e-9));
      expect(a.pxPerBar, closeTo((width - a.nowX) / 16, 1e-9));
      expect(a.current!.name, 'Verso');

      final b = SectionTimelineLayout.compute(chart, t, 22.0, width);
      for (final name in ['Verso', 'Refrão']) {
        final x0 = a.blocks.firstWhere((s) => s.section.name == name).left;
        final x1 = b.blocks.firstWhere((s) => s.section.name == name).left;
        expect(x0 - x1, closeTo(a.pxPerBar, 1e-9), reason: name);
      }
      final verso = b.blocks.firstWhere((s) => s.section.name == 'Verso');
      expect(verso.bars, 8);
      expect(verso.width, closeTo(8 * a.pxPerBar, 1e-9));
    });

    test('no começo o início do áudio fica na borda esquerda, sem vazio, e o cursor anda até o agora', () {
      final z = SectionTimelineLayout.compute(chart, t, 0.0, width);
      expect(z.nowX, closeTo(0, 1e-9));
      // O áudio (0 s) está em x = 0; o Intro, que começa em 2 s, 2 tempos depois.
      final intro = z.blocks.firstWhere((s) => s.section.name == 'Intro');
      expect(intro.left, closeTo(2 * z.pxPerBeat, 1e-9));
      final mid = SectionTimelineLayout.compute(chart, t, 6.0, width);
      expect(mid.nowX, greaterThan(0));
      expect(mid.nowX, lessThan(200));
    });

    test('na contagem antes do 1º compasso o primeiro bloco fica à direita do agora', () {
      final l = SectionTimelineLayout.compute(chart, t, 0.0, width);
      expect(l.current, isNull);
      expect(l.blocks.first.left, greaterThan(l.nowX));
      expect(l.barLines.first.bar, 1);
    });

    test('deslocar a visão move tudo e o cursor sai da linha do agora; zoom muda a largura do compasso', () {
      final a = SectionTimelineLayout.compute(chart, t, 18.0, width);
      final b = SectionTimelineLayout.compute(chart, t, 18.0, width, panBeats: 4);
      expect(a.nowX - b.nowX, closeTo(4 * a.pxPerBeat, 1e-9));
      final z = SectionTimelineLayout.compute(chart, t, 18.0, width, barsVisibleExact: 8);
      expect(z.pxPerBar, closeTo(2 * a.pxPerBar, 1e-9));
    });

    testWidgets('botões de zoom e Seguir; com doubleTapToSelect só o duplo toque escolhe', (tester) async {
      final picked = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            height: 140,
            child: SectionTimeline(
                chart: chart,
                positionSeconds: () => 11.0,
                playing: false,
                doubleTapToSelect: true,
                onSection: (n, b) => picked.add(n)),
          ),
        ),
      ));
      expect(find.byKey(const Key('timeline-follow')), findsNothing);
      await tester.drag(find.byKey(const Key('timeline-wave')).evaluate().isEmpty
          ? find.byType(SectionTimeline)
          : find.byKey(const Key('timeline-wave')), const Offset(-120, 0));
      await tester.pump();
      expect(find.byKey(const Key('timeline-follow')), findsOneWidget);
      await tester.tap(find.byKey(const Key('timeline-follow')));
      await tester.pump();
      expect(find.byKey(const Key('timeline-follow')), findsNothing);
      await tester.tap(find.byKey(const Key('timeline-zoom-in')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('section-now')));
      await tester.pump(const Duration(seconds: 1));
      expect(picked, isEmpty);
      await tester.tap(find.byKey(const Key('section-now')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byKey(const Key('section-now')));
      await tester.pump(const Duration(seconds: 1));
      expect(picked, hasLength(1));
    });

    testWidgets('na tela: seção atual destacada, com nome e compassos', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            height: 140,
            child: SectionTimeline(chart: chart, positionSeconds: () => 11.0, playing: false),
          ),
        ),
      ));
      final now = find.byKey(const Key('section-now'));
      expect(now, findsOneWidget);
      expect(find.descendant(of: now, matching: find.text('Verso')), findsOneWidget);
      expect(find.descendant(of: now, matching: find.text('8 comp.')), findsOneWidget);
      expect(find.text('Refrão'), findsWidgets);
    });
  });
}
