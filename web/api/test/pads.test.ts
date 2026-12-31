// Spec 0018 (parte nuvem): /api/pads é uma coleção própria, só do dono, que nunca aparece em /api/songs.
import { beforeEach, describe, expect, it } from 'vitest';
import type { Dropbox } from '../src/dropbox';
import { handle, type Env } from '../src/index';
import { novoBanco } from './d1fake';

class DropboxFalso implements Dropbox {
  enviados = new Map<string, number>();
  apagados: string[] = [];
  async linkDeEnvio(c: string) { return `https://upload.test/${encodeURIComponent(c)}`; }
  async metadados(c: string) { const s = this.enviados.get(c); return s === undefined ? null : { size: s, content_hash: 'h' + s }; }
  async linkDeDownload(c: string) { return `https://dl.test${c}`; }
  async apaga(c: string) { this.apagados.push(c); this.enviados.delete(c); }
}

let env: Env;
let dbx: DropboxFalso;
const chama = (path: string, o: { method?: string; body?: unknown; token?: string } = {}) =>
  handle(new Request(`https://x.test${path}`, {
    method: o.method ?? (o.body ? 'POST' : 'GET'),
    headers: { 'content-type': 'application/json', ...(o.token ? { authorization: `Bearer ${o.token}` } : {}) },
    body: o.body ? JSON.stringify(o.body) : undefined,
  }), env);
const j = async (r: Response) => (await r.json()) as any;

async function usuario(email: string, papel: 'admin' | 'usuario' = 'usuario') {
  const { hashSenha } = await import('../src/auth');
  await env.DB!.prepare('INSERT INTO usuarios (id, email, nome, senha_hash, papel, ativo, criado_em) VALUES (?, ?, ?, ?, ?, 1, ?)')
    .bind(email, email, email, await hashSenha('senha-bem-longa'), papel, Date.now()).run();
  return (await j(await chama('/api/login', { body: { email, senha: 'senha-bem-longa' } }))).token as string;
}
let a: string, b: string, admin: string;

/** Reserva, "envia" ao Dropbox falso e confirma. */
async function sobe(token: string, name: string, size: number, extra: Record<string, unknown> = {}) {
  const r = await chama('/api/pads', { token, body: { name, size, ...extra } });
  if (r.status !== 201) return { r, id: '' };
  const { pad, uploadUrl } = await j(r);
  dbx.enviados.set(decodeURIComponent(uploadUrl.split('/').pop()), size);
  const c = await chama(`/api/pads/${pad.id}/confirm`, { token, method: 'POST' });
  expect(c.status).toBe(200);
  return { r, id: pad.id as string };
}

beforeEach(async () => {
  dbx = new DropboxFalso();
  env = { DB: novoBanco(), dropbox: dbx };
  a = await usuario('a@ex.com');
  b = await usuario('b@ex.com');
  admin = await usuario('adm@ex.com', 'admin');
});

