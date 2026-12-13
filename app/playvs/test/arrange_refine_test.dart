// Spec 0004: A23 (R26, rascunho que não se perde e renomear sem perder acordes), A24 (R27, tirar
// linha), A25 (R28, clique na linha do tempo seleciona na Estrutura), A26 (R29, controle de
// reprodução), A27 (R30, menu "Gerar cifras") e A28 (R31, seções de mesmo nome).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/importer.dart';
import 'package:playvs/ui/home.dart';

import 'helpers.dart';

/// 60 BPM, 4/4, 1º compasso em 2 s: o compasso n começa em 2 + 4n s.
ChordChart chart() => ChordChart.parse('''
bpm: 60
compasso: 4/4
inicio: 2
[Intro]
| G | D | Em | C |
[Verso]
| G | D | Em | C |
> letra da linha 1
| C | D | G | G |
> letra da linha 2
[Refrão x2]
| C | D | G | Em |
''');

/// Três "Refrão" vazios, como sai da marcação pelo player ou da guia.
ChordChart threeChoruses() => ChordChart.parse('''
bpm: 60
compasso: 4/4
[Intro]
| A | A |
[Refrão]
| - | - | - | - |
> refrão um
[Verso]
| - | - |
[Refrão]
| - | - | - | - |
> refrão dois
[refrao]
| - | - | - |
''');

List<String?> chordsOf(Section s) => [for (final b in s.bars) b.slots.first.chord];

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

Future<void> answer(WidgetTester tester, String text) async {
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField).last, text);
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

ChordChart savedOf(Rig r) =>
    ChordChart.parse(File(p.join(r.c.currentSong!.folder, kChartName)).readAsStringSync());

