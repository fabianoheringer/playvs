-- E0: tabela mínima de controle. Usuários e músicas chegam nas etapas E1 e E2.
CREATE TABLE IF NOT EXISTS schema_info (
  chave TEXT PRIMARY KEY,
  valor TEXT NOT NULL
);
INSERT OR IGNORE INTO schema_info (chave, valor) VALUES ('versao', '0');
