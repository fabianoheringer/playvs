# 0007 – Cifra de sites, colada ou pelo link (Cifra Club e outros)

Status: Rascunho (pedido do Fabiano em 13/12/2026: "buscar cifra nos sites (tipo cifraclub), ou
então mandar o link da cifra e ele já carregar"). Ele escolheu, num cartão, colar o texto e também
o link; a busca dentro do app ficou de fora.
Fase: exceção do ADR-004 (antes do Portão 1), sobre a tela Montagem da spec 0004
Relacionadas: spec 0004 (Montagem, arquivo de cifra), spec 0006 (seções pela guia)

## Objetivo

Na Montagem, a pessoa copia a cifra de um site (Cifra Club, Letras, E-Chords, um bloco de notas)
e cola no app, ou cola o link da página da cifra. O app reconhece seções, acordes e letra, monta o rascunho no formato do playvs
(compassos) e mostra uma prévia para revisar antes de aplicar.

## Por que colar e link, e não busca

- Os sites de cifra não têm API pública. Baixar pelo link exige ler o HTML, que quebra quando o
  layout muda e fica numa zona cinzenta dos termos de uso (o E-Chords limita as cifras a estudo;
  projetos que raspam o Cifra Club avisam que o conteúdo é do site). Por isso o link é só um
  atalho: uma página que a pessoa escolheu, baixada uma vez no notebook dela, como o navegador
  faria, e colar o texto continua sendo o caminho que sempre funciona.
- Busca dentro do app faria muitas requisições automáticas ao site; fica fora.
- O trabalho difícil é o mesmo nos dois caminhos: a cifra do site é acorde em cima da letra, sem
  compassos. O link só troca a origem do texto.

## Fora do escopo

- Buscar músicas nos sites (ver acima).
- Páginas que precisam de login, cifras "Pro" pagas e versões simplificadas: o app lê só a
  página do link como ela vem.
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
| R11 | Colar um link `https://` de host conhecido (cifraclub.com.br, cifraclub.com, letras.mus.br, e-chords.com) baixa aquela página uma vez, extrai o texto da cifra e segue o mesmo caminho da cifra colada, com a prévia | Obrigatório |
| R12 | O download tem tempo máximo de 15 s e até 2 MB, só HTTPS, redirecionamentos só para os mesmos hosts, sem cookies nem login; falha (sem internet, página mudou, bloqueio) diz o motivo e sugere copiar e colar o texto | Obrigatório |
| R13 | Também aceita ChordPro (`[C]letra`, `{title}`, `{key}`, `{start_of_chorus}`) | Desejável |

## Design

- **Leitura (`lib/model/chord_paste.dart`):** função pura `parsePastedChart(String) →
  PastedChart` (seções, linhas com acordes e letra, tom, capo, linhas ignoradas). Acorde pelo
  mesmo leitor de `chord_chart.dart`, ampliado para as grafias dos sites (`7M`, `4`, `9`, `(9)`,
  `°`, `º`, `m7(b5)`); o que o leitor do playvs não aceitar é reescrito na grafia dele.
- **Link (`lib/model/chord_link.dart`):** `isChordLink(texto)` reconhece o link colado no mesmo
  campo. `fetchChordPage(url)` faz um GET com `HttpClient` do Dart (User-Agent "playvs"), com os
  limites de R12, num isolate. `extractChordText(html, host)` é pura: no Cifra Club e no Letras
  pega o `<pre>` da cifra, tira as tags de acorde (`<b>`) e as tablaturas, decodifica entidades
  HTML e devolve o texto; título e artista do `<h1>`/`<h2>` vão para a prévia. Cada host tem um
  extrator pequeno; host novo é um extrator novo.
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
| Link de host desconhecido | "Este site ainda não é lido pelo link; copie e cole o texto da cifra" |
| Sem internet ou tempo esgotado | "Não consegui abrir o link (motivo); copie e cole o texto da cifra" |
| Página sem cifra reconhecível (layout mudou) | "Não achei a cifra nesta página; copie e cole o texto" |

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
- A8 (R11, R12): páginas HTML de teste no formato do Cifra Club e do Letras (escritas para o teste)
  dão o mesmo texto que a cifra colada; host desconhecido, `http://`, redirecionamento para outro
  host, página de 3 MB e tempo esgotado (servidor local) são recusados com o motivo.
- A9: à mão, no notebook, 5 cifras reais copiadas do Cifra Club pelo Fabiano viram rascunhos que
  precisam só de ajuste de compassos (sem acorde ou letra perdidos), pelo texto e pelo link.

## Plano de teste

- A1 a A6: `app/playvs/test/chord_paste_test.dart`, com textos de teste escritos para o teste.
- A8: `app/playvs/test/chord_link_test.dart`, com HTML de teste e um `HttpServer` local.
- A7: `app/playvs/test/arrange_test.dart` (widget).
- A9: à mão; as cifras reais não entram no repositório.

## Riscos

- O link quebra quando o site muda o HTML ou bloqueia o acesso; a mensagem sempre aponta para
  copiar e colar, que não depende disso. Os termos de uso do Cifra Club não puderam ser lidos de
  forma automática; o app baixa só a página que a pessoa colou, para uso dela.

- Os sites mudam a grafia; acorde não reconhecido aparece na prévia em vez de sumir.
- "1 acorde = 1 compasso" erra em músicas com acordes de 2 tempos; a escolha por seção e a edição
  na Montagem corrigem. Se a timeline com grade (pedido 2 do Fabiano) chegar, a correção fica
  visual.
- Copiar do site às vezes perde o alinhamento do acorde sobre a sílaba; o playvs só prende a letra
  à linha, então isso não muda o resultado.
