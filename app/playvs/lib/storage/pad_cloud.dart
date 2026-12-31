// Spec 0018, parte 2: pads na nuvem. Os pads que o usuário carrega (`dados/pads/*.wav`) sobem em FLAC
// de 24 bits para a coleção própria `/api/pads` (separada das músicas, só da conta dele) e, em outro
// aparelho, voltam a `dados/pads/` como WAV de 48 kHz. Nada de internet durante o show: tudo isto roda
// fora do palco, e sem conta ou sem rede o app toca com o que já está no disco.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:path/path.dart' as p;

import '../engine/engine.dart';
import '../model/pad_click.dart';
import 'cloud_storage.dart' show runConvertJobs;
import 'library_files.dart' show dropboxContentHash;
import 'site_session.dart';

class PadCloudResult {
  int uploaded = 0, downloaded = 0, removed = 0;
  final List<String> problems = [];
}

/// Andamento do download dos pads da nuvem, para a janela de progresso e para o app dizer "baixando" em
/// vez de "não existe" quando o pad ainda não chegou. Um só trabalho por vez ([run]).
class PadSyncState extends ChangeNotifier {
  bool running = false;
  int total = 0, done = 0;
  String? current;

  /// Nomes ainda por baixar (`Conjunto [D]`).
  final Set<String> pending = {};

  /// Nomes que não baixaram nesta rodada (sem rede, arquivo ruim...).
  final List<String> failed = [];
  String? error;

  /// A pessoa fechou a janela: o download segue ao fundo.
  bool hidden = false;

  static final RegExp _setRe = RegExp(r'^(.*) \[([A-G][#b]?)\]$');

  bool get active => running && total > 0;

  /// A janela aparece enquanto baixa, ou com falhas, até ser fechada.
  bool get visible => !hidden && (active || failed.isNotEmpty);

  bool isPending(String name) => pending.contains(name);

  /// Conjuntos com algum tom ainda por baixar.
  Set<String> get pendingSets => {for (final n in pending) if (_setRe.firstMatch(n) != null) _setRe.firstMatch(n)!.group(1)!};

  /// Tons do conjunto [set] ainda por baixar.
  Set<String> pendingKeysOf(String set) => {
        for (final n in pending)
          if (_setRe.firstMatch(n)?.group(1) == set) _setRe.firstMatch(n)!.group(2)!,
      };

  Future<PadCloudResult>? _job;

  /// Roda [cloud] (sincronização); se já há uma rodando, devolve a mesma.
  Future<PadCloudResult> run(PadCloud cloud) {
    final j = _job ??= cloud.sync(state: this).whenComplete(() {
      _job = null;
      running = false;
      current = null;
      notifyListeners();
    });
    return j;
  }

  void _begin(List<String> names) {
    running = true;
    total = names.length;
    done = 0;
    current = null;
    pending
      ..clear()
      ..addAll(names);
    failed.clear();
    error = null;
    hidden = false;
    notifyListeners();
  }

  void _start(String name) {
    current = name;
    notifyListeners();
  }

  void _finish(String name, {required bool ok}) {
    pending.remove(name);
    if (ok) {
      done++;
    } else {
      failed.add(name);
    }
    notifyListeners();
  }

  void _fail(String message) {
    error = message;
    notifyListeners();
  }

  void hide() {
    hidden = true;
    notifyListeners();
  }
}

class PadCloud {
  PadCloud(this.session, this.engine, this.dataDir);
  final SiteSession session;
  final Engine engine;
  final String dataDir;

  File get _state => File(p.join(padsDir(dataDir), 'nuvem.json'));
  String get _tmp => p.join(dataDir, 'pad-nuvem-tmp');

  /// Nome do pad -> id na nuvem, dos que este aparelho já sincronizou. Sem isso não dá para saber se um
  /// pad sumiu da nuvem (apagar aqui) ou se ainda nunca foi enviado (enviar).
  Map<String, String> _known() {
    try {
      final j = jsonDecode(_state.readAsStringSync());
      return {for (final e in ((j as Map)['ids'] as Map).entries) e.key as String: e.value as String};
    } catch (_) {
      return {};
    }
  }

  void _saveKnown(Map<String, String> k) {
    Directory(padsDir(dataDir)).createSync(recursive: true);
    _state.writeAsStringSync(jsonEncode({'ids': k}));
  }

  static final RegExp _setRe = RegExp(r'^(.*) \[([A-G][#b]?)\]$');

