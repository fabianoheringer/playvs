# 0014 – Mudar o BPM a partir de uma seção

Status: Rascunho, decisões do Fabiano em 28/12/2026 incorporadas · Pedido do Fabiano em 28/12/2026 ao importar uma música que
desacelera perto do fim · Relacionadas: 0004 (cifra, R19 detecção, R21 marcação no tempo),
0009 (letras), 0013 (criar música)

## Objetivo
Uma música pode mudar de andamento no meio. Hoje há um BPM só (`ChordChart.bpm`,
`beatToSeconds` é uma reta), então depois da mudança a cifra, a Estrutura e as letras saem do
compasso. Passa a existir uma lista de mudanças: "a partir do compasso N (ou da seção X), o BPM é Y".

## Decisões de rumo (confirmadas pelo Fabiano em 28/12: âncora em qualquer compasso; detecção pelo click já entra)
1. **Âncora = compasso**, não segundo. A mudança vale "a partir do começo do compasso N"; a
   interface oferece escolher a seção (usa o 1º compasso dela). Assim editar acordes antes não
   desalinha a mudança.
2. **Fonte única (decisão de 27/12):** o BPM inicial continua sendo o `bpm` dos dados da música.
   As mudanças ficam também nos dados da música (`tempoChanges: [{bar, bpm}]`, vazio por
   padrão), não numa cópia dentro da cifra. O cabeçalho `bpm:` do arquivo de cifra deixa de ser
   fonte: é lido só de pacotes antigos. Compasso (fórmula) segue um só por música; mudança de
   compasso fica fora.
3. **Detecção:** `detectClickTempo` já sabe quando o click varia (`varies`). Nesse caso a
   importação acha os trechos de andamento firme e **sugere** as mudanças (nunca aplica sozinha);
   o aviso "o click muda de andamento: o BPM é a média" passa a oferecer "Aplicar mudanças
   achadas". Sem click, só manual.

## Requisitos
| # | Requisito | |
|---|---|---|
| R1 | Dados: `tempoChanges` ordenado por `bar` (≥ 1, sem repetir, BPM 20–400). Música antiga sem o campo lê como vazio. Sobe o `format` do `.playvs` e a nuvem/site guardam o campo (`web/api/src/songs.ts`) | Obrigatório |
| R2 | Modelo: `beatToSeconds`/`secondsToBeat` viram por trechos (soma de duração de cada trecho). Com lista vazia o resultado é idêntico ao de hoje, bit a bit | Obrigatório |
| R3 | Tudo que converte tempo↔compasso usa o mesmo mapa: Montagem (grade, régua, onda), Estrutura que acompanha a música, Palco (seções, acordes, letras, loop e troca marcada), `barNearest`/`barStartSeconds` | Obrigatório |
| R4 | Montagem: em cada seção, menu "Mudar BPM aqui…" (campo de BPM, mostra o atual e o efeito: "a partir do compasso 57, 92 → 78 BPM"); "Voltar ao BPM de antes" remove. A grade da linha do tempo mostra um marcador com o BPM em cada mudança | Obrigatório |
| R5 | Mudança no meio de uma seção: permitida (âncora é o compasso); a seção aparece dividida só no marcador, sem criar seção nova | Obrigatório |
| R6 | Aviso quando o fim da cifra fica a mais de 1 compasso do fim do áudio depois de uma mudança (ajuda a achar BPM errado) | Obrigatório |
| R7 | Tudo roda fora do callback; o motor não conhece BPM (só recebe posições em amostras). Sem internet | Obrigatório |
| R8 | Importar/criar música (0013) com `tempoChanges` nos dados do `playvs-song.json`; a importação roda a detecção multi-BPM pelo click e oferece as mudanças achadas | Obrigatório |

## Fora do escopo
Mudança gradual (accelerando/ritardando como rampa), mudança de compasso (fórmula), BPM por
stem, editar mudanças no site (E5 do plano 0012), click do Palco acompanhando a mudança (o
click é um stem gravado, já traz o andamento).

## Erros e casos-limite
| Caso | Comportamento |
|---|---|
| Duas mudanças no mesmo compasso | A mais recente substitui a anterior |
| Mudança além do último compasso | Guardada, avisada como "depois do fim", sem efeito |
| Apagar compassos antes da mudança | A mudança acompanha o compasso (âncora de compasso); se o compasso deixa de existir, é descartada com aviso na prévia |
| Pacote novo aberto em app antigo | `format` maior: app antigo recusa com a mensagem de hoje |
| BPM da mudança igual ao anterior | Recusado ("já é esse BPM") |

## Critérios de aceite (viram testes antes do código)
- A1. Lista vazia: `beatToSeconds` igual ao valor atual em 1000 batidas aleatórias.
- A2. 100 BPM até o compasso 5 e 50 BPM depois, 4/4: `barStartSeconds(4)` = 9,6 s; `barStartSeconds(5)` = 12,0 s; `barStartSeconds(6)` = 12,0 + 4,8 = 16,8 s; `secondsToBeat` é a inversa em ida e volta.
- A3. Palco: com a mesma música, o acorde/seção/letra mostrado em t = 20 s é o do compasso 6 do mapa, não o da reta de 100 BPM.
- A4. Montagem: "Mudar BPM aqui" na seção Ponte cria `{bar: <1º compasso da Ponte>, bpm}`; o marcador aparece na grade; "Voltar" remove e restaura A1.
- A5. Mudança com compasso inalterado depois de inserir 2 compassos antes: continua no mesmo compasso musical.
- A6. Click que desacelera de 92 para 78 no meio: importação sugere 1 mudança no compasso certo (±1 compasso) sem aplicar; "Aplicar" aplica; sem aceitar, nada muda.
- A7. Dados antigos (sem `tempoChanges`) abrem; ida e volta pela nuvem preserva o campo.
- A8. Desempenho: converter tempo↔compasso com 20 mudanças em < 1 µs por chamada (busca binária), sem alocação no caminho do palco.

## Plano
PR 1: modelo + dados + nuvem (R1–R3, A1–A3, A5, A7, A8). PR 2: Montagem (R4–R6, A4). PR 3: detecção multi-BPM
pelo click (R8/decisão 3, A6), incluída no escopo. Uma versão do app por lote.

## Riscos
- ~30 pontos do app usam `secondsPerBeat`/`beatToSeconds`; um esquecido desalinha só depois da mudança. Mitigação: remover `secondsPerBeat` público (o compilador acha todos).
- Música real com andamento flutuante (humano, sem click) não vira mudanças limpas: segue manual.
