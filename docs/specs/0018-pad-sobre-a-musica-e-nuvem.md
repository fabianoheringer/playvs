# Spec 0018 — Pad por cima da música e pads na nuvem

Status: Aprovada em 31/12/2026 (Fabiano); revisão 2 (botão PAD no Palco, várias camadas) aguarda ok · Pedido do Fabiano em 31/12/2026 · Relacionada: 0017 (Pad e Click), 0016 (FLAC na nuvem), 0012 (site)

## Objetivo
(1) Tocar um pad com a música já rolando, sem parar nem trocar a música, e sem criar música na setlist. (2) Guardar na nuvem os pads que o usuário carrega, numa categoria própria, separada das tracks.

## Problema de hoje
O motor toca uma música por vez. Tocar o pad hoje para a música, carrega um loop gerado como música temporária na setlist e troca o mix (origem do erro "Ganho de PIANO não aplicado: PV_ERR_INVALID_ARG", pois o ganho vai para um stem que o motor não tem mais).

## Parte 1 — Pad por cima da música (primeiro)
- **R1 (voz de pad).** O motor ganha vozes extras, independentes da playlist: loops de pad (WAV 48 kHz, mono ou estéreo) em RAM (ver R10 e R11), somados à saída no bus do pad. Comandos pela fila sem travas, aplicados no carimbo de amostra.
- **R2 (API C).** Novas funções `pv_engine_pad_load` (fora do callback), `pv_engine_pad_start`/`pad_stop` (com fade em quadros), `pv_engine_pad_set_gain`. Structs novas começam com `struct_size`; `static_assert` e `c_header_check.c` atualizados; versão da API sobe.
- **R3 (independência).** Iniciar, trocar de tom e parar o pad não alteram transporte, posição, mix nem setlist da música. Trocar de tom é crossfade (a voz mantém duas posições por alguns quadros).
- **R4 (app).** O pad não cria música nem entra na setlist. O app só envia o WAV do pad (já no tom, esticado ao BPM se preciso) e comandos de ganho e fade. Sem música tocando, o pad toca sozinho (o click do loop continua no caminho atual até decidirmos o contrário, ver D1).
- **R5 (tempo real).** Sem alocação, trava, disco ou log no callback; FTZ/DAZ; leitura em anel preenchida por thread própria; orçamento de CPU medido nos testes.

### Revisão 2 (31/12/2026): botão PAD no Palco, várias camadas
Pedido: em vez da seção "Adicionar na Música" da aba Pad e Click, um botão **PAD** no Palco, ao lado de Continuar. Abre uma lista flutuante com as bibliotecas de pads; marca-se uma ou mais e cada uma vira uma camada própria, no tom da música, com a música tocando.
- **R10 (várias camadas).** A voz do R1 vira N camadas independentes (cada uma com seu loop, ganho e fade). Limite: **4 camadas** ao mesmo tempo.
- **R11 (memória, não disco).** O importador (spec 0017) já converte o pad enviado para **mono, 48 kHz, no máximo 60 s** e guarda só esse loop em `dados/pads/`; o arquivo original (ex.: 15 min por tom) **não é copiado nem guardado**. Cada camada é esse loop inteiro na RAM, carregado fora do callback: 60 s mono float32 = **11,5 MB**; 4 camadas = **46 MB**. O callback só lê e soma; **sem thread de leitura em disco** (muda o R1: era anel lido pelo disco). Disco do app: ~11,5 MB por tom, ~140 MB por biblioteca de 12 tons. (Os ~170 MB por tom de 15 min existem só na pasta de origem do Fabiano, fora do app.)
- **R12 (tom).** O tom segue o da música no dia (com transposição). Mudar a transposição carrega o loop do tom novo fora do callback e troca por crossfade (R3). Biblioteca sem o tom: a camada fica marcada e muda, com aviso.
- **R13 (mixer e ganhos).** Cada camada aparece como um canal do mixer ("Pad: nome da biblioteca"), com ganho e mudo salvos na mix da música; o pad fica no bus do click, fora do mudo da banda.
- **R14 (salvar).** As camadas escolhidas ficam salvas na música (campo novo em `song.json`, `format` sobe e pacotes antigos seguem abrindo) e voltam ao tocar de novo, ligadas ou desligadas.
- **R15 (palco).** Ligar e desligar com fade, sem parar a música; fica em loop até desligar, parar ou a música acabar. Trocar de música desliga as camadas com fade e liga as da próxima, se ela tiver.
- **Substitui:** o botão "Adicionar na Música" (canais de pad dentro do manifesto da música) sai da aba; músicas que já têm canais de pad seguem tocando como hoje.
- **Aceite novo.** A6: 4 camadas somam sem alocação nem estouro de CPU (teste de motor, RTSan/TSan); A7: trocar o tom de uma camada faz crossfade sem salto; A8: camadas escolhidas persistem na música e voltam; A9: quinta camada é recusada com mensagem clara.
- **Viabilidade em tempo real:** viável. O custo no callback é somar 4 loops já em RAM; não há disco nem espera. O risco é só de memória no iPad (2 GB): 46 MB no pior caso.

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
