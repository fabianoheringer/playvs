import { corpo, erro, json } from './http';
import type { Dropbox } from './dropbox';
import { apagaArquivosDe } from './files';
import type { Usuario } from './index';

// Mesmos nomes de campo do `playvs-song.json` do app (app/playvs/lib/model/song_info.dart).
export const FORMATO = 1;
const MAX_CIFRA = 200_000;
const LIXEIRA_MS = 30 * 24 * 3600 * 1000;
const CONHECIDOS = new Set([
  'format', 'id', 'title', 'artist', 'genre', 'originalKey', 'bpm', 'timeSignature',
  'durationSeconds', 'language', 'tags', 'notes', 'updatedAt',
]);

interface Linha {
  id: string; dono_id: string; title: string; artist: string; genre: string; original_key: string;
  bpm: number | null; time_signature: string; duration_seconds: number | null; language: string;
  tags: string; notes: string; extra: string; criado_em: number; alterado_em: number; excluido_em: number | null;
  n_arq?: number; bytes_arq?: number; cifra?: string; cifra_rev?: number; cifra_em?: number | null;
}

const CONTAGEM = ', (SELECT COUNT(*) FROM arquivos a WHERE a.musica_id = musicas.id AND a.estado = \'ok\') AS n_arq, (SELECT COALESCE(SUM(a.tamanho), 0) FROM arquivos a WHERE a.musica_id = musicas.id AND a.estado = \'ok\') AS bytes_arq';
export const COLUNAS = 'id, dono_id, title, artist, genre, original_key, bpm, time_signature, duration_seconds, language, tags, notes, extra, criado_em, alterado_em, excluido_em';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const dto = (l: Linha) => ({
  id: l.id,
  ownerId: l.dono_id,
  title: l.title,
  artist: l.artist,
  genre: l.genre,
  originalKey: l.original_key,
  bpm: l.bpm,
  timeSignature: l.time_signature,
  durationSeconds: l.duration_seconds,
  language: l.language,
  tags: JSON.parse(l.tags) as string[],
  notes: l.notes,
  updatedAt: new Date(l.alterado_em).toISOString(),
  createdAt: new Date(l.criado_em).toISOString(),
  deletedAt: l.excluido_em ? new Date(l.excluido_em).toISOString() : null,
  fileCount: l.n_arq ?? 0,
  totalBytes: l.bytes_arq ?? 0,
});

/** O que vai no playvs-song.json: os campos do app, os desconhecidos preservados e o dono. */
export const arquivo = (l: Linha) => {
  const { createdAt: _c, deletedAt: _d, fileCount: _f, totalBytes: _t, ...base } = dto(l);
  return { ...(JSON.parse(l.extra) as object), format: FORMATO, ...base, ownerId: l.dono_id };
};

type Campos = {
  title?: string; artist?: string; genre?: string; originalKey?: string; bpm?: number | null;
  timeSignature?: string; durationSeconds?: number | null; language?: string; tags?: string[];
  notes?: string; extra?: Record<string, unknown>;
};

