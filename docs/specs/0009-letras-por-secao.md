# 0009 – Letras por seção na Montagem

Status: Aprovada em 13/12/2026 por cartão, depois da revisão em sessão limpa (pedido do Fabiano em 13/12/2026: "Quero criar também a geração de letras,
semelhante às cifras, a ideia é semelhante ao programa Holyrics. Um campo grande [...] Entre
colchetes [] determina qual seção. Cada quebra de linha determina uma linha de compasso daquela
seção". Ele escolheu num cartão, em 13/12/2026, "Redistribuir quando divide" para encaixar a
letra nos compassos)
Fase: exceção do ADR-004 (antes do Portão 1), sobre a tela Montagem da spec 0004
Relacionadas: spec 0004 (Montagem, arquivo de cifra, R24 aba Lyrics do Palco, R31 seções de mesmo
nome, R32 Estrutura acompanha a música), spec 0007 (cifra colada, que já traz letra)

## Objetivo

Na Montagem, a pessoa escreve ou cola a letra da música inteira num campo grande, no estilo do
Holyrics, e o app distribui a letra pelas seções e pelas linhas de compassos da cifra. A letra
aparece na aba Lyrics do Palco (spec 0004, R24) na hora certa.

Exemplo:

```text
[Verso 1]Nada novo achei, pra dizer então
Como expressar minha gratidão

[Refrão]
Primeira linha do refrão
Segunda linha do refrão
```

O Verso 1 fica com duas linhas de letra, uma em cada linha de compassos; o Refrão também.

## Onde roda e internet

- Tudo é Dart na tela Montagem, fora do áudio: nada toca o motor nem o callback. Pode ser usado
  com a música tocando (escrever a letra ouvindo é o uso principal); nada disso aparece no Palco
  até salvar.
- Nada usa a rede (spec 0004, R14).
- O arquivo de cifra não muda: a letra continua no `> texto` de cada linha de compassos
  (`formato: 1`). Nada muda no `.playvs`.
- Erros do palco (cabo solto, disco lento, aparelho sem energia) não se aplicam: só a Montagem.
  Arquivo de cifra corrompido continua tratado pela spec 0004 (erro por linha), e sem cifra a
  função fica desligada. Sem energia antes de salvar, o rascunho se perde, como hoje.

## Fora do escopo

- Saber em que tempo dentro da linha cada palavra é cantada: a letra fica presa ao 1º compasso
  da linha, como hoje (spec 0004).
