-- E2: índice das músicas (a fonte dos dados é o playvs-song.json, spec 0010 §3).
CREATE TABLE musicas (
  id TEXT PRIMARY KEY,
  dono_id TEXT NOT NULL REFERENCES usuarios(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  artist TEXT NOT NULL DEFAULT '',
  genre TEXT NOT NULL DEFAULT '',
  original_key TEXT NOT NULL DEFAULT '',
  bpm REAL,
  time_signature TEXT NOT NULL DEFAULT '',
  duration_seconds REAL,
  language TEXT NOT NULL DEFAULT '',
  tags TEXT NOT NULL DEFAULT '[]',
  notes TEXT NOT NULL DEFAULT '',
  extra TEXT NOT NULL DEFAULT '{}',
  criado_em INTEGER NOT NULL,
  alterado_em INTEGER NOT NULL,
  excluido_em INTEGER
);
CREATE INDEX musicas_dono ON musicas(dono_id, excluido_em);