/** Valida só os campos presentes; devolve o código do erro ou os campos limpos. */
function valida(b: Record<string, unknown>, criando: boolean): Campos | string {
  const c: Campos = {};
  const str = (k: string, max: number): string | null | undefined => {
    if (!(k in b)) return undefined;
    const v = b[k];
    return typeof v === 'string' && v.trim().length <= max ? v.trim() : null;
  };
  for (const [k, max] of [['title', 200], ['artist', 200], ['genre', 100], ['originalKey', 20], ['timeSignature', 20], ['language', 40], ['notes', 5000]] as const) {
    const v = str(k, max);
    if (v === null) return 'dados_invalidos';
    if (v !== undefined) (c as Record<string, unknown>)[k] = v;
  }
  if (criando && !c.title) return 'dados_invalidos';
  if ('title' in c && !c.title) return 'dados_invalidos';
  for (const [k, min, max] of [['bpm', 20, 400], ['durationSeconds', 0, 86400]] as const) {
    if (!(k in b)) continue;
    const v = b[k];
    if (v === null) (c as Record<string, unknown>)[k] = null;
    else if (typeof v === 'number' && Number.isFinite(v) && v >= min && v <= max) (c as Record<string, unknown>)[k] = v;
    else return 'dados_invalidos';
  }
  if ('tags' in b) {
    const t = b.tags;
    if (!Array.isArray(t) || t.length > 20 || t.some((x) => typeof x !== 'string' || !x.trim() || x.length > 40)) return 'dados_invalidos';
    c.tags = [...new Set((t as string[]).map((x) => x.trim()))];
  }
  if ('extra' in b) {
    const e = b.extra;
    if (!e || typeof e !== 'object' || Array.isArray(e) || JSON.stringify(e).length > 20000) return 'dados_invalidos';
    c.extra = Object.fromEntries(Object.entries(e).filter(([k]) => !CONHECIDOS.has(k) && k !== 'ownerId'));
  }
  return c;
}

/** Biblioteca global: qualquer usuário logado enxerga e edita qualquer música. */
export const buscaUma = (db: D1Database, id: string) =>
  db.prepare(`SELECT ${COLUNAS}${CONTAGEM} FROM musicas WHERE id = ?`).bind(id).first<Linha>();

/** Só o dono da música ou um administrador altera, exclui ou envia arquivos; ler e baixar é livre. */
export const podeAlterar = (eu: Usuario, donoId: string) => eu.papel === 'admin' || eu.id === donoId;

/** Chave de comparação: sem acento, caixa, espaços repetidos nem pontuação das pontas. */
export const chaveDe = (v: string) =>
  v.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/\s+/g, ' ').trim();

/** Música já existente (fora da lixeira) na biblioteca com o mesmo título e artista, ou nulo. */
async function duplicada(db: D1Database, title: string, artist: string, exceto?: string): Promise<{ id: string; title: string } | null> {
  const r = await db.prepare('SELECT id, title, artist FROM musicas WHERE excluido_em IS NULL').all<{ id: string; title: string; artist: string }>();
  const k = chaveDe(title), a = chaveDe(artist);
  return r.results.find((x) => x.id !== exceto && chaveDe(x.title) === k && chaveDe(x.artist) === a) ?? null;
}

