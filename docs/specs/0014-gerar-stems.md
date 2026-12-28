# Spec 0014 — Gerar stems a partir de uma música (arquivo, vídeo ou link)

Status: Rascunho · Pedido do Fabiano em 28/12/2026 · Relacionadas: 0012 (site), 0013 (criar música), ADR-010
Referências de produto: Moises.ai e Harmony AI Studio. Viabilidade e custos: `0014-anexo-viabilidade.md`.

## Objetivo
Hoje o PlayTracks só toca stems prontos. Esta spec deixa o usuário partir de uma música "mixada"
(áudio ou vídeo) e obter os stems (voz, bateria, baixo, guitarra, piano, outros) já como uma música
da biblioteca, pronta para a Montagem. O player continua offline: a separação roda antes do show.

## Requisitos
- **R1 (entrada por arquivo).** Em "Criar nova música" (0013) há a opção "Gerar stems de uma música": aceita WAV, MP3, FLAC, M4A e vídeo (MP4, MKV, MOV, WebM; só o áudio é usado). Até 20 min e 500 MB.
- **R2 (entrada por link, fase 2).** Colar um link do YouTube. Roda **só no app Windows, na máquina do usuário** (nunca no servidor do PlayTracks), com aviso de que o usuário responde pelo direito de uso. Ver riscos no anexo; só entra depois da decisão do Fabiano.
- **R3 (modelos).** Perfis: *Rápido* (4 stems: voz, bateria, baixo, outros) e *Completo* (6 stems: + guitarra e piano). O Completo é o padrão. Modelo e licença registrados no ADR-010; só modelos de licença que permita uso comercial (MIT).
- **R4 (onde roda).** v1: na nuvem, em GPU sob demanda, por fila (um trabalho por vez por usuário). Fase 3 (opcional): no app Windows, localmente, para quem não quer enviar áudio. A API é a mesma nos dois casos.
- **R5 (fluxo).** Escolher arquivo → escolher perfil → ver estimativa de tempo e de cota → enviar → acompanhar progresso (na fila, separando, convertendo, pronto) → rever os stems (nome, tipo e cor sugeridos) → "Criar música". Pode fechar o app e voltar; o trabalho continua.
- **R6 (formato de saída).** WAV 48 kHz, 24 bits, estéreo, mesmo comprimento do original, alinhado ao amostra; entra pelo mesmo caminho do R6/R7 da 0013 (biblioteca única na nuvem, sem cópia do original). O original é apagado do servidor assim que a separação termina (máx. 24 h se falhar).
- **R7 (stem de banda e click).** Além dos stems, o usuário pode pedir "banda sem a voz" (soma de tudo menos voz) e "sem bateria" para tocar junto. Click/guia não são gerados aqui (ficam com a Montagem: BPM e grade pela 0004/0006).
- **R8 (dados automáticos).** Título, artista e BPM/tom sugeridos a partir dos metadados do arquivo e da análise; sempre editáveis. BPM e compasso seguem fonte única (decisão de 27/12).
- **R9 (cota e custo).** Cada conta tem cota mensal de minutos de áudio separado (padrão 60 min no plano grátis; ajustável pelo admin). Acima do teto de gasto do mês o serviço pausa para todos e avisa; nunca estoura a conta da nuvem.
- **R10 (privacidade e direitos).** Termo aceito antes do primeiro uso ("tenho direito de usar este áudio para uso pessoal/ensaio"). Nada é publicado nem compartilhado entre contas; stems derivados seguem as regras de compartilhamento da 0012 R16. Registro de auditoria (conta, hora, tamanho; não o conteúdo).
- **R11 (erros de palco).** Sem internet, o botão fica desligado com explicação; a música já criada toca normalmente. Falha no meio (rede, GPU, arquivo corrompido) → estado "falhou" com tentar de novo, sem cobrar cota.
- **R12 (qualidade declarada).** A tela diz que a separação é aproximada (vazamento entre stems é esperado) e permite regerar com outro perfil sem cobrar de novo no mesmo dia.

## Critérios de aceite
- A1. Arquivo de 4 min gera os stems do perfil escolhido em ≤ 90 s na nuvem (fila vazia, GPU já quente) e ≤ 3 min com GPU fria.
- A2. Soma dos stems de saída difere do original em ≤ −40 dB (RMS do erro relativo ao original) num conjunto de 5 músicas de referência.
- A3. Saída tem 48 kHz/24 bits e exatamente o número de amostras do original reamostrado (teste automático).
- A4. Vídeo MP4 com 2 faixas de áudio usa a primeira e avisa; vídeo sem áudio é recusado com mensagem.
- A5. Arquivo acima de 20 min ou 500 MB é recusado antes do envio.
- A6. Cancelar na fila ou separando não consome cota; o original é apagado em ≤ 24 h (teste com relógio simulado).
- A7. Com o teto mensal de gasto atingido, novos pedidos recebem "serviço pausado" e nada é cobrado da nuvem.
- A8. Música criada pelo fluxo aparece igual no app e no site (dados e tipos de stem), sem o original.
- A9. Escuta cega de 5 músicas pelo Fabiano: nota ≥ 4/5 em voz e bateria no perfil Completo (critério subjetivo, registrado no PR).
- A10. Falha simulada da GPU: trabalho vai a "falhou", cota intacta, tentar de novo funciona.

## Fora do escopo
- Remover eco/ruído, trocar tom, mudar andamento do áudio (outros recursos do Moises).
- Acordes e letra a partir do áudio (já em 0008/0009; aproveitam os stems gerados depois).
- Gerar música nova por IA; catálogo ou venda de stems; compartilhar stems gerados com outras contas fora da 0012.
- Baixar link no servidor do PlayTracks.
- Separação em tempo real durante o show.

## Decisões abertas (para o Fabiano)
1. **Link do YouTube (R2):** entra na fase 2 só no app Windows, ou fica fora?
2. **Onde rodar a GPU:** serviço sob demanda (Modal, recomendado) ou separar localmente no Windows primeiro?
3. **Cota padrão** de minutos por conta e **teto mensal** de gasto.
