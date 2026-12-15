// Biblioteca no Dropbox (spec 0010, R14a, R15, R18): a implementação real de LibraryStorage.
// Só HttpClient do dart:io. Uma pasta por música dentro do App folder; o `playvs-song.json` é o
// último a subir e o que faz a música aparecer.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../model/song_info.dart';
import 'dropbox_auth.dart';
import '../model/importer.dart' show kManifestName;
import 'library_files.dart';
import 'library_storage.dart';

const int _kBlock = 4 * 1024 * 1024;
const int _kChunk = 8 * 1024 * 1024;

/// `content_hash` do Dropbox: SHA-256 da junção dos SHA-256 de cada bloco de 4 MB.
Future<String> dropboxContentHash(File f) async {
  final parts = <int>[];
  var block = BytesBuilder(copy: false);
  var have = 0;
  Future<void> flush() async {
    parts.addAll(sha256.convert(block.takeBytes()).bytes);
    have = 0;
  }

  await for (final chunk in f.openRead()) {
    var off = 0;
    while (off < chunk.length) {
      final take = (_kBlock - have) < (chunk.length - off) ? _kBlock - have : chunk.length - off;
      block.add(chunk.sublist(off, off + take));
      have += take;
      off += take;
      if (have == _kBlock) await flush();
    }
  }
  if (have > 0) await flush();
  return sha256.convert(parts).toString();
}

/// O cabeçalho Dropbox-API-Arg só aceita ASCII: o resto vira \uXXXX.
String dropboxArg(Map<String, dynamic> arg) {
  final s = jsonEncode(arg);
  final b = StringBuffer();
  for (final u in s.codeUnits) {
    if (u < 0x80) {
      b.writeCharCode(u);
    } else {
      b.write('\\u${u.toRadixString(16).padLeft(4, '0')}');
    }
  }
  return b.toString();
}

class _Remote {
  _Remote(this.path, this.size, this.hash);
  final String path; // caminho de exibição, ex.: /Música/click.wav
  final int size;
  final String hash;
}

class DropboxStorage implements LibraryStorage {
  DropboxStorage(this.session, {HttpClient? http, Future<void> Function(Duration)? delay})
      : _http = http ?? HttpClient(),
        _delay = delay ?? Future.delayed;

  final DropboxSession session;
  final HttpClient _http;
  final Future<void> Function(Duration) _delay;
  DropboxEndpoints get _ep => session.endpoints;

  /// Uma chamada com renovação do token (401) e espera do Retry-After (429), até 4 tentativas.
  Future<HttpClientResponse> _send(
    Future<HttpClientRequest> Function(String token) build,
  ) async {
    var forced = false;
    for (var attempt = 0;; attempt++) {
      final token = await session.accessToken(force: forced);
      final req = await build(token);
      final res = await req.close();
      if (res.statusCode == 401 && !forced) {
        await res.drain<void>();
        forced = true;
        continue;
      }
      if (res.statusCode == 401) {
        await res.drain<void>();
        throw DropboxException('O Dropbox recusou o acesso. Entre de novo.', status: 401, needsLogin: true);
      }
      if (res.statusCode == 429 && attempt < 4) {
        final wait = int.tryParse(res.headers.value('retry-after') ?? '') ?? 2;
        await res.drain<void>();
        await _delay(Duration(seconds: wait));
        continue;
      }
      return res;
    }
  }

  Future<Map<String, dynamic>> _rpc(String route, Map<String, dynamic> body) async {
    final res = await _send((t) async {
      final r = await _http.postUrl(Uri.parse('${_ep.api}/2/$route'));
      r.headers.set('authorization', 'Bearer $t');
      r.headers.contentType = ContentType.json;
      r.write(jsonEncode(body));
      return r;
    });
    final text = await utf8.decodeStream(res);
    if (res.statusCode != 200) throw DropboxException(_explain(res.statusCode, text), status: res.statusCode);
    return text.isEmpty ? {} : jsonDecode(text) as Map<String, dynamic>;
  }

  String _explain(int status, String body) {
    if (status == 409 && body.contains('insufficient_space')) return 'O Dropbox está cheio.';
    if (status == 409 && body.contains('not_found')) return 'Arquivo não encontrado no Dropbox.';
    return 'Dropbox respondeu $status.';
  }

  Future<List<Map<String, dynamic>>> _listAll() async {
    final out = <Map<String, dynamic>>[];
    Map<String, dynamic> page;
    try {
      page = await _rpc('files/list_folder', {'path': '', 'recursive': true, 'limit': 2000});
    } on DropboxException catch (e) {
      if (e.status == 409) return out; // pasta ainda vazia
      rethrow;
    }
    while (true) {
      out.addAll((page['entries'] as List).cast<Map<String, dynamic>>());
      if (page['has_more'] != true) break;
      page = await _rpc('files/list_folder/continue', {'cursor': page['cursor']});
    }
    return out;
  }

