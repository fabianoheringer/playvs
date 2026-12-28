// Biblioteca única na nuvem (spec 0012, E6): as músicas ficam no site PlayTracks; o app lista, baixa
// (cache local, para tocar sem internet) e envia as que o usuário adiciona pelo computador. O áudio
// baixado é convertido para o padrão do motor na importação e o original é descartado.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:path/path.dart' as p;

import '../model/importer.dart' show kChartName, kConvertedDir, kManifestName;
import '../model/song_info.dart';
import 'library_files.dart';
import 'library_storage.dart';
import 'site_session.dart';

/// Estado do cache de uma música baixada: o que veio do site (nome e hash do arquivo original) e se
/// já foi importado (convertido) no app. Sem isso, o original apagado faria baixar tudo de novo.
const String kSiteSyncName = 'playvs-site-sync.json';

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
    await sync(songId, dest, onProgress: onProgress);
  }

  /// Resultado da última [sync] para a cifra: `pulled` (veio da nuvem), `conflict` (mudou nos dois
  /// lados; a local ficou) ou `none`.
  ChartSync lastChart = ChartSync.inSync;

  Map<String, dynamic>? _readSync(String dest) {
    try {
      final j = jsonDecode(File(p.join(dest, kSiteSyncName)).readAsStringSync());
      return j is Map<String, dynamic> ? j : null;
    } catch (_) {
      return null;
    }
  }

  void _writeSync(String dest, Map<String, String> files, bool imported) {
    final old = _readSync(dest);
    File(p.join(dest, kSiteSyncName)).writeAsStringSync(jsonEncode({
      'files': files,
      'imported': imported,
      if (old?['chartRev'] != null) 'chartRev': old!['chartRev'],
      if (old?['chartHash'] != null) 'chartHash': old!['chartHash'],
    }));
  }

  /// Depois de importar (converter) a pasta no app: o cache está em dia e não precisa baixar de novo.
  void markImported(String dest) {
    final st = _readSync(dest);
    if (st == null) return;
    _writeSync(dest, {for (final e in (st['files'] as Map).entries) e.key as String: e.value as String}, true);
  }

  /// Deixa a pasta [dest] igual à música no site. Devolve `false` se nada mudou desde a última
  /// importação (não precisa importar de novo) e `true` se baixou algo (importar, convertendo).
  /// Se o site mudou, o áudio antigo do cache é apagado e tudo vem de novo: simples e sempre correto.
  Future<bool> sync(String songId, String dest, {Progress? onProgress, CancelToken? cancel}) async {
    final j = await session.getJson('/api/songs/${Uri.encodeComponent(songId)}/bundle');
    final files = [for (final f in (j['files'] as List? ?? const [])) f as Map<String, dynamic>];
    if (files.isEmpty) throw SiteException('A música não tem arquivos prontos no site.');
    final remote = {for (final f in files) f['name'] as String: (f['contentHash'] ?? '') as String};
    final old = _readSync(dest);
    // A cifra (seções, acordes, letras) vem junto: só substitui a local se ela não mudou desde a última sincronização.
    Directory(dest).createSync(recursive: true);
    final cj = j['chart'];
    lastChart = cj is Map<String, dynamic> ? _pullChart(dest, (cj['rev'] as num).toInt(), (cj['text'] ?? '') as String) : ChartSync.inSync;
    final oldFiles = {for (final e in ((old?['files'] as Map?) ?? const {}).entries) e.key as String: e.value as String};
    final same = oldFiles.length == remote.length && remote.entries.every((e) => oldFiles[e.key] == e.value);
    if (old != null && old['imported'] == true && same && File(p.join(dest, kSongInfoName)).existsSync()) return false;

    Directory(dest).createSync(recursive: true);
    if (!same) {
      // O site mudou (ou é a primeira vez): recomeça o áudio do cache. Cifra e mix não são tocadas.
      for (final n in oldFiles.keys) {
        final f = File(p.join(dest, n));
        if (f.existsSync()) f.deleteSync();
      }
      final conv = Directory(p.join(dest, kConvertedDir));
      if (conv.existsSync()) conv.deleteSync(recursive: true);
      final m = File(p.join(dest, kManifestName));
      if (m.existsSync()) m.deleteSync(); // o importador refaz o manifesto
    }
    final total = files.fold<int>(0, (s, f) => s + (f['size'] as num).toInt());
    var done = 0;
    for (final f in files) {
      cancel?.check();
      final name = f['name'] as String;
      final size = (f['size'] as num).toInt();
      final hash = (f['contentHash'] ?? '') as String;
      // O nome vem do servidor, mas é o app que decide onde grava: nada de sair da pasta.
      if (name != p.basename(name) || name.isEmpty || name.startsWith('.')) throw SiteException('Nome de arquivo inválido: $name');
      final dst = File(p.join(dest, name));
      if (dst.existsSync() && dst.lengthSync() == size && (hash.isEmpty || await dropboxContentHash(dst) == hash)) {
        done += size;
        onProgress?.call(done, total);
        continue; // viagem interrompida: o que já veio igual não repete
      }
      await _fetch(f['url'] as String, dst, size, hash, (n) => onProgress?.call(done + n, total), cancel);
      done += size;
      onProgress?.call(done, total);
    }
    _writeRoles(dest, files);
    final info = SongInfo.fromJson((j['song'] ?? {}) as Map<String, dynamic>);
    writeSongInfo(dest, info, now: info.updatedAt);
    _writeSync(dest, remote, false);
    return true;
  }

  Future<void> _fetch(String url, File dst, int size, String hash, void Function(int) progress, CancelToken? cancel) async {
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
            cancel?.check();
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
  /// site vira o papel, para o click e a guia irem para o bus certo.
  void _writeRoles(String dest, List<Map<String, dynamic>> files) {
    final stems = <Map<String, dynamic>>[];
    for (final x in files) {
      final name = x['name'] as String;
      final role = switch (x['kind']) {
        'click' => 'click',
        'guia' => 'guide',
        _ => ((x['label'] ?? '') as String).trim().isNotEmpty ? (x['label'] as String).trim().toLowerCase() : p.basenameWithoutExtension(name).toLowerCase(),
      };
      stems.add({'file': name, 'role': role});
    }
    File(p.join(dest, 'poc-manifest.json')).writeAsStringSync(const JsonEncoder.withIndent('  ').convert({'stems': stems}));
  }

  // ------------------------------------------------------------------ cifra (seções, acordes, letras)
  static String _hash(String t) => sha256.convert(utf8.encode(t)).toString();

  File _chartFile(String folder) => File(p.join(folder, kChartName));

  String? _readChart(String folder) {
    final f = _chartFile(folder);
    return f.existsSync() ? f.readAsStringSync() : null;
  }

  void _saveChartState(String folder, int rev, String text) {
    final st = _readSync(folder) ?? {'files': <String, dynamic>{}, 'imported': false};
    st['chartRev'] = rev;
    st['chartHash'] = _hash(text);
    File(p.join(folder, kSiteSyncName)).writeAsStringSync(jsonEncode(st));
  }

  /// Compara a cifra local com a da nuvem desde a última sincronização: só a nuvem mudou → baixa;
  /// só a local → o envio fica para [pushChart]; os dois → conflito (nada é sobrescrito).
  ChartSync _pullChart(String folder, int cloudRev, String cloudText) {
    final st = _readSync(folder);
    final knownRev = (st?['chartRev'] as num?)?.toInt() ?? 0;
    final knownHash = st?['chartHash'] as String?;
    final local = _readChart(folder);
    final localChanged = local != null && local.isNotEmpty && _hash(local) != knownHash;
    if (cloudRev <= knownRev || cloudText.isEmpty) return localChanged ? ChartSync.pushNeeded : ChartSync.inSync;
    if (localChanged) return ChartSync.conflict;
    _chartFile(folder).writeAsStringSync(cloudText);
    _saveChartState(folder, cloudRev, cloudText);
    return ChartSync.pulled;
  }

  /// Salvar na Montagem: a cifra da pasta vai para a nuvem e vale a que foi salva por último (a da
  /// web ou de outro aparelho é substituída, sem perguntar). Música só local: [ChartSync.notInCloud].
  Future<ChartSync> pushChart(String folder, String songId) async {
    final id = Uri.encodeComponent(songId);
    final text = _readChart(folder);
    if (text == null) return ChartSync.inSync;
    for (var tentativa = 0; tentativa < 3; tentativa++) {
      final int rev;
      try {
        rev = ((await session.getJson('/api/songs/$id/chart'))['rev'] as num).toInt();
      } on SiteException catch (e) {
        if (e.status == 404) return ChartSync.notInCloud;
        rethrow;
      }
      final r = await _push(folder, id, text, rev);
      if (r != ChartSync.conflict) return r; // conflito aqui é só alguém ter salvo entre as duas chamadas
    }
    throw SiteException('A cifra não parou de mudar na nuvem. Salve de novo.');
  }

  /// Ao abrir o app ou a Montagem, com internet: traz a cifra salva depois em outro aparelho (ou na
  /// web). Se a daqui tem um salvamento que ainda não subiu (salvo sem rede), ele não é perdido: vai
  /// para a nuvem. Música só local: [ChartSync.notInCloud].
  Future<ChartSync> refreshChart(String folder, String songId) async {
    final id = Uri.encodeComponent(songId);
    final Map<String, dynamic> cloud;
    try {
      cloud = await session.getJson('/api/songs/$id/chart');
    } on SiteException catch (e) {
      if (e.status == 404) return ChartSync.notInCloud;
      rethrow;
    }
    final rev = (cloud['rev'] as num).toInt();
    final r = _pullChart(folder, rev, (cloud['text'] ?? '') as String);
    if (r != ChartSync.pushNeeded && r != ChartSync.conflict) return r;
    return _push(folder, id, _readChart(folder)!, rev);
  }

  Future<ChartSync> _push(String folder, String encodedId, String text, int baseRev) async {
    try {
      final j = await session.sendJson('PUT', '/api/songs/$encodedId/chart', {'text': text, 'baseRev': baseRev});
      _saveChartState(folder, (j['rev'] as num).toInt(), text);
      return ChartSync.pushed;
    } on SiteException catch (e) {
      if (e.code == 'conflito') return ChartSync.conflict;
      rethrow;
    }
  }

  /// Envia a música da pasta [folder] (já importada: com `playvs-manifest.json` e `playvs-song.json`)
  /// para a conta: dados da música e os stems já no padrão 48 kHz. O que já está no site com o mesmo
  /// tamanho não é enviado de novo. Cifra e seções ainda não vão para o site.
  @override
  Future<void> upload(String folder, {Progress? onProgress, CancelToken? cancel}) async {
    final info = readSongInfo(folder);
    if (info == null) throw SiteException('A pasta não tem $kSongInfoName.');
    final mf = File(p.join(folder, kManifestName));
    if (!mf.existsSync()) throw SiteException('A música ainda não foi importada no app (sem manifesto).');
    final stems = <({File file, String name, String kind})>[];
    for (final s in (jsonDecode(mf.readAsStringSync())['stems'] as List)) {
      final m = s as Map<String, dynamic>;
      final f = File(p.join(folder, p.joinAll((m['file'] as String).replaceAll('\\', '/').split('/'))));
      if (!f.existsSync()) throw SiteException('Falta o arquivo ${m['file']} na pasta da música.');
      final kind = switch (m['role']) { 'click' => 'click', 'guide' => 'guia', _ => 'banda' };
      stems.add((file: f, name: p.basename(f.path), kind: kind));
    }
    if (stems.isEmpty) throw SiteException('A música não tem stems.');

    final fields = {
      'title': info.title, 'artist': info.artist, 'genre': info.genre, 'originalKey': info.originalKey,
      if (info.bpm != null) 'bpm': info.bpm, 'timeSignature': info.timeSignature,
      if (info.durationSeconds != null) 'durationSeconds': info.durationSeconds, 'language': info.language,
      'tags': info.tags, 'notes': info.notes,
    };
    final id = Uri.encodeComponent(info.id);
    try {
      await session.sendJson('POST', '/api/songs', {
        'id': info.id, ...fields,
        // Campo que o servidor ainda não conhece vai em `extra`, que ele guarda e devolve (spec 0014).
        'extra': {...info.extra, if (info.tempoChanges.isNotEmpty) 'tempoChanges': [for (final c in info.tempoChanges) c.toJson()]},
      });
    } on SiteException catch (e) {
      if (e.status != 409 || e.code == 'musica_duplicada') rethrow; // id já existe na conta: só completa o que falta
    }
    final existing = <String, Map<String, dynamic>>{
      for (final a in ((await session.getJson('/api/songs/$id/files'))['arquivos'] as List)) (a as Map<String, dynamic>)['name'] as String: a,
    };
    final total = stems.fold<int>(0, (s, x) => s + x.file.lengthSync());
    var done = 0;
    for (final s in stems) {
      cancel?.check();
      final size = s.file.lengthSync();
      final have = existing[s.name];
      if (have != null && have['ready'] == true && have['size'] == size) {
        done += size;
        onProgress?.call(done, total);
        continue;
      }
      if (have != null) await session.sendJson('DELETE', '/api/songs/$id/files/${have['id']}');
      final r = await session.sendJson('POST', '/api/songs/$id/files', {'name': s.name, 'size': size});
      final fid = (r['arquivo'] as Map<String, dynamic>)['id'] as String;
      await session.postFile(r['uploadUrl'] as String, s.file, onProgress: (n) => onProgress?.call(done + n, total), cancel: cancel);
      await session.sendJson('POST', '/api/songs/$id/files/$fid/confirm');
      if (s.kind != 'banda') await session.sendJson('PATCH', '/api/songs/$id/files/$fid', {'kind': s.kind});
      done += size;
      onProgress?.call(done, total);
    }
  }

  /// Depois dos stems, a cifra (seções, acordes e letras) também sobe, se a pasta tiver uma.
  Future<ChartSync> uploadWithChart(String folder, {Progress? onProgress, CancelToken? cancel}) async {
    await upload(folder, onProgress: onProgress, cancel: cancel);
    final info = readSongInfo(folder);
    if (info == null || _readChart(folder) == null) return ChartSync.inSync;
    return pushChart(folder, info.id);
  }
}

/// Estado da cifra depois de sincronizar.
enum ChartSync { inSync, pulled, pushed, conflict, pushNeeded, notInCloud }
