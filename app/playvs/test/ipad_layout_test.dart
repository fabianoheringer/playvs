// Layout do iPad (1024x768 pt, paisagem): nenhuma tela estoura o espaço (sem RenderFlex overflow).
// Com PLAYVS_SHOTS=<pasta> grava também um PNG de cada tela, para conferir à vista.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playvs/controller/show_controller.dart';
import 'package:playvs/ui/home.dart';

import 'helpers.dart';

Future<void> _fonts() async {
  final roboto = FontLoader('Roboto');
  final dir = Platform.environment['FLUTTER_ROOT'] ?? '/tmp/flutter';
  for (final w in ['Regular', 'Medium', 'Bold', 'Black']) {
    final f = File('$dir/bin/cache/artifacts/material_fonts/Roboto-$w.ttf');
    if (f.existsSync()) roboto.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
  }
  await roboto.load();
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '/tmp/flutter';
  final icons = File('$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final l = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await l.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_fonts);
  saidasAvisoInteiro();
  for (final tab in ['Palco', 'Mixer', 'Setlist', 'Saídas', 'Montagem']) {
    testWidgets('iPad 1024x768: $tab sem estourar', (tester) async {
      final r = makeRig(songs: 4);
      addTearDown(r.dispose);
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(key: key, child: PlayvsApp(controller: r.c)));
      await tester.pump();
      await tester.tap(find.text(tab).first);
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      final dir = Platform.environment['PLAYVS_SHOTS'];
      if (dir != null) {
        await tester.runAsync(() async {
          final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final img = await b.toImage();
          final data = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$dir/$tab.png').writeAsBytesSync(data!.buffer.asUint8List());
        });
      }
    });
  }
}

void saidasAvisoInteiro() {
  testWidgets('Saídas: tocar no aviso cortado abre a mensagem inteira', (tester) async {
    final r = makeRig(songs: 2);
    addTearDown(r.dispose);
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PlayvsApp(controller: r.c));
    await tester.pump();
    await tester.tap(find.text('Saídas').first);
    await tester.pump(const Duration(milliseconds: 600));
    final longo = 'Não deu para carregar "Música 1": ${'caminho/muito/longo/' * 8}motivo-final';
    r.c.alert = StatusAlert(AlertLevel.error, longo);
    r.c.poll();
    await tester.pump();
    await tester.tap(find.byKey(const Key('status-alert')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(longo), findsWidgets);
    expect(find.byKey(const Key('status-alert-full')), findsOneWidget);
  });
}
