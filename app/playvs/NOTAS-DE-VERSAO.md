# Notas de versão do PlayTracks

Da versão mais nova para a mais antiga. Cada item é escrito para quem usa o app no palco. O app
mostra este arquivo na janela de versão (clique no número da versão, na barra de cima).

## 0.24.3 – 01/01/2027
- iPad: depois de uma interrupção do áudio (ligação, Siri), o som volta sozinho quando ela termina; antes era preciso reabrir a interface em Saídas. Precisa ser testado no iPad: toque uma música, chame a Siri e veja se o som volta.

## 0.24.2 – 01/01/2027
- Guia sintética: agora ela também faz a contagem no início da música. No compasso logo antes da primeira seção a voz conta um número por tempo do click ("Um, Dois, Três, Quatro" em 4/4; "Um, Dois, Três" em 3/4), e o nome da primeira seção é falado no compasso anterior. Se só houver um compasso antes da música, o nome toma o lugar do "Um" ("Intro, Dois, Três, Quatro"). Músicas que começam direto no compasso 1 não têm espaço para a contagem, e o app avisa. Use "Refazer" para pegar a contagem em guias já criadas.
- Guia sintética: a contagem fala os quatro números, um por tempo, também em BPM alto (medido a 144 BPM). Os números são pedidos ao Google mais rápidos e sem exclamação, cada um começa no tempo e a cauda soa por cima do seguinte; só se nem assim couber (BPM muito alto) ela passa para meio tempo (Um no tempo 1, Dois no 3). Nada é cortado, e nomes de seção encurtados não sobem mais de tom. Use "Refazer".
- Seção "Contagem": se a primeira seção da música se chama Contagem, os números se espalham por ela com intervalo igual (um a cada 2 tempos quando tem 2 compassos ou mais), o último caindo um intervalo antes da seção seguinte, e a música passa a tocar a partir do "Início do 1º compasso", pulando o áudio que vem antes (nada é apagado). Na Montagem, o botão "Contagem aqui" cria a seção no ponto ouvido e já recua o Início do 1º compasso, sem mexer no ponto das outras seções; "Tirar Contagem" desfaz.
- Acordes pelo áudio: corrigido o caso de seções de mesmo nome (ex.: dois "Refrão" com compassos próprios) em que só a primeira recebia acordes e as outras ficavam vazias.
- Acordes pelo áudio: cada volta de uma seção repetida é ouvida separadamente. Se uma volta tem acordes realmente diferentes (ex.: último refrão um tom acima), ela ganha compassos próprios ("Refrão (2)") e mantém a letra; se são iguais, continua ligada à primeira. Pequenas variações não separam a volta.

## 0.24.0 – 01/01/2027
- Guia sintética: na Montagem, o botão "Guia sintética" cria uma guia falada pelas suas seções. Uma voz animada em português do Brasil diz o nome de cada seção (Intro, Verso, Refrão...) um compasso antes dela, seguindo as mudanças de BPM, para qualquer nome que você tenha dado. A voz vem do site (precisa de internet e de conta só na hora de gerar); sem isso o app usa a voz do aparelho. A guia sintética sai 6 dB mais alta que a fala original, sem distorcer. A voz padrão é a Aoede. A guia original não é apagada: você escolhe qual das duas toca. Se mudar as seções ou o BPM, o diálogo avisa que está desatualizada e "Refazer" troca a guia. Precisa ser testada no Windows e no iPad.
- Adicionar música: a biblioteca agora aparece em cartões compactos (com um quadro de capa no lugar da futura imagem do álbum). Música que já está na setlist fica desativada ("Na setlist"). Uma já baixada, mas fora da setlist, entra na hora sem baixar de novo.
- Downloads em segundo plano, até 4 ao mesmo tempo: dá para adicionar várias músicas e até fechar a janela. Cada música mostra a porcentagem e uma barra fina no próprio cartão ("Baixando... 42%"). Os downloads seguem mesmo se você der play numa música.
- Criar música: a barra de progresso agora é uma só, em porcentagem, e não volta a zero no meio.

## 0.23.18 – 31/12/2026
- Setlist: mudar o tom de uma música agora muda também o áudio. Depois de escolher o tom (de −6 a +6), o app prepara a versão no aparelho (mostra "preparando", com Cancelar) e no show toca o arquivo pronto. Voz e instrumentos mudam de tom; bateria, click, guia e pad ficam como estão. Se o tom não estiver preparado, o Palco avisa e não carrega a música: toque em "Preparar tom" na Setlist antes do show. Músicas que já estavam com tom mudado precisam ser preparadas uma vez.

