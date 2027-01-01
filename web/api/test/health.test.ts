import { describe, expect, it } from 'vitest';
import { handle } from '../src/index';
import { novoBanco } from './d1fake';

const req = (path: string, method = 'GET') => new Request(`https://x.test${path}`, { method });

describe('GET /api/health', () => {
  it('responde ok sem banco configurado', async () => {
    const r = await handle(req('/api/health'), {});
    expect(r.status).toBe(200);
    expect(await r.json()).toEqual({ ok: true, servico: 'playtracks-api', db: 'sem_banco', voz: 'sem_chave' });
  });
  it('consulta o banco quando existe', async () => {
    const DB = { prepare: () => ({ first: async () => ({ 1: 1 }) }) } as unknown as D1Database;
    const r = await handle(req('/api/health'), { DB });
    expect((await r.json() as { db: string }).db).toBe('ok');
  });
  it('mostra erro quando o banco falha', async () => {
    const DB = { prepare: () => ({ first: async () => { throw new Error('x'); } }) } as unknown as D1Database;
    const r = await handle(req('/api/health'), { DB });
    expect((await r.json() as { db: string }).db).toBe('erro');
  });
  it('diz se a chave da voz chegou, sem mostrar a chave', async () => {
    const r = await handle(req('/api/health'), { GOOGLE_TTS_KEY: 'SEGREDO' });
    const t = await r.text();
    expect(JSON.parse(t).voz).toBe('configurada');
    expect(t).not.toContain('SEGREDO');
  });
  it('chave só com espaços ou quebra de linha não conta como configurada', async () => {
    const r = await handle(req('/api/health'), { GOOGLE_TTS_KEY: ' \n ' });
    expect((await r.json() as { voz: string }).voz).toBe('sem_chave');
  });
  it('recusa método que não é GET', async () => {
    expect((await handle(req('/api/health', 'POST'), {})).status).toBe(405);
  });
  it('libera o site do Pages por CORS', async () => {
    const r = await handle(req('/api/health'), {});
    expect(r.headers.get('access-control-allow-origin')).toBe('https://playtracks.pages.dev');
  });
  it('rota desconhecida: 404 fora de /api e 401 sem login', async () => {
    expect((await handle(req('/api/nada'), { DB: novoBanco() })).status).toBe(401);
    expect((await handle(req('/fora'), {})).status).toBe(404);
  });
});
