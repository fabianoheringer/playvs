# Spec 0013 — Criar nova música (app e site)

Status: Aprovada em 28/12/2026 (só .zip) · Pedido do Fabiano em 28/12/2026 · Relacionada: 0012 (gerenciador web)

## Objetivo
Criar uma música do zero com os dados e os stems de uma vez, pelo app Windows ou pelo site, caindo na mesma biblioteca da nuvem. Hoje o app tem "Enviar do computador" (só pasta, título = nome da pasta, sem dados); isso vira "Criar nova música".

## Requisitos
- **R1 (app).** No modal "Adicionar música" o botão "Enviar do computador" passa a se chamar "Criar nova música" e abre direto a janela de criação.
- **R2 (dados).** A janela tem os mesmos campos do `playvs-song.json`: título (obrigatório), artista, gênero, tom, BPM, compasso (padrão 4/4), idioma, tags, notas. BPM e compasso valem como fonte única (spec 0004 R19, decisão de 27/12).
- **R3 (stems).** Na mesma janela: escolher arquivos WAV/MP3, uma pasta ou um `.zip`. Do zip só entram `.wav` e `.mp3` (pastas, arquivos ocultos e `__MACOSX` são ignorados). A lista mostra cada stem com o tipo sugerido pelo nome (click, guia ou banda), editável antes de criar; dá para tirar um item.
- **R4 (segurança do zip).** Recusa nome com `..` ou caminho absoluto (zip slip), mais de 64 arquivos úteis ou mais de 4 GiB descompactados; nome gravado só com o último trecho do caminho; extração em pasta do app, nunca fora dela.
- **R5 (repetida).** Título e artista iguais (sem acento nem caixa) aos de música já existente na nuvem ou no app: bloqueia antes de copiar ou converter, dizendo qual é.
- **R6 (fluxo no app).** Criar = copiar/extrair para a pasta do app, converter para 48 kHz descartando a cópia, enviar dados e stems à nuvem e pôr na setlist. Com botão Cancelar; interrompido, retoma sem repetir o que já subiu.
- **R7 (site).** O site tem a mesma janela "Criar nova música" (dados, stems soltos ou `.zip`). O zip é aberto no navegador (biblioteca inclusa no site, sem CDN) e cada stem sobe pelo fluxo atual (reserva, envio ao Dropbox, confirmação). No navegador o áudio sobe no formato original; o app converte para 48 kHz ao baixar.
- **R8 (zip no app).** O app abre `.zip` localmente (sem internet).

## Critérios de aceite
- A1. O botão mostra "Criar nova música" e abre a janela com todos os campos de R2.
- A2. Com um zip de 6 WAV + 1 MP3 + `__MACOSX/` + `Thumbs.db`, a lista mostra 7 stems e nenhum dos ignorados.
- A3. Zip com `../x.wav` é recusado com mensagem; nada é gravado fora da pasta.
- A4. Zip com 65 arquivos de áudio ou 4 GiB + 1 descompactados é recusado.
- A5. Título+artista repetidos bloqueiam sem copiar nada (teste conta os arquivos na pasta do app).
- A6. Criar no app: música na nuvem com os campos, stems, BPM/compasso preenchidos, na setlist; Cancelar no meio e criar de novo não reenvia o que subiu.
- A7. Criar no site com o mesmo zip dá a mesma lista de stems e tipos (teste do módulo de zip e do formulário).
- A8. Músicas criadas no app e no site aparecem iguais nas duas pontas (dados e tipos).

## Fora do escopo
- `.rar` (ver decisão aberta), 7z e outros formatos.
- Editar seções, acordes e letras no site (E5 do plano 0012).
- Converter para 48 kHz no navegador.
- Importar cifra junto do zip.

## Decisão aberta
`.rar`: não há leitor de RAR em Dart puro nem no navegador sem um componente extra (7-Zip embutido no instalador, licença do unRAR com restrição; no site, um módulo WASM de ~1 MB). Proposta: v1 só `.zip`, com mensagem "converta para .zip" ao escolher `.rar`; RAR entra depois, se a necessidade se mostrar.
