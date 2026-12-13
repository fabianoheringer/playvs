# 0008 – Acordes sugeridos pelo áudio das stems

Status: Aprovada em 13/12/2026, depois de duas revisões numa sessão limpa (pedido do Fabiano em 13/12/2026: "criar um engine/algoritmo para processar o
áudio e identificar os acordes, assim toda a música já fica cifrada com sugestão, podendo ser
corrigida"; issue #15. Ele escolheu, num cartão, a rede neural direto, em vez de começar pela
análise de sinal)
Fase: exceção do ADR-004 (antes do Portão 1), sobre a tela Montagem da spec 0004
Relacionadas: spec 0004 (Montagem, arquivo de cifra, R19 tom e BPM), spec 0006 (seções pela
guia), spec 0007 (cifra colada), ADR-008 (rede neural BTC), issue #15

## Objetivo

Na Montagem, um botão "Acordes pelo áudio" analisa as stems da música, com ela parada, e propõe
os acordes de cada compasso da música toda, na grade da cifra (BPM, compasso e início). A pessoa
revisa a proposta, com os compassos incertos marcados, e só então ela entra no rascunho, que vai
para o disco ao salvar, como qualquer outra edição. O resultado é uma sugestão para corrigir, não
uma cifra pronta.

## Por que dá para fazer bem aqui

- Um modelo treinado (BTC, ADR-008) reconhece acordes, inclusive com tensão (7, 7M, m7, sus,
  dim), muito melhor que moldes de croma, e é pequeno: 12 MB de pesos, roda em segundos em Dart.
- As stems vêm separadas: o modelo ouve só os instrumentos de harmonia (sem bateria, click, guia
  e vozes), mais limpo que a mixagem em que foi treinado, e o baixo sai sozinho da stem de baixo,
  o que dá as inversões (`D/F#`), que o modelo não conhece.
- A grade de tempo é exata: o click (R19) ou a cifra dão onde cai cada tempo, então o resultado
  do modelo (um acorde a cada 93 ms) é decidido por tempo e por compasso.
- As seções de mesmo nome (spec 0006, 0007) tocam a mesma harmonia: somar as probabilidades das
  repetições corrige erros soltos e respeita o formato, que repete a seção pelo nome.

## Fora do escopo

- Rodar durante o show ou com a música tocando: o botão fica desligado tocando.
- Andamento que muda ao longo da música: a grade é a do mapa de tempo único da spec 0004.
- Achar as seções (spec 0006) e a letra.
- Treinar ou ajustar o modelo com músicas do repertório (fica para depois, se a A10 pedir).
- Serviço na nuvem. A internet só é usada uma vez, para baixar os pesos (R13), nunca no show.
- iPad e Mac: o código é Dart puro e roda lá, mas o empacotamento fica para o ADR-003.

## Requisitos

