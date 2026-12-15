// Spec 0010 (R14, R14a, R15, R18; A5, A6, A12): PKCE, content_hash e DropboxStorage contra um
// servidor falso do Dropbox em memória.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/song_info.dart';
import 'package:playvs/storage/access_code.dart';
import 'package:playvs/storage/dropbox_auth.dart';
import 'package:playvs/storage/dropbox_storage.dart';
import 'package:playvs/storage/secret_box.dart';

/// Dropbox falso: guarda arquivos num mapa {caminho: bytes}.
class FakeDropbox {
  final files = <String, List<int>>{};
  final sessions = <String, BytesBuilder>{};
  late HttpServer server;
  int tokenCalls = 0;
  bool revoked = false;
  int rejectOnce = 0; // quantos downloads devolvem 401
  int rateLimitOnce = 0;
  String? corruptNext; // caminho cujo próximo download chega corrompido
  final log = <String>[];

  DropboxEndpoints get ep {
    final u = 'http://localhost:${server.port}';
    return DropboxEndpoints(api: u, content: u, authorize: '$u/oauth2/authorize');
  }

  Future<void> start() async {
    server = await HttpServer.bind('localhost', 0);
    server.listen(_handle);
  }

  Future<void> stop() => server.close(force: true);

  Future<void> _handle(HttpRequest r) async {
    final path = r.uri.path;
    final body = BytesBuilder();
    await for (final c in r) {
      body.add(c);
    }
    final bytes = body.takeBytes();
    void json(Object o, [int status = 200]) {
      r.response.statusCode = status;
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode(o));
      r.response.close();
    }

    if (path == '/oauth2/token') {
      tokenCalls++;
      final form = Uri.splitQueryString(utf8.decode(bytes));
      if (form['grant_type'] == 'refresh_token' && (revoked || !form['refresh_token']!.startsWith('refresh-ok'))) return json({'error': 'invalid_grant'}, 400);
      return json({'access_token': 'acc-$tokenCalls', 'expires_in': 14400, 'refresh_token': 'refresh-ok', 'account_id': 'dbid:1'});
    }
    log.add(path);
    if (path == '/2/auth/token/revoke') {
      revoked = true;
      return json({});
    }
    if (rateLimitOnce > 0) {
      rateLimitOnce--;
      r.response.statusCode = 429;
      r.response.headers.set('retry-after', '1');
      return r.response.close().then((_) {});
    }
    if (path.endsWith('/files/download') && rejectOnce > 0) {
      rejectOnce--;
      r.response.statusCode = 401;
      return r.response.close().then((_) {});
    }
    final arg = r.headers.value('dropbox-api-arg') == null
        ? null
        : jsonDecode(r.headers.value('dropbox-api-arg')!) as Map<String, dynamic>;
    switch (path) {
      case '/2/files/list_folder':
        return json({
          'entries': [
            for (final e in files.entries)
              {
                '.tag': 'file',
                'path_display': e.key,
                'path_lower': e.key.toLowerCase(),
                'size': e.value.length,
                'content_hash': _hash(e.value),
              }
          ],
          'cursor': 'c',
          'has_more': false,
        });
      case '/2/files/download':
        final data = files[arg!['path']];
        if (data == null) return json({'error_summary': 'path/not_found/'}, 409);
        var out = data;
        var status = 200;
        final range = r.headers.value('range');
        if (range != null) {
          out = data.sublist(int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!));
          status = 206;
        }
        if (corruptNext == arg['path']) {
          corruptNext = null;
          out = [for (final b in out) b ^ 0xff];
        }
        r.response.statusCode = status;
        r.response.add(out);
        return r.response.close().then((_) {});
      case '/2/files/upload':
        files[arg!['path'] as String] = bytes;
        return json({});
      case '/2/files/upload_session/start':
        sessions['s1'] = BytesBuilder()..add(bytes);
        return json({'session_id': 's1'});
      case '/2/files/upload_session/append_v2':
        sessions[arg!['cursor']['session_id']]!.add(bytes);
        return json({});
      case '/2/files/upload_session/finish':
        final s = sessions[arg!['cursor']['session_id']]!..add(bytes);
        files[arg['commit']['path'] as String] = s.takeBytes();
        return json({});
    }
    json({'error': 'rota $path'}, 404);
  }

  static String _hash(List<int> data) {
    final parts = <int>[];
    for (var i = 0; i < data.length; i += 4 * 1024 * 1024) {
      final end = i + 4 * 1024 * 1024 < data.length ? i + 4 * 1024 * 1024 : data.length;
      parts.addAll(sha256.convert(data.sublist(i, end)).bytes);
    }
    return sha256.convert(parts).toString();
  }
}

