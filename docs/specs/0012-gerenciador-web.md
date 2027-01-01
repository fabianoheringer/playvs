# 0012 – Gerenciador web de músicas, com contas de usuário

Status: Aprovada em 26/12/2026 pelo Fabiano ("spec aprovada! pode continuar")
Fase: exceção do ADR-004 (antes do Portão 1), nova frente ao lado do app
Pedido: Fabiano, 26/12/2026: site para criar músicas, enviar stems, criar seções, cifrar etc., já com
cadastro de usuários para servir mais gente
Relacionadas: 0003/0004 (Montagem), 0007 (cifra colada), 0008 (acordes pelo áudio), 0009 (letras),
0010 (biblioteca no Dropbox, `playvs-song.json`, `LibraryStorage`), ADR-007

## Objetivo

Um site onde cada usuário monta suas músicas (stems, seções, cifra, letra, dados) e as leva
para o PlayTracks do Windows e do iPad. O **player continua offline**: o site só prepara e guarda;
no show nada depende de internet (regra do CLAUDE.md).

## Personas

- **Músico/líder (Fabiano):** monta repertório de banda, usa no palco. Usuário principal.
- **Músico convidado/da banda:** só consulta e baixa o que foi compartilhado; não edita.
- **Editor/produtor de tracks:** prepara músicas para outros (futuro; papel de editor).
- **Admin:** gerencia contas, cotas e denúncias.

## Fora do escopo (v1)

