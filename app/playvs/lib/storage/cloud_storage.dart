// Biblioteca no site PlayTracks (spec 0012, E6): lista as músicas da conta e baixa as stems pelos
// links temporários do servidor, com conferência de tamanho e `content_hash` do Dropbox. O áudio nunca
// é tocado da nuvem: o app baixa antes do show. Envio pelo app fica para depois (o site recebe pelo navegador).
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../model/song_info.dart';
import 'dropbox_storage.dart' show dropboxContentHash;
import 'library_storage.dart';
import 'site_session.dart';

class CloudStorage implements LibraryStorage {
  CloudStorage(this.session);
  final SiteSession session;

  /// Todas as músicas da conta; as sem stems prontos vêm com `bytes == 0` (a tela mostra e não deixa baixar).
  @override
  Future<List<LibrarySong>> listSongs() async {
    final j = await session.getJson('/api/songs');
    final out = <LibrarySong>[];
    for (final m in (j['musicas'] as List? ?? const [])) {
      final s = m as Map<String, dynamic>;
      final count = (s['fileCount'] as num?)?.toInt() ?? 0;
      final bytes = (s['totalBytes'] as num?)?.toInt() ?? 0;
      out.add(LibrarySong(info: SongInfo.fromJson(s), bytes: bytes, version: '${s['updatedAt']}:$bytes:$count'));
    }
    return out;
  }

  @override
  Future<void> download(String songId, String dest, {Progress? onProgress}) async {
    final j = await session.getJson('/api/songs/${Uri.encodeComponent(songId)}/bundle');
    final files = [for (final f in (j['files'] as List? ?? const [])) f as Map<String, dynamic>];
    if (files.isEmpty) throw SiteException('A música não tem arquivos prontos no site.');
    Directory(dest).createSync(recursive: true);
    final total = files.fold<int>(0, (s, f) => s + (f['size'] as num).toInt());
    var done = 0;
    for (final f in files) {
      final name = f['name'] as String;
      final size = (f['size'] as num).toInt();
      final hash = (f['contentHash'] ?? '') as String;
      // O nome vem do servidor, mas é o app que decide onde grava: nada de sair da pasta.
      if (name != p.basename(name) || name.isEmpty || name.startsWith('.')) throw SiteException('Nome de arquivo inválido: $name');
      final dst = File(p.join(dest, name));
      if (dst.existsSync() && dst.lengthSync() == size && (hash.isEmpty || await dropboxContentHash(dst) == hash)) {
        done += size;
        onProgress?.call(done, total);
        continue; // já veio, igual ao do site
      }
      await _fetch(f['url'] as String, dst, size, hash, (n) => onProgress?.call(done + n, total));
      done += size;
      onProgress?.call(done, total);
    }
    _writeRoles(dest, files);
    final info = SongInfo.fromJson((j['song'] ?? {}) as Map<String, dynamic>);
    writeSongInfo(dest, info, now: info.updatedAt);
  }

  Future<void> _fetch(String url, File dst, int size, String hash, void Function(int) progress) async {
    final part = File('${dst.path}.part');
    for (var round = 0; round < 2; round++) {
      var have = part.existsSync() ? part.lengthSync() : 0;
      if (have > size) {
        part.deleteSync();
        have = 0;
      }
      if (have < size) {
        final res = await session.openDownload(url, from: have);
        if (res.statusCode != 200 && res.statusCode != 206) {
          await res.drain<void>();
          throw SiteException('O armazenamento respondeu ${res.statusCode} ao baixar ${p.basename(dst.path)}.');
        }
        final sink = part.openSync(mode: res.statusCode == 206 ? FileMode.append : FileMode.write);
        var got = res.statusCode == 206 ? have : 0;
        try {
          await for (final c in res) {
            sink.writeFromSync(c);
            got += c.length;
            progress(got);
          }
        } finally {
          sink.closeSync();
        }
      }
      if (part.lengthSync() == size && (hash.isEmpty || await dropboxContentHash(part) == hash)) {
        part.renameSync(dst.path);
        return;
      }
      part.deleteSync(); // veio incompleto ou mudou durante o download: baixa de novo
    }
    throw SiteException('O arquivo ${p.basename(dst.path)} chegou diferente do site. Tente de novo.');
  }

  /// O importador lê os papéis (click, guia) do `poc-manifest.json` da pasta: o tipo escolhido no
  /// site vira o papel, para o click e a guia irem para o bus certo. Mantém o que já existia.
  void _writeRoles(String dest, List<Map<String, dynamic>> files) {
    final f = File(p.join(dest, 'poc-manifest.json'));
    Map<String, dynamic> m = {};
    try {
      final j = jsonDecode(f.readAsStringSync());
      if (j is Map<String, dynamic>) m = j;
    } catch (_) {}
    final stems = [for (final s in (m['stems'] as List? ?? const [])) s as Map<String, dynamic>];
    final names = {...stems.map((s) => s['file'])};
    for (final x in files) {
      final name = x['name'] as String;
      final role = switch (x['kind']) {
        'click' => 'click',
        'guia' => 'guide',
        _ => ((x['label'] ?? '') as String).trim().isNotEmpty ? (x['label'] as String).trim().toLowerCase() : p.basenameWithoutExtension(name).toLowerCase(),
      };
      final i = stems.indexWhere((s) => s['file'] == name);
      if (i >= 0) {
        stems[i]['role'] = role; // o site manda: tipo trocado lá vale aqui
      } else if (!names.contains(name)) {
        stems.add({'file': name, 'role': role});
      }
    }
    m['stems'] = stems;
    f.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(m));
  }

  @override
  Future<void> upload(String folder, {Progress? onProgress}) =>
      throw UnsupportedError('O envio para o site é feito pelo navegador (playtracks.pages.dev).');
}
