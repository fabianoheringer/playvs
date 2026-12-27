// Spec 0004: A17 (R20, posição e player da Montagem), A18 (R21, marcar seções no compasso
// ouvido), A19 (R22, repetir acordes) e a parte do A16 (R19) que mostra BPM e tom detectados.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/controller/show_controller.dart';
import 'package:playvs/model/audio_analysis.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/importer.dart';
import 'package:playvs/model/store.dart';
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
[Refrão x2]
| C | D | G | Em |
''');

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
  group('marcar seção no compasso (R21)', () {
    test('compasso mais perto do instante ouvido', () {
      final c = chart();
      expect(c.barNearest(2.0), 0);
      expect(c.barNearest(17.9), 4); // 18 s é o compasso 5 (índice 4)
      expect(c.barNearest(19.9), 4);
      expect(c.barNearest(20.1), 5);
      expect(c.barNearest(0.5), 0);
      expect(c.barNearest(-1), -1);
      expect(c.barStartSeconds(4), 18);
    });

    test('no meio de uma seção: corta ali e a letra fica na primeira parte', () {
      final c = chart();
      final i = c.startSectionAt(6, 'Pré-refrão'); // 3º compasso do Verso
      expect(i, 2);
      expect(c.sections.map((s) => s.name), ['Intro', 'Verso', 'Pré-refrão', 'Refrão']);
      expect(c.sections[1].bars.length, 2);
      expect(c.sections[1].lines.first.lyric, 'letra da linha 1');
      expect(c.sections[2].bars.map((b) => b.slots.first.chord), ['Em', 'C', 'C', 'D', 'G', 'G']);
      // O total não muda e a nova começa no compasso pedido.
      expect(c.barOfEntry(2), 6);
      // E volta igual do arquivo.
      final again = ChordChart.parse(c.write());
      expect(again.sections.map((s) => s.name), ['Intro', 'Verso', 'Pré-refrão', 'Refrão']);
    });

    test('tirar a marca: os compassos voltam para a seção anterior', () {
      final c = chart();
      final total = c.totalBars;
      c.startSectionAt(6, 'Pré-refrão');
      expect(c.removeSectionStartAt(6), 1);
      expect(c.sections.map((s) => s.name), ['Intro', 'Verso', 'Refrão']);
      expect(c.totalBars, total);
      expect(() => c.removeSectionStartAt(7), throwsA(isA<ChordChartError>()));
      expect(() => c.removeSectionStartAt(0), throwsA(isA<ChordChartError>()));
    });

    test('depois do fim: completa com compassos vazios e a nova ganha 4', () {
      final c = chart();
      final total = c.totalBars; // 4 + 8 + 4×2 = 20
      expect(total, 20);
      final i = c.startSectionAt(22, 'Final');
      expect(c.sections[i].name, 'Final');
      expect(c.barOfEntry(i), 22);
      expect(c.totalBars, 26);
      expect(c.sections[i - 1].name, 'Instrumental'); // o último era uma repetição: não cresce
      // Agora o último é o Final (simples): ele mesmo cresce até a próxima marca.
      final j = c.startSectionAt(28, 'Fim');
      expect(c.sections[j - 1].name, 'Final');
      expect(c.sections[j - 1].bars.length, 6);
    });

    test('cifra vazia: a primeira marca cria Intro até ali', () {
      final c = ChordChart(bpm: 90);
      expect(c.startSectionAt(0, 'Intro'), 0);
      final d = ChordChart(bpm: 90);
      expect(d.startSectionAt(3, 'Verso'), 1);
      expect(d.sections.first.name, 'Intro');
      expect(d.sections.first.bars.length, 3);
    });

    test('recusa: antes do 1º compasso, onde já começa uma seção, e dentro de repetição', () {
      final c = chart();
      expect(() => c.startSectionAt(-1, 'X'), throwsA(isA<ChordChartError>()));
      expect(() => c.startSectionAt(4, 'X'), throwsA(isA<ChordChartError>()));
      expect(() => c.startSectionAt(13, 'X'), throwsA(isA<ChordChartError>())); // Refrão x2
      expect(() => c.startSectionAt(18, 'X'), throwsA(isA<ChordChartError>())); // 2ª volta do Refrão
      expect(c.sections.length, 3, reason: 'nada muda quando recusa');
      final r = ChordChart.parse('bpm: 60\n[Verso]\n| G | D | C | G |\n[Refrão]\n| C |\n[Verso]\n');
      expect(() => r.startSectionAt(2, 'X'), throwsA(isA<ChordChartError>())); // Verso tem cópia depois
      expect(() => r.startSectionAt(6, 'X'), throwsA(isA<ChordChartError>())); // dentro da cópia
    });
  });

  group('posição da Montagem (R20)', () {
    test('parado: só remonta a lista na posição', () async {
      final r = makeRig();
      addTearDown(r.dispose);
      await r.c.openDevice();
      r.engine.calls.clear();
      await r.c.seekCurrent(12.5);
      expect(r.engine.calls, ['set_playlist:${r.manifest(1)}@600000']);
      expect(r.c.positionSeconds(), 12.5);
      expect(r.c.isPlaying, isFalse);
      // Tocar começa dali.
      await r.c.play();
      r.engine.advance(48000);
      r.c.poll();
      expect(r.c.positionSeconds(), closeTo(13.5, 0.01));
    });

    test('tocando: para, posiciona e volta a tocar; fora da música fica no limite', () async {
      final r = makeRig(seconds: 60);
      addTearDown(r.dispose);
      await r.c.openDevice();
      await r.c.play();
      r.engine.advance(48000 * 3);
      r.engine.calls.clear();
      await r.c.seekCurrent(40);
      expect(r.engine.calls, ['stop', 'set_playlist:${r.manifest(1)}@1920000', 'play']);
      expect(r.c.isPlaying, isTrue);
      r.engine.calls.clear();
      await r.c.seekCurrent(-3);
      expect(r.engine.calls, ['stop', 'set_playlist:${r.manifest(1)}', 'play']);
      r.engine.calls.clear();
      await r.c.seekCurrent(999);
      expect(r.engine.calls[1], 'set_playlist:${r.manifest(1)}@${48000 * 60 - 1}');
    });

    test('o instante ouvido desconta a latência de saída tocando', () async {
      final r = makeRig();
      addTearDown(r.dispose);
      await r.c.openDevice();
      await r.c.seekCurrent(10);
      expect(r.c.heardSeconds(), 10); // parado: o que está na tela
    });
  });

  testWidgets('Montagem: tocar, marcar seção no compasso, 1º compasso aqui, tocar desta seção', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    final song = r.c.currentSong!;
    r.c.saveChart(song, chart());
    await pumpArrange(tester, r);

    await tester.tap(find.byKey(const Key('arrange-play')));
    await settle(tester, r);
    expect(r.c.isPlaying, isTrue);
    // Toca até 25,9 s (compasso 7, índice 6, começa em 26 s): marca "Pré-refrão" ali.
    r.engine.advance((25.9 * 48000).round());
    r.c.poll();
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-mark-name-Pré-refrão')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-mark')));
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const Key('arrange-message'))).data, contains('compasso 7'));
    expect(find.text('Pré-refrão'), findsWidgets);
    expect(r.c.isPlaying, isTrue, reason: 'marcar não para a música');
    // A sugestão passa para o nome seguinte.
    expect(tester.widget<ChoiceChip>(find.byKey(const Key('arrange-mark-name-Refrão'))).selected, isTrue);

    // Salvar grava no arquivo.
    await tester.tap(find.byKey(const Key('arrange-save')));
    await tester.pump();
    final saved = ChordChart.parse(File(p.join(song.folder, kChartName)).readAsStringSync());
    expect(saved.sections.map((s) => s.name), ['Intro', 'Verso', 'Pré-refrão', 'Refrão']);

    // Pausa (botão), 1º compasso aqui.
    await tester.tap(find.byKey(const Key('arrange-pause')));
    await settle(tester, r);
    expect(r.c.isPlaying, isFalse);
    await tester.tap(find.byKey(const Key('arrange-set-start')));
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const Key('arrange-message'))).data, contains('0:25.900'));

    // Tocar desta seção (a selecionada é a Pré-refrão, compasso 7): posiciona e toca.
    r.engine.calls.clear();
    await tester.tap(find.byKey(const Key('arrange-play-section')));
    await settle(tester, r);
    // Início 25,9 s + 6 compassos de 4 s = 49,9 s.
    expect(r.engine.calls, ['set_playlist:${r.manifest(1)}@${(49.9 * 48000).round()}', 'play']);
  });

  testWidgets('Montagem: nova linha repetindo os acordes e compasso repetindo o anterior (R22)', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    final song = r.c.currentSong!;
    r.c.saveChart(song, chart());
    await pumpArrange(tester, r);
    await tester.ensureVisible(find.byKey(const Key('arrange-section-1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-section-1'))); // Verso
    await tester.pump();
    // A linha do tempo ocupa a parte de cima: a grade rola até os botões.
    await tester.ensureVisible(find.byKey(const Key('arrange-new-line-repeat')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-new-line-repeat')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('arrange-repeat-bar-0')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-repeat-bar-0')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-save')));
    await tester.pump();
    final saved = ChordChart.parse(File(p.join(song.folder, kChartName)).readAsStringSync());
    final verso = saved.sections[1];
    expect(verso.lines.length, 3);
    expect(verso.lines[2].bars.map((b) => b.slots.first.chord), ['C', 'D', 'G', 'G']);
    expect(verso.lines[2].lyric, isNull);
    expect(verso.lines[0].bars.map((b) => b.slots.first.chord), ['G', 'D', 'Em', 'C', 'C']);
    // Cópias soltas: o arquivo não usa "%" para elas.
    expect(File(p.join(song.folder, kChartName)).readAsStringSync(), isNot(contains('%')));
  });

  group('BPM e tom detectados (R19)', () {
    test('analisa as músicas sem análise, mostra no lugar da cifra e não analisa tocando', () async {
      final r = makeRig(songs: 2);
      addTearDown(r.dispose);
      final asked = <String>[];
      final c = ShowController(
        engine: r.engine,
        store: AppStore(p.join(r.dir.path, 'dados2')),
        data: r.c.data,
        autoPoll: false,
        autoAnalyze: true,
        analyzer: (req) async {
          asked.add(req.title);
          return SongAnalysis(bpm: 72, key: 'G', beatsPerBar: 4, startSeconds: 1.25, bpmSource: 'click', keySource: 'audio');
        },
      );
      addTearDown(c.dispose);
      await c.openDevice(); // o poll dispara a análise da primeira
      await Future<void>.delayed(Duration.zero);
      c.poll();
      await Future<void>.delayed(Duration.zero);
      expect(asked, ['Música 1', 'Música 2']);
      final s1 = c.songAt(0)!;
      expect(c.bpmOf(s1), 72);
      expect(c.keyOf(s1), 'G');
      c.setTranspose(0, 2);
      expect(c.dayKey(0), 'A');
      // Os dados da música (preenchidos pelo detectado) mandam no BPM; a cifra só manda no tom.
      c.saveChart(s1, ChordChart(bpm: 90, key: 'D'));
      expect(c.bpmOf(s1), 72);
      expect(c.dayKey(0), 'E');
      // Gravado no app.json.
      final back = AppStore(p.join(r.dir.path, 'dados2')).load();
      expect(back.songs[s1.id]!.analysis!.startSeconds, 1.25);

      // Tocando, não analisa.
      s1.analysis = null;
      await c.play();
      c.poll();
      await Future<void>.delayed(Duration.zero);
      expect(asked.length, 2);
      expect(await c.analyzeSong(s1), isNull);
    });

    testWidgets('Montagem: "Usar o detectado" troca BPM, tom, compasso e início', (tester) async {
      final r = makeRig();
      addTearDown(r.dispose);
      final song = r.c.currentSong!;
      song.analysis = SongAnalysis(bpm: 72.5, key: 'Bb', beatsPerBar: 3, startSeconds: 1.2504, bpmSource: 'click', keySource: 'audio');
      r.c.saveChart(song, chart());
      await pumpArrange(tester, r);
      expect(tester.widget<Text>(find.byKey(const Key('arrange-detected'))).data,
          '72.5 BPM · tom Bb · 3/4 · início 0:01.250');
      await tester.ensureVisible(find.byKey(const Key('arrange-use-detected')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('arrange-use-detected')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('arrange-save')));
      await tester.pump();
      final saved = ChordChart.parse(File(p.join(song.folder, kChartName)).readAsStringSync());
      expect(saved.bpm, 72.5);
      expect(saved.key, 'Bb');
      expect(saved.beatsPerBar, 3);
      expect(saved.startSeconds, 1.25);
      expect(find.byKey(const Key('arrange-use-detected')), findsNothing);
    });
  });
}
