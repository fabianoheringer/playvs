// Spec 0013 (site): regras de stems do "Criar nova música" (criar.js), iguais às do app.
import { describe, expect, it } from 'vitest';
import { createRequire } from 'node:module';

const C = createRequire(import.meta.url)('../../site/criar.js');
const f = (name, size = 10) => ({ name, size, isFile: true });

describe('criar.js', () => {
  it('A2: só WAV/MP3; ignora pastas, ocultos, __MACOSX, Thumbs.db e outros; usa o último segmento', () => {
    const r = C.escolheEntradas([
      f('Multi/Bateria.wav'), f('Multi/Click.mp3'), f('Multi/Voz guia.WAV'), f('Multi/capa.png'),
      { name: 'Multi/', size: 0, isFile: false }, f('__MACOSX/Multi/._Bateria.wav'), f('Multi/.oculto.wav'), f('Thumbs.db'),
    ]);
    expect(r.stems.map((s) => s.name)).toEqual(['Bateria.wav', 'Click.mp3', 'Voz guia.WAV']);
    expect(r.stems.map((s) => s.kind)).toEqual(['banda', 'click', 'guia']);
    expect(r.ignorados).toBe(5);
  });
  it('spec 0016 A7: .flac solto ou no zip entra na lista, com o tipo pelo nome', () => {
    const r = C.escolheEntradas([f('Multi/Bateria.flac'), f('Multi/Click.FLAC'), f('Multi/capa.png')]);
    expect(r.stems.map((s) => s.name)).toEqual(['Bateria.flac', 'Click.FLAC']);
    expect(r.stems.map((s) => s.kind)).toEqual(['banda', 'click']);
  });
  it('A3: caminho inseguro recusa o zip todo', () => {
    for (const n of ['../x.wav', 'a/../../x.wav', '/etc/x.wav', 'C:\\x.wav']) {
      expect(() => C.escolheEntradas([f('ok.wav'), f(n)])).toThrow(/inseguro/);
    }
  });
  it('A4: mais de 64 stems ou mais de 4 GB recusa', () => {
    expect(() => C.escolheEntradas(Array.from({ length: 65 }, (_, i) => f('s' + i + '.wav')))).toThrow(/64/);
    expect(C.escolheEntradas(Array.from({ length: 64 }, (_, i) => f('s' + i + '.wav'))).stems).toHaveLength(64);
    expect(() => C.escolheEntradas([f('a.wav', 3e9), f('b.wav', 2e9)])).toThrow(/4 GB/);
  });
  it('nomes repetidos em pastas diferentes ganham " (2)"', () => {
    const r = C.escolheEntradas([f('a/Click.wav'), f('b/click.wav')]);
    expect(r.stems.map((s) => s.name)).toEqual(['Click.wav', 'click (2).wav']);
  });
  it('sugere o tipo pelo nome', () => {
    expect(C.sugereTipo('Click.wav')).toBe('click');
    expect(C.sugereTipo('Metrônomo.wav')).toBe('click');
    expect(C.sugereTipo('Voz Guia.mp3')).toBe('guia');
    expect(C.sugereTipo('Guitarra 2.wav')).toBe('banda');
  });
});
