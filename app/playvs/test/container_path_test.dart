// iOS: caminhos do app.json de um contêiner antigo passam para o atual.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:playvs/model/container_path.dart';

void main() {
  const oldRoot = '/private/var/mobile/Containers/Data/Application/6C866DE8-3957-4E5E-A9BF-6B79342C70B5';
  const newRoot = '/private/var/mobile/Containers/Data/Application/11111111-2222-3333-4444-555555555555';
  test('troca o contêiner antigo pelo atual', () {
    expect(rebaseContainerPath('$oldRoot/Library/Application Support/playvs/biblioteca/x', root: newRoot),
        '$newRoot/Library/Application Support/playvs/biblioteca/x');
  });
  test('dados que ficavam em tmp/.playvs passam para Library/Application Support/playvs', () {
    expect(rebaseContainerPath('$newRoot/tmp/.playvs/biblioteca/x', root: newRoot),
        '$newRoot/Library/Application Support/playvs/biblioteca/x');
  });
  test('o mesmo contêiner e caminhos de fora ficam como estão', () {
    expect(rebaseContainerPath('$newRoot/a', root: newRoot), '$newRoot/a');
    expect(rebaseContainerPath('C:\\Musicas\\a', root: newRoot), 'C:\\Musicas\\a');
  });
  test('currentContainerRoot lê o HOME do iOS', () {
    expect(currentContainerRoot(env: {'HOME': '$newRoot/tmp'}, isIos: true), newRoot);
    expect(currentContainerRoot(env: {'HOME': '$newRoot/tmp'}, isIos: false), isNull);
  });
  test('nota do contêiner: primeira vez, igual e mudou', () {
    final d = Directory.systemTemp.createTempSync('playvs-cont-').path;
    addTearDown(() => Directory(d).deleteSync(recursive: true));
    expect(noteContainerChange(d, root: oldRoot), contains('primeira vez'));
    expect(noteContainerChange(d, root: oldRoot), startsWith('igual'));
    expect(noteContainerChange(d, root: newRoot), startsWith("MUDOU: 342C70B5 → 55555555"));
  });
  test('prefixo do contêiner não bate: acha a pasta pelo caminho dentro da pasta de dados atual', () {
    final d = Directory.systemTemp.createTempSync('playvs-dados-').path;
    addTearDown(() => Directory(d).deleteSync(recursive: true));
    Directory('$d/biblioteca/Meu Respirar').createSync(recursive: true);
    const stale = '/outro/lugar/Library/Application Support/playvs/biblioteca/Meu Respirar';
    expect(rebaseContainerPath(stale, root: null, dataDir: d), '$d/biblioteca/Meu Respirar');
    // Se também não existe lá, o caminho fica como está.
    expect(rebaseContainerPath('$stale/nao-existe', root: null, dataDir: d), '$stale/nao-existe');
  });
  test('HOME em formato desconhecido: o contêiner é o HOME sem o /tmp', () {
    expect(currentContainerRoot(env: {'HOME': '/dados/app/tmp'}, isIos: true), '/dados/app');
    expect(currentContainerRoot(env: {'HOME': '/dados/app'}, isIos: true), '/dados/app');
  });
  test('HOME nulo (iPad): usa a pasta tmp do sistema', () {
    expect(currentContainerRoot(env: {}, isIos: true, systemTmp: '$newRoot/tmp'), newRoot);
    expect(currentContainerRoot(env: {}, isIos: true), isNull);
  });
}
