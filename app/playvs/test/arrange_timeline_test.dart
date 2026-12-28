// Spec 0004, A20 (R23): linha do tempo da Montagem com a forma de onda, a grade de compassos, o
// zoom, o clique para ir ao ponto e o compasso atual destacado ao andar ±1 compasso.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/controller/show_controller.dart';
import 'package:playvs/model/app_data.dart';
import 'package:playvs/model/audio_analysis.dart';
import 'package:playvs/model/store.dart';
import 'package:playvs/model/waveform.dart';
import 'package:playvs/ui/widgets/arrange_timeline.dart';

import 'arrange_test.dart' show chart, pumpArrange, settle;
import 'audio_analysis_test.dart' show writeWav;
import 'helpers.dart';

/// Frame pedido no último `set_playlist` da lista de chamadas do motor falso.
int lastSeekFrame(List<String> calls) {
  final c = calls.lastWhere((c) => c.startsWith('set_playlist:'));
  final at = c.lastIndexOf('@');
  return at < 0 ? 0 : int.parse(c.substring(at + 1));
}

TimelinePainter painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(find.byKey(const Key('arrange-timeline-paint'))).painter! as TimelinePainter;

void main() {
  group('forma de onda (R23)', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('playvs-onda-'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('banda somada a cada 10 ms, sem click e guia, normalizada', () {
      const rate = 48000;
      final baixo = Float64List(rate * 4);
      for (var i = rate; i < (1.5 * rate).round(); i++) {
        baixo[i] = i.isEven ? 0.8 : -0.8; // estouro de 1 a 1,5 s
      }
      final teclas = Float64List(rate * 3)..fillRange(0, rate * 3, 0.2); // mais curto, float estéreo
      final clique = Float64List(rate * 4);
      for (var i = 3 * rate; i < 3 * rate + 4800; i++) {
        clique[i] = 1.0; // não pode aparecer na onda
      }
      writeWav(p.join(dir.path, 'baixo.wav'), baixo);
      writeWav(p.join(dir.path, 'teclas.wav'), teclas, float: true, channels: 2);
      writeWav(p.join(dir.path, 'click.wav'), clique);
      writeWav(p.join(dir.path, 'guia.wav'), clique);
      final song = Song(id: 's', title: 'x', folder: dir.path, manifestPath: 'm', stems: standardStems());
      final files = waveformFilesOf(song);
      expect(files.map(p.basename), ['baixo.wav', 'teclas.wav']);

      final w = computeWaveform(files);
      expect(w.binsPerSecond, 100);
      expect(w.levels.length, 400);
      expect(w.seconds, 4);
      // 1 a 1,5 s: o baixo domina e é o pico (1,0).
      expect(w.levels[120], closeTo(1.0, 1e-6));
      // 2 s: só as teclas, 0,2 contra sqrt(0,8² + 0,2²).
      expect(w.levels[200], closeTo(0.2 / 0.824621, 0.002));
      // 3,05 s: teclas já acabaram; o click não entra.
      expect(w.levels[305], closeTo(0, 1e-6));
      expect(w.peakBetween(0.9, 1.2), closeTo(1.0, 1e-6));
      expect(w.peakBetween(10, 11), 0);
    });

    test('cache em disco: lê de volta igual e refaz quando um stem muda', () async {
      final a = p.join(dir.path, 'a.wav');
      writeWav(a, Float64List(48000)..fillRange(0, 24000, 0.5));
      final cache = p.join(dir.path, kWaveformName);
      final w1 = loadOrComputeWaveform([a], cache);
      expect(File(cache).existsSync(), isTrue);
      final back = decodeWaveform(File(cache).readAsBytesSync(), waveformSignature([a]))!;
      expect(back.levels, w1.levels);
      expect(decodeWaveform(File(cache).readAsBytesSync(), 'outra'), isNull);
      // Stem novo (tamanho diferente): a assinatura muda e a onda é refeita.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      writeWav(a, Float64List(96000)..fillRange(48000, 96000, 0.5));
      final w2 = loadOrComputeWaveform([a], cache);
      expect(w2.levels.length, 200);
      expect(w2.levels[10], 0);
      expect(w2.levels[150], closeTo(1, 1e-6));
    });
  });

  test('a onda nunca é lida com a música tocando e é lida uma vez só', () async {
    final r = makeRig();
    addTearDown(r.dispose);
    final asked = <List<String>>[];
    final c = ShowController(
      engine: r.engine,
      store: AppStore(p.join(r.dir.path, 'dados2')),
      data: r.c.data,
      autoPoll: false,
      waveformLoader: (req) async {
        asked.add(req.files);
        return Waveform(100, Float32List(6000));
      },
    );
    addTearDown(c.dispose);
    await c.openDevice();
    await c.play();
    c.poll();
    final song = c.currentSong!;
    c.ensureWaveform(song);
    await Future<void>.delayed(Duration.zero);
    expect(asked, isEmpty);
    await c.stop();
    c.poll();
    c.ensureWaveform(song);
    c.ensureWaveform(song);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(asked.length, 1);
    expect(asked.single.map(p.basename), ['baixo.wav', 'teclas.wav']);
    expect(c.waveformOf(song)!.seconds, 60);
    c.ensureWaveform(song);
    await Future<void>.delayed(Duration.zero);
    expect(asked.length, 1);
  });

  testWidgets('Montagem: linha do tempo com zoom, clique vai ao ponto e ±1 compasso destaca o compasso',
      (tester) async {
    final r = makeRig(seconds: 60);
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    final song = r.c.currentSong!;
    r.c.saveChart(song, chart()); // 60 BPM, 4/4, início 2 s: compasso n começa em 2 + 4n s
    await pumpArrange(tester, r);

    // Sem -5 s e +5 s; com ±1 compasso.
    expect(find.text('-5 s'), findsNothing);
    expect(find.text('+5 s'), findsNothing);
    expect(find.byKey(const Key('arrange-bar-forward')), findsOneWidget);

    // Grade e seções da cifra na linha; janela inicial de 30 s.
    var pt = painter(tester);
    expect(pt.grid!.bpm, 60);
    expect(pt.view.seconds, 30);
    expect(pt.view.left, 0);
    expect(tester.widget<Text>(find.byKey(const Key('arrange-zoom-label'))).data, '30 s');
    expect(pt.currentBar, -1, reason: 'em 0 s, antes do 1º compasso');

    // +1 compasso: vai ao 1º compasso (2 s) e ele fica destacado; de novo, ao 2º (6 s).
    await tester.tap(find.byKey(const Key('arrange-bar-forward')));
    await settle(tester, r);
    expect(lastSeekFrame(r.engine.calls), 2 * 48000);
    expect(painter(tester).currentBar, 0);
    expect(tester.widget<Text>(find.byKey(const Key('arrange-where'))).data, 'compasso 1 · Intro');
    await tester.tap(find.byKey(const Key('arrange-bar-forward')));
    await settle(tester, r);
    expect(lastSeekFrame(r.engine.calls), 6 * 48000);
    expect(painter(tester).currentBar, 1);
    // -1 compasso no começo do compasso volta um inteiro.
    await tester.tap(find.byKey(const Key('arrange-bar-back')));
    await settle(tester, r);
    expect(lastSeekFrame(r.engine.calls), 2 * 48000);
    expect(painter(tester).currentBar, 0);

    // Clique no meio da linha: vai para 15 s (janela de 0 a 30 s).
    final rect = tester.getRect(find.byKey(const Key('arrange-timeline')));
    await tester.tapAt(Offset(rect.left + rect.width / 2, rect.top + 60));
    await settle(tester, r);
    expect(lastSeekFrame(r.engine.calls) / 48000, closeTo(15, 30 / rect.width));
    expect(painter(tester).currentBar, 3); // 14 a 18 s

    // Clicar perto da borda direita não anda a vista e o cursor fica onde se clicou (sem piscar).
    final leftBefore = painter(tester).view.left;
    await tester.tapAt(Offset(rect.left + rect.width * 0.95, rect.top + 15)); // no alto: os botões de zoom ficam no canto de baixo
    await tester.pump();
    expect(painter(tester).view.left, leftBefore);
    expect(painter(tester).position, closeTo(painter(tester).view.tOf(rect.width * 0.95), 0.01));
    await settle(tester, r);
    expect(painter(tester).view.left, leftBefore, reason: 'nem depois que o motor responde');

    // Apertar e segurar: o cursor vai para o mouse na hora e fica lá enquanto o botão está apertado,
    // mesmo com o motor recarregando; o compasso destacado é o do mouse, não o primeiro.
    final hold = await tester.startGesture(Offset(rect.left + rect.width * 0.5, rect.top + 15));
    await tester.pump(const Duration(milliseconds: 150)); // o apertar é reconhecido após ~100 ms
    final heldAt = painter(tester).view.tOf(rect.width * 0.5);
    expect(painter(tester).position, closeTo(heldAt, 0.01));
    expect(painter(tester).currentBar, (heldAt - 2) ~/ 4);
    await tester.pump(const Duration(seconds: 2));
    r.c.poll();
    await tester.pump();
    expect(painter(tester).position, closeTo(heldAt, 0.01), reason: 'segue o mouse enquanto aperta');
    await hold.up();
    await settle(tester, r);

    // Segurar e arrastar leva a barra de posição (ajuste fino).
    final g = await tester.startGesture(Offset(rect.left + rect.width / 2, rect.top + 60));
    await g.moveTo(Offset(rect.left + rect.width * 0.75, rect.top + 60));
    await g.up();
    await settle(tester, r);
    expect(lastSeekFrame(r.engine.calls) / 48000, closeTo(22.5, 0.5));

    // Zoom: aproximar mantém o cursor na tela; "ver tudo" mostra a música toda.
    await tester.tap(find.byKey(const Key('arrange-zoom-in')));
    await tester.pump();
    pt = painter(tester);
    expect(pt.view.seconds, 20);
    expect(pt.position, greaterThanOrEqualTo(pt.view.left));
    expect(pt.position, lessThanOrEqualTo(pt.view.left + pt.view.seconds));
    await tester.tap(find.byKey(const Key('arrange-zoom-in')));
    await tester.pump();
    expect(painter(tester).view.seconds, closeTo(13.33, 0.01));
    await tester.tap(find.byKey(const Key('arrange-zoom-fit')));
    await tester.pump();
    expect(painter(tester).view.seconds, 60);
    expect(tester.widget<Text>(find.byKey(const Key('arrange-zoom-label'))).data, '1.0 min');
    await tester.tap(find.byKey(const Key('arrange-zoom-out')));
    await tester.pump();
    expect(painter(tester).view.seconds, 60, reason: 'não afasta além da música');
  });

  testWidgets('Montagem sem cifra: a grade vem do detectado e ±1 compasso funciona', (tester) async {
    final r = makeRig(seconds: 60);
    addTearDown(r.dispose);
    await tester.runAsync(() => r.c.openDevice());
    r.c.currentSong!.analysis =
        SongAnalysis(bpm: 120, beatsPerBar: 4, startSeconds: 0.5, bpmSource: 'click', keySource: '');
    await pumpArrange(tester, r);
    expect(painter(tester).grid!.bpm, 120);
    await tester.tap(find.byKey(const Key('arrange-bar-forward')));
    await settle(tester, r);
    expect(lastSeekFrame(r.engine.calls), 24000); // 0,5 s
    await tester.tap(find.byKey(const Key('arrange-bar-forward')));
    await settle(tester, r);
    expect(lastSeekFrame(r.engine.calls), (2.5 * 48000).round()); // compasso de 2 s
    expect(tester.widget<Text>(find.byKey(const Key('arrange-where'))).data, 'compasso 2');
    expect(find.text('Esta música não tem cifra.'), findsOneWidget);
  });

  test('vista: segundos para pixels e de volta', () {
    const v = TimelineView(10, 20, 1000);
    expect(v.pixelsPerSecond, 50);
    expect(v.xOf(12), 100);
    expect(v.tOf(500), 20);
  });
}
