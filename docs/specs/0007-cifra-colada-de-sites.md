# 0007 – Cifra colada de sites (Cifra Club e outros)

Status: Rascunho (pedido do Fabiano em 13/12/2026: "buscar cifra nos sites (tipo cifraclub), ou
então mandar o link da cifra e ele já carregar"). O rumo (colar o texto, link ou busca) aguarda a
escolha dele; este rascunho segue o recomendado, colar o texto.
Fase: exceção do ADR-004 (antes do Portão 1), sobre a tela Montagem da spec 0004
Relacionadas: spec 0004 (Montagem, arquivo de cifra), spec 0006 (seções pela guia)

## Objetivo

Na Montagem, a pessoa copia a cifra de um site (Cifra Club, Letras, E-Chords, um bloco de notas)
e cola no app. O app reconhece seções, acordes e letra, monta o rascunho no formato do playvs
(compassos) e mostra uma prévia para revisar antes de aplicar.

## Por que colar e não buscar ou baixar pelo link

- Os sites de cifra não têm API pública. Buscar ou baixar exige raspar o HTML, que quebra quando
  o layout muda e fica numa zona cinzenta dos termos de uso (o E-Chords limita as cifras a
  estudo; projetos que raspam o Cifra Club avisam que o conteúdo é do site).
- Copiar e colar é o uso pessoal que o site já permite no navegador, e não precisa de internet
  no app.
- O trabalho difícil é o mesmo nos três caminhos: a cifra do site é acorde em cima da letra, sem
  compassos. Se um dia vier o link, ele só troca a origem do texto.

## Fora do escopo

- Buscar músicas nos sites ou baixar a página pelo link (ver acima; se o Fabiano escolher, vira
  uma seção nova desta spec antes do código).
- Tablaturas (linhas `E|---`): são ignoradas.
- Saber a duração real de cada acorde: o site não diz; a pessoa ajusta na Montagem.
- Posicionar as seções no tempo: continua sendo o `inicio` da cifra, a marcação manual ou a
  spec 0006.

## Requisitos

| ID | Requisito | Peso |
| --- | --- | --- |
| R1 | Botão "Colar cifra de site" na Montagem abre um campo de texto; desligado com a música tocando | Obrigatório |
| R2 | Linha de acordes é a que só tem acordes reconhecidos (C, Dm7, F#m7(b5), G/B, A4, E7(9), Bb°...), além de `|`, `(2x)`, `-` e espaços; qualquer outra é letra ou cabeçalho | Obrigatório |
| R3 | Seção abre com `[Nome]` ou `Nome:` sozinho na linha; os nomes viram os do playvs (Intro, Verso, Pré-refrão, Refrão, Ponte, Solo, Final; "Primeira Parte" → "Parte 1"), e o texto original fica editável na prévia | Obrigatório |
| R4 | Cada acorde vira 1 compasso; a prévia deixa escolher, por seção, 1, 2 ou 4 acordes por compasso (2 dividem os tempos ao meio) | Obrigatório |
| R5 | A letra logo abaixo de uma linha de acordes vira o `> texto` da linha; acordes sem letra (Intro, Solo) viram linhas de 4 compassos | Obrigatório |
| R6 | `(2x)`/`2x` no fim de uma linha repete a linha; sozinho depois do nome da seção vira `[Nome x2]` | Obrigatório |
| R7 | `Tom: X` vira o `tom`; "Capotraste na Nª casa" (ou "Capo N") sobe os acordes N semitons para a cifra soar como a gravação, e a prévia avisa | Obrigatório |
| R8 | BPM, compasso e início vêm da cifra atual ou, sem ela, do que foi detectado (spec 0004, R19); sem BPM nenhum, a prévia pede o BPM antes de aplicar | Obrigatório |
| R9 | Nada muda até "Aplicar"; aplicar troca seções, acordes e letra do rascunho, que vai ao disco ao salvar, como qualquer edição | Obrigatório |
| R10 | Texto sem nenhuma linha de acordes é recusado com o motivo; linhas não entendidas aparecem na prévia como "ignoradas" | Obrigatório |
| R11 | Também aceita ChordPro (`[C]letra`, `{title}`, `{key}`, `{start_of_chorus}`) | Desejável |

## Design

- **Leitura (`lib/model/chord_paste.dart`):** função pura `parsePastedChart(String) →
  PastedChart` (seções, linhas com acordes e letra, tom, capo, linhas ignoradas). Acorde pelo
  mesmo leitor de `chord_chart.dart`, ampliado para as grafias dos sites (`7M`, `4`, `9`, `(9)`,
  `°`, `º`, `m7(b5)`); o que o leitor do playvs não aceitar é reescrito na grafia dele.
- **Para compassos:** `PastedChart.toChart(acordesPorCompasso, bpm, compasso, inicio)` →
  `ChordChart` da spec 0004, com o mesmo gravador (`formato: 1`). Seção repetida pelo nome sem
  acordes (o site escreve só "[Refrão]" na segunda vez) repete a primeira, como no formato.
- **Junto com a spec 0006:** "Seções pela guia" traz os acordes da seção de mesmo nome e tamanho.
  Colar a cifra e depois rodar a guia já põe os acordes nos compassos certos.
- **Tela:** diálogo com o campo de texto à esquerda e a prévia à direita (seções, compassos com
  acordes, letra, avisos de capo e linhas ignoradas), escolha de acordes por compasso por seção e
  nome editável. "Aplicar" fecha e marca o rascunho como alterado.

## Erros e casos-limite

| Situação | O que acontece |
| --- | --- |
| Texto colado sem acordes | "Não achei acordes neste texto" e nada muda |
| Acorde que o leitor não conhece | Linha vira letra e aparece em "ignoradas" |
| Tablatura no meio | Linhas com `|-` ignoradas, listadas |
| Seção sem nome no começo | Vira "Intro" se só tem acordes, "Parte 1" se tem letra |
| Capotraste | Acordes sobem N semitons; aviso "Capo 2: acordes escritos em G soam em A" |
| Sem BPM | "Aplicar" desligado até a pessoa digitar o BPM |
| Música tocando | Botão desligado ("Pare a música para colar a cifra") |

## Critérios de aceite

- A1 (R2): `G  D/F#  Em7  C7M(9)`, `| A4 | A |` e `Bb°  F#m7(b5)` são linhas de acordes;
  "Eu vou te amar" e "Capotraste na 2ª casa" não são.
- A2 (R3, R5, R6): uma cifra de teste no estilo do Cifra Club (escrita para o teste, sem música
  com direitos) com `[Intro]`, `[Primeira Parte]`, `[Refrão]`, linha `(2x)` e `[Refrão]` repetido
  sem acordes vira Intro, Parte 1, Refrão e Refrão repetido, com letra nas linhas certas.
- A3 (R4): Intro com `G D Em C` dá 4 compassos com 1 acorde; com 2 por compasso, 2 compassos
  `G D | Em C`.
- A4 (R7): `Tom: G` e capo 2 dão `tom: A` e os acordes 2 semitons acima, com o aviso.
- A5 (R8, R9): com cifra aberta a 72 BPM, aplicar mantém BPM, compasso e início, troca as seções
  e o resultado relê igual pelo leitor da spec 0004; sem BPM, "Aplicar" fica desligado.
- A6 (R10): texto sem acordes é recusado; acorde desconhecido aparece em "ignoradas".
- A7 (R1, R9): na Montagem, colar, revisar e aplicar muda só o rascunho até salvar; tocando, o
  botão fica desligado.
- A8: à mão, no notebook, 5 cifras reais copiadas do Cifra Club pelo Fabiano viram rascunhos que
  precisam só de ajuste de compassos (sem acorde ou letra perdidos).

## Plano de teste

- A1 a A6: `app/playvs/test/chord_paste_test.dart`, com textos de teste escritos para o teste.
- A7: `app/playvs/test/arrange_test.dart` (widget).
- A8: à mão; as cifras reais não entram no repositório.

## Riscos

- Os sites mudam a grafia; acorde não reconhecido aparece na prévia em vez de sumir.
- "1 acorde = 1 compasso" erra em músicas com acordes de 2 tempos; a escolha por seção e a edição
  na Montagem corrigem. Se a timeline com grade (pedido 2 do Fabiano) chegar, a correção fica
  visual.
- Copiar do site às vezes perde o alinhamento do acorde sobre a sílaba; o playvs só prende a letra
  à linha, então isso não muda o resultado.
