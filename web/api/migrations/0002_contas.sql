-- E1: contas criadas pelo admin, sessões e controle de tentativas de login.
CREATE TABLE usuarios (
  id TEXT PRIMARY KEY,
  email TEXT NOT NULL UNIQUE,
  nome TEXT NOT NULL,
  senha_hash TEXT NOT NULL,
  papel TEXT NOT NULL CHECK (papel IN ('admin', 'usuario')),
  ativo INTEGER NOT NULL DEFAULT 1,
  criado_em INTEGER NOT NULL
);
CREATE TABLE sessoes (
  token_hash TEXT PRIMARY KEY,
  usuario_id TEXT NOT NULL REFERENCES usuarios(id) ON DELETE CASCADE,
  expira_em INTEGER NOT NULL
);
CREATE INDEX sessoes_usuario ON sessoes(usuario_id);
CREATE TABLE login_falhas (
  chave TEXT NOT NULL,
  em INTEGER NOT NULL
);
CREATE INDEX login_falhas_chave ON login_falhas(chave, em);
