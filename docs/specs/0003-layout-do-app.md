# 0003 – Layout do app: telas, fluxos e regras de palco

Status: Rascunho
Fase: 3 (escrita antes, durante a espera do Portão 1; nenhuma tela é construída antes dele)
Relacionadas: ADR-001 (stack), ADR-003 (build do iPad), spec 0002 (motor), issue #13 (vídeo
sincronizado), documentos "Arquitetura técnica do app de playback de multitracks" e
"Planejamento de desenvolvimento do app de playback"

Protótipo visual das cinco telas (rascunho, não é código do app):
https://claude.ai/artifact/LCcBayRchD7rPoHxr1eSBB

## Objetivo

Definir onde cada coisa fica nas telas do playvs e as regras que a tela de palco segue, para a
fase 3 construir a interface Flutter sem redesenhar depois. O usuário é quem opera o playback
num culto ou show: muitas vezes também toca, olha a tela de relance e usa pedal. A tela precisa
ser lida a 1 m de distância, com luz baixa, e não pode atrapalhar o som em nenhuma hipótese.

## Fora do escopo

- Código Flutter e a ponte FFI (contrato da ponte é outra spec da fase 3).
- Tema visual final (cores exatas, ícones, marca). O protótipo usa um tema escuro provisório.
- Telas de conta, nuvem, loja, equipe e controle remoto por outro aparelho (depois da v1).
- Edição de cues MIDI e do mapa de tempo dentro do app (vêm prontos no `.playvs`).
- Vídeo sincronizado: aqui só se reserva o espaço na tela; o comportamento depende da medição e
  da spec própria pedidas na issue #13.
- Android, Mac e celular (tela pequena).

## Plataformas e tamanhos

Um só layout para Windows e iPad, sempre na horizontal. O ADR-003 decide só como o app de teste
do iPad é compilado; ele não muda o layout, porque nas duas rotas as telas de produto são Flutter
na fase 3.

