# 0007 – Cifra de sites, colada ou pelo link (Cifra Club e outros)

Status: Aprovada em 13/12/2026 (pedido do Fabiano em 13/12/2026: "buscar cifra nos sites (tipo cifraclub), ou
então mandar o link da cifra e ele já carregar"). Ele escolheu, num cartão, colar o texto e também
o link; a busca dentro do app ficou de fora. Ele leu o aviso legal do Cifra Club ("não menciona
nada sobre isso, pode utilizar") e aprovou)
Fase: exceção do ADR-004 (antes do Portão 1), sobre a tela Montagem da spec 0004
Relacionadas: spec 0004 (Montagem, arquivo de cifra), spec 0006 (seções pela guia), ADR-007
(o app ler páginas de sites de cifra)

## Objetivo

Na Montagem, a pessoa copia a cifra de um site (Cifra Club, outro site, um bloco de notas)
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

## Onde roda e internet

- Tudo é Dart na tela Montagem, fora do áudio: nada toca o motor nem o callback.
- A exceção ao "tudo funciona sem internet" (spec 0004, R14) é só o link, que é opcional, só na
  Montagem e nunca com a música tocando nem no Palco. Depois de aplicada e salva, a cifra está no
  disco como qualquer outra; colar o texto funciona sem rede.
- O formato da cifra continua `formato: 1`; nada muda no `.playvs`.
- Erros do palco (cabo solto, disco lento, aparelho sem energia) não se aplicam: só a Montagem,
  sem música tocando. Sem energia antes de salvar, o rascunho se perde, como hoje.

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
| R2 | Linha de acordes é a que só tem acordes de uma gramática fechada (raiz A–G com # ou b; qualidade m, M, 7M, maj7, dim, °, º, aug, +, sus; números 2 a 13; extensões entre parênteses como (9), (b5), (9/13); baixo /X), além de `|`, `(2x)`, `-` de separação, espaços, tabulação e espaço não separável; qualquer outra é letra ou cabeçalho. Uma linha só com "A", "E" ou "Em" conta como acorde | Obrigatório |
| R3 | Seção abre com `[Nome]` ou `Nome:` sozinho na linha; os nomes viram os do playvs pela tabela de nomes abaixo, e o nome fica editável na prévia | Obrigatório |
| R4 | Cada acorde vira 1 compasso; a prévia deixa escolher, por seção, 1, 2 ou 4 acordes por compasso (dividem os tempos igualmente); em 3/4 e 6/8 as escolhas são 1 ou 2 (em 3/4, 2 acordes ficam 2+1 tempos) | Obrigatório |
| R5 | A letra logo abaixo de uma linha de acordes vira o `> texto` da linha; acordes sem letra (Intro, Solo) viram linhas de 4 compassos | Obrigatório |
| R6 | `(2x)`/`2x` no fim de uma linha repete a linha de acordes e a letra dela; sozinho numa linha, ou depois do nome da seção, vira `[Nome x2]`. Seção que repete uma anterior pelo nome, sem acordes, repete os acordes da primeira e fica com a letra dela, se tiver | Obrigatório |
| R7 | Com "Capotraste na Nª casa" (ou "Capo N"), os acordes sobem N semitons para soar como a gravação. O `tom` é o `Tom: X` do texto quando há a frase "forma dos acordes no tom de Y" (o site já mostra o tom que soa); sem ela, é X + N. A prévia mostra o tom final e uma chave "Os acordes já estão no tom que soa" que desfaz a subida | Obrigatório |
| R8 | BPM, compasso e início vêm da cifra atual ou, sem ela, do que foi detectado (spec 0004, R19); sem BPM nenhum, a prévia pede o BPM antes de aplicar | Obrigatório |
| R9 | Nada muda até "Aplicar"; se a música já tem seções, "Aplicar" pede confirmação ("Trocar as N seções atuais?"). Aplicar troca seções, acordes e letra do rascunho, que vai ao disco ao salvar, como qualquer edição; fechar sem salvar desfaz | Obrigatório |
| R10 | Texto sem nenhuma linha de acordes é recusado com o motivo; linhas não entendidas aparecem na prévia como "ignoradas" | Obrigatório |
| R11 | Colar um link `https://` de host conhecido (cifraclub.com.br e cifraclub.com, com ou sem `www.` e `m.`; o Letras não tem cifra, só letra) baixa aquela página uma vez, extrai o texto da cifra e segue o mesmo caminho da cifra colada, com a prévia | Obrigatório |
| R12 | O download tem tempo máximo de 15 s no total (redirecionamentos incluídos) e para em 2 MB contados nos bytes recebidos, só HTTPS, redirecionamentos só para os mesmos hosts, sem cookies nem login; falha (sem internet, página mudou, bloqueio) diz o motivo e sugere copiar e colar o texto | Obrigatório |
| R13 | Também aceita ChordPro (`[C]letra`, `{title}`, `{key}`, `{start_of_chorus}`) | Desejável |

### Tabela de nomes

| No site | No playvs |
| --- | --- |
| Intro, Introdução | Intro |
| Primeira Parte, Parte 1 | Verso 1 (Segunda Parte → Verso 2, e assim por diante) |
| Verso, Estrofe, Verse (com número, se tiver) | Verso (Verso 2...) |
| Pré-Refrão, Pré-refrão, Pre-Chorus | Pré-refrão |
| Refrão, Coro, Chorus | Refrão |
| Ponte, Bridge | Ponte |
| Solo | Solo |
| Instrumental | Instrumental |
| Interlúdio, Interlude | Interlúdio |
| Final, Outro, Ending, Coda | Final |
| Tab - Nome | O nome sem o "Tab - " |
| Outro nome | O próprio nome, como está |

A guia (spec 0006) mantém o nome como foi falado; a cifra colada usa esta tabela, porque os sites
escrevem os nomes de jeitos diferentes ("Primeira Parte", "Coro").

## Design

- **Leitura (`lib/model/chord_paste.dart`):** função pura `parsePastedChart(String) →
  PastedChart` (seções, linhas com acordes e letra, tom, capo, linhas ignoradas). A detecção usa a
  gramática fechada do R2, não o leitor de `chord_chart.dart` (que aceita qualquer palavra que
  começa com A–G, como "Aleluia"). Tabulação vira espaço e espaço não separável vira espaço. O
  acorde vai para o arquivo com o nome como está, exceto o que o leitor da spec 0004 recusa:
  barra dentro de parênteses vira vírgula (`A7(9/13)` → `A7(9,13)`), e `-` de separação some
  (no arquivo `-` é "sem acorde").
- **Link (`lib/model/chord_link.dart`):** `isChordLink(texto)` reconhece o link colado no mesmo
  campo. `fetchChordPage(url)` faz um GET com `HttpClient` do Dart (User-Agent "playvs"), com os
  limites de R12, seguindo os redirecionamentos à mão para conferir cada host; é assíncrono e não
  trava a tela. `extractChordText(html)` é pura: pega o `<pre>` da cifra do Cifra Club, tira as
  tablaturas e as tags de acorde (`<b>`), decodifica entidades HTML e devolve o texto, com o tom
  e o capotraste da página na frente; título e artista do `<h1>`/`<h2>` vão para a prévia. Host
  novo é um extrator novo.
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
| Seção sem nome no começo | Vira "Intro" se só tem acordes, "Início" se tem letra |
| Texto antes da primeira seção ou linha de acordes (título, artista, afinação) | Ignorado e listado, menos tom e capotraste |
| Capotraste | Acordes sobem N semitons; aviso "Capo 2: acordes escritos em G soam em A" |
| Sem BPM | "Aplicar" desligado até a pessoa digitar o BPM |
| Música tocando | Botão desligado ("Pare a música para colar a cifra") |
| Link de host desconhecido | "Este site ainda não é lido pelo link; copie e cole o texto da cifra" |
| Sem internet ou tempo esgotado | "Não consegui abrir o link (motivo); copie e cole o texto da cifra" |
| Página sem cifra reconhecível (layout mudou) | "Não achei a cifra nesta página; copie e cole o texto" |

## Critérios de aceite

- A1 (R2): `G  D/F#  Em7  C7M(9)`, `| A4 | A |`, `Bb°  F#m7(b5)`, `A7(9/13)` e uma linha com
  tabulação e espaço não separável são linhas de acordes; "Eu vou te amar", "Aleluia", "E agora",
  "Em teu nome" e "Capotraste na 2ª casa" não são; uma linha só com "A" é.
- A2 (R3, R5, R6): uma cifra de teste no estilo do Cifra Club (escrita para o teste, sem música
  com direitos) com `[Intro]`, `[Primeira Parte]`, `Pré-Refrão:`, `[Refrão]`, `[Interlúdio]`,
  linha `(2x)` e `[Refrão]` repetido sem acordes vira Intro, Verso 1, Pré-refrão, Refrão,
  Interlúdio e Refrão repetido com acordes e letra, e a linha `(2x)` aparece duas vezes com a
  letra. Cada linha da tabela de nomes tem um caso.
- A3 (R4): Intro com `G D Em C` dá 4 compassos com 1 acorde; com 2 por compasso, 2 compassos
  `G D | Em C`; em 3/4, 2 por compasso dá `G:2 D:1`; 4 por compasso não é oferecido em 3/4.
- A4 (R7): `Tom: G` e capo 2 dão `tom: A` e os acordes 2 semitons acima; `Tom: A`, capo 2 e
  "forma dos acordes no tom de G" dão `tom: A` e os acordes 2 semitons acima; com a chave
  "já estão no tom que soa", os acordes não sobem.
- A5 (R8, R9): com cifra aberta a 72 BPM, aplicar mantém BPM, compasso e início, troca as seções
  e o resultado relê igual pelo leitor da spec 0004; sem BPM, "Aplicar" fica desligado; com
  seções existentes, pede confirmação.
- A6 (R10): texto sem acordes é recusado; acorde desconhecido aparece em "ignoradas".
- A7 (R1, R9): na Montagem, colar, revisar e aplicar muda só o rascunho até salvar; tocando, o
  botão fica desligado.
- A8 (R11, R12): uma página HTML de teste no formato do Cifra Club (escrita para o teste)
  dão o mesmo texto que a cifra colada; `m.cifraclub.com.br` é aceito; host desconhecido,
  `http://`, redirecionamento para outro host, página de 3 MB sem Content-Length e tempo esgotado
  entre redirecionamentos (servidor local) são recusados com o motivo.
- A10 (Onde roda e internet): colar o texto funciona com o `HttpClient` falso recusando qualquer
  conexão; com a música tocando, o campo e o link ficam desligados.
- A11 (R13): `[G]Eu vou [D]te amar` com `{key: G}` e `{start_of_chorus}` vira uma linha `G D` com a
  letra, `tom: G` e uma seção Refrão.
- A9: à mão, no notebook, 5 cifras reais do Cifra Club, pelo texto e pelo link, perdem 0 acordes
  e 0 linhas de letra, com os nomes de seção da tabela.

## Plano de teste

- A1 a A6: `app/playvs/test/chord_paste_test.dart`, com textos de teste escritos para o teste.
- A8: `app/playvs/test/chord_link_test.dart`, com HTML de teste e um `HttpServer` local.
- A10 e A11: `chord_paste_test.dart` e `arrange_test.dart`.
- A7: `app/playvs/test/arrange_test.dart` (widget).
- A9: à mão; as cifras reais não entram no repositório.

## Riscos

- O link quebra quando o site muda o HTML ou bloqueia o acesso; a mensagem sempre aponta para
  copiar e colar, que não depende disso.
- Termos de uso: o aviso legal do Cifra Club não pôde ser lido de forma automática; o Fabiano
  leu e liberou (ADR-007). Se o site mudar os termos, o R11 e o R12 saem e fica só o colar.
- O Cifra Club pode montar a cifra por JavaScript em vez de mandá-la no `<pre>`; o A9 confere com
  páginas reais, e se for o caso o extrator lê os dados da página.
- A letra colada tem direitos: fica só no `.cifra.txt` da pessoa e nunca entra no repositório
  nem nos testes. Compartilhar `.playvs` com letra no futuro precisa de outra decisão.
- Seções que vêm como repetição de outra (`[Refrão]` de novo) não podem ser cortadas pelo
  "Marcar seção aqui" da Montagem; a pessoa escreve os compassos da repetição para cortar.

- Os sites mudam a grafia; acorde não reconhecido aparece na prévia em vez de sumir.
- "1 acorde = 1 compasso" erra em músicas com acordes de 2 tempos; a escolha por seção e a edição
  na Montagem corrigem. Se a timeline com grade (pedido 2 do Fabiano) chegar, a correção fica
  visual.
- Copiar do site às vezes perde o alinhamento do acorde sobre a sílaba; o playvs só prende a letra
  à linha, então isso não muda o resultado.
