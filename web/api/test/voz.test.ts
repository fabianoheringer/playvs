// Spec 0020: /api/voz — fala da guia sintética pelo Google, com cache e limite por conta.
import { beforeEach, describe, expect, it } from 'vitest';
import { handle, type Env } from '../src/index';
import { LIMITE_DIARIO, MAX_TEXTO, vozGoogle, type Voz } from '../src/voz';
import { novoBanco } from './d1fake';

class VozFalsa implements Voz {
  chamadas: string[] = [];
  falha = false;
  async sintetiza(t: string, v: string, taxa: number) {
    this.chamadas.push(`${v}|${taxa}|${t}`);
    if (this.falha) throw new Error('fora do ar');
    return new Uint8Array(200).fill(7);
  }
}

let env: Env;
let voz: VozFalsa;
const chama = (body: unknown, token?: string, path = '/api/voz') =>
  handle(new Request(`https://x.test${path}`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify(body),
  }), env);

async function entra(email: string) {
  const { hashSenha } = await import('../src/auth');
  await env.DB!.prepare('INSERT INTO usuarios (id, email, nome, senha_hash, papel, ativo, criado_em) VALUES (?, ?, ?, ?, ?, 1, ?)')
    .bind(email, email, email, await hashSenha('senha-bem-longa'), 'usuario', Date.now()).run();
  const r = await handle(new Request('https://x.test/api/login', {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ email, senha: 'senha-bem-longa' }),
  }), env);
  return ((await r.json()) as any).token as string;
}

beforeEach(() => {
  voz = new VozFalsa();
  env = { DB: novoBanco(), voz, BLOQUEIO_LOGIN: 'desligado' };
});

describe('/api/voz', () => {
  it('exige login', async () => {
    expect((await chama({ text: 'Refrão' })).status).toBe(401);
  });

  it('devolve o áudio e a segunda vez vem do cache, sem chamar o Google', async () => {
    const t = await entra('a@x.com');
    const r1 = await chama({ text: 'Refrão!' }, t);
    expect(r1.status).toBe(200);
    expect(r1.headers.get('content-type')).toBe('audio/wav');
    expect(r1.headers.get('x-voz-cache')).toBe('nao');
    expect((await r1.arrayBuffer()).byteLength).toBe(200);
    const t2 = await entra('b@x.com'); // o cache vale para todas as contas
    const r2 = await chama({ text: 'Refrão!' }, t2);
    expect(r2.headers.get('x-voz-cache')).toBe('sim');
    expect(voz.chamadas).toHaveLength(1);
  });

  it('voz e velocidade diferentes geram falas diferentes', async () => {
    const t = await entra('a@x.com');
    await chama({ text: 'Ponte' }, t);
    await chama({ text: 'Ponte', rate: 1.2 }, t);
    await chama({ text: 'Ponte', voice: 'pt-BR-Chirp3-HD-Puck' }, t);
    expect(voz.chamadas).toEqual([
      'pt-BR-Chirp3-HD-Aoede|1.1|Ponte', 'pt-BR-Chirp3-HD-Aoede|1.2|Ponte', 'pt-BR-Chirp3-HD-Puck|1.1|Ponte',
    ]);
  });

  it('recusa texto vazio, longo, com marcação, voz fora do padrão e velocidade absurda', async () => {
    const t = await entra('a@x.com');
    for (const b of [
      { text: '' }, { text: 'x'.repeat(MAX_TEXTO + 1) }, { text: '<speak>oi</speak>' },
      { text: 'Ponte', voice: 'en-US-Wavenet-A' }, { text: 'Ponte', rate: 5 },
    ]) expect((await chama(b, t)).status).toBe(400);
    expect(voz.chamadas).toHaveLength(0);
  });

  it('limite diário por conta conta só síntese nova; repetida e outra conta seguem', async () => {
    const t = await entra('a@x.com');
    const outra = await entra('b@x.com');
    await env.DB!.prepare('INSERT INTO voz_uso (dono_id, dia, n) VALUES (?, ?, ?)')
      .bind('a@x.com', new Date().toISOString().slice(0, 10), LIMITE_DIARIO).run();
    const r = await chama({ text: 'Solo' }, t);
    expect(r.status).toBe(429);
    expect(((await r.json()) as any).error).toBe('limite_diario');
    expect((await chama({ text: 'Solo' }, outra)).status).toBe(200);
    expect((await chama({ text: 'Solo' }, t)).status).toBe(200); // já no cache
  });

  it('Google fora do ar: erro claro e nada guardado', async () => {
    const t = await entra('a@x.com');
    voz.falha = true;
    expect((await chama({ text: 'Final' }, t)).status).toBe(502);
    voz.falha = false;
    expect((await chama({ text: 'Final' }, t)).headers.get('x-voz-cache')).toBe('nao');
  });

  it('sem chave do Google configurada: 503 claro', async () => {
    const t = await entra('a@x.com');
    delete env.voz;
    expect((await chama({ text: 'Intro' }, t)).status).toBe(503);
  });

  it('chave com espaço ou quebra de linha nas pontas é limpa antes de ir ao Google', async () => {
    const t = await entra('a@x.com');
    let url = '';
    const real = globalThis.fetch;
    globalThis.fetch = (async (u: string) => {
      url = u;
      return new Response(JSON.stringify({ audioContent: btoa('x'.repeat(150)) }), { status: 200 });
    }) as unknown as typeof fetch;
    try {
      delete env.voz;
      env.GOOGLE_TTS_KEY = '  CHAVE123 \n';
      expect((await chama({ text: 'Coda' }, t)).status).toBe(200);
    } finally {
      globalThis.fetch = real;
    }
    expect(url).toContain('key=CHAVE123');
    expect(url).not.toContain('%20');
    expect(url).not.toContain('%0A');
  });

  it('o pedido ao Google leva a chave só na URL do servidor, com voz pt-BR e LINEAR16', async () => {
    let visto: { url: string; corpo: any } | null = null;
    const busca = (async (url: string, init: RequestInit) => {
      visto = { url, corpo: JSON.parse(init.body as string) };
      return new Response(JSON.stringify({ audioContent: btoa('x'.repeat(150)) }), { status: 200 });
    }) as unknown as typeof fetch;
    const audio = await vozGoogle('SEGREDO', busca).sintetiza('Refrão', 'pt-BR-Chirp3-HD-Aoede', 1.1);
    expect(audio).toHaveLength(150);
    expect(visto!.url).toContain('texttospeech.googleapis.com/v1/text:synthesize');
    expect(visto!.corpo.voice).toEqual({ languageCode: 'pt-BR', name: 'pt-BR-Chirp3-HD-Aoede' });
    expect(visto!.corpo.audioConfig.audioEncoding).toBe('LINEAR16');
  });
});
