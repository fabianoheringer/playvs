'use strict';
const API = 'https://playtracks-api.playtracks.workers.dev';
const $ = (id) => document.getElementById(id);
const MSGS = {
  credenciais_invalidas: 'E-mail ou senha incorretos.',
  muitas_tentativas: 'Muitas tentativas. Espere 15 minutos.',
  proibido: 'Sem permissão (código de instalação incorreto?).',
  ja_configurado: 'O administrador já foi criado.',
  email_ja_cadastrado: 'Esse e-mail já está cadastrado.',
  senha_curta: 'A senha precisa de pelo menos 10 caracteres.',
  dados_invalidos: 'Dados inválidos.',
  nao_pode_em_si_mesmo: 'Você não pode desativar nem rebaixar a si mesmo.',
};
let token = localStorage.getItem('pt_token');
let eu = null;

function msg(t) { $('msg').textContent = t || ''; }
function mostra(id) {
  for (const s of ['entrar', 'setup', 'painel']) $(s).classList.toggle('oculto', s !== id);
}
async function api(path, { method = 'GET', body } = {}) {
  const r = await fetch(API + path, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: 'Bearer ' + token } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) { const e = new Error(j.error || 'erro'); e.status = r.status; throw e; }
  return j;
}
const falha = (e) => msg(MSGS[e.message] || 'Erro: ' + e.message);
const form = (f) => Object.fromEntries(new FormData(f));

function sair() { token = null; eu = null; localStorage.removeItem('pt_token'); mostra('entrar'); }

async function carregaLista() {
  const { usuarios } = await api('/api/admin/users');
  const tb = $('lista');
  tb.replaceChildren();
  for (const u of usuarios) {
    const tr = tb.insertRow();
    tr.insertCell().textContent = u.nome + (u.ativo ? '' : ' (desativado)');
    tr.insertCell().textContent = u.email;
    tr.insertCell().textContent = u.papel === 'admin' ? 'Administrador' : 'Usuário';
    const ac = tr.insertCell();
    const b1 = document.createElement('button'); b1.className = 'sec'; b1.textContent = 'Nova senha';
    b1.onclick = async () => {
      const s = prompt('Nova senha para ' + u.email + ' (mínimo 10 caracteres):');
      if (!s) return;
      try { await api('/api/admin/users/' + u.id, { method: 'PATCH', body: { senha: s } }); msg('Senha alterada.'); } catch (e) { falha(e); }
    };
    ac.append(b1);
    if (u.id !== eu.id) {
      const b2 = document.createElement('button'); b2.className = 'sec'; b2.textContent = u.ativo ? 'Desativar' : 'Reativar';
      b2.onclick = async () => {
        try { await api('/api/admin/users/' + u.id, { method: 'PATCH', body: { ativo: !u.ativo } }); msg(''); carregaLista(); } catch (e) { falha(e); }
      };
      ac.append(' ', b2);
    }
  }
}

async function entra() {
  try {
    eu = (await api('/api/me')).usuario;
  } catch { return sair(); }
  $('quem').textContent = eu.nome;
  $('admin').classList.toggle('oculto', eu.papel !== 'admin');
  mostra('painel');
  if (eu.papel === 'admin') carregaLista().catch(falha);
}

$('f-login').onsubmit = async (ev) => {
  ev.preventDefault(); msg('');
  try {
    const r = await api('/api/login', { method: 'POST', body: form(ev.target) });
    token = r.token; localStorage.setItem('pt_token', token); ev.target.reset(); entra();
  } catch (e) { falha(e); }
};
$('f-setup').onsubmit = async (ev) => {
  ev.preventDefault(); msg('');
  try { await api('/api/setup', { method: 'POST', body: form(ev.target) }); ev.target.reset(); mostra('entrar'); msg('Administrador criado. Entre com o e-mail e a senha.'); } catch (e) { falha(e); }
};
$('f-nova').onsubmit = async (ev) => {
  ev.preventDefault(); msg('');
  try { await api('/api/admin/users', { method: 'POST', body: form(ev.target) }); ev.target.reset(); msg('Conta criada.'); carregaLista(); } catch (e) { falha(e); }
};
$('ir-setup').onclick = () => { msg(''); mostra('setup'); };
$('volta-login').onclick = () => { msg(''); mostra('entrar'); };
$('sair').onclick = async () => { try { await api('/api/logout', { method: 'POST' }); } catch {} sair(); };

fetch(API + '/api/health').then((r) => r.json())
  .then((j) => { $('api').textContent = 'API: ' + (j.ok ? 'ok' : 'erro'); })
  .catch(() => { $('api').textContent = 'API: fora do ar'; });
if (token) entra(); else mostra('entrar');
