# 0008 – Acordes sugeridos pelo áudio das stems

Status: Rascunho, revisada numa sessão limpa em 13/12/2026 (pedido do Fabiano em 13/12/2026: "criar um engine/algoritmo para processar o
áudio e identificar os acordes, assim toda a música já fica cifrada com sugestão, podendo ser
corrigida"; issue #15)
Fase: exceção do ADR-004 (antes do Portão 1), sobre a tela Montagem da spec 0004
Relacionadas: spec 0004 (Montagem, arquivo de cifra, R19 tom e BPM), spec 0006 (seções pela
guia), spec 0007 (cifra colada), issue #15

## Objetivo

Na Montagem, um botão "Acordes pelo áudio" analisa as stems da música, com ela parada, e propõe
os acordes de cada compasso da música toda, na grade da cifra (BPM, compasso e início). A pessoa
revisa a proposta, com os compassos incertos marcados, e só então ela entra no rascunho, que vai
para o disco ao salvar, como qualquer outra edição. O resultado é uma sugestão para corrigir, não
uma cifra pronta.

## Por que dá para fazer bem aqui

- As stems vêm separadas: a harmonia sai só dos instrumentos tonais (teclas, violão, guitarra,
  pads), sem bateria, click, guia e vozes, e o baixo sai sozinho da stem de baixo, o que dá a
  fundamental e as inversões (`D/F#`) com muito menos erro que na mixagem.
- A grade de tempo é exata: o click (R19) ou a cifra dão onde cai cada tempo, então os acordes
  são decididos por tempo e por compasso, e não por janelas soltas.
- As seções de mesmo nome (spec 0006, 0007) tocam a mesma harmonia: somar as repetições deixa o
  sinal mais limpo e respeita o formato, que repete a seção pelo nome.

## Fora do escopo

- Rodar durante o show ou com a música tocando: o botão fica desligado tocando.
- Andamento que muda ao longo da música: a grade é a do mapa de tempo único da spec 0004.
- Achar as seções (spec 0006) e a letra.
- Modelo de IA treinado (rede neural) nesta versão. Ele fica como segunda etapa, com ADR próprio,
  se a A10 não bater a meta com a análise de sinal (ver "Alternativas").
- Serviço na nuvem ou qualquer uso de internet.
- iPad e Mac: o código é Dart puro e roda lá, mas o empacotamento fica para o ADR-003.

## Requisitos

| ID | Requisito | Peso |
| --- | --- | --- |
| R1 | O botão "Acordes pelo áudio" analisa a música inteira com a música parada, num isolate, mostrando o progresso e com "Cancelar"; começar a tocar durante a análise cancela. Com a proposta pronta, tocar um trecho para conferir não a descarta. Nada é gravado antes de salvar, então faltar energia no meio não perde nada | Obrigatório |
| R2 | A harmonia vem das stems tonais (as mesmas do tom na R19, sem bateria, click e guia) menos vozes (`voz`, `vocal`, `vox`, `back`, `coro`, `bv`) e menos baixo; se só sobrarem vozes, elas entram. O baixo vem das stems com `baixo`, `bass` ou `sub` no nome. Até 10 stems de harmonia (as de maior nível) e a música inteira, sem o corte de 6 min da R19. Stem ilegível fica de fora com aviso, e a análise segue com as outras; sem stem tonal legível nenhuma, o botão (ou o diálogo) diz o motivo | Obrigatório |
| R3 | A grade é a da cifra (BPM, compasso, início); sem cifra, a do detectado pelo click (R19), e a proposta cria a cifra com esse cabeçalho. Sem BPM, ou com o BPM só pelo nome da pasta e sem início conferido, o botão fica desligado e diz o motivo | Obrigatório |
| R4 | Vocabulário: maior e menor nas 12 notas, "sem acorde" (`-`) em silêncio ou só ruído, e baixo invertido (`D/F#`) quando o baixo toca uma nota do acorde que não é a fundamental por mais da metade do trecho do acorde e por no mínimo 2 tempos | Obrigatório |
| R5 | Com 7, m7, 7M e sus4 quando a nota a mais é clara no trecho (limiar próprio, mais alto que o de maior/menor); na dúvida, fica a tríade | Desejável |
| R6 | Cada compasso tem no máximo 2 acordes, trocando só em tempo inteiro (`C:3 D:1`); acorde que dura menos de 1 tempo é absorvido pelo vizinho | Obrigatório |
| R7 | As ocorrências de uma seção com o mesmo nome e o mesmo tamanho (referências sem compassos e as voltas de `[X xN]` incluídas) são analisadas juntas e recebem os mesmos acordes; se uma ocorrência destoa das outras (menos da metade dos compassos iguais), ela fica com os próprios acordes, ganha um sufixo (`Refrão (2)`) e, se era referência, passa a ter compassos próprios com a letra que herdava. Seções de mesmo nome e tamanhos diferentes já têm compassos próprios e são analisadas separadas, sem sufixo | Obrigatório |
| R8 | A grafia segue o `tom` da cifra (ou o detectado na R19) pela regra de bemóis da spec 0004; sem tom nenhum, sustenidos | Obrigatório |
| R9 | Cada compasso tem uma confiança, medida entre acordes de fundamental ou maior/menor diferentes (tétrades e inversões contam como a tríade); os incertos aparecem marcados na revisão | Obrigatório |
| R10 | A proposta só muda o rascunho depois de "Aplicar". Por padrão preenche só as seções vazias (sem compassos e sem seção de mesmo nome antes, ou com todos os compassos `-`, como as que a spec 0006 cria) e mantém qualquer seção com algum acorde escrito, `%` e `-` incluídos; "Substituir os acordes já escritos" troca os acordes de todas, mantendo `%` só onde o acorde proposto repete o anterior. BPM, compasso, início, repetições e letra não mudam; as seções só mudam nas exceções da R7 (sufixo), R11 ("Música") e da seção "Final" | Obrigatório |
| R11 | Sem seções na cifra, a proposta cria uma seção "Música" com a música toda, do 1º compasso até o fim (sobra de menos de 1/4 de compasso não conta), em linhas de 4 compassos | Obrigatório |
| R12 | Uma música de 5 min com até 10 stems, no disco interno, é analisada em menos de 30 s no notebook do Fabiano; a leitura é sequencial, um arquivo por vez, para não depender de disco rápido | Obrigatório |

## Design

- **Leitura (`lib/model/chord_audio.dart`):** reusa `readWavMono` da R19. Dois sinais por
  música, lidos uma vez, num isolate: harmonia (soma das stems da R2, reduzida a 12 kHz) e baixo
  (soma das stems de baixo, reduzida a 3 kHz). WAVs de 48 kHz, como o resto do app.
- **Redução de taxa:** passa-baixa FIR (Blackman, como o da spec 0006) antes de reduzir: 48 kHz
  para 12 kHz na harmonia (corte em 5 kHz) e para 3 kHz no baixo (corte em 1,2 kHz). WAV fora de
  48 kHz não chega aqui (a importação já converte, R18 da spec 0004); se chegar, a stem fica de
  fora com aviso (R2).
- **Croma da harmonia por tempo:** FFT de 2048 pontos a 12 kHz (janela de 0,17 s, Hann), passo de
  1/8 de tempo; só entram os quadros cuja janela cabe inteira no tempo, tirando 10% de cada ponta
  (ataques e notas de passagem). Bins de 130 Hz a 2 kHz somam na sua nota com peso
  `log(1 + 100·mag)`; abaixo de 130 Hz o bin é largo demais para separar semitons, e a
  fundamental vem do baixo. O croma de cada tempo é a média dos quadros, normalizada (soma 1).
  Sem energia acima do piso (−60 dBFS), o tempo é "sem acorde".
- **Nota do baixo por tempo:** o baixo é monofônico: a altura sai por YIN em quadros de 85 ms
  (30 Hz a 260 Hz) dentro do tempo, e a nota do tempo é a mais votada entre os quadros com
  periodicidade clara; sem nota clara, o tempo fica sem baixo e a decisão usa só a harmonia.
- **Seções iguais (R7):** antes de decidir, o croma de cada tempo das ocorrências de mesmo nome
  e tamanho é somado; depois, cada ocorrência é comparada com o resultado somado.
- **Pontuação:** cada acorde candidato tem um molde de 12 notas (fundamental, terça e quinta com
  pesos 1, 0,8 e 0,8; nas tétrades, a nota a mais com 0,6) e um molde com os harmônicos das notas
  (até o 4º, peso 0,6ⁿ⁻¹). A nota é a maior das duas correlações (croma contra molde simples e
  contra molde com harmônicos), mais um bônus quando o baixo é a fundamental (só entre os
  candidatos que têm a nota do baixo, para `D/F#` não virar `F#m`) e um bônus pequeno para os
  acordes do campo harmônico do tom (no menor, com o V maior). Pesos e bônus ficam numa tabela
  única no código, calibrada pelos testes sintéticos e pela A10, e sobem a versão do algoritmo.
- **Sequência (R6):** Viterbi sobre os tempos, com custo para trocar de acorde, menor no tempo 1 e
  no meio do compasso (tempo `N/2 + 1` quando N é par; em 3/4, 5/4, 7/8 só o tempo 1 é
  favorecido) e maior nos outros. Depois, cada compasso é reduzido a no
  máximo 2 acordes com os tempos inteiros, e o baixo do trecho decide a inversão (R4).
- **Confiança (R9):** por compasso, a diferença entre a nota da classe escolhida (fundamental +
  maior/menor) e a da segunda melhor classe, normalizada; abaixo de um limiar fixo (calibrado nos testes da A10), o compasso é
  "incerto".
- **Saída:** a proposta é uma lista de seções com os compassos no formato da `ChordChart`
  (spec 0004), gravada pelo escritor que já existe, em linhas de 4 compassos.
- **Tela:** botão "Acordes pelo áudio" ao lado de "Seções pela guia", desligado tocando, sem stem
  tonal ou sem BPM, com o motivo no tooltip. O diálogo mostra o progresso e, no fim, as seções
  com os compassos propostos, os incertos com "?" e fundo diferente, a opção da R10 e "Aplicar".
  Clicar num compasso toca aquele trecho pela `seekCurrent` (R20 da spec 0004) para conferir.
- **Versão do algoritmo:** uma constante, como na R19, para comparar resultados entre versões.

## Erros e casos-limite

| Situação | O que acontece |
| --- | --- |
| Música tocando | Botão desligado ("Pare a música para analisar"); começar a tocar cancela |
| Sem stem tonal | Botão desligado: "Esta música não tem stem de harmonia" |
| Sem BPM (nem cifra nem click) | Botão desligado: "Comece a cifra (com o BPM) antes" |
| Todas as stems tonais ilegíveis | Diálogo diz quais arquivos e o motivo; nada muda |
| Trecho em silêncio ou só bateria | Compasso "sem acorde" (`-`) |
| Andamento do click "varia" (R19) | Análise roda, com aviso de que a grade pode escorregar |
| Seção de mesmo nome com tamanhos diferentes | Analisadas separadas, sem sufixo |
| Stem ilegível no meio da análise | Fica de fora com aviso; a análise segue com as outras |
| Disco lento ou USB | Leitura sequencial; a análise demora mais, mostra o progresso e pode ser cancelada |
| Energia cai durante a análise | Nada foi gravado; a cifra no disco fica como estava |
| Música maior que a cifra | Compassos depois da última seção entram numa seção "Final" na proposta |

## Critérios de aceite

Os testes sintéticos geram stems com acordes conhecidos: teclado (dente de serra filtrado, 3 a 4
notas, com ataque e queda), baixo (seno com 2º harmônico) e bateria (ruído em pulsos).

- A1 (R4, R6): a 72 e a 140 BPM, em 4/4 e 3/4, a sequência `G D Em C` (um por compasso) e
  `C:2 G:2 | Am:3 F:1` dá os acordes certos em todos os compassos, com as trocas no tempo certo.
- A2 (R4): baixo em F# sob D dá `D/F#`; baixo em G sob G dá `G`; baixo que passa por 1 tempo não
  vira inversão.
- A3 (R4): maior e menor de mesma fundamental (C e Cm) nunca se trocam com a terça presente; 1 s
  de silêncio dá `-`.
- A4 (R5): G7, Am7, C7M e Dsus4 com a nota a mais clara são achados; com a nota a mais fraca
  (−18 dB), fica a tríade.
- A11 (R4): `C:2 G:2` com o baixo em G nos 2 tempos de G dá `C:2 G:2`, sem `C/G`.
- A5 (R2): uma stem de bateria alta e uma voz cantando outra nota não mudam o resultado da A1;
  click e guia ficam de fora.
- A6 (R7): duas ocorrências de "Refrão" com ruído diferente (uma delas referência sem
  compassos, outra a 2ª volta de `[Refrão x2]`) recebem os mesmos acordes; uma terceira com outra
  harmonia vira "Refrão (2)" na proposta, com compassos próprios e a letra que herdava.
- A7 (R8): no tom de F, o acorde com fundamental em lá sustenido é escrito `Bb`; no tom de E,
  `F#m`.
- A8 (R10, R11): aplicar com a opção padrão mantém as seções com algum acorde (inclusive `-` e
  `%` escritos) e preenche as vazias e as todas em `-`;
  com "Substituir", troca todos; sem seções, cria "Música"; o resultado relê igual pelo leitor da
  cifra e só vai para o disco ao salvar.
- A9 (R1, R9): na Montagem, o botão abre o diálogo, mostra o progresso, marca os incertos e
  "Cancelar" não muda nada; tocando, o botão fica desligado; com a proposta pronta, clicar num
  compasso toca o trecho e a proposta continua lá.
- A10 (R4, R9, R12): no notebook do Fabiano, em 5 músicas reais do repertório com a cifra
  conferida por ele: pelo menos 80% dos tempos com a fundamental e o maior/menor certos
  (comparação tempo a tempo; inversões e tétrades não contam; `-` só acerta contra `-`), pelo
  menos metade dos compassos errados marcados como incertos e no máximo 20% dos certos marcados, e cada música de 5 min analisada em menos de 30 s.

## Plano de teste

- A1 a A8: `app/playvs/test/chord_audio_test.dart`, com o gerador sintético em
  `test/support/synth_stems.dart` (WAVs temporários de 48 kHz).
- A9: `app/playvs/test/chord_audio_dialog_test.dart` (análise falsa).
- A10: à mão, no notebook; o app ganha um comando de linha (`--comparar-acordes <música>`) ou um
  teste marcado `manual` que compara a proposta com a cifra salva e imprime o acerto e o tempo,
  para medir sem conferir compasso por compasso.

## Alternativas

- **Rede neural treinada (BTC, MIT; crema, BSD), via ggml como o Whisper (ADR-006) ou ONNX:**
  acerta mais acordes com tensão e voicings difíceis, mas traz um modelo para baixar, uma
  biblioteca nativa a mais e dúvida sobre os dados com que os pesos foram treinados. Vira a
  segunda etapa, com ADR, se a A10 ficar abaixo de 80%.
- **Chordino / NNLS Chroma:** é GPL; não cabe num app fechado.
- **Serviço na nuvem:** manda o áudio para fora e depende de internet.

## Riscos

- Acordes com muita tensão (9, 11, 13), voicings abertos e pads sem fundamental serão
  simplificados ou errados; a revisão e a marca de incerto são parte do recurso.
- Música sem click e com o BPM vindo do nome da pasta pode ter a grade escorregando; o aviso diz
  isso e a pessoa corrige o início e o BPM antes de analisar.
- Stems com nomes fora do padrão (ex.: "Synth 2" sendo o baixo) caem na harmonia; se for comum,
  a Montagem ganha a escolha do papel de cada stem.
