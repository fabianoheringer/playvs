# 0012 – Plano de etapas do gerenciador web

Status: Aprovada (26/12/2026). E0 em andamento.
Spec: 0012 (Aprovada). Nada começa sem o ADR-009 aceito.

| Etapa | Entrega | Requisitos | Aceite principal |
|---|---|---|---|
| E0 | Esqueleto: repositório `web/` (Flutter Web + Workers + D1), CI, deploy de preview no Cloudflare | – | Página "olá" publicada; CI roda os testes dos Workers |
| E1 | Contas criadas pelo admin (e-mail + senha, sem recuperação), primeiro admin por código de instalação, sessão por token, painel de contas (criar, desativar, nova senha), limite de tentativas. Site em HTML simples; Flutter Web entra na E2 | R1, R2, R5 | Só o admin cria contas; senha errada e e-mail inexistente dão a mesma resposta; 5 falhas bloqueiam 15 min; desativar encerra sessões; teste de autorização |
| E2 (feita) | Biblioteca: criar/listar/buscar/excluir música (lixeira 30 dias), `playvs-song.json`, índice no D1 | R6, R7 | Ida e volta do JSON preserva campo desconhecido |
| E3 (feita) | Armazenamento: Dropbox pelo Worker (código PTK1 do app), envio direto do navegador por link temporário (até 1 GiB por arquivo, sem retomar: reenvia o arquivo), tamanho e hash conferidos, cota por usuário, rótulo/cor/tipo do stem | R3, R8, R24 | Envio só vira pronto depois da conferência; arquivo incompleto é recusado; acima da cota é recusado |
| E4 | Prévia no navegador (mix, solo/mudo) e metadados dos stems | R10 | Toca a mesma mix do app para a mesma música |
| E5 | Seções, BPM/início, cifra colada e letra por seção (reuso do Dart da Montagem) | R11, R12, R13 | Música editada no site abre no Windows idêntica |
| E6 (feita, app 0.15.0) | `CloudStorage` no app Windows/iPad: entrar com a conta, listar, baixar, enviar | R17–R19 | Música do site toca no app com o site fora do ar |
| E7 | Compartilhar com usuários/banda, papéis `editor`/`leitor`, histórico de versões | R2, R15, R16 | Usuário B não vê música de A sem convite |
| E8 | Termos, denúncia, painel admin, auditoria, exclusão de conta, privacidade | R4, R21–R26 | Excluir conta remove D1 e arquivos |

Antes de abrir ao público (fora deste plano): separar a conta Dropbox, ler os termos do Dropbox,
orientação jurídica sobre compartilhamento, decidir cota e preço.

Ordem recomendada: E0 → E1 → E2 → E3 (já dá para enviar stems) → E6 (valida o ciclo site → app
com o Fabiano) → E5 → E4 → E7 → E8.

## Adendo 27/12/2026: sincronização da cifra e música repetida
- Seções, acordes e letras ficam no texto do `playvs.cifra.txt`, guardado na música (campo `cifra`, com versão). `GET/PUT /api/songs/:id/chart`; o PUT leva `baseRev` e, com versão velha, a API devolve 409 `conflito` com a atual (nada é sobrescrito em silêncio). O app guarda a última versão sincronizada em `playvs-site-sync.json` e, se mudou nos dois lados, pergunta qual vale (a local vai para um arquivo de segurança).
- A edição da cifra no navegador continua na E5; por ora o site só guarda e o app edita.
- Música repetida: título e artista iguais (sem acento nem caixa) a outra fora da lixeira do mesmo dono dão 409 `musica_duplicada` ao criar ou renomear. O app também compara com as músicas que já tem.
