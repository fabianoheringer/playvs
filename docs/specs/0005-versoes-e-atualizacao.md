# 0005 – Versões e atualização pelo próprio app

Status: Aprovada em 13/12/2026 (pedido do Fabiano: "controle de versões, atualizar pelo próprio
app, inclusive com uma janela para as notas de versão"; ele vai distribuir o app a testadores)
Fase: exceção do ADR-004 (antes do Portão 1), sobre o app da spec 0004
Relacionadas: spec 0004 (app v1, R5 e R14), ADR-005 (onde as versões ficam)

## Objetivo

Cada build distribuído tem um número de versão, notas do que mudou, e o app instalado num
notebook de testador descobre a versão nova, mostra as notas e se atualiza com um clique, sem o
testador baixar .zip à mão. Nada disso pode atrapalhar o show: o app nunca procura, baixa ou
instala nada com a música tocando, e sem internet ele funciona igual.

## Fora do escopo

- Assinatura de código do .exe (Authenticode) e instalador .msi: o pacote segue um .zip.
- Assinatura própria do manifesto (Ed25519). A integridade vem do HTTPS do GitHub e do SHA-256
  do .zip dentro do manifesto (ver Riscos). Fica na lista de espera.
- Canais (beta, estável), atualização em segundo plano com o app fechado, atualização parcial
  (só os arquivos que mudaram) e Mac/iPad.
- Voltar para uma versão anterior pelo app. A versão anterior fica guardada numa pasta e a volta
  automática só acontece se a nova não abrir (R9).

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
  "format": 1,
  "version": "0.2.0",
  "date": "2026-12-20",
  "commit": "abc1234",
  "windows": {
    "url": "https://github.com/fabianoheringer/playvs-releases/releases/download/v0.2.0/playvs-windows-0.2.0.zip",
    "sha256": "64 dígitos hexadecimais",
    "size": 31457280
  },
  "notes": [
    {"version": "0.2.0", "date": "20/12/2026", "items": ["..."]},
    {"version": "0.1.0", "date": "13/12/2026", "items": ["..."]}
  ]
}
```

`format` maior que 1 é ignorado pelo app ("formato de atualização mais novo; baixe o .zip à
mão"). Campo desconhecido é ignorado.

## Requisitos

| ID | Requisito | Peso |
| --- | --- | --- |
| R1 | O app mostra a versão instalada na barra de cima; clicar abre a janela de notas e atualização | Obrigatório |
| R2 | A janela mostra as notas da versão instalada (embutidas) e, se houver versão nova, as notas das versões novas, o tamanho do download e o botão "Atualizar" | Obrigatório |
| R3 | Procura atualização ao abrir (15 s depois) e a cada 6 h, só com o transporte parado; o testador pode desligar em Saídas ("Procurar atualizações") e procurar à mão na janela | Obrigatório |
| R4 | Versão nova encontrada vira um aviso discreto na barra de cima ("Nova versão 0.2.0"); nada de diálogo que abre sozinho | Obrigatório |
| R5 | Com a música tocando: não procura, não baixa e não instala; um download em andamento é cancelado quando a música começa, e a janela não abre | Obrigatório |
| R6 | O download confere tamanho e SHA-256 do manifesto antes de qualquer arquivo ser trocado; falha não muda nada instalado | Obrigatório |
| R7 | Só baixa por HTTPS de `github.com`, `objects.githubusercontent.com` e `release-assets.githubusercontent.com` | Obrigatório |
| R8 | "Atualizar" fecha a interface de áudio, fecha o app, troca os arquivos da pasta do app, guarda a versão anterior e abre a versão nova | Obrigatório |
| R9 | Se a versão nova não continuar aberta 20 s depois de trocada, a anterior volta e abre de novo | Obrigatório |
| R10 | Na primeira abertura depois de mudar de versão, a janela "O que mudou" mostra as notas das versões novas (só com o transporte parado, que é como o app abre) | Obrigatório |
| R11 | Sem internet, servidor fora ou manifesto inválido: o app segue normal; a janela diz "Não consegui procurar: motivo"; nenhum aviso vermelho | Obrigatório |
| R12 | Pasta do app sem permissão de escrita (ex.: Arquivos de Programas): o app não baixa e diz "Mova a pasta do playvs para Documentos ou baixe o .zip" com o link | Obrigatório |
| R13 | Um `version` novo no pubspec chegando ao `main` gera o pacote, o manifesto, a versão no repositório público e a tag `vX.Y.Z`, sem passo manual | Obrigatório |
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
- **Download:** para `%LOCALAPPDATA%\playvs\atualizacoes\playvs-windows-X.Y.Z.zip.parcial`,
  renomeado sem `.parcial` depois de conferido. Tamanho acima do manifesto corta o download. O
  .zip conferido é extraído em `atualizacoes\X.Y.Z\`, que precisa ter `playvs.exe` e
  `playvs_bridge.dll`; senão, erro e nada muda. Arquivo já baixado e conferido é reaproveitado.
- **Troca dos arquivos (R8, R9):** o Windows não deixa sobrescrever o `.exe` aberto. O app grava
  `atualizacoes\instalar.ps1` (embutido no app) e o abre com
  `powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden`, passando o id do processo,
  a pasta nova, a pasta do app e a versão anterior; depois fecha a interface e sai. O script:
  1. espera o processo do app terminar (até 60 s);
  2. copia a pasta do app para `atualizacoes\anterior\` (apagando a cópia antiga);
  3. copia a pasta nova por cima da pasta do app, arquivo por arquivo, sem apagar o que não é do
     pacote (o testador pode ter guardado coisas ali);
  4. abre o `playvs.exe` novo com `--atualizado-de <versão anterior>` e espera 20 s; se o
     processo morreu, copia `anterior\` de volta e abre a versão anterior;
  5. escreve o resultado em `atualizacoes\instalar.log`.
  Erro no passo 3 restaura `anterior\` e abre a versão anterior.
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
| PowerShell bloqueado por política | O app não fecha; erro "Não consegui iniciar a instalação" com o link do .zip |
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
- A5 (R8, R9, R14): teste no CI Windows: o `instalar.ps1` troca uma pasta de app falsa, guarda a
  anterior, preserva um arquivo que não é do pacote e restaura a anterior quando o "app novo"
  morre antes de 20 s. O `%APPDATA%` não é tocado (o script não recebe esse caminho).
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
- PowerShell desligado por política da empresa: o testador baixa o .zip à mão (o link aparece).
