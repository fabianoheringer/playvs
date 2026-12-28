// Spec 0014, A4: "BPM aqui" na Montagem cria a mudança no 1º compasso da seção e "Voltar" remove.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playvs/model/audio_analysis.dart';
import 'package:playvs/model/chord_chart.dart';
import 'package:playvs/model/song_info.dart';
import 'package:playvs/model/tempo_map.dart';
import 'package:playvs/ui/home.dart';

import 'helpers.dart';

ChordChart chart() => ChordChart.parse('''
bpm: 60
compasso: 4/4
inicio: 2
[Intro]
| G | D | Em | C |
[Ponte]
| G | D | Em | C |
''');

final headerScroll = find
    .descendant(of: find.byWidgetPredicate((w) => w is SizedBox && w.width == 230), matching: find.byType(Scrollable))
    .first;

void main() {
  testWidgets('BPM aqui na Ponte cria a mudança no compasso 4; remover volta ao de antes', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    final song = r.c.currentSong!;
    r.c.saveChart(song, chart());
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PlayvsApp(controller: r.c));
    await tester.tap(find.byKey(const Key('tab-Montagem')));
    await tester.pump();

    await tester.tap(find.byKey(const Key('arrange-section-1'))); // Ponte
    await tester.pump();
    final tempo = find.byKey(const Key('arrange-tempo'));
    await tester.scrollUntilVisible(tempo, 60, scrollable: headerScroll);
    tester.widget<ListTile>(tempo).onTap!(); // a 768 px de janela o fim do painel fica cortado
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '45');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final got = r.c.chartFor(song)!;
    expect(got.tempoChanges, const [TempoChange(4, 45)]);
    expect(readSongInfo(song.folder)!.tempoChanges, const [TempoChange(4, 45)]);
    // 60 BPM nos 4 primeiros compassos (4 s cada), depois 45 BPM.
    expect(got.barStartSeconds(4), closeTo(2 + 16, 1e-9));
    expect(got.barStartSeconds(5), closeTo(2 + 16 + 4 * 60 / 45, 1e-9));

    final remove = find.byKey(const Key('arrange-tempo-remove-4'));
    await tester.scrollUntilVisible(remove, -60, scrollable: headerScroll);
    tester.widget<IconButton>(remove).onPressed!();
    await tester.pump();
    expect(r.c.chartFor(song)!.tempoChanges, isEmpty);
    expect(readSongInfo(song.folder)!.tempoChanges, isEmpty);
  });

  testWidgets('A6: o plano achado pelo click só muda algo quando a pessoa aplica', (tester) async {
    final r = makeRig();
    addTearDown(r.dispose);
    final song = r.c.currentSong!;
    song.analysis = SongAnalysis(
        bpm: 85, bpmSource: 'click', tempoVaries: true, tempoPlan: TempoPlan(92, const [TempoChange(10, 78)]));
    r.c.saveChart(song, chart());
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(PlayvsApp(controller: r.c));
    await tester.tap(find.byKey(const Key('tab-Montagem')));
    await tester.pump();
    expect(r.c.chartFor(song)!.tempoChanges, isEmpty, reason: 'só sugere');

    final apply = find.byKey(const Key('arrange-use-tempo-plan'));
    await tester.scrollUntilVisible(apply, 60, scrollable: headerScroll);
    tester.widget<TextButton>(apply).onPressed!();
    await tester.pump();
    expect(r.c.chartFor(song)!.tempoChanges, const [TempoChange(10, 78)]);
    expect(readSongInfo(song.folder)!.bpm, 92);
    expect(readSongInfo(song.folder)!.tempoChanges, const [TempoChange(10, 78)]);
  });
}
