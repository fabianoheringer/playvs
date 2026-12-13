# app/

- `playvs/`: o app Flutter (spec 0004, exceção do ADR-004). Telas Palco, Mixer, Setlist, Saídas
  e Montagem, sobre o motor pela ponte nativa. Só Windows por enquanto.
- `speech/`: a `playvs_speech` (spec 0006, ADR-006), reconhecimento de fala com o whisper.cpp
  para sugerir as seções pela stem guia na Montagem. DLL separada da ponte; só com
  `-DPLAYVS_WITH_WHISPER=ON`.
- `native/`: a ponte `playvs_bridge` (API em C em `native/include/playvs/bridge.h`), que leva o
  motor e a camada de dispositivo JUCE (ASIO) numa DLL chamada pelo Dart por FFI. O núcleo dela
  não tem JUCE e roda nos testes do CI comum (`playvs_bridge_tests`).

## Versões e atualização (spec 0005)

Os testadores baixam a versão mais nova em
https://github.com/fabianoheringer/playvs-releases/releases/latest (repositório público só de
binários, ADR-005) e rodam o `playvs-setup-X.Y.Z.exe` (instala sem administrador em
`%LOCALAPPDATA%\Programs\playvs`, com atalho e desinstalador; o SmartScreen pode pedir "Mais
informações" → "Executar assim mesmo"). O .zip continua lá para quem prefere sem instalar. Daí em diante o app procura versão nova 15 s depois de abrir e a cada 6 h, só com a
música parada, e se atualiza pela janela que abre ao clicar no número da versão.

Para lançar uma versão:

1. Suba o número em `app/playvs/pubspec.yaml` (`version:`) e em `app/playvs/lib/version.dart`.
2. Escreva a entrada nova no topo de `app/playvs/NOTAS-DE-VERSAO.md` (os testes conferem os três).
3. Mergeie no `main`. O workflow "versão" vê o número novo, compila, gera o
   `playvs-update.json`, publica no `playvs-releases` com o segredo `PLAYVS_RELEASES_TOKEN` e cria
   a tag `v0.2.0` no `playvs`. Número que já tem tag não é publicado de novo.

A atualização usa o instalador Inno Setup (`app/installer/playvs.iss`, ADR-007): o app baixa o
`playvs-setup-X.Y.Z.exe`, confere o SHA-256, fecha e roda o instalador em modo silencioso na mesma
pasta, que reabre o app. O registro fica em `%LOCALAPPDATA%\playvs\atualizacoes\` (`atualizacao.log`
do app e `instalar.log` do instalador). Setlists, músicas e mixes (`%APPDATA%\playvs`) não mudam.

## Baixar pronto (build de desenvolvimento)

Cada execução do CI no GitHub (aba Actions, tarefa "App Windows (pacote)") publica o artefato
`playvs-windows`: um .zip com `playvs.exe`, a `playvs_bridge.dll` e o resto. Descompacte numa
pasta e abra o `playvs.exe`.

## Compilar no Windows

```powershell
powershell -ExecutionPolicy Bypass -File app\build-windows.ps1
```

O script compila a DLL em `build-app\` (com a JUCE e o ASIO) e depois o app; o CMake do Windows
do app copia a DLL para junto do `playvs.exe`. Sem a DLL, o app abre em modo de demonstração.

## Testes

```sh
cd app/playvs
flutter test      # motor falso: atalhos, falhas, cifra, mix, app.json
flutter analyze
```

## Onde ficam os dados

- `%APPDATA%\playvs\app.json`: setlists, músicas, mix, tom do dia e ajustes de saída (com
  `app.json.bak`).
- `%APPDATA%\playvs\logs\show-*.jsonl`: log JSON Lines de cada abertura da interface; o
  `playvs-poc report` lê esse arquivo.
- `%LOCALAPPDATA%\playvs\modelos\ggml-base-q5_1.bin`: modelo do Whisper das seções pela guia,
  baixado uma vez pela Montagem (spec 0006).
- Na pasta de cada música: `playvs-manifest.json` (gerado na importação) e `playvs.cifra.txt`.
