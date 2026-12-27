// O site (Pages) e a API (Workers) ficam em domínios diferentes: libera só o site.
export const SITE_ORIGIN = 'https://playtracks.pages.dev';
export const cors = {
  'access-control-allow-origin': SITE_ORIGIN,
  'access-control-allow-headers': 'authorization, content-type',
  'access-control-allow-methods': 'GET, POST, PATCH, PUT, DELETE, OPTIONS',
  vary: 'Origin',
};

export const json = (body: unknown, status = 200): Response =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', ...cors },
  });
export const erro = (status: number, codigo: string, extra: Record<string, unknown> = {}): Response => json({ error: codigo, ...extra }, status);

export async function corpo(request: Request): Promise<Record<string, unknown> | null> {
  try {
    const v = await request.json();
    return v && typeof v === 'object' ? (v as Record<string, unknown>) : null;
  } catch {
    return null;
  }
}
export const texto = (v: unknown): string => (typeof v === 'string' ? v.trim() : '');

