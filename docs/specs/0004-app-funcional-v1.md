# 0004 – App funcional v1 (Windows, para testes reais)

Status: Aprovada em 12/12/2026 (pedido do Fabiano: "já quero criar o app mesmo, funcional")
Fase: exceção do ADR-004 (antes do Portão 1)
Relacionadas: ADR-001 (stack), ADR-004 (app antes do Portão 1), spec 0002 (motor), spec 0003
(layout, rascunho no PR #14), issues #13 (vídeo) e #15 (cifra por IA)

## Objetivo

Ter um app no notebook do Fabiano que toque uma setlist de verdade pela UMC202HD, com as cinco
telas do layout da spec 0003 funcionando sobre o motor da spec 0002. O app serve para ensaio e
teste real; não é a versão de loja. O que a spec 0003 pede e o motor ainda não faz fica marcado
como "depois" na tela, sem botão morto que pareça funcionar.

## Fora do escopo

- iPad (depende do ADR-003), Mac e Android.
- Pedal MIDI. Pedais que imitam teclado (Page Up/Page Down, setas, espaço) funcionam pelos
  atalhos de teclado.
- Salto de seção, loop e contagem no Palco. Parar guarda a posição e tocar retoma dela (spec
  0002). Mudar de posição só existe na Montagem (R20): com o transporte parado, o motor remonta a
  lista começando no ponto pedido; tocando, o app para, posiciona e volta a tocar (há um corte).
- Vídeo (issue #13): o painel fica reservado e mostra a próxima música.
- Conversão de taxa durante o show: o motor continua tocando só 48 kHz. WAV em outra taxa é
  convertido uma vez, na importação (R18), nunca durante a execução.
- MP3 no motor: o motor não decodifica MP3. O MP3 vira WAV uma vez, na importação (R33).
- Formato `.playvs`, FLAC, AAC/M4A, OGG, LUFS, cache e biblioteca: fase 2.
- Instalador assinado. O CI entrega um .zip com o .exe e as DLLs.
- Detecção de acordes por IA (issue #15).
- Reabertura automática da interface depois de DEVICE_LOST (fase 2): o app para e o Fabiano
  reabre em Saídas.
- Bateria do notebook: o Windows já mostra; o app não lê.

## Telas

As cinco da spec 0003 (Palco, Mixer, Setlist, Saídas, Montagem), com a faixa de estado em todas.

- **Palco:** setlist à esquerda (atual e próxima marcadas), nome, tom do dia, BPM, compasso,
  tempo decorrido e restante, painel com abas Cifras, Vídeo e Lyrics que expande e recolhe (R24),
  linha do tempo das seções andando com a música (R25, só mostra), painel da direita com a
  próxima música e mudos rápidos de click e guia.
  Transporte: anterior, parar (segurar 1 s), tocar (o maior botão; tocando, ele vira "segure
  para parar", com a mesma regra de 1 s, porque parar e pausar são a mesma coisa no motor) e
  próxima. A barra de espaço pausa e toca na hora (R10), em qualquer tela.
- **Mixer:** knob de ganho de entrada (R35), fader de -60 a +6 dB, mudo, solo e medidor de nível por stem, agrupados por bus, com o medidor da saída de cada bus (R34). Solo vale só entre
  os stems da banda: click e guia seguem só o próprio mudo. A mix é salva por música e
  reaplicada quando a música começa. "Travar mix" desliga os controles.
- **Setlist:** setlists com nome; adicionar música (pasta de WAVs), tirar, reordenar, tom do dia,
  transição para a próxima ("parar", o padrão, ou "seguir" com corte seco); estado de cada
  música (pronta ou com erro). "Gerar músicas de teste" cria músicas sintéticas
  com o gerador da spec 0002.
- **Saídas:** tipo (ASIO ou WASAPI exclusivo), aparelho, buffer (64, 128, 256 ou 512), canais
  de click e banda, abrir e fechar, teste de retorno opcional (entrada), contadores da spec 0002,
  CPU, memória e o caminho do log JSON Lines.
- **Montagem da música:** carregar e salvar o arquivo de cifra, ver as seções e a grade de
  compassos, trocar o acorde de um compasso, editar a letra da seção, BPM, compasso e início.
  Player em cima (R20, R23): linha do tempo com a forma de onda, a grade de compassos, as seções e
  zoom; clicar nela leva a música ao ponto e abre na Estrutura a seção e o compasso clicados, e
  clicar numa seção da Estrutura leva o cursor ao começo dela (R28); tocando, a Estrutura
  acompanha a seção e o compasso que se ouve (R32); controle de reprodução com voltar 1 compasso, tocar, pausar e avançar 1 compasso (R29),
  posição em milissegundos (o compasso atual fica destacado na linha), "1º compasso aqui" e "Marcar seção aqui" com o nome escolhido entre Intro,
  Verso, Pré-refrão, Refrão, Ponte, Solo, Instrumental e Final (R21); "Tocar desta seção" na
  seção aberta. Nova linha vazia ou repetindo os acordes da anterior, e "mais um compasso com os
  acordes do anterior" (R22), e tirar uma linha (R27). BPM, tom, compasso e início detectados
  (R19), com "Usar o detectado" e "Detectar de novo". O botão "Gerar cifras" abre um menu com "Do
  arquivo", "Colar do site" (spec 0007) e "Gerar com IA" (spec 0008) (R30). O rascunho não se
  perde ao trocar de tela ou de música (R26), e acordes escritos numa seção passam para as outras
  de mesmo nome (R31).

## Arquivo de cifra (formato provisório do app)

Texto UTF-8, extensão `.cifra.txt`. Linhas que começam com `#` são comentário.

```text
formato: 1
tom: G
bpm: 72
compasso: 4/4
inicio: 2.5

[Intro]
| G | D | Em | C |

[Verso 1]
| G | D/F# | Em C | C:3 D:1 |
> Primeira linha da letra
| G | D | % | C |
> Segunda linha

[Refrão x2]
| C | D | G | Em |

[Verso 1]
```

- Cabeçalho: `formato` (hoje 1; sem ele vale 1, e um número maior é recusado), `tom`, `bpm` (número com ponto), `compasso` (`N/4` ou `N/8`) e `inicio`, os
  segundos do começo dos WAVs até o primeiro compasso. Só `bpm` é obrigatório; o resto tem padrão
  (sem tom, 4/4, 0 s).
- `[Nome]` abre uma seção; `[Nome xN]` repete a seção N vezes. Uma seção com o nome de outra já
  definida e sem compassos repete os compassos e a letra da primeira.
- Cada `|` fecha um compasso. Vários acordes num compasso dividem os tempos igualmente, a não ser
  que digam os tempos (`C:3 D:1`); `%` repete o compasso anterior; `-` é sem acorde.
- `> texto` é a letra cantada na linha de acordes logo acima dela, presa ao primeiro compasso
  dessa linha. Letra antes da primeira linha de acordes da seção fica no primeiro compasso dela.
- Transposição: o tom do dia sobe ou desce os acordes pela diferença em semitons para o `tom`
  da cifra (sem `tom`, a Setlist pede a diferença direto). A grafia segue o tom de destino:
  bemóis em F, Bb, Eb, Ab, Db e Gb (e nos menores relativos, Dm, Gm, Cm, Fm, Bbm e Ebm),
  sustenidos nos outros. Baixo invertido (`D/F#`) transpõe junto.
- O mapa de tempo é um só: BPM e compasso fixos na música. Erro de formato diz a linha e o motivo.

## Requisitos

| ID | Requisito | Peso |
| --- | --- | --- |
| R1 | Tocar uma setlist de músicas (pastas de WAVs a 48 kHz) pelo ASIO, com os perfis de saída da spec 0002 | Obrigatório |
| R2 | Todas as chamadas ao motor saem de uma só linha (a linha de mensagens da JUCE); o callback de áudio não muda | Obrigatório |
| R3 | A tela nunca espera o áudio: estado por `get_stats` a cada 250 ms e eventos por `poll_event` | Obrigatório |
| R4 | Parar exige segurar 1 s; tocar, próxima e anterior não pedem confirmação | Obrigatório |
| R5 | Nada de diálogo ou pop-up com a música tocando; avisos vão para a faixa de estado | Obrigatório |
| R6 | Contador de falhas sempre visível; muda de cor na primeira falha e mostra o horário dela | Obrigatório |
| R7 | Faixa de cifra: acorde atual destacado, os próximos depois dele, e o próximo aparece pelo menos 1 compasso antes; tom do dia transpõe | Obrigatório |
| R8 | Arquivo de cifra lido e gravado no formato acima, com erro por linha | Obrigatório |
| R9 | Mix por música salva e reaplicada; mudo e solo | Obrigatório |
| R10 | Atalhos em qualquer tela, mesmo com um botão focado, menos digitando num campo: espaço toca e pausa na hora (pedido do Fabiano em 13/12/2026; pausar guarda a posição), → e Page Down próxima, ← e Page Up anterior | Obrigatório |
| R11 | A tela não apaga nem o Windows dorme com a música tocando | Obrigatório |
| R12 | Setlists, mix, tom do dia e ajustes de saída persistem entre aberturas do app | Obrigatório |
| R15 | Travar mix desliga faders, mudos e solos do Mixer e os mudos rápidos do Palco | Obrigatório |
| R16 | "Gerar músicas de teste" cria N músicas sintéticas de M minutos numa pasta e as põe numa setlist nova, sem travar a tela | Desejável |
| R17 | Fim da música: com transição "parar" o transporte para e a próxima fica escolhida, na posição 0; com "seguir" a próxima entra com corte seco (spec 0002, R2) | Obrigatório |
| R18 | WAV em 44,1 kHz (ou outra taxa de 22,05 a 192 kHz) é convertido para 48 kHz na importação, com qualidade de estúdio, sem mudar o arquivo original | Obrigatório |
| R19 | BPM, início do 1º compasso e compasso detectados no stem de click; tom detectado nos stems tonais (sem click, guia e bateria); nome da pasta ou dos arquivos ("72 BPM", "Tom G") como reserva. Palco e Setlist mostram a cifra e, sem ela, o detectado. Nunca roda com a música tocando | Obrigatório |
| R20 | Montagem toca a música atual a partir de qualquer ponto, com a posição em milissegundos, clique na linha do tempo (R23) e passos de 1 compasso (os de 5 s e a barra saíram a pedido do Fabiano em 13/12/2026) | Obrigatório |
| R21 | "Marcar seção aqui" começa uma seção no compasso mais perto do instante ouvido (posição menos a latência de saída do driver); "1º compasso aqui" acerta o início | Obrigatório |
| R22 | Nova linha de compassos pode repetir os acordes da linha anterior, e um compasso novo pode repetir o anterior | Obrigatório |
| R23 | Montagem mostra a linha do tempo da música: forma de onda da banda, grade de compassos (e de tempos com zoom) pela cifra ou, sem ela, pelo detectado, seções da cifra, o compasso atual destacado e o cursor do que se ouve; zoom de 2 s até a música toda; a onda é lida dos WAVs uma vez, nunca com a música tocando (pedido do Fabiano em 13/12/2026) | Obrigatório |
| R24 | Palco (pedido do Fabiano em 13/12/2026: "a cifra está muito grande"): a cifra fica num painel com abas Cifras, Vídeo e Lyrics que expande e recolhe. Expandido, ocupa no máximo 200 px de altura; recolhido, no máximo 56 px, e ainda mostra o acorde atual e o próximo numa linha. Cifras é a faixa da R7; Lyrics mostra a linha da letra atual e a próxima; Vídeo fica reservado (issue #13). Aba e expandido/recolhido persistem | Obrigatório |
| R25 | Palco: as seções viram uma linha do tempo que anda com a música (estilo Playback): o agora fica parado a 20% da largura, a janela mostra 16 compassos à frente, cada seção é um bloco com o nome e o número de compassos, a grade marca cada compasso (com o número a cada 4) e a seção atual fica destacada; uma faixa fina em cima mostra a música inteira com o cursor | Obrigatório |
| R26 | Montagem: o rascunho (renomear, acordes, letra, seções) continua igual depois de trocar de tela ou de música e voltar, até "Salvar" ou "Descartar"; sair da Montagem com alterações não salvas mostra um aviso com "Salvar", "Sair sem salvar" (o rascunho fica guardado) e "Continuar editando"; renomear uma seção que repete outra, ou que é repetida, não perde os acordes de nenhuma delas (pedido do Fabiano em 13/12/2026) | Obrigatório |
| R27 | Montagem: cada linha de compassos tem um botão que a tira, com a letra dela, enquanto a seção tiver mais de uma linha | Obrigatório |
| R28 | Montagem: clicar na linha do tempo, ou voltar e avançar 1 compasso, seleciona na Estrutura a seção daquele compasso e destaca o compasso na grade; ao contrário, clicar numa seção da Estrutura leva o cursor da linha do tempo ao 1º compasso dela (tocando, continua tocando dali) e destaca esse compasso (pedido do Fabiano em 13/12/2026) | Obrigatório |
| R32 | Montagem: tocando, a Estrutura acompanha a música: ao passar para outra seção, ela fica selecionada e o compasso que se ouve fica destacado na grade, rolando só quando ele sai da vista. Não acompanha enquanto a pessoa digita num campo da área de compassos (letra, acorde ou nome), para não trocar a seção que ela edita; no painel de letras (spec 0009, R10) acompanha mesmo digitando (pedido do Fabiano em 13/12/2026) | Obrigatório |
| R29 | Montagem: o controle de reprodução tem, nesta ordem, voltar 1 compasso, tocar, pausar e avançar 1 compasso; os botões "-1 compasso" e "+1 compasso" saem | Obrigatório |
| R30 | Montagem: "Abrir" e "Colar" viram um botão "Gerar cifras" com o menu "Do arquivo", "Colar do site" e "Gerar com IA" (acordes pelo áudio, spec 0008); a opção indisponível fica desligada com o motivo | Obrigatório |
| R31 | Montagem: seções de mesmo nome (sem diferença de maiúsculas, acentos, espaços e hífen; spec 0009, R3) recebem os acordes umas das outras: trocar um compasso numa seção preenche o mesmo compasso nas outras de mesmo nome onde ele está vazio; trocar na primeira seção do nome (o modelo) muda também onde ele ainda está igual ao de antes; trocar numa das outras é edição separada e não mexe nas demais. Uma seção marcada com nome que já tem acordes nasce com eles. "Copiar para as outras" copia a seção inteira (só acordes) para as de mesmo nome | Obrigatório |
| R33 | MP3 (camada III, mono ou estéreo, de 22,05 a 48 kHz, taxa de bits constante ou variável) na pasta da música é importado como os WAVs: vira um WAV de 48 kHz uma vez, na importação, sem mudar o original, sem corte acima de 0 dBFS e, quando tem a marca Info/LAME, alinhado amostra a amostra com os outros stems; extensão `.mp3` sem diferença de maiúsculas; um MP3 com o mesmo nome de um WAV da pasta fica de fora (vale o WAV) (pedido do Fabiano em 13/12/2026: "muitos stems são assim") | Obrigatório |
| R34 | Mixer: medidor de nível em cada stem (depois do fader e da soma em mono) e na saída de cada bus (depois do ganho do perfil, antes do limite a ±1), com barra de RMS, traço de pico e o pico em dBFS escrito; escala de -60 a +6 dBFS, verde até -18, amarelo até -6, vermelho acima; a saída que passa de 0 dBFS mostra CORTE até a pessoa tocar nela. O motor calcula no callback (pico com queda de 20 dB/s, RMS de 300 ms) e publica por `pv_engine_get_levels` (pedido do Fabiano em 14/12/2026, para achar por que os stems soam baixos) | Obrigatório |
| R35 | Mixer: knob de ganho de entrada em cada stem, de -12 a +24 dB em passos de 0,5 dB, somado ao fader (ganho efetivo = ganho de entrada + fader); arrastar para cima ou para baixo muda, a roda do mouse muda 0,5 dB, dois toques voltam a 0 dB; salvo com a mix da música (`trimDb`; mix antiga sem o campo vale 0) e desligado com a mix travada (pedido do Fabiano em 14/12/2026) | Obrigatório |
| R36 | Mixer: quando as faixas não cabem na largura, uma barra de rolagem horizontal fica sempre visível embaixo e pode ser arrastada; a roda do mouse fora de um knob rola para os lados (no knob, muda o ganho) (pedido do Fabiano em 14/12/2026: com muitos stems as faixas ficavam cortadas) | Obrigatório |
| R37 | Montagem: o botão "Fim aqui" (dica "Fim da música aqui") marca o fim no ponto do cursor; a música passa a acabar ali (transição parar ou seguir do R17, pré-carga da próxima 12 s antes, tempo total, Palco e Setlist), o trecho depois aparece apagado na linha do tempo e não toca; o fim pode ser movido, e o botão de desfazer ao lado ("Tirar o fim") volta ao fim dos arquivos. Nenhum arquivo muda; o fim é salvo com a música e vale na próxima vez que ela for carregada (pedido do Fabiano em 14/12/2026: multitrack baixada com mais de 20 min gravados depois do fim) | Obrigatório |
| R13 | Sem a DLL ou sem aparelho, o app abre em modo de demonstração (motor falso), com a faixa de estado dizendo isso | Desejável |
| R14 | Tudo funciona sem internet: nenhuma fonte, ícone ou pacote buscado da rede (fonte do sistema, ícones embutidos) | Obrigatório |

## Design

- **Ponte (`app/native`):** biblioteca `playvs_bridge` (DLL no Windows) com API em C
  (`app/native/include/playvs/bridge.h`). Funções simples com números e textos; respostas
  estruturadas em JSON (aparelhos, estatísticas, eventos, informações da música), liberadas com
  `pvb_free`. Cada chamada é levada para a linha do cliente do motor e espera a resposta ali.
  O Dart faz essas chamadas num isolate de trabalho, nunca no isolate da tela, porque abrir ou
  fechar o ASIO pode levar segundos.
- **Estado sem espera:** a linha do cliente lê `get_stats` e esvazia `poll_event` a cada 50 ms
  e guarda o resultado num cache com trava curta. `pvb_stats_json` e `pvb_poll_events_json`
  leem só esse cache, então a tela lê o estado direto, sem esperar a linha do cliente.
- **Linha do cliente:** no app, a linha de mensagens da JUCE, criada pela camada de dispositivo
  (`engine/device-juce/juce_message_thread`). Nos testes da ponte, uma linha comum com um aparelho
  falso. As duas implementam o mesmo "executor".
- **Música atual, anterior e próxima:** o app guarda a setlist; o motor recebe só o trecho que
  toca em seguida. Escolher a música `i` com o transporte parado chama `set_playlist` com `i` e
  as seguintes enquanto a transição for "seguir" (até a primeira "parar", inclusive), sem
  repetição; isso zera a posição. O índice do app é `i + song_index` das estatísticas. Parado,
  "anterior" escolhe `i-1` se a posição for menor que 3 s, senão volta ao começo de `i`; tocando,
  "anterior" não faz nada (voltar exige parar). "Próxima" tocando usa `next_song` (corte no
  primeiro buffer pronto, spec 0002); parada, escolhe `i+1`. Quando a lista do motor termina
  (SONG_ENDED da última e transporte parado), o app escolhe a música seguinte.
- **Medidores (R34):** no fim de cada bloco o callback atualiza, por stem e por bus, o pico
  (maior entre o pico do bloco e o anterior com queda de 20 dB/s) e o RMS (média exponencial dos
  quadrados, 300 ms), sem alocar nem travar, e publica num seqlock, como as estatísticas. Os
  acumulados do stem são somados no mesmo laço da mixagem, sem mudar a ordem da soma. A ponte lê
  `pv_engine_get_levels` a cada 50 ms junto com `get_stats` e guarda o JSON no cache
  (`pvb_levels_json`); o Mixer lê o cache a cada 50 ms e só mostra os níveis quando a música do
  motor é a que está na tela. O motor não normaliza nem atenua nada: com fader e perfil em 0 dB,
  a amostra do arquivo sai igual (stem estéreo vira (E+D)/2, spec 0002).
- **Mix:** ganho efetivo = ganho de entrada (knob, R35) + fader, ou -120 dB com mudo, ou com solo em outro stem da banda.
  Antes de cada `set_playlist`, o app grava a mix de cada música no `gainDb` do manifesto dela,
  então a música já começa com a mix certa. Mexer na mix tocando manda `set_stem_gain` com
  `PV_NOW` para a música atual (rampa de 64 amostras do motor).
- **Cifra na tela:** a posição vem de `song_position_sample`; tempo de cada acorde = `inicio` +
  tempos × 60/BPM, calculado no Dart, fora do callback. A tela interpola entre leituras com o
  relógio de quadros para andar liso, e corrige a cada leitura.
- **Dados do app:** `%APPDATA%/playvs/app.json`, com `"format": 1` (setlists, músicas, tom do
  dia, mix, ajustes de saída), gravado num arquivo temporário e renomeado, com a versão anterior
  guardada em `app.json.bak` e a cifra em `<pasta da música>/playvs.cifra.txt`. A importação grava o manifesto da
  spec 0002 em `<pasta da música>/playvs-manifest.json` (nome próprio para não sobrescrever o
  `poc-manifest.json` do gerador): papel pelo nome do arquivo (click, guia/guide, demais pelo
  nome), click e guia no bus de click. Limites do motor: até 64 stems por música, 48 kHz.
- **Conversão de taxa (R18):** na importação, cada WAV fora de 48 kHz vira um WAV float de 32
  bits a 48 kHz em `<pasta da música>/playvs-48k/`, e o manifesto aponta para ele. O original não
  muda. Conversor próprio na ponte, sem JUCE: razão racional L/M (44,1 → 48 kHz é 160/147),
  filtro sinc com janela de Kaiser (atenuação de 100 dB, corte em 95,2% da menor das duas
  metades de taxa, ou seja 21 kHz para 44,1 kHz), sem atraso (o quadro 0 da saída é o instante 0
  da entrada) e comprimento `round(quadros × 48000 / taxa)`. Assim todos os stems da música
  continuam alinhados entre si. A conversão roda em até 4 linhas próprias, fora da linha do
  cliente, com progresso na Setlist. Arquivo já convertido e mais novo que o original é
  reaproveitado. Float de 32 bits evita corte em picos entre amostras.
- **Fim da música (R37):** o manifesto ganha o campo opcional `endSample` (quadro a 48 kHz, maior
  que 0); sem ele, vale o fim do stem mais curto, como antes, então manifestos antigos seguem
  iguais e o `format` continua 0 (o manifesto da prova de conceito é descartável, spec 0002). O
  motor lê o campo fora do callback e usa `min(endSample, stem mais curto)` como duração da música:
  a linha de disco não lê além dele, o callback toca silêncio depois e manda `SONG_ENDED` no
  quadro do fim, e a pré-carga da próxima conta a partir dele. `endSample` zero, negativo ou não
  inteiro é erro do manifesto (`PV_ERR_FORMAT`); maior que o stem mais curto fica limitado a ele. Na Montagem o fim vale para o próximo carregamento (o
  `set_playlist_at` só roda parado); a onda continua mostrando o trecho depois, mais escuro, para
  o fim poder ser movido.
- **MP3 (R33):** a importação lista `.mp3` junto com `.wav` e manda todo MP3 para a mesma
  conversão do R18, que grava `<pasta da música>/playvs-48k/<nome>.mp3.wav` (o `.wav` no fim evita
  colidir com um `baixo.wav` ao lado de um `baixo.mp3`). O id do stem e o papel saem do nome do
  original (`baixo.mp3` → `baixo`). Se a pasta tem `baixo.wav` e `baixo.mp3` (nome igual sem
  diferença de maiúsculas), é o mesmo stem em dois formatos: entra o WAV e o MP3 aparece nos
  problemas da importação com o motivo, para não tocar o baixo em dobro. Decodificador: dr_mp3
  (um só cabeçalho, domínio público ou MIT-0, fixo no commit `dfbebc3` de 27/11/2026 no CMake,
  que já lê a marca), só na ponte, numa unidade de compilação à parte, com saída em float
  (`DR_MP3_FLOAT_OUTPUT`: sem ela o pico acima de 0 dBFS seria cortado em 16 bits); nada de JUCE
  e nada no motor. Com a marca Info/LAME (o LAME e a maioria dos programas a gravam), ele tira o
  atraso e o enchimento do codificador: o quadro 0 do convertido é o quadro 0 da música e o
  comprimento é o do original. Sem a marca não há como saber o atraso do codificador: o áudio
  entra como os quadros estão, atrasado em 1105 amostras (23 ms) quando veio do LAME (576 do
  codificador + 529 do decodificador), e a importação não avisa. MP3 a 48 kHz só é decodificado,
  sem filtro; em outra taxa de 22,05 a 48 kHz (22,05, 24, 32, 44,1) passa pelo conversor do R18;
  abaixo de 22,05 kHz é recusado como o WAV. A contagem de quadros vem da marca ou dos cabeçalhos
  dos quadros, sem decodificar o áudio.
- **Posição na Montagem (R20):** `pv_engine_set_playlist_at(..., start_sample)` (e
  `pvb_set_playlist_at`) é o `set_playlist` com a primeira música começando em `start_sample`:
  na linha do cliente, com o transporte parado, os leitores posicionam e os buffers enchem a
  partir dali antes de publicar a lista, como já era com o começo. O callback não muda: só lê a
  posição inicial da lista ao adotá-la. Posição fora da primeira música é `PV_ERR_INVALID_ARG`.
  Arrastar a barra junta os pedidos e manda só o último.
- **Marcação (R21):** o compasso é `round((t - inicio) / (tempos por compasso × 60/BPM))`, com
  `t` = posição − latência de saída informada pelo driver (parado, a posição). No meio de uma
  seção, ela é cortada ali e o resto vai para a seção nova; depois do fim da cifra, entram
  compassos vazios até ali (na última seção, se for simples, ou numa "Instrumental") e a nova
  ganha 4. Dentro de uma seção que se repete (×2 ou reaproveitada) a marcação é recusada com o
  motivo, porque cortar mudaria a outra. Sem cifra, a primeira marca cria uma com o detectado.
- **Linha do tempo (R23):** a onda é o pico absoluto de cada stem da banda (sem click e guia; sem
  banda, todos menos o click) a cada 10 ms, somado entre stems como potência e normalizado pelo
  maior; desenhada pela raiz, para as partes baixas aparecerem. É lida num isolate, só com a
  música parada (tocar cancela, como a detecção), e guardada em `<pasta da música>/playvs-onda.bin`
  com a assinatura dos WAVs (nome, tamanho e data): stem trocado refaz a onda. Abre mostrando
  30 s; roda do mouse e botões dão zoom (2 s até a música toda), arrastar ou Shift + roda andam, e
  a linha segue o cursor até a pessoa arrastar. Clique vai ao ponto pela mesma `seekCurrent`
  (R20). A grade começa no início do 1º compasso; antes dele fica sombreado. O cursor e o
  compasso destacado usam o instante ouvido (R21), o mesmo que a marcação.
- **Detecção (R19):** num isolate do Dart, com a música parada (começar a tocar cancela, e a
  análise volta depois). Click: pico por milissegundo, batida onde o pico cruza 25% do nível das
  batidas, reta de mínimos quadrados `batida = início + n × período` sem as que fogem mais de
  25 ms (BPM arredondado a 0,01; "varia" se o resto passa de 4 ms). Compasso: o acento (volume ou
  timbre) que se repete a cada N batidas; sem acento claro, 4/4 a partir da primeira. Tom: soma
  dos stems tonais (até 10, até 6 min) reduzida a 12 kHz, croma por FFT de 8192 pontos entre 55 Hz
  e 2 kHz, comparado com os perfis de Krumhansl-Kessler das 24 tonalidades. O resultado fica em
  `analysis` de cada música no `app.json`, com a versão do algoritmo.
- **Tela acesa:** `SetThreadExecutionState(ES_CONTINUOUS | ES_DISPLAY_REQUIRED |
  ES_SYSTEM_REQUIRED)` enquanto toca, pela ponte.
- **Distribuição:** o CI compila a ponte (a JUCE entra só pela `engine/device-juce`, ligada à
  DLL, com ASIO), o app Flutter para Windows e publica um
  .zip como artefato de cada execução.

## Erros e casos-limite

| Situação | O que o app faz |
| --- | --- |
| DLL não carrega | Modo de demonstração, faixa de estado âmbar "Sem motor: demonstração" |
| Aparelho não abre | Faixa vermelha com a mensagem do driver; Saídas mostra o erro; nada de diálogo |
| Interface desconectada tocando | Evento DEVICE_LOST: faixa vermelha "Interface desconectada", transporte parado |
| WAV fora de 48 kHz, faltando ou corrompido | Música marcada com o erro no Setlist; o Palco pula para a próxima pronta ao montar a lista |
| Cifra com erro | Montagem mostra a linha e o motivo; o Palco mostra a faixa vazia "Sem cifra" |
| Música sem cifra | Faixa de cifra mostra "Sem cifra" e a barra de seções some |
| Disco ou pasta da música sumiu depois da importação | `set_playlist` falha com ERROR e o nome do arquivo; a música fica marcada no Setlist e o transporte não toca |
| `app.json` corrompido | Lê o `app.json.bak`; se também falhar, abre vazio e guarda o corrompido como `app.json.corrompido` |
| Interface volta depois de solta | Faixa diz "Interface desconectada: reabra em Saídas"; reabrir mantém a música escolhida, na posição 0 |
| Disco cheio ou pasta sem permissão na conversão | A música não entra; a Setlist mostra o arquivo e o motivo; o original fica intacto e o convertido pela metade é apagado |
| MP3 corrompido, sem áudio ou truncado | O arquivo fica de fora com o nome e o motivo na Setlist; um MP3 com marca Info/LAME que acaba antes do que ela promete falha na conversão sem deixar arquivo pela metade; sem a marca, um MP3 cortado entra mais curto, sem aviso; os outros stems entram |
| WAV ilegível para a onda | A linha do tempo diz "Sem forma de onda" com o motivo; grade, seções, clique e passos continuam |
| Fim marcado depois do fim dos arquivos (stem trocado por um mais curto) | Vale o fim dos arquivos; a Montagem mostra "Fim depois do áudio: usando o fim dos arquivos" |
| Disco lento | Contador de falhas sobe, faixa mostra DISK_UNDERRUN com o stem; a música segue |

## Critérios de aceite

- A1 (R1, R2): teste C++ da ponte com aparelho falso: abrir, montar a lista com 2 músicas,
  tocar, avançar e fechar; o aparelho falso recebe áudio e todas as chamadas ao motor
  acontecem na mesma linha (conferido pelo id da linha).
- A2 (R3): teste C++: `pvb_stats_json` e `pvb_poll_events_json` devolvem JSON válido com os
  campos de `pv_stats` e os eventos na ordem.
- A3 (R4, R10, R17): teste de widget: toque curto em parar não manda comando; segurar 1 s manda
  `stop`; espaço pausa na hora e toca de novo da mesma posição, mesmo com um botão ou item
  focado, e não age digitando num campo; →, Page Down, ← e Page Up mandam os comandos certos; com
  transições "parar" e "seguir", o trecho mandado ao `set_playlist` e o índice mostrado estão
  certos, e no fim da lista a música seguinte fica escolhida.
- A4 (R5, R6): teste de widget com motor falso que injeta DEVICE_LOST e DISK_UNDERRUN tocando:
  nenhum diálogo, a faixa de estado muda em até 1 s e o contador mostra o horário da primeira
  falha.
- A5 (R7): teste de widget: motor falso avançando; o acorde destacado muda no tempo certo, o
  próximo aparece pelo menos 1 compasso antes e com tom do dia +2 o D aparece como E.
- A6 (R8): testes do leitor: o exemplo acima vira as seções certas (com repetição e seção
  reaproveitada), tempos por acorde, letra presa ao compasso; ler, gravar e ler de novo dá o
  mesmo; erros dizem a linha.
- A7 (R9, R15): teste: mudo, solo (só na banda) e fader viram os ganhos certos; o manifesto
  gravado leva a mix; a mix volta ao reabrir a música; com a mix travada, os controles não mandam
  comando.
- A8 (R12): teste: salvar e reabrir o `app.json` mantém setlists, tom, mix e saída; com o
  `app.json` corrompido, o app lê o `.bak`.
- A9 (R13): teste de widget: sem ponte, o app abre com "Sem motor: demonstração".
- A10 (R1, R11, R14; R2 e R3 de novo no hardware): no notebook com a UMC202HD, sem internet, tocar uma setlist de 3 músicas
  de teste por 15 min com o app aberto: zero falhas no contador e no teste de retorno, e a tela
  não apaga. (Hardware, depois.)
- A12 (R14): o `pubspec.yaml` não usa `google_fonts` nem pacote de rede; o app usa a fonte do
  sistema (conferido por teste que lê o `pubspec.yaml`).
- A13 (R16): teste C++ da ponte: gerar 1 música de 2 s numa pasta temporária, com progresso, e a
  música abre no motor.
- A14 (R18): testes C++ do conversor: 44,1 → 48 kHz com seno de 1 kHz e de 10 kHz, erro contra o
  seno ideal a 48 kHz abaixo de -90 dBFS fora das bordas; seno de 19 kHz com ganho entre -0,1 e
  +0,1 dB; comprimento igual a `round(n × 48000 / 44100)`; DC continua DC; estéreo sem mistura
  entre canais; 96 → 48 kHz atenua um seno de 30 kHz em mais de 90 dB; taxa sem razão simples
  (ex.: 47999 Hz) é recusada com o motivo. Teste do app: a importação de uma pasta com WAV de
  44,1 kHz grava o manifesto apontando para `playvs-48k/`.
- A11: o CI compila o app para Windows e publica o .zip.
- A15 (R20): teste C++ do motor: `set_playlist_at` em 5 s + 123 amostras toca amostra por amostra o
  arquivo dali em diante (stem mais curto em silêncio), a próxima música começa do zero, com
  blocos de 64 e 256, sem DISK_UNDERRUN; posição negativa ou no fim é recusada; tocando, recusa.
  Teste da ponte: a posição aparece nas estatísticas.
- A16 (R19): testes do app com WAVs sintéticos: click a 72 BPM em 4/4 (acento de volume) começando
  em 1,25 s dá 72 BPM, início a ±2 ms e 4/4; click a 128,5 BPM em 3/4 com acento só de timbre,
  float estéreo, começando no 2º tempo, dá 128,5 ±0,01, 3/4 e o primeiro tempo forte; acordes
  G C D G dão G e Em Am B7 Em dão Em; o nome "Tom A" vale mais que o áudio; músicas sem análise
  são analisadas sozinhas e nunca tocando; Palco e Setlist mostram o detectado sem cifra.
- A17 (R20): teste: parado, a posição remonta a lista em `48000 × s`; tocando, manda stop,
  `set_playlist_at` e play; fora da música fica no limite.
- A18 (R21): testes: compasso mais perto do instante; corte no meio da seção com a letra na
  primeira parte; depois do fim completa com vazios; recusas (antes do 1º compasso, onde já começa
  seção, dentro de repetição) não mudam nada; teste de widget toca, marca "Pré-refrão" no
  compasso certo sem parar a música, grava e "Tocar desta seção" posiciona no início dela.
- A19 (R22): teste de widget: "Nova linha repetindo os acordes da anterior" e "mais um compasso
  com os acordes do anterior" gravam cópias soltas (sem `%`).
- A20 (R20, R23): testes: a onda de 2 stems da banda (PCM e float estéreo) tem 100 níveis por
  segundo, o pico no trecho alto e nada do click e da guia; o cache volta igual e é refeito quando
  um stem muda; tocando, a onda não é lida, e parada é lida uma vez só. Teste de widget: sem -5 s
  e +5 s; a linha abre com 30 s, a grade e as seções da cifra; +1 e -1 compasso vão ao começo do
  compasso e ele fica destacado; clicar no meio da linha leva a 15 s; zoom aproxima mantendo o
  cursor na tela e "ver tudo" mostra a música; sem cifra, a grade vem do detectado.

- A21 (R24): teste de widget: em 1366×768 e 1180×820, o painel expandido tem até 200 px e o
  recolhido até 56 px, sem overflow; recolhido mostra o acorde atual e o próximo; a aba Lyrics
  mostra a linha atual e a próxima; aba e recolhido continuam depois de trocar de tela e de
  salvar e reabrir o `app.json`.
- A22 (R25): teste: no tempo 0 a seção atual começa na linha do agora; depois de 1 compasso os
  blocos andaram para a esquerda exatamente a largura de 1 compasso; na contagem antes do 1º
  compasso o primeiro bloco fica à direita do agora; o bloco da seção atual fica destacado e
  mostra o nome e os compassos.

- A23 (R26): teste de widget: renomear uma seção, ir ao Palco e voltar mostra o nome novo e
  "alterações não salvas"; trocar de música e voltar também; "Descartar" volta ao arquivo. Ao
  sair com alterações aparece o aviso: "Continuar editando" fica na Montagem, "Salvar" grava e
  sai, "Sair sem salvar" sai e mantém o rascunho; sem alterações, não há aviso.
  Teste: renomear a segunda "Refrão" (que repete a primeira) a deixa com os acordes da primeira,
  e renomear a primeira passa os acordes para a seguinte; o arquivo gravado relê sem erro.
- A24 (R27): teste de widget: tirar a 2ª linha do Verso grava 1 linha e a letra dela some; com
  uma linha só, o botão não aparece.
- A25 (R28): teste de widget: clicar na linha do tempo no 6º compasso (Verso, 2º compasso dele)
  seleciona o Verso na Estrutura e destaca o compasso; avançar 1 compasso destaca o seguinte.
- A26 (R29): teste de widget: os botões aparecem na ordem voltar, tocar, pausar, avançar; tocar
  fica desligado tocando e pausar fica desligado parado; "-1 compasso" e "+1 compasso" não
  existem.
- A27 (R30): teste de widget: sem "Abrir" e "Colar" soltos; "Gerar cifras" abre as três opções;
  "Colar do site" e "Gerar com IA" ficam desligados tocando.
- A28 (R31): testes: com 3 "Refrão" vazios, escrever G no 1º compasso de um muda os outros;
  editar o 2º Refrão para Am e depois trocar o 1º para C deixa o 2º em Am e muda o 3º; "refrao"
  casa com "Refrão"; marcar "Refrão" pelo player nasce com os acordes; "Copiar para as outras"
  sobrescreve os acordes e mantém a letra.
- A29 (R28): teste de widget: com o aparelho aberto e parado, clicar no Verso na Estrutura leva
  a posição ao 1º compasso dele (18 s na cifra de teste) e destaca esse compasso; tocando, clicar
  no Refrão leva a 50 s e a música continua tocando.
- A30 (R32): teste de widget: tocando do começo, ao passar de 18 s a Estrutura seleciona o Verso e
  destaca o compasso ouvido; em 23 s destaca o 2º compasso do Verso; com o campo de letra em foco
  a seleção não muda ao passar para o Refrão, e volta a acompanhar quando o foco sai.
- A31 (R33): testes C++ da ponte com MP3 sintéticos do LAME (gerados por
  `app/native/tests/mp3/gerar_mp3.py`, embutidos num `.h`): um MP3 de 22050 quadros a 44,1 kHz
  estéreo lê 22050 quadros (sem atraso nem enchimento) e um de 12000 a 48 kHz mono lê 12000; o de
  44,1 kHz vira 24000 quadros a 48 kHz, com o pulso do quadro 11025 no quadro 12000 (±2) e pico
  acima de 1,05 (o original tem 1,2: sem corte em 0 dBFS), o seno de 1 kHz da esquerda com erro
  abaixo de -30 dBFS contra o seno ideal (fase certa) e a direita abaixo de -50 dBFS longe do
  pulso; o de 48 kHz tem o pulso no quadro 6000 (±1), acima de 1,05, e sai amostra por amostra
  igual ao decodificado (sem filtro); um de taxa variável a 24 kHz lê 12000 quadros e vira 24000
  com o pulso no quadro 12000 (±2); um de 48 kHz sem a marca tem o pulso em 6000 + 1105 (±2);
  bytes que não são MP3 e um MP3 cortado ao meio são recusados com o nome, sem deixar arquivo;
  `pvb_scan_folder` lista `BAIXO.MP3` como convertível com taxa, canais e quadros. Teste do app:
  a importação de uma pasta com `Click.MP3`, `Teclado.mp3`, `baixo.mp3` e `baixo.wav` converte
  `Click.MP3` e `Teclado.mp3` para `playvs-48k/<nome>.mp3.wav`, deixa `baixo.mp3` de fora com o
  motivo, os ids são `Click`, `Teclado` e `baixo`, os papéis `click`, `teclado` e `baixo`, o click
  vai para o bus de click e na segunda importação nada é convertido de novo.
- A32 (R34): teste do motor: com um seno de 1 kHz de pico -12 dBFS no click, -6 dBFS no baixo e
  -20 dBFS no teclado (estéreo igual nos dois lados), depois de 1 s tocando com blocos de 64 e
  256, o pico de cada stem e do bus de click fica a ±0,1 dB do arquivo, o RMS do baixo a ±0,2 dB
  de -9 dBFS e o pico da saída da banda é o do arquivo somado (-4,4 dBFS), igual ao medidor do
  bus. Fader em -12 dB baixa o pico do stem 12 dB; dois stems de 0,9 mostram o bus acima de 1,7
  com corte contado; parado 1 s, o pico cai 20 dB. Teste da ponte: tocando, `pvb_levels_json`
  traz a música atual com um par por stem e por bus; fechado, a lista vazia.
- A33 (R34): teste de widget: tocando a música 1, o Mixer mostra -20.0, -3.5 e -∞ nos stems
  conforme os níveis do motor, +2.0 e CORTE na saída da banda; o CORTE continua com o nível
  caindo e some ao tocar na saída; níveis de outra música da lista não aparecem.
- A34 (R35): teste do controlador: ganho de entrada 9,3 vira 9,5, com fader -3 o ganho efetivo é
  6,5; 40 e -40 ficam em +24 e -12; o valor volta igual do JSON e mix sem `trimDb` vale 0; com a
  mix travada não muda. Teste de widget: tocando, arrastar o knob do baixo 60 px para cima sobe
  de 10 a 15 dB e manda `set_stem_gain` com o novo ganho efetivo; dois toques voltam a 0 dB.
- A35 (R36): teste de widget a 1366x768 com 16 stems na banda: a barra aparece, a roda do mouse
  sobre uma faixa rola 300 px para o lado, sobre um knob muda o ganho em 0,5 dB sem rolar, e no
  fim da rolagem o fader do último stem pode ser tocado.
- A36 (R37): teste do motor: música de 10 s com `endSample` = 240000 (5 s), transição parar:
  `SONG_ENDED` chega no quadro 240000, nada depois dele soa e a linha de disco não lê além de
  5 s mais um bloco; com "seguir", a próxima entra no quadro 240000; `endSample` 0 ou negativo dá
  `PV_ERR_FORMAT` e 20 s toca os 10 s; manifesto sem o campo toca
  os 10 s.
- A37 (R37): teste de widget: na Montagem, com o cursor em 4:58, "Fim aqui" grava
  `endSample` = 14304000 no manifesto, o tempo total vira 4:58.000 e o trecho depois fica apagado;
  "Tirar o fim" remove o campo e o total volta a 29:58.650; o Palco mostra o total novo.

## Plano de teste

A1, A2 e A15 no CTest (CI comum, mais TSan e RTSan). A3 a A9, A16 a A28, A33 a A35 e A37 no `flutter test` (CI Linux); A31 nos dois; A32 e A36 no CTest. A11 no CI
Windows. A10 no notebook do Fabiano, quando o hardware voltar.

## Riscos

- A JUCE dentro de uma DLL carregada pelo Flutter, com a própria linha de mensagens: se o ASIO
  não gostar, a saída é um processo separado de áudio (o `playvs-poc` como servidor).
- Um app Flutter aberto pode pesar no notebook: o A10 mede isso junto com o motor.
