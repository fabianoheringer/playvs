// Músicas sem pasta no aparelho (iPad depois de atualizar) voltam da biblioteca na nuvem.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/song_info.dart';
import 'package:playvs/storage/library_storage.dart';
import 'package:playvs/ui/site_recover.dart';

import 'helpers.dart';

LibrarySong _cloud(String id, String title) => LibrarySong(info: SongInfo(id: id, title: title), bytes: 1, version: 'v');

void main() {
  test('acha a música da nuvem pelo nome da pasta, com (2) ou pelo título', () {
    final list = [_cloud('a', 'Outra'), _cloud('b', 'Meu Respirar')];
    expect(matchCloudSong(list, '/x/biblioteca/Meu Respirar', 'qualquer')!.info.id, 'b');
    expect(matchCloudSong(list, '/x/biblioteca/Meu Respirar (2)', 'qualquer')!.info.id, 'b');
    expect(matchCloudSong(list, '/x/biblioteca/pasta-antiga', 'meu RESPIRAR')!.info.id, 'b');
    expect(matchCloudSong(list, '/x/biblioteca/nada', 'nada'), isNull);
  });

  test('pasta sumida: baixa de novo na mesma pasta; com a pasta, não baixa nada', () async {
    final r = makeRig(songs: 2);
    addTearDown(r.dispose);
    final s1 = r.c.songAt(0)!;
    Directory(s1.folder).deleteSync(recursive: true);
    expect(missingSongIds(r.c), [s1.id]);
    final baixou = <String>[];
    await recoverMissingSongs(
      r.c,
      list: () async => [_cloud('nuvem-1', 'Música 1'), _cloud('nuvem-2', 'Música 2')],
      sync: (id, dest) async {
        baixou.add('$id>$dest');
        Directory(dest).createSync(recursive: true);
        return true;
      },
      markImported: (_) {},
    );
    expect(baixou, ['nuvem-1>${s1.folder}']);
  });
}
