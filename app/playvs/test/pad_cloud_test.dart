// Spec 0018 (pads na nuvem): enviar, baixar e apagar pads contra um servidor falso do site.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'helpers.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/engine/fake_engine.dart';
import 'package:playvs/model/pad_click.dart';
import 'package:playvs/storage/library_files.dart' show dropboxContentHash;
import 'package:playvs/storage/pad_cloud.dart';
import 'package:playvs/storage/secret_box.dart';
import 'package:playvs/storage/site_session.dart';

/// Servidor falso de /api/pads: guarda o que o app envia e devolve o que tem.
class FakePads {
  late HttpServer server;
  final pads = <String, Map<String, dynamic>>{}; // id -> {name,set,key,size,ready,hash}
  final bytes = <String, List<int>>{}; // id -> arquivo
  final log = <String>[];
  String get base => 'http://localhost:${server.port}';
  int _n = 0;
  Future<void>? gate; // segura os downloads até completar
  bool drop = false; // derruba a conexão no meio do download

  Future<void> start() async {
    server = await HttpServer.bind('localhost', 0);
    server.listen((r) async {
      final raw = await r.fold<List<int>>([], (a, b) => a..addAll(b));
      final path = r.uri.path;
      log.add('${r.method} $path');
      void json(Object o, [int status = 200]) {
        r.response.statusCode = status;
        r.response.headers.contentType = ContentType.json;
        r.response.write(jsonEncode(o));
        r.response.close();
      }

      if (path == '/api/login') return json({'token': 'tok1', 'usuario': {'email': 'a@ex.com', 'nome': 'A'}});
      if (path.startsWith('/files/')) {
        if (gate != null) await gate;
        if (drop) {
          // Manda o começo da resposta e derruba a conexão: a internet caiu no meio.
          final sock = await r.response.detachSocket(writeHeaders: false);
          sock.add(utf8.encode('HTTP/1.1 200 OK\r\ncontent-length: 100000\r\n\r\nabc'));
          await sock.flush();
          sock.destroy();
          return;
        }
        r.response.add(bytes[path.substring(7)]!);
        return r.response.close();
      }
      if (path.startsWith('/upload/')) {
        bytes[path.substring(8)] = raw;
        return json({'ok': true});
      }
      if (r.headers.value('authorization') != 'Bearer tok1') return json({'error': 'nao_autenticado'}, 401);
      if (path == '/api/pads' && r.method == 'GET') return json({'pads': pads.values.toList()});
      if (path == '/api/pads' && r.method == 'POST') {
        final b = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
        final id = 'pad${++_n}';
        pads[id] = {'id': id, 'name': b['name'], 'set': b['set'] ?? '', 'key': b['key'] ?? '', 'size': b['size'], 'ready': false, 'contentHash': null};
        return json({'pad': pads[id], 'uploadUrl': '$base/upload/$id'}, 201);
      }
      final m = RegExp(r'^/api/pads/([^/]+)(?:/(confirm|download))?$').firstMatch(path);
      if (m != null) {
        final id = m.group(1)!;
        if (!pads.containsKey(id)) return json({'error': 'nao_encontrado'}, 404);
        if (m.group(2) == 'confirm') {
          pads[id]!['ready'] = true;
          pads[id]!['contentHash'] = await dropboxContentHash((File(p.join(Directory.systemTemp.path, 'x-$id'))..writeAsBytesSync(bytes[id]!)));
          return json({'pad': pads[id]});
        }
        if (m.group(2) == 'download') return json({'url': '$base/files/$id'});
        if (r.method == 'DELETE') {
          pads.remove(id);
          bytes.remove(id);
          return json({'ok': true});
        }
      }
      json({'error': 'not_found'}, 404);
    });
  }

  Future<void> stop() => server.close(force: true);
}

Uint8List _wav(double v) => wavFloat32(Float32List(48000)..fillRange(0, 48000, v));