## 0.23.17 – 31/12/2026
- Pad e Click: "Criar Track" não envia mais a track para a biblioteca da nuvem. Ela fica só neste aparelho, na setlist local (os pads continuam indo para a coleção de pads). Músicas de pad que já subiram antes ficam na nuvem até você apagá-las pelo site (lixeira).
- Pads da nuvem: aparece uma janela de progresso ("Baixando pads da nuvem: 3 de 12") que pode ser fechada, e o download segue ao fundo. Um pad que ainda está baixando aparece como "baixando" na aba e na lista do botão Pad, e liga sozinho quando chega, em vez de dizer que não existe. Se a internet cair, a janela diz quantos faltam e tem "Tentar de novo".
- Palco: dois toques seguidos no botão Pad desligam, com fade, todos os pads ligados (um toque só continua abrindo a lista, que agora abre logo abaixo do botão).

## 0.23.16 – 31/12/2026
- Pads na nuvem: os pads que você carrega na aba Pad e Click sobem para a sua conta (numa coleção própria, separada das músicas) e aparecem em outros aparelhos ao abrir o app com internet. Apagar um pad apaga na nuvem e nos aparelhos. Só a sua conta vê os seus pads. Sem internet, o app toca com os pads que já estão no aparelho.
- Enviar pads: além de WAV, agora aceita MP3 e FLAC (arquivo ou pasta com um arquivo por tom). No MP3 o silêncio que o codificador acrescenta no começo e no fim é aparado, para o loop não ter buraco.

## 0.23.15 – 31/12/2026
- Palco: novo botão **Pad**, ao lado de Continuar. Abre a lista de pads disponíveis; ligue até 4 ao mesmo tempo, cada um com seu volume. Eles tocam no tom da música (acompanham a transposição) em loop contínuo, sem parar nem mexer na música. A escolha fica salva em cada música.
- Pad e Click: saiu o "Adicionar na Música" (agora é o botão Pad do Palco).
- Pad e Click: o primeiro pad da lista já vem marcado. "Tocar" funciona no primeiro toque, o botão não vira mais "Aplicar", "Parar" fica ativo enquanto houver loop e tocar de novo substitui o loop anterior (não empilha tracks).
- Pad e Click: o pad toca bem mais alto (mais 6 dB que a versão anterior, com limite de pico em −0,5 dBFS para não estourar). Tocar de novo logo depois de Parar funciona no primeiro toque (espera o motor terminar de recarregar). Trocar de aba com o pad tocando não zera mais nada: Tocar fica travado e Parar ativo, e a aba ganha destaque (ícone e cor) enquanto o pad e click toca. Tom, BPM e pads escolhidos também ficam ao voltar. Seção "Criar track" removida: o botão Criar Track fica ao lado de Parar. Enquanto toca, ficam travados Tocar, Criar Track, BPM, compasso, click e envio/apagar de pads; só Parar fica livre. Clicar em outro tom enquanto toca troca na hora: o atual sai com fade e o novo entra com fade. Para mudar o resto: Parar, mudar e Tocar.
- Motor: camadas de pad em memória (até 60 s cada), mixadas por cima da música.

## 0.23.14 – 31/12/2026
- Pad e Click: o app não manda mais ganho de canal de uma música que não está carregada no motor (era o aviso "Ganho de PIANO não aplicado: PV_ERR_INVALID_ARG"). Se o aviso voltar, ele agora diz de qual música veio e o que o motor tem carregado.

## 0.23.13 – 31/12/2026
- Pad e Click: depois de tocar um pad, a música escolhida volta a ser carregada no motor e a setlist não fica com o loop do pad. Corrige a música que não tocava e o aviso "Ganho de PIANO não aplicado: PV_ERR_INVALID_ARG".

## 0.23.12 – 31/12/2026
- Montagem: novo botão "Detectar acordes", ao lado de "Tocar desta seção", que ouve as stems e escreve os acordes só da seção aberta (troca os que já estavam).
- Acordes pelo áudio: corrigido o caso de várias seções ficarem sem acordes em músicas com mudança de BPM; a análise agora segue as mudanças de BPM.

## 0.23.11 – 31/12/2026
- Palco: no Solo Click, escolher uma seção que se repete (ex.: o 3º refrão) agora vai para a repetição que você tocou, não mais para a primeira.
- Palco: duplo toque no cartão de outra música troca de música: a atual faz fade até o fim do compasso e a escolhida entra com fade. Segurar e arrastar o cartão muda a ordem (com a música parada).
- Pad e Click: "Criar Track" agora grava 10 minutos do loop (antes parava no fim de 8 compassos).
- Pad e Click: sem pad automático; é preciso carregar um pad. As camadas agora são uma lista suspensa.

## 0.23.10 – 31/12/2026
- Ao abrir o app (com internet), o BPM, o compasso e as mudanças de BPM de cada música são igualados com a nuvem: vale o que foi salvo por último, em qualquer aparelho.

