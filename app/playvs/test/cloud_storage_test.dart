// Spec 0012 (E6): conta do site e CloudStorage contra um servidor falso do site.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/song_info.dart';
import 'package:playvs/storage/cloud_storage.dart';
import 'package:playvs/storage/secret_box.dart';
import 'package:playvs/storage/site_session.dart';
import 'package:playvs/ui/site_dialog.dart';

String dbxHash(List<int> b) => sha256.convert(sha256.convert(b).bytes).toString(); // até 4 MB

class FakeSite {
  late HttpServer server;
  final files = <String, List<int>>{}; // nome -> bytes
  final kinds = <String, String>{};
  final log = <String>[];
  bool expired = false;
  String? corrupt; // nome cujo download chega adulterado
  String badName = '';
  final created = <Map<String, dynamic>>[]; // músicas criadas pelo app
  final uploaded = <String, List<int>>{}; // nome -> bytes recebidos
  final ready = <String>{};
  String get base => 'http://localhost:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind('localhost', 0);
    server.listen((r) async {
      final raw = await r.fold<List<int>>([], (a, b) => a..addAll(b));
      final body = utf8.decode(raw, allowMalformed: true);
      log.add('${r.method} ${r.uri.path}');
      void json(Object o, [int status = 200]) {
        r.response.statusCode = status;
        r.response.headers.contentType = ContentType.json;
        r.response.write(jsonEncode(o));
        r.response.close();
      }

      final path = r.uri.path;
      if (path == '/api/login') {
        final b = jsonDecode(body) as Map<String, dynamic>;
        if (b['senha'] != 'senha-correta') return json({'error': 'credenciais_invalidas'}, 401);
        return json({'token': 'tok1', 'usuario': {'email': b['email'], 'nome': 'Fabiano'}});
      }
      if (path.startsWith('/files/')) {
        final name = Uri.decodeComponent(path.substring(7));
        var bytes = files[name]!;
        if (corrupt == name) bytes = [...bytes]..[0] ^= 1;
        final range = r.headers.value('range');
        if (range != null) {
          final from = int.parse(range.substring(6, range.length - 1));
          r.response.statusCode = 206;
          r.response.add(bytes.sublist(from));
        } else {
          r.response.add(bytes);
        }
        return r.response.close();
      }
      if (path == '/api/logout') return json({'ok': true});
      if (path.startsWith('/upload/')) {
        uploaded[Uri.decodeComponent(path.substring(8))] = raw;
        return json({'ok': true});
      }
      if (expired || r.headers.value('authorization') != 'Bearer tok1') return json({'error': 'nao_autenticado'}, 401);
      if (path == '/api/songs' && r.method == 'POST') {
        created.add(jsonDecode(body) as Map<String, dynamic>);
        return json({'musica': {'id': (created.last['id'])}}, 201);
      }
      if (path == '/api/songs/novo/files' && r.method == 'GET') {
        return json({'arquivos': [for (final n in ready) {'id': 'f-$n', 'name': n, 'size': uploaded[n]!.length, 'ready': true}]});
      }
      if (path == '/api/songs/novo/files' && r.method == 'POST') {
        final b = jsonDecode(body) as Map<String, dynamic>;
        return json({'arquivo': {'id': 'f-${b['name']}'}, 'uploadUrl': '$base/upload/${Uri.encodeComponent(b['name'] as String)}'}, 201);
      }
      if (path.startsWith('/api/songs/novo/files/') && r.method == 'POST') {
        ready.add(Uri.decodeComponent(path.split('/')[5]).substring(2));
        return json({'ok': true});
      }
      if (path.startsWith('/api/songs/novo/files/') && r.method == 'PATCH') {
        kinds[Uri.decodeComponent(path.split('/')[5]).substring(2)] = (jsonDecode(body) as Map)['kind'] as String;
        return json({'ok': true});
      }
      if (path == '/api/songs') {
        return json({
          'musicas': [
            {'id': 'm1', 'title': 'Aleluia', 'artist': 'Coral', 'originalKey': 'G', 'bpm': 72, 'tags': [], 'updatedAt': '2026-12-26T10:00:00.000Z', 'createdAt': 'x', 'fileCount': files.length, 'totalBytes': 10},
            {'id': 'm2', 'title': 'Sem stems', 'tags': [], 'fileCount': 0, 'totalBytes': 0},
          ]
        });
      }
      if (path == '/api/songs/m1/bundle') {
        return json({
          'song': {'format': 1, 'id': 'm1', 'title': 'Aleluia', 'artist': 'Coral', 'originalKey': 'G', 'tags': [], 'updatedAt': '2026-12-26T10:00:00.000Z', 'ownerId': 'u1', 'license': 'x'},
          'files': [
            for (final e in files.entries)
              {
                'name': e.key == 'ok' ? badName : e.key,
                'size': e.value.length,
                'contentHash': dbxHash(e.value),
                'kind': kinds[e.key] ?? 'banda',
                'label': '',
                'url': '$base/files/${Uri.encodeComponent(e.key)}',
              }
          ]
        });
      }
      json({'error': 'not_found'}, 404);
    });
  }

  Future<void> stop() => server.close(force: true);
}

