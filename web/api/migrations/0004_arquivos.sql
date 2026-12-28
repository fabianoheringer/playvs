-- E3: stems enviados ao Dropbox e cota por usuário (5 GiB por padrão).
ALTER TABLE usuarios ADD COLUMN quota_bytes INTEGER NOT NULL DEFAULT 5368709120;
CREATE TABLE arquivos (
  id TEXT PRIMARY KEY,
  musica_id TEXT NOT NULL REFERENCES musicas(id) ON DELETE CASCADE,
  nome TEXT NOT NULL,
  tamanho INTEGER NOT NULL,
  estado TEXT NOT NULL CHECK (estado IN ('pendente', 'ok')),
  content_hash TEXT,
  rotulo TEXT NOT NULL DEFAULT '',
  cor TEXT NOT NULL DEFAULT '',
  tipo TEXT NOT NULL DEFAULT 'banda',
  criado_em INTEGER NOT NULL,
  UNIQUE (musica_id, nome)
);
