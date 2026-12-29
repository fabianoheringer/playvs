import { beforeEach, describe, expect, it } from 'vitest';
import { createHash } from 'node:crypto';
import { dropboxReal, leCodigo, type Dropbox } from '../src/dropbox';
import { handle, type Env } from '../src/index';
import { nomeSeguro } from '../src/files';
import { novoBanco } from './d1fake';

/** Dropbox de mentira: guarda só tamanhos, como se o navegador tivesse enviado o arquivo. */
class DropboxFalso implements Dropbox {
  enviados = new Map<string, number>();
  apagados: string[] = [];
  falha = false;
  async linkDeEnvio(c: string) { if (this.falha) throw new Error('x'); return `https://upload.test/${encodeURIComponent(c)}`; }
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
let a: string, b: string, musica: string;
const envia = (nome: string, size: number, token = a, id = musica) => chama(`/api/songs/${id}/files`, { token, body: { name: nome, size } });
/** Reserva, "envia" para o Dropbox falso e confirma. */
async function sobe(nome: string, size: number, enviado = size) {
  const r = await j(await envia(nome, size));
  dbx.enviados.set(decodeURIComponent(r.uploadUrl.split('/').pop()), enviado);
  return { id: r.arquivo.id as string, confirma: () => chama(`/api/songs/${musica}/files/${r.arquivo.id}/confirm`, { token: a, method: 'POST' }) };
}

beforeEach(async () => {
  dbx = new DropboxFalso();
  env = { DB: novoBanco(), dropbox: dbx };
  a = await usuario('a@ex.com');
  b = await usuario('b@ex.com');
  musica = (await j(await chama('/api/songs', { token: a, body: { title: 'Aleluia' } }))).musica.id;
});

describe('envio de stems', () => {
  it('reserva, recebe o link e só vira pronto depois de confirmar com o Dropbox', async () => {
    const r = await envia('Bateria.wav', 1000);
    expect(r.status).toBe(201);
    const { arquivo, uploadUrl } = await j(r);
    expect(arquivo).toMatchObject({ name: 'Bateria.wav', size: 1000, ready: false });
    expect(decodeURIComponent(uploadUrl)).toContain(`/site/a@ex.com/${musica}/Bateria.wav`);
    const c = await sobe('Baixo.mp3', 500);
    const ok = await j(await c.confirma());
    expect(ok.arquivo).toMatchObject({ ready: true, contentHash: 'h500' });
  });
  it('confirmar sem ter enviado dá 409; com tamanho diferente apaga e dá 422', async () => {
    const r = await j(await envia('X.wav', 1000));
    expect((await chama(`/api/songs/${musica}/files/${r.arquivo.id}/confirm`, { token: a, method: 'POST' })).status).toBe(409);
    const s = await sobe('Y.wav', 1000, 999);
    expect((await s.confirma()).status).toBe(422);
    expect(dbx.apagados.some((c) => c.endsWith('/Y.wav'))).toBe(true);
    expect((await j(await chama(`/api/songs/${musica}/files`, { token: a }))).arquivos.map((x: any) => x.name)).toEqual(['X.wav']);
  });
  it.each([['musica.exe'], ['sem-extensao'], [''], ['a'.repeat(130) + '.wav']])('recusa nome %j', async (nome) => {
    const r = await envia(nome, 10);
    expect([400]).toContain(r.status);
  });
  it('recusa tamanho inválido ou acima de 1 GiB', async () => {
    expect((await envia('a.wav', 0)).status).toBe(400);
    expect((await envia('a.wav', 1.5)).status).toBe(400);
    expect((await envia('a.wav', 1024 ** 3 + 1)).status).toBe(413);
  });
  it('recusa nome repetido na mesma música', async () => {
    await envia('a.wav', 10);
    expect((await envia('a.wav', 10)).status).toBe(409);
  });
  it('respeita a cota e ela libera quando o arquivo é apagado', async () => {
    await env.DB!.prepare('UPDATE usuarios SET quota_bytes = 1000 WHERE id = ?').bind('a@ex.com').run();
    const s = await sobe('a.wav', 800);
    await s.confirma();
    expect((await envia('b.wav', 300)).status).toBe(413);
    const me = await j(await chama('/api/me', { token: a }));
    expect([me.usadoBytes, me.quotaBytes]).toEqual([800, 1000]);
    await chama(`/api/songs/${musica}/files/${s.id}`, { token: a, method: 'DELETE' });
    expect((await envia('b.wav', 300)).status).toBe(201);
  });
  it('reserva esquecida há mais de 1 h não ocupa cota nem nome', async () => {
    await env.DB!.prepare('UPDATE usuarios SET quota_bytes = 1000 WHERE id = ?').bind('a@ex.com').run();
    await envia('a.wav', 900);
    await env.DB!.prepare('UPDATE arquivos SET criado_em = ?').bind(Date.now() - 2 * 3600 * 1000).run();
    expect((await envia('a.wav', 900)).status).toBe(201);
  });
  it('edita rótulo, cor e tipo; recusa tipo e cor inválidos', async () => {
    const s = await sobe('a.wav', 10);
    const p = (body: object) => chama(`/api/songs/${musica}/files/${s.id}`, { token: a, method: 'PATCH', body });
    expect((await j(await p({ label: 'Bumbo', color: '#ff0000', kind: 'click' }))).arquivo).toMatchObject({ label: 'Bumbo', color: '#ff0000', kind: 'click' });
    expect((await p({ kind: 'xyz' })).status).toBe(400);
    expect((await p({ color: 'vermelho' })).status).toBe(400);
  });
  it('download só depois de pronto', async () => {
    const s = await sobe('a.wav', 10);
    expect((await chama(`/api/songs/${musica}/files/${s.id}/download`, { token: a })).status).toBe(409);
    await s.confirma();
    expect((await j(await chama(`/api/songs/${musica}/files/${s.id}/download`, { token: a }))).url).toContain('/a.wav');
  });
  it('outro usuário lê e baixa; só o dono ou um admin envia, altera e remove', async () => {
    const s = await sobe('a.wav', 10);
    await s.confirma();
    expect((await j(await chama(`/api/songs/${musica}/files`, { token: b }))).arquivos).toHaveLength(1);
    const r = await j(await chama(`/api/songs/${musica}/files/${s.id}/download`, { token: b }));
    expect(r.url).toContain(`/site/a@ex.com/${musica}/a.wav`);
    for (const [p, m] of [['', 'POST'], [`/${s.id}`, 'DELETE'], [`/${s.id}`, 'PATCH'], [`/${s.id}/confirm`, 'POST']] as const) {
      expect((await chama(`/api/songs/${musica}/files${p}`, { token: b, method: m, body: { name: 'x.wav', size: 1 } })).status).toBe(403);
    }
    const adm = await usuario('adm@ex.com', 'admin');
    expect((await chama(`/api/songs/${musica}/files/${s.id}`, { token: adm, method: 'DELETE' })).status).toBe(200);
  });
  it('sem Dropbox configurado avisa 503; Dropbox fora do ar não deixa reserva presa', async () => {
    dbx.falha = true;
    expect((await envia('a.wav', 10)).status).toBe(502);
    expect((await j(await chama(`/api/songs/${musica}/files`, { token: a }))).arquivos).toHaveLength(0);
    env = { DB: env.DB };
    expect((await envia('a.wav', 10)).status).toBe(503);
  });
  it('apagar a música de vez apaga os arquivos no Dropbox', async () => {
    const s = await sobe('a.wav', 10); await s.confirma();
    await chama(`/api/songs/${musica}`, { token: a, method: 'DELETE' });
    await chama(`/api/songs/${musica}?permanent=1`, { token: a, method: 'DELETE' });
    expect(dbx.apagados).toContain(`/site/a@ex.com/${musica}/a.wav`);
    expect((await env.DB!.prepare('SELECT COUNT(*) AS n FROM arquivos').first<{ n: number }>())!.n).toBe(0);
  });
  it('a lixeira vencida também apaga os arquivos no Dropbox', async () => {
    const s = await sobe('a.wav', 10); await s.confirma();
    await chama(`/api/songs/${musica}`, { token: a, method: 'DELETE' });
    await env.DB!.prepare('UPDATE musicas SET excluido_em = ?').bind(Date.now() - 31 * 24 * 3600 * 1000).run();
    await chama('/api/songs?trash=1', { token: a });
    expect(dbx.apagados).toContain(`/site/a@ex.com/${musica}/a.wav`);
  });
  it('admin ajusta a cota de um usuário', async () => {
    await env.DB!.prepare("UPDATE usuarios SET papel = 'admin' WHERE id = ?").bind('a@ex.com').run();
    const r = await chama('/api/admin/users/b@ex.com', { token: a, method: 'PATCH', body: { quotaBytes: 123 } });
    expect(r.status).toBe(200);
    expect((await j(await chama('/api/me', { token: b }))).quotaBytes).toBe(123);
  });
});

describe('nomeSeguro', () => {
  it('troca caracteres proibidos e mantém acentos', () => {
    expect(nomeSeguro('Guitarra: solo?.WAV')).toBe('Guitarra_ solo_.WAV');
    expect(nomeSeguro('Coração.mp3')).toBe('Coração.mp3');
    expect(nomeSeguro('..oculto.wav')).toBe('oculto.wav');
    expect(nomeSeguro('../fuga.wav')).toBe('_fuga.wav'); // nada de sair da pasta
    expect(nomeSeguro('a/b\\c.wav')).toBe('a_b_c.wav');
  });
});

describe('Dropbox real (com fetch de mentira)', () => {
  const corpo = Buffer.from(JSON.stringify({ v: 1, a: 'appkey', r: 'refresh123' })).toString('base64url');
  const codigo = `PTK1.${corpo}.${createHash('sha256').update(corpo).digest('hex').slice(0, 6)}`;
  it('lê o código PTK1 do app e recusa código adulterado', async () => {
    expect(await leCodigo(codigo)).toEqual({ refreshToken: 'refresh123', appKey: 'appkey' });
    expect(await leCodigo(codigo.slice(0, -1) + (codigo.endsWith('0') ? '1' : '0'))).toBeNull();
    expect(await leCodigo('lixo')).toBeNull();
  });
  it('renova o token e chama a API certa', async () => {
    const chamadas: { url: string; body: string; auth: string | null }[] = [];
    const f = (async (url: string, init: RequestInit) => {
      chamadas.push({ url, body: String(init.body), auth: new Headers(init.headers).get('authorization') });
      if (url.endsWith('/oauth2/token')) return Response.json({ access_token: 'tok', expires_in: 14400 });
      if (url.endsWith('get_temporary_upload_link')) return Response.json({ link: 'https://up.test/x' });
      return new Response('{}', { status: 409 });
    }) as unknown as typeof fetch;
    const d = dropboxReal(codigo + ' ', f);
    expect(await d.linkDeEnvio('/site/u/m/a.wav')).toBe('https://up.test/x');
    expect(await d.metadados('/site/u/m/a.wav')).toBeNull();
    expect(chamadas[0]!.body).toContain('client_id=appkey');
    expect(chamadas[0]!.body).toContain('refresh_token=refresh123');
    expect(chamadas[1]).toMatchObject({ auth: 'Bearer tok' });
    expect(JSON.parse(chamadas[1]!.body).commit_info).toMatchObject({ path: '/site/u/m/a.wav', mode: 'overwrite' });
    expect(chamadas.filter((c) => c.url.endsWith('/oauth2/token'))).toHaveLength(1); // token reaproveitado
  });
});

describe('pacote para o app (bundle)', () => {
  it('lista o playvs-song.json e só os arquivos prontos, com link de download', async () => {
    const s = await sobe('Bateria.wav', 100); await s.confirma();
    await sobe('Pendente.wav', 50); // enviado mas não confirmado
    const r = await j(await chama(`/api/songs/${musica}/bundle`, { token: a }));
    expect(r.song).toMatchObject({ format: 1, id: musica, title: 'Aleluia', ownerId: 'a@ex.com' });
    expect(r.files).toHaveLength(1);
    expect(r.files[0]).toMatchObject({ name: 'Bateria.wav', size: 100, contentHash: 'h100', kind: 'banda', ready: true });
    expect(r.files[0].url).toBe(`https://dl.test/site/a@ex.com/${musica}/Bateria.wav`);
  });
  it('qualquer usuário baixa; lixeira dá 404; sem Dropbox dá 503', async () => {
    expect((await chama(`/api/songs/${musica}/bundle`, { token: b })).status).toBe(200);
    env = { DB: env.DB };
    expect((await chama(`/api/songs/${musica}/bundle`, { token: a })).status).toBe(503);
    env = { DB: env.DB, dropbox: dbx };
    await chama(`/api/songs/${musica}`, { token: a, method: 'DELETE' });
    expect((await chama(`/api/songs/${musica}/bundle`, { token: a })).status).toBe(404);
  });
  it('a lista de músicas traz quantos arquivos prontos e o total em bytes', async () => {
    const s = await sobe('A.wav', 100); await s.confirma();
    const s2 = await sobe('B.wav', 30); await s2.confirma();
    await sobe('C.wav', 7);
    const m = (await j(await chama('/api/songs', { token: a }))).musicas[0];
    expect([m.fileCount, m.totalBytes]).toEqual([2, 130]);
  });
  it('remover um arquivo muda a data de alteração (o app percebe que mudou)', async () => {
    const s = await sobe('A.wav', 100); await s.confirma();
    await env.DB!.prepare('UPDATE musicas SET alterado_em = 1').run();
    await chama(`/api/songs/${musica}/files/${s.id}`, { token: a, method: 'DELETE' });
    expect((await j(await chama(`/api/songs/${musica}`, { token: a }))).musica.updatedAt).not.toBe(new Date(1).toISOString());
  });
  it('administrador não tem limite de cota', async () => {
    await env.DB!.prepare("UPDATE usuarios SET papel = 'admin', quota_bytes = 1000 WHERE id = ?").bind('a@ex.com').run();
    expect((await envia('grande.wav', 5000)).status).toBe(201);
    const me = await j(await chama('/api/me', { token: a }));
    expect(me.quotaBytes).toBeNull();
  });
  it('lista de contas mostra uso e cota de cada uma', async () => {
    await env.DB!.prepare("UPDATE usuarios SET papel = 'admin' WHERE id = ?").bind('a@ex.com').run();
    await chama('/api/admin/users/b@ex.com', { token: a, method: 'PATCH', body: { quotaBytes: 777 } });
    const { usuarios } = await j(await chama('/api/admin/users', { token: a }));
    const ub = usuarios.find((u: { id: string }) => u.id === 'b@ex.com');
    const ua = usuarios.find((u: { id: string }) => u.id === 'a@ex.com');
    expect([ub.quotaBytes, ub.usadoBytes, ua.quotaBytes]).toEqual([777, 0, null]);
  });
});
