// Controles de show do Palco: loop, ir para seção, Continuar, pausa com fade e o mudo
// rápido da banda toda, com o motor falso.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playvs/controller/stage_cues.dart';
import 'package:playvs/ui/home.dart';

import 'helpers.dart';

// 60 BPM, 4/4: um compasso = 4 s. Verso 0–16 s, Refrão 16–32 s, Ponte 32–40 s, Final 40–48 s.
const _chart = 'tom: D\nbpm: 60\ncompasso: 4/4\ninicio: 0\n'
    '[Verso]\n| D | G | A | D |\n'
    '[Refrão]\n| G | D | A | D |\n'
    '[Ponte]\n| Bm | A |\n'
    '[Final]\n| D | D |\n';

Future<Rig> tocando({int seconds = 120}) async {
  final r = makeRig(songs: 2, seconds: seconds);
  await r.c.openDevice();
  final err = r.c.loadChartText(r.c.songAt(0)!, _chart);
  expect(err, isNull);
  await r.c.play();
  return r;
}

// Refrão três vezes: 0–8 s Verso, 8–16 Refrão, 16–24 Verso, 24–32 Refrão, 32–40 Ponte, 40–48 Refrão.
const _repeated = 'tom: D\nbpm: 60\ncompasso: 4/4\ninicio: 0\n'
    '[Verso]\n| D | G |\n[Refrão]\n| G | D |\n[Verso]\n| D | G |\n[Refrão]\n| G | D |\n[Ponte]\n| Bm | A |\n[Refrão]\n| G | D |\n';

Future<Rig> tocandoRepetida() async {
  final r = makeRig(songs: 2, seconds: 120);
  await r.c.openDevice();
  expect(r.c.loadChartText(r.c.songAt(0)!, _repeated), isNull);
  await r.c.play();
  return r;
}

void anda(Rig r, double seconds) {
  r.engine.advance((seconds * 48000).round());
  r.c.poll();
}

const f = 48000;