| ID | Requisito | Peso |
| --- | --- | --- |
| R1 | O botão "Acordes pelo áudio" analisa a música inteira com a música parada, num isolate, mostrando o progresso e com "Cancelar"; começar a tocar durante a análise cancela. Com a proposta pronta, tocar um trecho para conferir não a descarta. Nada é gravado antes de salvar, então faltar energia no meio não perde nada | Obrigatório |
| R2 | O modelo ouve a soma das stems tonais (as mesmas do tom na R19, sem bateria, click e guia) menos vozes (`voz`, `vocal`, `vox`, `back`, `coro`, `bv`), com o baixo junto; se só sobrarem vozes, elas entram. A inversão vem das stems com `baixo`, `bass` ou `sub` no nome. Até 10 stems de harmonia (as de maior nível) e a música inteira, sem o corte de 6 min da R19. Stem ilegível fica de fora com aviso, e a análise segue com as outras; sem stem tonal legível nenhuma, o botão (ou o diálogo) diz o motivo | Obrigatório |
| R3 | A grade é a da cifra (BPM, compasso, início); sem cifra, a do detectado pelo click (R19), e a proposta cria a cifra com esse cabeçalho. Sem BPM, ou sem cifra e com o BPM só pelo nome da pasta (sem click, o início não é conhecido), o botão fica desligado e diz o motivo | Obrigatório |
| R4 | Vocabulário: maior e menor nas 12 notas, "sem acorde" (`-`) quando o modelo diz sem acorde, e baixo invertido (`D/F#`) quando o baixo toca uma nota do acorde que não é a fundamental por mais da metade do trecho do acorde e por no mínimo 2 tempos | Obrigatório |
| R5 | As outras qualidades do modelo (7, 7M, m7, m(7M), 6, m6, dim, °7, m7(b5), aug, sus2, sus4), escritas na grafia brasileira, entram quando a probabilidade da tétrade ou da qualidade passa a da tríade por uma margem fixa; na dúvida, fica a tríade | Desejável |
| R6 | Cada compasso tem no máximo 2 acordes, trocando só em tempo inteiro (`C:3 D:1`); acorde que dura menos de 1 tempo é absorvido pelo vizinho | Obrigatório |
| R7 | As ocorrências de uma seção com o mesmo nome e o mesmo tamanho (referências sem compassos e as voltas de `[X xN]` incluídas) são analisadas juntas e recebem os mesmos acordes; se uma ocorrência destoa das outras (menos da metade dos compassos iguais), ela fica com os próprios acordes, ganha um sufixo (`Refrão (2)`) e, se era referência, passa a ter compassos próprios com a letra que herdava. Seções de mesmo nome e tamanhos diferentes já têm compassos próprios e são analisadas separadas, sem sufixo | Obrigatório |
| R8 | A grafia segue o `tom` da cifra (ou o detectado na R19) pela regra de bemóis da spec 0004; sem tom nenhum, sustenidos | Obrigatório |
| R9 | Cada compasso tem uma confiança: a probabilidade média do modelo para a classe escolhida (fundamental + maior/menor, com as tétrades somadas na tríade) nos tempos do compasso; os incertos aparecem marcados na revisão | Obrigatório |
| R10 | A proposta só muda o rascunho depois de "Aplicar". Por padrão preenche só as seções vazias (sem compassos e sem seção de mesmo nome antes, ou com todos os compassos `-`, como as que a spec 0006 cria) e mantém qualquer seção com algum acorde escrito, `%` e `-` incluídos; "Substituir os acordes já escritos" troca os acordes de todas, mantendo `%` só onde o acorde proposto repete o anterior. BPM, compasso, início, repetições e letra não mudam; as seções só mudam nas exceções da R7 (sufixo), R11 ("Música") e da seção "Final" | Obrigatório |
| R11 | Sem seções na cifra, a proposta cria uma seção "Música" com a música toda, do 1º compasso até o fim (sobra de menos de 1/4 de compasso não conta), em linhas de 4 compassos | Obrigatório |
| R12 | Uma música de 5 min com até 10 stems, no disco interno, é analisada em menos de 30 s no notebook do Fabiano; a leitura é sequencial, um arquivo por vez, para não depender de disco rápido | Obrigatório |
| R13 | Os pesos do modelo (uns 12 MB) são baixados uma vez, quando a pessoa pede, dos Releases do `playvs-releases`, para `%LOCALAPPDATA%\playvs\modelos`, e conferidos por SHA-256 fixo no app, no download e a cada carga (arquivo diferente é apagado; `.part` que sobrou de uma queda de energia é apagado na abertura seguinte); sem eles, o botão abre o diálogo com "Baixar modelo" | Obrigatório |
| R14 | A inferência em Dart dá o mesmo resultado do modelo original em PyTorch: o CQT difere do `librosa.cqt` em no máximo 0,05 no log da magnitude no percentil 99 dos bins e o acorde de cada quadro é igual em pelo menos 99% dos quadros das referências | Obrigatório |

## Design

- **Leitura (`lib/model/chord_audio.dart`):** reusa `readWavMono` da R19. Dois sinais por
  música, lidos uma vez, num isolate: a entrada do modelo (soma das stems da R2, reduzida a 22.050 Hz) e
  o baixo (soma das stems de baixo, reduzida a 3 kHz). WAVs de 48 kHz, como o resto do app.
- **Modelo (ADR-008):** BTC (Bi-directional Transformer for Chord recognition, ISMIR 2019,
  licença MIT), versão de vocabulário grande: 170 classes (12 fundamentais × 14 qualidades, mais
  "sem acorde" e "desconhecido"), 8 camadas de atenção de 128 dimensões, blocos de 108 quadros
  (10 s). Os pesos do repositório oficial são convertidos uma vez por
  `tools/btc-convert/convert.py` (PyTorch) num arquivo simples `btc-large-v1.bin` (float32, com
  cabeçalho, média e desvio da normalização) publicado no `playvs-releases`.
