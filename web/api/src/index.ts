import { cors, corpo, erro, json, texto } from './http';
import { dropboxReal, type Dropbox } from './dropbox';
import { handleFiles, usoDe } from './files';
import { handlePads } from './pads';
import { handleVoz, vozGoogle, type Voz } from './voz';
import { handleSongs } from './songs';
import { confereSenha, hashSenha, hashToken, iguais, novoToken } from './auth';

export interface Env {
  DB?: D1Database;
  SETUP_TOKEN?: string;
  /** Código de acesso PTK1 do Dropbox (segredo). */
  DROPBOX_ACCESS_CODE?: string;
  /** "desligado" suspende o bloqueio por senhas erradas (só para testes; ver wrangler.toml). Qualquer outro valor mantém o bloqueio. */
  BLOQUEIO_LOGIN?: string;
  /** Chave do Google Cloud Text-to-Speech (segredo; spec 0020). */
  GOOGLE_TTS_KEY?: string;
  /** Só para testes. */
  dropbox?: Dropbox;
  voz?: Voz;
}

const dropboxDe = (env: Env): Dropbox | null => env.dropbox ?? (env.DROPBOX_ACCESS_CODE ? dropboxReal(env.DROPBOX_ACCESS_CODE) : null);

const SESSAO_MS = 30 * 24 * 3600 * 1000;
const JANELA_MS = 15 * 60 * 1000;
const MAX_FALHAS = 5;

export interface Usuario {
  id: string;
  email: string;
  nome: string;
  papel: 'admin' | 'usuario';
  ativo: number;
  criado_em: number;
}
interface UsuarioComSenha extends Usuario {
  senha_hash: string;
}
const publico = (u: Usuario) => ({ id: u.id, email: u.email, nome: u.nome, papel: u.papel, ativo: !!u.ativo, criadoEm: u.criado_em });

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const SENHA_MIN = 10;

async function usuarioDaSessao(request: Request, db: D1Database): Promise<Usuario | null> {
  const h = request.headers.get('authorization') ?? '';
  if (!h.startsWith('Bearer ')) return null;
  const th = await hashToken(h.slice(7));
  return db
    .prepare(
      `SELECT u.id, u.email, u.nome, u.papel, u.ativo, u.criado_em FROM sessoes s
       JOIN usuarios u ON u.id = s.usuario_id WHERE s.token_hash = ? AND s.expira_em > ? AND u.ativo = 1`,
    )
    .bind(th, Date.now())
    .first<Usuario>();
}

async function criaSessao(db: D1Database, usuarioId: string): Promise<string> {
  const token = novoToken();
  await db
    .prepare('INSERT INTO sessoes (token_hash, usuario_id, expira_em) VALUES (?, ?, ?)')
    .bind(await hashToken(token), usuarioId, Date.now() + SESSAO_MS)
    .run();
  return token;
}

async function criaUsuario(db: D1Database, email: string, nome: string, senha: string, papel: 'admin' | 'usuario'): Promise<Response> {
  if (!EMAIL.test(email) || !nome) return erro(400, 'dados_invalidos');
  if (senha.length < SENHA_MIN) return erro(400, 'senha_curta');
  const id = crypto.randomUUID();
  try {
    await db
      .prepare('INSERT INTO usuarios (id, email, nome, senha_hash, papel, ativo, criado_em) VALUES (?, ?, ?, ?, ?, 1, ?)')
      .bind(id, email, nome, await hashSenha(senha), papel, Date.now())
      .run();
  } catch {
    return erro(409, 'email_ja_cadastrado');
  }
  const u = await db.prepare('SELECT id, email, nome, papel, ativo, criado_em FROM usuarios WHERE id = ?').bind(id).first<Usuario>();
  return json({ usuario: publico(u as Usuario) }, 201);
}

