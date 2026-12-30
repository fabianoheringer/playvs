import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/pad_click.dart';
import 'package:playvs/ui/pad_click_screen.dart';

import 'helpers.dart';

void main() {
  testWidgets('aba Pad e Click: seções, 24 botões de tom e envio de pad com erro de WAV ruim', (tester) async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    final bad = File('${r.dir.path}/ruim.wav')..writeAsStringSync('nada');
    tester.view.physicalSize = const Size(1366, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PadClickScreen(c: r.c, pickPads: () async => [bad.path]))));
    expect(find.text('Click'), findsOneWidget);
    expect(find.textContaining('Pad  ·  tom'), findsOneWidget);
    for (final k in kKeys) {
      expect(find.byKey(Key('pc-key-$k')), findsOneWidget, reason: k);
      expect(find.byKey(Key('pc-key-${k}m')), findsOneWidget, reason: '${k}m');
    }
    // botões grandes para o palco
    expect(tester.getSize(find.byKey(const Key('pc-key-D'))).height, greaterThanOrEqualTo(56));
    for (final k in ['pc-bpm', 'pc-beats', 'pc-upload', 'pc-play', 'pc-stop', 'pc-new-track', 'pc-add-pad', 'pc-layer-app']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    // um botão só; a pessoa escolhe arquivos ou pasta
    await tester.tap(find.byKey(const Key('pc-upload')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pc-upload-folder')), findsOneWidget);
    await tester.tap(find.byKey(const Key('pc-upload-files')));
    await tester.pumpAndSettle();
    expect(find.textContaining('não é um WAV'), findsOneWidget);
    expect(listUserPads(r.c.store.dir), isEmpty);
  });

  testWidgets('compasso é digitado como X/X e um inválido avisa', (tester) async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    tester.view.physicalSize = const Size(1366, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PadClickScreen(c: r.c))));
    expect(find.byType(DropdownButton<int>), findsOneWidget); // só o seletor de música
    await tester.enterText(find.byKey(const Key('pc-beats')), '7');
    await tester.tap(find.byKey(const Key('pc-play')));
    await tester.pump();
    expect(find.textContaining('Compasso inválido'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('pc-beats')), '6/8');
    await tester.tap(find.byKey(const Key('pc-play')));
    await tester.pump();
    expect(find.textContaining('Compasso inválido'), findsNothing);
  });
}