- **Entrada:** a soma reduzida a 22.050 Hz (passa-baixa FIR, Blackman, corte em 10 kHz) é
  cortada em blocos de 220.500 amostras (10 s), como o `audio_file_to_features` do BTC, e cada
  bloco tem o próprio CQT (preenchimento centrado nas bordas do bloco), de 108 quadros: 144 bins a
  partir de C1 (32,7 Hz), 24 bins por oitava, passo de 2048 amostras. Depois, `log(|CQT| + 1e-6)`
  e normalização pela média e desvio guardados no checkpoint. O relógio dos quadros é o do BTC:
  quadro `k` em `k × 10/108 s` (92,59 ms), não `k × 2048/22050`. O CQT segue o algoritmo do
  `librosa.cqt` (oitavas reduzidas uma a uma) com a versão do librosa e o `res_type` fixados em
  `tools/btc-convert/reference.py`, que parte do mesmo sinal de 22.050 Hz que o Dart gerou, para
  medir só o erro do CQT (R14).
- **Inferência (`lib/model/chord_model.dart`):** Dart puro, num isolate, sem biblioteca nativa,
  com `Float32List`/`Float32x4`: blocos de 108 quadros (o último completado com zeros depois da
  normalização), saída em logits e log-softmax por quadro. O porte reproduz o `btc_model.py`:
  projeção de entrada sem viés; sinal de posição seno e cosseno concatenados; 8 camadas
  bidirecionais, cada uma com um bloco de atenção para frente (máscara causal) e outro para trás
  (máscara transposta), 4 cabeças, query escalada por 32^-0,5, juntados e passados por
  `Linear(256→128)`; FFN de duas `Conv1d` de núcleo 3 com zeros nas bordas do bloco; a LayerNorm
  própria do BTC (`(x − média)/(desvio sem viés + 1e-6)`, não a do PyTorch). O
  `SoftmaxOutputLayer` só devolve argmax; o porte usa os logits antes dele.
- **Classes:** a classe "X" (desconhecido) conta como "sem acorde". As 168 classes com acorde
  são agrupadas em 25 (fundamental + maior/menor, mais "sem acorde"): maj, aug, maj6, maj7, 7 e
  sus2/sus4 vão para o maior; min, min6, min7, minmaj7, dim, dim7 e hdim7 para o menor. WAVs de 48 kHz, como o resto do
  app; WAV fora disso não chega aqui (a importação converte, R18 da spec 0004) e, se chegar, a
  stem fica de fora com aviso (R2).
- **Por tempo:** a probabilidade de cada uma das 170 classes é a média das probabilidades dos quadros cujo centro cai no
  tempo, tirando 10% de cada ponta (ataques e notas de passagem).
- **Nota do baixo por tempo:** o baixo é monofônico: a altura sai por YIN em quadros de 85 ms
  (30 Hz a 260 Hz) dentro do tempo, e a nota do tempo é a mais votada entre os quadros com
  periodicidade clara; sem nota clara, o tempo fica sem inversão.
- **Seções iguais (R7):** antes de decidir, as probabilidades de cada tempo das ocorrências
  de mesmo nome e tamanho são somadas; depois, cada ocorrência é comparada com o resultado
  somado.
- **Tom (R8):** só a grafia; o modelo não recebe o tom.
- **Ordem:** o Viterbi decide entre as 25 classes agrupadas (somando as probabilidades); depois,
  em cada trecho, a R5 escolhe a qualidade dentro da classe e o baixo a inversão.
- **Sequência (R6):** Viterbi sobre os tempos, na log-probabilidade das 25 classes, com custo para trocar de acorde, menor no tempo 1 e
  no meio do compasso (tempo `N/2 + 1` quando N é par; em 3/4, 5/4, 7/8 só o tempo 1 é
  favorecido) e maior nos outros. Depois, cada compasso é reduzido a no
  máximo 2 acordes com os tempos inteiros, e o baixo do trecho decide a inversão (R4).