void main() {
  late Directory tmp;
  late FakeSite site;
  late SiteSession session;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('playvs-site-');
    site = FakeSite();
    await site.start();
    site.files['Bateria.wav'] = List.generate(300, (i) => i % 251);
    site.files['Click.wav'] = List.generate(200, (i) => i % 241);
    site.files['Voz guia.mp3'] = List.generate(100, (i) => i % 239);
    site.kinds['Click.wav'] = 'click';
    site.kinds['Voz guia.mp3'] = 'guia';
    session = SiteSession(SiteTokenStore(p.join(tmp.path, 'data'), box: PlainSecretBox()), api: site.base);
  });
  tearDown(() async {
    await site.stop();
    tmp.deleteSync(recursive: true);
  });

  group('SiteSession', () {
    test('entra, guarda o token e a próxima sessão já nasce entrada', () async {
      await session.signIn(' fabiano@ex.com ', 'senha-correta');
      expect(session.signedIn, isTrue);
      expect(session.email, 'fabiano@ex.com');
      final again = SiteSession(SiteTokenStore(p.join(tmp.path, 'data'), box: PlainSecretBox()), api: site.base);
      expect(again.signedIn, isTrue);
      // a senha não fica no disco
      final saved = File(p.join(tmp.path, 'data', 'site.dat')).readAsStringSync();
      expect(utf8.decode(base64Decode(saved)), isNot(contains('senha-correta')));
    });
    test('senha errada dá mensagem clara e não guarda nada', () async {
      await expectLater(session.signIn('a@ex.com', 'errada'), throwsA(isA<SiteException>().having((e) => e.message, 'message', 'E-mail ou senha incorretos.')));
      expect(session.signedIn, isFalse);
    });
    test('sem servidor: "Sem conexão"', () async {
      final off = SiteSession(SiteTokenStore(p.join(tmp.path, 'x'), box: PlainSecretBox()), api: 'http://localhost:1');
      await expectLater(off.signIn('a@ex.com', 'x'), throwsA(isA<SiteException>().having((e) => e.message, 'message', contains('Sem conexão'))));
    });
    test('sessão vencida (401) esquece o token e pede para entrar de novo', () async {
      await session.signIn('a@ex.com', 'senha-correta');
      site.expired = true;
      await expectLater(CloudStorage(session).listSongs(), throwsA(isA<SiteException>().having((e) => e.message, 'message', contains('Sessão vencida'))));
      expect(session.signedIn, isFalse);
      expect(File(p.join(tmp.path, 'data', 'site.dat')).existsSync(), isFalse);
    });
    test('sair apaga o token', () async {
      await session.signIn('a@ex.com', 'senha-correta');
      await session.signOut();
      expect(session.signedIn, isFalse);
      expect(site.log, contains('POST /api/logout'));
    });
  });

  group('CloudStorage', () {
    setUp(() => session.signIn('a@ex.com', 'senha-correta'));

    test('lista todas as músicas; as sem stems prontos vêm com 0 bytes', () async {
      final l = await CloudStorage(session).listSongs();
      expect(l.map((s) => s.info.title), ['Aleluia', 'Sem stems']);
      expect(l.first.info.originalKey, 'G');
      expect([l.first.bytes, l.last.bytes], [10, 0]);
    });

    test('baixa os arquivos conferidos, grava playvs-song.json e os papéis para o importador', () async {
      final dest = p.join(tmp.path, 'Aleluia');
      final prog = <int>[];
      await CloudStorage(session).download('m1', dest, onProgress: (d, t) => prog.add(d * 100 ~/ t));
      for (final e in site.files.entries) {
        expect(File(p.join(dest, e.key)).readAsBytesSync(), e.value);
      }
      expect(Directory(dest).listSync().where((e) => e.path.endsWith('.part')), isEmpty);
      expect(prog.last, 100);
      final info = readSongInfo(dest)!;
      expect(info.id, 'm1');
      expect(info.extra['ownerId'], 'u1'); // campos desconhecidos preservados
      final roles = {
        for (final s in (jsonDecode(File(p.join(dest, 'poc-manifest.json')).readAsStringSync())['stems'] as List)) s['file']: s['role']
      };
      expect(roles, {'Bateria.wav': 'bateria', 'Click.wav': 'click', 'Voz guia.mp3': 'guide'});
    });

    test('baixar de novo não repete o que já veio igual', () async {
      final dest = p.join(tmp.path, 'Aleluia');
      await CloudStorage(session).download('m1', dest);
      site.log.clear();
      await CloudStorage(session).download('m1', dest);
      expect(site.log.where((l) => l.contains('/files/')), isEmpty);
    });

    test('arquivo corrompido no caminho é recusado (e não fica no destino)', () async {
      site.corrupt = 'Bateria.wav';
      final dest = p.join(tmp.path, 'Aleluia');
      await expectLater(CloudStorage(session).download('m1', dest), throwsA(isA<SiteException>().having((e) => e.message, 'message', contains('chegou diferente'))));
      expect(File(p.join(dest, 'Bateria.wav')).existsSync(), isFalse);
      expect(File(p.join(dest, 'Bateria.wav.part')).existsSync(), isFalse);
    });

    test('retoma um .part pela posição', () async {
      final dest = p.join(tmp.path, 'Aleluia');
      Directory(dest).createSync(recursive: true);
      File(p.join(dest, 'Bateria.wav.part')).writeAsBytesSync(site.files['Bateria.wav']!.sublist(0, 120));
      await CloudStorage(session).download('m1', dest);
      expect(File(p.join(dest, 'Bateria.wav')).readAsBytesSync(), site.files['Bateria.wav']);
    });

    test('nome com caminho vindo do servidor não sai da pasta', () async {
      site.files['ok'] = [1, 2, 3];
      site.badName = '../fuga.wav';
      final dest = p.join(tmp.path, 'Aleluia');
      await expectLater(CloudStorage(session).download('m1', dest), throwsA(isA<SiteException>()));
      expect(File(p.join(tmp.path, 'fuga.wav')).existsSync(), isFalse);
    });

    test('envia os stems já convertidos, com o tipo certo, e não repete o que já subiu', () async {
      await session.signIn('a@b.com', 'senha-correta');
      final dir = Directory(p.join(tmp.path, 'musica'))..createSync();
      final bytes = {'Bateria.wav': List.generate(50, (i) => i), 'Click.wav': List.generate(20, (i) => 200 + i)};
      for (final e in bytes.entries) {
        File(p.join(dir.path, e.key)).writeAsBytesSync(e.value);
      }
      File(p.join(dir.path, 'playvs-manifest.json')).writeAsStringSync(jsonEncode({
        'stems': [
          {'file': 'Bateria.wav', 'role': 'bateria'},
          {'file': 'Click.wav', 'role': 'click'},
        ]
      }));
      writeSongInfo(dir.path, SongInfo(id: 'novo', title: 'Nova'));
      final seen = <int>[];
      await CloudStorage(session).upload(dir.path, onProgress: (d, t) => seen.add(d));
      expect(site.created.single['title'], 'Nova');
      expect(site.uploaded['Bateria.wav'], bytes['Bateria.wav']);
      expect(site.uploaded['Click.wav'], bytes['Click.wav']);
      expect(site.kinds['Click.wav'], 'click');
      expect(seen.last, 70);

      site.log.clear();
      await CloudStorage(session).upload(dir.path); // repetir não reenvia
      expect(site.log.where((l) => l.startsWith('POST /upload/')), isEmpty);
    });
  });

  group('pasta da música no disco', () {
    test('nome seguro e reaproveita a pasta do mesmo id', () {
      expect(siteFolderName('A/B: C?'), 'A_B_ C_');
      expect(siteFolderName('...'), 'musica');
      final root = p.join(tmp.path, 'musicas-do-site');
      final a = SongInfo(id: 'a', title: 'Aleluia');
      final b = SongInfo(id: 'b', title: 'Aleluia');
      final da = siteFolderFor(root, a);
      expect(p.basename(da), 'Aleluia');
      Directory(da).createSync(recursive: true);
      writeSongInfo(da, a);
      expect(siteFolderFor(root, a), da); // mesma música: mesma pasta (atualiza)
      expect(p.basename(siteFolderFor(root, b)), 'Aleluia (2)'); // outra música de mesmo título
    });
  });
}
