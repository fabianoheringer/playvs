# Spec 0014 — Gerar stems a partir de uma música (arquivo, vídeo ou link)

Status: Rascunho (decisões do Fabiano de 28/12 aplicadas) · Pedido do Fabiano em 28/12/2026 · Relacionadas: 0012 (site), 0013 (criar música), ADR-010
Referências de produto: Moises.ai e Harmony AI Studio. Viabilidade e custos: `0014-anexo-viabilidade.md`.

## Objetivo
Hoje o PlayTracks só toca stems prontos. Esta spec deixa o usuário partir de uma música "mixada"
(áudio ou vídeo) e obter os stems (voz, bateria, baixo, guitarra, piano, outros) já como uma música
da biblioteca, pronta para a Montagem. O player continua offline: a separação roda antes do show.

## Requisitos
- **R1 (entrada por arquivo).** Em "Criar nova música" (0013) há a opção "Gerar stems de uma música": aceita WAV, MP3, FLAC, M4A e vídeo (MP4, MKV, MOV, WebM; só o áudio é usado). Até 20 min e 500 MB.
- **R2 (entrada por link, fase 2).** Colar um link do YouTube. Roda **só no app Windows, na máquina do usuário** (nunca no servidor do PlayTracks), com aviso de que o usuário responde pelo direito de uso. Aprovado pelo Fabiano em 28/12 ("por enquanto no app Windows"). Riscos no anexo.
- **R3 (modelos).** Perfis: *Rápido* (4 stems: voz, bateria, baixo, outros) e *Completo* (6 stems: + guitarra e piano). O Completo é o padrão. Modelo e licença registrados no ADR-010; só modelos de licença que permita uso comercial (MIT).
- **R4 (onde roda).** v1: na nuvem, em GPU sob demanda, por fila (um trabalho por vez por usuário), decisão do Fabiano em 28/12. Fase 3 (opcional): no app Windows, localmente, para quem não quer enviar áudio. A API é a mesma nos dois casos.
- **R5 (fluxo).** Escolher arquivo → escolher perfil → ver estimativa de tempo e de cota → enviar → acompanhar progresso (na fila, separando, convertendo, pronto) → rever os stems (nome, tipo e cor sugeridos) → "Criar música". Pode fechar o app e voltar; o trabalho continua.
- **R6 (formato de saída).** WAV 48 kHz, 24 bits, estéreo, mesmo comprimento do original, alinhado ao amostra; entra pelo mesmo caminho do R6/R7 da 0013 (biblioteca única na nuvem, sem cópia do original). O original é apagado do servidor assim que a separação termina (máx. 24 h se falhar).
- **R7 (stem de banda e click).** Além dos stems, o usuário pode pedir "banda sem a voz" (soma de tudo menos voz) e "sem bateria" para tocar junto. Click/guia não são gerados aqui (ficam com a Montagem: BPM e grade pela 0004/0006).
- **R8 (dados automáticos).** Título, artista e BPM/tom sugeridos a partir dos metadados do arquivo e da análise; sempre editáveis. BPM e compasso seguem fonte única (decisão de 27/12).
- **R9 (cota e custo).** Limites **configuráveis, desligados por padrão** (decisão de 28/12: hoje só o Fabiano usa): cota mensal de minutos por conta e teto mensal de gasto, ambos ajustáveis pelo admin. Com limite ligado e atingido, novos pedidos recebem "serviço pausado" e nada é cobrado. O painel do admin mostra o gasto do mês; alerta ao passar de US$ 20 mesmo sem limite.
- **R10 (privacidade e direitos).** Termo aceito antes do primeiro uso ("tenho direito de usar este áudio para uso pessoal/ensaio"). Nada é publicado nem compartilhado entre contas; stems derivados seguem as regras de compartilhamento da 0012 R16. Registro de auditoria (conta, hora, tamanho; não o conteúdo).
- **R11 (erros de palco).** Sem internet, o botão fica desligado com explicação; a música já criada toca normalmente. Falha no meio (rede, GPU, arquivo corrompido) → estado "falhou" com tentar de novo, sem cobrar cota.
- **R12 (qualidade declarada).** A tela diz que a separação é aproximada (vazamento entre stems é esperado) e permite regerar com outro perfil sem cobrar de novo no mesmo dia.

- **R13 (mudar o tom).** Na mesma tela, "Tom": escolher de −6 a +6 semitons (ou o tom de destino, quando o tom original é conhecido). Muda a altura de todos os stems de áudio sem mudar andamento nem duração; a música criada grava o tom novo em `playvs-song.json` (e a cifra, se existir, é transposta junto). O original do tom fica guardado como `tom_original` e dá para voltar a ele. Pode ser pedido na criação e depois sobre uma música já existente (gera nova versão, sem apagar a anterior). Roda no mesmo trabalho da nuvem; método e licença da biblioteca de mudança de altura no ADR-010 (evitar GPL).

## Critérios de aceite
- A1. Arquivo de 4 min gera os stems do perfil escolhido em ≤ 90 s na nuvem (fila vazia, GPU já quente) e ≤ 3 min com GPU fria.
- A2. Soma dos stems de saída difere do original em ≤ −40 dB (RMS do erro relativo ao original) num conjunto de 5 músicas de referência.
- A3. Saída tem 48 kHz/24 bits e exatamente o número de amostras do original reamostrado (teste automático).
- A4. Vídeo MP4 com 2 faixas de áudio usa a primeira e avisa; vídeo sem áudio é recusado com mensagem.
- A5. Arquivo acima de 20 min ou 500 MB é recusado antes do envio.
- A6. Cancelar na fila ou separando não consome cota; o original é apagado em ≤ 24 h (teste com relógio simulado).
- A7. Com limite ligado e atingido, novos pedidos recebem "serviço pausado"; com limites desligados (padrão) nada bloqueia e o painel mostra o gasto.
- A8. Música criada pelo fluxo aparece igual no app e no site (dados e tipos de stem), sem o original.
- A9. Escuta cega de 5 músicas pelo Fabiano: nota ≥ 4/5 em voz e bateria no perfil Completo (critério subjetivo, registrado no PR).
- A11. Mudar +2 semitons: a frequência fundamental de um tom de teste de 440 Hz sai em 493,9 Hz (±0,5 %), duração igual (±1 amostra) e andamento intacto; −2 idem.
- A12. Tom 0 não reprocessa (devolve os stems idênticos). Tom novo grava `tom` e `tom_original` nos dados; cifra transposta confere com tabela de teste.
- A13. Escuta cega do Fabiano: voz e baixo com ±2 semitons sem artefato claro (nota ≥ 4/5).
- A10. Falha simulada da GPU: trabalho vai a "falhou", cota intacta, tentar de novo funciona.

## Fora do escopo
- Remover eco/ruído e mudar andamento do áudio (outros recursos do Moises). Mudar o tom entra (R13).
- Acordes e letra a partir do áudio (já em 0008/0009; aproveitam os stems gerados depois).
- Gerar música nova por IA; catálogo ou venda de stems; compartilhar stems gerados com outras contas fora da 0012.
- Baixar link no servidor do PlayTracks.
- Separação em tempo real durante o show.

## Decisões (Fabiano, 28/12/2026)
1. YouTube: por enquanto só no app Windows (fase 2).
2. GPU: nuvem sob demanda.
3. Limites: configuráveis, sem limite por enquanto.
4. Mudar o tom original entra no escopo (R13).

## Pendente
Capturas ou lista de recursos do Harmony AI Studio que ele mais gosta.