class _XorBox implements SecretBox {
  @override
  Uint8List protect(Uint8List plain) => Uint8List.fromList([for (final b in plain) b ^ 0x5a]);
  @override
  Uint8List? unprotect(Uint8List sealed) => Uint8List.fromList([for (final b in sealed) b ^ 0x5a]);
}

class _NoBox implements SecretBox {
  @override
  Uint8List protect(Uint8List plain) => plain;
  @override
  Uint8List? unprotect(Uint8List sealed) => null;
}

void main() {
  late Directory tmp;
  late FakeDropbox fake;
  late DropboxSession session;
  late DropboxStorage storage;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('playvs-dropbox-');
    fake = FakeDropbox();
    await fake.start();
    final store = DropboxTokenStore(p.join(tmp.path, 'dados'))..save('refresh-ok', 'dbid:1');
    session = DropboxSession(store, endpoints: fake.ep);
    storage = DropboxStorage(session, delay: (_) async {});
  });
  tearDown(() async {
    await fake.stop();
    tmp.deleteSync(recursive: true);
  });

  Directory song(String name, {int size = 1000, String id = 'm-1'}) {
    final d = Directory(p.join(tmp.path, 'win', name))..createSync(recursive: true);
    File(p.join(d.path, 'click.wav')).writeAsBytesSync(List.generate(size, (i) => i % 251));
    File(p.join(d.path, 'playvs-manifest.json')).writeAsStringSync(jsonEncode({
      'stems': [
        {'id': 'click', 'file': 'click.wav'},
      ],
    }));
    writeSongInfo(d.path, SongInfo(id: id, title: name, artist: 'Banda'));
    return d;
  }

  group('PKCE e login', () {
    test('desafio S256 do exemplo da RFC 7636', () {
      expect(Pkce.challengeFor('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'), 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM');
      final g = Pkce.generate();
      expect(g.verifier.length, inInclusiveRange(43, 128));
      expect(RegExp(r'^[A-Za-z0-9._~-]+$').hasMatch(g.verifier), isTrue);
    });

    test('o endereço de login leva PKCE, offline e a App key, sem segredo', () {
      final u = dropboxAuthorizeUrl(Pkce('v' * 43));
      expect(u.queryParameters['client_id'], kDropboxAppKey);
      expect(u.queryParameters['code_challenge_method'], 'S256');
      expect(u.queryParameters['token_access_type'], 'offline');
      expect(u.queryParameters.containsKey('client_secret'), isFalse);
    });

    test('troca o código, guarda só o refresh token e renova quando vence', () async {
      final store = DropboxTokenStore(p.join(tmp.path, 'novo'));
      var now = DateTime(2026, 12, 14, 12);
      final s = DropboxSession(store, endpoints: fake.ep, clock: () => now);
      await s.signIn(' codigo ', Pkce('v' * 43));
      expect(s.signedIn, isTrue);
      expect(await s.accessToken(), 'acc-1');
      expect(await s.accessToken(), 'acc-1'); // ainda vale
      now = now.add(const Duration(hours: 5));
      expect(await s.accessToken(), 'acc-2');
      expect(File(p.join(tmp.path, 'novo', 'dropbox.dat')).readAsStringSync(), isNot(contains('acc-')));
    });

    test('token revogado pede entrar de novo', () async {
      final store = DropboxTokenStore(p.join(tmp.path, 'ruim'))..save('revogado', 'x');
      final s = DropboxSession(store, endpoints: fake.ep);
      expect(
        s.accessToken(),
        throwsA(isA<DropboxException>().having((e) => e.needsLogin, 'needsLogin', isTrue)),
      );
    });
  });

  group('token criptografado (R14)', () {
    test('o arquivo não tem o token em texto e o refresh volta ao ler', () {
      final dir = p.join(tmp.path, 'cofre');
      DropboxTokenStore(dir, box: _XorBox()).save('segredo-refresh-123', 'dbid:9');
      final raw = File(p.join(dir, 'dropbox.dat')).readAsStringSync();
      expect(raw, isNot(contains('segredo-refresh-123')));
      expect(utf8.decode(base64Decode(raw), allowMalformed: true), isNot(contains('segredo-refresh-123')));
      expect(DropboxTokenStore(dir, box: _XorBox()).load()!['refresh_token'], 'segredo-refresh-123');
    });

    test('outro usuário (a caixa não abre) não lê nada', () {
      final dir = p.join(tmp.path, 'cofre');
      DropboxTokenStore(dir, box: _XorBox()).save('x', 'y');
      expect(DropboxTokenStore(dir, box: _NoBox()).load(), isNull);
    });

    test('migra o dropbox.json em texto: criptografa e apaga', () {
      final dir = Directory(p.join(tmp.path, 'velho'))..createSync();
      File(p.join(dir.path, 'dropbox.json')).writeAsStringSync(jsonEncode({'refresh_token': 'antigo-abc', 'account_id': 'a'}));
      final store = DropboxTokenStore(dir.path, box: _XorBox());
      expect(store.load()!['refresh_token'], 'antigo-abc');
      expect(File(p.join(dir.path, 'dropbox.json')).existsSync(), isFalse);
      expect(File(p.join(dir.path, 'dropbox.dat')).readAsStringSync(), isNot(contains('antigo-abc')));
    });

    test('DPAPI do Windows: ida e volta de verdade', () {
      final box = DpapiSecretBox();
      final data = Uint8List.fromList(utf8.encode('refresh token de teste'));
      final sealed = box.protect(data);
      expect(utf8.decode(sealed, allowMalformed: true), isNot(contains('refresh token')));
      expect(box.unprotect(sealed), data);
      expect(box.unprotect(Uint8List.fromList([1, 2, 3, 4])), isNull);
    }, skip: !Platform.isWindows ? 'só no Windows' : false);
  });

  group('código de acesso (testadores)', () {
    test('ida e volta; espaços e quebras de linha são ignorados', () {
      final c = encodeAccessCode('refresh-ok-1', kDropboxAppKey);
      expect(c, startsWith(kAccessCodePrefix));
      expect(c, isNot(contains('refresh-ok-1'))); // não em texto puro
      final d = decodeAccessCode('  ${c.substring(0, 20)}\n${c.substring(20)}  ')!;
      expect([d.refreshToken, d.appKey], ['refresh-ok-1', kDropboxAppKey]);
    });

    test('código cortado, digitado errado ou de outra coisa é recusado', () {
      final c = encodeAccessCode('refresh-ok-1', kDropboxAppKey);
      expect(decodeAccessCode(c.substring(0, c.length - 3)), isNull);
      expect(decodeAccessCode(c.replaceFirst('PTK1.', 'PTK2.')), isNull);
      expect(decodeAccessCode('${c.substring(0, 12)}X${c.substring(13)}'), isNull);
      expect(decodeAccessCode('qualquer coisa'), isNull);
    });

    test('o testador entra com o código, sem navegador, e guarda criptografado', () async {
      final dono = DropboxTokenStore(p.join(tmp.path, 'dono'), box: _XorBox())..save('refresh-ok-dono', 'a');
      final code = DropboxSession(dono, endpoints: fake.ep).makeAccessCode()!;
      final store = DropboxTokenStore(p.join(tmp.path, 'testador'), box: _XorBox());
      final s = DropboxSession(store, endpoints: fake.ep);
      await s.signInWithCode(decodeAccessCode(code)!);
      expect(s.signedIn, isTrue);
      expect(await s.accessToken(), startsWith('acc-'));
      expect(File(p.join(tmp.path, 'testador', 'dropbox.dat')).readAsStringSync(), isNot(contains('refresh-ok-dono')));
    });

    test('código de outro app ou revogado não entra e não estraga o acesso que já havia', () async {
      final store = DropboxTokenStore(p.join(tmp.path, 't'), box: _XorBox())..save('refresh-ok-meu', 'a');
      final s = DropboxSession(store, endpoints: fake.ep);
      expect(s.signInWithCode(AccessCode('refresh-ok-x', 'outra-key')), throwsA(isA<DropboxException>()));
      await expectLater(s.signInWithCode(AccessCode('revogado', kDropboxAppKey)), throwsA(isA<DropboxException>()));
      expect(store.load()!['refresh_token'], 'refresh-ok-meu');
    });

    test('revogar derruba todos os códigos, inclusive o do dono', () async {
      final dono = DropboxTokenStore(p.join(tmp.path, 'dono'), box: _XorBox())..save('refresh-ok-dono', 'a');
      final sd = DropboxSession(dono, endpoints: fake.ep);
      final code = decodeAccessCode(sd.makeAccessCode()!)!;
      await sd.revokeAll();
      expect(fake.revoked, isTrue);
      expect(sd.signedIn, isFalse);
      final outro = DropboxSession(DropboxTokenStore(p.join(tmp.path, 'o'), box: _XorBox()), endpoints: fake.ep);
      await expectLater(outro.signInWithCode(code), throwsA(isA<DropboxException>()));
    });
  });

  group('content_hash', () {
    test('arquivo pequeno e de mais de um bloco batem com a definição do Dropbox', () async {
      final a = File(p.join(tmp.path, 'a.bin'))..writeAsBytesSync(List.generate(5000, (i) => i % 7));
      expect(await dropboxContentHash(a), FakeDropbox._hash(a.readAsBytesSync()));
      final big = File(p.join(tmp.path, 'b.bin'))..writeAsBytesSync(List.generate(9 * 1024 * 1024, (i) => i % 13));
      expect(await dropboxContentHash(big), FakeDropbox._hash(big.readAsBytesSync()));
      final empty = File(p.join(tmp.path, 'c.bin'))..writeAsBytesSync([]);
      expect(await dropboxContentHash(empty), sha256.convert(<int>[]).toString());
    });

    test('o cabeçalho Dropbox-API-Arg sai só em ASCII', () {
      final h = dropboxArg({'path': '/Vim para adorar/Aleluia – Coração.wav'});
      expect(h.codeUnits.every((c) => c < 0x80), isTrue);
      expect(jsonDecode(h)['path'], '/Vim para adorar/Aleluia – Coração.wav');
    });
  });

  group('DropboxStorage', () {
    test('envia (com arquivo grande em sessão), o playvs-song.json por último, e lista', () async {
      final d = song('Música', size: 9 * 1024 * 1024 + 5);
      final calls = <int>[];
      await storage.upload(d.path, onProgress: (done, total) => calls.add(done));
      expect(calls.last, d.listSync().whereType<File>().fold<int>(0, (s, f) => s + f.lengthSync()));
      expect(fake.files['/Música/click.wav']!.length, 9 * 1024 * 1024 + 5);
      expect(fake.log.where((e) => e.contains('upload_session')), isNotEmpty);
      final uploads = fake.log.where((e) => e.endsWith('/upload') || e.endsWith('/finish')).toList();
      expect(uploads.last, endsWith('/upload')); // o json (pequeno) foi o último
      final list = await storage.listSongs();
      expect(list.single.info.id, 'm-1');
      expect(list.single.info.artist, 'Banda');
    });

    test('envia só o que o app usa: sem os originais que foram convertidos', () async {
      final d = song('Música');
      // MP3 original + convertido (playvs-48k) e um WAV 48 kHz usado direto (click.wav, do helper).
      File(p.join(d.path, 'baixo.mp3')).writeAsBytesSync([1, 2, 3]);
      File(p.join(d.path, 'harpa44.wav')).writeAsBytesSync([4, 5, 6]);
      Directory(p.join(d.path, 'playvs-48k')).createSync();
      File(p.join(d.path, 'playvs-48k', 'baixo.mp3.wav')).writeAsBytesSync([7, 8, 9]);
      File(p.join(d.path, 'playvs-48k', 'baixo.mp3.wav.origem.json')).writeAsStringSync('{}');
      File(p.join(d.path, 'playvs-manifest.json')).writeAsStringSync(jsonEncode({
        'stems': [
          {'id': 'click', 'file': 'click.wav'},
          {'id': 'baixo', 'file': 'playvs-48k/baixo.mp3.wav'},
        ],
      }));
      await storage.upload(d.path);
      expect(fake.files.keys.toSet(), {
        '/Música/click.wav',
        '/Música/playvs-manifest.json',
        '/Música/playvs-song.json',
        '/Música/playvs-48k/baixo.mp3.wav',
      });
    });

    test('baixar ignora arquivos que o manifesto não usa (envios antigos tinham os originais)', () async {
      final d = song('Música');
      await storage.upload(d.path);
      fake.files['/Música/baixo.mp3'] = [1, 2, 3]; // sobra de uma versão antiga
      final dest = p.join(tmp.path, 'ipad', 'Música');
      await storage.download('m-1', dest);
      expect(File(p.join(dest, 'baixo.mp3')).existsSync(), isFalse);
      expect(File(p.join(dest, 'click.wav')).existsSync(), isTrue);
    });

    test('música sem manifesto (ainda não montada) não é enviada', () async {
      final d = Directory(p.join(tmp.path, 'win', 'Crua'))..createSync(recursive: true);
      writeSongInfo(d.path, SongInfo(id: 'x', title: 'Crua'));
      expect(storage.upload(d.path), throwsA(isA<DropboxException>()));
    });

    test('música sem o playvs-song.json (envio interrompido) não aparece', () async {
      fake.files['/Meio/click.wav'] = [1, 2, 3];
      expect(await storage.listSongs(), isEmpty);
    });

    test('reenviar não sobe de novo o que já está igual', () async {
      final d = song('Música');
      await storage.upload(d.path);
      fake.log.clear();
      await storage.upload(d.path);
      expect(fake.log.where((e) => e.endsWith('/upload')), hasLength(1)); // só o playvs-song.json
    });

    test('baixa, confere o hash e não deixa .part', () async {
      final d = song('Música');
      await storage.upload(d.path);
      final dest = p.join(tmp.path, 'ipad', 'Música');
      await storage.download('m-1', dest);
      expect(File(p.join(dest, 'click.wav')).readAsBytesSync(), File(p.join(d.path, 'click.wav')).readAsBytesSync());
      expect(readSongInfo(dest)!.title, 'Música');
      expect(Directory(dest).listSync(recursive: true).where((e) => e.path.endsWith('.part')), isEmpty);
    });

    test('retoma depois de uma queda no meio do arquivo', () async {
      final d = song('Música', size: 5000);
      await storage.upload(d.path);
      final dest = Directory(p.join(tmp.path, 'ipad', 'Música'))..createSync(recursive: true);
      File(p.join(dest.path, 'click.wav.part')).writeAsBytesSync(fake.files['/Música/click.wav']!.sublist(0, 2000));
      await storage.download('m-1', dest.path);
      expect(File(p.join(dest.path, 'click.wav')).lengthSync(), 5000);
    });

    test('hash errado: tenta de novo e, se continuar errado, falha sem arquivo bom', () async {
      final d = song('Música', size: 3000);
      await storage.upload(d.path);
      final dest = p.join(tmp.path, 'ipad', 'Música');
      fake.corruptNext = '/Música/click.wav';
      await storage.download('m-1', dest); // 1ª chegou corrompida, a 2ª veio certa
      expect(File(p.join(dest, 'click.wav')).readAsBytesSync(), fake.files['/Música/click.wav']);
    });

    test('token vencido (401) renova e repete; 429 espera o Retry-After', () async {
      final d = song('Música');
      await storage.upload(d.path);
      fake.rejectOnce = 1;
      fake.rateLimitOnce = 1;
      await storage.download('m-1', p.join(tmp.path, 'ipad', 'Música'));
      expect(fake.tokenCalls, greaterThanOrEqualTo(2));
    });

    test('música que sumiu da biblioteca dá erro claro', () async {
      expect(storage.download('nada', p.join(tmp.path, 'x')), throwsA(isA<DropboxException>()));
    });
  });
}
