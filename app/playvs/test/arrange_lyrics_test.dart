// Spec 0009: A8 (R1, R10, painel de letras na Montagem) e A9 (a letra aplicada chega ao Palco).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'arrange_follow_test.dart' show playTo, selected;
import 'arrange_refine_test.dart' show chart, pumpArrange, savedOf, settle;
import 'package:playvs/model/song_info.dart';

import 'helpers.dart';

void main() {
  testWidgets('Letras abre o painel, aplica no rascunho e a Estrutura acompanha digitando (A8)', (tester) async {
    final r = makeRig(seconds: 90);
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    r.c.saveChart(r.c.currentSong!, chart());
    await pumpArrange(tester, r);

    await tester.tap(find.byKey(const Key('arrange-lyrics')));
    await tester.pump();
    expect(find.byKey(const Key('lyrics-field')), findsOneWidget);
    final field = tester.widget<TextField>(find.byKey(const Key('lyrics-field')));
    expect(field.controller!.text, contains('[Verso]\nletra da linha 1\nletra da linha 2'));

    // Nada muda: Aplicar desligado.
    expect(tester.widget<FilledButton>(find.byKey(const Key('lyrics-apply'))).onPressed, isNull);

    await tester.enterText(find.byKey(const Key('lyrics-field')), '[Verso]\num\ndois\ntrês\nquatro\n[Refrão]\nla la\n');
    await tester.pump();
    expect(find.textContaining('4 linhas de letra em 8 compassos, 2 por linha'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lyrics-apply')));
    await tester.pump();
    final verso = r.c.arrangeDrafts[r.c.currentSong!.id]!.sections[1];
    expect([for (final l in verso.lines) l.lyric], ['um', 'dois', 'três', 'quatro']);
    expect(savedOf(r).sections[1].lines.first.lyric, 'letra da linha 1', reason: 'só vai ao disco ao salvar');

    // Tocando, com o campo de letras em foco, a Estrutura acompanha a música (R10).
    await tester.tap(find.byKey(const Key('arrange-play')));
    await settle(tester, r);
    await tester.tap(find.byKey(const Key('lyrics-field')));
    await tester.pump();
    await playTo(tester, r, 19);
    expect(selected(tester, 1), isTrue);
    await playTo(tester, r, 51);
    expect(selected(tester, 2), isTrue);

    // Compassos volta à grade.
    await tester.tap(find.byKey(const Key('lyrics-close')));
    await tester.pump();
    expect(find.byKey(const Key('lyrics-field')), findsNothing);
  });

  testWidgets('trocar de seção mostra a letra de cada uma, não a da anterior', (tester) async {
    final r = makeRig(seconds: 90);
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    r.c.saveChart(r.c.currentSong!, chart());
    await pumpArrange(tester, r);
    String lyric() => tester.widget<EditableText>(find.descendant(of: find.byKey(const Key('arrange-lyric-0')), matching: find.byType(EditableText))).controller.text;
    await tester.tap(find.byKey(const Key('arrange-section-1')));
    await tester.pump();
    expect(lyric(), 'letra da linha 1');
    await tester.tap(find.byKey(const Key('arrange-section-0')));
    await tester.pump();
    expect(lyric(), '');
    await tester.tap(find.byKey(const Key('arrange-section-1')));
    await tester.pump();
    expect(lyric(), 'letra da linha 1');
  });

  testWidgets('sem cifra, Letras e Seções já ficam ligados (BPM vem dos dados da música)', (tester) async {
    final r = makeRig(seconds: 90);
    addTearDown(r.dispose);
    await pumpArrange(tester, r);
    final b = find.byKey(const Key('arrange-lyrics'));
    expect(b, findsOneWidget);
    expect(tester.widget<OutlinedButton>(b).onPressed, isNotNull);
  });

  testWidgets('sem cifra, a grade nova usa o BPM e o compasso dos dados da música (6/8)', (tester) async {
    final r = makeRig(seconds: 90);
    addTearDown(r.dispose);
    final song = r.c.currentSong!;
    writeSongInfo(song.folder, SongInfo(id: 'x', title: 'T', bpm: 78, timeSignature: '6/8'));
    await pumpArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-lyrics')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('lyrics-close')));
    await tester.pump();
    expect(find.textContaining('6/8'), findsWidgets);
    expect(find.textContaining('6/4'), findsNothing);
  });

  testWidgets('cifra mudada por fora: campo sem edição acompanha; editado avisa e recarrega', (tester) async {
    final r = makeRig(seconds: 90);
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    r.c.saveChart(r.c.currentSong!, chart());
    await pumpArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-lyrics')));
    await tester.pump();
    String text() => tester.widget<TextField>(find.byKey(const Key('lyrics-field'))).controller!.text;
    expect(text().indexOf('[Verso]'), lessThan(text().indexOf('[Refrão]')));

    // Sobe o Refrão na Estrutura: o campo, sem edição, acompanha a nova ordem.
    await tester.ensureVisible(find.byKey(const Key('arrange-up-2')));
    await tester.tap(find.byKey(const Key('arrange-up-2')));
    await tester.pump();
    expect(text().indexOf('[Refrão]'), lessThan(text().indexOf('[Verso]')));
    expect(find.byKey(const Key('lyrics-stale')), findsNothing);

    // Editado, a cifra muda de novo: aviso e "Recarregar".
    await tester.enterText(find.byKey(const Key('lyrics-field')), '${text()}\n[Intro]\nfala\n');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('arrange-up-1')));
    await tester.tap(find.byKey(const Key('arrange-up-1')));
    await tester.pump();
    expect(find.byKey(const Key('lyrics-stale')), findsOneWidget);
    await tester.tap(find.byKey(const Key('lyrics-reload')));
    await tester.pump();
    expect(find.byKey(const Key('lyrics-stale')), findsNothing);
    expect(text(), isNot(contains('fala')));
  });
}
