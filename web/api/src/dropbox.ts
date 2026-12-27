// Acesso ao Dropbox do Fabiano (pasta Apps/PlayTracks) pelo código de acesso PTK1 do app.
// O áudio nunca passa pelo Worker: o navegador sobe e baixa por links temporários.
export interface Dropbox {
  /** Link de envio (vale 4 h, um arquivo de até 5 GB) para o caminho dado. */
  linkDeEnvio(caminho: string): Promise<string>;
  /** Tamanho e content_hash do arquivo, ou nulo se não existe. */
  metadados(caminho: string): Promise<{ size: number; content_hash: string } | null>;
  linkDeDownload(caminho: string): Promise<string>;
  apaga(caminho: string): Promise<void>;
}

interface Credencial { refreshToken: string; appKey: string }

/** Lê o código PTK1.<base64url>.<soma> gerado pelo app (access_code.dart). */
export async function leCodigo(codigo: string): Promise<Credencial | null> {
  const t = codigo.replace(/\s+/g, '');
  if (!t.startsWith('PTK1.')) return null;
  const resto = t.slice(5);
  const ponto = resto.lastIndexOf('.');
  if (ponto <= 0) return null;
  const corpo = resto.slice(0, ponto);
  const soma = [...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(corpo)))]
    .map((x) => x.toString(16).padStart(2, '0')).join('').slice(0, 6);
  if (soma !== resto.slice(ponto + 1)) return null;
  try {
    const b = corpo.replace(/-/g, '+').replace(/_/g, '/');
    const bin = atob(b + '='.repeat((4 - (b.length % 4)) % 4));
    const j = JSON.parse(new TextDecoder().decode(Uint8Array.from(bin, (c) => c.charCodeAt(0))));
    if (j?.v !== 1 || typeof j.r !== 'string' || typeof j.a !== 'string') return null;
    return { refreshToken: j.r, appKey: j.a };
  } catch {
    return null;
  }
}

let cache: { token: string; ate: number; de: string } | null = null;

export function dropboxReal(codigo: string, f: typeof fetch = fetch): Dropbox {
  const token = async (): Promise<string> => {
    if (cache && cache.de === codigo && cache.ate > Date.now() + 60_000) return cache.token;
    const c = await leCodigo(codigo);
    if (!c) throw new Error('codigo_dropbox_invalido');
    const r = await f('https://api.dropboxapi.com/oauth2/token', {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'refresh_token', refresh_token: c.refreshToken, client_id: c.appKey }),
    });
    if (!r.ok) throw new Error('dropbox_sem_acesso');
    const j = (await r.json()) as { access_token: string; expires_in: number };
    cache = { token: j.access_token, ate: Date.now() + j.expires_in * 1000, de: codigo };
    return j.access_token;
  };
  const rpc = async (rota: string, corpo: unknown): Promise<Response> =>
    f(`https://api.dropboxapi.com/2/${rota}`, {
      method: 'POST',
      headers: { authorization: `Bearer ${await token()}`, 'content-type': 'application/json' },
      body: JSON.stringify(corpo),
    });
  return {
    async linkDeEnvio(caminho) {
      const r = await rpc('files/get_temporary_upload_link', {
        commit_info: { path: caminho, mode: 'overwrite', autorename: false, mute: true },
        duration: 14400,
      });
      if (!r.ok) throw new Error('dropbox_erro');
      return ((await r.json()) as { link: string }).link;
    },
    async metadados(caminho) {
      const r = await rpc('files/get_metadata', { path: caminho });
      if (r.status === 409) return null;
      if (!r.ok) throw new Error('dropbox_erro');
      const j = (await r.json()) as { size?: number; content_hash?: string };
      return typeof j.size === 'number' ? { size: j.size, content_hash: j.content_hash ?? '' } : null;
    },
    async linkDeDownload(caminho) {
      const r = await rpc('files/get_temporary_link', { path: caminho });
      if (!r.ok) throw new Error('dropbox_erro');
      return ((await r.json()) as { link: string }).link;
    },
    async apaga(caminho) {
      const r = await rpc('files/delete_v2', { path: caminho });
      if (!r.ok && r.status !== 409) throw new Error('dropbox_erro'); // 409: já não existe
    },
  };
}
