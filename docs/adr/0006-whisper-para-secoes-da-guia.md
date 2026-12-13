# ADR-006 – Whisper offline para reconhecer as seções faladas na guia

Status: Aceito (13/12/2026, escolha do Fabiano num cartão)

## Contexto

A spec 0006 propõe as seções da música pelas falas da stem guia ("Verso", "Refrão",
"Chorus"). Achar quando a guia fala é simples (nível do sinal), mas o nome precisa de
reconhecimento de fala, em português e inglês misturados, sem depender de internet no show.

## Decisão

- Reconhecer com o **Whisper** pelo **whisper.cpp** (licença MIT), versão fixa v1.9.6, numa
  biblioteca própria `playvs_speech` (DLL), separada da ponte do motor: um defeito nela não
  derruba o áudio, e o motor segue sem dependência nova.
- Modelo `ggml-base-q5_1.bin` (multilíngue, uns 57 MB), **baixado uma vez** pelo app quando a
  pessoa pede, do repositório oficial do whisper.cpp no Hugging Face, para
  `%LOCALAPPDATA%\playvs\modelos`. Não vai dentro do .zip, para cada atualização não carregar
  mais 57 MB.
- ggml compilado sem `-march=native` (AVX2/FMA/F16C, processadores de 2013 em diante) e sem
  OpenMP.

## Alternativas descartadas

- **Só os momentos, sem nomes:** funciona como plano B (a análise faz isso sem o modelo), mas
  deixa o trabalho de nomear para a pessoa.
- **Reconhecimento do Windows (SAPI/WinRT):** exige pacote de idioma instalado e não serve para o
  iPad.
- **Serviço na nuvem:** depende de internet e manda o áudio para fora.
- **Modelo embutido no pacote:** simples, mas aumenta cada download de atualização.

## Consequências

- Primeira análise com nomes precisa de internet uma vez; depois, nada usa a rede.
- O build do app compila o whisper.cpp (alguns minutos a mais no CI do Windows).
- O Hugging Face pode mudar o endereço; o download falha com aviso e a análise segue sem nomes.
  Se acontecer, o modelo pode ir para os Releases do `playvs-releases` (ADR-005).
- Sem SHA-256 fixo do modelo (não foi possível baixá-lo no ambiente onde isto foi escrito):
  a integridade vem do HTTPS e da conferência de tamanho e da marca `ggml`. Fixar o hash é o
  próximo passo, depois do primeiro download no notebook.
