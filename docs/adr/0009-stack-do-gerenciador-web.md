# ADR-009 – Stack do gerenciador web (Cloudflare grátis + Dropbox)

<<<<<<< HEAD
Status: Aceito (26/12/2026; o Fabiano aprovou o PR com "pode mergear e iniciar"). Spec: 0012 (Aprovada).
=======
Status: Proposto (26/12/2026; decide o Fabiano ao aprovar o PR). Spec: 0012 (Aprovada).
>>>>>>> d131f843cbd1dd166a535950d35d555e0719af2c

## Contexto

A spec 0012 pede um site com contas para gerenciar músicas e entregá-las ao app. O Fabiano quer
custo zero na v1: já paga o Dropbox (12 TB livres) e tem conta grátis na Cloudflare. Serão poucos
usuários, para validar. O player continua offline; o site nunca é usado no show.

## Decisão

- **Site:** Flutter Web em Cloudflare Pages (reaproveita o código Dart da Montagem: cifra, letras, seções).
- **API e login:** Cloudflare Workers em TypeScript. **Emenda de 26/12/2026 (Fabiano):** na v1 as contas são criadas só pelo admin, com e-mail e senha (PBKDF2), sem recuperação de senha e sem Google; sessão por token opaco no cabeçalho `Authorization` (o site e a API ficam em domínios diferentes, então cookie não serve). Google, e-mail e cadastro aberto voltam quando o sistema migrar para um domínio próprio.
- **Dados:** Cloudflare D1 (usuários, músicas, papéis, convites, cotas, denúncias, auditoria).
  O `playvs-song.json` continua sendo a fonte dos dados da música; o D1 guarda um índice.
- **Arquivos:** Dropbox do Fabiano, mesma conta, pasta `Apps/PlayTracks/<usuário>/<música>/`,
  atrás da `LibraryStorage`. Token de refresh só em Workers Secrets. O áudio vai direto entre
  navegador e Dropbox (sessão de upload aberta pelo Worker; download por link temporário).
- **Conversão para 48 kHz:** no app Windows (Workers não rodam ffmpeg). O site aceita o que o app envia.
- **App:** `CloudStorage` (nova implementação da `LibraryStorage`) fala com a API do site; o app não
  recebe credenciais do Dropbox.

## Alternativas

- **R2 + Postgres + VPS:** mais flexível (ffmpeg, filas), mas custa e dá manutenção. Fica como migração.
- **Supabase/Firebase (auth e banco gerenciados):** menos código de login, mas outro fornecedor e plano grátis que pausa.
- **React no lugar de Flutter Web:** UI web mais comum, mas reescreve a lógica da Montagem.
- **Senha própria (PBKDF2/Argon2):** pesada para o limite de CPU dos Workers e mais risco de segurança.

## Consequências

- Custo US$ 0 na v1, com limites grátis (requisições/dia, CPU por requisição, D1) a conferir na documentação atual.
- Conta Dropbox única: suspensão afeta todos e o acervo pessoal; separar a conta antes de abrir ao público.
- Termos do Dropbox para uso multiusuário a confirmar antes de abrir ao público.
- Sem conversão no servidor: músicas só entram prontas pelo app Windows na v1.
- Gatilhos para migrar a R2/S3 e VPS: ver spec 0012 ("Dropbox como armazenamento").
