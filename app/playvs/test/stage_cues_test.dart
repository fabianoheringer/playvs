// Controles de show do Palco: loop, pular seção, Final, segurar, seguir, pausa com fade e o mudo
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

void anda(Rig r, double seconds) {
  r.engine.advance((seconds * 48000).round());
  r.c.poll();
}

const f = 48000;

void main() {
  test('seções da cifra viram quadros, sem repetir o nome', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    final t = r.c.cues.timeline();
    expect(t.map((s) => s.name), ['Verso', 'Refrão', 'Ponte', 'Final']);
    expect(t[1].startFrame, 16 * f);
    expect(t[1].endFrame, 32 * f);
    expect(r.c.cues.finalSection()!.name, 'Final');
  });

  test('pular para a seção: marca no fim do compasso e o motor pula na hora certa', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 5.0); // dentro do 2º compasso do Verso: o próximo começa em 8 s
    await r.c.cues.jumpTo('Ponte');
    expect(r.engine.jumpCalls, ['set:${8 * f}>${32 * f}']);
    expect(r.c.cues.pendingTarget, 'Ponte');
    anda(r, 2.0); // ainda não chegou em 8 s
    expect(r.c.cues.pendingTarget, 'Ponte');
    anda(r, 2.0);
    expect(r.c.cues.pendingTarget, isNull);
    expect(r.c.status.songPositionSample, inInclusiveRange(33 * f, 34 * f));
    expect(r.c.cues.currentName, 'Ponte');
  });

  test('perto demais do fim do compasso, usa o compasso seguinte', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 7.9); // faltam 0,1 s para 8 s: pouco para preparar
    await r.c.cues.jumpTo('Ponte');
    expect(r.engine.jumpCalls, ['set:${12 * f}>${32 * f}']);
  });

  test('Final vai para a seção de final', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 1.0);
    await r.c.cues.jumpToFinal();
    expect(r.engine.jumpCalls.single, 'set:${4 * f}>${40 * f}');
  });

  test('um toque: loop de uma vez; segue sozinho depois da volta', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 20.0); // Refrão, 16–32 s
    final cues = StageCuesProbe(r);
    r.c.cues.loopPress();
    expect(r.c.cues.loopPending, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(r.c.cues.mode, CueMode.once);
    expect(r.c.cues.modeSection, 'Refrão');
    expect(r.engine.jumpCalls, ['set:${32 * f}>${16 * f}']);
    anda(r, 12.5); // 32,5 s: pulou para 16 s
    expect(r.c.cues.mode, CueMode.off);
    expect(r.c.status.songPositionSample, lessThan(18 * f));
    anda(r, 16.0); // a segunda volta passa de 32 s e segue: sem novo pulo
    expect(r.c.status.songPositionSample, greaterThan(32 * f));
    expect(cues.jumps(), 1);
  });

  test('dois toques: loop sem parar, volta contada; outro toque sai e segue', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 20.0);
    r.c.cues.loopPress();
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

  test('segurar repete até o líder tocar em Seguir', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 36.0); // Ponte, 32–40 s
    r.c.cues.holdPress();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(r.c.cues.mode, CueMode.hold);
    expect(r.engine.jumpCalls.single, 'set:${40 * f}>${32 * f}:repeat');
    anda(r, 5.0);
    anda(r, 8.0);
    expect(r.c.cues.laps, 2);
    await r.c.cues.release();
    expect(r.c.cues.mode, CueMode.off);
    expect(r.engine.jumpCalls.last, 'clear');
  });

  test('pular para outra seção durante o loop troca o loop pela troca', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 20.0);
    r.c.cues.loopPress();
    r.c.cues.loopPress();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await r.c.cues.jumpTo('Final');
    expect(r.c.cues.mode, CueMode.off);
    expect(r.c.cues.pendingTarget, 'Final');
    expect(r.engine.jumpCalls.last, startsWith('set:'));
  });

  test('pausa com fade manda o fade ao motor e zera loop e troca', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 20.0);
    r.c.cues.holdPress();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await r.c.cues.fadePause();
    expect(r.engine.calls, contains('fade_stop:1500'));
    expect(r.c.isPlaying, isFalse);
    expect(r.c.cues.mode, CueMode.off);
    expect(r.c.cues.fading, isFalse);
  });

  test('parar com loop ligado cancela o pulo guardado no motor', () async {
    final r = await tocando();
    addTearDown(r.dispose);
    anda(r, 20.0);
    r.c.cues.holdPress();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await r.c.stop();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(r.c.cues.mode, CueMode.off);
    expect(r.engine.jumpCalls.last, 'clear');
  });

  test('sem cifra não há seção e os controles ficam parados', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    await r.c.openDevice();
    await r.c.play();
    expect(r.c.cues.names, isEmpty);
    expect(r.c.cues.available, isFalse);
    r.c.cues.holdPress();
    expect(r.engine.jumpCalls, isEmpty);
  });

  test('mudo rápido da banda toda muta os stems do bus da banda e só eles', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    final song = r.c.songAt(0)!;
    r.c.toggleBandMute(song);
    expect(r.c.bandMuted(song), isTrue);
    expect(song.mixOf('baixo').mute, isTrue);
    expect(song.mixOf('teclas').mute, isTrue);
    expect(song.mixOf('click').mute, isFalse);
    expect(song.mixOf('guia').mute, isFalse);
    r.c.toggleBandMute(song);
    expect(r.c.bandMuted(song), isFalse);
    expect(song.mixOf('baixo').mute, isFalse);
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

    for (final k in ['cue-loop', 'cue-hold', 'cue-release', 'cue-final', 'cue-fade', 'quick-mute-band']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    for (final k in ['cue-loop', 'cue-hold', 'cue-final', 'cue-fade']) {
      expect(tester.getSize(find.byKey(Key(k))).height, greaterThanOrEqualTo(56), reason: k);
    }

    // Toque no bloco da seção, na linha do tempo, troca no fim do compasso.
    final ponte = find.descendant(of: find.byKey(const Key('stage-sections')), matching: find.text('Ponte'));
    expect(tester.getSize(ponte).height, greaterThanOrEqualTo(14));
    await tester.tap(ponte);
    await tester.pump();
    expect(r.engine.jumpCalls, hasLength(1));
    expect(find.text('no fim do compasso'), findsOneWidget);

    await tester.tap(find.byKey(const Key('quick-mute-band')));
    await tester.pump();
    expect(r.c.bandMuted(r.c.songAt(0)!), isTrue);

    // Pausa com fade: toque curto não faz nada; segurar faz.
    await tester.tap(find.byKey(const Key('cue-fade')));
    await tester.pump(const Duration(seconds: 1));
    expect(r.engine.calls.where((c) => c.startsWith('fade_stop')), isEmpty);
    final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('cue-fade'))));
    await tester.pump(const Duration(milliseconds: 800));
    await g.up();
    await tester.pump();
    expect(r.engine.calls.where((c) => c.startsWith('fade_stop')), hasLength(1));
  });
}

/// Conta os eventos JUMP vistos no motor falso (o controlador já os consumiu).
class StageCuesProbe {
  StageCuesProbe(this.r);
  final Rig r;
  int jumps() => r.engine.jumpsDone;
}
