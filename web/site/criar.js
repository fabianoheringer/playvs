'use strict';
// "Criar nova música" (spec 0013): regras puras para escolher stems de arquivos soltos ou de um .zip.
// As mesmas regras do app (app/playvs/lib/model/zip_import.dart). Sem DOM, para testar no Node.
(function (raiz) {
  const MAX_STEMS = 64;
  const MAX_BYTES = 4 * 1024 * 1024 * 1024;
  const MAX_ZIP_NO_NAVEGADOR = 1.5 * 1024 * 1024 * 1024; // o zip inteiro precisa caber na memória do navegador

  class ErroZip extends Error {}

  const ehAudio = (n) => /\.(wav|mp3|flac)$/i.test(n);
  const ultimo = (n) => n.split(/[\\/]/).filter(Boolean).pop() || '';

  function sugereTipo(nome) {
    const b = nome.replace(/\.[^.]+$/, '').toLowerCase();
    if (/\b(click|clique|metronomo|metrônomo|metronome)\b/.test(b)) return 'click';
    if (/\b(guia|guide|cue|cues)\b/.test(b) || b.includes('voz guia')) return 'guia';
    return 'banda';
  }

  function inseguro(n) {
    if (/^([a-zA-Z]:|[\\/])/.test(n)) return true;
    return n.split(/[\\/]/).includes('..');
  }

  function ignorada(n) {
    const partes = n.split(/[\\/]/).filter(Boolean);
    if (partes.includes('__MACOSX')) return true;
    const f = partes[partes.length - 1] || '';
    return f.startsWith('.') || f.toLowerCase() === 'thumbs.db' || f.toLowerCase() === 'desktop.ini';
  }

  // entradas: [{ name, size, isFile }]. Devolve { stems: [{entry,name,size,kind}], ignorados: n }.
  function escolheEntradas(entradas) {
    let total = 0;
    const stems = [];
    const usados = new Set();
    let ignorados = 0;
    for (const e of entradas) {
      if (inseguro(e.name)) throw new ErroZip('O .zip tem um caminho inseguro ("' + e.name + '"). Não abri.');
      total += e.size;
      if (total > MAX_BYTES) throw new ErroZip('O .zip passa de 4 GB descompactado. Não abri.');
      if (!e.isFile || ignorada(e.name) || !ehAudio(e.name)) { ignorados++; continue; }
      let nome = ultimo(e.name);
      let n = nome;
      for (let k = 2; usados.has(n.toLowerCase()); k++) n = nome.replace(/(\.[^.]+)$/, ' (' + k + ')$1');
      usados.add(n.toLowerCase());
      stems.push({ entry: e.name, name: n, size: e.size, kind: sugereTipo(n) });
    }
    if (stems.length > MAX_STEMS) throw new ErroZip('O .zip tem mais de ' + MAX_STEMS + ' arquivos de áudio. Não abri.');
    return { stems, ignorados };
  }

  const api = { MAX_STEMS, MAX_BYTES, MAX_ZIP_NO_NAVEGADOR, ErroZip, ehAudio, sugereTipo, escolheEntradas };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else raiz.Criar = api;
})(typeof self !== 'undefined' ? self : globalThis);
