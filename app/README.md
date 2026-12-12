# app/

- `playvs/`: o app Flutter (spec 0004, exceção do ADR-004). Telas Palco, Mixer, Setlist, Saídas
  e Montagem, sobre o motor pela ponte nativa. Só Windows por enquanto.
- `native/`: a ponte `playvs_bridge` (API em C em `native/include/playvs/bridge.h`), que leva o
  motor e a camada de dispositivo JUCE (ASIO) numa DLL chamada pelo Dart por FFI. O núcleo dela
  não tem JUCE e roda nos testes do CI comum (`playvs_bridge_tests`).

## Baixar pronto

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
- Na pasta de cada música: `playvs-manifest.json` (gerado na importação) e `playvs.cifra.txt`.
