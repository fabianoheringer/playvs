// Spec 0017: loop de click e pad (síntese, emenda, upload) e a aba Pad e Click com o motor falso.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart' show MaterialApp, Scaffold, Key, FilledButton, OutlinedButton, SizedBox, Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/ui/pad_click_screen.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/controller/pad_click_player.dart';
import 'package:playvs/controller/show_controller.dart' show AlertLevel;
import 'package:playvs/engine/fake_engine.dart';
import 'package:playvs/model/importer.dart';
import 'package:playvs/model/pad_click.dart';

import 'helpers.dart';

PadClickConfig cfg({double bpm = 120, int beats = 4, int bars = 2, String? pad, bool minor = false}) =>
    PadClickConfig(keyIndex: 2, minor: minor, bpm: bpm, beatsPerBar: beats, bars: bars, padFiles: [pad]);

void main() {
  test('loop com compassos inteiros: 120 BPM, 4 tempos, 2 compassos = 4 s', () {
    expect(cfg().loopFrames, 4 * kRate);
    expect(cfg(bpm: 90, beats: 3, bars: 8).loopFrames, (8 * 3 * 60 / 90 * kRate).round());
  });

  test('o pad emenda sem estalo: a volta do loop continua o sinal', () {
    final a = renderPadClick(cfg());
    final n = a.loopFrames;
    // a amostra n (começo da volta seguinte) é a amostra 0, e a diferença entre vizinhas é pequena
    expect(a.pad[n], a.pad[0]);
    var maxStep = 0.0;
    for (var i = 1; i < n; i++) {
      maxStep = math.max(maxStep, (a.pad[i] - a.pad[i - 1]).abs());
    }
    final seam = (a.pad[n] - a.pad[n - 1]).abs();
    expect(seam, lessThanOrEqualTo(maxStep * 1.5 + 1e-6));
    expect(a.pad.reduce(math.max), lessThanOrEqualTo(0.9441)); // pico no máximo -0,5 dBFS: sem estourar
  });

  test('o click cai nos tempos e a volta repete o padrão', () {
    final a = renderPadClick(cfg(bpm: 120, bars: 2));
    final beat = kRate ~/ 2;
    for (var k = 0; k < 8; k++) {
      expect(a.click[k * beat + 20].abs(), greaterThan(0.01), reason: 'tempo $k');
    }
    expect(a.click[beat ~/ 2].abs(), lessThan(1e-9)); // entre dois tempos, silêncio
    // depois do fim do loop o padrão recomeça (tempo forte em loopFrames)
    expect(a.click[a.loopFrames + 20], a.click[20]);
    // o 1º tempo é mais forte que os outros
    double peak(int from) => [for (var i = 0; i < 400; i++) a.click[from + i].abs()].reduce(math.max);
    expect(peak(0), greaterThan(peak(beat)));
  });

  test('BPM e tom inválidos são recusados', () {
    expect(() => renderPadClick(cfg(bpm: 10)), throwsA(isA<PadClickError>()));
    expect(() => renderPadClick(cfg(bpm: 400)), throwsA(isA<PadClickError>()));
  });

  test('o pad maior e o menor diferem (terça)', () {
    final maj = synthPad(2, false, 48000), mnr = synthPad(2, true, 48000);
    var diff = 0.0;
    for (var i = 0; i < maj.length; i++) {
      diff += (maj[i] - mnr[i]).abs();
    }
    expect(diff, greaterThan(1));
  });

  group('pads enviados', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('playvs-pad-'));
    tearDown(() => dir.deleteSync(recursive: true));

    String wav(String name, int frames, {int rate = kRate}) {
      final x = Float32List(frames);
      for (var i = 0; i < frames; i++) {
        x[i] = 0.3 * math.sin(2 * math.pi * 220 * i / rate);
      }
      final bytes = wavFloat32(x);
      ByteData.sublistView(bytes).setUint32(24, rate, Endian.little);
      final f = File(p.join(dir.path, name))..writeAsBytesSync(bytes);
      return f.path;
    }

    test('WAV curto vira loop do tamanho certo e a lista mostra o pad', () {
      final src = wav('suave.wav', kRate * 2);
      final pad = importUserPad(dir.path, src);
      expect(listUserPads(dir.path).map((x) => x.name), ['suave']);
      final a = renderPadClick(cfg(pad: pad.path)); // 4 s de loop, pad de 2 s repetido
      expect(a.pad.length, a.loopFrames + kRate);
      expect(a.pad[a.loopFrames], a.pad[0]);
      deleteUserPad(pad);
      expect(listUserPads(dir.path), isEmpty);
    });

    test('44,1 kHz é levado a 48 kHz', () {
      final x = readWavMono48k(wav('a.wav', 44100, rate: 44100));
      expect(x.length, 48000);
    });

    test('mais de 60 s é cortado em 60 s', () {
      final pad = importUserPad(dir.path, wav('longo.wav', kRate * 61));
      expect(readWavMono48k(pad.path).length, 60 * kRate);
    });

    test('pasta com um pad por tom vira conjunto; o arquivo sai pelo tom', () {
      final src = Directory(p.join(dir.path, 'Solara'))..createSync();
      for (final k in ['C#', 'Bb', 'D#']) {
        File(wav('- $k-Solara Pads.wav', kRate)).renameSync(p.join(src.path, '- $k-Solara Pads.wav'));
      }
      File(p.join(src.path, 'capa.wav')).writeAsStringSync('x');
      final data = p.join(dir.path, 'dados');
      final r = importPadFolder(data, src.path);
      expect(r.set, 'Solara Pads');
      expect(r.keys..sort(), ['Bb', 'C#', 'Eb']);
      expect(r.problems.length, 1); // capa.wav sem tom no nome
      expect(listPadSets(data)['Solara Pads'], {'C#', 'Bb', 'Eb'}); // D# vira Eb
      expect(padFileForSet(data, 'Solara Pads', kKeys.indexOf('Eb')), isNotNull);
      expect(padFileForSet(data, 'Solara Pads', kKeys.indexOf('G')), isNull);
    });

    test('nome do arquivo: tom e conjunto', () {
      expect(parsePadFileName('- A-Solara Pads'), ('A', 'Solara Pads'));
      expect(parsePadFileName('G#-Meu Pad'), ('Ab', 'Meu Pad'));
      expect(parsePadFileName('suave'), isNull);
    });

    test('recusa não-WAV e vazio sem gravar nada', () {
      final txt = File(p.join(dir.path, 'x.wav'))..writeAsStringSync('nada');
      expect(() => importUserPad(dir.path, txt.path), throwsA(isA<PadClickError>()));
      expect(() => importUserPad(dir.path, p.join(dir.path, 'a.mp3')), throwsA(isA<PadClickError>()));
      expect(() => importUserPad(dir.path, wav('curto.wav', 100)), throwsA(isA<PadClickError>()));
      expect(listUserPads(dir.path), isEmpty);
    });

    test('mesmo nome não sobrescreve', () {
      final src = wav('p.wav', kRate);
      importUserPad(dir.path, src);
      importUserPad(dir.path, src);
      expect(listUserPads(dir.path).map((x) => x.name), ['p', 'p (2)']);
    });
  });

  test('papel pad fica no bus do click, fora da banda', () {
    expect(busForRole('pad'), 0);
    expect(roleForFile('pad.wav'), 'pad');
  });

  test('tocar: gera a pasta, importa, toca e programa o pulo do loop', () async {
    final r = makeRig(songs: 1, seconds: 30);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final player = PadClickPlayer(r.c);
    final folder = player.folderFor(1);
    final c0 = cfg(bars: 2);
    final loop = c0.loopFrames;
    final e = r.engine;
    e.folders[folder] = [
      for (final n in ['click.wav', 'pad.wav'])
        {'file': n, 'ok': true, 'sampleRate': kRate, 'frames': loop + kRate, 'channels': 1},
    ];
    e.songs[p.join(folder, kManifestName)] = FakeSong(loop + kRate, title: 'Pad e Click');
    await player.start(c0);
    expect(player.error, isNull);
    expect(File(p.join(folder, 'click.wav')).existsSync(), isTrue);
    expect(File(p.join(folder, 'pad.wav')).existsSync(), isTrue);
    expect(player.playing, isTrue);
    expect(e.jumpCalls, ['set:$loop>0:repeat']);
    final song = r.c.currentSong!;
    expect(song.stems.map((s) => s.role).toSet(), {'click', 'pad'});
    expect(song.stems.every((s) => s.isClickBus), isTrue);
    await player.stop();
    expect(player.playing, isFalse);
    expect(e.jumpCalls.last, 'clear');
    // tocar aqui não deixa música na setlist: a temporária sai ao parar
    expect(r.c.entries.length, 1);
    expect(r.c.entries.every((x) => r.c.data.songs[x.songId]!.title != 'Pad e Click'), isTrue);
    expect(r.c.allDb, 0);
  });

  test('tocar sem a interface aberta avisa e não gera nada', () async {
    final r = makeRig(songs: 1, seconds: 30);
    addTearDown(r.dispose);
    final player = PadClickPlayer(r.c);
    await player.start(cfg());
    expect(player.error, contains('Saídas'));
    expect(Directory(player.folder).existsSync(), isFalse);
  });

  test('duas camadas de pad viram dois canais; o click é o mesmo', () {
    final a = renderPadClick(PadClickConfig(keyIndex: 2, minor: false, bpm: 120, beatsPerBar: 4, bars: 2, padFiles: [null, null]));
    expect(a.pads.length, 2);
    expect(a.pads[0].length, a.click.length);
    final none = renderPadClick(PadClickConfig(keyIndex: 2, minor: false, bpm: 120, beatsPerBar: 4, bars: 2, padFiles: const []));
    expect(none.pads, isEmpty);
    expect(none.click.reduce(math.max), greaterThan(0.01));
  });

  test('pad de uma música: do tamanho dela, com entrada e saída suaves', () {
    final x = renderPadForTrack(2, false, null, 30 * kRate);
    expect(x.length, 30 * kRate);
    expect(x[0].abs(), lessThan(1e-6));
    expect(x[x.length - 1].abs(), lessThan(1e-4));
    expect(x.sublist(5 * kRate, 25 * kRate).map((v) => v.abs()).reduce(math.max), greaterThan(0.05));
  });

  test('tom da música vira índice e modo', () {
    expect(parseSongKey('D'), (2, false));
    expect(parseSongKey('Bm'), (11, true));
    expect(parseSongKey('F#m'), (6, true));
    expect(parseSongKey('Db'), (1, false));
    expect(parseSongKey(null), isNull);
    expect(parseSongKey('talvez'), isNull);
    expect(roleForFile('pad-D.wav'), 'pad');
    expect(roleForFile('Pad.wav'), 'pad');
    expect(roleForFile('padrao.wav'), 'padrao');
  });

  test('track criada toca por 10 minutos: o loop se repete, não para no fim do trecho', () {
    final cfg = PadClickConfig(keyIndex: 2, minor: false, bpm: 120, beatsPerBar: 4, bars: 2, padFiles: [null], trackSeconds: 600);
    final a = renderPadClick(cfg);
    expect(a.click.length, greaterThanOrEqualTo(600 * kRate));
    expect(a.pads.single.length, a.click.length);
    // repete exatamente o loop: duas voltas depois a amostra é igual
    expect(a.pads.single[1000 + 3 * cfg.loopFrames], a.pads.single[1000]);
  });

  test('criar track Click + Pad: pasta própria, click e duas camadas, na setlist', () async {
    final r = makeRig(songs: 1, seconds: 30);
    addTearDown(r.dispose);
    final player = PadClickPlayer(r.c);
    final cfg = PadClickConfig(keyIndex: 2, minor: false, bpm: 120, beatsPerBar: 4, bars: 2, padFiles: [null, null]);
    final dir = p.join(r.c.store.dir, 'pad-e-click', 'Minha track');
    r.engine.folders[dir] = [
      for (final n in ['click.wav', 'pad.wav', 'pad-2.wav'])
        {'file': n, 'ok': true, 'sampleRate': kRate, 'frames': cfg.loopFrames + kRate, 'channels': 1},
    ];
    r.engine.songs[p.join(dir, kManifestName)] = FakeSong(cfg.loopFrames + kRate, title: 'Minha track');
    final song = await player.createTrack(cfg, title: 'Minha track');
    expect(player.error, isNull);
    expect(song, isNotNull);
    expect(song!.stems.map((s) => s.role).toList(), ['click', 'pad', 'pad']);
    expect(r.c.entries.length, 2);
  });

  test('pad enviado curto (3 s) adicionado à música cobre a música inteira, em loop', () {
    final x = Float32List(3 * kRate);
    for (var i = 0; i < x.length; i++) {
      x[i] = 0.3 * math.sin(2 * math.pi * 110 * i / kRate);
    }
    final dir = Directory.systemTemp.createTempSync('pad-curto');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File(p.join(dir.path, 'curto.wav'))..writeAsBytesSync(wavFloat32(x));
    final frames = 90 * kRate;
    final out = renderPadForTrack(2, false, f.path, frames);
    expect(out.length, frames);
    // no meio e perto do fim da música ainda há som
    double peak(int a, int b) => [for (var i = a; i < b; i++) out[i].abs()].reduce(math.max);
    expect(peak(45 * kRate, 46 * kRate), greaterThan(0.01));
    expect(peak(80 * kRate, 82 * kRate), greaterThan(0.01));
  });

  test('adicionar pad numa música: canais novos no tom dela, do tamanho dela, sem mexer nos outros', () async {
    final r = makeRig(songs: 1, seconds: 30);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final song = r.c.songAt(0)!;
    final antes = song.stems.length;
    final player = PadClickPlayer(r.c);
    final names = await player.addToSong(song, [null, null], 2, false);
    expect(player.error, isNull);
    expect(names, ['pad-D', 'pad-D-2']);
    expect(song.stems.length, antes + 2);
    expect(song.stems.where((s) => s.role == 'pad').every((s) => s.isClickBus), isTrue);
    final f = File(p.join(song.folder, 'playvs-48k', 'pad-D.wav'));
    expect(f.existsSync(), isTrue);
    // WAV float32 mono: 44 bytes de cabeçalho + 4 bytes por amostra, do tamanho da música
    expect(f.lengthSync(), 44 + 4 * song.frames);
    final manifest = File(song.manifestPath).readAsStringSync();
    expect(manifest, contains('playvs-48k/pad-D.wav'));
    expect(manifest, contains('"role": "pad"'));
    // de novo no mesmo tom: não sobrescreve
    final again = await player.addToSong(song, [null], 2, false);
    expect(again.single, isNot('pad-D'));
    // tocando, recusa
    await r.c.play();
    final blocked = await player.addToSong(song, [null], 2, false);
    expect(blocked, isEmpty);
    expect(player.error, contains('Pare'));
  });

  test('tocar de novo (Aplicar) usa pasta nova e tira a anterior da setlist: arquivo em uso não atrapalha', () async {
    final r = makeRig(songs: 1, seconds: 30);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final player = PadClickPlayer(r.c);
    final c0 = cfg(bars: 2);
    for (final g in [1, 2]) {
      final dir = player.folderFor(g);
      r.engine.folders[dir] = [
        for (final n in ['click.wav', 'pad.wav'])
          {'file': n, 'ok': true, 'sampleRate': kRate, 'frames': c0.loopFrames + kRate, 'channels': 1},
      ];
      r.engine.songs[p.join(dir, kManifestName)] = FakeSong(c0.loopFrames + kRate, title: 'Pad e Click');
    }
    await player.start(c0);
    expect(player.error, isNull);
    final first = player.folder;
    // O Windows não deixa apagar nem trocar o que o motor segura: simula com um arquivo "travado".
    await player.start(cfg(bars: 2, minor: true));
    expect(player.error, isNull);
    expect(player.folder, isNot(first));
    expect(File(p.join(player.folder, 'click.wav')).existsSync(), isTrue);
    // uma só música de pad e click na setlist (a anterior saiu)
    final padSongs = [for (var i = 0; i < r.c.entries.length; i++) if (r.c.songAt(i)!.title == 'Pad e Click') i];
    expect(padSongs.length, 1);
    expect(r.c.entries.length, 2);
    expect(player.playing, isTrue);
    // trocar o tom com o loop tocando: fade out do antigo (não corta) e o novo entra por fade in
    expect(r.engine.calls.where((x) => x.startsWith('fade_stop')).length, 1);
    expect(r.c.allDb, lessThan(0));
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(r.c.allDb, 0);
  });

  test('depois de parar o pad, a música escolhida volta ao motor e a mix dela é aceita', () async {
    final r = makeRig(songs: 2, seconds: 30);
    addTearDown(r.dispose);
    await r.c.openDevice();
    await r.c.selectSong(1);
    final player = PadClickPlayer(r.c);
    final c0 = cfg(bars: 2);
    final dir = player.folderFor(1);
    r.engine.folders[dir] = [
      for (final n in ['click.wav', 'pad.wav'])
        {'file': n, 'ok': true, 'sampleRate': kRate, 'frames': c0.loopFrames + kRate, 'channels': 1},
    ];
    r.engine.songs[p.join(dir, kManifestName)] = FakeSong(c0.loopFrames + kRate, title: 'Pad e Click');
    await player.start(c0);
    expect(player.playing, isTrue);
    await player.stop();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(r.c.entries.length, 2);
    expect(r.c.selected, 1);
    expect(r.c.loaded, isTrue);
    expect(r.c.currentSong!.id, r.c.songAt(1)!.id);
    r.c.setAllDuck(-3);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(r.c.alert?.level == AlertLevel.warning && (r.c.alert?.text ?? '').contains('Ganho'), isFalse);
  });

  test('pad sozinho com uma música na lista: nenhum ganho vai para canal que o motor não tem', () async {
    final r = makeRig(songs: 1, seconds: 30);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final player = PadClickPlayer(r.c);
    final c0 = cfg(bars: 2);
    final dir = player.folderFor(1);
    r.engine.folders[dir] = [
      for (final n in ['click.wav', 'pad.wav'])
        {'file': n, 'ok': true, 'sampleRate': kRate, 'frames': c0.loopFrames + kRate, 'channels': 1},
    ];
    r.engine.songs[p.join(dir, kManifestName)] = FakeSong(c0.loopFrames + kRate, title: 'Pad e Click', stems: [
      {'id': 'click', 'role': 'click', 'bus': 0},
      {'id': 'pad', 'role': 'pad', 'bus': 0},
    ]);
    await player.start(c0);
    await Future<void>.delayed(const Duration(milliseconds: 1300));
    expect(player.error, isNull);
    expect(player.playing, isTrue);
    expect(r.c.alert?.text ?? '', isNot(contains('Ganho')));
    expect(r.engine.gainCalls.where((g) => g.startsWith('PIANO')), isEmpty);
  });

  testWidgets('sair da aba com o pad tocando e voltar: Tocar continua travado e Parar ativo', (tester) async {
    await tester.runAsync(() async {
      final r = makeRig(songs: 1, seconds: 30);
      addTearDown(r.dispose);
      await r.c.openDevice();
      final c0 = cfg(bars: 2);
      final folder = r.c.padClick.folderFor(1);
      r.engine.folders[folder] = [
        for (final n in ['click.wav', 'pad.wav'])
          {'file': n, 'ok': true, 'sampleRate': kRate, 'frames': c0.loopFrames + kRate, 'channels': 1},
      ];
      r.engine.songs[p.join(folder, kManifestName)] = FakeSong(c0.loopFrames + kRate, title: 'Pad e Click');
      await r.c.padClick.start(c0);
      expect(r.c.padClick.songId, isNotNull);
      tester.view.physicalSize = const Size(1366, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (var round = 0; round < 2; round++) {
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: PadClickScreen(c: r.c))));
        expect(tester.widget<FilledButton>(find.byKey(const Key('pc-play'))).onPressed, isNull);
        expect(tester.widget<OutlinedButton>(find.byKey(const Key('pc-stop'))).onPressed, isNotNull);
        await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox()))); // outra aba
      }
      await r.c.padClick.stop();
      expect(r.c.padClick.songId, isNull);
    });
  });

  test('tocar, parar e tocar de novo logo em seguida: o segundo Tocar funciona de primeira', () async {
    final r = makeRig(songs: 1, seconds: 30);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final c0 = cfg(bars: 2);
    final player = r.c.padClick;
    for (var g = 1; g <= 3; g++) {
      final folder = player.folderFor(g);
      r.engine.folders[folder] = [
        for (final n in ['click.wav', 'pad.wav'])
          {'file': n, 'ok': true, 'sampleRate': kRate, 'frames': c0.loopFrames + kRate, 'channels': 1},
      ];
      r.engine.songs[p.join(folder, kManifestName)] = FakeSong(c0.loopFrames + kRate, title: 'Pad e Click');
    }
    await player.start(c0);
    expect(player.playing, isTrue, reason: 'primeiro toque');
    await player.stop(); // sem esperar nada depois: a música escolhida ainda recarrega
    await player.start(c0);
    expect(player.error, isNull);
    expect(player.playing, isTrue, reason: 'segundo toque, logo depois de parar');
    await player.stop();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await player.start(c0);
    expect(player.playing, isTrue, reason: 'terceiro toque');
    expect(r.c.entries.where((e) => r.c.data.songs[e.songId]!.title == 'Pad e Click').length, 1);
  });

  test('trocar de tom tocando, várias vezes seguidas: sai com fade, entra o novo e só um loop fica na setlist', () async {
    final r = makeRig(songs: 1, seconds: 30);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final c0 = cfg(bars: 2);
    final player = r.c.padClick;
    for (var g = 1; g <= 4; g++) {
      final folder = player.folderFor(g);
      r.engine.folders[folder] = [
        for (final n in ['click.wav', 'pad.wav'])
          {'file': n, 'ok': true, 'sampleRate': kRate, 'frames': c0.loopFrames + kRate, 'channels': 1},
      ];
      r.engine.songs[p.join(folder, kManifestName)] = FakeSong(c0.loopFrames + kRate, title: 'Pad e Click');
    }
    await player.start(c0);
    for (var i = 0; i < 3; i++) {
      await player.start(cfg(bars: 2, minor: i.isOdd));
      expect(player.error, isNull);
      expect(player.playing, isTrue, reason: 'troca ${i + 1}');
    }
    expect(r.c.entries.where((e) => r.c.data.songs[e.songId]!.title == 'Pad e Click').length, 1);
    await player.stop();
    expect(r.c.entries.where((e) => r.c.data.songs[e.songId]!.title == 'Pad e Click').length, 0);
  });

  test('MP3: o silêncio do codificador no começo e no fim é aparado; sinal de verdade fica', () {
    final x = Float64List(48000);
    for (var i = 1200; i < 46000; i++) {
      x[i] = 0.3 * math.sin(i * 0.05);
    }
    final t = trimEncoderGap(x);
    expect(t.length, lessThan(x.length));
    expect(t.length, greaterThan(44000));
    expect(t.first.abs(), lessThan(0.5));
    // um pad que já começa com som não perde nada
    final y = Float64List.fromList(List.generate(1000, (i) => 0.2));
    expect(trimEncoderGap(y).length, 1000);
    // silêncio longo demais não é apagado inteiro (só até o limite)
    expect(trimEncoderGap(Float64List(48000)).length, greaterThan(30000));
  });

  test('enviar pad em MP3 e FLAC (arquivo e pasta): passa pelo conversor, vira WAV mono 48 kHz em dados/pads', () async {
    final tmp = Directory.systemTemp.createTempSync('playvs-padfmt-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final data = p.join(tmp.path, 'data');
    final engine = FakeEngine()..folders['x'] = [];
    Uint8List wav(double lead) {
      final x = Float32List(96000);
      for (var i = (lead * 48000).round(); i < x.length; i++) {
        x[i] = 0.2 * math.sin(i * 0.03);
      }
      return wavFloat32(x);
    }

    final mp3 = File(p.join(tmp.path, 'src', 'Meu Pad.mp3'))..createSync(recursive: true);
    mp3.writeAsBytesSync(wav(0.03)); // o falso "converte" copiando; o conteúdo já é WAV
    final flac = File(p.join(tmp.path, 'src', 'Outro.flac'))..writeAsBytesSync(wav(0));
    final a = await importUserPadAny(engine, data, mp3.path);
    final b = await importUserPadAny(engine, data, flac.path);
    expect([a.name, b.name], ['Meu Pad', 'Outro']);
    expect(engine.convertJobs.map((j) => p.extension(j.$1)), ['.mp3', '.flac']);
    final lenMp3 = readWavMono48k(a.path).length;
    expect(lenMp3, lessThan(96000)); // aparou o silêncio inicial
    expect(readWavMono48k(b.path).length, 96000); // FLAC é sem perdas: nada aparado
    // pasta com um arquivo por tom, em formatos misturados
    final dir = Directory(p.join(tmp.path, 'conjunto'))..createSync();
    File(p.join(dir.path, '- C-Solara Pads.mp3')).writeAsBytesSync(wav(0.03));
    File(p.join(dir.path, '- D-Solara Pads.flac')).writeAsBytesSync(wav(0));
    File(p.join(dir.path, '- E-Solara Pads.wav')).writeAsBytesSync(wav(0));
    File(p.join(dir.path, 'leia.txt')).writeAsStringSync('x');
    final r = await importPadFolderAny(engine, data, dir.path);
    expect(r.set, 'Solara Pads');
    expect(r.keys.toSet(), {'C', 'D', 'E'});
    expect(r.problems, isEmpty);
    expect(File(p.join(data, 'pad-import-tmp')).existsSync(), isFalse);
    // formato que não é de áudio é recusado com mensagem clara
    final txt = File(p.join(tmp.path, 'x.ogg'))..writeAsStringSync('x');
    await expectLater(importUserPadAny(engine, data, txt.path), throwsA(isA<PadClickError>()));
  });
}
