// Ajudantes dos testes: músicas falsas numa pasta temporária e o controlador com o motor falso.
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:playvs/controller/show_controller.dart';
import 'package:playvs/engine/fake_engine.dart';
import 'package:playvs/model/app_data.dart';
import 'package:playvs/model/importer.dart';
import 'package:playvs/model/store.dart';

class Rig {
  Rig(this.dir, this.engine, this.c);
  final Directory dir;
  final FakeEngine engine;
  final ShowController c;
  String manifest(int k) => p.join(dir.path, 'musica-$k', kManifestName);
  void dispose() {
    c.dispose();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

List<StemInfo> standardStems() => [
      StemInfo(id: 'click', file: 'click.wav', role: 'click', bus: 0),
      StemInfo(id: 'guia', file: 'guia.wav', role: 'guide', bus: 0),
      StemInfo(id: 'baixo', file: 'baixo.wav', role: 'baixo', bus: 1),
      StemInfo(id: 'teclas', file: 'teclas.wav', role: 'teclas', bus: 1, channels: 2),
    ];

/// [songs] músicas de [seconds] s; transições por índice (padrão "parar").
Rig makeRig({
  int songs = 3,
  int seconds = 60,
  Map<int, String> transitions = const {},
  FakeEngine? engine,
  WaveformLoader? waveformLoader,
}) {
  final dir = Directory.systemTemp.createTempSync('playvs-teste-');
  final e = engine ?? FakeEngine();
  final data = AppData();
  final setlist = Setlist(id: 'sl', name: 'Culto de domingo');
  for (var k = 1; k <= songs; k++) {
    final folder = p.join(dir.path, 'musica-$k');
    Directory(folder).createSync();
    final song = Song(
      id: 's$k',
      title: 'Música $k',
      folder: folder,
      manifestPath: p.join(folder, kManifestName),
      frames: 48000 * seconds,
      stems: standardStems(),
    );
    data.songs[song.id] = song;
    e.songs[song.manifestPath] = FakeSong(song.frames, title: song.title, stems: [for (final x in song.stems) {'id': x.id, 'role': x.role, 'bus': x.bus}]);
    setlist.entries.add(SetlistEntry(songId: song.id, transition: transitions[k - 1] ?? Transition.stop));
  }
  data.setlists.add(setlist);
  data.currentSetlistId = setlist.id;
  final store = AppStore(p.join(dir.path, 'dados'));
  final c = ShowController(engine: e, store: store, data: data, autoPoll: false, waveformLoader: waveformLoader);
  return Rig(dir, e, c);
}