describe('pads na nuvem', () => {
  it('exige login', async () => {
    expect((await chama('/api/pads')).status).toBe(401);
  });

  it('envia, confirma, lista e baixa; o link vem do Dropbox, numa pasta de pads da conta', async () => {
    const r = await chama('/api/pads', { token: a, body: { name: 'Solara Pads [D]', set: 'Solara Pads', key: 'D', size: 5000 } });
    expect(r.status).toBe(201);
    const { pad, uploadUrl } = await j(r);
    expect(pad).toMatchObject({ name: 'Solara Pads [D]', set: 'Solara Pads', key: 'D', size: 5000, ready: false });
    expect(decodeURIComponent(uploadUrl)).toContain(`/site/a@ex.com/pads/${pad.id}.flac`);
    // antes de confirmar não baixa
    expect((await chama(`/api/pads/${pad.id}/download`, { token: a })).status).toBe(409);
    dbx.enviados.set(decodeURIComponent(uploadUrl.split('/').pop()), 5000);
    const ok = await j(await chama(`/api/pads/${pad.id}/confirm`, { token: a, method: 'POST' }));
    expect(ok.pad.ready).toBe(true);
    const lista = await j(await chama('/api/pads', { token: a }));
    expect(lista.pads.map((p: any) => p.name)).toEqual(['Solara Pads [D]']);
    const dl = await j(await chama(`/api/pads/${pad.id}/download`, { token: a }));
    expect(dl.url).toContain(`/site/a@ex.com/pads/${pad.id}.flac`);
  });

  it('confirmar com tamanho diferente recusa e apaga a reserva', async () => {
    const { pad, uploadUrl } = await j(await chama('/api/pads', { token: a, body: { name: 'X', size: 100 } }));
    dbx.enviados.set(decodeURIComponent(uploadUrl.split('/').pop()), 99);
    expect((await chama(`/api/pads/${pad.id}/confirm`, { token: a, method: 'POST' })).status).toBe(422);
    expect((await j(await chama('/api/pads', { token: a }))).pads).toEqual([]);
  });

  it('privacidade: o pad de uma conta não aparece, não baixa e não apaga em outra (nem para o administrador)', async () => {
    const { id } = await sobe(a, 'Solara Pads [D]', 4000, { set: 'Solara Pads', key: 'D' });
    for (const outro of [b, admin]) {
      expect((await j(await chama('/api/pads', { token: outro }))).pads).toEqual([]);
      expect((await chama(`/api/pads/${id}/download`, { token: outro })).status).toBe(404);
      expect((await chama(`/api/pads/${id}`, { token: outro, method: 'DELETE' })).status).toBe(404);
      expect((await chama(`/api/pads/${id}/confirm`, { token: outro, method: 'POST' })).status).toBe(404);
    }
    expect((await j(await chama('/api/pads', { token: a }))).pads).toHaveLength(1);
  });

  it('é uma coleção à parte: não aparece em /api/songs', async () => {
    await sobe(a, 'Solara Pads [D]', 4000);
    const m = await j(await chama('/api/songs', { token: a }));
    expect(m.musicas).toEqual([]);
  });

  it('apagar tira da lista e do Dropbox; mesmo nome na mesma conta recusa, em outra conta vale', async () => {
    const { id } = await sobe(a, 'Pad [C]', 1000);
    expect((await chama('/api/pads', { token: a, body: { name: 'Pad [C]', size: 1000 } })).status).toBe(409);
    expect((await chama('/api/pads', { token: b, body: { name: 'Pad [C]', size: 1000 } })).status).toBe(201);
    expect((await chama(`/api/pads/${id}`, { token: a, method: 'DELETE' })).status).toBe(200);
    expect(dbx.apagados.some((p) => p.endsWith(`/pads/${id}.flac`))).toBe(true);
    expect((await j(await chama('/api/pads', { token: a }))).pads).toEqual([]);
  });

  it('valida nome e tamanho e respeita a cota (os pads contam)', async () => {
    expect((await chama('/api/pads', { token: a, body: { name: '', size: 10 } })).status).toBe(400);
    expect((await chama('/api/pads', { token: a, body: { name: 'a/b', size: 10 } })).status).toBe(201); // barra vira _
    expect((await chama('/api/pads', { token: a, body: { name: 'Y', size: 0 } })).status).toBe(400);
    expect((await chama('/api/pads', { token: a, body: { name: 'Z', size: 200 * 1024 * 1024 } })).status).toBe(413);
    await env.DB!.prepare('UPDATE usuarios SET quota_bytes = 5000 WHERE id = ?').bind('a@ex.com').run();
    await sobe(a, 'Q1', 4000);
    expect((await chama('/api/pads', { token: a, body: { name: 'Q2', size: 2000 } })).status).toBe(413);
    const me = await j(await chama('/api/me', { token: a }));
    expect(me.usadoBytes).toBeGreaterThanOrEqual(4000);
  });
});
