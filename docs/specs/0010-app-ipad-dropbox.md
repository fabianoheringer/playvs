# 0010 – App para iPad (TestFlight) com músicas no Dropbox

Status: Rascunho, espera a aprovação do Fabiano (pedido em 14/12/2026; revisado no mesmo dia com a
biblioteca compartilhada e a camada de armazenamento)
Fase: exceção do ADR-004 (antes do Portão 1), sobre o app da spec 0004
Relacionadas: spec 0002 (motor), 0004 (app), 0005 (versões), 0006 (Whisper), 0008 (acordes),
ADR-003 (build do iPad, hoje "em aberto"; esta spec propõe a decisão), ADR-005

## Objetivo

O mesmo app Flutter rodando no iPad, tocando pela UMC202HD por USB com o motor C++ e CoreAudio,
distribuído pelo TestFlight. As músicas ficam no Dropbox Business (acesso "App folder": o app só
enxerga `Apps/<nome do app>`). O Dropbox é uma **biblioteca de músicas** compartilhada entre
Windows e iPad: a música carregada no Windows (com os dados dela: artista, gênero, tom original,
BPM etc., como no MultiTracks) aparece no iPad para entrar na setlist. Antes do show o Fabiano baixa o setlist para o disco do iPad; no
show **nunca** se toca da nuvem e nada depende de internet.

## Decisões do Fabiano (14/12/2026)

- Dropbox com "App folder", não "Full Dropbox".
- Música sempre baixada para o disco do iPad antes de tocar.
- TestFlight; Xcode Cloud preferido, GitHub Actions com macOS como alternativa (repo público,
  então os minutos são grátis).

## Fora do escopo

- iPhone, Mac, Android. Só iPad com USB-C, em paisagem.
- Tocar com a música em streaming, e baixar com o app em segundo plano ou com a tela apagada (v1:
  baixar com o app aberto e a tela ligada).
- Enviar músicas **do iPad** para a biblioteca (quem envia é o Windows; o iPad só lê e baixa).
- Sincronizar `app.json` inteiro ou setlists entre aparelhos: cada aparelho tem a sua setlist
  (R13). Só a biblioteca de músicas é compartilhada.
- Licença comercial, contas de usuário, setlist por usuário, músicas compartilhadas entre
  usuários e armazenamento profissional: **só se projeta o caminho** (§4, camada de armazenamento),
  nada disso é implementado agora.
