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
  na_lixeira: 'A música está na lixeira: restaure para editar.',
  nao_encontrado: 'Não encontrado.',
  cota_excedida: 'Cota de armazenamento excedida.',
  arquivo_grande: 'Arquivo acima de 1 GB.',
  nome_ja_existe: 'Já existe um arquivo com esse nome nesta música.',
  musica_duplicada: 'Já existe uma música com esse título e artista na sua biblioteca.',
  conflito: 'A cifra mudou em outro lugar.',
  dropbox_nao_configurado: 'O Dropbox ainda não foi ligado ao servidor.',
  dropbox_indisponivel: 'Dropbox indisponível, tente de novo.',
  tamanho_diferente: 'O envio veio incompleto; tente de novo.',
  envio_nao_encontrado: 'O envio não chegou ao Dropbox; tente de novo.',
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

const fmtTam = (n) => (n >= 1e9 ? (n / 1e9).toFixed(2) + ' GB' : (n / 1e6).toFixed(1) + ' MB');
let editando = null;

async function carregaArquivos() {
  const id = editando;
  const [{ arquivos }, me] = await Promise.all([api('/api/songs/' + id + '/files'), api('/api/me')]);
  if (id !== editando) return;
  $('cota').textContent = '(usado ' + fmtTam(me.usadoBytes) + ' de ' + fmtTam(me.quotaBytes) + ')';
  const tb = $('a-lista');
  tb.replaceChildren();
  for (const a of arquivos) {
    const tr = tb.insertRow();
    tr.insertCell().textContent = a.name + (a.ready ? '' : ' (incompleto)');
    const rot = document.createElement('input'); rot.value = a.label; rot.maxLength = 60; rot.style.width = '8rem';
    const tipo = document.createElement('select');
    for (const [v, t] of [['banda', 'Banda'], ['click', 'Click'], ['guia', 'Guia'], ['outro', 'Outro']]) tipo.add(new Option(t, v, false, v === a.kind));
    const cor = document.createElement('input'); cor.type = 'color'; cor.value = a.color || '#888888'; cor.style.width = '3rem';
    const salva = () => api('/api/songs/' + id + '/files/' + a.id, { method: 'PATCH', body: { label: rot.value, kind: tipo.value, color: cor.value } }).catch(falha);
    rot.onchange = tipo.onchange = cor.onchange = salva;
    tr.insertCell().append(rot); tr.insertCell().append(tipo); tr.insertCell().append(cor);
    tr.insertCell().textContent = fmtTam(a.size);
    const ac = tr.insertCell();
    if (a.ready) ac.append(btn('Baixar', async () => { try { window.open((await api('/api/songs/' + id + '/files/' + a.id + '/download')).url, '_blank', 'noopener'); } catch (e) { falha(e); } }), ' ');
    ac.append(btn('Remover', async () => {
      if (!confirm('Remover "' + a.name + '"?')) return;
      try { await api('/api/songs/' + id + '/files/' + a.id, { method: 'DELETE' }); carregaArquivos(); } catch (e) { falha(e); }
    }));
  }
}

function sobeArquivo(url, file, progresso) {
  return new Promise((ok, erro) => {
    const x = new XMLHttpRequest();
    x.open('POST', url);
    x.setRequestHeader('content-type', 'application/octet-stream');
    x.upload.onprogress = (e) => e.lengthComputable && progresso(e.loaded / e.total);
    x.onload = () => (x.status >= 200 && x.status < 300 ? ok() : erro(new Error('envio_falhou')));
    x.onerror = () => erro(new Error('envio_falhou'));
    x.send(file);
  });
}