## 0.23.9 – 31/12/2026
- Palco: o compasso onde o BPM muda aparece marcado na linha do tempo, em amarelo, com o BPM novo (ex.: "17 · 72 BPM").
- Palco: música sem cifra também segue as mudanças de BPM na grade de compassos.
- Montagem: mudar o BPM, o compasso ou as mudanças de BPM agora envia isso para a nuvem na hora (antes só ficava no aparelho e os outros não recebiam).
- Saídas: a linha "Grade da cifra" lista as mudanças de BPM (compasso e BPM) e o compasso que está tocando.

## 0.23.8 – 31/12/2026
- Saídas: linha "Grade da cifra" (BPM, compassos e duração da cifra comparados com a duração da música), para achar por que a grade da timeline anda mais lenta que o áudio no iPad.

## 0.23.7 – 31/12/2026
- Saídas: linha "Cursor atrás do motor" (quanto o cursor da timeline fica atrás da posição real do áudio, em milissegundos, medido enquanto toca no Palco), para achar por que a timeline anda atrasada no iPad.

## 0.23.6 – 30/12/2026
- iPad: o app não achava o caminho do próprio contêiner (o sistema não informa o HOME), então os caminhos guardados das músicas ficavam velhos depois de atualizar e todas pareciam sumidas. Agora ele usa a pasta temporária do contêiner para corrigir o caminho, e as músicas devem voltar a ser encontradas.

## 0.23.5 – 30/12/2026
- iPad: a linha "Contêiner (iPad)" em Saídas agora sempre aparece e mostra o HOME do app; e, se o formato do HOME não for o esperado, o app ainda assim acha o contêiner atual para corrigir caminhos antigos das músicas depois de atualizar.

## 0.23.4 – 30/12/2026
- Pad e Click: tela mais enxuta. **Enviar pads** é um botão só (você escolhe arquivos WAV ou uma pasta) e "Levar para o app" ficou com **Criar Track** e **Adicionar na Música** (lista de músicas ao lado), um embaixo do outro.
- Pad e Click: **Tocar** não cria mais música na setlist; só o Criar Track cria. A música temporária some ao parar.
- Pad e Click: o compasso agora é digitado como X/X (4/4, 6/8...).
- Pad e Click: trocar o tom ou o BPM com o loop tocando não corta; o som antigo faz fade out e o novo entra com fade in.

## 0.23.3 – 30/12/2026
- Saídas: duas linhas novas de diagnóstico, "Pastas das músicas" (quantas ainda existem no aparelho) e "Contêiner (iPad)" (se a pasta interna do app mudou desde a última abertura), para descobrir por que músicas somem depois de atualizar o app no iPad.
- iPad: se o caminho guardado de uma música ficou velho depois de atualizar, o app agora procura a pasta dela dentro da pasta de dados de agora, e a música volta a tocar sem precisar remover e adicionar de novo.
- Saídas: linha "Velocidade da posição" (tocando, depois de 10 s): mostra se a posição do motor e a do cursor andam na mesma velocidade do tempo real, para achar o atraso da timeline no iPad.
- Saídas: tocar no aviso da faixa de cima abre a mensagem inteira (antes ela ficava cortada).

## 0.23.2 – 30/12/2026
- Palco, **Solo**: ao tocar de novo para voltar com uma seção marcada, o botão solta na hora e fica piscando "Indo…" até a música pular para a seção; assim dá para ver que o toque valeu.
- Palco: o botão **Fade** saiu. Agora o botão **Parar** (segure 1 s) faz o fade out e para. O botão grande de tocar e a barra de espaço continuam parando na hora.
- Palco: a faixa dos acordes ficou mais alta.
- Pad e Click: corrigido o erro "não consegui apagar o arquivo, em uso" ao tocar de novo depois de enviar pads. Agora cada vez que você toca o loop é gerado do zero e a música "Pad e Click" anterior sai da setlist.

## 0.23.1 – 30/12/2026
- Pad e Click mudou: agora a aba tem duas seções, **Click** e **Pad**. Os tons são 24 botões grandes (12 maiores e 12 menores), como um octapad: tocar um botão já toca e, se estiver tocando, troca o tom. Dá para escolher várias camadas de pad (cada pad vira um canal) e o click continua um só.
- Pad e Click: **Criar track Click + Pad** põe uma música nova na setlist só com o click e os pads. **Adicionar pad na música** acrescenta os canais de pad numa música que já existe, no tom dela (o do dia, se estiver transposta) e do tamanho dela, sem mexer nos outros canais. Com a conta entrada, sobe para a nuvem. A música precisa estar parada.
- Palco: a linha do tempo agora se arrasta e dá zoom (pinça ou botões + e −) sem parar a música; o botão "Seguir" volta para o ponto que toca. Linhas de compasso em toda a altura, onda menor e centralizada, acorde em fonte menor.
- Palco: com o Solo ligado, a seção na linha do tempo só é escolhida com toque duplo; ela fica marcada e a música pula para lá quando o Solo é desligado.
- iPad: se os arquivos de uma música sumirem do aparelho (aconteceu depois de atualizar o app), o aviso agora diz isso e o que fazer (tirar da setlist e adicionar de novo), em vez de "manifesto ausente ou ilegível".

