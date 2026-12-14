// Spec 0004: A29 (R28, clicar na Estrutura leva o cursor à seção) e A30 (R32, tocando, a
// Estrutura acompanha a seção e o compasso que se ouve).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'arrange_refine_test.dart' show chart, pumpArrange, settle;
import 'helpers.dart';

bool selected(WidgetTester tester, int i) => tester.widget<ListTile>(find.byKey(Key('arrange-section-$i'))).selected;

/// Toca até [seconds] (a partir de onde está) e deixa a tela ver o novo estado.
Future<void> playTo(WidgetTester tester, Rig r, double seconds) async {
  final now = r.c.positionSeconds();
  r.engine.advance(((seconds - now) * 48000).round());
  r.c.poll();
  await tester.pump();
}

void main() {
  // Cifra de teste: 60 BPM, 4/4, início em 2 s. Intro (4 compassos) de 2 s, Verso (8) de 18 s,
  // Refrão x2 (4) de 50 s.
  testWidgets('clicar numa seção da Estrutura leva o cursor ao começo dela (R28, A29)', (tester) async {
    final r = makeRig(seconds: 90);
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    r.c.saveChart(r.c.currentSong!, chart());
    await pumpArrange(tester, r);

    await tester.tap(find.byKey(const Key('arrange-section-1')));
    await settle(tester, r);
    expect(r.c.positionSeconds(), closeTo(18, 0.001));
    expect(selected(tester, 1), isTrue);
    expect(find.byKey(const Key('arrange-bar-selected-0-0')), findsOneWidget);

    // Tocando: vai para o Refrão e continua tocando.
    await tester.tap(find.byKey(const Key('arrange-play')));
    await settle(tester, r);
    expect(r.c.isPlaying, isTrue);
    await tester.ensureVisible(find.byKey(const Key('arrange-section-2')));
    await tester.tap(find.byKey(const Key('arrange-section-2')));
    await settle(tester, r);
    expect(r.c.positionSeconds(), closeTo(50, 0.5));
    expect(r.c.isPlaying, isTrue);
    expect(selected(tester, 2), isTrue);
  });

  testWidgets('tocando, a Estrutura acompanha a seção e o compasso ouvidos (R32, A30)', (tester) async {
    final r = makeRig(seconds: 90);
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    r.c.saveChart(r.c.currentSong!, chart());
    await pumpArrange(tester, r);

    await tester.tap(find.byKey(const Key('arrange-play')));
    await settle(tester, r);
    expect(r.c.isPlaying, isTrue);

    await playTo(tester, r, 7);
    expect(selected(tester, 0), isTrue);
    expect(find.byKey(const Key('arrange-bar-selected-0-1')), findsOneWidget);

    await playTo(tester, r, 18.5);
    expect(selected(tester, 1), isTrue);
    expect(find.byKey(const Key('arrange-bar-selected-0-0')), findsOneWidget);

    await playTo(tester, r, 23);
    expect(find.byKey(const Key('arrange-bar-selected-0-1')), findsOneWidget);
    expect(find.byKey(const Key('arrange-bar-selected-0-0')), findsNothing);

    // 2ª linha do Verso: compasso 5 da seção.
    await playTo(tester, r, 35);
    expect(find.byKey(const Key('arrange-bar-selected-1-0')), findsOneWidget);

    // Digitando a letra, a seção que se edita não muda.
    await tester.enterText(find.byKey(const Key('arrange-lyric-0')), 'digitando');
    await tester.pump();
    await playTo(tester, r, 51);
    expect(selected(tester, 1), isTrue, reason: 'não troca a seção com o campo em foco');

    // Saiu do campo: volta a acompanhar.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await playTo(tester, r, 52);
    expect(selected(tester, 2), isTrue);
    expect(find.byKey(const Key('arrange-bar-selected-0-0')), findsOneWidget);
  });

  // Defeito: o campo de letra ficava em foco ao dar play e a Estrutura/letras nunca trocavam de seção.
  testWidgets('campo de letra em foco sem digitar não impede de acompanhar a música', (tester) async {
    final r = makeRig(seconds: 90);
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    r.c.saveChart(r.c.currentSong!, chart());
    await pumpArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-lyric-0')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-play')));
    await settle(tester, r);
    await playTo(tester, r, 19);
    expect(selected(tester, 1), isTrue);
    await playTo(tester, r, 51);
    expect(selected(tester, 2), isTrue);
  });
}