async function login(request: Request, db: D1Database, bloqueio: boolean): Promise<Response> {
  const b = await corpo(request);
  const email = texto(b?.email).toLowerCase();
  const senha = typeof b?.senha === 'string' ? b.senha : '';
  if (!email || !senha) return erro(400, 'dados_invalidos');
  const agora = Date.now();
  const falhas = await db
    .prepare('SELECT COUNT(*) AS n FROM login_falhas WHERE chave = ? AND em > ?')
    .bind(email, agora - JANELA_MS)
    .first<{ n: number }>();
  if (bloqueio && (falhas?.n ?? 0) >= MAX_FALHAS) return erro(429, 'muitas_tentativas');
  const u = await db
    .prepare('SELECT id, email, nome, papel, ativo, criado_em, senha_hash FROM usuarios WHERE email = ?')
    .bind(email)
    .first<UsuarioComSenha>();
  // Faz o cálculo mesmo sem usuário, para o tempo não revelar se o e-mail existe.
  const ok = await confereSenha(senha, u?.senha_hash ?? 'pbkdf2$100000$AAAAAAAAAAAAAAAAAAAAAA==$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=');
  if (!u || !u.ativo || !ok) {
    await db.prepare('INSERT INTO login_falhas (chave, em) VALUES (?, ?)').bind(email, agora).run();
    return erro(401, 'credenciais_invalidas');
  }
  await db.prepare('DELETE FROM login_falhas WHERE chave = ?').bind(email).run();
  await db.prepare('DELETE FROM sessoes WHERE expira_em <= ?').bind(agora).run();
  return json({ token: await criaSessao(db, u.id), usuario: publico(u) });
}

async function admin(request: Request, db: D1Database, pathname: string, eu: Usuario): Promise<Response> {
  if (eu.papel !== 'admin') return erro(403, 'proibido');
  if (pathname === '/api/admin/users') {
    if (request.method === 'GET') {
      const r = await db.prepare('SELECT id, email, nome, papel, ativo, criado_em, quota_bytes FROM usuarios ORDER BY criado_em').all<Usuario & { quota_bytes: number }>();
      const usuarios = await Promise.all(r.results.map(async (u) => ({
        ...publico(u),
        usadoBytes: await usoDe(db, u.id),
        quotaBytes: u.papel === 'admin' ? null : u.quota_bytes,
      })));
      return json({ usuarios });
    }
    if (request.method === 'POST') {
      const b = await corpo(request);
      const papel = b?.papel === 'admin' ? 'admin' : 'usuario';
      return criaUsuario(db, texto(b?.email).toLowerCase(), texto(b?.nome), typeof b?.senha === 'string' ? b.senha : '', papel);
    }
    return erro(405, 'method_not_allowed');
  }
  const m = pathname.match(/^\/api\/admin\/users\/([^/]+)$/);
  if (m && request.method === 'PATCH') {
    const id = m[1] as string;
    const b = await corpo(request);
    if (!b) return erro(400, 'dados_invalidos');
    if (id === eu.id && (b.ativo === false || b.papel === 'usuario')) return erro(400, 'nao_pode_em_si_mesmo');
    const alvo = await db.prepare('SELECT id FROM usuarios WHERE id = ?').bind(id).first();
    if (!alvo) return erro(404, 'nao_encontrado');
    if (typeof b.senha === 'string') {
      if (b.senha.length < SENHA_MIN) return erro(400, 'senha_curta');
      await db.prepare('UPDATE usuarios SET senha_hash = ? WHERE id = ?').bind(await hashSenha(b.senha), id).run();
      await db.prepare('DELETE FROM sessoes WHERE usuario_id = ?').bind(id).run();
    }
    if (typeof b.nome === 'string' && texto(b.nome)) await db.prepare('UPDATE usuarios SET nome = ? WHERE id = ?').bind(texto(b.nome), id).run();
    if (b.papel === 'admin' || b.papel === 'usuario') await db.prepare('UPDATE usuarios SET papel = ? WHERE id = ?').bind(b.papel, id).run();
    if (typeof b.quotaBytes === 'number' && Number.isInteger(b.quotaBytes) && b.quotaBytes >= 0) {
      await db.prepare('UPDATE usuarios SET quota_bytes = ? WHERE id = ?').bind(b.quotaBytes, id).run();
    }
    if (typeof b.ativo === 'boolean') {
      await db.prepare('UPDATE usuarios SET ativo = ? WHERE id = ?').bind(b.ativo ? 1 : 0, id).run();
      if (!b.ativo) await db.prepare('DELETE FROM sessoes WHERE usuario_id = ?').bind(id).run();
    }
    const u = await db.prepare('SELECT id, email, nome, papel, ativo, criado_em FROM usuarios WHERE id = ?').bind(id).first<Usuario>();
    return json({ usuario: publico(u as Usuario) });
  }
  return erro(404, 'not_found');
}

