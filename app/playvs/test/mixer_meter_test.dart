// Spec 0004, R34/A33: medidor de nível por stem e por saída no Mixer; R35/A34: knob de ganho de
// entrada. Com o motor falso.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playvs/engine/engine.dart';
import 'package:playvs/engine/fake_engine.dart';
import 'package:playvs/model/app_data.dart';
import 'package:playvs/model/mix.dart';
import 'package:playvs/ui/home.dart';
import 'package:playvs/ui/mixer_screen.dart';
import 'package:playvs/ui/widgets/level_meter.dart';

import 'helpers.dart';

double lin(double db) => math.pow(10, db / 20).toDouble();

void main() {
  test('escala do medidor: -60 a +6 dBFS', () {
    expect(meterFraction(-80), 0);
    expect(meterFraction(6), 1);
    expect(meterFraction(0), closeTo(60 / 66, 1e-9));
    expect(peakText(Level.silent), '-∞');
    expect(peakText(Level(lin(-12.3), 0)), '-12.3');
    expect(peakText(Level(lin(1.5), 0)), '+1.5');
  });

  testWidgets('A33: o Mixer mostra o pico de cada stem e da saída, e avisa o corte', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PlayvsApp(controller: r.c));
    await tester.pump();
    await tester.tap(find.byKey(const Key('btn-play')));
    for (var i = 0; i < 3; i++) {
      await tester.pump();
      r.c.poll();
    }
    expect(r.c.isPlaying, isTrue);
    await tester.tap(find.byKey(const Key('tab-Mixer')));
    await tester.pump();
    expect(find.byType(MixerScreen), findsOneWidget);

    // Ordem do manifesto: click, guia, baixo, teclas.
    r.engine.levels = EngineLevels(0, [
      Level(lin(-20), lin(-26)),
      Level(lin(-9), lin(-15)),
      Level(lin(-3.5), lin(-10)),
      Level.silent,
    ], [
      Level(lin(-8), lin(-14)),
      Level(lin(2), lin(-6)),
    ]);
    await tester.pump(kMeterPeriod * 2);
    expect(find.byKey(const Key('meter-baixo')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('peak-click'))).data, '-20.0');
    expect(tester.widget<Text>(find.byKey(const Key('peak-baixo'))).data, '-3.5');
    expect(tester.widget<Text>(find.byKey(const Key('peak-teclas'))).data, '-∞');
    final meter = tester.widget<LevelMeter>(find.byKey(const Key('meter-guia')));
    expect(meter.level.peakDb, closeTo(-9, 0.01));
    // A banda passou de 0 dBFS: CORTE fica até tocar no medidor, mesmo depois do nível cair.
    expect(find.descendant(of: find.byKey(const Key('meter-bus-band')), matching: find.text('+2.0')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('meter-bus-band')), matching: find.text('CORTE')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('meter-bus-click')), matching: find.text('CORTE')), findsNothing);
    r.engine.levels = EngineLevels(0, [for (var i = 0; i < 4; i++) Level.silent], [Level.silent, Level.silent]);
    await tester.pump(kMeterPeriod * 2);
    expect(find.descendant(of: find.byKey(const Key('meter-bus-band')), matching: find.text('CORTE')), findsOneWidget);
    await tester.tap(find.byKey(const Key('meter-bus-band')));
    await tester.pump(kMeterPeriod);
    expect(find.descendant(of: find.byKey(const Key('meter-bus-band')), matching: find.text('CORTE')), findsNothing);

    // Medidores de outra música (a Montagem tocando outra coisa) não aparecem nesta.
    r.engine.levels = EngineLevels(2, [for (var i = 0; i < 4; i++) Level(0.5, 0.3)], [Level.silent, Level.silent]);
    await tester.pump(kMeterPeriod * 2);
    expect(tester.widget<Text>(find.byKey(const Key('peak-baixo'))).data, '-∞');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('motor falso sem medidores impostos: o fader muda o pico mostrado', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    for (final k in r.engine.songs.keys.toList()) {
      final old = r.engine.songs[k]!;
      r.engine.songs[k] = FakeSong(old.frames, title: old.title, stems: [
        for (final st in standardStems()) {'id': st.id, 'role': st.role, 'bus': st.bus},
      ]);
    }
    await tester.runAsync(() => r.c.openDevice());
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PlayvsApp(controller: r.c));
    await tester.pump();
    await tester.tap(find.byKey(const Key('btn-play')));
    for (var i = 0; i < 3; i++) {
      await tester.pump();
      r.c.poll();
    }
    await tester.tap(find.byKey(const Key('tab-Mixer')));
    await tester.pump(kMeterPeriod * 2);
    expect(tester.widget<Text>(find.byKey(const Key('peak-baixo'))).data, '-12.0');
    r.c.setGain(r.c.currentSong!, 'baixo', -6);
    await tester.pump(kMeterPeriod * 2);
    expect(tester.widget<Text>(find.byKey(const Key('peak-baixo'))).data, '-18.0');
    await tester.pumpWidget(const SizedBox());
  });

  test('A34: ganho de entrada soma ao fader, fica entre -12 e +24 dB e é salvo com a mix', () {
    final r = makeRig();
    addTearDown(r.dispose);
    final song = r.c.data.songs['s1']!;
    r.c.setGain(song, 'baixo', -3);
    r.c.setTrim(song, 'baixo', 9.3);
    expect(song.mixOf('baixo').trimDb, 9.5);
    expect(effectiveGains(song)['baixo'], 6.5);
    r.c.setTrim(song, 'baixo', 40);
    expect(song.mixOf('baixo').trimDb, kTrimMaxDb);
    r.c.setTrim(song, 'baixo', -40);
    expect(song.mixOf('baixo').trimDb, kTrimMinDb);
    final back = MixSetting.fromJson(song.mixOf('baixo').toJson());
    expect(back.trimDb, kTrimMinDb);
    expect(MixSetting.fromJson(const {'gainDb': -2}).trimDb, 0, reason: 'mix antiga sem trimDb');
    r.c.setMixLocked(true);
    r.c.setTrim(song, 'baixo', 3);
    expect(song.mixOf('baixo').trimDb, kTrimMinDb);
  });

  testWidgets('A34: arrastar o knob sobe o ganho tocando, e dois toques voltam a 0 dB', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PlayvsApp(controller: r.c));
    await tester.pump();
    await tester.tap(find.byKey(const Key('btn-play')));
    for (var i = 0; i < 3; i++) {
      await tester.pump();
      r.c.poll();
    }
    await tester.tap(find.byKey(const Key('tab-Mixer')));
    await tester.pump();
    final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('trim-baixo'))));
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(0, -10));
      await tester.pump();
    }
    await g.up();
    await tester.pump();
    final song = r.c.currentSong!;
    expect(song.mixOf('baixo').trimDb, inInclusiveRange(10, 15));
    expect(tester.widget<Text>(find.byKey(const Key('trim-text-baixo'))).data, startsWith('ganho +'));
    expect(r.engine.gainCalls.last, startsWith('baixo:'));
    expect(r.engine.gains['baixo'], closeTo(song.mixOf('baixo').trimDb, 1e-9));
    await tester.tap(find.byKey(const Key('trim-baixo')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const Key('trim-baixo')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(song.mixOf('baixo').trimDb, 0);
    expect(r.engine.gains['baixo'], 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('A35: com muitos stems o Mixer tem barra de rolagem e a roda do mouse anda para os lados', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    final song = r.c.data.songs['s1']!;
    song.stems.addAll([
      for (var i = 1; i <= 14; i++) StemInfo(id: 'eg$i', file: 'eg$i.wav', role: 'eg$i', bus: 1),
    ]);
    await tester.runAsync(() => r.c.openDevice());
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PlayvsApp(controller: r.c));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tab-Mixer')));
    await tester.pump();
    expect(find.byKey(const Key('mixer-scrollbar')), findsOneWidget);
    final list = find.byKey(const Key('mixer-strips'));
    ScrollPosition pos() => tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable))).position;
    expect(pos().maxScrollExtent, greaterThan(0));
    expect(pos().pixels, 0);

    // Roda do mouse num espaço da faixa (fora do knob): rola para os lados.
    final at = tester.getCenter(find.byKey(const Key('peak-baixo')));
    await tester.sendEventToBinding(PointerScrollEvent(position: at, scrollDelta: const Offset(0, 300)));
    await tester.pump();
    expect(pos().pixels, 300);

    // Roda no knob: muda o ganho e não rola.
    final knob = find.byKey(const Key('trim-eg5'));
    await tester.ensureVisible(knob);
    await tester.pump();
    final before = pos().pixels;
    await tester.sendEventToBinding(PointerScrollEvent(position: tester.getCenter(knob), scrollDelta: const Offset(0, -100)));
    await tester.pump();
    expect(pos().pixels, before);
    expect(song.mixOf('eg5').trimDb, 0.5);

    // A barra chega ao último stem.
    pos().jumpTo(pos().maxScrollExtent);
    await tester.pump();
    expect(find.byKey(const Key('fader-eg14')).hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