void main() {
  group('rascunho e renomear (R26, A23)', () {
    testWidgets('renomear, trocar de tela e de música e voltar mantém o rascunho; Descartar volta ao arquivo',
        (tester) async {
      final r = makeRig();
      addTearDown(r.dispose);
      r.c.saveChart(r.c.currentSong!, chart());
      await pumpArrange(tester, r);
      await tester.tap(find.byKey(const Key('arrange-section-1'))); // Verso
      await tester.pump();
      await tester.tap(find.byKey(const Key('arrange-rename')));
      await answer(tester, 'Verso A');
      expect(find.text('Verso A'), findsWidgets);

      // Outra tela: avisa que há alterações não salvas; "Sair sem salvar" guarda o rascunho.
      await tester.tap(find.byKey(const Key('tab-Palco')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('unsaved-dialog')), findsOneWidget);
      expect(find.textContaining('Música 1'), findsWidgets);
      await tester.tap(find.byKey(const Key('unsaved-leave')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('arrange-play')), findsNothing, reason: 'foi para o Palco');
      await tester.tap(find.byKey(const Key('tab-Montagem')));
      await tester.pump();
      expect(find.text('Verso A'), findsWidgets);
      expect(find.textContaining('alterações não salvas'), findsOneWidget);

      // Outra música e volta.
      await tester.runAsync(() => r.c.selectSong(1));
      await tester.pump();
      expect(find.text('Verso A'), findsNothing);
      await tester.runAsync(() => r.c.selectSong(0));
      await tester.pump();
      expect(find.text('Verso A'), findsWidgets);

      // Descartar volta ao que está no arquivo.
      await tester.tap(find.byKey(const Key('arrange-discard')));
      await tester.pump();
      expect(find.text('Verso A'), findsNothing);
      expect(find.textContaining('alterações não salvas'), findsNothing);
      await tester.tap(find.byKey(const Key('tab-Palco')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('unsaved-dialog')), findsNothing, reason: 'nada a salvar');
      await tester.tap(find.byKey(const Key('tab-Montagem')));
      await tester.pump();
      expect(find.text('Verso A'), findsNothing);
    });

    testWidgets('aviso ao sair: "Continuar editando" fica; "Salvar" grava e sai', (tester) async {
      final r = makeRig();
      addTearDown(r.dispose);
      r.c.saveChart(r.c.currentSong!, chart());
      await pumpArrange(tester, r);
      await tester.tap(find.byKey(const Key('arrange-section-1')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('arrange-rename')));
      await answer(tester, 'Verso A');

      await tester.tap(find.byKey(const Key('tab-Mixer')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unsaved-stay')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('arrange-save')), findsOneWidget, reason: 'continua na Montagem');
      expect(savedOf(r).sections[1].name, 'Verso');

      await tester.tap(find.byKey(const Key('tab-Mixer')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unsaved-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('arrange-save')), findsNothing, reason: 'foi para o Mixer');
      expect(savedOf(r).sections[1].name, 'Verso A');
      expect(r.c.arrangeDrafts, isEmpty);
    });

    test('renomear uma seção que repete outra fica com os acordes dela', () {
      final c = ChordChart.parse('bpm: 60\n[Refrão]\n| C | D |\n[Verso]\n| G |\n[Refrão]\n');
      c.renameSection(2, 'Refrão final');
      expect(c.sections[2].name, 'Refrão final');
      expect(c.sections[2].isReference, isFalse);
      expect(chordsOf(c.sections[2]), ['C', 'D']);
      // Cópia solta: mudar uma não muda a outra.
      c.sections[2].lines.first.bars.first.slots.first.chord = 'Am';
      expect(chordsOf(c.sections[0]), ['C', 'D']);
      expect(() => ChordChart.parse(c.write()), returnsNormally);
    });

    test('renomear a seção que é repetida passa os acordes para a seguinte de mesmo nome', () {
      final c = ChordChart.parse('bpm: 60\n[Refrão]\n| C | D |\n> letra\n[Verso]\n| G |\n[Refrão]\n[Refrão]\n');
      c.renameSection(0, 'Abertura');
      expect(c.sections.map((s) => s.name), ['Abertura', 'Verso', 'Refrão', 'Refrão']);
      expect(chordsOf(c.sections[0]), ['C', 'D']);
      expect(c.sections[2].isReference, isFalse);
      expect(chordsOf(c.sections[2]), ['C', 'D']);
      expect(c.sections[2].lines.first.lyric, 'letra');
      expect(c.sections[3].isReference, isTrue);
      expect(chordsOf(c.definitionOf(c.sections[3])), ['C', 'D']);
      final again = ChordChart.parse(c.write());
      expect(again.totalBars, c.totalBars);
    });
  });

  testWidgets('tirar uma linha de compassos (R27, A24)', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    r.c.saveChart(r.c.currentSong!, chart());
    await pumpArrange(tester, r);
    // Intro tem uma linha só: sem botão.
    expect(find.byKey(const Key('arrange-remove-line-0')), findsNothing);
    await tester.tap(find.byKey(const Key('arrange-section-1'))); // Verso, 2 linhas
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('arrange-remove-line-1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-remove-line-1')));
    await tester.pump();
    expect(find.byKey(const Key('arrange-remove-line-0')), findsNothing, reason: 'sobrou uma linha');
    await tester.tap(find.byKey(const Key('arrange-save')));
    await tester.pump();
    final verso = savedOf(r).sections[1];
    expect(verso.lines.length, 1);
    expect(chordsOf(verso), ['G', 'D', 'Em', 'C']);
    expect(File(p.join(r.c.currentSong!.folder, kChartName)).readAsStringSync(), isNot(contains('letra da linha 2')));
  });

  testWidgets('clique na linha do tempo e avançar 1 compasso selecionam na Estrutura (R28, A25)', (tester) async {
    final r = makeRig(seconds: 60);
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    r.c.saveChart(r.c.currentSong!, chart());
    await pumpArrange(tester, r);
    expect(tester.widget<ListTile>(find.byKey(const Key('arrange-section-0'))).selected, isTrue);

    // 23 s fica no 6º compasso (22 a 26 s): o 2º do Verso.
    final rect = tester.getRect(find.byKey(const Key('arrange-timeline')));
    await tester.tapAt(Offset(rect.left + rect.width * 23 / 30, rect.top + 60));
    await settle(tester, r);
    expect(tester.widget<ListTile>(find.byKey(const Key('arrange-section-1'))).selected, isTrue);
    expect(find.byKey(const Key('arrange-bar-selected-0-1')), findsOneWidget);

    // Avançar 1 compasso: 3º do Verso.
    await tester.tap(find.byKey(const Key('arrange-bar-forward')));
    await settle(tester, r);
    expect(find.byKey(const Key('arrange-bar-selected-0-2')), findsOneWidget);
    expect(find.byKey(const Key('arrange-bar-selected-0-1')), findsNothing);

    // Voltar para o Intro troca a seção.
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const Key('arrange-bar-back')));
      await settle(tester, r);
    }
    expect(tester.widget<ListTile>(find.byKey(const Key('arrange-section-0'))).selected, isTrue);
    expect(find.byKey(const Key('arrange-bar-selected-0-3')), findsOneWidget);
  });

  testWidgets('controle de reprodução: voltar, tocar, pausar, avançar (R29, A26)', (tester) async {
    final r = makeRig(seconds: 60);
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    r.c.saveChart(r.c.currentSong!, chart());
    await pumpArrange(tester, r);
    expect(find.text('-1 compasso'), findsNothing);
    expect(find.text('+1 compasso'), findsNothing);
    final xs = [
      for (final k in ['arrange-bar-back', 'arrange-play', 'arrange-pause', 'arrange-bar-forward'])
        tester.getCenter(find.byKey(Key(k))).dx
    ];
    expect(xs, orderedEquals([...xs]..sort()));
    IconButton button(String k) => tester.widget<IconButton>(find.byKey(Key(k)));
    expect(button('arrange-pause').onPressed, isNull, reason: 'parado');
    await tester.tap(find.byKey(const Key('arrange-play')));
    await settle(tester, r);
    expect(r.c.isPlaying, isTrue);
    expect(button('arrange-play').onPressed, isNull, reason: 'tocando');
    await tester.tap(find.byKey(const Key('arrange-pause')));
    await settle(tester, r);
    expect(r.c.isPlaying, isFalse);
    expect(button('arrange-play').onPressed, isNotNull);
  });

  testWidgets('menu "Gerar cifras" com as três opções (R30, A27)', (tester) async {
    final r = makeRig(seconds: 60);
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    r.c.saveChart(r.c.currentSong!, chart());
    await pumpArrange(tester, r);
    expect(find.text('Abrir'), findsNothing);
    expect(find.text('Colar'), findsNothing);
    await tester.tap(find.byKey(const Key('arrange-generate')));
    await tester.pumpAndSettle();
    expect(find.text('Do arquivo'), findsOneWidget);
    expect(find.text('Colar do site'), findsOneWidget);
    expect(find.text('Gerar com IA'), findsOneWidget);
    expect(tester.widget<MenuItemButton>(find.byKey(const Key('arrange-paste'))).onPressed, isNotNull);
    await tester.tapAt(const Offset(5, 760)); // fecha o menu
    await tester.pumpAndSettle();

    await r.c.play();
    await settle(tester, r);
    // Tocando, o player anda sozinho: pump com tempo em vez de pumpAndSettle.
    await tester.tap(find.byKey(const Key('arrange-generate')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<MenuItemButton>(find.byKey(const Key('arrange-paste'))).onPressed, isNull);
    expect(tester.widget<MenuItemButton>(find.byKey(const Key('arrange-chords-audio'))).onPressed, isNull);
    expect(tester.widget<MenuItemButton>(find.byKey(const Key('arrange-upload'))).onPressed, isNotNull);
    await tester.tapAt(const Offset(5, 760));
    await tester.pump(const Duration(milliseconds: 300));
    await r.c.stop();
    await settle(tester, r);
  });

  group('seções de mesmo nome (R31, A28)', () {
    test('escrever num Refrão vazio muda os outros vazios; quem foi editado diferente fica', () {
      final c = threeChoruses();
      expect(c.setBarChords(1, 0, Bar([ChordSlot('G')])), 2);
      expect(chordsOf(c.sections[1]), ['G', null, null, null]);
      expect(chordsOf(c.sections[3]), ['G', null, null, null]);
      expect(chordsOf(c.sections[4]), ['G', null, null], reason: '"refrao" casa com "Refrão"');
      expect(chordsOf(c.sections[2]), [null, null], reason: 'Verso não muda');

      // O 2º Refrão é editado diferente e fica assim.
      expect(c.setBarChords(3, 0, Bar([ChordSlot('Am')])), 0);
      expect(c.setBarChords(1, 0, Bar([ChordSlot('C')])), 1);
      expect(chordsOf(c.sections[3]), ['Am', null, null, null]);
      expect(chordsOf(c.sections[4]), ['C', null, null]);

      // Compasso que o outro não tem: não cria.
      c.setBarChords(1, 3, Bar([ChordSlot('D')]));
      expect(chordsOf(c.sections[4]), ['C', null, null]);
      expect(chordsOf(c.sections[3]), ['Am', null, null, 'D']);
      // Cópias soltas.
      c.sections[3].bars[3].slots.first.chord = 'E';
      expect(chordsOf(c.sections[1]).last, 'D');
    });

    test('"Copiar para as outras" sobrescreve só os acordes e mantém a letra', () {
      final c = threeChoruses();
      c.setBarChords(3, 0, Bar([ChordSlot('Am')]));
      final src = c.sections[1];
      for (var i = 0; i < 4; i++) {
        src.lines.first.bars[i] = Bar([ChordSlot(['C', 'G', 'D', 'Em'][i])]);
      }
      expect(c.copyChordsToSameNamed(1), 2);
      expect(chordsOf(c.sections[3]), ['C', 'G', 'D', 'Em']);
      expect(c.sections[3].lines.first.lyric, 'refrão dois');
      expect(chordsOf(c.sections[4]), ['C', 'G', 'D']);
      expect(c.sameNamedCount(1), 2);
      expect(c.sameNamedCount(2), 0);
    });

    test('seção marcada com nome que já tem acordes nasce com eles', () {
      final c = ChordChart.parse('bpm: 60\n[Intro]\n| A | A |\n[Refrão]\n| C | G | D | Em |\n[Verso]\n| - | - | - | - | - | - |\n');
      // A cifra tem 12 compassos; marca "Refrão" no compasso 14, depois do fim.
      final i = c.startSectionAt(14, 'Refrão');
      expect(chordsOf(c.sections[i]), ['C', 'G', 'D', 'Em']);
    });

    testWidgets('na tela: editar um compasso do Refrão passa para o outro e avisa', (tester) async {
      final r = makeRig();
      addTearDown(r.dispose);
      r.c.saveChart(r.c.currentSong!, threeChoruses());
      await pumpArrange(tester, r);
      await tester.tap(find.byKey(const Key('arrange-section-1')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('arrange-bar-0-0')));
      await answer(tester, 'G');
      expect(tester.widget<Text>(find.byKey(const Key('arrange-message'))).data, contains('2 outras'));
      await tester.tap(find.byKey(const Key('arrange-save')));
      await tester.pump();
      final saved = savedOf(r);
      expect(chordsOf(saved.sections[3]).first, 'G');
      expect(chordsOf(saved.sections[4]).first, 'G');
      // "Copiar para as outras" aparece quando há outras de mesmo nome.
      expect(find.byKey(const Key('arrange-copy-same-name')), findsOneWidget);
      await tester.tap(find.byKey(const Key('arrange-section-0'))); // Intro, sem outra de mesmo nome
      await tester.pump();
      expect(find.byKey(const Key('arrange-copy-same-name')), findsNothing);
    });
  });
}