export async function handle(request: Request, env: Env): Promise<Response> {
  const { pathname } = new URL(request.url);
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (pathname === '/api/health') {
    if (request.method !== 'GET') return erro(405, 'method_not_allowed');
    let db = 'sem_banco';
    if (env.DB) {
      try {
        await env.DB.prepare('SELECT 1').first();
        db = 'ok';
      } catch {
        db = 'erro';
      }
    }
    // Só diz se a voz está ligada (nunca a chave): ajuda a achar segredo cadastrado no lugar errado.
    return json({ ok: true, servico: 'playtracks-api', db, voz: env.voz || env.GOOGLE_TTS_KEY?.trim() ? 'configurada' : 'sem_chave' });
  }
  if (!pathname.startsWith('/api/')) return erro(404, 'not_found');
  const db = env.DB;
  if (!db) return erro(503, 'sem_banco');

  if (pathname === '/api/setup' && request.method === 'POST') {
    // Primeiro administrador: só com o código de instalação e só enquanto não há nenhum usuário.
    const b = await corpo(request);
    if (!env.SETUP_TOKEN || !b || !iguais(texto(b.token), env.SETUP_TOKEN)) return erro(403, 'proibido');
    const n = await db.prepare('SELECT COUNT(*) AS n FROM usuarios').first<{ n: number }>();
    if ((n?.n ?? 0) > 0) return erro(409, 'ja_configurado');
    return criaUsuario(db, texto(b.email).toLowerCase(), texto(b.nome), typeof b.senha === 'string' ? b.senha : '', 'admin');
  }
  if (pathname === '/api/login' && request.method === 'POST') return login(request, db, env.BLOQUEIO_LOGIN !== 'desligado');

  const eu = await usuarioDaSessao(request, db);
  if (!eu) return erro(401, 'nao_autenticado');
  if (pathname === '/api/me' && request.method === 'GET') {
    const q = await db.prepare('SELECT quota_bytes FROM usuarios WHERE id = ?').bind(eu.id).first<{ quota_bytes: number }>();
    // quotaBytes null = sem limite (administrador).
    return json({ usuario: publico(eu), usadoBytes: await usoDe(db, eu.id), quotaBytes: eu.papel === 'admin' ? null : (q?.quota_bytes ?? 0) });
  }
  if (pathname === '/api/logout' && request.method === 'POST') {
    const th = await hashToken((request.headers.get('authorization') ?? '').slice(7));
    await db.prepare('DELETE FROM sessoes WHERE token_hash = ?').bind(th).run();
    return json({ ok: true });
  }
  if (pathname.startsWith('/api/admin/')) return admin(request, db, pathname, eu);
  if (pathname === '/api/voz') return handleVoz(request, db, env.voz ?? (env.GOOGLE_TTS_KEY?.trim() ? vozGoogle(env.GOOGLE_TTS_KEY.trim()) : null), eu);
  if (pathname === '/api/pads' || pathname.startsWith('/api/pads/')) return handlePads(request, db, dropboxDe(env), pathname, eu);
  if (/^\/api\/songs\/[^/]+\/(files(\/|$)|bundle$)/.test(pathname)) return handleFiles(request, db, dropboxDe(env), pathname, eu);
  if (pathname === '/api/songs' || pathname.startsWith('/api/songs/')) return handleSongs(request, db, pathname, eu, dropboxDe(env));
  return erro(404, 'not_found');
}

export default { fetch: handle } satisfies ExportedHandler<Env>;
