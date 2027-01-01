-- Spec 0020: falas da guia sintética. Cache compartilhado (o texto de uma seção não é segredo de ninguém)
-- e contagem diária por conta das sínteses novas, para o gasto no Google ter teto.
CREATE TABLE falas (
  chave TEXT PRIMARY KEY,
  audio_b64 TEXT NOT NULL,
  criado_em INTEGER NOT NULL
);
CREATE TABLE voz_uso (
  dono_id TEXT NOT NULL REFERENCES usuarios(id) ON DELETE CASCADE,
  dia TEXT NOT NULL,
  n INTEGER NOT NULL,
  PRIMARY KEY (dono_id, dia)
);
