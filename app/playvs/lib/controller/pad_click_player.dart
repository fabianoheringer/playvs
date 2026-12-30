// Spec 0017: toca o loop de click e pad da aba "Pad e Click". Gera os WAVs numa pasta do app,
// importa como uma música ("Pad e Click") da setlist e repete o trecho com o pulo do motor.
// Nada aqui roda no callback de áudio.
import 'dart:async';

import 'package:path/path.dart' as p;

import '../model/pad_click.dart';
import 'show_controller.dart';

const String kPadClickTitle = 'Pad e Click';

class PadClickPlayer {
  PadClickPlayer(this.c, {this.onChanged});
  final ShowController c;
  final void Function()? onChanged;

  String? songId;
  bool busy = false;
  String? error;

  String get folder => p.join(c.store.dir, 'pad-e-click', kPadClickTitle);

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
      final loopFrames = await writePadClickFolder(folder, cfg);
      final problems = await c.addFolders([folder]);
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
}
