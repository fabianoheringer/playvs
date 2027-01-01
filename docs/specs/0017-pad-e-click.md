# Spec 0017 — Aba "Pad e Click"

Status: Aprovada (Fabiano, 30/12/2026: "pode preparar o pad e abas") · Pedido do Fabiano em 30/12/2026 · Relacionada: 0003 (Palco), PR 87 (botão Solo)

## Objetivo
Tocar sem multitrack: uma música "Pad e Click" só com click e um pad (colchão sustentado no tom) para dar o andamento e preencher o som da banda. O mesmo pad entra no Solo do Palco (PR 87): com o Solo ligado ficam click e pad.

## Requisitos
- **R1 (aba).** Nova aba "Pad e Click" no app, onde se define tom, BPM, compasso e pad, e se toca direto, sem importar stems. Também dá para salvar como música da biblioteca (um click + um pad), que entra na setlist como qualquer outra.
- **R2 (click).** Click gerado no BPM e compasso escolhidos (tempo forte acentuado), igual ao click das músicas.
- **R3 (pad).** O app já vem com um conjunto de pads, um por tom (12 tons maiores e menores, ou 12 com escolha de modo na v1: a definir), em loop sem emenda audível, no padrão de áudio do app (48 kHz).
- **R4 (upload).** Botão "Enviar pad": o usuário sobe arquivos de pad (WAV ou FLAC, curtos, em loop) e indica o tom. Pads enviados ficam na biblioteca na nuvem (regra de biblioteca única) e aparecem ao lado dos que vêm no app. Pad enviado pode ser apagado; pad que vem no app, não.
- **R5 (fade).** Pad entra e sai com fade (reaproveita a rampa do Solo); trocar de tom faz crossfade, sem corte.
- **R6 (Solo).** No Solo do Palco, o pad da música (tom da cifra) segue tocando com o click; banda e guia caem. O pad fica no bus do click, fora do mudo da banda.
- **R7 (palco).** Nada depende de internet durante o show: pads usados ficam em disco local.
- **R8 (motor).** O pad toca como stem em loop no motor (leitura em loop pelo disco, sem alocação no callback). Mudança de manifesto sobe o campo `format` e pacotes antigos seguem abrindo.

## Critérios de aceite
- A1. Teste: música Pad e Click salva tem 2 stems (click e pad) e toca no motor falso.
- A2. Teste: loop do pad sem descontinuidade na emenda (diferença entre última e primeira amostra dentro do limite) para os pads que vêm no app.
- A3. Teste: enviar pad inválido (formato, vazio, longo demais) dá erro claro e não grava nada.
- A4. Teste: com Solo ligado o ganho do pad não cai e o da banda cai.
- A5. Teste: tom trocado faz rampa, sem salto de ganho.
- A6. Checklist de tempo real sem mudança; ABI e cabeçalho C passam.

## Fora do escopo
- Gerar pad por síntese no app (v1 usa arquivos).
- Pads com mais de um acorde ou que seguem a cifra.
- Efeitos (reverb, filtro) no pad.

## Decisões
- Os pads do app são sintetizados no próprio app (fundamental, quinta, oitava e terça maior ou menor), 12 tons, maior e menor; nada no repositório.
- Loop de 8 compassos repetido por pulo programado do motor; o pad é costurado com crossfade para emendar.
- Pad enviado: WAV de 0,5 s a 60 s, em `dados/pads/`. Segundo conjunto de pads do Fabiano (link do Drive) entra como pads enviados assim que o arquivo for acessível.
- Compasso em número de tempos (BPM = pulsos por minuto).
- Fica para depois: salvar o loop como música da biblioteca na nuvem.
