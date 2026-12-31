// Spec 0017: toca o loop de click e pad da aba "Pad e Click". Gera os WAVs numa pasta do app,
// importa como uma música ("Pad e Click") da setlist e repete o trecho com o pulo do motor.
// Nada aqui roda no callback de áudio.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../model/app_data.dart' show Song, StemInfo;
import '../model/importer.dart' show kConvertedDir;
import '../model/mix.dart' show kSilenceDb;
import '../model/pad_click.dart';
import '../model/song_info.dart';
import 'show_controller.dart';

const String kPadClickTitle = 'Pad e Click';

/// Duração da track criada pela aba (o loop se repete até aqui).
const int kTrackSeconds = 600;

class PadClickPlayer {
  PadClickPlayer(this.c, {this.onChanged}) {
    c.addListener(_onController);
  }

  /// Parou por outro lado (Palco, espaço): a música temporária do loop sai da setlist.
  void _onController() {
    if (songId != null && !busy && !c.isPlaying) discard();
  }

  void dispose() => c.removeListener(_onController);
  final ShowController c;
  void Function()? onChanged;

  /// Escolhas da aba (ficam aqui para sobreviver a trocar de aba com o loop tocando).
  int key = 2; // D
  bool minor = false;
  bool withClick = true;
  String bpmText = '72';
  String timeSigText = '4/4';
  final List<String> layers = [];
  bool defaulted = false;

  String? songId;

