# Spec 0018 — Pad por cima da música e pads na nuvem

Status: Rascunho · Pedido do Fabiano em 31/12/2026 · Relacionada: 0017 (Pad e Click), 0016 (FLAC na nuvem), 0012 (site)

## Objetivo
(1) Tocar um pad com a música já rolando, sem parar nem trocar a música, e sem criar música na setlist. (2) Guardar na nuvem os pads que o usuário carrega, numa categoria própria, separada das tracks.

## Problema de hoje
O motor toca uma música por vez. Tocar o pad hoje para a música, carrega um loop gerado como música temporária na setlist e troca o mix (origem do erro "Ganho de PIANO não aplicado: PV_ERR_INVALID_ARG", pois o ganho vai para um stem que o motor não tem mais).

## Parte 1 — Pad por cima da música (primeiro)
- **R1 (voz de pad).** O motor ganha uma voz extra, independente da playlist: um loop de pad (WAV 48 kHz, mono ou estéreo) lido em anel pelo disco, somado à saída no bus do pad. Comandos pela fila sem travas, aplicados no carimbo de amostra.
- **R2 (API C).** Novas funções `pv_engine_pad_load` (fora do callback), `pv_engine_pad_start`/`pad_stop` (com fade em quadros), `pv_engine_pad_set_gain`. Structs novas começam com `struct_size`; `static_assert` e `c_header_check.c` atualizados; versão da API sobe.
- **R3 (independência).** Iniciar, trocar de tom e parar o pad não alteram transporte, posição, mix nem setlist da música. Trocar de tom é crossfade (a voz mantém duas posições por alguns quadros).
- **R4 (app).** O pad não cria música nem entra na setlist. O app só envia o WAV do pad (já no tom, esticado ao BPM se preciso) e comandos de ganho e fade. Sem música tocando, o pad toca sozinho (o click do loop continua no caminho atual até decidirmos o contrário, ver D1).
- **R5 (tempo real).** Sem alocação, trava, disco ou log no callback; FTZ/DAZ; leitura em anel preenchida por thread própria; orçamento de CPU medido nos testes.

## Parte 2 — Pads na nuvem
- **R6 (categoria).** Pads da nuvem são uma coleção própria (`/api/pads`), não aparecem na lista de músicas nem entram na biblioteca de tracks.
- **R7 (envio).** Pad carregado (arquivo, ou pasta com um WAV por tom) sobe em FLAC 24 bits (spec 0016), com nome e tom. Pasta vira um conjunto.
- **R8 (uso).** Ao abrir o app com internet, os pads da nuvem são baixados para `dados/pads/` (nada de internet durante o show). Apagar um pad apaga na nuvem e nos aparelhos.
- **R9 (direitos).** Pacote comercial (Solara Pads) só existe na conta do Fabiano; nunca no repositório nem no instalador.

## Critérios de aceite
- A1. Teste de motor: música tocando, pad inicia e para; posição e transporte da música seguem iguais; o pad aparece na saída.
- A2. Teste: troca de tom do pad faz crossfade sem salto (diferença entre amostras vizinhas dentro do limite).
- A3. RTSan e TSan verdes; checklist de tempo real do `CLAUDE.md` respondido no PR.
- A4. Teste do app: tocar o pad não muda `entries` da setlist nem `selected`.
- A5. Teste da API: pad enviado não aparece em `/api/songs`; lista, baixa e apaga.

## Fora do escopo
- Efeitos no pad; pad seguindo a cifra; click por cima da música.

## Decisões a tomar
- D1: o click da aba continua tocando só no modo "sem música" (recomendado, simples), ou também vira voz sobre a música?
- D2: o pad sobre a música segue o tom da música sozinho (recomendado) ou só o tom escolhido nos botões?
- D3: a API de pads nova precisa de deploy na Cloudflare e migração do banco; publicar junto da versão do app.

## Etapas
1. Motor (voz de pad) e testes, PR próprio. 2. App usando a voz. 3. API e sincronização de pads.
