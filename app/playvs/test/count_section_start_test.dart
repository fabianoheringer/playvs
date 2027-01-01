// Spec 0020, R3b: a 1ª seção "Contagem" é o início da música (a marca "Início" da cifra): o áudio
// antes dela não toca e nada é apagado.
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  test('com a seção Contagem, carregar começa no Início da cifra; sem ela, no começo dos arquivos', () async {
    final r = makeRig(seconds: 60);
    addTearDown(r.dispose);
    await r.c.openDevice();
    final song = r.c.currentSong!;
    expect(r.c.beginFrame(song), 0);

    final err = r.c.loadChartText(song, 'bpm: 120\ncompasso: 4/4\ninicio: 10\n[Contagem]\n| - | - |\n[Intro]\n| G | D |\n');
    expect(err, isNull);
    expect(r.c.beginFrame(song), 48000 * 10);
    r.engine.calls.clear();
    await r.c.selectSong(0);
    expect(r.engine.calls, ['set_playlist:${r.manifest(1)}@${48000 * 10}']);

    // Pedir uma posição explícita (Montagem) continua valendo, mesmo antes do Início.
    r.engine.calls.clear();
    await r.c.seekCurrent(3);
    expect(r.engine.calls, ['set_playlist:${r.manifest(1)}@${48000 * 3}']);

    // Só uma seção chamada Contagem não é balizador.
    r.c.loadChartText(song, 'bpm: 120\ncompasso: 4/4\ninicio: 10\n[Contagem]\n| - |\n');
    expect(r.c.beginFrame(song), 0);
  });
}
