// Spec 0012 (E6): conta do site e CloudStorage contra um servidor falso do site.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/engine/fake_engine.dart';
import 'package:playvs/model/song_info.dart';
import 'package:playvs/model/tempo_map.dart';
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
  final deleted = <String>[]; // arquivos apagados da nuvem
  Map<String, dynamic>? patched; // PATCH dos dados da música
  Map<String, dynamic> songJson = {'id': 'm1', 'title': 'T'};
  String chartText = '';
  int chartRev = 0;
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
      if (RegExp(r'^/api/songs/(novo|m1)/files/[^/]+$').hasMatch(path) && r.method == 'DELETE') {
        final n = Uri.decodeComponent(path.split('/')[5]).substring(2);
        deleted.add(n);
        files.remove(n);
        ready.remove(n);
        uploaded.remove(n);
        return json({'ok': true});
      }
      if (path == '/api/songs/novo/files' && r.method == 'GET') {
        return json({'arquivos': [for (final n in ready) {'id': 'f-$n', 'name': n, 'size': uploaded[n]!.length, 'ready': true}]});
      }
      if ((path == '/api/songs/novo/files' || path == '/api/songs/m1/files') && r.method == 'POST') {
        final b = jsonDecode(body) as Map<String, dynamic>;
        return json({'arquivo': {'id': 'f-${b['name']}'}, 'uploadUrl': '$base/upload/${Uri.encodeComponent(b['name'] as String)}'}, 201);
      }
      if ((path.startsWith('/api/songs/novo/files/') || path.startsWith('/api/songs/m1/files/')) && r.method == 'POST') {
        ready.add(Uri.decodeComponent(path.split('/')[5]).substring(2));
        return json({'ok': true});
      }
      if ((path.startsWith('/api/songs/novo/files/') || path.startsWith('/api/songs/m1/files/')) && r.method == 'PATCH') {
        kinds[Uri.decodeComponent(path.split('/')[5]).substring(2)] = (jsonDecode(body) as Map)['kind'] as String;
        return json({'ok': true});
      }
      if (path == '/api/songs/m1/song-json') return json(songJson);
      if (path == '/api/songs/m1' && r.method == 'PATCH') {
        patched = jsonDecode(body) as Map<String, dynamic>;
        return json({'musica': {'id': 'm1'}});
      }
      if (path == '/api/songs/fora' && r.method == 'PATCH') return json({'error': 'nao_encontrada'}, 404);
      if (path == '/api/songs') {
        return json({
          'musicas': [
            {'id': 'm1', 'title': 'Aleluia', 'artist': 'Coral', 'originalKey': 'G', 'bpm': 72, 'tags': [], 'updatedAt': '2026-12-26T10:00:00.000Z', 'createdAt': 'x', 'fileCount': files.length, 'totalBytes': 10},
            {'id': 'm2', 'title': 'Sem stems', 'tags': [], 'fileCount': 0, 'totalBytes': 0},
          ]
        });
      }
      if ((path == '/api/songs/m1/chart' || path == '/api/songs/novo/chart') && r.method == 'GET') {
        return json({'text': chartText, 'rev': chartRev});
      }
      if ((path == '/api/songs/m1/chart' || path == '/api/songs/novo/chart') && r.method == 'PUT') {
        final b = jsonDecode(body) as Map<String, dynamic>;
        if (b['baseRev'] != chartRev) return json({'error': 'conflito', 'rev': chartRev, 'text': chartText}, 409);
        chartText = b['text'] as String;
        chartRev++;
        return json({'rev': chartRev});
      }
      if (path == '/api/songs/m1/bundle') {
        return json({
          'song': {'format': 1, 'id': 'm1', 'title': 'Aleluia', 'artist': 'Coral', 'originalKey': 'G', 'tags': [], 'updatedAt': '2026-12-26T10:00:00.000Z', 'ownerId': 'u1', 'license': 'x'},
          'chart': {'text': chartText, 'rev': chartRev},
          'files': [
            for (final e in files.entries)
              {
                'id': 'f-${e.key}',
                'ready': true,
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

  group('FLAC na nuvem (spec 0016)', () {
    FakeEngine engineWithBridge() => FakeEngine()..folders['x'] = const [];

    Directory twoStems(String name) {
      final dir = Directory(p.join(tmp.path, name))..createSync();
      File(p.join(dir.path, 'Bateria.wav')).writeAsBytesSync(List.generate(50, (i) => i));
      File(p.join(dir.path, 'Baixo.mp3.wav')).writeAsBytesSync(List.generate(20, (i) => 200 + i));
      File(p.join(dir.path, 'playvs-manifest.json')).writeAsStringSync(
        jsonEncode({
          'stems': [
            {'file': 'Bateria.wav', 'role': 'bateria'},
            {'file': 'Baixo.mp3.wav', 'role': 'click'},
          ],
        }),
      );
      writeSongInfo(dir.path, SongInfo(id: 'novo', title: 'Nova'));
      return dir;
    }

    test('A1: o envio sobe FLAC (Baixo.mp3.wav vira Baixo.flac), com o tipo, e limpa a pasta de trabalho', () async {
      await session.signIn('a@b.com', 'senha-correta');
      final dir = twoStems('musica');
      final e = engineWithBridge();
      await CloudStorage(session, engine: e).upload(dir.path);
      expect(site.uploaded.keys.toSet(), {'Bateria.flac', 'Baixo.flac'});
      expect(site.uploaded['Bateria.flac'], List.generate(50, (i) => i)); // o motor falso copia
      expect(site.kinds['Baixo.flac'], 'click');
      expect(e.convertJobs.every((j) => j.$2.endsWith('.flac')), isTrue);
      expect(Directory(p.join(dir.path, kFlacDir)).existsSync(), isFalse);
      expect(site.log.where((l) => l.startsWith('DELETE')), isEmpty);
    });

    test('sem o motor o envio continua em WAV, como antes', () async {
      await session.signIn('a@b.com', 'senha-correta');
      final dir = twoStems('musica2');
      await CloudStorage(session).upload(dir.path);
      expect(site.uploaded.keys.toSet(), {'Bateria.wav', 'Baixo.mp3.wav'});
    });

    test('reenviar depois de um envio em WAV troca o WAV pelo FLAC, só depois de subir o FLAC', () async {
      await session.signIn('a@b.com', 'senha-correta');
      final dir = twoStems('musica3');
      await CloudStorage(session).upload(dir.path); // envio antigo, em WAV
      await CloudStorage(session, engine: engineWithBridge()).upload(dir.path);
      expect(site.ready, {'Bateria.flac', 'Baixo.flac'});
      expect(site.deleted, containsAll(['Bateria.wav', 'Baixo.mp3.wav']));
      final lastUpload = site.log.lastIndexWhere((l) => l.startsWith('POST /upload/'));
      expect(site.log.indexWhere((l) => l.startsWith('DELETE')), greaterThan(lastUpload));
    });

    test('erro na compressão não envia nada nem apaga nada', () async {
      await session.signIn('a@b.com', 'senha-correta');
      final dir = twoStems('musica4');
      final e = engineWithBridge()..badConvert.add(p.join(dir.path, 'Bateria.wav'));
      await expectLater(
        CloudStorage(session, engine: e).upload(dir.path),
        throwsA(isA<SiteException>().having((x) => x.message, 'message', contains('FLAC'))),
      );
      expect(site.uploaded, isEmpty);
    });

    test('A6: reduzir troca o WAV da nuvem por FLAC, mantém o tipo e deixa o mp3 e o que falhar', () async {
      await session.signIn('a@b.com', 'senha-correta');
      final work = p.join(tmp.path, 'trabalho');
      final r = await CloudStorage(session, engine: engineWithBridge()).reduceSong('m1', work);
      expect(r.converted, 2);
      expect(r.problems, isEmpty);
      expect(site.uploaded.keys.toSet(), {'Bateria.flac', 'Click.flac'});
      expect(site.kinds['Click.flac'], 'click');
      expect(site.deleted.toSet(), {'Bateria.wav', 'Click.wav'});
      expect(site.files.containsKey('Voz guia.mp3'), isTrue);
      expect(Directory(work).existsSync(), isFalse);
      // o WAV só é apagado depois do FLAC confirmado
      final firstDelete = site.log.indexWhere((l) => l.startsWith('DELETE'));
      expect(site.log.sublist(0, firstDelete).where((l) => l.contains('/confirm')), isNotEmpty);
    });

    test('reduzir de novo (depois de cancelar) continua contando o que já está em FLAC: a barra não volta a 0%', () async {
      await session.signIn('a@b.com', 'senha-correta');
      site.files['Bateria.flac'] = List.generate(60, (i) => i);
      site.files.remove('Bateria.wav');
      final prog = <int>[];
      await CloudStorage(session, engine: engineWithBridge())
          .reduceSong('m1', p.join(tmp.path, 'trabalho3'), onProgress: (d, t) => prog.add(d * 100 ~/ t));
      expect(prog.first, greaterThan(0));
      expect(prog.first, lessThan(100));
      expect(prog.last, 100);
    });

    test('A6: se a conferência ou a conversão falha, o WAV fica na nuvem', () async {
      await session.signIn('a@b.com', 'senha-correta');
      final work = p.join(tmp.path, 'trabalho2');
      final e = engineWithBridge()..badConvert.add(p.join(work, 'origem.wav'));
      final r = await CloudStorage(session, engine: e).reduceSong('m1', work);
      expect(r.converted, 0);
      expect(r.problems.length, 2);
      expect(r.problems.every((x) => x.contains('o WAV ficou')), isTrue);
      expect(site.deleted, isEmpty);
      expect(site.uploaded, isEmpty);
    });
  });

  group('cifra (seções, acordes, letras) e cancelar', () {
    test('a cifra da nuvem vem junto do download; salvar sobe por cima (vale a salva por último)', () async {
      await session.signIn('a@b.com', 'senha-correta');
      site.chartText = 'bpm: 72\n[A]\n| G |';
      site.chartRev = 1;
      final dest = p.join(tmp.path, 'musica');
      final cloud = CloudStorage(session);
      await cloud.sync('m1', dest);
      expect(cloud.lastChart, ChartSync.pulled);
      expect(File(p.join(dest, 'playvs.cifra.txt')).readAsStringSync(), site.chartText);

      // Salvar: a local sobe por cima, seja qual for a versão da nuvem (vale a salva por último).
      File(p.join(dest, 'playvs.cifra.txt')).writeAsStringSync('bpm: 72\n[A]\n| G | D |');
      expect(await cloud.pushChart(dest, 'm1'), ChartSync.pushed);
      expect(site.chartText, contains('| G | D |'));
      expect(site.chartRev, 2);
      site.chartText = 'salva na web depois';
      site.chartRev = 7;
      File(p.join(dest, 'playvs.cifra.txt')).writeAsStringSync('minha, salva por último');
      expect(await cloud.pushChart(dest, 'm1'), ChartSync.pushed);
      expect(site.chartText, 'minha, salva por último');
      expect(site.chartRev, 8);
    });

    test('BPM e mudanças de BPM editados no app vão para a nuvem (pushTiming)', () async {
      await session.signIn('a@ex.com', 'senha-correta');
      final dir = Directory(p.join(tmp.path, 'tempo'))..createSync();
      writeSongInfo(dir.path, SongInfo(id: 'm1', title: 'T', bpm: 127.93, timeSignature: '4/4',
          tempoChanges: [const TempoChange(16, 72)]));
      expect(await CloudStorage(session).pushTiming(dir.path), isTrue);
      expect(site.patched!['bpm'], 127.93);
      expect(site.patched!['timeSignature'], '4/4');
      expect((site.patched!['extra'] as Map)['tempoChanges'], [{'bar': 16, 'bpm': 72.0}]);
      // Música que não está na conta: nada a fazer, sem erro.
      writeSongInfo(dir.path, SongInfo(id: 'fora', title: 'T'));
      expect(await CloudStorage(session).pushTiming(dir.path), isFalse);
    });

    test('abrir o app iguala BPM e mudanças de BPM com a nuvem: vale o salvo por último (refreshTiming)', () async {
      await session.signIn('a@ex.com', 'senha-correta');
      final dir = Directory(p.join(tmp.path, 'tempo2'))..createSync();
      final cloud = CloudStorage(session);
      writeSongInfo(dir.path, SongInfo(id: 'm1', title: 'T', bpm: 64, timeSignature: '4/4'), now: DateTime.utc(2026, 12, 1));
      // Nuvem mais nova: os dados daqui recebem BPM e mudanças; o resto fica.
      site.songJson = {'id': 'm1', 'title': 'Outro', 'bpm': 127.93, 'timeSignature': '4/4',
        'tempoChanges': [{'bar': 16, 'bpm': 72}], 'updatedAt': '2026-12-30T10:00:00.000Z'};
      expect(await cloud.refreshTiming(dir.path), isTrue);
      var info = readSongInfo(dir.path)!;
      expect(info.bpm, 127.93);
      expect(info.tempoChanges.single.bar, 16);
      expect(info.title, 'T');
      expect(await cloud.refreshTiming(dir.path), isFalse); // já igual
      expect(site.patched, isNull);
      // Daqui mais novo (editado sem rede): sobe.
      info.bpm = 100;
      writeSongInfo(dir.path, info, now: DateTime.utc(2026, 12, 31));
      expect(await cloud.refreshTiming(dir.path), isFalse);
      expect(site.patched!['bpm'], 100);
      expect(readSongInfo(dir.path)!.bpm, 100);
      expect((site.patched!['extra'] as Map)['timingAt'], '2026-12-31T00:00:00.000Z');
      // Outro aparelho enviou DEPOIS (servidor com data nova) algo salvo ANTES do daqui: o daqui vence.
      site.patched = null;
      site.songJson = {'id': 'm1', 'title': 'T', 'bpm': 64, 'timeSignature': '4/4',
        'timingAt': '2026-12-20T00:00:00.000Z', 'updatedAt': '2027-01-05T00:00:00.000Z'};
      expect(await cloud.refreshTiming(dir.path), isFalse);
      expect(readSongInfo(dir.path)!.bpm, 100);
      expect(site.patched!['bpm'], 100);
    });

    test('abrir o app puxa a cifra salva depois em outro aparelho, sem perder salvamento local não enviado', () async {
      await session.signIn('a@b.com', 'senha-correta');
      site.chartText = 'v1';
      site.chartRev = 1;
      final dest = p.join(tmp.path, 'musica');
      final cloud = CloudStorage(session);
      await cloud.sync('m1', dest);
      final f = File(p.join(dest, 'playvs.cifra.txt'));
      expect(await cloud.refreshChart(dest, 'm1'), ChartSync.inSync);

      // Salva na web depois: chega sozinha.
      site.chartText = 'v2 da web';
      site.chartRev = 2;
      expect(await cloud.refreshChart(dest, 'm1'), ChartSync.pulled);
      expect(f.readAsStringSync(), 'v2 da web');

      // Salvei aqui sem rede (não subiu): não é sobrescrito, vai para a nuvem.
      f.writeAsStringSync('minha sem rede');
      expect(await cloud.refreshChart(dest, 'm1'), ChartSync.pushed);
      expect(f.readAsStringSync(), 'minha sem rede');
      expect(site.chartText, 'minha sem rede');

      // Mudou nos dois lados antes de sincronizar: o salvamento daqui não se perde.
      f.writeAsStringSync('minha 2');
      site.chartText = 'web 2';
      site.chartRev = 9;
      expect(await cloud.refreshChart(dest, 'm1'), ChartSync.pushed);
      expect(site.chartText, 'minha 2');
    });

    test('música que não está na nuvem não dá erro', () async {
      await session.signIn('a@b.com', 'senha-correta');
      final dir = Directory(p.join(tmp.path, 'solta'))..createSync();
      File(p.join(dir.path, 'playvs.cifra.txt')).writeAsStringSync('[A]\n| G |');
      expect(await CloudStorage(session).pushChart(dir.path, 'inexistente'), ChartSync.notInCloud);
    });

    test('cancelar para o download no meio e continuar depois não repete o que veio', () async {
      await session.signIn('a@b.com', 'senha-correta');
      final dest = p.join(tmp.path, 'musica');
      final cancel = CancelToken();
      var chunks = 0;
      await expectLater(
        CloudStorage(session).sync('m1', dest, cancel: cancel, onProgress: (d, t) {
          if (++chunks == 2) cancel.cancel();
        }),
        throwsA(isA<SiteCancelled>()),
      );
      site.log.clear();
      await CloudStorage(session).sync('m1', dest);
      expect(File(p.join(dest, 'Bateria.wav')).readAsBytesSync(), site.files['Bateria.wav']);
      expect(File(p.join(dest, 'Click.wav')).readAsBytesSync(), site.files['Click.wav']);
      expect(File(p.join(dest, 'Voz guia.mp3')).readAsBytesSync(), site.files['Voz guia.mp3']);
    });

    test('envio cancelado antes de começar não manda nada', () async {
      await session.signIn('a@b.com', 'senha-correta');
      final dir = Directory(p.join(tmp.path, 'musica'))..createSync();
      File(p.join(dir.path, 'Bateria.wav')).writeAsBytesSync(List.generate(50, (i) => i));
      File(p.join(dir.path, 'playvs-manifest.json')).writeAsStringSync(jsonEncode({'stems': [{'file': 'Bateria.wav', 'role': 'bateria'}]}));
      writeSongInfo(dir.path, SongInfo(id: 'novo', title: 'Nova'));
      final cancel = CancelToken()..cancel();
      await expectLater(CloudStorage(session).upload(dir.path, cancel: cancel), throwsA(isA<SiteCancelled>()));
      expect(site.uploaded, isEmpty);
    });

    test('o título repetido é reconhecido sem acento, caixa e espaços', () {
      expect(normalizeTitle('  Ação  de  GRAÇAS '), normalizeTitle('acao de gracas'));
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
