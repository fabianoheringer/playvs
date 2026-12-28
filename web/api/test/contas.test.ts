import { beforeEach, describe, expect, it } from 'vitest';
import { handle, type Env } from '../src/index';
import { novoBanco } from './d1fake';

let env: Env;
const SETUP = 'codigo-de-instalacao';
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

async function criaAdmin() {
  await chama('/api/setup', { body: { token: SETUP, email: 'Fabiano@Ex.com', nome: 'Fabiano', senha: 'senha-bem-longa' } });
  return (await j(await chama('/api/login', { body: { email: 'fabiano@ex.com', senha: 'senha-bem-longa' } }))).token as string;
}

beforeEach(() => {
  env = { DB: novoBanco(), SETUP_TOKEN: SETUP };
});

describe('primeiro admin (setup)', () => {
  it('cria o admin com o código certo e e-mail em minúsculas', async () => {
    const r = await chama('/api/setup', { body: { token: SETUP, email: 'Fabiano@Ex.com', nome: 'Fabiano', senha: 'senha-bem-longa' } });
    expect(r.status).toBe(201);
    const u = (await j(r)).usuario;
    expect(u).toMatchObject({ email: 'fabiano@ex.com', papel: 'admin', ativo: true });
  });
  it('recusa código errado ou ausente', async () => {
    const body = { email: 'a@ex.com', nome: 'A', senha: 'senha-bem-longa' };
    expect((await chama('/api/setup', { body: { ...body, token: 'x' } })).status).toBe(403);
    env.SETUP_TOKEN = undefined;
    expect((await chama('/api/setup', { body: { ...body, token: '' } })).status).toBe(403);
  });
  it('só funciona uma vez', async () => {
    await criaAdmin();
    const r = await chama('/api/setup', { body: { token: SETUP, email: 'b@ex.com', nome: 'B', senha: 'senha-bem-longa' } });
    expect(r.status).toBe(409);
  });
});

describe('login e sessão', () => {
  it('login certo devolve token e /api/me funciona', async () => {
    const t = await criaAdmin();
    expect(t.length).toBeGreaterThan(30);
    const me = await j(await chama('/api/me', { token: t }));
    expect(me.usuario.email).toBe('fabiano@ex.com');
  });
  it('senha errada e e-mail inexistente dão a mesma resposta', async () => {
    await criaAdmin();
    const a = await chama('/api/login', { body: { email: 'fabiano@ex.com', senha: 'errada-errada' } });
    const b = await chama('/api/login', { body: { email: 'ninguem@ex.com', senha: 'errada-errada' } });
    expect([a.status, await j(a)]).toEqual([b.status, await j(b)]);
    expect(a.status).toBe(401);
  });
  it('com BLOQUEIO_LOGIN=desligado, senhas erradas não bloqueiam o login certo', async () => {
    await criaAdmin();
    env = { ...env, BLOQUEIO_LOGIN: 'desligado' };
    for (let i = 0; i < 8; i++) expect((await chama('/api/login', { body: { email: 'fabiano@ex.com', senha: 'errada-errada' } })).status).toBe(401);
    expect((await chama('/api/login', { body: { email: 'fabiano@ex.com', senha: 'senha-bem-longa' } })).status).toBe(200);
  });
  it('bloqueia depois de 5 falhas e libera com o tempo', async () => {
    await criaAdmin();
    for (let i = 0; i < 5; i++) await chama('/api/login', { body: { email: 'fabiano@ex.com', senha: 'errada-errada' } });
    expect((await chama('/api/login', { body: { email: 'fabiano@ex.com', senha: 'senha-bem-longa' } })).status).toBe(429);
    await env.DB!.prepare('UPDATE login_falhas SET em = em - ?').bind(16 * 60 * 1000).run();
    expect((await chama('/api/login', { body: { email: 'fabiano@ex.com', senha: 'senha-bem-longa' } })).status).toBe(200);
  });
  it('sem token ou com token inválido dá 401; logout encerra a sessão', async () => {
    const t = await criaAdmin();
    expect((await chama('/api/me')).status).toBe(401);
    expect((await chama('/api/me', { token: 'lixo' })).status).toBe(401);
    expect((await chama('/api/logout', { method: 'POST', token: t })).status).toBe(200);
    expect((await chama('/api/me', { token: t })).status).toBe(401);
  });
  it('sessão vencida não vale', async () => {
    const t = await criaAdmin();
    await env.DB!.prepare('UPDATE sessoes SET expira_em = 1').run();
    expect((await chama('/api/me', { token: t })).status).toBe(401);
  });
  it('a senha não fica guardada em texto', async () => {
    await criaAdmin();
    const r = await env.DB!.prepare('SELECT senha_hash FROM usuarios').first<{ senha_hash: string }>();
    expect(r!.senha_hash.startsWith('pbkdf2$')).toBe(true);
    expect(r!.senha_hash).not.toContain('senha-bem-longa');
  });
});

