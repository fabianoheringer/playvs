# 0005 – Versões e atualização pelo próprio app

Status: Aprovada em 13/12/2026 (pedido do Fabiano: "controle de versões, atualizar pelo próprio
app, inclusive com uma janela para as notas de versão"; ele vai distribuir o app a testadores)
Fase: exceção do ADR-004 (antes do Portão 1), sobre o app da spec 0004
Relacionadas: spec 0004 (app v1, R5 e R14), ADR-005 (onde as versões ficam), ADR-007 (instalador)

> Revisada em 13/12/2026 (0.3.1): a troca de arquivos por script PowerShell (0.1.0 a 0.3.0) não
> funcionou no notebook do Fabiano (o PowerShell aberto pelo app morria antes de rodar). A pedido
> dele, a instalação e a atualização passam a usar um instalador Inno Setup (ADR-007). As partes
> abaixo já descrevem o instalador.

## Objetivo

Cada build distribuído tem um número de versão, notas do que mudou, e o app instalado num
notebook de testador descobre a versão nova, mostra as notas e se atualiza com um clique, sem o
testador baixar .zip à mão. Nada disso pode atrapalhar o show: o app nunca procura, baixa ou
instala nada com a música tocando, e sem internet ele funciona igual.

## Fora do escopo

- Assinatura de código do .exe e do instalador (Authenticode) e pacote .msi. Sem assinatura, a
  primeira instalação mostra o aviso do SmartScreen ("Mais informações" → "Executar assim mesmo");
  a atualização pelo app não mostra, porque o arquivo baixado pelo app não leva a marca da web.
- Assinatura própria do manifesto (Ed25519). A integridade vem do HTTPS do GitHub e do SHA-256
  do .zip dentro do manifesto (ver Riscos). Fica na lista de espera.
- Canais (beta, estável), atualização em segundo plano com o app fechado, atualização parcial
  (só os arquivos que mudaram) e Mac/iPad.
- Voltar para uma versão anterior pelo app, e a volta automática se a versão nova não abrir (o R9
  antigo). Para voltar, instala-se o setup da versão anterior, que está na página de versões.

## Números de versão

- Formato `MAJOR.MINOR.PATCH` (SemVer). A fonte única é o `version:` do
  `app/playvs/pubspec.yaml`; o número depois do `+` é o número do build no Windows. Enquanto o app
  for de teste, `MAJOR` fica em 0. A primeira versão distribuída é a `0.1.0`.
- `app/playvs/lib/version.dart` repete o número numa constante (o Dart não lê o pubspec em
  execução); um teste confere que os dois batem.
- Uma versão nasce quando um `version:` novo do pubspec chega ao `main` (o merge do pull request
  que sobe o número). O CI de versão publica e cria a tag `vMAJOR.MINOR.PATCH` no `playvs`; versão
  que já tem tag não sai de novo. Uma tag empurrada à mão também publica. O CI recusa se a tag não
  bater com o pubspec ou se faltar a entrada nas notas.
- O build mostra versão e commit (`--dart-define=PLAYVS_COMMIT=<sha curto>`) na janela de notas.

## Notas de versão

- Arquivo `app/playvs/NOTAS-DE-VERSAO.md`, em português, da versão mais nova para a mais antiga:

```markdown
## 0.2.0 – 20/12/2026
- Novidade ou correção, uma por linha, escrita para o músico.

## 0.1.0 – 13/12/2026
- Primeira versão para testadores.
```

- O arquivo vai embutido no app (asset), então as notas da versão instalada abrem sem internet.
- O manifesto da versão nova leva as notas de todas as versões até ela (até 20), e a janela
  mostra só as mais novas que a instalada.

## Onde as versões ficam (ADR-005)

O repositório `playvs` é privado; os testadores não têm acesso. As versões vão para os Releases
de um repositório **público** só de binários, `fabianoheringer/playvs-releases`. Cada versão tem
dois arquivos:

- `playvs-windows-X.Y.Z.zip`: o mesmo pacote do CI da spec 0004.
- `playvs-update.json`: o manifesto.

O app lê `https://github.com/fabianoheringer/playvs-releases/releases/latest/download/playvs-update.json`.
O endereço pode ser trocado no build com `--dart-define=PLAYVS_UPDATE_URL=...`.

```json
{
  "format": 2,
  "version": "0.2.0",
  "date": "2026-12-20",
  "commit": "abc1234",
  "windows": {
    "url": "https://github.com/fabianoheringer/playvs-releases/releases/download/v0.2.0/playvs-windows-0.2.0.zip",
    "sha256": "64 dígitos hexadecimais",
    "size": 31457280,
    "installer": {
      "url": "https://github.com/fabianoheringer/playvs-releases/releases/download/v0.2.0/playvs-setup-0.2.0.exe",
      "sha256": "64 dígitos hexadecimais",
      "size": 14000000
    }
  },
  "notes": [
    {"version": "0.2.0", "date": "20/12/2026", "items": ["..."]},
    {"version": "0.1.0", "date": "13/12/2026", "items": ["..."]}
  ]
}
```

O app aceita só o `format` que conhece (hoje 2, com `windows.installer` obrigatório). Formato
maior ou menor vira "Não consegui procurar" com o motivo. As versões 0.1.0 a 0.3.0 leem o
formato 1 e recusam o 2, o que é o certo: o atualizador delas não funciona e elas precisam do
instalador baixado à mão uma vez. Campo desconhecido é ignorado.

## Requisitos

| ID | Requisito | Peso |
| --- | --- | --- |
| R1 | O app mostra a versão instalada na barra de cima; clicar abre a janela de notas e atualização | Obrigatório |
| R2 | A janela mostra as notas da versão instalada (embutidas) e, se houver versão nova, as notas das versões novas, o tamanho do download e o botão "Atualizar" | Obrigatório |
| R3 | Procura atualização ao abrir (15 s depois) e a cada 6 h, só com o transporte parado; o testador pode desligar em Saídas ("Procurar atualizações") e procurar à mão na janela | Obrigatório |
| R4 | Versão nova encontrada vira um aviso discreto na barra de cima ("Nova versão 0.2.0"); nada de diálogo que abre sozinho | Obrigatório |
| R5 | Com a música tocando: não procura, não baixa e não instala; um download em andamento é cancelado quando a música começa, e a janela não abre | Obrigatório |
| R6 | O download do instalador confere tamanho e SHA-256 do manifesto antes de rodá-lo; falha não muda nada instalado | Obrigatório |
| R7 | Só baixa por HTTPS de `github.com`, `objects.githubusercontent.com` e `release-assets.githubusercontent.com` | Obrigatório |
| R8 | "Instalar e reabrir" roda o instalador em silêncio na pasta do app (`/DIR`), fecha a interface de áudio e o app, e o instalador abre a versão nova no fim | Obrigatório |
| R9 | (Retirado na 0.3.1: o Inno Setup não volta a versão sozinho; ver Fora do escopo) | — |
| R10 | Na primeira abertura depois de mudar de versão, a janela "O que mudou" mostra as notas das versões novas (só com o transporte parado, que é como o app abre) | Obrigatório |
| R11 | Sem internet, servidor fora ou manifesto inválido: o app segue normal; a janela diz "Não consegui procurar: motivo"; nenhum aviso vermelho | Obrigatório |
| R12 | Pasta do app sem permissão de escrita (ex.: Arquivos de Programas): o app não baixa e diz "Mova a pasta do playvs para Documentos ou baixe o .zip" com o link | Obrigatório |
| R13 | Um `version` novo no pubspec chegando ao `main` gera o instalador, o .zip, o manifesto, a versão no repositório público e a tag `vX.Y.Z`, sem passo manual | Obrigatório |
| R17 | Instalador por usuário, sem administrador, em `%LOCALAPPDATA%\Programs\playvs`, com atalho no Menu Iniciar (e na Área de Trabalho, se marcado) e desinstalador que não apaga `%APPDATA%\playvs` nem arquivos que não são do pacote | Obrigatório |
| R14 | Setlists, músicas, mix e ajustes (`%APPDATA%\playvs`) não mudam na atualização | Obrigatório |
| R15 | Cada passo da procura, do download e da instalação, e cada motivo de não seguir, vai para `atualizacoes\atualizacao.log` com data e hora; todo motivo de não seguir também aparece na janela | Obrigatório |
| R16 | Aberto de pasta temporária (de dentro do .zip: `%TEMP%`, `Rar$…`, `7zO…`), o app avisa na faixa de estado para extrair numa pasta e não baixa a atualização | Obrigatório |

## Design

- **O que roda onde:** tudo fora do callback e fora do motor. A procura e o download usam o
  `HttpClient` do `dart:io` (nenhum pacote de rede); SHA-256 pelo pacote `crypto` e o .zip pelo
  pacote `archive`, ambos sem rede. A extração e a soma rodam num isolate de trabalho para a tela
  não travar.
- **Estado:** `UpdateController` (Dart) com os estados `parado`, `procurando`, `disponível`,
  `baixando (progresso)`, `pronto para instalar`, `instalando` e `erro`. Ele lê
  `ShowController.isPlaying` antes de cada passo e escuta as mudanças: tocar cancela procura ou
  download (R5).
- **Comparação:** SemVer numérico (`0.10.0` > `0.9.3`); manifesto com versão igual ou menor que
  a instalada não oferece nada.
- **Download:** do `playvs-setup-X.Y.Z.exe` para `%LOCALAPPDATA%\playvs\atualizacoes\`, num
  `.parcial` renomeado depois de conferido (tamanho e SHA-256). Tamanho acima do manifesto corta o
  download. Arquivo já baixado e conferido é reaproveitado.
- **Instalação (R8, ADR-007):** o app abre o instalador (programa de janela, não de console, então
  o `Process.start` desligado do app basta) com `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART
  /CLOSEAPPLICATIONS /DIR=<pasta do app> /LOG=<atualizacoes\instalar.log>`, fecha a interface de
  áudio e sai. O instalador espera ou fecha o que ainda estiver aberto na pasta, troca os arquivos
  e, pelo `[Run]` sem `skipifsilent`, abre o playvs de novo. `/DIR` mantém a pasta atual, então
  uma cópia antiga extraída do .zip vira instalação na mesma pasta.
- **Instalador (`app/installer/playvs.iss`):** Inno Setup 6, `AppId` fixo, `PrivilegesRequired=lowest`,
  pasta padrão `{localappdata}\Programs\playvs`, português do Brasil, `CloseApplications=force`.
  O CI compila com `app/installer/build-installer.ps1` (instala o Inno pelo Chocolatey se faltar).
- **Pós-atualização (R10):** `app.json` ganha `lastSeenVersion` (campo novo e opcional; `format`
  continua 1, porque o app antigo ignora o campo). Se a versão instalada for maior, a janela
  "O que mudou" abre ao iniciar, com as notas embutidas mais novas que `lastSeenVersion`, e o
  campo é atualizado. Na primeira abertura de todas (sem `lastSeenVersion`) a janela não abre.
- **Ajuste:** `checkForUpdates` (padrão ligado) no `app.json`, com chave em Saídas.
- **CI de versão (`.github/workflows/release.yml`, R13):** dispara com push no `main` que muda o
  pubspec (ou o próprio workflow) e com tag `v*`. Tarefa Linux de conferência: lê a versão do
  pubspec, confere a entrada nas notas e pula se a tag `vX.Y.Z` já existir. Tarefa Windows: compila a ponte e o app com
  `--build-name/--build-number` e `PLAYVS_COMMIT`, empacota o .zip. Tarefa Linux: calcula o
  SHA-256, gera o `playvs-update.json` com o script `app/tools/make_update_manifest.py`
  (testado no CI comum) e cria a versão no `playvs-releases` com o segredo
  `PLAYVS_RELEASES_TOKEN` (token com escrita só nesse repositório), anexando .zip e manifesto. A
  versão sai como "latest" e o texto dela são as notas. Por último, cria a tag `vX.Y.Z` no
  `playvs` com o `GITHUB_TOKEN` (a sessão do Claude na nuvem não consegue empurrar tags).

## Erros e casos-limite

| Situação | O que o app faz |
| --- | --- |
| Sem internet ou GitHub fora | Estado "Não consegui procurar" com o motivo, só na janela; tenta de novo em 6 h |
| Manifesto inválido ou `format` maior | Mesma coisa, com o motivo |
| Download cortado | Erro na janela; o `.parcial` fica e a próxima tentativa começa do zero |
| SHA-256 ou tamanho diferente | Apaga o arquivo, erro "Download corrompido", nada muda |
| .zip sem `playvs.exe` ou `playvs_bridge.dll` | Erro "Pacote incompleto", nada muda |
| Música começa durante o download | Download cancelado, aviso cinza na faixa de estado; nada de diálogo |
| Pasta do app sem escrita | R12, sem baixar |
| App aberto de dentro do .zip | R16: aviso na faixa ao abrir; a janela explica e mostra o link |
| Antivírus ou política bloqueia o instalador | O app não fecha; erro "Não consegui iniciar a instalação" com o link do instalador e o registro |
| Versão nova não abre | O script volta a anterior (R9) e o `instalar.log` diz o motivo |
| Disco cheio na cópia | O script restaura `anterior\` e abre a anterior |
| Notebook desligado no meio da troca | Na próxima abertura, a versão que estiver na pasta abre; `anterior\` continua lá para cópia à mão (raro: a troca leva segundos) |

## Critérios de aceite

Adicionados em 13/12/2026, depois do primeiro teste real (o app aberto de dentro do .zip pelo
WinRAR não baixou nada e não disse por quê): R15 e R16, com A10 e A11.

- A1 (R1, R2): teste de widget: a barra mostra `v0.1.0`; clicar abre a janela com as notas
  embutidas da 0.1.0; com versão nova no manifesto falso, a janela mostra as notas novas, o
  tamanho e "Atualizar".
- A2 (R3, R4, R5): teste com relógio falso: a procura acontece 15 s depois de abrir e a cada 6 h;
  tocando, não procura; com o ajuste desligado, não procura; versão nova acende o aviso na barra
  sem abrir janela; com a música tocando a janela não abre.
- A3 (R5, R6, R11): teste com servidor HTTP local: download bom fica pronto; SHA-256 errado,
  tamanho errado, manifesto inválido e servidor fora dão erro sem tocar a pasta do app; tocar no
  meio cancela o download.
- A4 (R7): teste: URL `http://` ou de outro domínio é recusada, no manifesto e no redirecionamento.
- A5 (R8, R14, R17): teste no CI Windows (`app/installer/test_instalador.ps1`): o setup em modo
  silencioso numa pasta com espaço que já tem uma versão velha troca os arquivos, preserva um
  arquivo que não é do pacote, deixa o log do Inno com sucesso e o desinstalador; a desinstalação
  silenciosa tira o playvs.exe e preserva o arquivo do usuário. Teste do app: "Instalar e reabrir"
  abre o instalador com os parâmetros acima e nenhum caminho de `%APPDATA%`.
- A6 (R10): teste de widget: com `lastSeenVersion` 0.0.9 e o app em 0.1.0, "O que mudou" abre
  com as notas da 0.1.0 e o campo vira 0.1.0; sem `lastSeenVersion`, não abre.
- A7 (R12): teste: pasta do app sem escrita dá o aviso com o link e não baixa.
- A8 (R13): teste do script do manifesto (tag errada recusada, notas extraídas, SHA-256 e tamanho
  certos) e a primeira versão `0.1.0` publicada no `playvs-releases` com os dois arquivos.
- A9: testes: `version.dart` = pubspec, e as notas têm a entrada da versão do pubspec.
- A10 (R15): teste: procurar, baixar e instalar deixam uma linha por passo no log; baixar com a
  música tocando deixa o motivo no log e na janela; o arquivo de log tem data e hora e gira acima
  de 1 MB.
- A11 (R16): teste: pastas `Rar$…`, `7zO…` e dentro do `%TEMP%` são reconhecidas (e
  `Documentos\playvs` não); nelas o app avisa na faixa e não baixa.

## Plano de teste

A1, A2, A3, A4, A6, A7 e A9 no `flutter test` (CI Linux). A5 no CI Windows (tarefa do app).
A8: o script no CI comum e a publicação da primeira versão. Teste real: o Fabiano instala a 0.1.0,
eu publico uma 0.1.1 só com nota, e ele atualiza pelo app.

## Riscos

- Quem tiver o token de escrita do `playvs-releases` pode publicar um .exe que os testadores vão
  rodar. O token só escreve naquele repositório e fica nos segredos do `playvs`; a assinatura
  Ed25519 do manifesto fica na lista de espera para quando houver mais testadores.
- Antivírus pode estranhar um app que baixa e troca o próprio .exe. Se acontecer, o caminho é
  assinar o .exe (fora do escopo).
- Instalador sem assinatura digital: o SmartScreen avisa na primeira instalação manual ("Mais informações" → "Executar assim mesmo"); antivírus pode bloquear. O link do instalador aparece no erro.
