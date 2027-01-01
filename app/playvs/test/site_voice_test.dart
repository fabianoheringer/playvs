// Spec 0020: voz da guia pelo site (Google no servidor) e reserva pela voz do aparelho.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/model/pad_click.dart' show wavFloat32;
import 'package:playvs/model/synth_guide.dart';
import 'package:playvs/platform/site_voice.dart';
import 'package:playvs/storage/secret_box.dart';
import 'package:playvs/storage/site_session.dart';

class FakeSite {
  late HttpServer server;
  String get base => 'http://localhost:${server.port}';
  int status = 200;
  String error = '';
  final pedidos = <Map<String, dynamic>>[];

  Future<void> start() async {
    server = await HttpServer.bind('localhost', 0);
    server.listen((r) async {
      final body = utf8.decode(await r.fold<List<int>>([], (a, b) => a..addAll(b)));
      r.response.statusCode = 200;
      if (r.uri.path == '/api/login') {
        r.response.headers.contentType = ContentType.json;
        r.response.write(jsonEncode({'token': 't', 'usuario': {'email': 'a@ex.com', 'nome': 'A'}}));
      } else if (r.uri.path == '/api/voz') {
        pedidos.add({...jsonDecode(body) as Map<String, dynamic>, 'auth': r.headers.value('authorization')});
        if (status != 200) {
          r.response.statusCode = status;
          r.response.headers.contentType = ContentType.json;
          r.response.write(jsonEncode({'error': error}));
        } else {
          // 0,4 s a 48 kHz: um pulso de 0,5 com silêncio nas pontas, para conferir o aparo.
          final x = Float32List(19200)..fillRange(4800, 14400, 0.5);
          r.response.headers.contentType = ContentType('audio', 'wav');
          r.response.add(wavFloat32(x));
        }
      } else {
        r.response.statusCode = 404;
      }
      await r.response.close();
    });
  }
}

void main() {
  late Directory tmp;
  late FakeSite site;
  late SiteSession session;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('playvs-voz-');
    site = FakeSite();
    await site.start();
    session = SiteSession(SiteTokenStore(p.join(tmp.path, 'd'), box: PlainSecretBox()), api: site.base);
    await session.signIn('a@ex.com', 'x');
  });
  tearDown(() async {
    await site.server.close(force: true);
    tmp.deleteSync(recursive: true);
  });

  test('pede ao site com o token da conta, apara o silêncio e normaliza o pico em 0,9', () async {
    final x = await speakViaSite(session, 'Refrão!', tmpDir: tmp.path, voice: 'pt-BR-Chirp3-HD-Puck', rate: 1.2);
    expect(site.pedidos.single, {'text': 'Refrão!', 'rate': 1.2, 'voice': 'pt-BR-Chirp3-HD-Puck', 'auth': 'Bearer t'});
    expect(x.length, 9600);
    expect(x.reduce((a, b) => a.abs() > b.abs() ? a : b), closeTo(0.9, 1e-6));
  });

  test('erro do site vira SiteException com a mensagem em português', () async {
    site
      ..status = 429
      ..error = 'limite_diario';
    await expectLater(speakViaSite(session, 'Ponte', tmpDir: tmp.path),
        throwsA(isA<SiteException>().having((e) => e.message, 'mensagem', contains('limite diário'))));
  });

  test('reserva: site fora na 1ª fala leva a geração toda para a voz do aparelho', () async {
    site
      ..status = 503
      ..error = 'voz_nao_configurada';
    final aparelho = <String>[];
    final v = FallbackVoice(
      site: (t) => speakViaSite(session, t, tmpDir: tmp.path),
      device: (t) async {
        aparelho.add(t);
        return Float64List(10)..fillRange(0, 10, 0.5);
      },
    );
    await v.speak('Intro');
    await v.speak('Verso 1');
    expect(aparelho, ['Intro', 'Verso 1']);
    expect(site.pedidos, hasLength(1)); // não insiste no site depois de cair
    expect(v.fallbackReason, contains('voz do site'));
  });

  test('com o site respondendo, a voz do aparelho não é usada; falha no meio vira erro', () async {
    final v = FallbackVoice(
      site: (t) => speakViaSite(session, t, tmpDir: tmp.path),
      device: (t) async => throw StateError('não deveria'),
    );
    await v.speak('Intro');
    expect(v.fallbackReason, isNull);
    site
      ..status = 502
      ..error = 'voz_falhou';
    await expectLater(v.speak('Verso 1'), throwsA(isA<SynthGuideError>()));
  });

  test('os números da contagem seguem a mesma escolha de voz: nunca misturam site e aparelho', () async {
    var siteCalls = 0;
    final aparelho = <String>[];
    final v = FallbackVoice(
      site: (t) async {
        siteCalls++;
        throw SiteException('sem internet');
      },
      siteCount: (t) async {
        siteCalls++;
        return Float64List(10)..fillRange(0, 10, 0.5);
      },
      device: (t) async {
        aparelho.add(t);
        return Float64List(10)..fillRange(0, 10, 0.5);
      },
    );
    await v.speak('Intro'); // o site falhou: a geração toda vai para o aparelho
    await v.speakCount('Um');
    expect(aparelho, ['Intro', 'Um']);
    expect(siteCalls, 1);
  });
}