describe('administração de contas', () => {
  it('admin cria usuário, que consegue entrar mas não administra', async () => {
    const t = await criaAdmin();
    const c = await chama('/api/admin/users', { token: t, body: { email: 'banda@ex.com', nome: 'Baixista', senha: 'outra-senha-longa' } });
    expect(c.status).toBe(201);
    const ut = (await j(await chama('/api/login', { body: { email: 'banda@ex.com', senha: 'outra-senha-longa' } }))).token;
    expect((await chama('/api/admin/users', { token: ut })).status).toBe(403);
    expect((await chama('/api/admin/users', { token: ut, body: { email: 'x@ex.com', nome: 'X', senha: 'outra-senha-longa' } })).status).toBe(403);
  });
  it('recusa e-mail repetido, senha curta e e-mail inválido', async () => {
    const t = await criaAdmin();
    const novo = (o: object) => chama('/api/admin/users', { token: t, body: { nome: 'N', senha: 'outra-senha-longa', email: 'n@ex.com', ...o } });
    expect((await novo({})).status).toBe(201);
    expect((await novo({})).status).toBe(409);
    expect((await novo({ email: 'm@ex.com', senha: 'curta' })).status).toBe(400);
    expect((await novo({ email: 'sem-arroba' })).status).toBe(400);
  });
  it('desativar encerra as sessões e impede novo login', async () => {
    const t = await criaAdmin();
    const id = (await j(await chama('/api/admin/users', { token: t, body: { email: 'b@ex.com', nome: 'B', senha: 'outra-senha-longa' } }))).usuario.id;
    const ut = (await j(await chama('/api/login', { body: { email: 'b@ex.com', senha: 'outra-senha-longa' } }))).token;
    expect((await chama(`/api/admin/users/${id}`, { method: 'PATCH', token: t, body: { ativo: false } })).status).toBe(200);
    expect((await chama('/api/me', { token: ut })).status).toBe(401);
    expect((await chama('/api/login', { body: { email: 'b@ex.com', senha: 'outra-senha-longa' } })).status).toBe(401);
  });
  it('admin redefine a senha (sem recuperação por e-mail) e a antiga para de valer', async () => {
    const t = await criaAdmin();
    const id = (await j(await chama('/api/admin/users', { token: t, body: { email: 'b@ex.com', nome: 'B', senha: 'outra-senha-longa' } }))).usuario.id;
    const ut = (await j(await chama('/api/login', { body: { email: 'b@ex.com', senha: 'outra-senha-longa' } }))).token;
    await chama(`/api/admin/users/${id}`, { method: 'PATCH', token: t, body: { senha: 'senha-nova-bem-longa' } });
    expect((await chama('/api/me', { token: ut })).status).toBe(401);
    expect((await chama('/api/login', { body: { email: 'b@ex.com', senha: 'outra-senha-longa' } })).status).toBe(401);
    expect((await chama('/api/login', { body: { email: 'b@ex.com', senha: 'senha-nova-bem-longa' } })).status).toBe(200);
  });
  it('admin não se desativa nem se rebaixa', async () => {
    const t = await criaAdmin();
    const eu = (await j(await chama('/api/me', { token: t }))).usuario.id;
    expect((await chama(`/api/admin/users/${eu}`, { method: 'PATCH', token: t, body: { ativo: false } })).status).toBe(400);
    expect((await chama(`/api/admin/users/${eu}`, { method: 'PATCH', token: t, body: { papel: 'usuario' } })).status).toBe(400);
  });
  it('lista só para admin e nunca expõe a senha', async () => {
    const t = await criaAdmin();
    const l = await j(await chama('/api/admin/users', { token: t }));
    expect(l.usuarios).toHaveLength(1);
    expect(JSON.stringify(l)).not.toContain('senha');
  });
});

describe('CORS', () => {
  it('responde ao preflight só para o site', async () => {
    const r = await handle(new Request('https://x.test/api/login', { method: 'OPTIONS' }), env);
    expect(r.status).toBe(204);
    expect(r.headers.get('access-control-allow-origin')).toBe('https://playtracks.pages.dev');
    expect(r.headers.get('access-control-allow-headers')).toContain('authorization');
  });
});
