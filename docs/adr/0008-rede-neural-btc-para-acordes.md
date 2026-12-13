# ADR-008 – Rede neural BTC, em Dart, para os acordes pelo áudio

Status: Aceito (13/12/2026; o Fabiano escolheu, num cartão, "rede neural direto" e aprovou o PR #29)

## Contexto

A spec 0008 propõe os acordes da música toda a partir das stems. Há dois caminhos: análise de
sinal (croma comparado com moldes de acorde) ou um modelo treinado. O Fabiano escolheu o modelo
direto, para acertar também acordes com tensão. O app precisa rodar sem internet no show, sem
tocar no áudio do motor, e de preferência também no iPad (ADR-003).

## Decisão

- Modelo **BTC** (Park et al., "A Bi-Directional Transformer for Musical Chord Recognition",
  ISMIR 2019), código e pesos do repositório `jayg996/BTC-ISMIR19`, licença **MIT**. Versão de
  vocabulário grande (170 classes: 12 fundamentais × 14 qualidades, mais "sem acorde" e
  "desconhecido"); 8 camadas, 128 dimensões, uns 12 MB.
- **Inferência em Dart puro**, num isolate, sem biblioteca nativa nova: o modelo é pequeno
  (uns 3 milhões de parâmetros, blocos de 10 s): são uns 10 bilhões de multiplicações-somas numa
  música de 5 min, estimados em 5 a 15 s no Dart com `Float32x4`. A A14 da spec 0008 mede isso
  antes do resto; acima de 12 s, a inferência vai para uma DLL.
  O CQT de entrada é portado do `librosa.cqt` e conferido contra ele nos testes.
- Pesos convertidos uma vez do `.pt` para um formato simples (`btc-large-v1.bin`, float32) por
  `tools/btc-convert/`, publicados nos Releases do `playvs-releases` (ADR-005) e baixados pelo
  app uma vez, quando a pessoa pede, com **SHA-256 fixo** no código. O aviso de licença MIT do
  BTC vai junto no pacote do app.
- Inversões (`D/F#`) não vêm do modelo: vêm da stem de baixo, por YIN.

## Alternativas descartadas

- **Análise de sinal com moldes de croma:** sem modelo e sem download, mas erra mais em acordes
  com tensão e pads; ficou como plano B se o BTC não servir.
- **ggml (como o Whisper, ADR-006) ou ONNX Runtime numa DLL:** mais rápido, mas é mais uma
  biblioteca nativa para compilar e empacotar em Windows e iPad, para um modelo que o Dart roda
  sozinho a tempo.
- **crema (BSD-2, Keras):** também permissivo, mas com arquitetura mais difícil de portar para Dart.
- **Chordino / NNLS Chroma:** GPL, não cabe num app fechado.
- **Serviço na nuvem:** manda o áudio para fora e depende de internet.
- **Pesos dentro do .zip:** simples, mas cada atualização carregaria mais 12 MB.

## Consequências

- Primeira análise precisa de internet uma vez; depois, nada usa a rede.
- Os pesos foram treinados com áudio de terceiros (Isophonics, UsPop2002, Robbie Williams); o
  repositório os distribui como MIT, e o playvs os redistribui assim, com o aviso de licença.
- O modelo foi treinado em pop e rock; se a A10 da spec 0008 ficar abaixo da meta no repertório
  do Fabiano, o próximo passo é ajustar o modelo com cifras conferidas (spec própria), não trocar
  de arquitetura.
- Portar o CQT com precisão é o ponto delicado; as referências gravadas em
  `app/playvs/test/fixtures/btc/` travam a equivalência.
- Trocar de modelo depois muda só `chord_model.dart`, o arquivo de pesos e a versão do algoritmo;
  a tela, a grade e a revisão da spec 0008 ficam.