Tocar no navegador no show; mixagem/edição de áudio; separar stems por IA; venda de músicas ou
marketplace; catálogo público; app móvel do gerenciador; vídeo (issue #13); setlist na nuvem.

## Requisitos

### Contas
| # | Requisito | |
|---|---|---|
| R1 | **v1 (decisão do Fabiano, 26/12/2026): contas criadas só pelo administrador**, com e-mail e senha (PBKDF2-SHA256, 100 mil iterações), sem cadastro público, sem Google e sem recuperação de senha por e-mail: quem esqueceu pede ao admin, que define uma senha nova (isso encerra as sessões). Bloqueio de 15 min após 5 tentativas erradas. Cadastro aberto, confirmação de e-mail, recuperação e login com Google ficam para quando o sistema migrar para domínio próprio | Obrigatório |
| R2 | Papéis: `dono` (da música), `editor` e `leitor` por música; `admin` global. Convite por e-mail | Obrigatório |
| R3 | Cada usuário tem cota de armazenamento (padrão a definir) e vê o uso | Obrigatório |
| R4 | Excluir a conta apaga tudo do usuário (LGPD), com exportação prévia dos dados | Obrigatório |
| R5 | Cadastro fechado: só o admin cria, desativa e redefine contas (cobre o convite da v1) | Obrigatório |

### Gerenciador de músicas
| # | Requisito | |
|---|---|---|
| R6 | Biblioteca: lista, busca e filtros por artista, gênero, tom, BPM, tags; criar, duplicar, excluir (lixeira de 30 dias) | Obrigatório |
| R7 | Dados da música = `playvs-song.json` (0010): título, artista, gênero, tom, BPM, compasso, idioma, tags, observações; campos desconhecidos preservados | Obrigatório |
| R8 | Upload de stems por arrastar e soltar (WAV/MP3/FLAC/M4A), direto do navegador ao Dropbox por link temporário de envio (um arquivo por requisição, até 1 GiB; se cair, envia o arquivo de novo), com barra de progresso e conferência de tamanho e hash no fim; nome, cor e tipo do stem (click, guia, banda…) editáveis | Obrigatório |
| R9 | Conversão no servidor para o formato que o motor toca (48 kHz, igual ao app), com aviso de stems de tamanhos/durações diferentes | Obrigatório |
| R10 | Prévia de áudio no navegador (mix, solo/mudo por stem) só para conferir, nunca como player de palco | Obrigatório |
| R11 | Seções: marcar na forma de onda, nomear, repetir (`xN`), mesma lógica da Montagem (0004 R21–R32); BPM e início do 1º compasso | Obrigatório |
| R12 | Cifra: colar texto (0007), editar acorde por compasso; letra por seção (0009) | Obrigatório |
| R13 | Mesmo formato da música do app (`poc-manifest.json` + cifra + `playvs-song.json`): o que se edita no site abre no Windows/iPad sem conversão, e vice-versa | Obrigatório |
| R14 | Sugestões automáticas (BPM/tom, seções pela guia, acordes pelo áudio): rodam em fila no servidor ou no Windows; v1 pode só importar o resultado do Windows | Desejável |
| R15 | Histórico de versões da música (desfazer) | Desejável |

### Compartilhar e sincronizar
| # | Requisito | |
|---|---|---|
| R16 | Compartilhar uma música com usuários nomeados (leitor/editor) ou com uma banda (grupo). Sem link público na v1 | Obrigatório |
| R17 | `CloudStorage` implementa `LibraryStorage` (0010): o app Windows entra com a conta do site (e-mail e senha), lista as músicas com stems e baixa os arquivos por links temporários, conferindo tamanho e hash. Na v1 o app só **baixa**; o envio é pelo site. O Dropbox direto do app (código PTK1) foi removido na 0.20.0. O iPad usa o mesmo código depois | Obrigatório |
| R18 | Baixar para tocar continua sendo ação do usuário, fora do show (0010 R15–R17); a nuvem nunca é a fonte durante a música. Exceção (Fabiano, 01/01/2027): downloads já iniciados seguem em segundo plano se uma música começar a tocar; novos só com a música parada | Obrigatório |
| R19 | Conflito: edição simultânea avisa e fica com a última versão por `id` + data, mantendo a anterior (R15); sem mesclagem automática na v1 | Obrigatório |
| R20 | Setlist continua local por aparelho (0010 R13) | Fora de v1 |

### Direitos autorais e segurança
| # | Requisito | |
|---|---|---|
| R21 | Tudo é **privado por padrão**; só compartilha com quem o dono convida. Sem catálogo ou link aberto | Obrigatório | **Mudança 28/12/2026 (pedido do Fabiano): por enquanto a biblioteca é global; toda música criada fica disponível a todos os usuários logados, que podem ver e editar. Privacidade e convites voltam na E7.
| R22 | Termos de uso: o usuário declara ter direito sobre o que envia (stems próprios, de banda, ou com licença); proibido subir áudio de terceiros sem direito. Canal de denúncia/remoção (notice-and-takedown) e e-mail de contato | Obrigatório |
| R23 | Admin remove conteúdo denunciado e suspende conta; log de auditoria | Obrigatório |
| R24 | HTTPS sempre; arquivos em armazenamento privado com URLs assinadas e curtas; limite de tipo, tamanho e taxa de envio; validação do arquivo | Obrigatório |
| R25 | Política de privacidade (LGPD); logs sem conteúdo de áudio; backup do banco e dos arquivos | Obrigatório |
| R26 | Cifras/letras coladas ficam privadas; sem republicar texto de sites (ADR-007) | Obrigatório |

## Critérios de aceite (resumo, viram testes antes do código)

- Cadastro → confirmar e-mail → login → criar música → enviar 6 stems → marcar 5 seções → colar cifra → abrir no app Windows em outra máquina, tocando igual (comparação do `poc-manifest.json`).
- Usuário B não vê nem baixa música do usuário A sem convite (teste de autorização por rota e por URL de arquivo).
- Envio de 300 MB interrompido e retomado termina com o hash certo.
- Leitor não consegue editar; editor não consegue excluir a música.
- Excluir a conta remove banco e arquivos (verificado no armazenamento).
- Arquivo que não é áudio, ou acima da cota, é recusado com mensagem clara.
- O app toca uma música já baixada com o site fora do ar.

## Arquitetura sugerida (a confirmar em ADR)

- **Site:** Flutter Web, para reaproveitar o código Dart da Montagem (cifra, letras, seções). Alternativa: TypeScript/React, com a lógica reescrita.
- **API (v1):** Cloudflare Workers + banco D1 (SQLite), plano grátis. Fila de trabalhos só se a conversão for para o servidor (ver abaixo).
- **Arquivos (v1):** o **Dropbox do Fabiano** (já pago, 12 TB livres), pelo `DropboxStorage` que já existe, atrás da `LibraryStorage`. O servidor guarda o token de refresh da conta dele (nunca vai ao navegador) e grava em `Apps/PlayTracks/<usuário>/<música>/`. Banco e contas ficam no serviço, não no Dropbox. Envio e download grandes: o navegador sobe direto ao Dropbox por sessão de upload aberta pelo servidor e baixa por link temporário (`get_temporary_link`, vale 4 h); o áudio não passa pelo servidor.
- **Migração depois:** `S3Storage` (ex.: Cloudflare R2) como outra implementação da `LibraryStorage`; copiar música por música, conferindo hash, sem mudar o app.
- **Contas (v1):** próprias, criadas pelo admin, senha com PBKDF2 e sessão por token opaco (guardado como hash no D1). Autenticação gerenciada/Google fica para a fase do domínio próprio.
- **Hospedagem (v1, Cloudflare grátis, conta do Fabiano):** Pages para o site (Flutter Web é estático), Workers para a API e o login, D1 para usuários, músicas, cotas e convites; segredos do Dropbox em Workers Secrets. Estimativa de limites grátis (confirmar na documentação atual): ~100 mil requisições/dia nos Workers, 10 ms de CPU por requisição, D1 com 5 GB e ~100 mil gravações/dia. Sobra para dezenas de usuários.
- **O que não cabe no grátis:**
  - **Conversão com ffmpeg (R9):** Workers não rodam ffmpeg. Na v1 a conversão para 48 kHz fica no app Windows (que já converte) e o site aceita o que o app enviou, ou o site aceita WAV/MP3 e o app converte ao baixar. Se for para o servidor: VPS de ~US$ 5/mês, ou Cloudflare Containers (plano pago).
  - **Senha com Argon2id:** pesado demais para 10 ms de CPU; a v1 usa PBKDF2 (WebCrypto, 100 mil iterações, o máximo do Workers). Se o plano grátis estourar o limite de CPU no login, o teste de carga acusa e se passa ao plano pago de US$ 5.
  - **E-mail:** não há e-mail na v1 (sem confirmação nem recuperação).
  - **Análises (Whisper, acordes):** seguem no Windows (pergunta 2).
  - **Envio de arquivos grandes:** o áudio não passa pelo Worker (vai direto ao Dropbox), então o limite de corpo não pesa.

## Licenciamento e custos (estimativas, a validar)

- Armazenamento v1: **sem custo extra** (Dropbox do Fabiano, 12 TB). Cota por usuário é contada e imposta pelo site (o Dropbox só vê uma conta).
- Referência para quando migrar: música de 6 stems ≈ 100–200 MB. 100 usuários × 50 músicas × 150 MB ≈ 750 GB ≈ US$ 11/mês no R2 (US$ 0,015/GB). Sem custo de saída.
- Hospedagem v1: **US$ 0** (Cloudflare grátis + Dropbox dele + e-mail grátis). Se precisar de servidor para conversão: ≈ US$ 5/mês. Fora do beta, estimar US$ 25–60/mês.
- Cobrança: grátis com cota pequena e plano pago por mais espaço; a licença do app (0010 §3) fica atrelada à conta. Pagamento só depois da v1.
- Marca: "PLAYVS" é de terceiro; usar PlayTracks (checar marca e domínio antes de abrir ao público).

## Dropbox como armazenamento: limites e riscos

Tudo fica numa só conta (a do Fabiano); os usuários nunca falam com o Dropbox, só com o site.

- **Taxa da API:** o Dropbox limita por app/usuário sem publicar números; responde 429 com `Retry-After`. O servidor enfileira, espera e repete (já é o R18 da 0010). Listar a biblioteca vem do banco, não de `list_folder`.
- **Tamanho:** uma chamada de upload aceita até 150 MiB; acima disso, sessão de upload em blocos (já existe no app). Hash de conteúdo conferido no fim.
- **Banda e velocidade:** o Dropbox não é uma CDN; muitos downloads simultâneos de arquivos grandes podem ser limitados. Aceitável para dezenas de usuários que baixam antes do show.
- **Termos (a confirmar com o Dropbox antes de abrir ao público):** guardar arquivos de terceiros num app que serve vários usuários pode exigir o app em produção (aprovação do Dropbox) e pode ferir os termos do plano Business (uso como hospedagem de conteúdo). Não pesquisei a redação atual: ler a Dropbox Platform Developer Terms e os termos do plano, ou perguntar ao suporte.
- **Risco de conta única:** uma denúncia de direitos autorais ou suspensão do Dropbox afeta **todos** os usuários **e** o acervo pessoal do Fabiano. Mitigação: conta Dropbox separada só para o PlayTracks e backup periódico.
- **Segredos:** o token de refresh vale a conta inteira; fica só no servidor (cofre de segredos), com escopo mínimo e app folder.
- **Privacidade:** o administrador do Dropbox (o Fabiano) enxerga os arquivos de todos; dizer isso na política de privacidade.
- **Quando migrar para R2/S3:** abrir ao público (mais de ~50 usuários ativos ou qualquer cobrança), o Dropbox recusar o uso multiusuário, 429 frequentes, ou uso passar de ~2 TB.

## Perguntas em aberto (com recomendação)

1. **Quem usa na v1:** só convidados ou aberto ao público? *Recomendo convite*, para limitar custo e risco de direitos autorais.
2. **Análises pesadas (Whisper, acordes) no servidor?** *Recomendo não na v1*: continuam no Windows e o site importa o resultado. Servidor forte é caro.
3. **Stack do site:** Flutter Web ou React? *Recomendo Flutter Web* (reuso da Montagem), em Cloudflare Pages. Os Workers são em TypeScript.
4. **Autenticação:** *Decidido (Fabiano, 26/12/2026): contas manuais criadas pelo admin, sem recuperação; mais robusto quando migrar para o domínio.*
5. **Armazenamento:** *Decidido na v1 (26/12/2026, pedido do Fabiano): Dropbox dele.* Fabiano (26/12/2026): usar a mesma conta dele por ora, poucos usuários para validar; separar antes de abrir ao público. Migrar para S3/R2 pelos gatilhos acima.
6. **Formato guardado:** original, convertido ou os dois? *Recomendo o convertido (48 kHz) + original por 30 dias*, para economizar espaço.
7. **Cota e preço.** *Recomendo 5 GB grátis no beta*; decidir preço depois de medir o custo real.
8. **Compartilhar entre usuários** pode contar como distribuição de música de terceiros: precisa de orientação jurídica antes de abrir ao público. *Recomendo grupos fechados (banda) na v1.*
9. **Nome/domínio** do site.

## Etapas sugeridas

1. Spec aprovada + ADR de stack, autenticação e armazenamento.
2. Contas + biblioteca + upload + conversão (R1–R9, R21–R25).
3. Seções, cifra e letra no site (R10–R13).
4. `CloudStorage` no app e sincronização (R17–R19).
5. Compartilhamento, papéis, cotas e painel admin.