  /// Música escolhida antes do loop temporário: volta a ser a escolhida (e carregada) quando ele sai.
  int? _before;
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
  void _cleanOld({bool keepCurrent = true}) {
    try {
      for (final d in Directory(root).listSync().whereType<Directory>()) {
        final n = p.basename(d.path);
        if (!n.startsWith('loop-') || (keepCurrent && p.equals(d.path, p.dirname(folder)))) continue;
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

  /// Duração do fade de saída e de entrada ao trocar tom ou BPM com o loop tocando.
  static const int fadeMs = 900;
  Timer? _ramp;

  /// Tira da setlist a música temporária do último loop (e apaga a pasta, se o motor já largou).
  void discard() {
    final old = songId == null ? null : c.data.songs[songId];
    songId = null;
    if (old == null || c.isPlaying) return;
    final at = [for (var i = 0; i < c.entries.length; i++) if (c.entries[i].songId == old.id) i];
    for (final i in at.reversed) {
      c.removeEntry(i, reload: false);
    }
    c.data.songs.remove(old.id);
    _cleanOld(keepCurrent: false);
    _restore();
  }

  /// Recarrega no motor a música que estava escolhida antes do loop (senão o motor segue com o loop e
  /// os ganhos da música real batem em canais que ele não tem: PV_ERR_INVALID_ARG).
  void _restore() {
    final b = _before;
    _before = null;
    if (c.entries.isEmpty || c.isPlaying) return;
    _reloading = c.reselect(b ?? c.selected);
  }

  /// Recarga da música escolhida em andamento (depois de parar): o próximo Tocar espera por ela, senão
  /// as duas cargas se atropelam e o primeiro toque falha.
  Future<void>? _reloading;

  void _fadeIn() {
    _ramp?.cancel();
    var db = -60.0;
    c.setAllDuck(db);
    const steps = fadeMs ~/ 40;
    _ramp = Timer.periodic(const Duration(milliseconds: 40), (t) {
      db += 60.0 / steps;
      if (db >= 0) {
        db = 0;
        t.cancel();
      }
      c.setAllDuck(db);
    });
  }

  /// Gera, carrega e toca em loop, sem criar música na setlist (a temporária some ao parar). Se já
  /// toca um loop, gera o novo enquanto o antigo continua, faz fade out dele e fade in do novo.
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
      await _reloading;
      _reloading = null;
      if (songId == null) _before = c.selected;
      validateConfig(cfg);
      final swap = playing;
      if (!swap && c.isPlaying) {
        await c.stop();
        await _waitStopped();
        await c.engine.clearJump();
      }
      _ramp?.cancel();
      _gen++;
      final loopFrames = await writePadClickFolder(folder, cfg);
      final problems = await c.addFolders([folder]);
      if (swap) {
        // O loop antigo ainda soa: sai com fade e só então o novo entra.
        await c.engine.fadeStop(fadeMs);
        await _waitStopped(extraMs: fadeMs);
        await c.engine.clearJump();
      }
      final old = songId == null ? null : c.data.songs[songId];
      if (old != null && !p.equals(old.folder, folder)) {
        final at = [for (var i = 0; i < c.entries.length; i++) if (c.entries[i].songId == old.id) i];
        for (final i in at.reversed) {
          c.removeEntry(i, reload: false);
        }
        c.data.songs.remove(old.id);
      }
      songId = null;
      final idx = [
        for (var i = 0; i < c.entries.length; i++)
          if (c.songAt(i) != null && p.equals(c.songAt(i)!.folder, folder)) i
      ];
      if (idx.isEmpty) throw PadClickError(problems.isEmpty ? 'Não consegui carregar o loop.' : problems.first);
      final song = c.songAt(idx.first)!;
      songId = song.id;
      _dropOtherLoops(song.id);
      _cleanOld();
      // O motor pode levar um instante para largar o estado de parado/tocando: tenta de novo antes de desistir.
      var loadedOk = false;
      for (var t = 0; t < 4 && !loadedOk; t++) {
        if (t > 0) await Future<void>.delayed(const Duration(milliseconds: 100));
        loadedOk = await c.selectSong(idx.first);
      }
      if (!loadedOk) throw PadClickError('Não consegui carregar o loop.');
      c.setAllDuck(kSilenceDb);
      await c.play();
      for (var i = 0; i < 40 && !c.isPlaying; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        c.poll();
      }
      final r = await c.engine.setJump(loopFrames, 0, repeat: true);
      if (!r.ok) throw PadClickError('O loop não foi aceito: ${r.error}');
      _fadeIn();
    } on PadClickError catch (e) {
      error = e.message;
      c.setAllDuck(0);
      _abandon();
    } catch (e) {
      error = 'Erro ao gerar o loop: $e';
      c.setAllDuck(0);
      _abandon();
    } finally {
      busy = false;
      onChanged?.call();
    }
  }

  /// Tira da setlist toda música de loop temporário que não seja [keep] (sobras de toques anteriores).
  void _dropOtherLoops(String keep) {
    for (var i = c.entries.length - 1; i >= 0; i--) {
      final sg = c.songAt(i);
      if (sg == null || sg.id == keep) continue;
      if (p.isWithin(root, sg.folder) && p.basename(p.dirname(sg.folder)).startsWith('loop-')) {
        c.removeEntry(i, reload: false);
        c.data.songs.remove(sg.id);
      }
    }
  }

  /// Falhou no meio: o loop temporário não fica na setlist nem no motor.
  void _abandon() {
    if (c.isPlaying) return;
    // Entradas de loop que sobraram na setlist (a falha veio depois de importar a pasta).
    for (var i = c.entries.length - 1; i >= 0; i--) {
      final folder = c.songAt(i)?.folder;
      if (folder != null && p.isWithin(p.join(root), folder) && p.basename(p.dirname(folder)).startsWith('loop-')) {
        c.removeEntry(i, reload: false);
      }
    }
    songId = null;
    _restore();
  }

  Future<void> _waitStopped({int extraMs = 0}) async {
    final tries = 40 + extraMs ~/ 25;
    for (var i = 0; i < tries && c.isPlaying; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      c.poll();
    }
    if (c.isPlaying) throw PadClickError('Não consegui parar a música que toca.');
  }

  Future<void> stop() async {
    if (songId == null) return;
    _ramp?.cancel();
    await c.stop();
    await c.engine.clearJump();
    c.setAllDuck(0);
    c.poll();
    try {
      await _waitStopped();
    } on PadClickError {
      // segue: a limpeza abaixo roda mesmo assim
    }
    discard();
    await _reloading;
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
      // Uma track tem de tocar até o músico parar: grava 10 minutos do loop, não só o trecho de 8 compassos.
      await writePadClickFolder(dir, cfg.withTrackSeconds(kTrackSeconds));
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
