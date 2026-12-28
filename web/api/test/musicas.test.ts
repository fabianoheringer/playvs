import { beforeEach, describe, expect, it } from 'vitest';
import { handle, type Env } from '../src/index';
import { novoBanco } from './d1fake';

let env: Env;
const chama = (path: string, o: { method?: string; body?: unknown; token?: string } = {}) =>
  handle(
    new Request(`https://x.test${path}`, {
      method: o.method ?? (o.body ? 'POST' : 'GET'),
      headers: { 'content-type': 'application/json', ...(o.token ? { authorization: `Bearer ${o.token}` } : {}) },
      body: o.body ? JSON.stringify(o.body) : undefined,
    }),
    env,
  );
const j = async (r: Response) => (await r.json()) as any;

async function usuario(email: string, papel: 'admin' | 'usuario' = 'usuario') {
  const agora = Date.now();
  const { hashSenha } = await import('../src/auth');
  await env.DB!.prepare('INSERT INTO usuarios (id, email, nome, senha_hash, papel, ativo, criado_em) VALUES (?, ?, ?, ?, ?, 1, ?)')
    .bind(email, email, email, await hashSenha('senha-bem-longa'), papel, agora).run();
  return (await j(await chama('/api/login', { body: { email, senha: 'senha-bem-longa' } }))).token as string;
}
const nova = async (t: string, o: object = {}) => (await j(await chama('/api/songs', { token: t, body: { title: 'Aleluia', ...o } }))).musica;

let a: string;
let b: string;
beforeEach(async () => {
  env = { DB: novoBanco() };
  a = await usuario('a@ex.com', 'admin');
  b = await usuario('b@ex.com');
});