- Buscar letras em sites (Letras.mus.br e outros): só colar ou digitar.
- Slides para telão e vídeo de letra (issue #13).
- Mudar acordes: a letra nunca troca um acorde.
- Letra sem cifra (música sem BPM): continua precisando da cifra começada.

## Formato do texto

- `[Nome]` abre uma seção. Texto depois do `]` na mesma linha é a 1ª linha de letra dela.
- Cada linha de texto depois disso é uma linha de letra, que fica numa linha de compassos.
- Linha em branco é ignorada (texto colado costuma vir espaçado).
- Uma linha só com `-` é uma linha de compassos sem letra (um respiro instrumental no meio).
- ` / ` dentro de uma linha é quebra de linha da letra na mesma linha de compassos (a cifra
  colada pela spec 0007 guarda assim duas linhas cantadas sobre os mesmos acordes).
- Só é seção a linha que começa com `[` e tem `]`; para uma letra que começa com `[` ou que é só
  `-`, escreva `\[` ou `\-`.
- `[Nome]` sem nenhuma linha depois tira a letra da seção.
- Texto antes do primeiro `[Nome]` é ignorado e listado na prévia.
- `[Nome x2]` vale como `[Nome]` (as repetições são da Estrutura, não da letra).

## Requisitos

| ID | Requisito | Peso |
| --- | --- | --- |
| R1 | Montagem: ao lado de "Gerar cifras", o botão "Letras" troca a área de edição da seção por um painel com um campo de texto grande (a altura toda da área) e a prévia; "Compassos" volta. Desligado sem cifra, com o motivo; funciona com a música tocando | Obrigatório |
| R2 | O campo abre preenchido com a letra atual da música no formato acima, uma linha por linha de compassos, `-` para linha sem letra, quebras dentro da linha como ` / `. A letra antes da 1ª linha de compassos (`leadLyric`) vai na frente da 1ª linha, separada por ` / ` (as duas caem no 1º compasso). Seções de mesmo nome com letras iguais aparecem uma vez; se alguma for diferente, cada seção desse nome aparece, na ordem da Estrutura. Seções que repetem a primeira (sem compassos próprios) não aparecem | Obrigatório |
| R3 | Cada bloco escolhe as seções nesta ordem: (1) nome igual, sem diferença de maiúsculas, acentos, espaços e hífen ou travessão (a mesma chave da R31 da spec 0004, que passa a ignorar hífen também); (2) sem nome igual, `Nome N` (ex.: "Verso 2") casa com a N-ésima seção chamada `Nome` ("Verso"), contando cada seção da Estrutura uma vez (o `xN` não conta). Se um bloco `Nome N` e um bloco pela posição (R4) caem na mesma seção, vale o `Nome N` e a prévia avisa "ambíguo". Sem casamento, o bloco é "não existe" (R7) | Obrigatório |
| R4 | Um bloco só para um nome vale para todas as seções desse nome (escrever o Refrão uma vez põe a letra em todos). Vários blocos do mesmo nome vão, na ordem, para as seções desse nome com compassos próprios, na ordem da Estrutura (blocos iguais contam a posição; as que repetem a primeira não contam, porque não aparecem no texto da R2); seções a mais ficam como estão, e blocos a mais aparecem como "sem seção". Se sobra um bloco e existe uma seção desse nome que repete a primeira, aviso "O 2º Refrão repete o 1º: use 'Editar separada da primeira' ou outro nome" e o bloco fica de fora | Obrigatório |
| R5 | Encaixe, por seção, com L linhas de letra e uma seção de C compassos em K linhas: (a) L = K: a linha i de letra vai para a linha i de compassos; (b) L ≠ K e C divisível por L: os compassos são reagrupados em L linhas de C/L compassos, na mesma ordem, e cada uma recebe a sua linha de letra (o agrupamento antigo, mesmo irregular como 3+5, se perde; os acordes não mudam); (c) L < K sem divisão: as L primeiras linhas recebem a letra e as outras ficam sem letra; (d) L > K sem divisão: as linhas que faltam são criadas repetindo os acordes da última linha. Em seções de mesmo nome com tamanhos diferentes, cada uma tem o seu caso | Obrigatório |
| R6 | No caso (d), a seção ganha compassos em cada vez que toca (repetições `xN` e seções que a repetem) e o que vem depois anda no tempo: a prévia avisa com o total, por exemplo "Refrão ganha 4 compassos em cada uma das 3 vezes que toca: o que vem depois começa até 12 compassos mais tarde", e avisa se a cifra passa do fim do áudio | Obrigatório |
| R7 | `[Nome]` que não existe na Estrutura aparece na prévia como "não existe"; uma caixa "Criar no fim" (desligada por padrão) cria a seção depois da última, com uma linha de 4 compassos vazios (`-`) por linha de letra | Obrigatório |
| R8 | A prévia mostra, para cada seção da Estrutura que muda, o que vai acontecer: "Verso 1: 4 linhas de letra em 8 compassos, 2 por linha", "Refrão: 2 linhas, igual às linhas de compassos", e lista os avisos (R3, R4, R6, R7, texto antes da 1ª seção). Ela atualiza enquanto a pessoa digita, em menos de 50 ms para 200 linhas de texto | Obrigatório |
| R9 | Nada muda até "Aplicar". Aplicar mexe só nas seções cuja letra no texto difere da atual: troca a letra delas (e, nos casos b e d, o agrupamento das linhas); nessas, o `leadLyric` some e o que estava nele fica na frente da 1ª linha (mesmo instante). Seções iguais ao que a R2 escreveu e seções fora do texto ficam como estão. O resultado vai para o rascunho (spec 0004, R26), que vai ao disco ao salvar | Obrigatório |
| R10 | Com o painel de letras aberto e a música tocando, a Estrutura continua acompanhando a música mesmo com o campo de letras em foco. A R32 da spec 0004 muda junto: a exceção vale só para os campos da área de compassos e da Estrutura, que trocariam sob o cursor | Obrigatório |
| R11 | Texto colado do navegador passa pela mesma limpeza da spec 0007 (R12): espaços especiais, caracteres invisíveis, quebras de linha de todos os sistemas | Obrigatório |

## Design

- **Leitura (`lib/model/lyrics_text.dart`):** função pura `parseLyrics(String) → LyricsText`
  (blocos com nome e linhas, linhas ignoradas) e `writeLyrics(ChordChart) → String` (R2).
  Reusa a limpeza de `chord_paste.dart`.
- **Encaixe:** função pura `planLyrics(ChordChart, LyricsText, {createMissing}) → LyricsPlan`
  (por seção: caso a/b/c/d, compassos ganhos, avisos) e `applyLyrics(ChordChart, LyricsPlan)`,
  que altera uma cópia do rascunho. A prévia mostra o plano; "Aplicar" aplica o mesmo plano.
- **Tela:** o painel ocupa o lugar da área de compassos da seção aberta, com a Estrutura
  visível à esquerda e o player em cima, para a pessoa ouvir e ver a seção atual enquanto
  escreve. Campo à esquerda, prévia à direita, "Aplicar" embaixo.
- **Seções que repetem a primeira (sem compassos próprios, `isReference`):** não aparecem no
  texto e recebem a letra da primeira, que elas repetem (o arquivo continua igual: a referência é
  pelo nome exato, como na spec 0004). O casamento de blocos com seções usa a chave da R3;
  a letra vai sempre para a definição da seção (`definitionOf`).

## Erros e casos-limite

| Situação | O que acontece |
| --- | --- |
| Sem cifra | Botão desligado: "Comece a cifra (com o BPM) antes" |
| Texto vazio | "Aplicar" desligado |
| `[]` ou `[x2]` sem nome | Ignorado com a letra dele, com aviso |
| A cifra muda por fora com o painel aberto (colar, guia, IA, mover seções) | Campo sem edição é reescrito; editado, a prévia avisa e oferece "Recarregar a letra da cifra" |
| Texto sem nenhum `[Nome]` | Prévia: "Use [Nome da seção] antes da letra"; "Aplicar" desligado |
| `[Nome]` que não existe | Listado; criado no fim só com "Criar no fim" (R7) |
| Seção sem compassos próprios com letra diferente | Aviso da R4, bloco fora |
| Mais blocos do mesmo nome que seções | Os que sobram são listados como "sem seção" |
| Música tocando | Funciona; aplicar não para nem muda a posição |

## Critérios de aceite

- A1 (Formato, R11): `[Verso 1]Nada novo achei` seguido de `Como expressar` dá um bloco "Verso
  1" com 2 linhas; linhas em branco somem; `-` dá linha sem letra; `a / b` dá a letra "a\nb";
  `\[coro]` e `\-` são letra; texto antes do 1º `[ ]` vai para "ignoradas"; `\r\n`, U+2028 e
  espaço não separável funcionam; `[Refrão x2]` é "Refrão".
- A2 (R3): "verso 1", "VERSO 1" e "Verso  1" casam com "Verso 1"; "Refrao" casa com "Refrão";
  "Pre refrao" casa com "Pré-Refrão"; com a Estrutura "Verso, Refrão x2, Verso", "Verso 2" casa
  com o 2º Verso; `[Verso 2]` junto com dois blocos `[Verso]` dá o aviso "ambíguo" e vale o
  `[Verso 2]`.
- A3 (R5): numa seção de 8 compassos em 2 linhas: 2 linhas de letra → caso a; 4 → caso b (4
  linhas de 2 compassos, acordes na mesma ordem); 1 → caso b (1 linha de 8); 3 → caso d (3ª linha
  criada com os acordes da 2ª, seção com 12 compassos). Numa de 5 compassos em 3 linhas, 2 linhas
  de letra → caso c (a 3ª linha fica sem letra). Numa de 6 compassos em 3 linhas, 4 linhas de
  letra → caso d.
- A4 (R4): com três Refrões separados (R31), um bloco `[Refrão]` põe a letra nos três; dois
  blocos diferentes põem o 1º no 1º Refrão e o 2º no 2º, e o 3º fica como estava; com Refrões de
  letras A, A, B, o texto da R2 tem três blocos e aplicar sem mudar nada não mexe em nenhum; com o
  2º Refrão repetindo o 1º, um 2º bloco diferente dá o aviso e fica de fora; um Refrão de 8
  compassos e outro de 6, com 4 linhas de letra, dão caso b e caso d.
- A5 (R6, R7, R8): o caso d numa seção `x2` com uma seção que a repete avisa o total (3 vezes);
  passar do fim do áudio avisa; `[Ponte]` sem seção aparece como "não existe" e só é criada com
  "Criar no fim", com 4 compassos vazios por linha de letra; a prévia muda ao digitar e leva
  menos de 50 ms com 200 linhas.
- A6 (R2): escrever a letra de uma cifra e ler de novo, sem mudar nada, dá o mesmo rascunho
  (acordes, linhas, letra e `leadLyric` iguais), inclusive com uma linha sem letra no meio, uma
  letra de duas linhas (cifra colada pela spec 0007) e um `leadLyric`.
- A7 (R9): mudar a letra só do Verso muda só o Verso: o `leadLyric` dele vai para a frente da 1ª
  linha e o das outras seções fica; nenhum acorde nem BPM, compasso e início mudam; o resultado
  relê igual pelo leitor da spec 0004; até salvar, o arquivo no disco não muda.
- A8 (R1, R10): teste de widget: "Letras" abre o painel; tocando, com o campo de letras em foco,
  ao passar para o Refrão a Estrutura seleciona o Refrão; "Compassos" volta à área de compassos;
  sem cifra o botão fica desligado.
- A9 (Palco): depois de aplicar e salvar, a aba Lyrics do Palco mostra a linha certa em cada
  compasso (teste com a linha do tempo da cifra, spec 0004 R24).
- A10: à mão, no notebook: colar a letra de 3 músicas reais, conferir no Palco tocando.

## Plano de teste

- A1 a A7: `app/playvs/test/lyrics_text_test.dart`, com letras escritas para o teste.
- A8: `app/playvs/test/arrange_lyrics_test.dart` (widget).
- A9: `stage_panel_test.dart`.
- A10: à mão; as letras reais não entram no repositório.

## Riscos

- O caso (d) muda o tempo das seções seguintes; se a pessoa já marcou as seções pelo áudio, elas
  saem do lugar. Por isso o aviso na prévia (R6).
- Letra tem direitos: fica só no `.cifra.txt` da pessoa e nunca entra no repositório.
