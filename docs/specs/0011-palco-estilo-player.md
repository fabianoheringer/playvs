# 0011 – Palco no estilo de player

Status: Rascunho (pedido do Fabiano em 25/12/2026, com a imagem de referência de outro app; vale
como ajuste de interface, sem spec antes do código, pela regra de economia de 14/12/2026)
Relacionadas: spec 0003 (layout), spec 0004 (R2, R9, R24, R25, R35), spec 0009 (letras)

## Objetivo

O Fabiano quer o Palco no layout do player de referência: controles em cima, a setlist em cartões,
uma só linha do tempo com seções, compassos e áudio (onde a cifra também entra) e o mixer embaixo.

## Fora do escopo

Capas de música nos cartões, tela inteira do mixer no Palco (o ganho de entrada continua na aba
Mixer), PAD, TAP e "Solo Click" da referência, mudar o motor ou o formato `.playvs`.

## Requisitos

| ID | Requisito | Peso |
| --- | --- | --- |
| R1 | O Palco tem, de cima para baixo: barra de controles, setlist em cartões na horizontal, painel Cifras/Vídeo/Lyrics (recolhido por padrão), linha do tempo e mixer, sem rolagem da tela em 1366×768 e 1180×820 | Obrigatório |
| R2 | A barra de cima tem anterior, tocar, parar (segurar 1 s), próxima, loop, segurar, seguir, final e fade, mais título, tom, BPM e tempo decorrido e restante; todos os alvos com pelo menos 56 px | Obrigatório |
| R3 | A linha do tempo mostra a régua de compassos, os blocos das seções, a onda da banda atrás deles, os acordes e a música inteira em miniatura em cima; tocar num bloco troca para a seção no fim do compasso | Obrigatório |
| R4 | A onda só é lida com a música parada (spec 0004, R23); com ela tocando, a linha do tempo aparece sem onda | Obrigatório |
| R5 | O mixer do Palco mostra fader, mudo, solo e medidor de cada faixa e do bus; mudos rápidos (banda toda, click, guia) ficam ao lado do título do grupo; a trava da mix é um cadeado na barra de cima e continua bloqueando fader, mudo e solo | Obrigatório |

## Decisões que mudam a spec 0003/0004 (aprovar no PR)

- R2 da spec 0003 (tocar com 200×80) vira 76×56: a barra de cima é uma linha só, como na referência.
- R9 (nome da música com 32 pt): o título da barra de cima tem 24 pt e o tempo 28 pt; a música atual
  também aparece destacada no cartão da setlist.
- Os botões com o nome de cada seção (spec 0004, 0.9.0) saem; os blocos da linha do tempo os substituem.
- O painel Cifras/Vídeo/Lyrics abre recolhido em instalações novas (o mixer precisa do espaço); a
  letra no painel passa a uma linha.

## Critérios de aceite

- A1: em 1366×768 e 1180×820, controles, cartões, linha do tempo e mixer aparecem nessa ordem, sem estouro; o fader tem pelo menos 60 px (teste `stage_player_layout_test`).
- A2: com a onda carregada, a linha do tempo a desenha; tocar num bloco manda o salto de seção (teste `stage_cues_test`).
- A3: a trava no cadeado impede mudo e fader (teste `stage_player_layout_test`).