$('envio').onchange = async (ev) => {
  const id = editando;
  const arquivos = [...ev.target.files];
  ev.target.value = '';
  for (const file of arquivos) {
    const estado = (t) => { $('envio-estado').textContent = t; };
    try {
      estado(file.name + ': preparando…');
      const r = await api('/api/songs/' + id + '/files', { method: 'POST', body: { name: file.name, size: file.size } });
      await sobeArquivo(r.uploadUrl, file, (p) => estado(file.name + ': ' + Math.round(p * 100) + '%'));
      estado(file.name + ': conferindo…');
      await api('/api/songs/' + id + '/files/' + r.arquivo.id + '/confirm', { method: 'POST' });
      estado('');
    } catch (e) {
      estado(file.name + ': ' + (MSGS[e.message] || 'falhou o envio (' + e.message + ')') + ' Tente de novo.');
      break;
    }
    if (id === editando) await carregaArquivos().catch(falha);
  }
};
function btn(t, f) { const b = document.createElement('button'); b.className = 'sec'; b.textContent = t; b.onclick = f; return b; }
// Stems escolhidos para a música nova: { name, size, kind, file } (solto) ou { ..., zip, entry } (de um .zip).
let novos = [];
function mostraNovos() {
  const tb = $('novos-lista');
  tb.replaceChildren();
  novos.forEach((s, i) => {
    const tr = tb.insertRow();
    tr.insertCell().textContent = s.name;
    tr.insertCell().textContent = fmtTam(s.size);
    const tipo = document.createElement('select');
    for (const [v, t] of [['banda', 'Banda'], ['click', 'Click'], ['guia', 'Guia']]) tipo.add(new Option(t, v, false, v === s.kind));
    tipo.onchange = () => { s.kind = tipo.value; };
    tr.insertCell().append(tipo);
    tr.insertCell().append(btn('Tirar', () => { novos.splice(i, 1); mostraNovos(); }));
  });
}
$('novos-arq').onchange = async (ev) => {
  const arquivos = [...ev.target.files];
  ev.target.value = '';
  const avisos = [];
  for (const file of arquivos) {
    try {
      if (/\.zip$/i.test(file.name)) {
        if (file.size > Criar.MAX_ZIP_NO_NAVEGADOR) throw new Criar.ErroZip('O .zip passa de 1,5 GB: no navegador não cabe. Use o app ou separe os stems.');
        const lista = [];
        fflate.unzipSync(new Uint8Array(await file.arrayBuffer()), { filter: (e) => { lista.push({ name: e.name, size: e.originalSize, isFile: !e.name.endsWith('/') }); return false; } });
        const r = Criar.escolheEntradas(lista);
        for (const s of r.stems) if (!novos.some((x) => x.name.toLowerCase() === s.name.toLowerCase())) novos.push({ ...s, zip: file });
        avisos.push(file.name + ': ' + r.stems.length + ' stems' + (r.ignorados ? ', ' + r.ignorados + ' ignorados' : ''));
      } else if (/\.rar$/i.test(file.name)) {
        avisos.push(file.name + ': .rar não é aceito, converta para .zip.');
      } else if (Criar.ehAudio(file.name)) {
        if (!novos.some((x) => x.name.toLowerCase() === file.name.toLowerCase())) novos.push({ name: file.name, size: file.size, kind: Criar.sugereTipo(file.name), file });
      } else avisos.push(file.name + ': só WAV, MP3 e ZIP.');
    } catch (e) {
      avisos.push(e instanceof Criar.ErroZip ? e.message : file.name + ': não consegui abrir o .zip.');
    }
  }
  mostraNovos();
  msg(avisos.join(' · '));
};
// Cria a música e sobe os stems (reservar, enviar ao Dropbox, confirmar, tipo). Se algo falhar, a música fica
// criada e o que faltou se envia pela edição (mesmo caminho do envio de arquivos).
async function criaComStems(corpo) {
  const { musica } = await api('/api/songs', { method: 'POST', body: corpo });
  const id = musica.id;
  const lerZip = {};
  let feitos = 0;
  try {
    for (const s of novos) {
      const estado = (t) => msg(s.name + ' (' + (feitos + 1) + '/' + novos.length + '): ' + t);
      let blob = s.file;
      if (s.zip) {
        estado('abrindo o .zip…');
        const dados = lerZip[s.zip.name] || (lerZip[s.zip.name] = new Uint8Array(await s.zip.arrayBuffer()));
        const got = fflate.unzipSync(dados, { filter: (e) => e.name === s.entry });
        blob = new Blob([got[s.entry]], { type: 'application/octet-stream' });
      }
      estado('preparando…');
      const r = await api('/api/songs/' + id + '/files', { method: 'POST', body: { name: s.name, size: blob.size } });
      await sobeArquivo(r.uploadUrl, blob, (p) => estado(Math.round(p * 100) + '%'));
      estado('conferindo…');
      await api('/api/songs/' + id + '/files/' + r.arquivo.id + '/confirm', { method: 'POST' });
      if (s.kind !== 'banda') await api('/api/songs/' + id + '/files/' + r.arquivo.id, { method: 'PATCH', body: { kind: s.kind } });
      feitos++;
    }
  } catch (e) {
    const txt = MSGS[e.message] || 'falhou o envio (' + e.message + ')';
    throw new Error('A música foi criada, mas ' + feitos + ' de ' + novos.length + ' stems subiram: ' + txt + ' Abra "Editar" para enviar o resto.');
  }
}
function limpaForm() {
  novos = []; mostraNovos(); $('novos').classList.remove('oculto');
  editando = null; $('arquivos').classList.add('oculto'); $('f-musica').reset();
  $('m-titulo').textContent = 'Criar nova música'; $('m-salvar').textContent = 'Criar música'; $('m-cancela').classList.add('oculto');
}
async function carregaMusicas() {
  const lix = $('lixeira').checked;
  const q = $('busca').value.trim();
  const { musicas } = await api('/api/songs?' + new URLSearchParams({ ...(q ? { q } : {}), ...(lix ? { trash: '1' } : {}) }));
  const tb = $('m-lista');
  tb.replaceChildren();
  $('m-vazia').classList.toggle('oculto', musicas.length > 0);
  for (const m of musicas) {
    const tr = tb.insertRow();
    for (const v of [m.title, m.artist, m.genre, m.originalKey, m.bpm ?? '']) tr.insertCell().textContent = v;
    const ac = tr.insertCell();
    const run = (fn) => async () => { try { await fn(); msg(''); carregaMusicas(); } catch (e) { falha(e); } };
    if (lix) {
      ac.append(btn('Restaurar', run(() => api('/api/songs/' + m.id + '/restore', { method: 'POST' }))), ' ',
        btn('Apagar de vez', run(async () => { if (confirm('Apagar "' + m.title + '" para sempre?')) await api('/api/songs/' + m.id + '?permanent=1', { method: 'DELETE' }); })));
    } else {
      ac.append(btn('Editar', () => {
        editando = m.id; const f = $('f-musica'); novos = []; $('novos').classList.add('oculto');
        for (const k of ['title', 'artist', 'genre', 'originalKey', 'timeSignature', 'language', 'notes']) f.elements[k].value = m[k] || '';
        f.elements.bpm.value = m.bpm ?? ''; f.elements.tags.value = m.tags.join(', ');
        $('m-titulo').textContent = 'Editar música'; $('m-salvar').textContent = 'Salvar'; $('m-cancela').classList.remove('oculto'); f.scrollIntoView();
        $('arquivos').classList.remove('oculto'); carregaArquivos().catch(falha);
      }), ' ', btn('Duplicar', run(() => api('/api/songs/' + m.id + '/duplicate', { method: 'POST' }))), ' ',
        btn('Excluir', run(() => api('/api/songs/' + m.id, { method: 'DELETE' }))));
    }
  }
}
$('busca').oninput = () => carregaMusicas().catch(falha);
$('lixeira').onchange = () => carregaMusicas().catch(falha);
$('m-cancela').onclick = limpaForm;
$('f-musica').onsubmit = async (ev) => {
  ev.preventDefault(); msg('');
  const f = form(ev.target);
  const corpo = { ...f, bpm: f.bpm === '' ? null : Number(f.bpm), tags: f.tags.split(',').map((t) => t.trim()).filter(Boolean) };
  const botao = $('m-salvar');
  const edicao = !!editando;
  botao.disabled = true;
  try {
    if (!editando && novos.length) await criaComStems(corpo);
    else await api(editando ? '/api/songs/' + editando : '/api/songs', { method: editando ? 'PATCH' : 'POST', body: corpo });
    limpaForm(); msg(edicao ? 'Música salva.' : 'Música criada.'); carregaMusicas();
  } catch (e) {
    if (e.message.startsWith('A música foi criada')) { msg(e.message); limpaForm(); carregaMusicas(); } else falha(e);
  } finally { botao.disabled = false; }
};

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
  limpaForm();
  carregaMusicas().catch(falha);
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
