// Spec 0005, A3 e A4: procura e download com um servidor HTTP local (sem internet).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/update/fetch.dart';
import 'package:playvs/update/manifest.dart';
import 'package:playvs/update/semver.dart';

import 'update_test_helpers.dart';

void main() {
  late TestServer srv;
  late Directory tmp;
  final http = UpdateHttp(policy: localOnly, timeout: const Duration(seconds: 5));

  setUp(() async {
    srv = await TestServer.start();
    tmp = Directory.systemTemp.createTempSync('playvs-atualizacao-');
  });
  tearDown(() async {
    await srv.close();
    tmp.deleteSync(recursive: true);
  });

  Future<UpdateManifest> serve(List<int> zip, {String? sha, int? size, bool slow = false}) async {
    srv.bytes('/playvs-setup-0.2.0.exe', zip, slow: slow);
    srv.json('/m.json', manifestJson(url: srv.url('/playvs-setup-0.2.0.exe'), zip: zip, sha: sha, size: size));
    return http.fetchManifest(Uri.parse(srv.url('/m.json')));
  }

  test('manifesto e download bons: instalador conferido', () async {
    final zip = fakeInstaller();
    final m = await serve(zip);
    expect(m.version, SemVer(0, 2, 0));
    final progress = <int>[];
    final f = await http.download(m.installer, tmp, onProgress: (r, t) => progress.add(r));
    expect(p.basename(f.path), 'playvs-setup-0.2.0.exe');
    expect(f.readAsBytesSync(), zip);
    expect(progress.last, zip.length);
    expect(File('${f.path}.parcial').existsSync(), isFalse);

    // Já baixado e conferido: reaproveita sem ir ao servidor.
    final hits = srv.hits;
    await http.download(m.installer, tmp);
    expect(srv.hits, hits);
  });

  test('redirecionamento seguido e conferido', () async {
    final zip = fakeInstaller();
    srv.json('/real.json', manifestJson(url: srv.url('/playvs-setup-0.2.0.exe'), zip: zip));
    srv.redirect('/latest.json', srv.url('/real.json'));
    final m = await http.fetchManifest(Uri.parse(srv.url('/latest.json')));
    expect(m.version, SemVer(0, 2, 0));
  });

  test('A4: redirecionamento para host não permitido é recusado', () async {
    srv.redirect('/latest.json', 'http://localhost:${srv.server.port}/real.json');
    await expectLater(
      http.fetchManifest(Uri.parse(srv.url('/latest.json'))),
      throwsA(isA<UpdateError>().having((e) => e.message, 'message', contains('recusado'))),
    );
  });

  test('A3: SHA-256 errado apaga o arquivo e não deixa nada pronto', () async {
    final m = await serve(fakeInstaller(), sha: '0' * 64);
    await expectLater(http.download(m.installer, tmp),
        throwsA(isA<UpdateError>().having((e) => e.message, 'message', contains('SHA-256'))));
    expect(tmp.listSync(), isEmpty);
  });

  test('A3: tamanho diferente do manifesto é erro', () async {
    final zip = fakeInstaller();
    final m = await serve(zip, size: zip.length - 10);
    await expectLater(http.download(m.installer, tmp),
        throwsA(isA<UpdateError>().having((e) => e.message, 'message', contains('corrompido'))));
    final m2 = await serve(zip, size: zip.length + 10);
    await expectLater(http.download(m2.installer, tmp), throwsA(isA<UpdateError>()));
    expect(tmp.listSync().whereType<File>().where((f) => f.path.endsWith('.exe')), isEmpty);
  });

  test('A3: manifesto inválido, 404 e servidor fora viram UpdateError', () async {
    srv.bytes('/ruim.json', [123, 34]);
    await expectLater(http.fetchManifest(Uri.parse(srv.url('/ruim.json'))),
        throwsA(isA<UpdateError>().having((e) => e.message, 'message', contains('JSON'))));
    await expectLater(http.fetchManifest(Uri.parse(srv.url('/nada.json'))),
        throwsA(isA<UpdateError>().having((e) => e.message, 'message', contains('404'))));
    final port = srv.server.port;
    await srv.close();
    await expectLater(http.fetchManifest(Uri.parse('http://127.0.0.1:$port/m.json')),
        throwsA(isA<UpdateError>().having((e) => e.message, 'message', contains('sem conexão'))));
  });

  test('A3: cancelar no meio do download para sem deixar pacote pronto', () async {
    final zip = List<int>.generate(64 * 200, (i) => i % 251);
    final m = await serve(zip, slow: true);
    final token = CancelToken();
    var got = 0;
    final fut = http.download(m.installer, tmp, token: token, onProgress: (r, t) {
      got = r;
      if (r >= 256) token.cancel();
    });
    await expectLater(fut, throwsA(isA<UpdateCancelled>()));
    expect(got, lessThan(zip.length));
    expect(File(p.join(tmp.path, 'playvs-setup-0.2.0.exe')).existsSync(), isFalse);
  });
}
