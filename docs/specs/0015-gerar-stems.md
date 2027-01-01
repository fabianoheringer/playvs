# Spec 0015 — Gerar stems a partir de uma música (arquivo, vídeo ou link)

Status: Rascunho (decisões do Fabiano de 28/12 aplicadas) · Pedido do Fabiano em 28/12/2026 · Relacionadas: 0012 (site), 0013 (criar música), ADR-010
Referências de produto: Moises.ai e Harmony AI Studio. Viabilidade e custos: `0015-anexo-viabilidade.md`.

## Objetivo
Hoje o PlayTracks só toca stems prontos. Esta spec deixa o usuário partir de uma música "mixada"
(áudio ou vídeo) e obter os stems (voz, bateria, baixo, guitarra, piano, outros) já como uma música
da biblioteca, pronta para a Montagem. O player continua offline: a separação roda antes do show.

## Requisitos
- **R1 (entrada por arquivo).** Em "Criar nova música" (0013) há a opção "Gerar stems de uma música": aceita WAV, MP3, FLAC, M4A e vídeo (MP4, MKV, MOV, WebM; só o áudio é usado). Até 20 min e 500 MB.
- **R2 (entrada por link, fase 2).** Colar um link do YouTube. Roda **só no app Windows, na máquina do usuário** (nunca no servidor do PlayTracks), com aviso de que o usuário responde pelo direito de uso. Aprovado pelo Fabiano em 28/12 ("por enquanto no app Windows"). Riscos no anexo.
- **R3 (modelos).** Perfis: *Rápido* (4 stems: voz, bateria, baixo, outros) e *Completo* (6 stems: + guitarra e piano). O Completo é o padrão. Modelo e licença registrados no ADR-010; só modelos de licença que permita uso comercial (MIT).
- **R4 (onde roda).** v1: em GPU, por fila (um trabalho por vez por usuário), decisão do Fabiano em 28/12, **revista no mesmo dia**: a GPU da v1 é a máquina dele (RTX 5060 Ti, sempre ligada), onde roda um trabalhador que busca pedidos na API do site (a máquina não recebe conexões de fora); o Modal fica como reserva (a mesma API). Fase 3 (opcional): no app Windows, localmente, para quem não quer enviar áudio. A API é a mesma nos dois casos.
- **R5 (fluxo).** Escolher arquivo → escolher perfil → ver estimativa de tempo e de cota → enviar → acompanhar progresso (na fila, separando, convertendo, pronto) → rever os stems (nome, tipo e cor sugeridos) → "Criar música". Pode fechar o app e voltar; o trabalho continua.
- **R6 (formato de saída).** WAV 48 kHz, 24 bits, estéreo, mesmo comprimento do original, alinhado ao amostra; entra pelo mesmo caminho do R6/R7 da 0013 (biblioteca única na nuvem, sem cópia do original). O original é apagado do servidor assim que a separação termina (máx. 24 h se falhar).
- **R7 (stem de banda e click).** Além dos stems, o usuário pode pedir "banda sem a voz" (soma de tudo menos voz) e "sem bateria" para tocar junto. Click/guia não são gerados aqui (ficam com a Montagem: BPM e grade pela 0004/0006).
- **R8 (dados automáticos).** Título, artista e BPM/tom sugeridos a partir dos metadados do arquivo e da análise; sempre editáveis. BPM e compasso seguem fonte única (decisão de 27/12).
- **R9 (cota e custo).** Limites **configuráveis, desligados por padrão** (decisão de 28/12: hoje só o Fabiano usa): cota mensal de minutos por conta e teto mensal de gasto, ambos ajustáveis pelo admin. Com limite ligado e atingido, novos pedidos recebem "serviço pausado" e nada é cobrado. O painel do admin mostra o gasto do mês; alerta ao passar de US$ 20 mesmo sem limite.
- **R10 (privacidade e direitos).** Termo aceito antes do primeiro uso ("tenho direito de usar este áudio para uso pessoal/ensaio"). Nada é publicado nem compartilhado entre contas; stems derivados seguem as regras de compartilhamento da 0012 R16. Registro de auditoria (conta, hora, tamanho; não o conteúdo).
- **R11 (erros de palco).** Tudo aqui é preparação, nunca durante o show: depois do download a música toca 100% offline, como qualquer outra. Sem internet, o botão fica desligado com explicação. Falha no meio (rede, GPU) ou arquivo de entrada corrompido/ilegível → estado "falhou" com mensagem clara e tentar de novo, sem debitar cota. O download dos stems (~500 MB) é retomável, confere tamanho e hash, e a música só aparece na biblioteca quando completa (`playvs-song.json` por último, como na 0010 R14a); disco cheio dá erro claro e não deixa arquivos pela metade. Se o app fechar no meio, o trabalho na nuvem continua e o download retoma ao reabrir.
- **R14 (formato e dados).** Acrescenta ao `playvs-song.json` os campos opcionais `tom_original`, `versao_de` (id da música de origem, para a "nova versão" do tom) e `origem` (`"stems-ia"`); sobe o campo `format` em 1 e o leitor continua abrindo pacotes antigos, preservando campos desconhecidos. A nova versão é uma música nova na biblioteca (outro id, mesmo título + sufixo "(tom +2)"), sem alterar a anterior; a exceção de título repetido da 0013 R5 vale para esse sufixo.
- **R15 (débito de cota).** A cota é debitada só quando o trabalho termina com sucesso, pelos minutos do áudio de entrada; mudar o tom sobre música existente debita só o processamento do tom (sem nova separação); regerar com outro perfil no mesmo dia não debita.
- **R16 (retenção).** Original: apagado ao fim com sucesso ou cancelamento; se falhar, fica até 24 h para "tentar de novo" sem reenviar e depois é apagado. Stems gerados seguem a retenção da música (0012: lixeira de 30 dias, exclusão com a conta, R4).
- **R12 (qualidade declarada).** A tela diz que a separação é aproximada (vazamento entre stems é esperado) e permite regerar com outro perfil no mesmo dia (R15).

