// Spec 0007: A5 (R8, R9), A7 (R1, R9), A10 (sem internet) e o link recusado (ADR-007).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/importer.dart';
import 'package:playvs/ui/home.dart';

import 'helpers.dart';

const _pasted = '''
Tom: G
[Intro]
G  D  Em  C

[Primeira Parte]
G              D
  Linha um de teste
Em             C
  Linha dois de teste

[Refrão]
C   D   G
  Refrão de teste
''';

Future<void> pumpArrange(WidgetTester tester, Rig r) async {
  tester.view.physicalSize = const Size(1366, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(PlayvsApp(controller: r.c));
  await tester.tap(find.byKey(const Key('tab-Montagem')));
  await tester.pump();
}

Future<void> openPaste(WidgetTester tester, String text) async {
  await tester.tap(find.byKey(const Key('arrange-generate'))); // menu "Gerar cifras" (spec 0004, R30)
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('arrange-paste')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('paste-text')), text);
  await tester.tap(find.byKey(const Key('paste-read')));
  await tester.pumpAndSettle();
}

String? messageOf(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('arrange-message'))).data;

/// A10: nenhuma conexão sai do app enquanto se cola o texto.
class _NoNetwork extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => throw StateError('colar o texto não deveria usar a rede');
}

void main() {
  setUp(() {
    HttpOverrides.global = _NoNetwork();
    addTearDown(() => HttpOverrides.global = null);
  });

  testWidgets('colar, revisar e aplicar muda só o rascunho; salvar grava (A5, A7, A10)', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    final song = r.c.currentSong!;
    r.c.saveChart(song, ChordChart.parse('bpm: 72\ncompasso: 4/4\ninicio: 2\n[Velha]\n| G | G |\n'));
    final file = File(p.join(song.folder, kChartName));
    final before = file.readAsStringSync();
    await pumpArrange(tester, r);

    await openPaste(tester, _pasted);
    expect(find.byKey(const Key('paste-section-0')), findsOneWidget);
    expect(find.text('Verso 1'), findsWidgets);
    // Sem pedir BPM: vem da cifra aberta.
    expect(find.byKey(const Key('paste-bpm')), findsNothing);

    // 2 acordes por compasso na Intro.
    await tester.tap(find.byKey(const Key('paste-per-bar-0-2')));
    await tester.pump();

    await tester.tap(find.byKey(const Key('paste-apply')));
    await tester.pumpAndSettle();
    // Já há seções: pede confirmação.
    expect(find.byKey(const Key('paste-confirm')), findsOneWidget);
    await tester.tap(find.byKey(const Key('paste-confirm')));
    await tester.pumpAndSettle();

    expect(messageOf(tester), contains('Confira e salve'));
    expect(find.text('alterações não salvas  '), findsOneWidget);
    expect(file.readAsStringSync(), before, reason: 'só o rascunho muda até salvar');

    await tester.tap(find.byKey(const Key('arrange-save')));
    await tester.pump();
    final saved = ChordChart.parse(file.readAsStringSync());
    expect(saved.bpm, 72);
    expect(saved.startSeconds, 2);
    expect(saved.key, 'G');
    expect(saved.sections.map((s) => s.name), ['Intro', 'Verso 1', 'Refrão']);
    expect(saved.sections[0].bars.length, 2);
    expect(saved.sections[1].lines.first.lyric, 'Linha um de teste');
  });

  testWidgets('sem BPM, Aplicar espera o BPM (A5)', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await pumpArrange(tester, r);
    await openPaste(tester, _pasted);
    FilledButton apply() => tester.widget<FilledButton>(find.byKey(const Key('paste-apply')));
    expect(apply().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('paste-bpm')), '84');
    await tester.pump();
    expect(apply().onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('paste-apply')));
    await tester.pumpAndSettle();
    // Sem seções antes: não pergunta.
    expect(find.byKey(const Key('paste-confirm')), findsNothing);
    await tester.tap(find.byKey(const Key('arrange-save')));
    await tester.pump();
    final saved = ChordChart.parse(File(p.join(r.c.currentSong!.folder, kChartName)).readAsStringSync());
    expect(saved.bpm, 84);
  });

  testWidgets('tocando, o botão fica desligado (A7, A10)', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    await pumpArrange(tester, r);
    await r.c.play();
    r.c.poll();
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-generate')));
    await tester.pump();
    expect(tester.widget<MenuItemButton>(find.byKey(const Key('arrange-paste'))).onPressed, isNull);
    await tester.tap(find.byKey(const Key('arrange-generate')));
    await tester.pump();
  });

  testWidgets('texto sem acordes diz o motivo (R10)', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await pumpArrange(tester, r);
    await openPaste(tester, 'Só letra\nmais letra');
    expect(find.textContaining('Não achei acordes'), findsOneWidget);
    expect(find.byKey(const Key('paste-section-0')), findsNothing);
  });

  testWidgets('link colado: explica que é para copiar a cifra, sem usar a rede (ADR-007)', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await pumpArrange(tester, r);
    await openPaste(tester, 'https://www.cifraclub.com.br/banda/musica/?instrument=keyboard');
    expect(find.textContaining('copie a cifra e cole aqui'), findsOneWidget);
    expect(find.byKey(const Key('paste-section-0')), findsNothing);
  });
}