void main() {
  soloTests();
  test('seções da cifra viram quadros, sem repetir o nome', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    final t = r.c.cues.timeline();
    expect(t.map((s) => s.name), ['Verso', 'Refrão', 'Ponte', 'Final']);
    expect(t[1].startFrame, 16 * f);
    expect(t[1].endFrame, 32 * f);
  });

  test('ir para a seção: a atual toca até o fim e só então o motor pula', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 5.0); // dentro do Verso (0–16 s): a troca vem aos 16 s, não no fim do compasso
    await r.c.cues.jumpTo('Ponte');
    expect(r.engine.jumpCalls, ['set:${16 * f}>${32 * f}']);
    expect(r.c.cues.pendingTarget, 'Ponte');
    anda(r, 10.0); // 15 s: ainda não chegou em 16 s
    expect(r.c.cues.pendingTarget, 'Ponte');
    anda(r, 2.0);
    expect(r.c.cues.pendingTarget, isNull);
    expect(r.c.status.songPositionSample, inInclusiveRange(33 * f, 34 * f));
    expect(r.c.cues.currentName, 'Ponte');
  });

  test('seção repetida: tocar na terceira vez do Refrão pula para ela, não para a primeira', () async {
    final r = await tocandoRepetida();
    addTearDown(r.dispose);
    anda(r, 1.0);
    final t = r.c.cues.timeline();
    final third = t.where((s) => s.name == 'Refrão').toList()[2];
    expect(third.startFrame, 40 * f);
    await r.c.cues.jumpTo('Refrão', startBeat: 40);
    expect(r.engine.jumpCalls.single.endsWith('>${40 * f}'), isTrue, reason: r.engine.jumpCalls.toString());
  });

  test('Solo com seção repetida: o alvo é a repetição tocada', () async {
    final r = await tocandoRepetida();
    addTearDown(r.dispose);
    r.c.cues.soloFadeMs = 0;
    anda(r, 1.0);
    await r.c.cues.soloPress();
    await r.c.cues.jumpTo('Refrão', startBeat: 24);
    await r.c.cues.soloPress();
    expect(r.engine.jumpCalls.single.endsWith('>${24 * f}'), isTrue, reason: r.engine.jumpCalls.toString());
  });

  test('duplo toque em outra música: a atual sai com fade e a escolhida entra', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 5.0);
    final done = r.c.switchTo(1);
    for (var i = 0; i < 40 && r.c.isPlaying; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      anda(r, 0.5);
    }
    await done;
    expect(r.engine.calls.any((c) => c.startsWith('fade_stop')), isTrue);
    expect(r.c.currentIndex, 1);
    expect(r.c.isPlaying, isTrue);
  });

  test('perto demais do fim da seção, usa o compasso seguinte', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 15.9); // faltam 0,1 s para 16 s: pouco para preparar
    await r.c.cues.jumpTo('Ponte');
    expect(r.engine.jumpCalls, ['set:${20 * f}>${32 * f}']);
  });

  test('um toque: loop sem parar, volta contada; outro toque sai e segue', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 20.0);
    r.c.cues.loopPress();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(r.c.cues.mode, CueMode.loop);
    expect(r.engine.jumpCalls, ['set:${32 * f}>${16 * f}:repeat']);
    anda(r, 12.5);
    anda(r, 16.0);
    expect(r.c.cues.laps, 2);
    expect(r.c.cues.mode, CueMode.loop);
    r.c.cues.loopPress(); // sair
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(r.c.cues.mode, CueMode.off);
    expect(r.engine.jumpCalls.last, 'clear');
    anda(r, 30.0);
    expect(r.c.status.songPositionSample, greaterThan(32 * f));
  });

  test('Continuar: no fim da música só o click segue; outro toque volta a banda e vai à próxima', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    final song = r.c.songAt(0)!;
    anda(r, 1.0);
    await r.c.cues.continuePress();
    expect(r.c.cues.mode, CueMode.continuing);
    expect(r.engine.jumpCalls.single, 'set:${48 * f}>${40 * f}:repeat');
    expect(r.c.bandMuted(song), isFalse); // a música ainda toca inteira
    anda(r, 48.0);
    expect(r.c.cues.laps, 1);
    expect(r.c.bandMuted(song), isTrue);
    await r.c.cues.continuePress();
    expect(r.c.cues.mode, CueMode.off);
    expect(r.engine.jumpCalls.last, 'clear');
    expect(r.c.bandMuted(song), isFalse);
  });

  test('Continuar antes de chegar ao fim: outro toque só desfaz', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 1.0);
    await r.c.cues.continuePress();
    await r.c.cues.continuePress();
    expect(r.c.cues.mode, CueMode.off);
    expect(r.engine.jumpCalls.last, 'clear');
    expect(r.c.currentIndex, 0);
  });

  testWidgets('Solo: ao voltar o botão solta na hora e pisca "Indo…" até o pulo', (tester) async {
    final r = makeRig(songs: 2, seconds: 120);
    addTearDown(r.dispose);
    await tester.runAsync(() async {
      await r.c.openDevice();
      r.c.loadChartText(r.c.songAt(0)!, _chart);
      await r.c.play();
    });
    r.c.cues.soloFadeMs = 0;
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PlayvsApp(controller: r.c));
    await tester.pump();
    r.engine.advance(5 * f);
    r.c.poll();
    await tester.pump();
    await tester.runAsync(() async {
      await r.c.cues.soloPress();
      await r.c.cues.jumpTo('Ponte');
      await r.c.cues.soloPress();
    });
    await tester.pump();
    expect(find.text('Indo…'), findsOneWidget);
    expect(find.byKey(const Key('cue-pulse')), findsOneWidget);
    r.engine.advance(4 * f);
    r.c.poll();
    await tester.pump();
    expect(find.text('Solo'), findsOneWidget);
    expect(find.byKey(const Key('cue-pulse')), findsNothing);
  });

  testWidgets('touch: os botões de show têm alvo de 56 px e respondem ao toque', (tester) async {
    final r = makeRig(songs: 2, seconds: 120);
    addTearDown(r.dispose);
    await tester.runAsync(() async {
      await r.c.openDevice();
      r.c.loadChartText(r.c.songAt(0)!, _chart);
      await r.c.play();
    });
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PlayvsApp(controller: r.c));
    await tester.pump();
    r.engine.advance(20 * f);
    r.c.poll();
    await tester.pump();

    for (final k in ['cue-loop', 'cue-goto', 'cue-continue', 'quick-mute-band']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    for (final k in ['cue-loop', 'cue-goto-face', 'cue-continue']) {
      expect(tester.getSize(find.byKey(Key(k))).height, greaterThanOrEqualTo(56), reason: k);
    }

    // Toque no bloco da seção, na linha do tempo, troca no fim da seção.
    final alvo = find.descendant(of: find.byKey(const Key('stage-sections')), matching: find.text('Final'));
    expect(tester.getSize(alvo).height, greaterThanOrEqualTo(14));
    await tester.tap(alvo);
    await tester.pump();
    expect(r.engine.jumpCalls, hasLength(1));
    expect(find.text('no fim da seção'), findsOneWidget);

    await tester.tap(find.byKey(const Key('quick-mute-band')));
    await tester.pump();
    expect(r.c.bandMuted(r.c.songAt(0)!), isTrue);

    // Parar com fade: toque curto não faz nada; segurar faz o fade.
    expect(find.byKey(const Key('cue-fade')), findsNothing);
    await tester.tap(find.byKey(const Key('btn-stop')));
    await tester.pump(const Duration(seconds: 1));
    expect(r.engine.calls.where((c) => c.startsWith('fade_stop')), isEmpty);
    final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('btn-stop'))));
    await tester.pump(const Duration(milliseconds: 1200));
    await g.up();
    await tester.pump();
    expect(r.engine.calls.where((c) => c.startsWith('fade_stop')), hasLength(1));
    expect(r.engine.calls, isNot(contains('stop')));
  });
}