## 0.23.0 – 30/12/2026
- Palco: novo botão **Solo**. Um toque e a banda e a guia saem com fade, ficando só o click (e o pad). Com o Solo ligado, escolha uma seção em "Ir p/ Seção" e toque em Solo de novo: a música pula para essa seção no próximo compasso e a banda volta com fade, sem tirar o click do tempo. Serve para quando errar: tira num ponto e volta em outro.
- Nova aba **Pad e Click**: escolha tom, maior ou menor, BPM e compasso e toque o click com um pad no tom, em loop, para tocar sem multitrack. Os pads vêm no app. "Enviar pad" traz um WAV seu (até 60 s) e "Enviar pasta de pads" traz um conjunto com um WAV por tom (ex.: Solara Pads).

## 0.22.0 – 29/12/2026
- Músicas na nuvem bem menores: os stems agora sobem em FLAC de 24 bits, sem perda de qualidade e sem atraso entre eles (cerca de 40% a 60% do tamanho de antes).
- Novo botão "Reduzir músicas da nuvem" na janela "Adicionar música": troca os WAV que já estão na nuvem por FLAC, conferindo cada stem antes de apagar o WAV. Pode demorar; deixe o app aberto até acabar.
- O app e o site aceitam arquivos FLAC ao criar uma música.

## 0.21.2 – 29/12/2026
- iPad: quando aparece um aviso de erro com caminho longo, agora ele mostra o motivo (antes o texto era cortado antes dele).

## 0.21.1 – 29/12/2026
- iPad: a barra de cima do sistema (hora, bateria) não cobre mais o menu Palco, Mixer, Setlist.
- Saídas: nova linha "Velocidade do relógio" (1,0000 é normal), para achar por que a linha do tempo fica para trás do som no iPad.

## 0.21.0 – 29/12/2026
- Palco, botões de controle da música: **Loop** agora é um toque para repetir a seção que toca, sem parar, e outro toque para sair (saíram o "Segurar" e o "Seguir").
- **Ir para Seção** (no lugar de "Seguir"): abre a lista das seções da música; a troca vem quando a seção que está tocando termina, não no próximo compasso. O mesmo vale ao tocar num bloco da linha do tempo.
- **Continuar** (no lugar de "Final"): ao tocar, no fim da música só o click e a guia seguem repetindo a última seção, para uma preleção ou ministração. Tocando de novo, a banda volta e entra a próxima música da lista.

## 0.20.0 – 28/12/2026
- Login ao abrir: o app pede e-mail e senha da conta do PlayTracks antes de tudo. Só o primeiro acesso precisa de internet; depois a sessão fica guardada e o app abre e toca sem rede. Sair da conta (em Adicionar música) volta para essa tela.
- "Adicionar música" não pede mais login: usa a conta de quem entrou.
- Montagem: saiu o botão Sincronizar. Só existe Salvar: ao salvar, a cifra (seções, acordes e letras) vai para a nuvem e vale a que foi salva por último, no app ou na web, sem perguntar. Com internet, o app traz sozinho a cifra salva depois em outro aparelho ou na web ao abrir e ao entrar no Palco ou na Montagem (nunca tocando; sem rede, nada muda). Um salvamento feito aqui sem rede e ainda não enviado não é perdido: sobe na próxima vez. Em tela estreita (iPad) os botões da barra passam para uma segunda linha.
- Saiu o botão antigo "Enviar para a biblioteca (Dropbox)" e o login por código de acesso: a biblioteca é a do site.

## 0.19.1 – 28/12/2026
- Palco: uma só linha do tempo, sem a faixa em miniatura de cima. Ela mostra 16 compassos com seções, onda e acordes, e rola sozinha com a música (no começo o áudio fica colado na borda esquerda, sem espaço vazio). Toque num bloco para trocar de seção no fim do compasso.
- Palco: a setlist fica logo abaixo das abas e os controles de tocar em seguida.
- Mixer do Palco: saíram os títulos dos grupos e os botões de mutar Click e Guia. Ficou só um botão discreto de mutar a banda toda, na barra de controles, ao lado do cadeado.

## 0.19.0 – 28/12/2026
- Músicas que mudam de andamento: agora dá para mudar o BPM a partir de qualquer compasso. Na Montagem, marque um compasso na Estrutura e use "Mudar BPM daqui em diante" (fim do painel Tempo e tom); cada mudança aparece numa lista, com um X para voltar ao BPM de antes, e a grade da linha do tempo mostra uma marca ♩ com o novo BPM. O Palco, a cifra e as letras seguem o andamento novo.
- Em "Detectado nos WAVs", se o click da música muda de andamento, o app mostra "O andamento muda: 92 BPM, 78 no compasso 11" e o botão "Aplicar mudanças de BPM". Ele só sugere: nada muda até você aplicar. Clique em "Detectar de novo" nas músicas já analisadas para ver a sugestão.
- As mudanças de BPM ficam nos dados da música e vão para a nuvem junto com o resto.

