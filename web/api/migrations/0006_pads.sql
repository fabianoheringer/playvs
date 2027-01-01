-- Spec 0018 (pads na nuvem): coleção própria, separada das músicas. Só o dono vê e usa os seus pads.
CREATE TABLE pads (
  id TEXT PRIMARY KEY,
  dono_id TEXT NOT NULL REFERENCES usuarios(id) ON DELETE CASCADE,
  nome TEXT NOT NULL,
  conjunto TEXT NOT NULL DEFAULT '',
  tom TEXT NOT NULL DEFAULT '',
  tamanho INTEGER NOT NULL,
  estado TEXT NOT NULL CHECK (estado IN ('pendente', 'ok')),
  content_hash TEXT,
  criado_em INTEGER NOT NULL,
  UNIQUE (dono_id, nome)
);
CREATE INDEX pads_dono ON pads(dono_id);
