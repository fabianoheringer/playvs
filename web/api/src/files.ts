import type { Dropbox } from './dropbox';
import { corpo, erro, json } from './http';
import type { Usuario } from './index';
import { arquivo, buscaUma, podeAlterar } from './songs';

const MAX_ARQUIVO = 1024 ** 3; // 1 GiB por stem
const EXTENSOES = new Set(['wav', 'mp3', 'flac', 'm4a', 'ogg']);
const TIPOS = new Set(['click', 'guia', 'banda', 'outro']);
const PENDENTE_MS = 3600 * 1000;

interface Arq { id: string; musica_id: string; nome: string; tamanho: number; estado: string; content_hash: string | null; rotulo: string; cor: string; tipo: string; criado_em: number }
const COLS = 'id, musica_id, nome, tamanho, estado, content_hash, rotulo, cor, tipo, criado_em';
const dto = (a: Arq) => ({ id: a.id, name: a.nome, size: a.tamanho, label: a.rotulo, color: a.cor, kind: a.tipo, ready: a.estado === 'ok', contentHash: a.content_hash });

export const caminhoDa = (dono: string, musica: string, nome: string) => `/site/${dono}/${musica}/${nome}`;

/** Nome seguro para o Dropbox e para o Windows: sem pastas, sem caracteres de controle ou reservados. */
export function nomeSeguro(bruto: unknown): string | null {
  if (typeof bruto !== 'string') return null;
  const n = bruto.normalize('NFC').replace(/[\x00-\x1f\\/:*?"<>|]/g, '_').trim().replace(/^\.+/, '');
  if (!n || n.length > 120 || /[. ]$/.test(n)) return null;
  const ext = n.includes('.') ? n.split('.').pop()!.toLowerCase() : '';
  return EXTENSOES.has(ext) ? n : null;
}

export async function usoDe(db: D1Database, dono: string): Promise<number> {
  const r = await db
    .prepare('SELECT COALESCE(SUM(a.tamanho), 0) AS n FROM arquivos a JOIN musicas m ON m.id = a.musica_id WHERE m.dono_id = ?')
    .bind(dono).first<{ n: number }>();
  // Os pads da nuvem (spec 0018) contam na mesma cota.
  const pads = await db.prepare('SELECT COALESCE(SUM(tamanho), 0) AS n FROM pads WHERE dono_id = ?').bind(dono).first<{ n: number }>();
  return (r?.n ?? 0) + (pads?.n ?? 0);
}

/** Apaga do Dropbox (sem falhar o resto) todos os arquivos das músicas dadas. */
export async function apagaArquivosDe(db: D1Database, dbx: Dropbox | null, dono: string, musicas: string[]): Promise<void> {
  if (!dbx) return;
  for (const id of musicas) {
    const r = await db.prepare('SELECT nome FROM arquivos WHERE musica_id = ?').bind(id).all<{ nome: string }>();
    for (const a of r.results) await dbx.apaga(caminhoDa(dono, id, a.nome)).catch(() => undefined);
  }
}

/** Tudo que o app precisa para baixar uma música: playvs-song.json e os arquivos prontos, com links temporários. */
async function bundle(db: D1Database, dbx: Dropbox | null, musicaId: string, eu: Usuario): Promise<Response> {
  const l = await buscaUma(db, musicaId);
  if (!l || l.excluido_em) return erro(404, 'nao_encontrado');
  if (!dbx) return erro(503, 'dropbox_nao_configurado');
  const r = await db.prepare(`SELECT ${COLS} FROM arquivos WHERE musica_id = ? AND estado = 'ok' ORDER BY nome COLLATE NOCASE`).bind(musicaId).all<Arq>();
  try {
    const files = await Promise.all(
      r.results.map(async (a) => ({ ...dto(a), url: await dbx.linkDeDownload(caminhoDa(l.dono_id, musicaId, a.nome)) })),
    );
    const c = await db.prepare('SELECT cifra, cifra_rev FROM musicas WHERE id = ?').bind(musicaId).first<{ cifra: string; cifra_rev: number }>();
    return json({ song: arquivo(l), files, chart: { text: c?.cifra ?? '', rev: c?.cifra_rev ?? 0 } });
  } catch {
    return erro(502, 'dropbox_indisponivel');
  }
}

export async function handleFiles(request: Request, db: D1Database, dbx: Dropbox | null, pathname: string, eu: Usuario): Promise<Response> {
  const b = pathname.match(/^\/api\/songs\/([^/]+)\/bundle$/);
  if (b) return request.method === 'GET' ? bundle(db, dbx, b[1] as string, eu) : erro(405, 'method_not_allowed');
  const m = pathname.match(/^\/api\/songs\/([^/]+)\/files(?:\/([^/]+)(?:\/(confirm|download))?)?$/);
  if (!m) return erro(404, 'not_found');
  const [, musicaId, arqId, acao] = m as [string, string, string | undefined, 'confirm' | 'download' | undefined];
  const musica = await db.prepare('SELECT id, dono_id, excluido_em FROM musicas WHERE id = ?').bind(musicaId).first<{ id: string; dono_id: string; excluido_em: number | null }>();
  if (!musica) return erro(404, 'nao_encontrado');
  if (request.method !== 'GET' && !podeAlterar(eu, musica.dono_id)) return erro(403, 'sem_permissao');
  const agora = Date.now();

  if (!arqId) {
    if (request.method === 'GET') {
      const r = await db.prepare(`SELECT ${COLS} FROM arquivos WHERE musica_id = ? ORDER BY nome COLLATE NOCASE`).bind(musicaId).all<Arq>();
      return json({ arquivos: r.results.map(dto) });
    }
    if (request.method !== 'POST') return erro(405, 'method_not_allowed');
    if (musica.excluido_em) return erro(409, 'na_lixeira');
    if (!dbx) return erro(503, 'dropbox_nao_configurado');
    const b = await corpo(request);
    const nome = nomeSeguro(b?.name);
    const tamanho = b?.size;
    if (!nome || typeof tamanho !== 'number' || !Number.isInteger(tamanho) || tamanho <= 0) return erro(400, 'dados_invalidos');
    if (tamanho > MAX_ARQUIVO) return erro(413, 'arquivo_grande');
    // Reservas esquecidas (envio que não terminou) não ocupam cota nem nome.
    await db.prepare("DELETE FROM arquivos WHERE estado = 'pendente' AND criado_em < ?").bind(agora - PENDENTE_MS).run();
    // Administrador não tem limite; os demais seguem a cota definida para cada um.
    const lim = await db.prepare('SELECT quota_bytes, papel FROM usuarios WHERE id = ?').bind(musica.dono_id).first<{ quota_bytes: number; papel: string }>();
    if (lim?.papel !== 'admin' && (await usoDe(db, musica.dono_id)) + tamanho > (lim?.quota_bytes ?? 0)) return erro(413, 'cota_excedida');
    const id = crypto.randomUUID();
    try {
      await db.prepare('INSERT INTO arquivos (id, musica_id, nome, tamanho, estado, tipo, criado_em) VALUES (?, ?, ?, ?, ?, ?, ?)')
        .bind(id, musicaId, nome, tamanho, 'pendente', 'banda', agora).run();
    } catch {
      return erro(409, 'nome_ja_existe');
    }
    try {
      const link = await dbx.linkDeEnvio(caminhoDa(musica.dono_id, musicaId, nome));
      return json({ arquivo: dto((await db.prepare(`SELECT ${COLS} FROM arquivos WHERE id = ?`).bind(id).first<Arq>()) as Arq), uploadUrl: link }, 201);
    } catch {
      await db.prepare('DELETE FROM arquivos WHERE id = ?').bind(id).run();
      return erro(502, 'dropbox_indisponivel');
    }
  }

  const a = await db.prepare(`SELECT ${COLS} FROM arquivos WHERE id = ? AND musica_id = ?`).bind(arqId, musicaId).first<Arq>();
  if (!a) return erro(404, 'nao_encontrado');
  const caminho = caminhoDa(musica.dono_id, musicaId, a.nome);

  if (acao === 'confirm' && request.method === 'POST') {
    if (!dbx) return erro(503, 'dropbox_nao_configurado');
    let meta;
    try { meta = await dbx.metadados(caminho); } catch { return erro(502, 'dropbox_indisponivel'); }
    if (!meta) return erro(409, 'envio_nao_encontrado');
    if (meta.size !== a.tamanho) {
      await dbx.apaga(caminho).catch(() => undefined);
      await db.prepare('DELETE FROM arquivos WHERE id = ?').bind(a.id).run();
      return erro(422, 'tamanho_diferente');
    }
    await db.prepare("UPDATE arquivos SET estado = 'ok', content_hash = ? WHERE id = ?").bind(meta.content_hash, a.id).run();
    await db.prepare('UPDATE musicas SET alterado_em = ? WHERE id = ?').bind(agora, musicaId).run();
    return json({ arquivo: dto({ ...a, estado: 'ok', content_hash: meta.content_hash }) });
  }
  if (acao === 'download' && request.method === 'GET') {
    if (!dbx) return erro(503, 'dropbox_nao_configurado');
    if (a.estado !== 'ok') return erro(409, 'envio_nao_concluido');
    try { return json({ url: await dbx.linkDeDownload(caminho) }); } catch { return erro(502, 'dropbox_indisponivel'); }
  }
  if (acao) return erro(405, 'method_not_allowed');

  if (request.method === 'PATCH') {
    const b = await corpo(request);
    if (!b) return erro(400, 'dados_invalidos');
    const rotulo = 'label' in b ? b.label : a.rotulo;
    const cor = 'color' in b ? b.color : a.cor;
    const tipo = 'kind' in b ? b.kind : a.tipo;
    if (typeof rotulo !== 'string' || rotulo.length > 60 || typeof cor !== 'string' || !/^(#[0-9a-fA-F]{6})?$/.test(cor) || typeof tipo !== 'string' || !TIPOS.has(tipo)) return erro(400, 'dados_invalidos');
    await db.prepare('UPDATE arquivos SET rotulo = ?, cor = ?, tipo = ? WHERE id = ?').bind(rotulo.trim(), cor, tipo, a.id).run();
    return json({ arquivo: dto({ ...a, rotulo: rotulo.trim(), cor, tipo }) });
  }
  if (request.method === 'DELETE') {
    if (dbx) await dbx.apaga(caminho).catch(() => undefined);
    await db.prepare('DELETE FROM arquivos WHERE id = ?').bind(a.id).run();
    await db.prepare('UPDATE musicas SET alterado_em = ? WHERE id = ?').bind(agora, musicaId).run();
    return json({ ok: true });
  }
  if (request.method === 'GET') return json({ arquivo: dto(a) });
  return erro(405, 'method_not_allowed');
}