## 0.18.0 – 28/12/2026
- "Enviar do computador" virou "Criar nova música": uma janela com título, artista, gênero, tom, BPM, compasso, idioma, tags e observações, e os stems por arquivos WAV/MP3, pasta ou um .zip (o app abre o zip e pega só os áudios, sugerindo Click/Guia/Banda, que você pode trocar). Ao criar, o app converte para 48 kHz, descarta a cópia, envia para a nuvem e põe na setlist; dá para cancelar e retomar sem reenviar. Música com mesmo título e artista é recusada antes de copiar qualquer coisa. .rar não é aceito: converta para .zip.
- No site, o formulário "Criar nova música" também aceita stems e .zip (até 1,5 GB no navegador).

## 0.17.1 – 28/12/2026
- Montagem: o cursor da linha do tempo não pisca, não some e o compasso destacado não volta para o primeiro. Apertar, segurar ou arrastar põe o cursor exatamente onde está o mouse e o mantém ali enquanto o botão está apertado (mesmo com o motor recarregando); a vista só anda sozinha quando a música toca.
- Música repetida: além da mesma música da nuvem e da já na setlist, agora também recusa uma música do app com o mesmo título e artista.

## 0.17.0 – 27/12/2026
- Seções, cifra e letras agora sincronizam com a nuvem: "Adicionar" traz a cifra junto da música, "Enviar do computador" manda a cifra com os stems, e salvar na Montagem envia para a nuvem (com a conta aberta). O botão de sincronizar da Montagem puxa ou envia o que mudou. Se a cifra mudou nos dois lados, o app pergunta qual vale e guarda a sua ao lado; nada é sobrescrito sem avisar.
- Música repetida não entra de novo: a que já está no app ou na setlist aparece como "Na setlist", e o envio do computador e o site recusam título e artista que já existem.
- Download e envio de música têm o botão Cancelar; o que já veio fica guardado para continuar.

## 0.16.0 – 27/12/2026
- Biblioteca única na nuvem: em Setlist, "Adicionar música" abre a biblioteca da sua conta PlayTracks. "Adicionar" baixa a música (cópia guardada no computador só para tocar sem internet), já convertida para 48 kHz, e põe na setlist. "Enviar do computador" escolhe pastas de stems, converte, envia para a nuvem e põe na setlist; a pasta original não é mexida.
- Importar stems agora converte para 48 kHz e descarta o original na cópia do app (economiza espaço e a próxima abertura é mais rápida). Pastas suas escolhidas direto não são apagadas.
- Setlist: saíram "Músicas do site" e a barra lateral "Antes do show" (gerar músicas de teste, entrar no modo palco).
- A faixa de estado da interface fica só em Saídas. Nas outras telas aparece uma barra vermelha apenas quando há problema (falha de áudio, interface desconectada), com o botão "Ocultar".
- Palco: sem seções nem acordes, mostra a linha do tempo da música inteira (onda e compassos) em vez do aviso.
- Montagem: "Letras" e "Seções" já ficam ligados sem cifra (o BPM e o compasso vêm dos dados da música ou do detectado). Na linha do tempo, segurar e arrastar leva a barra de posição, para ajuste fino; Shift + roda anda a vista.
- BPM e compasso agora moram só nos dados da música e mandam em tudo (Palco, Montagem, seções pela guia, acordes). O valor escrito na cifra em arquivo é ignorado; a Montagem edita os dados; cifra, detecção ou "Usar o detectado" só preenchem o que os dados ainda não têm. O diálogo de colar cifra não pergunta mais o BPM (usa o dos dados da música). Corrige o 6/8 que aparecia como 6/4.
- Ainda não vão para a nuvem: seções, cifra e letras (só stems e dados da música).

## 0.15.1 – 27/12/2026
- Músicas do site: a lista mostra todas as músicas da conta; as que ainda não têm stems prontos no site aparecem avisadas e com o botão Baixar desligado.

## 0.15.0 – 27/12/2026
- Músicas do site: na Setlist, o novo botão "Músicas do site" entra na sua conta do site PlayTracks (e-mail e senha criados pelo administrador), lista as músicas que já têm stems e baixa a que você escolher, já adicionando na setlist. O click e a guia escolhidos no site vão para o bus certo.
- O download confere o tamanho e o hash de cada arquivo, retoma o que ficou pela metade e não baixa de novo o que já veio. Nunca com a música tocando. A sessão fica guardada protegida pelo Windows; "Sair da conta" apaga.
- O envio de músicas continua pelo site (no navegador); a biblioteca do Dropbox continua como antes.