- **R13 (mudar o tom).** Na mesma tela, "Tom": escolher de −6 a +6 semitons (ou o tom de destino, quando o tom original é conhecido). Muda a altura de todos os stems de áudio sem mudar andamento nem duração; a música criada grava o tom novo em `playvs-song.json` (e a cifra, se existir, é transposta junto). O original do tom fica guardado como `tom_original` e dá para voltar a ele. Pode ser pedido na criação e depois sobre uma música já existente (gera nova versão, sem apagar a anterior). Roda no mesmo trabalho da nuvem; método e licença da biblioteca de mudança de altura no ADR-010 (evitar GPL).

## Critérios de aceite
- A1. **Meta a confirmar na fase 0** (não há benchmark ainda): arquivo de 4 min gera os stems em ≤ 90 s com GPU quente e ≤ 3 min com GPU fria. Se a medida passar disso, a spec e o custo do ADR-010 são revistos antes do código.
- A2. Soma dos stems vs. original: o erro RMS relativo é medido nas 5 músicas de referência da fase 0 e o limite é fixado nela (Demucs não reconstrói exatamente; meta inicial ≤ −30 dB). Teste automático usa o limite fixado.
- A3. Saída tem 48 kHz/24 bits e exatamente o mesmo número de amostras do original convertido a 48 kHz, em todos os stems (teste automático).
- A4. Vídeo MP4 com 2 faixas de áudio usa a primeira e avisa; vídeo sem áudio é recusado com mensagem.
- A5. Arquivo acima de 20 min ou 500 MB é recusado antes do envio.
- A6. Cancelar na fila ou separando não consome cota; o original é apagado em ≤ 24 h (teste com relógio simulado).
- A7. Com limite ligado e atingido, novos pedidos recebem "serviço pausado"; com limites desligados (padrão) nada bloqueia e o painel mostra o gasto.
- A8. Música criada pelo fluxo aparece igual no app e no site (dados e tipos de stem), sem o original.
- A9. Perfis: Rápido gera 4 stems e Completo 6, com os nomes/tipos esperados (teste). Escuta cega de 5 músicas pelo Fabiano: nota ≥ 4/5 em voz e bateria no perfil Completo (critério subjetivo, registrado no PR; apoio objetivo: SDR por stem medido na fase 0 e anotado).
- A11. Mudar +2 semitons: a frequência fundamental de um tom de teste de 440 Hz sai em 493,88 Hz (±0,5 %), duração igual (±1 amostra) e andamento intacto; −2 idem.
- A12. Tom 0 não reprocessa (devolve os stems idênticos). Tom novo grava `tom` e `tom_original` nos dados; cifra transposta confere com tabela de teste.
- A13. Escuta cega do Fabiano: voz e baixo com ±2 semitons sem artefato claro (nota ≥ 4/5). Tom de destino (ex.: de Sol para Fá) dá o número certo de semitons e transpõe a cifra com sustenido e bemol conforme tabela de teste; com tom original desconhecido só o modo em semitons está disponível.
- A14. Falha simulada da GPU ou arquivo de entrada corrompido: trabalho vai a "falhou" com mensagem, cota intacta, "tentar de novo" funciona sem reenviar (original ainda guardado ≤ 24 h).
- A15. Download interrompido ao meio e app reaberto: retoma, confere hash e só então a música aparece; disco cheio simulado não deixa música incompleta.
- A16. Com a rede desligada, a música gerada carrega e toca no player sem nenhuma chamada de rede (teste do motor com rede bloqueada).
- A17. Cota: trabalho com sucesso debita os minutos do áudio; falha ou cancelamento debita 0; regerar no mesmo dia debita 0; tom sobre música existente debita só o tom.
- A18. Retenção: original apagado ao sucesso/cancelamento; após falha, em ≤ 24 h (relógio simulado); stems saem com a exclusão da conta.
- A19. Termo de direitos bloqueia o primeiro uso até ser aceito; o registro de auditoria não contém o conteúdo do áudio; outra conta não vê a música nem os stems.
- A20. "Banda sem a voz" e "sem bateria": a soma dos stems restantes bate com a mesma soma feita à mão (diferença ≤ −90 dB, mesma ordem de soma).
- A21. Dados sugeridos (título, artista, BPM, tom) aparecem preenchidos e editáveis; nada é gravado sem o usuário confirmar. Acerto de BPM/tom medido na fase 0 (meta: BPM ±2 em 4 de 5 músicas).
- A22. Pacote antigo sem os campos de R14 abre normalmente; ida e volta preserva campos desconhecidos; `format` subiu em 1.
- A23. Alerta de gasto: ao passar de US$ 20 no mês o painel do admin mostra o aviso (gasto simulado); sem limite ligado nada é bloqueado.
- A24. Retomar após fechar o app: fecha durante "separando" e reabre, o trabalho continua e aparece como pronto.
- A25. YouTube (fase 2, spec própria antes do código): fora desta v1; aqui só fica reservado o ponto de entrada de arquivo.


## Fora do escopo
- Remover eco/ruído e mudar andamento do áudio (outros recursos do Moises). Mudar o tom entra (R13).
- Acordes e letra a partir do áudio (já em 0008/0009; aproveitam os stems gerados depois).
- Gerar música nova por IA; catálogo ou venda de stems; compartilhar stems gerados com outras contas fora da 0012.
- Baixar link no servidor do PlayTracks.
- Separação em tempo real durante o show, ou qualquer uso da nuvem durante o show.
- Fase 3 (separação local) e a "mesma API" para ela; YouTube (R2): ficam para specs próprias, listados como issues `depois` (YouTube, local ONNX, perfil RoFormer).
- Mudar o formato do pacote além dos campos de R14.

## Decisões (Fabiano, 28/12/2026)
1. YouTube: por enquanto só no app Windows (fase 2).
2. GPU: máquina própria dele (RTX 5060 Ti) como trabalhador da API; Modal como reserva (revisto em 28/12 após a medição: ~13 s por música de 4 min).
3. Limites: configuráveis, sem limite por enquanto.
4. Mudar o tom original entra no escopo (R13).

## Pendente
Capturas ou lista de recursos do Harmony AI Studio que ele mais gosta.
