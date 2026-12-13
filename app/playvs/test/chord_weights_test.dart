// Spec 0008, A13: pesos do BTC baixados por um servidor local e conferidos pelo SHA-256.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/chord_model.dart';
import 'package:playvs/model/chord_weights.dart';
import 'package:playvs/update/fetch.dart';

void main() {
  late HttpServer server;
  late Directory dir;
  late List<int> body;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pesos');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) {
      req.response.contentLength = body.length;
      req.response.add(body);
      req.response.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });
  Uri url() => Uri.parse('http://127.0.0.1:${server.port}/$kChordWeightsFile');
  final http = UpdateHttp(policy: (_) => true);

  test('A13: arquivo com SHA-256 errado é recusado e não fica no disco', () async {
    body = List<int>.filled(kChordWeightsBytes, 7);
    final dest = p.join(dir.path, kChordWeightsFile);
    await expectLater(
      downloadChordWeights(dest, http: http, url: url()),
      throwsA(isA<UpdateError>().having((e) => e.message, 'mensagem', contains('SHA-256'))),
    );
    expect(File(dest).existsSync(), isFalse);
    expect(chordWeightsReady(dest), isFalse);
  });

  test('A13: arquivo diferente no disco é apagado; .parcial de uma queda também', () {
    final dest = p.join(dir.path, kChordWeightsFile);
    File(dest).writeAsBytesSync([1, 2, 3]);
    File('$dest.parcial').writeAsBytesSync([1]);
    expect(chordWeightsReady(dest), isFalse);
    expect(File(dest).existsSync(), isFalse);
    expect(File('$dest.parcial').existsSync(), isFalse);
  });

  test('A13: com o arquivo certo, baixa, confere e carrega', () async {
    final w = Platform.environment['PLAYVS_BTC_WEIGHTS'];
    if (w == null || !File(w).existsSync()) fail('PLAYVS_BTC_WEIGHTS não aponta para o btc-large-v1.bin');
    body = File(w).readAsBytesSync();
    final dest = p.join(dir.path, kChordWeightsFile);
    await downloadChordWeights(dest, http: http, url: url());
    expect(chordWeightsReady(dest), isTrue);
    expect(ChordModel.loadFile(dest).mean, closeTo(-2.228, 1e-3));
  });

  test('o endereço oficial é do GitHub (playvs-releases)', () {
    expect(kChordWeightsUrl.host, 'github.com');
    expect(kChordWeightsUrl.path, startsWith('/fabianoheringer/playvs-releases/releases/download/modelo-btc-v1/'));
  });
}
