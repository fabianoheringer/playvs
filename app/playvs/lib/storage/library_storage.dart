// Camada de armazenamento da biblioteca de músicas (spec 0010, §3). Nenhuma tela nem o controlador
// fala com o Dropbox: tudo passa por esta interface, para o futuro armazenamento profissional
// (contas, licença, músicas compartilhadas) entrar sem reescrever o app. O resto do app usa o `id`
// da música (SongInfo.id) e nunca o caminho do armazenamento.
import 'dart:io';

import 'package:path/path.dart' as p;

import '../model/song_info.dart';
import 'library_files.dart';

/// Resumo de uma música da biblioteca.
class LibrarySong {
  LibrarySong({required this.info, required this.bytes, required this.version});
  final SongInfo info;

  /// Tamanho total dos arquivos, em bytes.
  final int bytes;

  /// Muda quando qualquer arquivo da música muda (no Dropbox, derivada dos `content_hash`).
  final String version;
}

typedef Progress = void Function(int done, int total);

abstract class LibraryStorage {
  /// Músicas da biblioteca. Só as completas: a música sem `playvs-song.json` ainda não aparece.
  Future<List<LibrarySong>> listSongs();

  /// Copia a música para a pasta [dest] (que o chamador cria vazia ou com um download anterior),
  /// retomando o que já veio. Lança se faltar algum arquivo.
  Future<void> download(String songId, String dest, {Progress? onProgress});

  /// Envia a pasta [folder] para a biblioteca. O `playvs-song.json` vai por último.
  Future<void> upload(String folder, {Progress? onProgress});
}

/// Biblioteca numa pasta local: uma subpasta por música. Dublê dos testes e opção sem nuvem.
class FolderStorage implements LibraryStorage {
  FolderStorage(this.root);
  final String root;

  @override
  Future<List<LibrarySong>> listSongs() async {
    final out = <LibrarySong>[];
    final dir = Directory(root);
    if (!dir.existsSync()) return out;
    for (final e in dir.listSync()..sort((a, b) => a.path.compareTo(b.path))) {
      if (e is! Directory) continue;
      final SongInfo? info;
      try {
        info = readSongInfo(e.path);
      } on FormatException {
        continue;
      }
      if (info == null) continue;
      var bytes = 0;
      final sig = StringBuffer();
      final files = (localPublishedFiles(e.path) ?? const <File>[]).toList()..sort((a, b) => a.path.compareTo(b.path));
      for (final f in files) {
        final st = f.statSync();
        bytes += st.size;
        sig.write('${p.relative(f.path, from: e.path)}:${st.size}:${st.modified.millisecondsSinceEpoch};');
      }
      out.add(LibrarySong(info: info, bytes: bytes, version: sig.toString().hashCode.toRadixString(16)));
    }
    return out;
  }

  Directory? _find(String songId) {
    final dir = Directory(root);
    if (!dir.existsSync()) return null;
    for (final e in dir.listSync().whereType<Directory>()) {
      try {
        if (readSongInfo(e.path)?.id == songId) return e;
      } on FormatException {
        continue;
      }
    }
    return null;
  }

  @override
  Future<void> download(String songId, String dest, {Progress? onProgress}) async {
    final src = _find(songId);
    if (src == null) throw StateError('música $songId não está na biblioteca');
    await _copy(src.path, dest, onProgress);
  }

  @override
  Future<void> upload(String folder, {Progress? onProgress}) async {
    final info = readSongInfo(folder);
    if (info == null) throw StateError('a pasta não tem $kSongInfoName');
    final existing = _find(info.id);
    final target = existing?.path ?? p.join(root, p.basename(folder));
    await _copy(folder, target, onProgress);
  }

  /// Copia a pasta; arquivos que já estão lá com o mesmo tamanho não são copiados de novo, e o
  /// `playvs-song.json` é o último.
  Future<void> _copy(String from, String to, Progress? onProgress) async {
    Directory(to).createSync(recursive: true);
    final files = (localPublishedFiles(from) ?? (throw StateError('a música não tem manifesto: monte-a no app antes'))).toList()
      ..sort((a, b) {
        final ai = p.basename(a.path) == kSongInfoName ? 1 : 0;
        final bi = p.basename(b.path) == kSongInfoName ? 1 : 0;
        return ai != bi ? ai - bi : a.path.compareTo(b.path);
      });
    final total = files.fold<int>(0, (s, f) => s + f.lengthSync());
    var done = 0;
    for (final f in files) {
      final dst = File(p.join(to, p.relative(f.path, from: from)));
      final len = f.lengthSync();
      if (!(dst.existsSync() && dst.lengthSync() == len && p.basename(f.path) != kSongInfoName)) {
        dst.parent.createSync(recursive: true);
        final tmp = File('${dst.path}.part');
        await f.copy(tmp.path);
        tmp.renameSync(dst.path);
      }
      done += len;
      onProgress?.call(done, total);
    }
  }
}