  /// Arquivos por pasta de música (o primeiro nível do caminho).
  Map<String, List<_Remote>> _byFolder(List<Map<String, dynamic>> entries) {
    final m = <String, List<_Remote>>{};
    for (final e in entries) {
      if (e['.tag'] != 'file') continue;
      final path = (e['path_display'] ?? e['path_lower']) as String;
      final parts = path.split('/').where((x) => x.isNotEmpty).toList();
      if (parts.length < 2) continue;
      m.putIfAbsent(parts.first, () => []).add(_Remote(path, (e['size'] as num).toInt(), (e['content_hash'] ?? '') as String));
    }
    return m;
  }

  Future<List<int>> _downloadBytes(String path) async {
    final res = await _send((t) async {
      final r = await _http.postUrl(Uri.parse('${_ep.content}/2/files/download'));
      r.headers.set('authorization', 'Bearer $t');
      r.headers.set('dropbox-api-arg', dropboxArg({'path': path}));
      return r;
    });
    if (res.statusCode != 200) {
      final t = await utf8.decodeStream(res);
      throw DropboxException(_explain(res.statusCode, t), status: res.statusCode);
    }
    final b = BytesBuilder();
    await for (final c in res) {
      b.add(c);
    }
    return b.takeBytes();
  }

  @override
  Future<List<LibrarySong>> listSongs() async {
    final out = <LibrarySong>[];
    for (final e in _byFolder(await _listAll()).entries) {
      final marker = e.value.where((f) => p.posix.basename(f.path) == kSongInfoName && p.posix.dirname(f.path) == '/${e.key}');
      if (marker.isEmpty) continue;
      try {
        final j = jsonDecode(utf8.decode(await _downloadBytes(marker.first.path)));
        final info = SongInfo.fromJson(j as Map<String, dynamic>);
        final files = [...e.value]..sort((a, b) => a.path.compareTo(b.path));
        out.add(LibrarySong(
          info: info,
          bytes: files.fold(0, (s, f) => s + f.size),
          version: sha256.convert(utf8.encode(files.map((f) => '${f.path}:${f.hash}').join(';'))).toString().substring(0, 16),
        ));
      } on FormatException {
        continue; // dados ilegíveis: a música não aparece como pronta
      }
    }
    out.sort((a, b) => a.info.title.toLowerCase().compareTo(b.info.title.toLowerCase()));
    return out;
  }

  @override
  Future<void> download(String songId, String dest, {Progress? onProgress}) async {
    final folders = _byFolder(await _listAll());
    String? folder;
    for (final e in folders.entries) {
      final marker = e.value.where((f) => p.posix.basename(f.path) == kSongInfoName && p.posix.dirname(f.path) == '/${e.key}');
      if (marker.isEmpty) continue;
      try {
        final j = jsonDecode(utf8.decode(await _downloadBytes(marker.first.path))) as Map<String, dynamic>;
        if (j['id'] == songId) {
          folder = e.key;
          break;
        }
      } on FormatException {
        continue;
      }
    }
    if (folder == null) throw DropboxException('A música não está mais na biblioteca.');
    // Só o que o manifesto da música usa (versões antigas subiam os originais também).
    final dir = folder; // sem nulo, para valer dentro dos fechamentos
    var remote = folders[dir]!;
    final man = remote.where((f) => f.path == '/$dir/$kManifestName');
    if (man.isNotEmpty) {
      final keep = publishedPaths(utf8.decode(await _downloadBytes(man.first.path)));
      if (keep != null) remote = remote.where((f) => keep.contains(f.path.substring(dir.length + 2))).toList();
    }
    final files = [...remote]..sort((a, b) {
        final ai = p.posix.basename(a.path) == kSongInfoName ? 1 : 0;
        final bi = p.posix.basename(b.path) == kSongInfoName ? 1 : 0;
        return ai != bi ? ai - bi : a.path.compareTo(b.path);
      });
    final total = files.fold<int>(0, (s, f) => s + f.size);
    var done = 0;
    // Espaço livre não é checado aqui (dart:io não informa): quem chama avisa antes (R15/R18).
    for (final f in files) {
      final rel = f.path.substring(folder.length + 2);
      final dst = File(p.join(dest, p.joinAll(rel.split('/'))));
      dst.parent.createSync(recursive: true);
      if (dst.existsSync() && f.hash.isNotEmpty && await dropboxContentHash(dst) == f.hash) {
        done += f.size;
        onProgress?.call(done, total);
        continue; // já veio, igual ao do Dropbox
      }
      done += await _fetch(f, dst, (n) => onProgress?.call(done + n, total));
      onProgress?.call(done, total);
    }
  }

