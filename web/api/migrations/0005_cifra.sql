-- Sincronização da cifra (seções, acordes e letras) do app com a nuvem: o texto do playvs.cifra.txt
-- e uma versão que sobe a cada gravação (conflito = quem grava com versão velha é recusado).
ALTER TABLE musicas ADD COLUMN cifra TEXT NOT NULL DEFAULT '';
ALTER TABLE musicas ADD COLUMN cifra_rev INTEGER NOT NULL DEFAULT 0;
ALTER TABLE musicas ADD COLUMN cifra_em INTEGER;
