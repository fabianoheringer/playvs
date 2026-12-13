# Notas de versão do playvs

Da versão mais nova para a mais antiga. Cada item é escrito para quem usa o app no palco. O app
mostra este arquivo na janela de versão (clique no número da versão, na barra de cima).

## 0.4.0 – 13/12/2026
- Montagem: "Colar de site" traz a cifra do Cifra Club (ou de outro site). Copie a cifra no site e cole, ou cole só o link da página no Cifra Club. O app monta as seções (Intro, Verso, Refrão...), os acordes e a letra, e mostra uma prévia antes de aplicar.
- O site não marca compassos: cada acorde entra como 1 compasso. Na prévia dá para escolher 2 ou 4 acordes por compasso em cada seção. Com capotraste, os acordes sobem para o tom que soa (e dá para desligar isso).
- O BPM, o compasso e o início da cifra aberta continuam os mesmos; só seções, acordes e letra mudam, e nada vai para o disco antes de "Salvar".
- O link precisa de internet só na hora de colar, na Montagem. Depois de salva, a cifra fica na pasta da música como qualquer outra.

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
