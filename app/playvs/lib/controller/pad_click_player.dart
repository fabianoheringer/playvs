// Spec 0017: toca o loop de click e pad da aba "Pad e Click". Gera os WAVs numa pasta do app,
// importa como uma música ("Pad e Click") da setlist e repete o trecho com o pulo do motor.
// Nada aqui roda no callback de áudio.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../model/app_data.dart' show Song, StemInfo;
import '../model/importer.dart' show kConvertedDir;
import '../model/pad_click.dart';
import '../model/song_info.dart';
import 'show_controller.dart';

const String kPadClickTitle = 'Pad e Click';

class PadClickPlayer {
  PadClickPlayer(this.c, {this.onChanged});
  final ShowController c;
  final void Function()? onChanged;

  String? songId;
  bool busy = false;
  String? error;

  final int _run = DateTime.now().millisecondsSinceEpoch;
  int _gen = 0;

  /// Raiz das pastas geradas.
  String get root => p.join(c.store.dir, 'pad-e-click');

  /// Pasta da geração [gen]. Cada vez que se toca nasce uma pasta nova: o motor (no Windows) mantém
  /// abertos os WAVs da música carregada, e apagar ou trocar um arquivo em uso dá erro 32.
  String folderFor(int gen) => p.join(root, 'loop-$_run-$gen', kPadClickTitle);

  /// Pasta da geração atual (a última que tocou).
  String get folder => folderFor(_gen);

  /// Apaga pastas de gerações antigas; as que o motor ainda segura ficam para a próxima vez.
  void _cleanOld() {
    try {
      for (final d in Directory(root).listSync().whereType<Directory>()) {
        final n = p.basename(d.path);
        if (!n.startsWith('loop-') || p.equals(d.path, p.dirname(folder))) continue;
        try {
          d.deleteSync(recursive: true);
        } catch (_) {
          // em uso: tenta de novo na próxima geração
        }
      }
    } catch (_) {
      // sem a pasta ainda
    }
  }

  /// A música da vez está tocando.
  bool get playing {
    final s = c.currentSong;
    return c.isPlaying && s != null && s.id == songId;
  }

  /// Gera, carrega e toca em loop. Se algo já toca, para antes.
  Future<void> start(PadClickConfig cfg) async {
    if (busy) return;
    if (!c.status.open) {
      error = 'Abra a interface de áudio em Saídas para tocar.';
      onChanged?.call();
      return;
    }
    busy = true;
    error = null;
    onChanged?.call();
    try {
      validateConfig(cfg);
      if (c.isPlaying) {
        await c.stop();
        for (var i = 0; i < 40 && c.isPlaying; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          c.poll();
        }
        if (c.isPlaying) throw PadClickError('Não consegui parar a música que toca.');
        await c.engine.clearJump();
      }
      // A música da vez anterior sai da setlist: a nova ocupa o lugar dela.
      final old = songId == null ? null : c.data.songs[songId];
      if (old != null) {
        final at = [for (var i = 0; i < c.entries.length; i++) if (c.entries[i].songId == old.id) i];
        for (final i in at.reversed) {
          c.removeEntry(i);
        }
        c.data.songs.remove(old.id);
      }
      _gen++;
      final loopFrames = await writePadClickFolder(folder, cfg);
      final problems = await c.addFolders([folder]);
      _cleanOld();
      final idx = [
        for (var i = 0; i < c.entries.length; i++)
          if (c.songAt(i) != null && p.equals(c.songAt(i)!.folder, folder)) i
      ];
      if (idx.isEmpty) throw PadClickError(problems.isEmpty ? 'Não consegui carregar o loop.' : problems.first);
      final song = c.songAt(idx.first)!;
      songId = song.id;
      if (!await c.selectSong(idx.first)) throw PadClickError('Não consegui carregar o loop.');
      await c.play();
      final r = await c.engine.setJump(loopFrames, 0, repeat: true);
      if (!r.ok) throw PadClickError('O loop não foi aceito: ${r.error}');
    } on PadClickError catch (e) {
      error = e.message;
    } catch (e) {
      error = 'Erro ao gerar o loop: $e';
    } finally {
      busy = false;
      onChanged?.call();
    }
  }

  Future<void> stop() async {
    if (!playing) return;
    await c.stop();
    await c.engine.clearJump();
    c.poll();
    onChanged?.call();
  }

  // ------------------------------------------------------------ levar para uma música

  /// Cria uma música nova só com o click e as camadas de pad (uma pasta própria, na setlist).
  /// Devolve a música, ou nulo com [error] preenchido.
  Future<Song?> createTrack(PadClickConfig cfg, {required String title, SongInfo? info}) async {
    if (busy) return null;
    busy = true;
    error = null;
    onChanged?.call();
    try {
      validateConfig(cfg);
      if (c.isPlaying) throw PadClickError('Pare a música antes de criar a track.');
      final safe = title.replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '_').trim();
      var dir = p.join(c.store.dir, 'pad-e-click', safe);
      for (var k = 2; Directory(dir).existsSync(); k++) {
        dir = p.join(c.store.dir, 'pad-e-click', '$safe ($k)');
      }
      await writePadClickFolder(dir, cfg);
      if (info != null) writeSongInfo(dir, info);
      final problems = await c.addFolders([dir]);
      final song = c.songInFolder(dir);
      if (song == null) throw PadClickError(problems.isEmpty ? 'Não consegui criar a track.' : problems.first);
      return song;
    } on PadClickError catch (e) {
      error = e.message;
    } catch (e) {
      error = 'Erro ao criar a track: $e';
    } finally {
      busy = false;
      onChanged?.call();
    }
    return null;
  }

  /// Acrescenta uma camada de pad por item de [files] à [song], já no tom dela ([keyIndex], [minor]) e
  /// do tamanho dela. Devolve os nomes dos canais criados.
  Future<List<String>> addToSong(Song song, List<String?> files, int keyIndex, bool minor) async {
    if (busy) return const [];
    busy = true;
    error = null;
    onChanged?.call();
    try {
      if (c.isPlaying) throw PadClickError('Pare a música antes de acrescentar o pad.');
      if (files.isEmpty) throw PadClickError('Escolha ao menos um pad.');
      final frames = song.frames; // o motor toca até o stem mais curto: o pad cobre a música toda
      final dir = p.join(song.folder, kConvertedDir);
      final names = await writeTrackPads(dir, files, keyIndex, minor, frames);
      final stems = [
        for (final n in names)
          StemInfo(id: p.basenameWithoutExtension(n), file: '$kConvertedDir/$n', role: 'pad', bus: 0, channels: 1),
      ];
      await c.addStems(song, stems);
      return [for (final x in stems) x.id];
    } on PadClickError catch (e) {
      error = e.message;
    } catch (e) {
      error = 'Erro ao acrescentar o pad: $e';
    } finally {
      busy = false;
      onChanged?.call();
    }
    return const [];
  }
}