## 0.14.0 – 25/12/2026
- Palco com cara de player: em cima ficam os controles (anterior, tocar, parar, próxima, loop, segurar, seguir, final e fade) com o nome da música, o tom, o BPM e o tempo; embaixo, a setlist em cartões na horizontal, uma só linha do tempo com compassos, seções, a onda do áudio e os acordes, e o mixer com as faixas da música.
- Toque no bloco de uma seção na linha do tempo para trocar para ela no fim do compasso (no lugar dos botões com o nome de cada seção). A onda aparece com a música parada (é lida uma vez e guardada).
- Os mudos rápidos (banda toda, click e guia) ficam ao lado do título de cada grupo do mixer, e a trava da mix é o cadeado da barra de cima. O ganho de entrada continua na aba Mixer.
- O painel Cifras, Vídeo e Lyrics abre recolhido; abra com um toque nas abas. A letra no painel usa uma linha só.
- Linha do tempo: no começo da música não sobra mais espaço vazio antes da onda; o cursor anda da borda esquerda até a posição fixa.

## 0.13.0 – 15/12/2026
- Letras: a Montagem não repete mais a letra de outra seção ao trocar de seção, e o Palco não mostra a última letra quando a seção não tem letra (intro, instrumental etc.).
- Montagem: o botão "Tirar marca aqui" desfaz um início de seção marcado errado; os compassos voltam para a seção anterior.
- Acordes: ao editar um compasso vazio, o campo abre vazio, sem o traço para apagar.
- Biblioteca: envia só os arquivos que o app usa. Também chega a base do app para iPad.

## 0.12.0 – 15/12/2026
- Testadores na mesma biblioteca: na janela da biblioteca, o dono usa "Gerar código de acesso para testadores" e manda o código por mensagem privada; o testador cola em "Código de acesso" e já pode enviar e (no iPad) baixar músicas, sem criar conta. O código só fica guardado, protegido pelo Windows, no app de cada um.
- "Revogar acesso de todos" derruba todos os códigos de uma vez (inclusive o seu); depois você entra de novo e gera um novo código. Quem tem o código lê e grava na pasta Apps/PlayTracks do dono, por isso mande só em mensagem privada.

## 0.11.0 – 14/12/2026
- Biblioteca no Dropbox: novo botão de nuvem na Montagem ("Enviar para a biblioteca"). Na primeira vez, o app abre o Dropbox no navegador; você permite o PlayTracks, copia o código que ele mostra e cola no app. Depois, "Enviar" manda a pasta da música (stems, cifra, mix e os dados da música) para Apps/PlayTracks, para depois aparecer no iPad. Preencha antes o botão de informação ("Dados da música").
- O acesso ao Dropbox fica guardado criptografado pelo Windows (só o seu usuário, neste computador, consegue abrir) e nunca vai para o log. Para sair, use "Sair do Dropbox" na janela da biblioteca.
- O envio retoma de onde parou: o que já subiu igual não sobe de novo, e a música só aparece na biblioteca quando todos os arquivos chegaram.
- O app não usa a internet com a música tocando: com ela tocando, a janela da biblioteca pede para parar primeiro.

## 0.10.0 – 14/12/2026
- O app agora se chama PlayTracks (janela, atalhos, instalador e textos). A atualização continua funcionando e seus dados (setlists, músicas, mix) não mudam de lugar.
- Dados da música: nova janela "Dados da música" na Montagem, com título, artista, gênero, tom original, BPM, compasso, idioma, etiquetas e observações. O BPM, o tom e o compasso detectados entram como sugestão. Ficam no arquivo playvs-song.json, dentro da pasta da música, e vão junto quando ela for para a biblioteca.
- Por baixo: a biblioteca de músicas (que no futuro fica no Dropbox e aparece também no iPad) já tem a camada de armazenamento pronta. O login e o envio ao Dropbox chegam na próxima versão.

## 0.9.0 – 14/12/2026
- Palco: controles para a hora do show, todos com botões grandes e feitos para toque (iPad, monitor touch): nada precisa de mouse, botão direito ou roda. Valem com a cifra da música marcada na Montagem.
- Botões com o nome de cada seção (Verso, Refrão, Ponte...): um toque troca para a seção no fim do compasso, no tempo certo e sem corte. O botão Final vai direto para a seção de final.
- Loop: um toque repete a seção atual uma vez; dois toques seguidos repetem sem parar; outro toque sai do loop. Ao sair, a volta que está tocando termina e a música entra sozinha na próxima seção, sem corte seco.
- Segurar: repete a seção até o sinal do líder; toque em Seguir (ou em Segurar de novo) e a música segue para a próxima seção.
- Pausa fade: segure o botão por 0,7 s e o som cai em 1,5 s até parar, guardando a posição; Tocar continua dali com uma subida rápida.
- Mudos rápidos: novo botão Banda toda, que muta (ou volta) todos os stems da banda de uma vez, sem mexer no click e na guia.
- Montagem: botão "Fim aqui" (e o desfazer ao lado). Toque a música, pause onde ela de fato acaba e clique: dali em diante o app trata a música como terminada, e o tempo total, o Palco e o Setlist mostram a duração nova. Serve para multitracks que ficaram gravando depois do fim. Nenhum arquivo é apagado ou alterado; o trecho depois do fim aparece apagado na linha do tempo e dá para mover o fim ou tirar com o botão de desfazer.
- Montagem: tocando pela linha do tempo, a Estrutura e a letra agora acompanham a música e trocam de seção sozinhas. Antes, depois de editar uma letra e dar play, elas ficavam paradas na seção anterior.
- Fica para depois: mudar o andamento sem mudar o tom, para ensaio. Precisa de um processamento de áudio que o motor ainda não tem.

