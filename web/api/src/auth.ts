const ITERACOES = 100_000; // máximo que o WebCrypto dos Workers aceita no PBKDF2
const enc = new TextEncoder();

const b64 = (b: ArrayBuffer | Uint8Array): string => {
  const u = b instanceof Uint8Array ? b : new Uint8Array(b);
  let s = '';
  for (const x of u) s += String.fromCharCode(x);
  return btoa(s);
};
const unb64 = (s: string): Uint8Array => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));

async function pbkdf2(senha: string, salt: Uint8Array, iteracoes: number): Promise<ArrayBuffer> {
  const chave = await crypto.subtle.importKey('raw', enc.encode(senha), 'PBKDF2', false, ['deriveBits']);
  return crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt, iterations: iteracoes }, chave, 256);
}

export function iguais(a: string, b: string): boolean {
  const x = enc.encode(a);
  const y = enc.encode(b);
  let d = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) d |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return d === 0;
}

export async function hashSenha(senha: string): Promise<string> {
  const salt = crypto.getRandomValues(new Uint8Array(16));
  return `pbkdf2$${ITERACOES}$${b64(salt)}$${b64(await pbkdf2(senha, salt, ITERACOES))}`;
}

export async function confereSenha(senha: string, guardado: string): Promise<boolean> {
  const [alg, it, salt, hash] = guardado.split('$');
  if (alg !== 'pbkdf2' || !it || !salt || !hash) return false;
  return iguais(b64(await pbkdf2(senha, unb64(salt), Number(it))), hash);
}

export function novoToken(): string {
  return b64(crypto.getRandomValues(new Uint8Array(32))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export async function hashToken(token: string): Promise<string> {
  const h = new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(token)));
  return [...h].map((x) => x.toString(16).padStart(2, '0')).join('');
}