async function insere(db: D1Database, id: string, dono: string, c: Campos, agora: number): Promise<void> {
  await db
    .prepare(
      `INSERT INTO musicas (id, dono_id, title, artist, genre, original_key, bpm, time_signature, duration_seconds,
        language, tags, notes, extra, criado_em, alterado_em) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    )
    .bind(
      id, dono, c.title ?? '', c.artist ?? '', c.genre ?? '', c.originalKey ?? '', c.bpm ?? null, c.timeSignature ?? '',
      c.durationSeconds ?? null, c.language ?? '', JSON.stringify(c.tags ?? []), c.notes ?? '', JSON.stringify(c.extra ?? {}), agora, agora,
    )
    .run();
}

/** Biblioteca global (decisão de 28/12/2026): todas as músicas são de todos; dono_id só diz quem criou e de quem é a pasta no Dropbox. */
export async function handleSongs(request: Request, db: D1Database, pathname: string, eu: Usuario, dbx: Dropbox | null = null): Promise<Response> {
  const url = new URL(request.url);
  const agora = Date.now();
  const m = pathname.match(/^\/api\/songs(?:\/([^/]+)(?:\/(restore|duplicate|song-json|chart))?)?$/);
  if (!m) return erro(404, 'not_found');
  const [, id, acao] = m;

  if (!id) {
    if (request.method === 'GET') {
      const velhas = await db.prepare('SELECT id, dono_id FROM musicas WHERE excluido_em IS NOT NULL AND excluido_em < ?').bind(agora - LIXEIRA_MS).all<{ id: string; dono_id: string }>();
      for (const v of velhas.results) await apagaArquivosDe(db, dbx, v.dono_id, [v.id]);
      await db.prepare('DELETE FROM musicas WHERE excluido_em IS NOT NULL AND excluido_em < ?').bind(agora - LIXEIRA_MS).run();
      const lixeira = url.searchParams.get('trash') === '1';
      const onde = [lixeira ? 'excluido_em IS NOT NULL' : 'excluido_em IS NULL'];
      const args: unknown[] = [];
      const q = (url.searchParams.get('q') ?? '').trim().slice(0, 100);
      if (q) {
        const like = `%${q.replace(/[\\%_]/g, '\\$&')}%`;
        onde.push("(title LIKE ? ESCAPE '\\' OR artist LIKE ? ESCAPE '\\' OR tags LIKE ? ESCAPE '\\' OR notes LIKE ? ESCAPE '\\')");
        args.push(like, like, like, like);
      }
      for (const [param, col] of [['genre', 'genre'], ['key', 'original_key'], ['artist', 'artist']] as const) {
        const v = (url.searchParams.get(param) ?? '').trim();
        if (v) { onde.push(`${col} = ? COLLATE NOCASE`); args.push(v); }
      }
      const r = await db.prepare(`SELECT ${COLUNAS}${CONTAGEM} FROM musicas WHERE ${onde.join(' AND ')} ORDER BY title COLLATE NOCASE`).bind(...args).all<Linha>();
      return json({ musicas: r.results.map(dto) });
    }
    if (request.method === 'POST') {
      const b = await corpo(request);
      if (!b) return erro(400, 'dados_invalidos');
      const c = valida(b, true);
      if (typeof c === 'string') return erro(400, c);
      const novoId = typeof b.id === 'string' ? b.id.toLowerCase() : crypto.randomUUID();
      if (!UUID.test(novoId)) return erro(400, 'dados_invalidos');
      if (await buscaUma(db, novoId)) return erro(409, 'id_ja_existe');
      const dup = await duplicada(db, c.title ?? '', c.artist ?? '');
      if (dup) return erro(409, 'musica_duplicada', { existenteId: dup.id, titulo: dup.title });
      try {
        await insere(db, novoId, eu.id, c, agora);
      } catch {
        return erro(409, 'id_ja_existe');
      }
      return json({ musica: dto((await buscaUma(db, novoId)) as Linha) }, 201);
    }
    return erro(405, 'method_not_allowed');
  }

  const atual = await buscaUma(db, id);
  if (!atual) return erro(404, 'nao_encontrado');

  if (acao === 'song-json' && request.method === 'GET') return json(arquivo(atual));
  const alterar = podeAlterar(eu, atual.dono_id);
  if (acao === 'chart') {
    const linha = await db.prepare('SELECT cifra, cifra_rev, cifra_em FROM musicas WHERE id = ?').bind(id).first<{ cifra: string; cifra_rev: number; cifra_em: number | null }>();
    const atualCifra = { text: linha?.cifra ?? '', rev: linha?.cifra_rev ?? 0, updatedAt: linha?.cifra_em ? new Date(linha.cifra_em).toISOString() : null };
    if (request.method === 'GET') return json(atualCifra);
    if (request.method !== 'PUT') return erro(405, 'method_not_allowed');
    if (!alterar) return erro(403, 'sem_permissao');
    if (atual.excluido_em) return erro(409, 'na_lixeira');
    const b = await corpo(request);
    if (!b || typeof b.text !== 'string' || b.text.length > MAX_CIFRA || typeof b.baseRev !== 'number' || !Number.isInteger(b.baseRev)) return erro(400, 'dados_invalidos');
    // Versão velha: alguém gravou antes. Devolve a atual para o app decidir (nada é sobrescrito em silêncio).
    if (b.baseRev !== atualCifra.rev) return erro(409, 'conflito', { rev: atualCifra.rev, text: atualCifra.text });
    await db.prepare('UPDATE musicas SET cifra = ?, cifra_rev = cifra_rev + 1, cifra_em = ?, alterado_em = ? WHERE id = ?').bind(b.text, agora, agora, id).run();
    return json({ rev: atualCifra.rev + 1, updatedAt: new Date(agora).toISOString() });
  }
  if (acao === 'restore' && request.method === 'POST') {
    if (!alterar) return erro(403, 'sem_permissao');
    await db.prepare('UPDATE musicas SET excluido_em = NULL, alterado_em = ? WHERE id = ?').bind(agora, id).run();
    return json({ musica: dto((await buscaUma(db, id)) as Linha) });
  }
  if (acao === 'duplicate' && request.method === 'POST') {
    if (atual.excluido_em) return erro(409, 'na_lixeira');
    const novoId = crypto.randomUUID();
    await insere(db, novoId, eu.id, {
      title: `${atual.title} (cópia)`.slice(0, 200), artist: atual.artist, genre: atual.genre, originalKey: atual.original_key,
      bpm: atual.bpm, timeSignature: atual.time_signature, durationSeconds: atual.duration_seconds, language: atual.language,
      tags: JSON.parse(atual.tags), notes: atual.notes, extra: JSON.parse(atual.extra),
    }, agora);
    return json({ musica: dto((await buscaUma(db, novoId)) as Linha) }, 201);
  }
  if (acao) return erro(405, 'method_not_allowed');

  if (request.method === 'GET') return json({ musica: dto(atual) });
  if ((request.method === 'PATCH' || request.method === 'DELETE') && !alterar) return erro(403, 'sem_permissao');
  if (request.method === 'PATCH') {
    if (atual.excluido_em) return erro(409, 'na_lixeira');
    const b = await corpo(request);
    if (!b) return erro(400, 'dados_invalidos');
    const c = valida(b, false);
    if (typeof c === 'string') return erro(400, c);
    if (c.title !== undefined || c.artist !== undefined) {
      const dup = await duplicada(db, c.title ?? atual.title, c.artist ?? atual.artist, id);
      if (dup) return erro(409, 'musica_duplicada', { existenteId: dup.id, titulo: dup.title });
    }
    const n = {
      title: c.title ?? atual.title, artist: c.artist ?? atual.artist, genre: c.genre ?? atual.genre,
      original_key: c.originalKey ?? atual.original_key, bpm: c.bpm === undefined ? atual.bpm : c.bpm,
      time_signature: c.timeSignature ?? atual.time_signature,
      duration_seconds: c.durationSeconds === undefined ? atual.duration_seconds : c.durationSeconds,
      language: c.language ?? atual.language, tags: c.tags ? JSON.stringify(c.tags) : atual.tags,
      notes: c.notes ?? atual.notes, extra: c.extra ? JSON.stringify(c.extra) : atual.extra,
    };
    await db
      .prepare('UPDATE musicas SET title=?, artist=?, genre=?, original_key=?, bpm=?, time_signature=?, duration_seconds=?, language=?, tags=?, notes=?, extra=?, alterado_em=? WHERE id=?')
      .bind(n.title, n.artist, n.genre, n.original_key, n.bpm, n.time_signature, n.duration_seconds, n.language, n.tags, n.notes, n.extra, agora, id)
      .run();
    return json({ musica: dto((await buscaUma(db, id)) as Linha) });
  }
  if (request.method === 'DELETE') {
    if (url.searchParams.get('permanent') === '1') {
      if (!atual.excluido_em) return erro(409, 'fora_da_lixeira');
      await apagaArquivosDe(db, dbx, atual.dono_id, [id]);
      await db.prepare('DELETE FROM musicas WHERE id = ?').bind(id).run();
      return json({ ok: true });
    }
    await db.prepare('UPDATE musicas SET excluido_em = ?, alterado_em = ? WHERE id = ?').bind(agora, agora, id).run();
    return json({ ok: true });
  }
  return erro(405, 'method_not_allowed');
}
