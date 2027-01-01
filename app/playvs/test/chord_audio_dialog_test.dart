// Spec 0008, A9 e A13: o botão da Montagem, a revisão no diálogo (análise falsa) e os pesos
// (download por um servidor local, SHA-256 conferido).
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/chord_audio.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/chord_model.dart';
import 'package:playvs/ui/chord_audio_dialog.dart';
import 'package:playvs/ui/home.dart';

import 'helpers.dart';

/// Quadros do BTC montados à mão: um acorde por compasso (120 BPM, 4/4, início em 1 s), com a
/// confiança dada; classe BTC = fundamental × 14 + qualidade (1 = maior, 0 = menor).
ChordFrames fakeFrames(List<(int cls, double conf)> bars, {double? seconds}) {
  final secs = seconds ?? 1 + bars.length * 2 + 0.2;
  final frames = (secs * 108 / 10).ceil();
  final probs = Float32List(frames * kBtcClasses);
  for (var g = 0; g < frames; g++) {
    final t = g * 10 / 108;
    final bar = ((t - 1) / 2).floor();
    if (bar < 0 || bar >= bars.length) {
      probs[g * kBtcClasses + 169] = 1;
      continue;
    }
    final (cls, conf) = bars[bar];
    probs[g * kBtcClasses + cls] = conf;
    // O resto vai para três outras fundamentais, para a confiança ser a dada.
    for (var k = 1; k <= 3; k++) {
      probs[g * kBtcClasses + (cls + 28 * k) % 168] = (1 - conf) / 3;
    }
  }
  return ChordFrames(probs: probs, frames: frames, bassMidi: Int16List(0), bassHopSeconds: 0.0427, durationSeconds: secs);
}

const g = 7 * 14 + 1, d = 2 * 14 + 1, em = 4 * 14 + 0, c = 0 * 14 + 1;

Future<void> settle(WidgetTester tester, Rig r) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump();
    r.c.poll();
  }
  await tester.pump();
}