## 0.7.1 – 14/12/2026
- Mixer: com muitos stems, as faixas não ficam mais cortadas. Uma barra de rolagem aparece embaixo; arraste a barra ou gire a roda do mouse sobre as faixas para andar para os lados. Sobre um knob, a roda continua mudando o ganho.

## 0.7.0 – 14/12/2026
- Mixer: cada stem ganhou um medidor de nível ao lado do fader, com o pico em dBFS escrito embaixo. A barra mostra o volume médio e o traço mostra o pico; verde até -18, amarelo até -6 e vermelho acima.
- Cada grupo (Click e guia, Banda) tem também o medidor da saída, que é o que vai para a interface. Se a saída passar de 0 dBFS, aparece CORTE até você tocar no medidor.
- O medidor mostra o nível depois do fader: com o fader em 0 dB, é o nível do próprio arquivo. Use para ver se o stem já veio baixo da gravação.
- Mixer: cada stem ganhou um knob de ganho de entrada, de -12 a +24 dB, que soma ao fader. Arraste para cima ou para baixo (ou use a roda do mouse); dois toques voltam a 0 dB. Fica salvo com a mix da música. Com o ganho alto, fique de olho no CORTE da saída.

## 0.6.1 – 13/12/2026
- Importar música: a pasta agora pode ter stems em MP3 (.mp3 ou .MP3), sozinhos ou misturados com WAV. Na importação, cada MP3 vira uma vez um WAV de 48 kHz na subpasta playvs-48k, alinhado com os outros stems; o arquivo original não muda.
- Se a pasta tiver o mesmo stem em WAV e em MP3 (baixo.wav e baixo.mp3), entra só o WAV, para não tocar em dobro, e a importação avisa.
- MP3 corrompido ou cortado fica de fora com o motivo; os outros stems entram.

## 0.6.0 – 13/12/2026
- Montagem: novo botão "Letras", no estilo do Holyrics. Escreva ou cole a letra da música inteira num campo grande: `[Verso 1]` abre a seção e cada linha vai para uma linha de compassos dela. O campo já abre com a letra que a música tem, então serve também para corrigir.
- O app encaixa a letra nos compassos sem mudar nenhum acorde: se a seção tem 8 compassos e a letra tem 4 linhas, ficam 2 compassos por linha. A prévia mostra o que vai mudar em cada seção antes de "Aplicar" e avisa quando alguma seção vai ganhar compassos.
- Escreva o Refrão uma vez e a letra vai para todos os Refrões. `-` sozinho na linha é uma linha de compassos sem letra, e " / " junta duas linhas cantadas na mesma linha de compassos.
- Com o painel de letras aberto, a Estrutura continua acompanhando a música enquanto você digita. A letra aparece na aba Lyrics do Palco depois de salvar.
- Montagem: clicar numa seção da Estrutura leva o cursor da linha do tempo ao começo dela (tocando, a música continua dali).
- Montagem: com a música tocando, a Estrutura acompanha a seção e o compasso que você está ouvindo. Enquanto você digita (letra, acorde ou nome), ela não troca de seção.

## 0.5.0 – 13/12/2026
- Montagem: o botão "Gerar cifras" junta os jeitos de montar a cifra: "Do arquivo", "Colar do site" e o novo "Gerar com IA", que ouve as stems e sugere os acordes da música toda para você conferir e corrigir. Na primeira vez, o app baixa o modelo de IA (cerca de 12 MB) e depois funciona sem internet.
- Seções de mesmo nome andam juntas: escreva os acordes de um "Refrão" e os outros "Refrão" vazios recebem os mesmos. Trocar um acorde no primeiro Refrão troca nos outros que ainda estavam iguais; quem você editou diferente fica como está. "Copiar para as outras" passa a seção inteira de uma vez (a letra de cada uma fica).
- O controle de reprodução da Montagem ficou com voltar 1 compasso, tocar, pausar e avançar 1 compasso.
- Clicar na linha do tempo (ou voltar e avançar 1 compasso) abre a seção daquele compasso na Estrutura e destaca o compasso.
- Cada linha de compassos tem uma lixeira para tirar a linha.
- As alterações da Montagem não se perdem mais ao trocar de tela. Ao sair com alterações não salvas, o app pergunta se quer salvar; "Descartar" volta ao que está salvo. Renomear uma seção que se repete não perde mais os acordes.
- Palco: a cifra fica num painel com abas (Cifras, Vídeo, Lyrics) que recolhe, e as seções andam numa linha do tempo com a música.