- Vídeo (issue #13), pedal MIDI, App Store pública, assinatura de atualização própria.
- Atualização pelo app: no iPad quem atualiza é o TestFlight (R17).

## 1. Motor no iOS

| # | Requisito | |
|---|---|---|
| R1 | O núcleo (`engine/src`) continua sem JUCE e compila para arm64 iOS sem mudar. FTZ/DAZ já têm caminho ARM64 (`fpu.h`) | Obrigatório |
| R2 | A camada `engine/device-juce` ganha o aparelho CoreAudio da JUCE (`JUCE_COREAUDIO`). Sem ASIO. Taxa fixa de 48 kHz; se o aparelho recusar 48 kHz, o app avisa e não toca (nada de conversão em execução) | Obrigatório |
| R3 | `AVAudioSession` categoria `playAndRecord` (a entrada serve ao teste de retorno e ao futuro), `preferredIOBufferDuration` de 128 amostras (2,7 ms), 256 se 128 perder buffer. A rota é a da UMC202HD; com ela solta, o app mostra "interface não encontrada" e não toca pelo alto-falante do iPad sem o Fabiano mandar | Obrigatório |
| R4 | Eventos do iOS tratados: cabo solto (mudança de rota), ligação e Siri (interrupção: o motor para e a posição é guardada), app indo para segundo plano (`UIBackgroundModes: audio` para não cortar com a tela travada), tela sempre ligada com o Palco aberto (`idleTimerDisabled`) | Obrigatório |
| R5 | A ponte (`app/native`) vira biblioteca estática ligada ao app (o iOS não carrega DLL solta); o Dart abre com `DynamicLibrary.process()`. O mesmo para `app/speech` (Whisper). Windows continua com a DLL | Obrigatório |
| R6 | O caminho do callback não muda e segue o checklist de tempo real do `CLAUDE.md`. Os callbacks da JUCE no CoreAudio entram na revisão linha a linha | Obrigatório |

## 2. Mudanças no app

| # | Requisito | |
|---|---|---|
| R7 | Pastas: dados do app em `Application Support` (`store.dart`, `speech_model.dart`, hoje com `%APPDATA%`); músicas em `Documents/PlayVS/`, visível no app Arquivos (`UIFileSharingEnabled`). `path_provider` entra no pubspec | Obrigatório |
| R8 | Seletor de pasta/arquivo: o `file_selector` serve para importar do app Arquivos; conferir se escolher pasta funciona no iOS e, se não, importar arquivo a arquivo | Obrigatório |
| R9 | Whisper (spec 0006): o mesmo `whisper.cpp` compilado para iOS (Accelerate; Metal só se medir ganho). Modelo `ggml-base-q5_1` (57 MB) baixado uma vez do Hugging Face, como no Windows, e marcado para não entrar no backup do iCloud. Só roda parado, com o botão cancelar, e avisa se o iPad esquentar (tempo medido no A12 do iPad real) | Obrigatório |
| R10 | Acordes pelo áudio (spec 0008): o modelo roda em Dart no iPad; conferir o tempo de uma música de 5 min no iPad do Fabiano e, se passar de 2 min, rodar em isolate com progresso. Pesos do modelo vão como asset | Obrigatório |
| R11 | Toque: alvos de pelo menos 44 pt; sem dica de passar o mouse; faders e knobs do Mixer por arrastar; segurar 1 s para parar continua igual. Os controles do Palco (loop, seção, Final, segurar, fade, banda toda, 0.9.0) são a base: só se confere o tamanho e se não escapam com a mão no vidro. Layout fixo em paisagem, sem rolagem no Palco | Obrigatório |
| R12 | Código só de Windows isolado: `window_close.dart` e `update/platform_io.dart` (instalador Inno) ficam atrás de `Platform.isWindows`; no iOS a tela de versão mostra só o número e as notas, sem "procurar atualização" | Obrigatório |
| R13 | Setlist: fica no aparelho (`app.json`), montada com músicas da biblioteca. Não se grava setlist no Dropbox (cada usuário terá a sua, §4). Cifra, seções e letra moram na pasta de cada música (`poc-manifest.json`, arquivo de cifra), então vêm junto | Obrigatório |

## 3. Dropbox

Estrutura no Dropbox (dentro do App folder), uma pasta por música:

```text
Apps/PlayVS/
  Nome da música/  (playvs-song.json, stems .wav/.mp3, poc-manifest.json, cifra)
```

`playvs-song.json` guarda os dados da música (campo `format`, que sobe quando o formato muda;
campos desconhecidos são preservados ao regravar): `id` (UUID fixo, a identidade da música; o
caminho pode mudar), título, artista, gênero, tom original, BPM, compasso, duração, idioma,
tags, observações, data de alteração e a lista de arquivos com tamanho e `content_hash`.
No Windows, a Montagem ganha o painel "Dados da música" (o BPM e o tom detectados, R19 da spec
0004, entram como sugestão) e o botão "Enviar para a biblioteca". No iPad, a tela **Biblioteca**
lista, busca e filtra por esses dados, mostra se a música está baixada e a põe na setlist.

| # | Requisito | |
|---|---|---|
| R14 | Login com OAuth 2 PKCE (sem segredo no app; no Windows, redirecionamento para `http://localhost`): navegador do sistema (`ASWebAuthenticationSession` no iPad), `token_access_type=offline`. O refresh token fica no Keychain (iPad) ou no Gerenciador de Credenciais (Windows). Escopos: `files.metadata.read`, `files.content.read` e `files.content.write` (o envio do Windows) | Obrigatório |
| R14a | Biblioteca: o Windows envia a pasta da música ao App folder (arquivos grandes em sessão de upload em blocos, retomável, conferindo o `content_hash`; `playvs-song.json` por último, para a música só aparecer completa). O iPad lista as músicas lendo os `playvs-song.json` (`list_folder` e `list_folder/continue`), guarda uma cópia local e mostra a Biblioteca também sem internet | Obrigatório |
| R15 | "Baixar setlist": mostra o tamanho total e o espaço livre, baixa as músicas faltantes ou desatualizadas (`list_folder` + `download`, 2 arquivos ao mesmo tempo), grava em `.part`, retoma por `Range`, confere o `content_hash` do Dropbox (SHA-256 em blocos de 4 MB, com o pacote `crypto` que já existe) e só então renomeia. Barra de progresso por música; cancelar e tentar de novo não refazem o que já veio | Obrigatório |
| R16 | Aviso de música faltando: a Setlist e o Palco marcam cada música como completa, incompleta, desatualizada (hash diferente do que o Dropbox tinha no download) ou ausente. A conferência é **local** (usa o hash guardado no download), então funciona sem internet. Tocar continua permitido numa música marcada, com confirmação; no cabeçalho da Setlist aparece "2 músicas sem baixar" | Obrigatório |
| R17 | Rede só por ação do Fabiano (entrar, baixar, procurar versão do app não existe no iPad) e **nunca com música tocando**: com o motor tocando, os botões de rede ficam desligados e downloads em andamento pausam | Obrigatório |
| R18 | Erros: sem internet, token vencido ou revogado (pede entrar de novo sem apagar nada baixado), disco cheio (avisa antes de começar), arquivo mudou durante o download (baixa de novo), limite de taxa do Dropbox (espera o `Retry-After`). Nada baixado é apagado sozinho; "Liberar espaço" pergunta música por música | Obrigatório |

### Camada de armazenamento (projeto, só a interface é feita agora)

Hoje há um único destino, o Dropbox; amanhã haverá usuários, licença e armazenamento
profissional. Para isso não exigir reescrever o app, nenhuma tela nem o controlador fala com o
Dropbox: tudo passa por `LibraryStorage` (Dart, `lib/storage/`), com:

- `listSongs()` → resumos (`id`, metadados, tamanho, versão/hash), com cache local;
- `download(songId, destino, progresso)` e `upload(pasta, progresso)`, ambos retomáveis;
- `signIn()`/`signOut()`/`currentAccount` (conta separada do armazenamento).

Implementações: `DropboxStorage` (a real), `FolderStorage` (uma pasta local; serve de dublê nos
testes e para quem não quiser nuvem). O resto do app usa o `id` da música e nunca o caminho do
Dropbox. Para o futuro, ficam previstos sem código: `ownerId` e `license` no
`playvs-song.json` (preservados mesmo desconhecidos), setlist ligada ao usuário (não à
biblioteca), e a mesma música referenciada por vários usuários. Direitos autorais das músicas
compartilhadas entram na spec dessa fase.

## 5. Riscos

- **Latência.** Na UMC com ASIO medimos 576 amostras ida e volta com buffer 128. No iPad o esperado é
  parecido ou melhor, mas não se sabe: medir com o teste de retorno (cabo saída 1→entrada 1) no
  iPad real antes de qualquer ensaio. Critério: buffer 128 ou 256 sem nenhum buffer perdido em
  1 h de áudio.
- **Memória.** O iOS mata o app que passa do limite (em iPads com 4 GB, algo em torno de 2 GB).
  O motor lê do disco em fluxo, mas a pré-carga da próxima música, a forma de onda e a análise de
  acordes somam. Medir o pico com uma música de 16 stems e a próxima carregando; critério: abaixo
  de 40% da RAM do iPad.
- **Energia da UMC.** A UMC202HD é alimentada pelo USB; o iPad pode não aguentar com phantom power.
  Usar um hub USB-C com alimentação própria. O app mostra o erro de rota se ela cair (R4).
- **Vídeo e tela.** Vídeo já fez perder buffer no notebook (A1). No iPad, nada além do app
  roda durante o show (modo Não Perturbe ligado pelo Fabiano); o vídeo (issue #13) é outra spec.
- **Download grande.** Multitrack com stems WAV passa de 1 GB por música. Com o app aberto e a
  tela ligada (R15, v1) baixar uma setlist inteira pode levar vários minutos em Wi-Fi bom; se for
  um problema real, a v2 usa `URLSession` em segundo plano.
- **Build sem Mac.** O Xcode Cloud só cria o primeiro fluxo de um app no Xcode de um Mac
  (ADR-003). Se o Fabiano não tiver acesso a um Mac por uma tarde, vale a rota 2 do ADR-003 (ver §6).
- **Dropbox Business.** O administrador do time pode exigir aprovar o app; o app folder fica no
  espaço do próprio membro, não no espaço do time. Conferir no primeiro login.
- **Nome do app.** O nome do app no Dropbox e na App Store Connect precisa ser único; o nome da
  pasta no Dropbox é o do app.

## 6. Build e distribuição (proposta para o ADR-003)

1. **Rota principal: Xcode Cloud.** Projeto iOS commitado em `app/playvs/ios/`. O
   `ci_post_clone.sh` (em `ios/ci_scripts/`) instala o Flutter fixo na versão do projeto, roda
   `flutter pub get`, `flutter build ios --config-only` e `pod install`; o `ci_pre_xcodebuild.sh`
   compila a ponte e o Whisper para iOS com CMake (gerador Xcode, JUCE 9.0.7 fixa). O número do
   build vem do `CI_BUILD_NUMBER` e o da versão do `pubspec.yaml`, o mesmo do Windows.
2. **Alternativa: GitHub Actions em `macos-latest`** (grátis, repo público): `xcodebuild archive`
   com assinatura automática e chave da API do App Store Connect em segredos; o envio ao
   TestFlight por `xcrun altool` ou `fastlane pilot`. Não precisa de Mac.
3. O CI passa a ter um job "iOS compila" (sem assinar) em todo pull request que toque `app/` ou
   `engine/`, para a regra 4 do `CLAUDE.md` não deixar o iOS quebrar sem ninguém ver. O pull
   request que inclui isso muda a regra 4.
4. Testes: tudo que não toca CoreAudio roda no CI como hoje (Dart e C++). A ponte sobre CoreAudio
   só se prova no iPad real (critérios do §4), registrado no relatório do teste de retorno.

## O que o Fabiano precisa fazer

**Dropbox** (uma vez, em dropbox.com/developers/apps, na conta Business dele):

1. Criar app → *Scoped access* → *App folder* → nome único (esse nome vira a pasta
   `Apps/<nome>`; me diga qual escolheu).
2. Em *Permissions*: marcar `files.metadata.read`, `files.content.read` e `files.content.write` e salvar.
3. Em *Settings*: copiar a **App key** (não é segredo) e acrescentar dois *Redirect URI*: `br.com.fabianoheringer.playvs://oauth` (iPad, pode trocar pelo identificador que ele preferir) e `http://localhost` (Windows).
4. Se o administrador do time exigir, aprovar o app em Admin console → Apps.
5. Nada a subir à mão: o envio sai do app no Windows.

**App Store Connect e Apple** (uma vez):

1. Em Certificados, IDs e Perfis: criar o **Bundle ID** explícito (sugestão
   `br.com.fabianoheringer.playvs`), sem capacidades extras.
2. Em App Store Connect → Apps → novo app (iOS, nome único na loja, idioma português Brasil,
   o Bundle ID acima, SKU livre).
3. Em Usuários e acesso → Integrações: gerar uma **chave da API** (papel *App Manager*) se for pela
   rota 2; guardar o `.p8`, o Key ID e o Issuer ID (não colar no chat: vão para os segredos do
   GitHub por ele mesmo).
4. TestFlight → Testadores internos: ele e quem mais tiver conta no App Store Connect (sem revisão
   da Apple; testador externo exige a Revisão de Beta, fora do escopo).
5. Rota 1: com o Xcode num Mac, abrir `app/playvs/ios/Runner.xcworkspace`, criar o fluxo no Xcode
   Cloud (ramo `main`, ação *Archive iOS*, pós-ação TestFlight interno). Depois disso tudo se
   edita no App Store Connect pela web.
6. Responder a pergunta de criptografia como "só HTTPS padrão" (já vai no `Info.plist`).

## Critérios de aceite

- A1 (R1, R2, R5): o núcleo e a ponte compilam para iOS arm64 no CI; os testes C++ atuais seguem
  verdes nas outras plataformas.
- A2 (R3, R4): no iPad real, com a UMC202HD: toca a setlist por 1 h com buffer 128 ou 256 sem
  buffer perdido; soltar o cabo, receber ligação e travar a tela são registrados no log e
  descritos num relatório.
- A3 (R6): revisão linha a linha do callback no CoreAudio, em sessão nova, sem achado grave.
- A12 (R14a): teste com servidor falso: envio retomável, `playvs-song.json` só depois dos arquivos, o iPad lista uma biblioteca do cache sem rede e uma música incompleta não aparece como pronta.
- A13 (metadados e camada): ida e volta do `playvs-song.json` preservando campo desconhecido e lendo `format` antigo; o mesmo teste de contrato roda em `FolderStorage` e `DropboxStorage` (servidor falso).
- A4 (R7, R12, R13): teste de widget/unidade: as pastas certas por plataforma; `Platform.isIOS`
  esconde a atualização; a setlist continua local.
- A5 (R14): teste de unidade do PKCE (verificador, desafio S256, troca e renovação do token) com
  servidor falso; nunca o token no log.
- A6 (R15): teste com servidor falso: baixa, retoma depois de queda no meio, rejeita hash errado,
  não deixa `.part` como se fosse arquivo bom; teste do `content_hash` com valores de referência
  da documentação do Dropbox.
- A7 (R16, R17): teste de widget: música ausente/incompleta/desatualizada aparecem marcadas
  sem rede; com o motor tocando, o botão de baixar fica desligado e o download pausa.
- A8 (R18): testes para os cinco erros do R18.
- A9 (R9, R10): Whisper e acordes rodam no iPad real; tempos e pico de memória anotados.
- A10 (R11): teste de widget com tela de 1180×820 pt: Palco, Setlist, Mixer e Montagem sem
  overflow e com alvos de 44 pt nos controles do Palco.
- A11 (§5): o TestFlight entrega um build que abre no iPad e o número de versão bate com o do
  Windows.

## Ordem proposta (pull requests pequenos, só depois da aprovação)

0. Biblioteca no Windows: `LibraryStorage`, `playvs-song.json`, "Dados da música" e envio ao Dropbox (R14, R14a, A12, A13). Funciona antes de existir iPad.
1. ADR-003 aceito + projeto iOS + job "iOS compila" (A1, A11).
2. Motor/ponte no CoreAudio + pastas e isolamento do código de Windows (R1–R7, R12).
3. Dropbox: login, lista e download com hash (R14, R15, R18).
4. Biblioteca no iPad, aviso de faltante e regra de rede no show (R13, R16, R17).
5. Toque e layout no iPad; Whisper e acordes no iPad (R9–R11).

Perguntas abertas para o Fabiano: o modelo do iPad (chip e RAM), se ele tem um Mac por uma
tarde (decide a rota 1 ou 2) e o nome escolhido para o app no Dropbox.
