# Spec 0016 — Stems em FLAC na nuvem

Status: Rascunho · Pedido do Fabiano em 29/12/2026 (escolheu FLAC 24 bits) · Relacionada: 0004 (importação), 0012 (site), 0013 (criar música)

## Objetivo
Reduzir o tamanho das músicas na nuvem. Hoje a importação grava WAV float de 32 bits a 48 kHz e o envio sobe esse arquivo como está (cerca de 92 MB por stem de 4 min, 1 GB por música de 12 stems). Passa a subir FLAC de 24 bits, sem perda.

## Requisitos
- **R1 (envio no app).** Depois da conversão para 48 kHz, cada stem sobe para a nuvem como `.flac` de 24 bits (mono ou estéreo), nunca como WAV float. O manifesto e os campos de dados não mudam além do nome do arquivo.
- **R2 (sem perda audível).** FLAC → WAV volta idêntico ao PCM de 24 bits do qual saiu. A quantização de float32 para 24 bits usa arredondamento com limite em ±1,0 (sem dither); o erro máximo é de meio degrau de 24 bits (-144 dBFS).
- **R3 (download).** Ao baixar, o app decodifica o FLAC para WAV de 48 kHz (formato local atual, `playvs-48k/`) antes de a música ficar disponível. O motor continua só tocando WAV; nada de decodificação no callback nem durante o show.
- **R4 (decodificador).** O leitor de FLAC é o dr_flac (domínio público ou MIT-0, um só `.h`, fixo num commit como o dr_mp3), só no conversor. Mesmo código no Windows e no iOS (iPad A10, 2 GB): decodifica aos pedaços, sem carregar o arquivo inteiro. Escrever FLAC usa um codificador próprio pequeno ou a libFLAC (BSD); a escolha vai num ADR antes do código.
- **R5 (alinhamento).** Todos os stems de uma música têm o mesmo número de quadros depois do ciclo envio → download → decodificação, igual ao de antes.
- **R6 (músicas já na nuvem).** Ação única "Reduzir músicas da nuvem" no app: baixa o WAV, comprime, envia o FLAC, confere o hash do decodificado contra o original e só então apaga o WAV da nuvem. Uma música por vez, com Cancelar; interrompida, retoma. Falha em qualquer conferência deixa o WAV no lugar.
- **R7 (compatibilidade).** O app lê música com WAV ou FLAC na nuvem (as duas convivem). O campo `format` do `.playvs` sobe se o manifesto mudar; pacotes antigos continuam abrindo.
- **R8 (site).** O site aceita `.flac` como entrada (ao lado de WAV, MP3 e `.zip`). Subir WAV pelo site continua sem conversão no navegador; o app comprime depois pela ação de R6 ou ao baixar e reenviar. Comprimir no navegador fica fora desta versão.
- **R9 (cota).** O uso da cota passa a contar o tamanho do FLAC.

## Critérios de aceite
- A1. Teste: WAV float de 60 s sobe como FLAC 24 bits e o arquivo enviado é no máximo 70% do WAV PCM de 24 bits equivalente em música real de teste (referência de 30 s do `test-assets/`).
- A2. Teste: FLAC → WAV tem diferença máxima de meio degrau de 24 bits em relação ao original quantizado, para mono e estéreo, silêncio total, onda cheia e ruído.
- A3. Teste: após envio e download, todos os stems têm o mesmo número de quadros que antes do envio.
- A4. Teste: FLAC truncado ou corrompido dá erro claro com o nome do arquivo e não deixa WAV pela metade na pasta.
- A5. Teste: música mista (um stem WAV, outro FLAC) baixa e toca.
- A6. Teste da ação de R6: hash conferido e WAV apagado só no sucesso; com falha forçada na conferência o WAV continua na nuvem.
- A7. Site: `.flac` solto e dentro de `.zip` entra na lista de stems com o tipo sugerido.
- A8. Testes de ABI e do cabeçalho C passam; a decodificação de FLAC não toca o motor nem o callback (checklist de tempo real sem mudança).
- A9. Medição em uma música real do Fabiano (antes e depois, em MB) anotada no pull request.

## Fora do escopo
- MP3 ou outro formato com perda na nuvem.
- Comprimir no navegador (site).
- Mudar a taxa interna (48 kHz) ou tocar FLAC direto no motor.
- Reduzir a profundidade abaixo de 24 bits.

## Decisões abertas
- Codificador FLAC: libFLAC (BSD, boa, mais uma dependência) ou codificador próprio simples (menos compressão). Proposta: libFLAC, registrada em ADR.
- Em R6, se o WAV original da nuvem tem menos de 24 bits efetivos, o FLAC pode sair ainda menor; sem mudança de regra.