## 0.4.1 – 13/12/2026
- "Colar de site" agora lê a cifra copiada do navegador mesmo com os espaços e caracteres invisíveis que o site põe no texto. Se ainda não achar acordes, o aviso mostra o caractere estranho (um código U+...): mande o aviso para o suporte.
- As partes de tablatura do Cifra Club ("[Tab - Intro]", "Parte 1 de 4") ficam de fora e não repetem mais a Intro.
- O link da cifra saiu: o Cifra Club não deixa o app abrir a página. Abra a cifra no navegador, selecione, copie e cole.

## 0.4.0 – 13/12/2026
- Montagem: "Colar de site" traz a cifra do Cifra Club (ou de outro site). Copie a cifra no site e cole, ou cole só o link da página no Cifra Club. O app monta as seções (Intro, Verso, Refrão...), os acordes e a letra, e mostra uma prévia antes de aplicar.
- O site não marca compassos: cada acorde entra como 1 compasso. Na prévia dá para escolher 2 ou 4 acordes por compasso em cada seção. Com capotraste, os acordes sobem para o tom que soa (e dá para desligar isso).
- O BPM, o compasso e o início da cifra aberta continuam os mesmos; só seções, acordes e letra mudam, e nada vai para o disco antes de "Salvar".
- O link precisa de internet só na hora de colar, na Montagem. Depois de salva, a cifra fica na pasta da música como qualquer outra.

## 0.3.1 – 13/12/2026
- Atualização mais clara: se algo impedir de baixar ou instalar, o motivo aparece na janela da versão, e cada passo fica registrado em `%LOCALAPPDATA%\playvs\atualizacoes\atualizacao.log`.
- Aberto de dentro do .zip (pasta temporária do WinRAR, 7-Zip ou Explorer), o app avisa na faixa de estado para extrair numa pasta antes de usar, porque ali a atualização e os arquivos se perdem.
- Instalador de verdade: `playvs-setup-0.3.1.exe` instala em `%LOCALAPPDATA%\Programs\playvs` (sem pedir administrador), com atalho no Menu Iniciar e desinstalador em "Aplicativos instalados". A atualização pelo app agora roda esse instalador em silêncio e reabre o playvs. Na 0.2.0 e na 0.3.0 o app fechava e não instalava: dessas versões, baixe o instalador à mão uma vez.
- Fechar a janela não derruba mais o app, e a interface de áudio fecha direito. Com o ASIO4ALL, perder o aparelho não fecha mais o app.

## 0.3.0 – 13/12/2026
- Montagem com linha do tempo: a forma de onda da música com a grade de compassos, as seções da cifra e o compasso atual destacado. Clique na linha para ir ao ponto; a roda do mouse (ou os botões no canto) dá zoom, e arrastar anda pela música.
- -1 compasso e +1 compasso mostram na linha onde você está. Os botões de -5 s e +5 s saíram.
- Sem cifra, a grade usa o BPM, o compasso e o início detectados.

## 0.2.0 – 13/12/2026
- Barra de espaço pausa e toca na hora, em qualquer tela (antes era preciso segurar). Digitando a letra, o espaço continua sendo espaço.
- BPM, tom, compasso e início do 1º compasso são detectados sozinhos: o BPM e o início pelo click, o tom pelos instrumentos. Aparecem no Palco e na Setlist mesmo sem cifra. Na Montagem, "Usar o detectado" passa os valores para a cifra.
- Montagem com player: toque a música, arraste para qualquer ponto (tempo em milissegundos), ande de compasso em compasso e use "Marcar seção aqui" para criar Intro, Verso, Refrão... no compasso certo. "1º compasso aqui" acerta o início e "Tocar desta seção" vai direto para ela.
- Na Montagem, uma linha nova pode repetir os acordes da anterior, e um compasso novo pode repetir o anterior.

## 0.1.0 – 13/12/2026
- Primeira versão para testadores: Palco, Mixer, Setlist, Saídas e Montagem tocando pela interface de áudio (ASIO ou WASAPI).
- WAV em 44,1 kHz (ou outra taxa) é convertido para 48 kHz uma vez, na importação, sem mexer no original.
- O app agora tem número de versão e se atualiza sozinho: quando sair uma versão nova, aparece "Nova versão" na barra de cima; clique, veja o que mudou e atualize. Nada é procurado, baixado ou instalado com a música tocando.
- Para desligar a procura automática: Saídas, "Procurar atualizações".
