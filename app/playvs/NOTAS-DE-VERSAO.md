# Notas de versão do playvs

Da versão mais nova para a mais antiga. Cada item é escrito para quem usa o app no palco. O app
mostra este arquivo na janela de versão (clique no número da versão, na barra de cima).

## 0.2.1 – 13/12/2026
- Atualização mais clara: se algo impedir de baixar ou instalar, o motivo aparece na janela da versão, e cada passo fica registrado em `%LOCALAPPDATA%\playvs\atualizacoes\atualizacao.log`.
- Aberto de dentro do .zip (pasta temporária do WinRAR, 7-Zip ou Explorer), o app avisa na faixa de estado para extrair numa pasta antes de usar, porque ali a atualização e os arquivos se perdem.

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