- **Confiança (R9):** por compasso, a probabilidade média da classe escolhida (fundamental +
  maior/menor, tétrades somadas); abaixo de um limiar fixo (calibrado nos testes da A10), o compasso é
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
| Sem os pesos do modelo | Diálogo com "Baixar modelo" (uns 12 MB); sem internet, diz isso e nada muda |
| Download cai ou o SHA-256 não confere | `.part` apagado, aviso e botão de novo |
| Todas as stems tonais ilegíveis | Diálogo diz quais arquivos e o motivo; nada muda |
| Trecho em silêncio ou só bateria | O modelo diz "sem acorde": compasso `-` |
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
- A3 (R4): C e Cm com a terça clara não se trocam; 1 s de silêncio dá `-`.
- A4 (R5): G7, Am7 e C7M com a nota a mais clara são achados e escritos `G7`, `Am7`, `C7M`;
  `B°7`, `Bm7(b5)` e `Am(7M)` passam pelo leitor da cifra e transpõem (+2: `C#°7`, `C#m7(b5)`,
  `Bm(7M)`).
- A14 (R12): antes do resto, um teste cronometrado mede cada etapa numa música sintética de
  5 min com 10 stems (leitura, redução, CQT, modelo, YIN, decisão); o orçamento é leitura ≤ 8 s,
  CQT ≤ 5 s, modelo ≤ 12 s, o resto ≤ 5 s no notebook do Fabiano; se o modelo passar, a
  inferência vai para uma DLL (ADR-008 revisado).
- A12 (R14): para 3 referências sintéticas de 30 s (teclado e baixo com acordes conhecidos;
  nenhuma música com direitos autorais), o CQT e os acordes por quadro do Dart batem com os do PyTorch e do librosa, gravados
  por `tools/btc-convert/reference.py` em `app/playvs/test/fixtures/btc/` (JSON pequeno).
- A13 (R13): sem pesos, o diálogo oferece o download; com um arquivo de SHA-256 errado, ele é
  recusado e apagado; com o certo, a análise roda.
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
  menos metade dos compassos errados marcados como incertos e no máximo 20% dos certos marcados, e cada música de 5 min analisada em menos de 30 s. Nada dessas músicas (áudio, CQT ou
  resultado) entra no repositório.

## Plano de teste

- A1 a A8: `app/playvs/test/chord_audio_test.dart`, com o gerador sintético em
  `test/support/synth_stems.dart` (WAVs temporários de 48 kHz). Precisam dos pesos: o CI baixa o
  `btc-large-v1.bin` do `playvs-releases` (com SHA-256) para um cache; sem ele, esses testes
  falham, não pulam.
- A12: `app/playvs/test/chord_model_test.dart`, contra as referências gravadas.
- A13: `app/playvs/test/chord_model_download_test.dart` (servidor falso).
- A9: `app/playvs/test/chord_audio_dialog_test.dart` (análise falsa).
- A10: à mão, no notebook; o app ganha um comando de linha (`--comparar-acordes <música>`) ou um
  teste marcado `manual` que compara a proposta com a cifra salva e imprime o acerto e o tempo,
  para medir sem conferir compasso por compasso.

## Alternativas

Ver ADR-008. Em resumo: análise de sinal com moldes de croma (sem modelo, mas erra mais em
acordes com tensão; o Fabiano preferiu a rede neural direto), crema (BSD, Keras, mais difícil de
portar), ggml ou ONNX Runtime numa DLL (mais uma biblioteca nativa para um modelo pequeno que o
Dart roda sozinho), Chordino (GPL) e serviço na nuvem.

## Riscos

- O modelo foi treinado em pop e rock em inglês (Isophonics, UsPop2002, Robbie Williams); louvor
  com pads e acordes com 9, 11 e 13 pode cair abaixo da meta. A A10 mede; se cair, a próxima
  etapa é ajustar o modelo com cifras do repertório (fora desta spec).
- Os pesos são MIT pelo repositório, mas foram treinados com áudio de terceiros; ADR-008 registra.
- Portar o CQT do librosa com precisão é o ponto mais delicado; a R14 trava isso nos testes.
- Música sem click e com o BPM vindo do nome da pasta pode ter a grade escorregando; o aviso diz
  isso e a pessoa corrige o início e o BPM antes de analisar.
- Stems com nomes fora do padrão (ex.: "Synth 2" sendo o baixo) caem na harmonia; se for comum,
  a Montagem ganha a escolha do papel de cada stem.