Future<void> openArrange(WidgetTester tester, Rig r, {String? chart}) async {
  await tester.runAsync(() => r.c.openDevice());
  tester.view.physicalSize = const Size(1600, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final song = r.c.currentSong!;
  r.c.saveChart(song, ChordChart.parse(chart ?? 'bpm: 120\ncompasso: 4/4\ninicio: 1\n[Intro]\n| - | - | - | - |\n[Verso]\n| G | D | Em | C |\n'));
  await tester.pumpWidget(PlayvsApp(controller: r.c));
  await tester.pump();
  await tester.tap(find.byKey(const Key('tab-Montagem')));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => ChordAudioDeps.instance = ChordAudioDeps());

  testWidgets('A9: analisar, ver os incertos, ouvir um compasso e aplicar só no rascunho', (tester) async {
    final r = makeRig(seconds: 41);
    addTearDown(r.dispose);
    final gate = Completer<void>();
    ChordStems? got;
    ChordAudioDeps.instance = ChordAudioDeps(
      weightsPath: () => 'pesos.bin',
      weightsReady: (_) => true,
      analyze: (stems, w, onProgress, cancel) async {
        got = stems;
        onProgress('Reconhecendo os acordes', 0.5);
        await gate.future;
        return fakeFrames([(em, 0.9), (c, 0.9), (g, 0.9), (d, 0.45), (g, 0.9), (d, 0.9), (em, 0.9), (c, 0.9)]);
      },
    );
    await openArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-generate'))); // menu "Gerar cifras" (spec 0004, R30)
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-chords-audio')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Reconhecendo os acordes'), findsOneWidget);
    expect(got!.harmony.map(p.basename), unorderedEquals(['teclas.wav', 'baixo.wav']));
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('chords-summary'))).data, '8 compassos, 1 incertos.');
    // O Intro estava vazio: recebe os acordes; o Verso já tinha acordes e fica (R10).
    expect(find.text('D ?'), findsOneWidget);
    // Clicar num compasso toca aquele trecho e a proposta continua lá (R1).
    await tester.tap(find.byKey(const Key('chords-bar-0-1')));
    await settle(tester, r);
    expect(r.c.isPlaying, isTrue);
    expect(find.byKey(const Key('chords-summary')), findsOneWidget);
    await r.c.stop();
    await settle(tester, r);
    await tester.tap(find.byKey(const Key('chords-apply')));
    await tester.pumpAndSettle();
    expect(find.textContaining('alterações não salvas'), findsOneWidget);
    final saved = File(r.c.currentSong!.chartPath!).readAsStringSync();
    expect(saved, contains('| - | - | - | - |'), reason: 'só vai para o disco ao salvar');
    await tester.tap(find.byKey(const Key('arrange-save')));
    await tester.pumpAndSettle();
    final after = ChordChart.parse(File(r.c.currentSong!.chartPath!).readAsStringSync());
    expect(after.sections[0].bars.map((b) => b.slots.single.chord), ['Em', 'C', 'G', 'D']);
    expect(after.sections[1].bars.map((b) => b.slots.single.chord), ['G', 'D', 'Em', 'C']);
  });

  testWidgets('A9: "Cancelar" não muda nada; tocar durante a análise cancela', (tester) async {
    final r = makeRig(seconds: 41);
    addTearDown(r.dispose);
    final cancelled = Completer<void>();
    ChordAudioDeps.instance = ChordAudioDeps(
      weightsPath: () => 'pesos.bin',
      weightsReady: (_) => true,
      analyze: (stems, w, onProgress, cancel) async {
        await cancel.future;
        cancelled.complete();
        throw ChordAnalysisCancelled();
      },
    );
    await openArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-generate'))); // menu "Gerar cifras" (spec 0004, R30)
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-chords-audio')));
    await tester.pump();
    await tester.pump();
    await r.c.play();
    await settle(tester, r);
    expect(r.c.isPlaying, isTrue);
    expect(cancelled.isCompleted, isTrue);
    expect(find.byKey(const Key('chords-error')), findsOneWidget);
    await tester.tap(find.byKey(const Key('chords-cancel')));
    await settle(tester, r);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('chords-cancel')), findsNothing);
    expect(find.textContaining('alterações não salvas'), findsNothing);
    // Tocando, o botão fica desligado.
    await tester.tap(find.byKey(const Key('arrange-generate')));
    await tester.pump();
    final b = tester.widget<MenuItemButton>(find.byKey(const Key('arrange-chords-audio')));
    expect(b.onPressed, isNull);
    await tester.tap(find.byKey(const Key('arrange-generate')));
    await tester.pump();
    await r.c.stop();
    await settle(tester, r);
  });

  testWidgets('A13: sem pesos, o diálogo oferece o download e depois analisa', (tester) async {
    final r = makeRig(seconds: 41);
    addTearDown(r.dispose);
    var ready = false;
    var downloads = 0;
    ChordAudioDeps.instance = ChordAudioDeps(
      weightsPath: () => 'pesos.bin',
      weightsReady: (_) => ready,
      download: (dest, onProgress) async {
        downloads++;
        onProgress(6, 12);
        ready = true;
      },
      analyze: (stems, w, onProgress, cancel) async => fakeFrames([(g, 0.9), (d, 0.9), (em, 0.9), (c, 0.9)]),
    );
    await openArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-generate'))); // menu "Gerar cifras" (spec 0004, R30)
    await tester.pump();
    await tester.tap(find.byKey(const Key('arrange-chords-audio')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chords-download')), findsOneWidget);
    await tester.tap(find.byKey(const Key('chords-download')));
    await tester.pumpAndSettle();
    expect(downloads, 1);
    expect(find.byKey(const Key('chords-summary')), findsOneWidget);
  });

  testWidgets('botão da seção: detecta só a seção aberta e troca os acordes que já tinha', (tester) async {
    final r = makeRig(seconds: 41);
    addTearDown(r.dispose);
    ChordAudioDeps.instance = ChordAudioDeps(
      weightsPath: () => 'pesos.bin',
      weightsReady: (_) => true,
      analyze: (stems, w, onProgress, cancel) async =>
          fakeFrames([(em, 0.9), (c, 0.9), (g, 0.9), (d, 0.9), (c, 0.9), (g, 0.9), (d, 0.9), (em, 0.9)]),
    );
    await openArrange(tester, r);
    await tester.tap(find.byKey(const Key('arrange-section-1'))); // Verso, que já tinha acordes
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('arrange-detect-section')));
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('chords-summary'))).data, '4 compassos, 0 incertos.');
    expect(find.byKey(const Key('chords-replace')), findsNothing);
    await tester.tap(find.byKey(const Key('chords-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('arrange-save')));
    await tester.pumpAndSettle();
    final after = ChordChart.parse(File(r.c.currentSong!.chartPath!).readAsStringSync());
    expect(after.sections[0].bars.map((b) => b.slots.single.chord), [null, null, null, null], reason: 'o Intro fica como estava');
    expect(after.sections[1].bars.map((b) => b.slots.single.chord), ['C', 'G', 'D', 'Em']);
  });
}
