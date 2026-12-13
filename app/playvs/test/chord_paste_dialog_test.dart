// Spec 0007: A5 (R8, R9), A7 (R1, R9), A10 (sem internet) e a tela do link (R11, R12).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/chord_link.dart';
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

const _html = '''
<html><body><h1 class="t1">Canção do Link</h1><h2 class="t3"><a>Banda Link</a></h2>
<span id="cifra_tom">tom: <a>D</a></span>
<pre>[Intro] <b>D</b>  <b>A</b>

[Refrão]
<b>G</b>   <b>A</b>
  Refrão do link
</pre></body></html>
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
  late ChordPageFetcher original;
  setUp(() {
    HttpOverrides.global = _NoNetwork();
    addTearDown(() => HttpOverrides.global = null);
    original = chordPageFetcher;
    // A10: colar o texto não usa a rede; qualquer tentativa falha o teste.
    chordPageFetcher = (url, {policy = ChordLinkPolicy.standard}) async {
      fail('colar o texto não deveria usar a rede ($url)');
    };
  });
  tearDown(() => chordPageFetcher = original);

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
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('arrange-paste'))).onPressed, isNull);
  });

  testWidgets('texto sem acordes diz o motivo (R10)', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await pumpArrange(tester, r);
    await openPaste(tester, 'Só letra\nmais letra');
    expect(find.textContaining('Não achei acordes'), findsOneWidget);
    expect(find.byKey(const Key('paste-section-0')), findsNothing);
  });

  testWidgets('link: baixa a página e mostra a prévia; falha sugere colar o texto (R11, R12)', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    final asked = <Uri>[];
    chordPageFetcher = (url, {policy = ChordLinkPolicy.standard}) async {
      asked.add(url);
      if (url.path.contains('sumiu')) throw ChordLinkError('Não consegui abrir o link (o site respondeu 404)');
      return _html;
    };
    r.c.saveChart(r.c.currentSong!, ChordChart(bpm: 90));
    await pumpArrange(tester, r);

    await openPaste(tester, 'https://www.cifraclub.com.br/banda-link/cancao-do-link/');
    expect(asked.single.host, 'www.cifraclub.com.br');
    expect(find.textContaining('Canção do Link'), findsOneWidget);
    expect(find.byKey(const Key('paste-section-1')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('paste-text')), 'https://www.cifraclub.com.br/x/sumiu/');
    await tester.tap(find.byKey(const Key('paste-read')));
    await tester.pumpAndSettle();
    expect(find.textContaining('404'), findsOneWidget);
    expect(find.textContaining('copie e cole o texto'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('paste-text')), 'https://www.cifraclub.com.br:abc/x/');
    await tester.tap(find.byKey(const Key('paste-read')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('paste-error')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('paste-text')), 'https://www.exemplo.com/x/');
    await tester.tap(find.byKey(const Key('paste-read')));
    await tester.pumpAndSettle();
    expect(find.textContaining('ainda não é lido pelo link'), findsOneWidget);
    expect(asked.length, 2, reason: 'host desconhecido nem tenta baixar');
  });
}
