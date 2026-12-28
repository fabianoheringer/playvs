// Login na entrada do app: sem sessão só a tela de login aparece; com a sessão guardada o app abre
// sem rede; sair da conta volta para o login sem desmontar o app (a Montagem em edição fica).
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/storage/secret_box.dart';
import 'package:playvs/storage/site_session.dart';
import 'package:playvs/ui/login_gate.dart';

/// Deixa a rede de verdade andar e atualiza a tela até o que se espera aparecer.
Future<void> settle(WidgetTester t, Finder f) async {
  for (var i = 0; i < 200 && f.evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
  }
}

void main() {
  late Directory tmp;
  setUp(() {
    HttpOverrides.global = null; // o teste usa um servidor local de verdade (o padrão do flutter_test devolve 400)
    tmp = Directory.systemTemp.createTempSync('gate');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  SiteSession session({bool saved = false, String api = 'http://localhost:1'}) {
    final store = SiteTokenStore(p.join(tmp.path, 'd'), box: PlainSecretBox());
    if (saved) store.save({'token': 't', 'email': 'a@b.c', 'name': 'A'});
    return SiteSession(store, api: api, http: HttpClient()..idleTimeout = Duration.zero); // sem conexão ociosa: não deixa timer pendente
  }

  Widget app(SiteSession s) => MaterialApp(home: LoginGate(session: s, child: const Scaffold(body: Text('app aberto', key: Key('app')))));

  testWidgets('sem sessão: mostra o login e esconde o app', (t) async {
    await t.pumpWidget(app(session()));
    expect(find.byKey(const Key('login-enter')), findsOneWidget);
    expect(find.byKey(const Key('app')), findsNothing); // Offstage não aparece
    expect(find.textContaining('primeiro acesso'), findsOneWidget);
  });

  testWidgets('com sessão guardada: abre o app direto, sem rede', (t) async {
    await t.pumpWidget(app(session(saved: true)));
    expect(find.byKey(const Key('app')), findsOneWidget);
    expect(find.byKey(const Key('login-enter')), findsNothing);
  });

  testWidgets('sair da conta volta ao login e o app continua montado', (t) async {
    final s = session(saved: true);
    await t.pumpWidget(app(s));
    await t.runAsync(s.signOut);
    await t.pump();
    expect(find.byKey(const Key('login-enter')), findsOneWidget);
    expect(find.byKey(const Key('app'), skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key('app')), findsNothing);
  });

  testWidgets('entrar com senha errada avisa; com a certa abre o app', (t) async {
    final server = (await t.runAsync(() => HttpServer.bind('localhost', 0)))!;
    addTearDown(() => server.close(force: true));
    server.listen((r) async {
      final b = jsonDecode(await utf8.decodeStream(r)) as Map<String, dynamic>;
      final ok = b['senha'] == 'certa';
      r.response.statusCode = ok ? 200 : 401;
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode(ok ? {'token': 'x', 'usuario': {'email': b['email'], 'nome': 'N'}} : {'error': 'credenciais_invalidas'}));
      await r.response.close();
    });
    await t.pumpWidget(app(session(api: 'http://localhost:${server.port}')));
    await t.enterText(find.byKey(const Key('login-email')), 'a@b.c');
    await t.enterText(find.byKey(const Key('login-pass')), 'errada');
    await t.tap(find.byKey(const Key('login-enter')));
    await settle(t, find.byKey(const Key('login-error')));
    final shown = find.byKey(const Key('login-error')).evaluate().isEmpty ? '(nada)' : (t.widget<Text>(find.byKey(const Key('login-error'))).data ?? '');
    expect(shown, 'E-mail ou senha incorretos.');
    expect(find.byKey(const Key('app')), findsNothing);
    await t.enterText(find.byKey(const Key('login-pass')), 'certa');
    await t.tap(find.byKey(const Key('login-enter')));
    await settle(t, find.byKey(const Key('app')));
    expect(find.byKey(const Key('app')), findsOneWidget);
    expect(find.byKey(const Key('login-enter')), findsNothing);
    await t.pump(const Duration(seconds: 1)); // o timer de conexão ociosa do HttpClient
  });
}
