import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/pad_click.dart';
import 'package:playvs/ui/pad_click_screen.dart';

import 'helpers.dart';

void main() {
  testWidgets('aba Pad e Click: campos, envio de pad e erro de WAV ruim', (tester) async {
    final r = makeRig(songs: 1);
    addTearDown(r.dispose);
    final bad = File('${r.dir.path}/ruim.wav')..writeAsStringSync('nada');
    var next = bad.path;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PadClickScreen(c: r.c, pickPad: () async => next))));
    for (final k in ['pc-key', 'pc-mode', 'pc-bpm', 'pc-beats', 'pc-pad', 'pc-upload', 'pc-play', 'pc-stop']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const Key('pc-upload')));
    await tester.pump();
    expect(find.textContaining('não é um WAV'), findsOneWidget);
    expect(listUserPads(r.c.store.dir), isEmpty);
  });
}
