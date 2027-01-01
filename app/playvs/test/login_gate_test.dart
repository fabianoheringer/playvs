// Login na entrada do app: sem sessão só a tela de login aparece; com a sessão guardada o app abre
// sem rede; sair da conta volta para o login sem desmontar o app (a Montagem em edição fica).
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playvs/storage/secret_box.dart';
import 'package:playvs/storage/site_session.dart';
import 'package:playvs/ui/login_gate.dart';

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('gate');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  SiteSession session({bool saved = false, String api = 'http://localhost:1'}) {
    final store = SiteTokenStore(p.join(tmp.path, 'd'), box: PlainSecretBox());
    if (saved) store.save({'token': 't', 'email': 'a@b.c', 'name': 'A'});
    return SiteSession(store, api: api);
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

  testWidgets('senha errada avisa na tela; a certa abre o app', (t) async {
    final s = _FakeSession(SiteTokenStore(p.join(tmp.path, 'f'), box: PlainSecretBox()));
    await t.pumpWidget(app(s));
    await t.enterText(find.byKey(const Key('login-email')), 'a@b.c');
    await t.enterText(find.byKey(const Key('login-pass')), 'errada');
    await t.tap(find.byKey(const Key('login-enter')));
    await t.pump();
    await t.pump();
    expect(find.text('E-mail ou senha incorretos.'), findsOneWidget);
    expect(find.byKey(const Key('app')), findsNothing);
    await t.enterText(find.byKey(const Key('login-pass')), 'certa');
    await t.tap(find.byKey(const Key('login-enter')));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('app')), findsOneWidget);
    expect(find.byKey(const Key('login-enter')), findsNothing);
  });
}

/// Sessão sem rede: só a senha "certa" entra (a conversa de verdade com o site é testada em
/// cloud_storage_test.dart; aqui o que importa é a tela).
class _FakeSession extends SiteSession {
  _FakeSession(super.store);
  @override
  Future<void> signIn(String email, String password) async {
    if (password != 'certa') throw SiteException('E-mail ou senha incorretos.');
    signedInNotifier.value = true;
  }
}
