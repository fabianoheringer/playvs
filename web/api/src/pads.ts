// Spec 0018, parte 2: pads na nuvem. Coleção própria (/api/pads), separada das músicas, e só do dono:
// nenhuma rota lista, baixa ou apaga o pad de outra conta, nem para o administrador.
import type { Dropbox } from './dropbox';
import { corpo, erro, json, texto } from './http';
import type { Usuario } from './index';
import { usoDe } from './files';

const MAX_PAD = 100 * 1024 * 1024; // um loop de 60 s em FLAC tem ~6 MB; 100 MiB é folga de sobra
const PENDENTE_MS = 3600 * 1000;
const TONS = new Set(['', 'C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B']);

interface Pad { id: string; dono_id: string; nome: string; conjunto: string; tom: string; tamanho: number; estado: string; content_hash: string | null; criado_em: number }
const COLS = 'id, dono_id, nome, conjunto, tom, tamanho, estado, content_hash, criado_em';
const dto = (p: Pad) => ({ id: p.id, name: p.nome, set: p.conjunto, key: p.tom, size: p.tamanho, ready: p.estado === 'ok', contentHash: p.content_hash });

export const caminhoDoPad = (dono: string, id: string) => `/site/${dono}/pads/${id}.flac`;

/** Nome do pad (como no app: `Conjunto [D]`): sem pasta nem caracteres de controle ou reservados. */
export function nomeDePad(bruto: unknown): string | null {
  if (typeof bruto !== 'string') return null;
  const n = bruto.normalize('NFC').replace(/[\x00-\x1f\\/:*?"<>|]/g, '_').trim().replace(/^\.+/, '');
  return n && n.length <= 120 && !/[. ]$/.test(n) ? n : null;
}

export async function usoDePads(db: D1Database, dono: string): Promise<number> {
  const r = await db.prepare('SELECT COALESCE(SUM(tamanho), 0) AS n FROM pads WHERE dono_id = ?').bind(dono).first<{ n: number }>();
  return r?.n ?? 0;
}

export async function handlePads(request: Request, db: D1Database, dbx: Dropbox | null, pathname: string, eu: Usuario): Promise<Response> {
  const m = pathname.match(/^\/api\/pads(?:\/([^/]+)(?:\/(confirm|download))?)?$/);
  if (!m) return erro(404, 'not_found');
  const [, id, acao] = m as [string, string | undefined, 'confirm' | 'download' | undefined];
  const agora = Date.now();

  if (!id) {
    if (request.method === 'GET') {
      const r = await db.prepare(`SELECT ${COLS} FROM pads WHERE dono_id = ? ORDER BY nome COLLATE NOCASE`).bind(eu.id).all<Pad>();
      return json({ pads: r.results.map(dto) });
    }
    if (request.method !== 'POST') return erro(405, 'method_not_allowed');
    if (!dbx) return erro(503, 'dropbox_nao_configurado');
    const b = await corpo(request);
    const nome = nomeDePad(b?.name);
    const tamanho = b?.size;
    const conjunto = texto(b?.set).slice(0, 120);
    const tom = texto(b?.key);
    if (!nome || typeof tamanho !== 'number' || !Number.isInteger(tamanho) || tamanho <= 0 || !TONS.has(tom)) return erro(400, 'dados_invalidos');
    if (tamanho > MAX_PAD) return erro(413, 'arquivo_grande');
    await db.prepare("DELETE FROM pads WHERE estado = 'pendente' AND criado_em < ?").bind(agora - PENDENTE_MS).run();
    const lim = await db.prepare('SELECT quota_bytes, papel FROM usuarios WHERE id = ?').bind(eu.id).first<{ quota_bytes: number; papel: string }>();
    if (lim?.papel !== 'admin' && (await usoDe(db, eu.id)) + tamanho > (lim?.quota_bytes ?? 0)) return erro(413, 'cota_excedida');
    const novo = crypto.randomUUID();
    try {
      await db.prepare('INSERT INTO pads (id, dono_id, nome, conjunto, tom, tamanho, estado, criado_em) VALUES (?, ?, ?, ?, ?, ?, ?, ?)')
        .bind(novo, eu.id, nome, conjunto, tom, tamanho, 'pendente', agora).run();
    } catch {
      return erro(409, 'nome_ja_existe');
    }
    try {
      const link = await dbx.linkDeEnvio(caminhoDoPad(eu.id, novo));
      return json({ pad: dto((await db.prepare(`SELECT ${COLS} FROM pads WHERE id = ?`).bind(novo).first<Pad>()) as Pad), uploadUrl: link }, 201);
    } catch {
      await db.prepare('DELETE FROM pads WHERE id = ?').bind(novo).run();
      return erro(502, 'dropbox_indisponivel');
    }
  }

  // Sempre filtra pelo dono: o pad de outra conta é "não encontrado".
  const p = await db.prepare(`SELECT ${COLS} FROM pads WHERE id = ? AND dono_id = ?`).bind(id, eu.id).first<Pad>();
  if (!p) return erro(404, 'nao_encontrado');
  const caminho = caminhoDoPad(eu.id, p.id);

  if (acao === 'confirm' && request.method === 'POST') {
    if (!dbx) return erro(503, 'dropbox_nao_configurado');
    let meta;
    try { meta = await dbx.metadados(caminho); } catch { return erro(502, 'dropbox_indisponivel'); }
    if (!meta) return erro(409, 'envio_nao_encontrado');
    if (meta.size !== p.tamanho) {
      await dbx.apaga(caminho).catch(() => undefined);
      await db.prepare('DELETE FROM pads WHERE id = ?').bind(p.id).run();
      return erro(422, 'tamanho_diferente');
    }
    await db.prepare("UPDATE pads SET estado = 'ok', content_hash = ? WHERE id = ?").bind(meta.content_hash, p.id).run();
    return json({ pad: dto({ ...p, estado: 'ok', content_hash: meta.content_hash }) });
  }
  if (acao === 'download' && request.method === 'GET') {
    if (!dbx) return erro(503, 'dropbox_nao_configurado');
    if (p.estado !== 'ok') return erro(409, 'envio_nao_concluido');
    try { return json({ url: await dbx.linkDeDownload(caminho) }); } catch { return erro(502, 'dropbox_indisponivel'); }
  }
  if (acao) return erro(405, 'method_not_allowed');
  if (request.method === 'DELETE') {
    if (dbx) await dbx.apaga(caminho).catch(() => undefined);
    await db.prepare('DELETE FROM pads WHERE id = ?').bind(p.id).run();
    return json({ ok: true });
  }
  if (request.method === 'GET') return json({ pad: dto(p) });
  return erro(405, 'method_not_allowed');
}
