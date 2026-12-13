# 0006 – Seções sugeridas pela stem guia

Status: Aprovada em 13/12/2026 (pedido do Fabiano: "detectar e criar as seções automáticas
sugeridas; a melhor maneira é analisar a stem GUIA, que tem as seções faladas (Intro, Verso,
Refrão...)"; ele escolheu, num cartão, o Whisper offline no app para reconhecer os nomes)
Fase: exceção do ADR-004 (antes do Portão 1), sobre a tela Montagem da spec 0004
Relacionadas: spec 0004 (Montagem, arquivo de cifra), ADR-006 (Whisper e o modelo baixado)

## Objetivo

Na Montagem, um botão analisa a stem guia da música, acha cada fala ("Verso", "Refrão",
"Chorus"...), reconhece o nome e propõe as seções da cifra começando nos compassos certos. A
pessoa revisa a proposta (nome, compasso, quais entram) e só então ela substitui as seções do
rascunho, que vai para o disco ao salvar, como qualquer outra edição.

## Fora do escopo

- Detectar BPM, compasso e tom (outra thread); a análise usa os da cifra. O início vem da
  pré-contagem da guia quando ela existe (R10).
- Acordes pelo áudio (issue #15). As seções novas trazem os acordes da seção de mesmo nome que
  já existia, quando há; as outras vêm sem acorde.
- Letra pelo áudio da voz principal.
- Analisar com a música tocando: o botão fica desligado tocando, porque o reconhecimento usa
  até 4 núcleos da CPU.
- iPad e Mac: a biblioteca compila lá, mas o empacotamento fica para o ADR-003.

## Requisitos

| ID | Requisito | Peso |
| --- | --- | --- |
| R1 | A stem guia é a de papel `guide` (nome com "guia", "guide", "cue"); sem ela o botão fica desligado e diz o motivo | Obrigatório |
| R2 | As falas são achadas pelo nível do sinal (janelas de 10 ms, limiar de 15 dB sobre o piso de ruído e no mínimo -50 dBFS; pausas de até 350 ms juntam palavras; menos de 120 ms é descartado) | Obrigatório |
| R3 | O nome da seção é o que a guia falou, na grafia do idioma falado ("Verso 2", "Verse 2", "Turnaround", "Pré-refrão", "Refrão final"): o termo de seção e as palavras de seção logo depois (até 3), com o número dito em algarismos; o que vem antes ("agora o...") e a contagem depois ficam de fora. Contagem sozinha ("1, 2, 3, 4") é ignorada e "de novo"/"again" repete a anterior. Alterado em 13/12/2026 a pedido do Fabiano: antes traduzia para o português | Obrigatório |
| R4 | A seção começa na primeira barra de compasso depois da fala (a guia fala no compasso de antes), pelo BPM, compasso e início da cifra; fala na contagem é o compasso 1 | Obrigatório |
| R5 | Fala fora da lista de termos usa as palavras ouvidas se forem até 3 (ex.: "Coral"); mais que isso, ou sem reconhecimento, vira "Seção N". Se a primeira fala vem depois do compasso 1, entra uma "Intro" antes | Obrigatório |
| R6 | A proposta só muda o rascunho depois de "Aplicar", com cada linha revisável (incluir, nome, compasso ±1); BPM, compasso, início e tom não mudam; seções iguais seguidas viram uma com repetição | Obrigatório |
| R7 | O reconhecimento roda no notebook, sem internet, com o Whisper (whisper.cpp) e o modelo `ggml-base-q5_1.bin`, baixado uma vez para `%LOCALAPPDATA%\playvs\modelos` quando a pessoa pede | Obrigatório |
| R8 | Sem a biblioteca de fala ou sem o modelo, a análise ainda acha as falas e propõe as seções sem nome, dizendo o motivo | Obrigatório |
| R9 | Ler a guia e reconhecer as falas não trava a tela (isolates de trabalho) e mostram o progresso | Obrigatório |
| R10 | A pré-contagem da guia ("1, 2, 3, 4") é achada pelo ritmo, sem o reconhecimento: a primeira sequência de 3 ou mais palavras curtas, uma por tempo do BPM da cifra (até 15% de diferença), nos primeiros 90 s. O 1º compasso fica um tempo depois da última palavra; o diálogo mostra e, marcado (o padrão quando muda mais de 20 ms), o `inicio` da cifra passa a ser esse. Falas antes do 1º compasso que não dizem uma seção saem da proposta. Pedido do Fabiano em 13/12/2026 | Obrigatório |

## Design

- **Leitura (`lib/model/guide_audio.dart`):** WAV de 48 kHz (o que o app toca; 44,1 kHz já foi
  convertido na importação) em PCM 16/24/32 ou float 32, mono ou mais canais, vira mono e desce
  para 16 kHz (passa-baixa de 63 coeficientes, Blackman, corte em 7,2 kHz). Roda num isolate.
- **Falas, nomes e compassos (`lib/model/guide_sections.dart`):** funções puras, testadas com
  sinal sintético. O compasso de começo é o maior entre `ceil(início_da_fala/compasso + 0,10)` e
  `ceil(fim_da_fala/compasso − 0,15)`, em compassos desde o `inicio` da cifra: a fala que começa
  colada numa barra conta como dita naquele compasso, e uma fala longa que entra no compasso
  seguinte por até 15% ainda aponta para a barra certa.
- **Aplicar:** cada seção marcada vai até o começo da próxima; a última, até o fim da música
  (compassos inteiros; sobra de menos de 1/4 não conta). Seção com o mesmo nome e tamanho de uma
  da cifra atual traz acordes e letra; com outro tamanho, os acordes que couberem; `%` no
  primeiro compasso vira o acorde copiado. Linhas de 4 compassos.
- **Reconhecimento (`app/speech`, ADR-006):** biblioteca `playvs_speech` (DLL própria, separada
  da ponte do motor e sem tocar no áudio do show) com o whisper.cpp v1.9.6 dentro, API em C
  `pvs_*` (`app/speech/include/playvs/speech.h`). Cada fala vai com 0,3 s de folga (até 8 s) e um
  contexto inicial com os nomes esperados; decodificação gulosa, temperatura 0, idioma
  automático, até 4 linhas. O Dart chama num isolate (`lib/engine/speech.dart`).
- **Modelo (`lib/model/speech_model.dart`):** baixado do repositório oficial do whisper.cpp no
  Hugging Face, só por HTTPS e só para hosts `huggingface.co`/`hf.co` (redirecionamentos
  conferidos), via `.part`, com faixa de tamanho e a marca `ggml` conferidas antes de trocar.
- **Tela:** botão "Seções pela guia" no lugar do "Detectar por IA (depois)", desligado sem guia,
  sem cifra (precisa do BPM) ou tocando. O diálogo mostra o progresso, o aviso de nomes e, no fim,
  uma linha por seção: incluir, compasso (−/+), hora, o que foi ouvido e o nome (com menu de
  nomes comuns).

## Erros e casos-limite

| Situação | O que acontece |
| --- | --- |
| Música sem stem guia | Botão desligado: "Esta música não tem stem guia" |
| Música sem cifra | Botão desligado: "Comece a cifra (com o BPM) antes" |
| Guia sem nenhuma fala | Diálogo diz "Não achei nenhuma fala na guia" |
| WAV corrompido ou em outra taxa | Diálogo diz o motivo; nada muda |
| Build sem `playvs_speech.dll` | Seções sem nome, aviso "reconhecimento de fala não está neste build" |
| Sem modelo | Seções sem nome e botão "Baixar modelo" (uns 57 MB) |
| Download cai ou o arquivo não é modelo | `.part` apagado, aviso e botão de novo |
| Fala não reconhecida | "Seção N", com o texto ouvido na linha para a pessoa nomear |
| Música tocando | Botão desligado ("Pare a música para analisar") |

## Critérios de aceite

- A1 (R2): falas sintéticas são achadas com começo e fim em até 20 ms; palavras com pausa curta
  são uma fala; trecho de 50 ms e silêncio digital não contam.
- A2 (R3, R5): "Verse one" → "Verse 1", "Verso dois" → "Verso 2", "Chorus" → "Chorus",
  "Turn around" → "Turnaround", "Pre-chorus" → "Pre-Chorus", "Agora o refrão" → "Refrão",
  "Refrão final" → "Refrão final", "Chorus. One, two, three, four" → "Chorus"; "1, 2, 3, 4" é
  contagem, "Again" repete, "Coral" vira "Coral" e uma frase longa fica sem nome.
- A3 (R4): a 120 BPM em 4/4 com início em 1 s, fala no tempo 1 ou 3 do compasso 4 (ou 40 ms
  antes) começa a seção no compasso 5; fala na contagem é o compasso 1.
- A4 (R5): falas com Intro, contagem, Verse 1, Chorus, Again e Turn around viram Intro,
  Verse 1, Chorus, Chorus, Turnaround nos compassos certos; frase longa vira Seção N; sem
  reconhecimento, Intro + Seção N.
- A5 (R6): aplicar dá os tamanhos certos, junta Refrão + Refrão em ×2, traz acordes e letra da
  seção de mesmo nome e tamanho e relê igual pelo leitor da cifra.
- A6 (R2): WAV de 48 kHz, 24 bits, estéreo vira 16 kHz mono com a fala no lugar; o passa-baixa
  deixa 1 kHz e corta 12 kHz; 44,1 kHz é recusado com o motivo.
- A7 (R6, R9): na Montagem, o botão abre o diálogo, mostra o texto ouvido e o compasso, aceita
  um nome editado, e "Aplicar" muda só o rascunho até salvar.
- A8 (R7, R8): sem modelo, as seções vêm sem nome e "Baixar modelo" leva ao reconhecimento; sem
  a biblioteca, o aviso aparece e não há download.
- A10 (R10): "1, 2, 3, 4" a 120 BPM em 0,5–2,0 s dá 1º compasso em 2,5 s (±20 ms); contagem de
  dois compassos ("1 . 2 . 1 2 3 4") vale a parte em cada tempo; falas fora do ritmo não são
  contagem; falas antes do 1º compasso saem da proposta, menos as que dizem uma seção.
- A11 (R10): na Montagem, com a contagem na guia e a cifra com início 0, o diálogo mostra a
  pré-contagem marcada e, ao aplicar e salvar, a cifra fica com início 2,5 s.
- A9 (R7): no notebook do Fabiano, com o pacote do CI, uma guia real dá os nomes certos em pelo
  menos 9 de 10 falas de seção e a análise de uma música de 5 min termina em menos de 1 min.

## Plano de teste

- A1 a A6: `app/playvs/test/guide_sections_test.dart`; A7 e A8:
  `app/playvs/test/guide_dialog_test.dart` (leitura, download e reconhecimento falsos).
- Biblioteca: `playvs_speech_smoke` confere a API sem modelo; com `PLAYVS_SPEECH_MODEL` no
  ambiente também reconhece. `test/speech_ffi_test.dart` roda com `PLAYVS_SPEECH` apontando a
  biblioteca compilada.
- A9: à mão, no notebook, com guias reais.

## Riscos

- O Whisper pode inventar texto em trechos curtos ou com ruído; a revisão no diálogo é
  obrigatória e mostra o que foi ouvido.
- Guias que falam a seção no próprio compasso, ou dois compassos antes, ficam deslocadas; o −/+
  de cada linha corrige. Se for comum, vira um ajuste "a guia fala N compassos antes".
- O CI do GitHub está parado por cobrança: a compilação do whisper.cpp no MSVC só foi conferida
  no Linux (GCC). O pacote do Windows precisa passar no CI antes da próxima versão.
