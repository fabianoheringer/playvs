// Spec 0004: transporte e trechos (A3, R17), mix (A7) e app.json (A8), com o motor falso.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/engine/engine.dart';
import 'package:playvs/model/app_data.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/mix.dart';
import 'package:playvs/model/song_info.dart';
import 'package:playvs/model/store.dart';

import 'helpers.dart';

void main() {
  pastaSumida();
  test('abrir carrega a música escolhida; parar e tocar seguem a lista', () async {
    final r = makeRig();
    addTearDown(r.dispose);
    expect((await r.c.openDevice()).ok, isTrue);
    expect(r.engine.calls, contains('set_playlist:${r.manifest(1)}'));
    expect(r.engine.calls, contains('profile:app-click0-banda1:0:1'));
    await r.c.play();
    expect(r.c.isPlaying, isTrue);
    r.engine.advance(48000 * 10);
    r.c.poll();
    expect(r.c.positionSeconds(), closeTo(10, 0.6));
    await r.c.stop();
    expect(r.c.isPlaying, isFalse);
    // Parado, "anterior" depois de 3 s volta ao começo da mesma música.
    r.engine.calls.clear();
    await r.c.previous();
    expect(r.engine.calls, ['set_playlist:${r.manifest(1)}']);
  });

  test('trecho segue até a primeira transição "parar" e no fim escolhe a seguinte', () async {
    final r = makeRig(songs: 3, seconds: 10, transitions: {0: Transition.follow});
    addTearDown(r.dispose);
    await r.c.openDevice();
    expect(r.engine.calls, contains('set_playlist:${r.manifest(1)}|${r.manifest(2)}'));
    await r.c.play();
    r.engine.advance(48000 * 11);
    r.c.poll();
    expect(r.c.currentIndex, 1);
    expect(r.c.isPlaying, isTrue);
    r.engine.advance(48000 * 10);
    r.c.poll();
    await pumpEventQueue();
    expect(r.c.isPlaying, isFalse);
    expect(r.c.selected, 2);
    expect(r.engine.calls.last, 'set_playlist:${r.manifest(3)}');
    expect(r.c.currentIndex, 2);
  });

  test('próxima tocando: dentro do trecho usa next_song; no fim do trecho para, carrega e toca', () async {
    final r = makeRig(songs: 3, transitions: {0: Transition.follow});
    addTearDown(r.dispose);
    await r.c.openDevice();
    await r.c.play();
    await r.c.next();
    expect(r.engine.calls.last, 'next_song');
    r.c.poll();
    expect(r.c.currentIndex, 1);
    r.engine.calls.clear();
    await r.c.next();
    expect(r.engine.calls, ['stop', 'set_playlist:${r.manifest(3)}', 'play']);
    expect(r.c.currentIndex, 2);
    expect(r.c.isPlaying, isTrue);
    // Tocando, "anterior" não faz nada.
    r.engine.calls.clear();
    await r.c.previous();
    expect(r.engine.calls, isEmpty);
  });

  test('música com erro fica marcada e o motor não toca', () async {
    final r = makeRig(songs: 2);
    addTearDown(r.dispose);
    r.engine.badPaths.add(r.manifest(2));
    await r.c.openDevice();
    expect(await r.c.selectSong(1), isFalse);
    expect(r.c.songAt(1)!.error, contains('arquivo ausente'));
    expect(r.c.alert!.text, contains('Música 2'));
  });

  test('A7: mudo, solo só na banda e fader viram os ganhos certos; o manifesto leva a mix', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final song = r.c.currentSong!;
    r.c.setGain(song, 'baixo', -6);
    r.c.toggleSolo(song, 'teclas');
    r.c.toggleMute(song, 'guia');
    final g = effectiveGains(song);
    expect(g['click'], 0);
    expect(g['guia'], kSilenceDb);
    expect(g['baixo'], kSilenceDb); // solo nas teclas
    expect(g['teclas'], 0);
    expect(r.engine.gains['baixo'], kSilenceDb);
    expect(r.engine.gains['guia'], kSilenceDb);

    // Ao recarregar, o manifesto leva a mix no gainDb.
    await r.c.selectSong(0);
    final m = jsonDecode(File(r.manifest(1)).readAsStringSync()) as Map<String, dynamic>;
    final gains = {for (final s in m['stems'] as List) s['id']: s['gainDb']};
    expect(gains, {'click': 0, 'guia': kSilenceDb, 'baixo': kSilenceDb, 'teclas': 0});
    expect(m['format'], 0);
    expect(m['sampleRate'], 48000);

    // Mix travada: nada muda e nenhum comando sai.
    r.c.setMixLocked(true);
    r.engine.calls.clear();
    r.engine.gainCalls.clear();
    r.c.setGain(song, 'teclas', -20);
    r.c.toggleRoleMute(song, 'click');
    expect(song.mixOf('teclas').gainDb, 0);
    expect(r.engine.calls, isEmpty);
    expect(r.engine.gainCalls, isEmpty);
  });

  test('mudo rápido do click cala todos os stems de click', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final song = r.c.currentSong!;
    r.c.toggleRoleMute(song, 'click');
    expect(r.c.roleMuted(song, 'click'), isTrue);
    expect(r.engine.gains['click'], kSilenceDb);
    r.c.toggleRoleMute(song, 'click');
    expect(r.engine.gains['click'], 0);
  });

  test('A8: app.json guarda setlists, tom, mix e saída; corrompido, lê o .bak', () {
    final dir = Directory.systemTemp.createTempSync('playvs-store-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = AppStore(dir.path);
    final r = makeRig(songs: 2);
    addTearDown(r.dispose);
    final data = r.c.data;
    data.setlists.first.entries[1].transpose = 2;
    data.setlists.first.entries[0].transition = Transition.follow;
    data.songs['s1']!.mixOf('baixo').gainDb = -4.5;
    data.output.bufferFrames = 128;
    data.output.deviceName = 'UMC ASIO Driver';
    data.mixLocked = true;
    store.save(data);
    store.save(data); // a segunda gravação cria o .bak

    final back = store.load();
    expect(store.warning, isNull);
    expect(back.setlists.single.name, 'Culto de domingo');
    expect(back.setlists.single.entries[1].transpose, 2);
    expect(back.setlists.single.entries[0].transition, Transition.follow);
    expect(back.songs['s1']!.mixOf('baixo').gainDb, -4.5);
    expect(back.songs['s1']!.stems.map((s) => s.id), ['click', 'guia', 'baixo', 'teclas']);
    expect(back.output.bufferFrames, 128);
    expect(back.output.deviceName, 'UMC ASIO Driver');
    expect(back.mixLocked, isTrue);
    expect(jsonDecode(File(store.file).readAsStringSync())['format'], 1);

    File(store.file).writeAsStringSync('{ quebrado');
    final rescued = store.load();
    expect(store.warning, contains('cópia de reserva'));
    expect(rescued.output.bufferFrames, 128);
    expect(File(p.join(dir.path, 'app.json.corrompido')).existsSync(), isTrue);

    File(store.backup).writeAsStringSync('também quebrado');
    final empty = store.load();
    expect(empty.setlists, isEmpty);
    expect(store.warning, contains('comecei vazio'));
  });

  test('app.json de formato mais novo não é lido como se fosse o atual', () {
    expect(() => AppData.fromJson({'format': 2}), throwsFormatException);
  });

  test('falhas de áudio contam e guardam o horário da primeira', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    await r.c.openDevice();
    await r.c.play();
    r.engine.inject('DISK_UNDERRUN', detail: 'baixo');
    r.c.poll();
    expect(r.c.failures, 1);
    expect(r.c.firstFailureAt, isNotNull);
    expect(r.c.alert!.text, contains('disco atrasou (baixo)'));
    r.engine.inject('DEVICE_LOST');
    r.c.poll();
    expect(r.c.deviceLost, isTrue);
    expect(r.c.isPlaying, isFalse);
    expect(r.c.status.transport, Transport.stopped);
  });

  test('cifra carregada vai para a pasta da música; reordenar e salvar muda a ordem do Palco', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    final song = r.c.data.songs['s1']!;
    expect(r.c.chartFor(song), isNull);
    expect(r.c.loadChartText(song, 'bpm: 72\n[A]\n| H |'), contains('Linha 3'));
    expect(r.c.loadChartText(song, 'tom: G\nbpm: 72\n[Intro]\n| G |\n[Verso]\n| D | Em |\n> letra'), isNull);
    final file = File(p.join(song.folder, 'playvs.cifra.txt'));
    expect(file.existsSync(), isTrue);
    final chart = r.c.chartFor(song)!;
    final s = chart.sections.removeAt(1);
    chart.sections.insert(0, s);
    chart.sections[0].lines[0].bars[0] = chart.sections[0].lines[0].bars[0].copy()..slots = [ChordSlot('D'), ChordSlot('A')];
    expect(r.c.saveChart(song, chart), isNull);

    // Relê do disco, como numa abertura nova do app.
    final again = ChordChart.parse(file.readAsStringSync());
    final t = again.timeline();
    expect(t.sections.map((x) => x.name), ['Verso', 'Intro']);
    expect(t.chords.map((x) => x.chord), ['D', 'A', 'Em', 'G']);
    expect(t.lyrics.single.text, 'letra');
    expect(r.c.dayKey(0), 'G');
    r.c.setTranspose(0, 2);
    expect(r.c.dayKey(0), 'A');
  });

  test('BPM e compasso: os dados da música mandam, mesmo com outro valor na cifra salva', () async {
    final r = makeRig();
    addTearDown(r.dispose);
    final song = r.c.currentSong!;
    // Dados da música vazios: a primeira cifra salva preenche.
    r.c.saveChart(song, ChordChart(bpm: 90, beatsPerBar: 6, beatUnit: 4));
    expect(readSongInfo(song.folder)!.bpm, 90);
    expect(readSongInfo(song.folder)!.timeSignature, '6/4');
    // Os dados mudam para 6/8 e 78: a cifra salva com 90 e 6/4 não vale mais.
    final info = readSongInfo(song.folder)!
      ..bpm = 78
      ..timeSignature = '6/8';
    await Future<void>.delayed(const Duration(milliseconds: 1100)); // mtime diferente
    writeSongInfo(song.folder, info);
    final c = r.c.chartFor(song)!;
    expect([c.bpm, c.beatsPerBar, c.beatUnit], [78, 6, 8]);
    expect(r.c.bpmOf(song), 78);
    // Salvar outra cifra com outro BPM não muda os dados.
    r.c.saveChart(song, ChordChart(bpm: 120, beatsPerBar: 4));
    expect(readSongInfo(song.folder)!.bpm, 78);
    expect(r.c.chartFor(song)!.beatsPerBar, 6);
    // Editar pelo controlador grava nos dados.
    r.c.setSongTiming(song, bpm: 80, timeSignature: '3/4');
    expect(readSongInfo(song.folder)!.timeSignature, '3/4');
    expect(r.c.chartFor(song)!.bpm, 80);
  });

  test('música da nuvem já no app é reconhecida pelo id, e a setlist diz se ela já está lá', () async {
    final r = makeRig(songs: 2);
    addTearDown(r.dispose);
    final song = r.c.data.songs['s1']!;
    writeSongInfo(song.folder, SongInfo(id: 'nuvem-1', title: 'Aleluia'));
    expect(r.c.songWithCloudId('nuvem-1'), same(song));
    expect(r.c.songWithCloudId('outro'), isNull);
    final listed = r.c.isInSetlist(song);
    r.c.addToSetlist(song);
    expect(r.c.isInSetlist(song), isTrue);
    // Mesmo título e artista (sem acento/caixa), mesmo sem vínculo com a nuvem: reconhecida como repetida.
    String norm(String v) => v.toLowerCase().trim();
    writeSongInfo(song.folder, SongInfo(id: 'nuvem-1', title: 'Aleluia', artist: 'Coral'));
    expect(r.c.songLike(' ALELUIA', 'coral', norm), same(song));
    expect(r.c.songLike('Aleluia', 'Outro', norm), isNull);
    r.c.addToSetlist(song); // não duplica
    expect(r.c.setlist!.entries.where((e) => e.songId == song.id).length, listed ? 1 : 1);
  });

  test('revisão: duas batidas rápidas em próxima não pulam duas músicas', () async {
    final r = makeRig(songs: 3, transitions: {0: Transition.follow, 1: Transition.follow});
    addTearDown(r.dispose);
    await r.c.openDevice();
    await r.c.play();
    await Future.wait([r.c.next(), r.c.next()]);
    expect(r.engine.calls.where((x) => x == 'next_song').length, 1);
    expect(r.c.currentIndex, 1);
  });

  test('revisão: a música que entra direto recebe a mix atual dela', () async {
    final r = makeRig(songs: 2, seconds: 5, transitions: {0: Transition.follow});
    addTearDown(r.dispose);
    await r.c.openDevice();
    // Mix da música 2 mudada depois de o trecho ir para o motor.
    r.c.data.songs['s2']!.mixOf('baixo').mute = true;
    await r.c.play();
    r.engine.gainCalls.clear();
    r.engine.advance(48000 * 6);
    r.c.poll();
    await pumpEventQueue();
    expect(r.c.currentIndex, 1);
    expect(r.engine.gainCalls, contains('baixo:-120.0'));
  });

  test('revisão: estado parado da ponte vira aviso', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    await r.c.openDevice();
    r.engine.stale = true;
    r.c.poll();
    expect(r.c.alert!.text, contains('não responde'));
  });
}

void pastaSumida() {
  test('pasta da música sumida (iPad após atualizar): aviso claro, sem chamar o motor', () async {
    final r = makeRig();
    addTearDown(r.dispose);
    Directory(r.c.songAt(0)!.folder).deleteSync(recursive: true);
    await r.c.openDevice();
    expect(r.c.alert!.text, contains('sumiu do aparelho'));
    expect(r.c.alert!.text, contains('Música 1'));
    expect(r.engine.calls.where((c) => c.startsWith('set_playlist')), isEmpty);
  });
}
