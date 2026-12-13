// Spec 0006, A7 e A8: o botão da Montagem, a revisão no diálogo e o caminho sem modelo, com a
// leitura da guia, o download e o reconhecimento falsos.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playvs/engine/speech.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/ui/guide_sections_dialog.dart';
import 'package:playvs/ui/home.dart';

import 'guide_sections_test.dart' show fakeGuide;
import 'helpers.dart';

class FakeRecognizer implements SpeechRecognizer {
  FakeRecognizer(this.texts);
  final List<String> texts;
  int calls = 0;
  @override
  Future<List<String>> transcribe(List<Float32List> clips, {void Function(int done)? onProgress}) async {
    calls++;
    for (var i = 0; i < clips.length; i++) {
      onProgress?.call(i + 1);
    }
    return texts.take(clips.length).toList();
  }
}

// 120 BPM, 4/4, início em 1 s: Intro na contagem, Verso 1 no compasso 4, Refrão no 8.
final _speech = [(0.1, 0.6), (7.0, 7.6), (16.0, 16.5)];

Future<void> openArrange(WidgetTester tester, Rig r) async {
  // 1600 px: com a fonte de teste (Ahem, larga), a faixa de cifra do Palco não cabe em 1366.
  tester.view.physicalSize = const Size(1600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final song = r.c.currentSong!;
  r.c.saveChart(song, ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 1\n[Intro]\n| G | D | Em | C |\n'));
  await tester.pumpWidget(PlayvsApp(controller: r.c));
  await tester.pump();
  await tester.tap(find.byKey(const Key('tab-Montagem')));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => GuideAnalysisDeps.instance = GuideAnalysisDeps());

  testWidgets('A7: sugerir, revisar um nome e aplicar substitui as seções do rascunho', (tester) async {
    final r = makeRig(seconds: 41);
    addTearDown(r.dispose);
    final rec = FakeRecognizer(['Intro', 'Verse one', 'Chorus']);
    GuideAnalysisDeps.instance = GuideAnalysisDeps(
      loadAudio: (_) async => fakeGuide(41, _speech),
      speechProblem: () => null,
      modelPath: () => 'modelo.bin',
      modelReady: (_) => true,
      recognizer: (_) => rec,
    );
    await openArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-guide-sections')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(rec.calls, 1);
    expect(find.byKey(const Key('guide-row-2')), findsOneWidget);
    expect(find.text('"Verse one"'), findsOneWidget);
    expect(find.text('comp. 5'), findsOneWidget); // compasso de índice 4
    await tester.enterText(find.byKey(const Key('guide-name-1')), 'Verso');
    await tester.tap(find.byKey(const Key('guide-apply')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('arrange-section-0')), findsOneWidget);
    expect(find.text('Verso'), findsWidgets);
    expect(find.text('Chorus'), findsWidgets);
    expect(find.text('alterações não salvas  '), findsOneWidget);
    // Nada foi gravado ainda: a cifra no disco segue com uma seção só.
    expect(r.c.chartFor(r.c.currentSong!)!.sections.length, 1);
    await tester.tap(find.byKey(const Key('arrange-save')));
    await tester.pumpAndSettle();
    final saved = r.c.chartFor(r.c.currentSong!)!;
    expect([for (final s in saved.sections) s.name], ['Intro', 'Verso', 'Chorus']);
    // 41 s, início em 1 s, compasso de 2 s: 20 compassos.
    expect([for (final s in saved.sections) s.bars.length], [4, 4, 12]);
  });

  testWidgets('A8: sem modelo as seções vêm sem nome; baixar o modelo reconhece os nomes', (tester) async {
    final r = makeRig(seconds: 41);
    addTearDown(r.dispose);
    var ready = false;
    final rec = FakeRecognizer(['Intro', 'Verso 1', 'Refrão']);
    GuideAnalysisDeps.instance = GuideAnalysisDeps(
      loadAudio: (_) async => fakeGuide(41, _speech),
      speechProblem: () => null,
      modelPath: () => 'modelo.bin',
      modelReady: (_) => ready,
      download: (dest, onProgress) async {
        onProgress(10, 20);
        ready = true;
      },
      recognizer: (_) => rec,
    );
    await openArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-guide-sections')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-names-note')), findsOneWidget);
    expect(rec.calls, 0);
    expect(find.text('Seção 1'), findsOneWidget);

    await tester.tap(find.byKey(const Key('guide-download')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(rec.calls, 1);
    expect(find.byKey(const Key('guide-names-note')), findsNothing);
    expect(find.text('Verso 1'), findsOneWidget);
  });

  testWidgets('A8: build sem a biblioteca de fala avisa e não oferece download', (tester) async {
    final r = makeRig(seconds: 41);
    addTearDown(r.dispose);
    GuideAnalysisDeps.instance = GuideAnalysisDeps(
      loadAudio: (_) async => fakeGuide(41, _speech),
      speechProblem: () => 'reconhecimento de fala não está neste build',
      modelPath: () => 'modelo.bin',
      modelReady: (_) => true,
    );
    await openArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-guide-sections')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('reconhecimento de fala não está neste build'), findsOneWidget);
    expect(find.byKey(const Key('guide-download')), findsNothing);
    expect(find.byKey(const Key('guide-row-2')), findsOneWidget);
  });

  testWidgets('A11: pré-contagem na guia muda o início da cifra ao aplicar', (tester) async {
    final r = makeRig(seconds: 41);
    addTearDown(r.dispose);
    GuideAnalysisDeps.instance = GuideAnalysisDeps(
      // Contagem 1-2-3-4 em 0,5/1,0/1,5/2,0 s (120 BPM): 1º compasso em 2,5 s.
      loadAudio: (_) async => fakeGuide(41, [(0.5, 0.7), (1.0, 1.2), (1.5, 1.7), (2.0, 2.2), (6.6, 7.0)]),
      speechProblem: () => null,
      modelPath: () => 'modelo.bin',
      modelReady: (_) => true,
      recognizer: (_) => FakeRecognizer(['1, 2, 3, 4', 'Verso']),
    );
    await openArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-guide-sections')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-countin')), findsOneWidget);
    expect(find.textContaining('Pré-contagem de 4 tempos'), findsOneWidget);
    // "Verso" em 6,6 s cai no compasso de índice 2 (6,5–8,5 s); a seção começa no seguinte.
    expect(find.text('comp. 4'), findsOneWidget);
    await tester.tap(find.byKey(const Key('guide-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('arrange-save')));
    await tester.pumpAndSettle();
    final saved = r.c.chartFor(r.c.currentSong!)!;
    expect(saved.startSeconds, closeTo(2.5, 0.02));
    expect([for (final s in saved.sections) s.name], ['Intro', 'Verso']);
  });
}