  /// Deixa o aparelho e a nuvem iguais. Erros de rede não estouram: voltam em `problems`.
  Future<PadCloudResult> sync({PadSyncState? state}) async {
    final res = PadCloudResult();
    if (!session.signedIn) {
      res.problems.add('Sem conta do site: os pads ficam só neste aparelho.');
      return res;
    }
    try {
      final remote = <String, Map<String, dynamic>>{
        for (final x in ((await session.getJson('/api/pads'))['pads'] as List? ?? const []))
          if ((x as Map)['ready'] == true) x['name'] as String: x as Map<String, dynamic>,
      };
      final known = _known();
      final local = {for (final x in listUserPads(dataDir)) x.name: x};
      // 1) Apagado em outro aparelho: sai daqui também.
      for (final name in [for (final n in local.keys) if (known.containsKey(n) && !remote.containsKey(n)) n]) {
        deleteUserPad(local.remove(name)!);
        known.remove(name);
        res.removed++;
      }
      // 2) Da nuvem e ainda não aqui: baixa (com o andamento visível).
      state?._begin([for (final n in remote.keys) if (!local.containsKey(n)) n]);
      for (final e in remote.entries) {
        if (local.containsKey(e.key)) {
          known[e.key] = e.value['id'] as String;
          continue;
        }
        state?._start(e.key);
        try {
          await _download(e.value);
          known[e.key] = e.value['id'] as String;
          res.downloaded++;
          state?._finish(e.key, ok: true);
        } catch (err) {
          res.problems.add('${e.key}: ${_friendly(err)}');
          state?._finish(e.key, ok: false);
        }
      }
      // 3) Daqui e ainda não na nuvem: envia.
      for (final x in local.values) {
        if (remote.containsKey(x.name)) continue;
        try {
          known[x.name] = await _upload(x);
          res.uploaded++;
        } catch (err) {
          res.problems.add('${x.name}: $err');
        }
      }
      _saveKnown(known);
    } on SiteException catch (e) {
      res.problems.add(e.message);
      state?._fail(e.message);
    } on SocketException {
      res.problems.add('Sem conexão com o site.');
      state?._fail('Sem conexão com o site.');
    } finally {
      _cleanTmp();
    }
    return res;
  }

  /// Apagou o pad [name] neste aparelho: apaga na nuvem também (o outro aparelho apaga no próximo sync).
  Future<void> remove(String name) async {
    final known = _known();
    final id = known.remove(name);
    if (id == null || !session.signedIn) return;
    try {
      await session.sendJson('DELETE', '/api/pads/${Uri.encodeComponent(id)}');
    } on SiteException catch (e) {
      if (e.status != 404) rethrow;
    }
    _saveKnown(known);
  }

  Future<String> _upload(UserPad pad) async {
    final dir = Directory(_tmp)..createSync(recursive: true);
    final flac = File(p.join(dir.path, '${pad.name.hashCode.toUnsigned(32)}.flac'));
    final errors = await runConvertJobs(engine, [(pad.path, flac.path)]);
    if (errors.isNotEmpty) throw SiteException('não consegui comprimir para FLAC: ${errors.join('; ')}');
    final m = _setRe.firstMatch(pad.name);
    final r = await session.sendJson('POST', '/api/pads', {
      'name': pad.name,
      if (m != null) 'set': m.group(1),
      if (m != null) 'key': m.group(2),
      'size': flac.lengthSync(),
    });
    final id = (r['pad'] as Map<String, dynamic>)['id'] as String;
    await session.postFile(r['uploadUrl'] as String, flac);
    await session.sendJson('POST', '/api/pads/$id/confirm');
    return id;
  }

  /// Texto curto para a pessoa: queda de rede vira "sem conexão".
  static String _friendly(Object err) {
    if (err is SocketException || err is HttpException || err is HandshakeException) return 'sem conexão (a internet caiu?)';
    return err is SiteException ? err.message : '$err';
  }

  Future<void> _download(Map<String, dynamic> pad) async {
    final dir = Directory(_tmp)..createSync(recursive: true);
    final id = pad['id'] as String;
    final flac = File(p.join(dir.path, '$id.flac'));
    final url = (await session.getJson('/api/pads/${Uri.encodeComponent(id)}/download'))['url'] as String;
    final res = await session.openDownload(url);
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw SiteException('o armazenamento respondeu ${res.statusCode}');
    }
    final sink = flac.openWrite();
    await sink.addStream(res);
    await sink.close();
    final hash = (pad['contentHash'] as String?) ?? '';
    if (flac.lengthSync() != pad['size'] || (hash.isNotEmpty && await dropboxContentHash(flac) != hash)) {
      throw SiteException('chegou diferente do site; tente de novo');
    }
    final wav = File(p.join(dir.path, '$id.wav'));
    final errors = await runConvertJobs(engine, [(flac.path, wav.path)]);
    if (errors.isNotEmpty) throw SiteException('não consegui converter: ${errors.join('; ')}');
    Directory(padsDir(dataDir)).createSync(recursive: true);
    wav.renameSync(p.join(padsDir(dataDir), '${pad['name']}.wav'));
  }

  void _cleanTmp() {
    try {
      Directory(_tmp).deleteSync(recursive: true);
    } catch (_) {}
  }
}