/// Conta os eventos JUMP vistos no motor falso (o controlador já os consumiu).
class StageCuesProbe {
  StageCuesProbe(this.r);
  final Rig r;
  int jumps() => r.engine.jumpsDone;
}

void soloTests() {
  group('Solo Click', () {
    test('um toque cala banda e guia; o click segue; o mix salvo não muda', () async {
      final r = await tocando();
      addTearDown(r.dispose);
      r.c.cues.soloFadeMs = 0;
      anda(r, 5.0);
      await r.c.cues.soloPress();
      expect(r.c.cues.solo, isTrue);
      expect(r.engine.gains['baixo'], lessThanOrEqualTo(-100));
      expect(r.engine.gains['teclas'], lessThanOrEqualTo(-100));
      expect(r.engine.gains['guia'], lessThanOrEqualTo(-100));
      expect(r.engine.gains['click'] ?? 0, 0);
      expect(r.c.bandMuted(r.c.songAt(0)!), isFalse);
    });

    test('com o solo ligado, escolher a seção só arma; o segundo toque pula e a banda volta', () async {
      final r = await tocando();
      addTearDown(r.dispose);
      r.c.cues.soloFadeMs = 0;
      anda(r, 5.0);
      await r.c.cues.soloPress();
      await r.c.cues.jumpTo('Ponte');
      expect(r.engine.jumpCalls, isEmpty);
      expect(r.c.cues.soloTarget, 'Ponte');
      await r.c.cues.soloPress();
      expect(r.engine.jumpCalls, ['set:${8 * f}>${32 * f}']); // próximo compasso (8 s) com folga
      expect(r.c.cues.solo, isTrue); // a banda só volta quando o pulo acontece
      anda(r, 4.0);
      expect(r.c.cues.solo, isFalse);
      expect(r.engine.gains['baixo'], 0);
      expect(r.engine.gains['guia'], 0);
      expect(r.c.cues.currentName, 'Ponte');
    });

    test('sem seção escolhida, o segundo toque só devolve a banda', () async {
      final r = await tocando();
      addTearDown(r.dispose);
      r.c.cues.soloFadeMs = 0;
      anda(r, 5.0);
      await r.c.cues.soloPress();
      await r.c.cues.soloPress();
      expect(r.c.cues.solo, isFalse);
      expect(r.engine.jumpCalls, isEmpty);
      expect(r.engine.gains['baixo'], 0);
    });

    test('o fade é gradual: passos intermediários até o silêncio', () async {
      final r = await tocando();
      addTearDown(r.dispose);
      r.c.cues.soloFadeMs = 200;
      await r.c.cues.soloPress();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final baixo = [for (final g in r.engine.gainCalls) if (g.startsWith('baixo:')) g];
      expect(baixo.length, greaterThan(2));
      expect(r.engine.gains['baixo'], lessThanOrEqualTo(-100));
    });

    test('parar a música desfaz o solo', () async {
      final r = await tocando();
      addTearDown(r.dispose);
      r.c.cues.soloFadeMs = 0;
      await r.c.cues.soloPress();
      await r.c.stop();
      r.c.poll();
      expect(r.c.cues.solo, isFalse);
      expect(r.c.duckDb, 0);
    });
  });
}
