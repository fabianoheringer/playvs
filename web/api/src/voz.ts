// Spec 0020: voz da guia sintética. O app pede o áudio de um texto curto (nome de seção) e o site chama o
// Google Cloud Text-to-Speech (Chirp 3 HD) com a chave guardada como segredo; a chave nunca vai ao app.
// Falas repetidas vêm do cache; só a síntese nova conta no limite diário da conta.
import { corpo, erro, texto } from './http';
import type { Usuario } from './index';

/** Gera um WAV (LINEAR16, 24 kHz, mono) do [texto]. Trocável nos testes. */
export interface Voz {
  sintetiza(texto: string, voz: string, taxa: number): Promise<Uint8Array>;
}

export const VOZ_PADRAO = 'pt-BR-Chirp3-HD-Aoede';
export const MAX_TEXTO = 60;
export const LIMITE_DIARIO = 300;

const VOZ_OK = /^pt-BR-Chirp3-HD-[A-Za-z]{3,20}$/;

const b64 = (b: Uint8Array): string => {
  let s = '';
  for (let i = 0; i < b.length; i += 0x8000) s += String.fromCharCode(...b.subarray(i, i + 0x8000));
  return btoa(s);
};
const deB64 = (s: string): Uint8Array => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));

async function chaveDe(voz: string, taxa: number, txt: string): Promise<string> {
  const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`${voz}|${taxa}|${txt}`));
  return [...new Uint8Array(d)].map((x) => x.toString(16).padStart(2, '0')).join('');
}

export function vozGoogle(chave: string, busca: typeof fetch = fetch): Voz {
  return {
    async sintetiza(txt, voz, taxa) {
      const r = await busca(`https://texttospeech.googleapis.com/v1/text:synthesize?key=${encodeURIComponent(chave)}`, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({
          input: { text: txt },
          voice: { languageCode: 'pt-BR', name: voz },
          audioConfig: { audioEncoding: 'LINEAR16', sampleRateHertz: 24000, speakingRate: taxa },
        }),
      });
      if (!r.ok) throw new Error(`google ${r.status}`);
      const j = (await r.json()) as { audioContent?: string };
      if (!j.audioContent) throw new Error('google sem áudio');
      return deB64(j.audioContent);
    },
  };
}

const wav = (audio: Uint8Array, cache: boolean): Response =>
  new Response(audio, {
    headers: { 'content-type': 'audio/wav', 'cache-control': 'no-store', 'x-voz-cache': cache ? 'sim' : 'nao' },
  });

export async function handleVoz(request: Request, db: D1Database, voz: Voz | null, eu: Usuario, agora = Date.now()): Promise<Response> {
  if (request.method !== 'POST') return erro(405, 'method_not_allowed');
  const b = await corpo(request);
  const txt = texto(b?.text).normalize('NFC');
  if (!txt || txt.length > MAX_TEXTO || /[\x00-\x1f<>]/.test(txt)) return erro(400, 'dados_invalidos');
  const nomeVoz = typeof b?.voice === 'string' && b.voice ? b.voice : VOZ_PADRAO;
  if (!VOZ_OK.test(nomeVoz)) return erro(400, 'voz_invalida');
  const taxa = b?.rate === undefined ? 1.1 : Number(b.rate);
  if (!Number.isFinite(taxa) || taxa < 0.8 || taxa > 1.4) return erro(400, 'dados_invalidos');

  const chave = await chaveDe(nomeVoz, taxa, txt);
  const guardada = await db.prepare('SELECT audio_b64 FROM falas WHERE chave = ?').bind(chave).first<{ audio_b64: string }>();
  if (guardada) return wav(deB64(guardada.audio_b64), true);

  if (!voz) return erro(503, 'voz_nao_configurada');
  const dia = new Date(agora).toISOString().slice(0, 10);
  const uso = await db.prepare('SELECT n FROM voz_uso WHERE dono_id = ? AND dia = ?').bind(eu.id, dia).first<{ n: number }>();
  if ((uso?.n ?? 0) >= LIMITE_DIARIO) return erro(429, 'limite_diario', { limite: LIMITE_DIARIO });
  let audio: Uint8Array;
  try {
    audio = await voz.sintetiza(txt, nomeVoz, taxa);
  } catch {
    return erro(502, 'voz_falhou');
  }
  if (audio.length < 100) return erro(502, 'voz_falhou');
  await db.prepare('INSERT OR REPLACE INTO falas (chave, audio_b64, criado_em) VALUES (?, ?, ?)').bind(chave, b64(audio), agora).run();
  await db.prepare('INSERT INTO voz_uso (dono_id, dia, n) VALUES (?, ?, 1) ON CONFLICT(dono_id, dia) DO UPDATE SET n = n + 1')
    .bind(eu.id, dia).run();
  return wav(audio, false);
}
