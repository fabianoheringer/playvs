// Spec 0020: criar, refazer e trocar a guia sintética com o motor falso.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/controller/synth_guide_action.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/mix.dart';
import 'package:playvs/model/pad_click.dart' show kRate;
import 'package:playvs/model/synth_guide.dart';

import 'helpers.dart';

ChordChart chart([String verso = 'Verso']) =>
    ChordChart.parse('bpm: 120\ncompasso: 4/4\ninicio: 4\n[Intro]\n| G | D |\n[$verso]\n| G | D |\n');

Future<Float64List> voice(String t) async => Float64List(kRate ~/ 2)..fillRange(0, kRate ~/ 2, 0.5);
Future<Float64List> broken(String t) async => throw const SynthGuideError('sem voz');

void main() {
  test('cria a stem guia ao lado da original, ativa a sintética e grava o arquivo', () async {
    await Future(() async {
      final r = makeRig(songs: 1);
      addTearDown(r.dispose);
      await r.c.openDevice();
      final song = r.c.songAt(0)!;
      final before = song.stems.length;
      final originals = [for (final s in song.stems) if (s.role == 'guide') s.id];
      expect(originals, isNotEmpty);
      final res = await createSyntheticGuide(r.c, song, chart(), voice);
      expect(res.cues, 6); // Intro, Um a Quatro e Verso
      expect(song.stems.length, before + 1);
      final s = song.stems.firstWhere((x) => x.id == kSyntheticGuideId);
      expect(s.role, 'guide');
      expect(s.bus, 0);
      expect(File(p.join(song.folder, s.file)).existsSync(), isTrue);
      // As originais continuam no pacote.
      for (final id in originals) {
        expect(song.stems.any((x) => x.id == id), isTrue);
      }
      // A5: só uma guia toca.
      var g = effectiveGains(song);
      expect(g[kSyntheticGuideId], greaterThan(-100));
      for (final id in originals) {
        expect(g[id], kSilenceDb);
      }
      r.c.setSyntheticGuideActive(song, false);
      g = effectiveGains(song);
      expect(g[kSyntheticGuideId], kSilenceDb);
      for (final id in originals) {
        expect(g[id], greaterThan(-100));
      }
    });
  });

  test('A6: refazer substitui a stem e editar seção marca desatualizada', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final song = r.c.songAt(0)!;
    await createSyntheticGuide(r.c, song, chart(), voice);
    expect(syntheticGuideStale(song, chart()), isFalse);
    expect(syntheticGuideStale(song, chart('Refrao')), isTrue);
    final n = song.stems.length;
    await createSyntheticGuide(r.c, song, chart('Refrao'), voice);
    expect(song.stems.length, n);
    expect(song.stems.where((x) => x.id == kSyntheticGuideId).length, 1);
    expect(syntheticGuideStale(song, chart('Refrao')), isFalse);
  });

  test('A7: voz com erro não grava nada e a guia ativa continua a mesma', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final song = r.c.songAt(0)!;
    final n = song.stems.length;
    await expectLater(createSyntheticGuide(r.c, song, chart(), broken), throwsA(isA<SynthGuideError>()));
    expect(song.stems.length, n);
    expect(File(p.join(song.folder, 'playvs-48k', 'guia-sintetica.wav')).existsSync(), isFalse);
    expect(inactiveGuideIds(song), isEmpty);
  });

  test('sem seções: erro claro', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final song = r.c.songAt(0)!;
    await expectLater(createSyntheticGuide(r.c, song, ChordChart(bpm: 120), voice), throwsA(isA<SynthGuideError>()));
  });

  test('pacote antigo (sem o campo) abre com a original e a sintética ativa por padrão', () {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    final song = r.c.songAt(0)!;
    expect(song.syntheticGuideActive, isTrue);
    expect(song.toJson().containsKey('syntheticGuideActive'), isFalse);
    expect(inactiveGuideIds(song), isEmpty);
  });

  test('refazer grava um arquivo novo (o motor segura o atual no Windows) e apaga o antigo', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final song = r.c.songAt(0)!;
    await createSyntheticGuide(r.c, song, chart(), voice);
    final first = song.stems.firstWhere((x) => x.id == kSyntheticGuideId).file;
    final firstFile = File(p.join(song.folder, first));
    expect(firstFile.existsSync(), isTrue);
    await createSyntheticGuide(r.c, song, chart('Refrao'), voice);
    final second = song.stems.firstWhere((x) => x.id == kSyntheticGuideId).file;
    expect(second, isNot(first));
    expect(File(p.join(song.folder, second)).existsSync(), isTrue);
    expect(firstFile.existsSync(), isFalse);
    expect(song.stems.where((x) => x.id == kSyntheticGuideId), hasLength(1));
  });

  test('falha ao gravar: a guia atual continua, o arquivo parcial some e o erro não mostra caminho', () async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final song = r.c.songAt(0)!;
    await createSyntheticGuide(r.c, song, chart(), voice);
    final before = song.stems.firstWhere((x) => x.id == kSyntheticGuideId).file;
    final n = song.stems.length;
    await expectLater(
      createSyntheticGuide(r.c, song, chart('Refrao'), voice, writeFile: (f, b) {
        f.writeAsBytesSync(b.sublist(0, 10));
        throw const FileSystemException('Cannot rename file', 'C:\\segredo\\guia.wav', OSError('Acesso negado', 5));
      }),
      throwsA(isA<SynthGuideError>().having((e) => e.message, 'mensagem', allOf(contains('continua como estava'), isNot(contains('segredo'))))),
    );
    expect(song.stems.length, n);
    expect(song.stems.firstWhere((x) => x.id == kSyntheticGuideId).file, before);
    expect(File(p.join(song.folder, before)).existsSync(), isTrue);
    final dir = Directory(p.join(song.folder, 'playvs-48k'));
    expect([for (final f in dir.listSync()) p.basename(f.path)].where((x) => x.startsWith('guia-sintetica') && x.endsWith('.wav')), [p.basename(before)]);
    expect(song.syntheticGuideActive, isTrue);
  });
}
