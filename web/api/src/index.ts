export interface Env {
  DB?: D1Database;
}

// O site (Pages) e a API (Workers) ficam em domínios diferentes: libera só o site.
const SITE_ORIGIN = 'https://playtracks.pages.dev';

const json = (body: unknown, status = 200): Response =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
      'access-control-allow-origin': SITE_ORIGIN,
      vary: 'Origin',
    },
  });

export async function handle(request: Request, env: Env): Promise<Response> {
  const { pathname } = new URL(request.url);
  if (pathname === '/api/health') {
    if (request.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
    let db = 'sem_banco';
    if (env.DB) {
      try {
        await env.DB.prepare('SELECT 1').first();
        db = 'ok';
      } catch {
        db = 'erro';
      }
    }
    return json({ ok: true, servico: 'playtracks-api', db });
  }
  return json({ error: 'not_found' }, 404);
}

export default { fetch: handle } satisfies ExportedHandler<Env>;
