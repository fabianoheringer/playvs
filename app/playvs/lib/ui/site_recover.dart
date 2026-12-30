// Recuperação das músicas cuja pasta sumiu do aparelho (iPad depois de atualizar o app): a biblioteca é
// única e fica na nuvem, então o app baixa de novo sozinho, na mesma pasta, e a música continua na
// setlist com a mesma mix. Só com a conta entrada e rede; sem isso, nada muda (o Palco avisa).
import 'dart:io';

import 'package:path/path.dart' as p;

import '../controller/show_controller.dart';
import '../storage/library_storage.dart';
import 'site_dialog.dart' show normalizeTitle, siteFolderName;

/// Músicas do app cuja pasta não existe mais.
List<String> missingSongIds(ShowController c) =>
    [for (final s in c.data.songs.values) if (!Directory(s.folder).existsSync()) s.id];

/// A música da nuvem que corresponde à pasta [folder] (nome da pasta = título, com " (2)" se repetido) ou ao título.
LibrarySong? matchCloudSong(List<LibrarySong> list, String folder, String title) {
  final base = p.basename(folder).replaceFirst(RegExp(r' \(\d+\)$'), '');
  for (final s in list) {
    if (siteFolderName(s.info.title) == p.basename(folder)) return s;
  }
  for (final s in list) {
    if (siteFolderName(s.info.title) == base) return s;
  }
  for (final s in list) {
    if (normalizeTitle(s.info.title) == normalizeTitle(title)) return s;
  }
  return null;
}

/// Baixa de novo as músicas sem pasta. Devolve quantas voltaram. Nunca com a música tocando.
Future<int> recoverMissingSongs(
  ShowController c, {
  required Future<List<LibrarySong>> Function() list,
  required Future<bool> Function(String songId, String dest) sync,
  required void Function(String dest) markImported,
}) async {
  final missing = missingSongIds(c);
  if (missing.isEmpty || c.isPlaying) return 0;
  final cloud = await list();
  var back = 0;
  for (final id in missing) {
    final song = c.data.songs[id];
    if (song == null || c.isPlaying) continue;
    final m = matchCloudSong(cloud, song.folder, song.title);
    if (m == null) continue;
    c.setInfoAlert('Baixando de novo "${song.title}" (a pasta sumiu do aparelho)...');
    try {
      await sync(m.info.id, song.folder);
      final problems = await c.addFolders([song.folder], discardOriginals: true);
      markImported(song.folder);
      final again = c.songInFolder(song.folder);
      if (again != null) c.reloadChart(again);
      if (problems.isEmpty) back++;
    } catch (_) {
      // sem rede ou arquivo ruim: fica o aviso do Palco, que diz o que fazer
    }
  }
  if (back > 0) c.setInfoAlert('$back música(s) baixada(s) de novo porque a pasta sumiu do aparelho.');
  return back;
}