void main() {
  late Directory tmp;
  late FakePads site;
  late SiteSession session;
  late FakeEngine engine;
  late String data;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('playvs-padcloud-');
    data = p.join(tmp.path, 'data');
    site = FakePads();
    await site.start();
    session = SiteSession(SiteTokenStore(data, box: PlainSecretBox()), api: site.base);
    await session.signIn('a@ex.com', 'x');
    engine = FakeEngine()..folders['x'] = [];
  });
  tearDown(() async {
    await site.stop();
    tmp.deleteSync(recursive: true);
  });

  PadCloud cloud() => PadCloud(session, engine, data);
  Future<UserPad> local(String name, double v) async {
    final f = File(p.join(padsDir(data), '$name.wav'))..createSync(recursive: true);
    f.writeAsBytesSync(_wav(v));
    return UserPad(name, f.path);
  }

  test('pad carregado sobe em FLAC, com conjunto e tom, e fica pronto na nuvem', () async {
    await local('Solara Pads [D]', 0.1);
    final r = await cloud().sync();
    expect(r.uploaded, 1);
    final pad = site.pads.values.single;
    expect(pad['name'], 'Solara Pads [D]');
    expect(pad['set'], 'Solara Pads');
    expect(pad['key'], 'D');
    expect(pad['ready'], isTrue);
    expect(engine.convertJobs.single.$2, endsWith('.flac'));
    // segunda sincronização não envia de novo
    expect((await cloud().sync()).uploaded, 0);
    expect(site.pads, hasLength(1));
  });

  test('pad da nuvem que não está neste aparelho é baixado e vira WAV em dados/pads', () async {
    final local1 = await local('Outro [E]', 0.2);
    await cloud().sync(); // sobe
    File(local1.path).deleteSync(); // "outro aparelho": não tem o arquivo
    File(p.join(padsDir(data), 'nuvem.json')).deleteSync();
    final r = await cloud().sync();
    expect(r.downloaded, 1);
    expect(File(p.join(padsDir(data), 'Outro [E].wav')).existsSync(), isTrue);
    expect(listUserPads(data).map((x) => x.name), ['Outro [E]']);
  });

  test('apagar na nuvem apaga neste aparelho; apagar aqui apaga na nuvem', () async {
    final a = await local('A [C]', 0.1);
    await local('B [C]', 0.1);
    await cloud().sync();
    expect(site.pads, hasLength(2));
    // apagado em outro aparelho
    site.pads.removeWhere((_, v) => v['name'] == 'A [C]');
    final r = await cloud().sync();
    expect(r.removed, 1);
    expect(File(a.path).existsSync(), isFalse);
    // apagado aqui
    await cloud().remove('B [C]');
    deleteUserPad(listUserPads(data).single);
    expect(site.pads, isEmpty);
    expect(listUserPads(data), isEmpty);
  });

  test('sem conta ou sem rede: não faz nada e o pad local continua', () async {
    final pad = await local('Z [G]', 0.1);
    await session.signOut();
    final r = await cloud().sync();
    expect(r.uploaded + r.downloaded + r.removed, 0);
    expect(File(pad.path).existsSync(), isTrue);
    expect(r.problems, isNotEmpty);
  });

  test('pad corrompido no caminho não entra: o hash confere antes de converter', () async {
    await local('C [A]', 0.3);
    await cloud().sync();
    File(p.join(padsDir(data), 'C [A].wav')).deleteSync();
    File(p.join(padsDir(data), 'nuvem.json')).deleteSync();
    site.bytes.updateAll((_, b) => [...b]..[0] ^= 1);
    final r = await cloud().sync();
    expect(r.downloaded, 0);
    expect(r.problems.single, contains('C [A]'));
    expect(listUserPads(data), isEmpty);
  });

  test('janela de progresso: conta os pads que chegam e termina zerado', () async {
    await local('A [C]', 0.1);
    await local('B [C]', 0.2);
    await cloud().sync();
    for (final f in listUserPads(data)) {
      deleteUserPad(f);
    }
    File(p.join(padsDir(data), 'nuvem.json')).deleteSync();
    final state = PadSyncState();
    final seen = <String>[];
    state.addListener(() => seen.add('${state.done}/${state.total}:${state.pending.length}'));
    await state.run(cloud());
    expect(seen.first, '0/2:2'); // começou sabendo quantos faltam
    expect(seen, contains('1/2:1'));
    expect(state.done, 2);
    expect(state.pending, isEmpty);
    expect(state.running, isFalse);
    expect(state.failed, isEmpty);
    expect(state.visible, isFalse);
  });

  test('a internet cai no meio do download: avisa quantos faltam, os que chegaram ficam e dá para tentar de novo', () async {
    await local('A [C]', 0.1);
    await cloud().sync();
    File(p.join(padsDir(data), 'A [C].wav')).deleteSync();
    File(p.join(padsDir(data), 'nuvem.json')).deleteSync();
    site.drop = true;
    final state = PadSyncState();
    final r = await state.run(cloud());
    expect(r.downloaded, 0);
    expect(state.failed, ['A [C]']);
    expect(state.visible, isTrue); // a janela fica com o aviso até fechar
    expect(r.problems.single, contains('sem conexão'));
    expect(listUserPads(data), isEmpty); // nada pela metade
    state.hide();
    expect(state.visible, isFalse);
    site.drop = false;
    await state.run(cloud());
    expect(listUserPads(data).map((x) => x.name), ['A [C]']);
    expect(state.failed, isEmpty);
  });

  test('pad ainda baixando aparece como "baixando" e liga sozinho quando chega, em vez de "não existe"', () async {
    final rig = makeRig(songs: 1, seconds: 60);
    addTearDown(rig.dispose);
    await rig.c.openDevice();
    rig.c.loadChartText(rig.c.songAt(0)!, 'tom: D\nbpm: 60\ncompasso: 4/4\ninicio: 0\n[Verso]\n| D | G |\n');
    // a nuvem tem o conjunto Solara no tom D; este aparelho (a pasta de dados do rig) ainda não
    final dir = rig.c.store.dir;
    final src = Directory(p.join(dir, 'pads'))..createSync(recursive: true);
    File(p.join(src.path, 'Solara [D].wav')).writeAsBytesSync(_wav(0.1));
    final up = SiteSession(SiteTokenStore(p.join(tmp.path, 'up'), box: PlainSecretBox()), api: site.base);
    await up.signIn('a@ex.com', 'x');
    await PadCloud(up, engine, dir).sync();
    File(p.join(src.path, 'Solara [D].wav')).deleteSync();
    File(p.join(src.path, 'nuvem.json')).deleteSync();

    final gate = Completer<void>();
    site.gate = gate.future;
    final run = rig.c.padSync.run(PadCloud(up, engine, dir));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final lib = rig.c.padLayers.libraries().singleWhere((l) => l.id == 'set:Solara');
    expect(lib.downloading, isTrue);
    await rig.c.padLayers.toggle('set:Solara');
    expect(rig.c.padLayers.note, contains('ainda está baixando'));
    expect(rig.engine.padOn[0], isFalse);
    gate.complete();
    await run;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(rig.engine.padOn[0], isTrue); // chegou: ligou sozinho
    expect(rig.c.padLayers.note, isNull);
  });
}