  /// Baixa um arquivo para `.part`, retomando por Range, confere o hash e só então renomeia.
  Future<int> _fetch(_Remote f, File dst, void Function(int) progress) async {
    final part = File('${dst.path}.part');
    for (var round = 0; round < 2; round++) {
      var have = part.existsSync() ? part.lengthSync() : 0;
      if (have > f.size) {
        part.deleteSync();
        have = 0;
      }
      if (have < f.size) {
        final res = await _send((t) async {
          final r = await _http.postUrl(Uri.parse('${_ep.content}/2/files/download'));
          r.headers.set('authorization', 'Bearer $t');
          r.headers.set('dropbox-api-arg', dropboxArg({'path': f.path}));
          if (have > 0) r.headers.set('range', 'bytes=$have-');
          return r;
        });
        if (res.statusCode != 200 && res.statusCode != 206) {
          final t = await utf8.decodeStream(res);
          throw DropboxException(_explain(res.statusCode, t), status: res.statusCode);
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
      if (part.lengthSync() == f.size && (f.hash.isEmpty || await dropboxContentHash(part) == f.hash)) {
        part.renameSync(dst.path);
        return f.size;
      }
      part.deleteSync(); // arquivo corrompido ou mudou durante o download: baixa de novo
    }
    throw DropboxException('O arquivo ${p.posix.basename(f.path)} chegou diferente do Dropbox. Tente de novo.');
  }

  @override
  Future<void> upload(String folder, {Progress? onProgress}) async {
    final info = readSongInfo(folder);
    if (info == null) throw DropboxException('A pasta não tem $kSongInfoName. Preencha os "Dados da música" antes.');
    final name = p.basename(folder);
    final remote = (_byFolder(await _listAll())[name] ?? const <_Remote>[]);
    final remoteHash = {for (final r in remote) r.path.substring(name.length + 2): r.hash};
    final published = localPublishedFiles(folder);
    if (published == null) throw DropboxException('A música ainda não foi montada no app (sem manifesto). Abra-a na Montagem antes.');
    final files = published.toList()
      ..sort((a, b) {
        final ai = p.basename(a.path) == kSongInfoName ? 1 : 0;
        final bi = p.basename(b.path) == kSongInfoName ? 1 : 0;
        return ai != bi ? ai - bi : a.path.compareTo(b.path);
      });
    final total = files.fold<int>(0, (s, f) => s + f.lengthSync());
    var done = 0;
    for (final f in files) {
      final rel = p.relative(f.path, from: folder).replaceAll('\\', '/');
      final size = f.lengthSync();
      final isInfo = rel == kSongInfoName;
      if (!isInfo && remoteHash[rel] == await dropboxContentHash(f)) {
        done += size; // já está lá igual: não sobe de novo (retoma envio interrompido)
        onProgress?.call(done, total);
        continue;
      }
      await _put('/$name/$rel', f, size, (n) => onProgress?.call(done + n, total));
      done += size;
      onProgress?.call(done, total);
    }
  }

  Future<void> _put(String path, File f, int size, void Function(int) progress) async {
    final commit = {'path': path, 'mode': 'overwrite', 'mute': true};
    if (size <= _kChunk) {
      final bytes = f.readAsBytesSync();
      final res = await _send((t) async {
        final r = await _http.postUrl(Uri.parse('${_ep.content}/2/files/upload'));
        r.headers.set('authorization', 'Bearer $t');
        r.headers.set('dropbox-api-arg', dropboxArg(commit));
        r.headers.contentType = ContentType('application', 'octet-stream');
        r.add(bytes);
        return r;
      });
      final t = await utf8.decodeStream(res);
      if (res.statusCode != 200) throw DropboxException(_explain(res.statusCode, t), status: res.statusCode);
      progress(size);
      return;
    }
    final raf = f.openSync();
    try {
      String? session;
      var offset = 0;
      while (true) {
        final n = (size - offset) < _kChunk ? size - offset : _kChunk;
        raf.setPositionSync(offset);
        final chunk = raf.readSync(n);
        final last = offset + n >= size;
        final String route;
        final Map<String, dynamic> arg;
        if (session == null) {
          route = 'upload_session/start';
          arg = {'close': false};
        } else if (!last) {
          route = 'upload_session/append_v2';
          arg = {'cursor': {'session_id': session, 'offset': offset}, 'close': false};
        } else {
          route = 'upload_session/finish';
          arg = {'cursor': {'session_id': session, 'offset': offset}, 'commit': commit};
        }
        final res = await _send((t) async {
          final r = await _http.postUrl(Uri.parse('${_ep.content}/2/files/$route'));
          r.headers.set('authorization', 'Bearer $t');
          r.headers.set('dropbox-api-arg', dropboxArg(arg));
          r.headers.contentType = ContentType('application', 'octet-stream');
          r.add(chunk);
          return r;
        });
        final t = await utf8.decodeStream(res);
        if (res.statusCode != 200) throw DropboxException(_explain(res.statusCode, t), status: res.statusCode);
        if (session == null) {
          session = (jsonDecode(t) as Map<String, dynamic>)['session_id'] as String;
          // a primeira chamada já mandou o primeiro bloco; só passa por aqui arquivo de mais de um bloco
          offset += n;
          progress(offset);
          continue;
        }
        offset += n;
        progress(offset);
        if (last) return;
      }
    } finally {
      raf.closeSync();
    }
  }
}