| Aparelho | Área de referência | Entrada |
| --- | --- | --- |
| Notebook Windows | 1366×768 (mínimo), até 1920×1080 | Mouse, teclado, pedal MIDI; toque se a tela tiver |
| iPad na horizontal | 1180×820 pt (iPad 10.ª geração) até 1366×1024 pt (iPad Pro 13") | Toque, pedal MIDI |

O protótipo foi desenhado em 1280×800, no meio da faixa.

## Telas

A barra de cima é igual em todas: nome do app, abas (Palco, Mixer, Setlist, Saídas) e a faixa de
estado (aparelho, driver, buffer, taxa, contador de falhas, CPU, disco, pedal e relógio).

1. **Palco:** a tela do show. Setlist à esquerda com a música atual e a próxima marcada (pronta
   ou não, e a transição). No centro, nome da música, tom, BPM, compasso, tempo decorrido e
   restante (tamanho moderado, na linha do tom), a faixa de cifra e a barra de seções com o
   cursor. A faixa de cifra anda com a música: cada acorde ocupa o seu número de tempos, o
   atual fica destacado sobre a linha do agora e o próximo aparece logo depois, com quantos
   tempos faltam para ele; toque numa seção salta no
   próximo compasso, segurar faz loop. À direita, a prévia do vídeo/letra (quando houver) e
   mudos rápidos de click, guia e dois stems escolhidos. Embaixo, o transporte: anterior,
   parar (segurar 1 s), tocar/pausar (o maior botão) e próxima.
2. **Mixer:** uma faixa por stem com fader, valor em dB, mudo e solo, agrupadas pelo bus (click
   e guia de um lado, banda do outro) e medidores das saídas físicas. A mix é salva por música.
   "Travar mix no show" impede mexer por engano durante a música.
3. **Setlist:** lista de setlists à esquerda; no centro a tabela da setlist (ordem, tom do dia,
   BPM, transição para a próxima, duração, estado do cache e vídeo). À direita, o "Antes do
   show": cache WAV pronto, arquivos faltando, perfil de saída, teste de canais, modo avião e
   tela de vídeo. O botão "Entrar no modo palco" leva à tela Palco.
4. **Saídas:** aparelho, driver, taxa, buffer, latência medida pelo cabo e canais liberados;
   perfil de saída com a matriz bus → saída física e o teste de tom por canal; ajustes do vídeo;
   saúde do show (falhas, CPU, disco, memória) e exportar o log.

5. **Montagem da música:** abre pela Setlist ou pela biblioteca. À esquerda, a estrutura: a
   sequência das seções (Intro, Verso 1, Refrão...), com o número de compassos e repetições,
   para arrastar e reordenar. No centro, a seção escolhida como uma grade de compassos, com os
   acordes de cada compasso (dividido em tempos quando há mais de um acorde) e a linha da letra
   embaixo, presa ao compasso onde começa. À direita, o upload de cifra e letra, o botão de
   detecção por IA (desligado, issue #15) e a prévia de como fica no Palco. Seção que repete usa
   os acordes e a letra da primeira, a não ser que seja editada.

A biblioteca de músicas (importar, analisar LUFS, gerar cache) abre a partir do Setlist e terá
rascunho próprio depois que o formato `.playvs` v1 estiver aprovado na fase 2.

## Requisitos

| ID | Requisito | Peso |
| --- | --- | --- |
| R1 | Na tela Palco, música atual, tempo restante, seção atual e estado do transporte cabem sem rolagem em 1180×820 e em 1366×768 | Obrigatório |
| R2 | Alvos de toque de pelo menos 44×44 pt; tocar/pausar com pelo menos 200×80 pt | Obrigatório |
| R3 | Parar exige segurar 1 s (ou duplo toque no pedal configurado); pausar, avançar e saltar de seção não pedem confirmação | Obrigatório |
| R4 | Nada de pop-up, diálogo modal ou som do app durante a música; avisos vão para a faixa de estado | Obrigatório |
| R5 | A faixa de estado mostra aparelho, falhas, CPU, disco e pedal em todas as telas, atualizada pelo menos a cada 1 s | Obrigatório |
| R6 | Contador de falhas de áudio sempre visível; muda de cor na primeira falha e guarda o horário | Obrigatório |
| R7 | Interface travada ou lenta não afeta o som: a tela só manda comandos por fila e lê eventos e estatísticas | Obrigatório |
| R8 | Tudo funciona sem internet | Obrigatório |
| R9 | Texto principal do Palco legível a 1 m: nome da música e acorde atual com pelo menos 32 pt e tempo com pelo menos 24 pt; contraste de pelo menos 4,5:1 | Obrigatório |
| R10 | Todas as ações do Palco têm atalho de teclado no Windows e podem ser mapeadas no pedal MIDI | Obrigatório |
| R11 | A tela Palco reserva o painel de vídeo/letra; sem vídeo na música, o painel mostra a próxima música | Desejável |
| R12 | O app não deixa a tela apagar nem bloquear enquanto o transporte está tocando | Obrigatório |
| R13 | Faixa de cifra no Palco: acorde atual, próximo e os seguintes, andando com a música; o próximo acorde aparece pelo menos 1 compasso antes de entrar | Obrigatório |
| R14 | Montagem da música: editar a sequência das seções, os acordes por compasso e tempo e a letra por seção, e carregar cifra e letra por upload | Obrigatório |

## Design

- **Onde roda:** toda a interface roda na linha de interface do Flutter. Ela chama a API do motor
  só pela ponte (linha do cliente), nunca dentro do callback de áudio. Estatísticas chegam por
  `get_stats` a cada 250 ms e eventos por `poll_event`; nenhuma ação da tela espera resposta do
  áudio para redesenhar.
- **Comandos da tela:** tocar, pausar, próxima, salto de seção e ganho viram comandos com carimbo
  em amostras. Salto de seção e loop caem no próximo compasso, calculado pelo mapa de tempo fora
  do callback.
- **Estado de palco:** a tela Palco não tem rolagem; o setlist à esquerda rola só se tiver mais
  músicas do que cabem, sempre mantendo a atual e a próxima visíveis.
- **Faixa de estado:** verde quando tudo está bem, âmbar para aviso (cache não pronto, pedal
  desconectado), vermelho para falha de áudio ou aparelho perdido. O texto diz o que houve; a cor
  nunca é o único sinal.
- **Cifra:** na v1 os acordes chegam por upload de um arquivo junto com a música (formato em
  aberto, ver perguntas). Eles vêm da música, cada um com `atSample` (início) no mapa de tempo, e a
  tela calcula a posição pelo `song_position_sample` das estatísticas, sem nada novo no callback.
  Com tom do dia diferente do original, a tela transpõe os nomes dos acordes. Guardar os acordes
  no `.playvs` muda o formato: entra na spec do formato v1 (fase 2), com o campo `format`.
- **Seções, acordes e letra no formato:** hoje o `song.json` da arquitetura tem só `sections`
  com início e fim em amostras. A montagem pede mais: a sequência (com repetições), os acordes
  por compasso e tempo e a letra por seção. Isso muda o formato `.playvs` (campo `format`) e
  entra na spec do formato v1 na fase 2. A tela converte compasso e tempo em amostras pelo mapa
  de tempo, fora do callback.
- **Vídeo (reservado):** a prévia fica no painel direito do Palco e a saída vai para uma segunda
  tela (HDMI). O vídeo segue o relógio de amostras do motor, nunca o contrário (issue #13).

## Erros e casos-limite

| Situação | O que a tela faz |
| --- | --- |
| Cabo USB da interface solto | Faixa de estado vermelha "Interface desconectada", transporte mostra parado na posição guardada; ao voltar, "Interface de volta" e o botão tocar fica disponível. Sem diálogo |
| Disco lento (DISK\_UNDERRUN) | Contador de falhas sobe e a faixa mostra o stem afetado; a música segue |
| Arquivo corrompido ou stem faltando | Aparece no "Antes do show" e na linha da música no Setlist; no Palco, a música fica marcada e a próxima só entra se estiver pronta |
| Aparelho sem energia (bateria do iPad ou notebook fora da tomada) | Nível de bateria na faixa de estado quando abaixo de 30% ou fora da tomada |
| Fone ou adaptador sai do iPad | Faixa vermelha "Saída perdida, pausado"; volta só com novo tocar (spec 0002, R13) |
| Volume do sistema do iPad muda no meio da música | Aviso na faixa de estado com o volume novo |
| Interface do app travada por 5 s | O som não falha; ao voltar, a tela redesenha pelo estado do motor |
| Toque acidental em parar | Nada acontece sem segurar 1 s |

## Critérios de aceite

- A1 (R1, R9): testes "golden" do Flutter da tela Palco em 1180×820 e 1366×768 mostram música,
  tempo, seção e transporte sem rolagem e com os tamanhos mínimos de fonte.
- A2 (R2): teste de widget mede todos os alvos tocáveis do Palco: nenhum abaixo de 44×44 pt e
  tocar/pausar com pelo menos 200×80 pt.
- A3 (R3): teste de widget: toque curto em parar não gera comando; segurar 1 s gera um comando
  `stop`.
- A4 (R4, R6): teste com motor falso que injeta DEVICE\_LOST, DISK\_UNDERRUN e LOOPBACK\_GLITCH
  durante a música: nenhum diálogo aparece, a faixa de estado muda em até 1 s e o contador mostra
  o horário da primeira falha.
- A5 (R5): teste de widget: a faixa de estado está presente em todas as telas.
- A6 (R7): no aparelho real, travar a linha de interface por 5 s com a música tocando: zero falhas
  no contador e no teste de retorno (critério de pronto da fase 3).
- A7 (R8): com Wi-Fi desligado, todos os fluxos de todas as telas funcionam.
- A8 (R10): teste de integração dispara cada ação do Palco por atalho de teclado e por mensagem
  MIDI simulada.
- A9 (R12): no iPad e no Windows, tocar 15 min sem tocar na tela: a tela não apaga.
- A10 (R11): teste de widget: música sem vídeo mostra a próxima música no painel.

- A11 (R13): teste de widget com motor falso avançando a posição: o acorde destacado muda na
  amostra do `atSample` com no máximo 1 quadro de atraso (16,7 ms), o próximo acorde aparece pelo
  menos 1 compasso antes, e com tom do dia +2 o acorde D aparece como E.

- A12 (R14): teste de widget: carregar um arquivo de exemplo com 8 seções, mover uma seção,
  dividir um compasso em dois acordes e editar uma linha de letra; salvar e reabrir mostra
  tudo igual, e a faixa de cifra do Palco segue a ordem nova.

## Plano de teste

A1, A2, A3, A4, A5, A8, A10, A11 e A12 rodam no CI (testes de widget e golden do Flutter, motor falso). A6,
A7 e A9 rodam no hardware no fim da fase 3.

## Riscos e alternativas

- **Tela de 768 px de altura:** é o caso mais apertado. Se não couber, a barra de seções perde a
  legenda antes de o tempo diminuir.
- **Vídeo no mesmo notebook:** no teste A1 da spec 0002, um vídeo tocando coincidiu com um buffer
  perdido. Se a medição da issue #13 confirmar, o vídeo pode precisar de outro aparelho, e o
  painel do Palco vira só a prévia de um vídeo remoto.
- **Alternativa descartada:** layouts diferentes para Windows e iPad. Dobra o trabalho de teste e
  confunde quem usa os dois.

## Perguntas abertas

1. iPad só na horizontal, ou também na vertical? A proposta é só horizontal na v1.
2. Quais dois stems ficam nos mudos rápidos do Palco: fixos (vozes e teclas) ou escolhidos por
   setlist?
3. Parar com segurar 1 s é suficiente, ou parar também deve exigir que a música esteja pausada?
4. Formato do arquivo de cifra. Decidido em 12/12/2026: na v1 os acordes chegam por upload de
   um arquivo junto com a música; detectar do áudio por IA fica para depois (issue #15). Falta
   escolher o formato: cifra comum (como ChordPro) não tem tempo, então o arquivo precisa dizer
   em que compasso e tempo cada acorde entra (por exemplo uma grade por compasso, alinhada ao
   mapa de tempo e às seções). Música sem cifra mostra a faixa vazia ou some com ela?
5. O vídeo de letra é por música (arquivo no `.playvs`) ou vem de outro programa, como o
   ProPresenter por MIDI? Depende da issue #13.