describe('músicas', () => {
  it('exige login', async () => {
    expect((await chama('/api/songs')).status).toBe(401);
  });
  it('cria com id, data e campos do app', async () => {
    const r = await chama('/api/songs', { token: a, body: { title: ' Aleluia ', artist: 'Coral', originalKey: 'G', bpm: 72, timeSignature: '4/4', tags: ['louvor', 'louvor', 'lento'] } });
    expect(r.status).toBe(201);
    const m = (await j(r)).musica;
    expect(m).toMatchObject({ title: 'Aleluia', artist: 'Coral', originalKey: 'G', bpm: 72, tags: ['louvor', 'lento'], deletedAt: null });
    expect(m.id).toMatch(/^[0-9a-f-]{36}$/);
  });
  it.each([
    [{ title: '' }], [{ title: 'x'.repeat(201) }], [{ bpm: 5 }], [{ bpm: 'rápido' }], [{ tags: 'a' }], [{ tags: ['']}], [{ id: 'não-é-uuid' }],
  ])('recusa dados inválidos %j', async (extra) => {
    expect((await chama('/api/songs', { token: a, body: { title: 'X', ...extra } })).status).toBe(400);
  });
  it('aceita o id vindo do app e recusa repetido', async () => {
    const id = crypto.randomUUID();
    expect((await chama('/api/songs', { token: a, body: { id, title: 'X' } })).status).toBe(201);
    expect((await chama('/api/songs', { token: b, body: { id, title: 'Y' } })).status).toBe(409);
  });
  it('a biblioteca é global: todos veem e baixam, mas só o dono ou um admin altera', async () => {
    const m = await nova(a);
    expect((await j(await chama('/api/songs', { token: b }))).musicas.map((x: { id: string }) => x.id)).toEqual([m.id]);
    expect((await chama(`/api/songs/${m.id}`, { token: b })).status).toBe(200);
    expect((await chama(`/api/songs/${m.id}/song-json`, { token: b })).status).toBe(200);
    expect((await chama(`/api/songs/${m.id}/chart`, { token: b })).status).toBe(200);
    expect((await chama(`/api/songs/${m.id}/duplicate`, { token: b, method: 'POST' })).status).toBe(201);
    for (const [path, method, body] of [[`/api/songs/${m.id}`, 'PATCH', { title: 'Z' }], [`/api/songs/${m.id}`, 'DELETE', undefined],
      [`/api/songs/${m.id}/restore`, 'POST', undefined], [`/api/songs/${m.id}/chart`, 'PUT', { text: 'x', baseRev: 0 }]] as const) {
      const r = await chama(path, { token: b, method, body });
      expect(r.status).toBe(403);
      expect((await j(r)).error).toBe('sem_permissao');
    }
  });
  it('o dono edita e exclui a sua; o admin altera a de qualquer um', async () => {
    const dele = await nova(b, { title: 'Dele' });
    expect((await chama(`/api/songs/${dele.id}`, { token: b, method: 'PATCH', body: { title: 'Dele 2' } })).status).toBe(200);
    expect((await chama(`/api/songs/${dele.id}`, { token: a, method: 'PATCH', body: { title: 'Dele 3' } })).status).toBe(200);
    expect((await chama(`/api/songs/${dele.id}/chart`, { token: a, method: 'PUT', body: { text: 'x', baseRev: 0 } })).status).toBe(200);
    expect((await chama(`/api/songs/${dele.id}`, { token: a, method: 'DELETE' })).status).toBe(200);
    expect((await chama(`/api/songs/${dele.id}/restore`, { token: b, method: 'POST' })).status).toBe(200);
  });
  it('edita parcialmente e limpa o BPM com null', async () => {
    const m = await nova(a, { bpm: 80, artist: 'Coral' });
    const r = await j(await chama(`/api/songs/${m.id}`, { token: a, method: 'PATCH', body: { genre: 'Gospel', bpm: null } }));
    expect(r.musica).toMatchObject({ genre: 'Gospel', bpm: null, artist: 'Coral', title: 'Aleluia' });
  });
  it('busca por texto (sem tratar % como curinga) e filtra por gênero e tom', async () => {
    await nova(a, { title: 'Grande é o Senhor', genre: 'Gospel', originalKey: 'D' });
    await nova(a, { title: '100% Fiel', artist: 'Banda', genre: 'Rock', originalKey: 'E', tags: ['ao vivo'] });
    const lista = async (qs: string) => (await j(await chama('/api/songs?' + qs, { token: a }))).musicas.map((x: any) => x.title);
    expect(await lista('q=senhor')).toEqual(['Grande é o Senhor']);
    expect(await lista('q=' + encodeURIComponent('%'))).toEqual(['100% Fiel']);
    expect(await lista('q=' + encodeURIComponent('ao vivo'))).toEqual(['100% Fiel']);
    expect(await lista('genre=gospel')).toEqual(['Grande é o Senhor']);
    expect(await lista('key=E')).toEqual(['100% Fiel']);
    expect(await lista('')).toEqual(['100% Fiel', 'Grande é o Senhor']);
  });
  it('lixeira: exclui, some da lista, restaura; só apaga de vez o que está na lixeira', async () => {
    const m = await nova(a);
    expect((await chama(`/api/songs/${m.id}?permanent=1`, { token: a, method: 'DELETE' })).status).toBe(409);
    expect((await chama(`/api/songs/${m.id}`, { token: a, method: 'DELETE' })).status).toBe(200);
    expect((await j(await chama('/api/songs', { token: a }))).musicas).toHaveLength(0);
    expect((await j(await chama('/api/songs?trash=1', { token: a }))).musicas).toHaveLength(1);
    expect((await chama(`/api/songs/${m.id}`, { token: a, method: 'PATCH', body: { title: 'N' } })).status).toBe(409);
    expect((await chama(`/api/songs/${m.id}/restore`, { token: a, method: 'POST' })).status).toBe(200);
    expect((await j(await chama('/api/songs', { token: a }))).musicas).toHaveLength(1);
    await chama(`/api/songs/${m.id}`, { token: a, method: 'DELETE' });
    expect((await chama(`/api/songs/${m.id}?permanent=1`, { token: a, method: 'DELETE' })).status).toBe(200);
    expect((await chama(`/api/songs/${m.id}`, { token: a })).status).toBe(404);
  });
  it('a lixeira esvazia sozinha depois de 30 dias', async () => {
    const m = await nova(a);
    await chama(`/api/songs/${m.id}`, { token: a, method: 'DELETE' });
    await env.DB!.prepare('UPDATE musicas SET excluido_em = ?').bind(Date.now() - 31 * 24 * 3600 * 1000).run();
    expect((await j(await chama('/api/songs?trash=1', { token: a }))).musicas).toHaveLength(0);
  });
  it('duplica com novo id e sufixo (cópia)', async () => {
    const m = await nova(a, { artist: 'Coral', tags: ['x'] });
    const c = (await j(await chama(`/api/songs/${m.id}/duplicate`, { token: a, method: 'POST' }))).musica;
    expect(c.id).not.toBe(m.id);
    expect(c).toMatchObject({ title: 'Aleluia (cópia)', artist: 'Coral', tags: ['x'] });
  });
  it('playvs-song.json: formato 1, campos do app, desconhecidos preservados e dono', async () => {
    const m = await nova(a, { originalKey: 'G', extra: { license: 'própria', ownerId: 'fake', format: 99, title: 'x' } });
    const f = await j(await chama(`/api/songs/${m.id}/song-json`, { token: a }));
    expect(f).toMatchObject({ format: 1, id: m.id, title: 'Aleluia', originalKey: 'G', license: 'própria', ownerId: 'a@ex.com' });
    expect(f.createdAt).toBeUndefined();
  });

  describe('duplicadas', () => {
    it('recusa criar outra com o mesmo título e artista (sem acento, caixa e espaços)', async () => {
      await nova(a, { title: 'Aleluia', artist: 'Coral Ação' });
      const r = await chama('/api/songs', { token: a, body: { title: '  ALELUIA ', artist: 'coral acao' } });
      expect(r.status).toBe(409);
      const e = await j(r);
      expect(e.error).toBe('musica_duplicada');
      expect(e.existenteId).toBeTruthy();
      // Outro artista pode; outro usuário não (biblioteca global).
      expect((await chama('/api/songs', { token: a, body: { title: 'Aleluia', artist: 'Outro' } })).status).toBe(201);
      expect((await chama('/api/songs', { token: b, body: { title: 'Aleluia', artist: 'Coral Ação' } })).status).toBe(409);
    });
    it('a da lixeira não conta, e renomear para uma existente é recusado', async () => {
      const m = await nova(a, { title: 'Um' });
      await chama(`/api/songs/${m.id}`, { token: a, method: 'DELETE' });
      expect((await chama('/api/songs', { token: a, body: { title: 'Um' } })).status).toBe(201);
      const dois = await nova(a, { title: 'Dois' });
      const r = await chama(`/api/songs/${dois.id}`, { token: a, method: 'PATCH', body: { title: 'um' } });
      expect(r.status).toBe(409);
    });
    it('mesmo id continua dando id_ja_existe (o app completa a música)', async () => {
      const id = crypto.randomUUID();
      await chama('/api/songs', { token: a, body: { id, title: 'X' } });
      expect((await j(await chama('/api/songs', { token: a, body: { id, title: 'X' } }))).error).toBe('id_ja_existe');
    });
  });

  describe('cifra (seções, acordes e letras)', () => {
    it('grava com versão, devolve a atual no conflito e vai junto do bundle', async () => {
      const m = await nova(a);
      const get = async () => j(await chama(`/api/songs/${m.id}/chart`, { token: a }));
      expect(await get()).toMatchObject({ text: '', rev: 0 });
      const put = (text: string, baseRev: number, t = a) => chama(`/api/songs/${m.id}/chart`, { token: t, method: 'PUT', body: { text, baseRev } });
      const r1 = await put('bpm: 72\n[A]\n| G |', 0);
      expect(r1.status).toBe(200);
      expect((await j(r1)).rev).toBe(1);
      const velho = await put('outra', 0);
      expect(velho.status).toBe(409);
      expect(await j(velho)).toMatchObject({ error: 'conflito', rev: 1, text: 'bpm: 72\n[A]\n| G |' });
      expect((await put('v2', 1)).status).toBe(200);
      expect(await get()).toMatchObject({ text: 'v2', rev: 2 });
      expect((await chama(`/api/songs/${m.id}/chart`, { token: b, method: 'PUT', body: { text: 'x', baseRev: 2 } })).status).toBe(403);
      expect((await put('x'.repeat(200_001), 2)).status).toBe(400);
    });
  });
});
