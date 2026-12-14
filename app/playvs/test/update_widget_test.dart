// Spec 0005: A1 (versão na barra e janela de notas), A2 (aviso sem janela que abre sozinha),
// A6 ("O que mudou" ao abrir) e R5 (a janela não abre tocando e fecha se a música começar).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playvs/ui/home.dart';
import 'package:playvs/update/release_notes.dart';
import 'package:playvs/update/semver.dart';
import 'package:playvs/update/update_controller.dart';

import 'helpers.dart';
import 'update_controller_test.dart' show FakeHttp;
import 'update_test_helpers.dart';

final bundled = parseReleaseNotes('''
## 0.1.0 – 13/12/2026
- Primeira versão para testadores
## 0.0.9 – 01/12/2026
- Protótipo
''');

Future<UpdateController> pumpWithUpdates(WidgetTester tester, Rig r, FakeHttp http) async {
  tester.view.physicalSize = const Size(1366, 768);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final u = UpdateController(
    show: r.c,
    platform: FakePlatform(r.dir),
    bundledNotes: bundled,
    http: http,
    manifestUrl: Uri.parse('http://127.0.0.1:1/m.json'),
    current: SemVer(0, 1, 0),
  );
  addTearDown(u.dispose);
  await tester.pumpWidget(PlayvsApp(controller: r.c, updates: u));
  await tester.pump();
  return u;
}

void main() {
  testWidgets('A1: a barra mostra a versão e a janela mostra as notas embutidas', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    r.c.data.lastSeenVersion = '0.1.0';
    await pumpWithUpdates(tester, r, FakeHttp(manifestFor(fakeInstaller())));
    expect(find.text('v0.1.0'), findsOneWidget);
    expect(find.byKey(const Key('update-dialog')), findsNothing);
    await tester.tap(find.byKey(const Key('version-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-dialog')), findsOneWidget);
    expect(find.textContaining('Nesta versão (0.1.0)'), findsOneWidget);
    expect(find.text('Primeira versão para testadores'), findsOneWidget);
    expect(find.text('Protótipo'), findsNothing);
    await tester.tap(find.byKey(const Key('update-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-dialog')), findsNothing);
  });

  testWidgets('A1/A2: versão nova acende o aviso sem abrir janela; a janela mostra notas, tamanho e Atualizar',
      (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    r.c.data.lastSeenVersion = '0.1.0';
    final u = await pumpWithUpdates(tester, r, FakeHttp(manifestFor(fakeInstaller())));
    await tester.runAsync(u.check);
    await tester.pump();
    expect(find.text('Nova versão 0.2.0'), findsOneWidget);
    expect(find.byKey(const Key('update-dialog')), findsNothing, reason: 'nada abre sozinho');
    await tester.tap(find.byKey(const Key('version-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-available')), findsOneWidget);
    expect(find.textContaining('MB'), findsWidgets);
    expect(find.textContaining('Novidades da 0.2.0'), findsOneWidget);
    expect(find.text('Novidade da 0.2.0'), findsOneWidget);
    expect(find.text('Correção da 0.1.1'), findsOneWidget);
    expect(find.byKey(const Key('update-download')), findsOneWidget);
  });

  testWidgets('A6: depois de atualizar, "O que mudou" abre sozinho com as notas novas', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    r.c.data.lastSeenVersion = '0.0.9';
    await pumpWithUpdates(tester, r, FakeHttp(manifestFor(fakeInstaller())));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-dialog')), findsOneWidget);
    expect(find.text('O que mudou no PlayTracks 0.1.0'), findsOneWidget);
    expect(find.text('Primeira versão para testadores'), findsOneWidget);
    expect(find.text('Protótipo'), findsNothing);
    expect(r.c.data.lastSeenVersion, '0.1.0');
  });

  testWidgets('R5: tocando a janela não abre; aberta, fecha quando a música começa', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    r.c.data.lastSeenVersion = '0.1.0';
    await tester.runAsync(() => r.c.openDevice());
    await pumpWithUpdates(tester, r, FakeHttp(manifestFor(fakeInstaller())));

    await tester.tap(find.byKey(const Key('version-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('update-dialog')), findsOneWidget);
    await tester.runAsync(() => r.c.play());
    r.c.poll();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(r.c.isPlaying, isTrue);
    expect(find.byKey(const Key('update-dialog')), findsNothing);

    await tester.tap(find.byKey(const Key('version-button')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('update-dialog')), findsNothing);
    expect(r.c.alert!.text, contains('Pare a música'));
  });
}
